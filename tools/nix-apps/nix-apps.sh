#!/usr/bin/env bash
# nix-apps —— 本机 NixOS 应用管理(声明在 configuration.nix 的 systemPackages)

set -euo pipefail

PROTECTED=(noctalia niri waybar fuzzel foot kitty xwayland-satellite wl-clipboard grim slurp rofi)
CACHE_DIR="${TMPDIR:-/tmp}/nix-apps-cache-$(id -u)"
mkdir -p "$CACHE_DIR"

die() { printf '\033[31mnix-apps: %s\033[0m\n' "$*" >&2; exit 1; }

locate_repo() {
  if [ -n "${NIX_APPS_REPO:-}" ]; then
    REPO="$NIX_APPS_REPO"
  elif t="$(git rev-parse --show-toplevel 2>/dev/null)" \
    && [ -f "$t/flake.nix" ] && [ -f "$t/configuration.nix" ]; then
    REPO="$t"
  else
    REPO="$HOME/nixos-config"
  fi
  if [ ! -f "$REPO/configuration.nix" ] || [ ! -f "$REPO/flake.nix" ]; then
    die "找不到配置仓库(可用 NIX_APPS_REPO=/path/to/repo 指定)"
  fi
}

SYSTEM="$(nix eval --impure --raw --expr 'builtins.currentSystem' 2>/dev/null || echo aarch64-linux)"

# ====== 数据来源:解析 configuration.nix 的 systemPackages 块 ======

declared_attrs() {
  sed -n '/environment\.systemPackages[[:space:]]*=[[:space:]]*with pkgs;[[:space:]]*\[/,/^[[:space:]]*\];/p' \
      "$REPO/configuration.nix" \
    | gawk '
        /^[[:space:]]*#/ { next }
        /environment\.systemPackages/ { next }
        /^[[:space:]]*\]/ { next }
        $1 ~ /^\(/ { next }
        NF > 0 { print $1 }
      '
}

config_md5() { cat "$REPO/configuration.nix" "$REPO/flake.lock" | md5sum | cut -d' ' -f1; }

# 取缓存目录里匹配 glob 的最新文件(按 mtime)
newest_cache() {
  find "$CACHE_DIR" -maxdepth 1 -name "$1" -printf '%T@\t%p\n' 2>/dev/null \
    | sort -rn | head -n1 | cut -f2-
}

apply_expr() {
  # 按 attr path(支持 kdePackages.ark 带点路径)批量取 pname/version
  sed "s|__NAMES__|$1|" <<'NIXEOF'
pkgs:
let names = [ __NAMES__ ];
    getAttrPath = path: set: builtins.foldl'
      (s: seg: if s != null && builtins.isAttrs s && builtins.hasAttr seg s
               then builtins.getAttr seg s else null) set path;
in builtins.listToAttrs (map (n:
     let p = getAttrPath (builtins.filter builtins.isString (builtins.split "\\." n)) pkgs;
     in { name = n;
          value = if p == null then null
                  else let v = builtins.tryEval (p.version or null);
                           pn = builtins.tryEval (p.pname or p.name or null);
                       in { version = if v.success then v.value else null;
                            pname   = if pn.success then pn.value else null; };
        }) names)
NIXEOF
}

# $1 = flake ref, $2 = 缓存文件
batch_versions() {
  local flake_ref="$1" cache="$2" names tmp
  if [ -s "$cache" ]; then cat "$cache"; return 0; fi
  names="$(declared_attrs | gawk '{ printf "\"%s\" ", $0 }')"
  [ -n "$names" ] || die "解析不到 systemPackages 条目(configuration.nix 版式变了?)"
  tmp="$(mktemp "$CACHE_DIR/.eval.XXXXXX")"
  if nix eval --json "$flake_ref" --apply "$(apply_expr "$names")" >"$tmp"; then
    mv "$tmp" "$cache"
    cat "$cache"
  else
    rm -f "$tmp"
    return 1
  fi
}

locked_versions() {
  batch_versions "nixpkgs#legacyPackages.$SYSTEM" "$CACHE_DIR/locked.$(config_md5).json"
}

