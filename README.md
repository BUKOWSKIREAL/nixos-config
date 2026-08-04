# nixos-config

aarch64 Parallels 虚拟机上的 NixOS 配置。niri + noctalia 桌面。

原来在 `/etc/nixos` + nix-channel，2026-08-05 迁到这里改用 flake。
`/etc/nixos/` 下的旧文件原样保留着，没删，需要时可以退回去。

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

## 注意

**新加的文件必须 `git add`，否则 flake 看不见它。** 这是 flake 最常见的坑，
报错信息通常是 "file not found" 之类，跟 git 完全扯不上关系。
