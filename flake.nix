{
  description = "bukowski 的 NixOS 配置 (aarch64 Parallels 虚拟机 / niri + noctalia)";

  inputs = {
    # 原来 channel 用的是 nixos-unstable, 这里保持一致。
    # 版本由 flake.lock 精确锁定, 只有跑 `nix flake update` 才会变。
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }@inputs:
    let
      # 与 hardware-configuration.nix 里的 nixpkgs.hostPlatform 一致
      system = "aarch64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
    # 主机名必须和 configuration.nix 里的 networking.hostName 一致,
    # 这样 `nixos-rebuild switch --flake .` 不带 #name 也能自动匹配。
    nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
      # 不传 system: 架构由 hardware-configuration.nix 里的
      # nixpkgs.hostPlatform = "aarch64-linux" 声明, 保持单一来源。

      specialArgs = { inherit inputs; };

      modules = [
        ./configuration.nix

        # 让 flake 之外的命令也用同一份 nixpkgs, 避免各自下载不同版本
        {
          # `nix shell nixpkgs#foo` / `nix run nixpkgs#foo` 走本地锁定版
          nix.registry.nixpkgs.flake = nixpkgs;
          # 老命令 `nix-shell -p foo` 仍然可用, 且和上面同一个版本
          nix.nixPath = [ "nixpkgs=${nixpkgs}" ];
        }
      ];
    };

    # 应用管理 TUI(本地冒烟: nix build .#nix-apps && ./result/bin/nix-apps)
    # 正式入口在 configuration.nix 的 systemPackages 里
    packages.${system}.nix-apps = pkgs.callPackage ./tools/nix-apps { };
  };
}