upstream_rev() {
  local cache="$CACHE_DIR/upstream-rev" rev
  if [ -s "$cache" ]; then
    if [ $(( $(date +%s) - $(stat -c %Y "$cache") )) -lt 3600 ]; then
      cat "$cache"
      return 0
    fi
  fi
  rev="$(curl -fsS --max-time 10 \
    https://api.github.com/repos/NixOS/nixpkgs/branches/nixos-unstable \
    | jq -r '.commit.sha')" || return 1
  printf '%s' "$rev" >"$cache"
  printf '%s\n' "$rev"
}

upstream_versions() {
  local rev
  rev="$(upstream_rev)" || return 1
  batch_versions "github:NixOS/nixpkgs/$rev#legacyPackages.$SYSTEM" \
    "$CACHE_DIR/upstream.${rev:0:12}.$(config_md5).json"
}

# ====== 汇总:attr / 锁定版本 / 状态 / pname ======

build_rows() {
  local locked ucache upstream="" attr lv pn uv status
  locked="$(locked_versions)" || die "nix eval 失败(锁定 nixpkgs)"
  ucache="$(newest_cache 'upstream.*.json')"
  [ -n "$ucache" ] && upstream="$(cat "$ucache")"

  declared_attrs | while IFS= read -r attr; do
    lv="$(jq -r --arg a "$attr" '((.[$a] // {}).version) // "?"' <<<"$locked")"
    pn="$(jq -r --arg a "$attr" '((.[$a] // {}).pname) // "-"' <<<"$locked")"
    uv=""
    if [ -n "$upstream" ]; then
      uv="$(jq -r --arg a "$attr" '((.[$a] // {}).version) // ""' <<<"$upstream")"
    fi
    status="✓"
    if [ -n "$upstream" ] && [ -z "$uv" ]; then
      status="? 上游已无"
    elif [ -n "$uv" ] && [ "$uv" != "$lv" ] \
      && [ "$(printf '%s\n%s\n' "$lv" "$uv" | sort -V | tail -n1)" = "$uv" ]; then
      status="↑ $uv"
    fi
    printf '%s\t%s\t%s\t%s\n' "$attr" "$lv" "$status" "$pn"
  done
}

# ====== 编辑 + rebuild ======

do_rebuild() {
  local SUDO=""
  [ "$(id -u)" -ne 0 ] && SUDO="sudo"
  printf '→ %snixos-rebuild switch --flake %s\n' "$SUDO " "$REPO"
  $SUDO nixos-rebuild switch --flake "$REPO"
}

edit_and_rebuild() {
  local cfg="$REPO/configuration.nix" backup tmp ts
  ts="$(date +%s)"
  backup="$CACHE_DIR/configuration.nix.bak.$ts"
  cp "$cfg" "$backup"

  tmp="$(mktemp)"
  gawk -v attrs="$*" '
    BEGIN {
      n = split(attrs, a, " ")
      for (i = 1; i <= n; i++) {
        re = a[i]; gsub(/\./, "\\.", re)
        want[i] = "^[[:space:]]*" re "([[:space:]].*)?$"
      }
      inblk = 0
    }
    /environment\.systemPackages[[:space:]]*=[[:space:]]*with pkgs;[[:space:]]*\[/ { inblk = 1; print; next }
    inblk && /^[[:space:]]*\];/ { inblk = 0; print; next }
    {
      if (inblk) {
        for (i = 1; i <= n; i++) if ($0 ~ want[i]) next
      }
      print
    }
  ' "$cfg" >"$tmp"

  if cmp -s "$cfg" "$tmp"; then
    rm -f "$tmp"
    die "没有匹配到任何要删除的行,未修改"
  fi
  if ! nix-instantiate --parse "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    die "编辑后语法校验失败,未修改原文件(备份: $backup)"
  fi
  mv "$tmp" "$cfg"
  rm -f "$CACHE_DIR"/locked.*.json

  printf '配置改动如下:\n'
  git -C "$REPO" --no-pager diff -- configuration.nix || true
  printf '提示: 被删条目下方的独立续行注释(如有)会留下,可顺手清理。\n'

  if do_rebuild; then
    printf '\033[32m✓ 已删除并切换。备份: %s\033[0m\n' "$backup"
    printf '改动未提交;确认无误后按仓库规则提交(commit 信息先给对方确认)。\n'
  else
    printf '\033[31m✗ rebuild 失败。恢复备份:\033[0m\n'
    printf '  cp "%s" "%s" && sudo nixos-rebuild switch --flake "%s"\n' "$backup" "$cfg" "$REPO"
    exit 1
  fi
}

