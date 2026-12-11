# nixos-config

这是我日常主力机的 NixOS 配置，跑在一台 aarch64 的 Parallels 虚拟机里。
桌面是 **niri**（滚动式 Wayland 合成器）加 **noctalia**（Material You 风格外壳），
终端用 kitty，shell 是 fish，输入法 fcitx5 + 微信输入法。

以前配置放在 `/etc/nixos` 走传统 channel，2026-08-05 迁到了这个仓库改用 flake，
版本由 `flake.lock` 精确锁定。`/etc/nixos` 下的旧文件还留着没删，真出问题可以退回去。

## 仓库结构

```
flake.nix                   入口, 锁定 nixos-unstable
configuration.nix           主配置: 桌面、输入法、各种日常软件都在这
hardware-configuration.nix  虚拟机硬件声明
```

## 日常操作

```bash
cd ~/nixos-config

# 改完配置应用(主机名 nixos 和 flake 里的 nixosConfigurations.nixos 对得上,
# 所以不用写 #nixos)
sudo nixos-rebuild switch --flake .

# 只构建不切换, 先看会不会炸
nixos-rebuild build --flake .

# 看看要下载/编译些什么, 不实际动手
nix build --dry-run .#nixosConfigurations.nixos.config.system.build.toplevel
```

## 更新 nixpkgs

```bash
nix flake update          # 更新 flake.lock 到 nixos-unstable 最新
git diff flake.lock       # 看清楚跳到哪个 revision
sudo nixos-rebuild switch --flake .

# 后悔了:
git checkout flake.lock && sudo nixos-rebuild switch --flake .
```

## 装软件

编辑 `configuration.nix` 的 `environment.systemPackages`，然后 `switch`。

临时试用不写进配置：

```bash
nix shell nixpkgs#包名      # 进一个带该软件的 shell
nix run nixpkgs#包名        # 直接跑一次
nix search nixpkgs 关键词   # 搜包
```

这几个命令用的是 `flake.lock` 锁定的同一份 nixpkgs（靠 flake.nix 里的
`nix.registry` 设置），不会另外下载一份。

## 应用管理：nix-apps

`systemPackages` 里的包靠 `tools/nix-apps/` 的小 TUI 管理——看装了什么、
哪些能升级、一键删：

```bash
nix-apps               # 交互界面: tab 多选, ctrl-r 删除选中, ctrl-u 全部升级, enter 详情
nix-apps list          # 列出声明的应用与版本
nix-apps outdated      # 对比上游 nixos-unstable, 哪些包有新版本
nix-apps remove 包名   # 删除: 改 configuration.nix + rebuild(有备份和语法校验)
nix-apps upgrade       # nix flake update + rebuild
```

删除/升级都会真改本仓库并 rebuild，完成后照仓库规则提交（工具自己不 commit）。
桌面核心组件（noctalia/niri/waybar 等）在保护名单里，删除要手输 `yes`。
版本对比结果有缓存，TUI 打开时后台刷新，不用干等。

## 微信输入法踩坑记录（2026-08-05 修）

症状：能打出中文但看不到候选框，或候选框只有一半大。折腾了一阵子，
根因和修法都写在 `configuration.nix` 里 `systemd.user.services.xwayland-hidpi-fcitx5`
那一段注释上。一句话概括：微信 4.x 自己实现了 fcitx 的 DBus 客户端，按
`x11:$DISPLAY` 上报；而 fcitx5 因为启动早于 niri 按需拉起的 xwayland-satellite，
从来没注册过那个 display。所以改 `GTK_IM_MODULE` / `QT_IM_MODULE` / `XMODIFIERS`
对它全是空转。

配置这边覆盖了两条（`switch` 后自动生效）：

- `systemd.user.services.xwayland-hidpi-fcitx5` —— 保证 fcitx5 在 XWayland
  就绪之后才启动，并设好 `Xft.dpi=192`
- `i18n.inputMethod.fcitx5.settings.addons.classicui` —— `PerScreenDPI=False`

**还有一条不是声明式的**：flatpak 的 per-app override 属于用户态数据
（`~/.local/share/flatpak/overrides/com.tencent.WeChat`），没上 home-manager
就没法从这里管。重装系统后需要手动补：

```bash
flatpak override --user \
  --talk-name=org.fcitx.Fcitx5 \
  --talk-name=org.freedesktop.portal.Fcitx \
  --env=XMODIFIERS=@im=fcitx \
  --env=GTK_IM_MODULE=fcitx \
  com.tencent.WeChat
```

`--talk-name=org.fcitx.Fcitx5` 是唯一不可少的一条，微信的 DBus 输入法客户端
全靠它。`GTK_IM_MODULE` 的正确值是 `fcitx` 不是 `fcitx5`（`fcitx5` 是运行时
里 `im-fcitx5.so` 的 gettext domain，注册 ID 是 `fcitx`，填错会静默失效）；
它只对微信内置浏览器 `RadiumWMPF` 有意义，主进程压根不加载 GTK。

排查用的命令：

```bash
# 看输入上下文落在哪个 display 组里 —— 微信应该在 x11::1 而不是组外
dbus-send --session --print-reply=literal --dest=org.fcitx.Fcitx5 \
  /controller org.fcitx.Fcitx.Controller1.DebugInfo | grep -E 'Group|IC \['

# fcitx5 到底连上 X 没有(连上了才有这个 atom)
nix shell nixpkgs#xorg.xprop -c xprop -root XIM_SERVERS
```

## 一个常见的坑

**新加的文件必须 `git add`，否则 flake 看不见它。** 报错信息通常是
"file not found" 之类，跟 git 完全扯不上关系，第一次遇到很容易懵。

## 随便抄

这个仓库是公开的，配置里的任何片段欢迎直接拿去用。不过这是针对
Parallels aarch64 虚拟机调的，搬到别的机器上至少要看一眼
`hardware-configuration.nix` 和显卡相关的部分。

## 博客文章

- [Try linux：ep1 llm时代的linux版本答案 – nixos](docs/blog/2026-08-08-try-linux-nixos.md)
  （2026-08-08）：为什么从 macOS 转向 NixOS，以及这套环境的配置思路。