# ====== 子命令 ======

cmd_list() {
  printf '获取版本信息…(首次 eval 需要几秒)\n' >&2
  {
    printf 'ATTR\tVERSION\tSTATUS\tPNAME\n'
    build_rows
  } | column -t -s "$(printf '\t')"
}

cmd_outdated() {
  if [ "${1:-}" = "--refresh" ]; then
    rm -f "$CACHE_DIR/upstream-rev" "$CACHE_DIR"/upstream.*.json
  fi
  printf '对比上游 nixos-unstable 最新 revision(首次约 15 秒)…\n' >&2
  upstream_versions >/dev/null || die "够不到上游,检查网络后重试"
  local rows
  rows="$(build_rows | gawk -F'\t' '$3 ~ /^↑/' || true)"
  if [ -z "$rows" ]; then
    printf '✓ 全部已是 nixos-unstable 最新\n'
  else
    printf '%s\n' "$rows" | column -t -s "$(printf '\t')"
    printf '\n升级: nix-apps upgrade\n'
  fi
}

is_protected() {
  local a="$1" p
  for p in "${PROTECTED[@]}"; do
    if [ "$a" = "$p" ]; then return 0; fi
  done
  return 1
}

cmd_remove() {
  local assume_yes=0 attrs=() a declared hits=()
  for a in "$@"; do
    if [ "$a" = "-y" ]; then assume_yes=1; else attrs+=("$a"); fi
  done
  [ ${#attrs[@]} -ge 1 ] || die "用法: nix-apps remove <attr>... [-y]"
  declared="$(declared_attrs)"
  for a in "${attrs[@]}"; do
    if ! grep -qx "$a" <<<"$declared"; then
      die "$a 不在 systemPackages 里(nix-apps list 看全名)"
    fi
    if is_protected "$a"; then hits+=("$a"); fi
  done

  printf '将删除:\n'
  printf '  %s\n' "${attrs[@]}"
  if [ ${#hits[@]} -gt 0 ]; then
    printf '\033[33m⚠ 命中保护名单(桌面核心组件): %s\033[0m\n' "${hits[*]}"
    printf '删掉后桌面可能无法使用。输入 yes 确认: '
    read -r ans
    [ "$ans" = "yes" ] || die "已取消"
  elif [ "$assume_yes" -ne 1 ]; then
    printf '确认删除? [y/N] '
    read -r ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "已取消"
  fi
  edit_and_rebuild "${attrs[@]}"
}

cmd_upgrade() {
  local assume_yes=0 ans
  [ "${1:-}" = "-y" ] && assume_yes=1
  printf '将执行 nix flake update + rebuild,把全部包升到 nixos-unstable 最新。\n'
  if [ "$assume_yes" -ne 1 ]; then
    printf '继续? [y/N] '
    read -r ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "已取消"
  fi
  ( cd "$REPO" && nix flake update )
  printf 'flake.lock 变化:\n'
  git -C "$REPO" --no-pager diff -- flake.lock | grep '"rev"' || true
  if do_rebuild; then
    rm -f "$CACHE_DIR"/locked.*.json "$CACHE_DIR"/upstream.*.json
    printf '\033[32m✓ 升级完成\033[0m\n'
    printf 'flake.lock 改动未提交;确认无误后按仓库规则提交。\n'
  else
    printf '\033[31m✗ rebuild 失败。回滚:\033[0m\n'
    printf '  cd %s && git checkout -- flake.lock && sudo nixos-rebuild switch --flake .\n' "$REPO"
    exit 1
  fi
}

cmd_check() {
  if nix-instantiate --parse "$REPO/flake.nix" >/dev/null; then
    printf '✓ flake.nix 语法 OK\n'
  else
    die "flake.nix 语法错误"
  fi
  if nix-instantiate --parse "$REPO/configuration.nix" >/dev/null; then
    printf '✓ configuration.nix 语法 OK\n'
  else
    die "configuration.nix 语法错误"
  fi
  if git -C "$REPO" ls-files --error-unmatch tools/nix-apps/nix-apps.sh >/dev/null 2>&1; then
    printf '✓ tools/nix-apps 已 git add\n'
  else
    printf '\033[31m✗ tools/nix-apps 未 git add —— flake 看不见它,先 git add tools/nix-apps\033[0m\n'
  fi
}

cmd_detail() {
  local attr="$1" locked ucache uv esc
  locked="$(newest_cache 'locked.*.json')"
  if [ -n "$locked" ]; then
    jq -r --arg a "$attr" '"attr:    \($a)", "pname:   \(((.[$a] // {}).pname) // "?")", "version: \(((.[$a] // {}).version) // "?")"' "$locked"
  else
    printf 'attr: %s\n(版本缓存未就绪,先跑一次 nix-apps list)\n' "$attr"
  fi
  ucache="$(newest_cache 'upstream.*.json')"
  if [ -n "$ucache" ]; then
    uv="$(jq -r --arg a "$attr" '((.[$a] // {}).version) // ""' "$ucache")"
    [ -n "$uv" ] && printf '上游最新: %s\n' "$uv"
  fi
  if is_protected "$attr"; then
    printf '⚠ 保护名单条目(桌面核心组件)\n'
  fi
  printf '\nconfiguration.nix 中的声明:\n'
  esc="${attr//./\\.}"
  grep -n -E "^[[:space:]]*$esc([[:space:]]|$)" "$REPO/configuration.nix" | sed 's/^/  /' \
    || printf '  (未找到)\n'
}

cmd_tui() {
  command -v fzf >/dev/null || die "缺少 fzf"
  # 后台刷新上游缓存,不阻塞界面(下次打开列表即有 ↑ 标记)
  ( upstream_versions >/dev/null 2>&1 & )
  local rows out key attr sel=()
  while true; do
    rows="$(build_rows)"
    out="$(printf '%s\n' "$rows" | fzf --multi --cycle --height=90% --layout=reverse --border \
      --header='tab 多选 | ctrl-r 删除选中 | ctrl-u 升级全部 | enter 详情 | esc 退出' \
      --delimiter="$(printf '\t')" --with-nth=1,2,3 \
      --preview="$0 _detail {1}" --preview-window='right,45%,wrap' \
      --bind='ctrl-a:select-all,ctrl-d:deselect-all' \
      --expect=ctrl-r,ctrl-u,enter --print-query)" || break
    key="$(sed -n '2p' <<<"$out")"
    case "$key" in
      ctrl-r)
        mapfile -t sel < <(sed -n '3,$p' <<<"$out" | cut -f1)
        if [ ${#sel[@]} -gt 0 ]; then cmd_remove "${sel[@]}"; fi
        ;;
      ctrl-u)
        cmd_upgrade
        ;;
      enter)
        attr="$(sed -n '3p' <<<"$out" | cut -f1)"
        if [ -n "$attr" ]; then
          clear
          cmd_detail "$attr"
          printf '\n'
          read -rp '按回车返回列表 ' _
        fi
        ;;
      *) break ;;
    esac
  done
}

usage() {
  cat <<'EOF'
nix-apps —— NixOS 应用管理(声明在本机 configuration.nix 的 systemPackages)

用法:
  nix-apps                        打开交互界面(fzf TUI)
  nix-apps list                   列出声明的应用与版本
  nix-apps outdated [--refresh]   有哪些应用可以升级
  nix-apps remove <attr>... [-y]  删除(改 configuration.nix + rebuild)
  nix-apps upgrade [-y]           nix flake update + rebuild
  nix-apps check                  配置语法 + git add 检查

TUI 快捷键: tab 多选, ctrl-r 删除选中, ctrl-u 升级全部, enter 详情, esc 退出
仓库定位: NIX_APPS_REPO 环境变量 > 当前 git 仓库 > ~/nixos-config
EOF
}

main() {
  local cmd="${1:-tui}"
  case "$cmd" in
    -h|--help|help) usage; exit 0 ;;
  esac
  locate_repo
  case "$cmd" in
    tui) cmd_tui ;;
    list) cmd_list ;;
    outdated) shift; cmd_outdated "$@" ;;
    remove) shift; cmd_remove "$@" ;;
    upgrade) shift; cmd_upgrade "$@" ;;
    check) cmd_check ;;
    _detail) shift; cmd_detail "$@" ;;
    *) die "未知命令: $cmd(nix-apps --help)" ;;
  esac
}

main "$@"
