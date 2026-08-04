{ config, pkgs, ... }:

{
  imports =
    [ ./hardware-configuration.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "nixos";
  networking.networkmanager.enable = true;

  networking.firewall.allowedTCPPorts = [ 22 ];

  time.timeZone = "Asia/Singapore";

  i18n.defaultLocale = "zh_CN.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_SG.UTF-8";
    LC_IDENTIFICATION = "en_SG.UTF-8";
    LC_MEASUREMENT = "en_SG.UTF-8";
    LC_MONETARY = "en_SG.UTF-8";
    LC_NAME = "en_SG.UTF-8";
    LC_NUMERIC = "en_SG.UTF-8";
    LC_PAPER = "en_SG.UTF-8";
    LC_TELEPHONE = "en_SG.UTF-8";
    LC_TIME = "en_SG.UTF-8";
  };

  # ====== 中文输入法 (fcitx5 + 拼音) ======
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5.addons = with pkgs; [
      qt6Packages.fcitx5-chinese-addons  # 拼音、双拼、五笔等中文引擎
      fcitx5-gtk                         # GTK 程序输入支持
    ];
  };

  # 会话是纯 Wayland(niri), 但 SDDM 默认跑在 X11 上, 会让一个完整的 Xorg
  # 常驻 vt2 —— 在这台只有 llvmpipe 软件渲染的虚拟机里是白扛一份开销。
  # 让 SDDM 也走 Wayland, 就不再需要 services.xserver。
  # services.xserver.enable = true;
  services.displayManager.sddm.enable = true;
  services.displayManager.sddm.wayland.enable = true;

  # Plasma6 已移除: 实际用的是 niri, 但它会拖进 akonadi->mariadb(263M)、
  # libksysguard->qtwebengine(438M)、plasma 壁纸(256M)、ibus(152M, 我们用 fcitx5),
  # 并常驻 kactivitymanagerd/ksecretd/kunifiedpush 等用不上的守护进程。
  # services.desktopManager.plasma6.enable = true;

  # speech-dispatcher 会拉 mbrola 语音包(647M), 且常驻十几个 sd_* 进程
  services.speechd.enable = false;

  # Plasma 走了以后 ksecretd 也没了, 显式保留 gnome-keyring 存 WiFi/密钥
  services.gnome.gnome-keyring.enable = true;

  programs.niri.enable = true;

  # Qt 程序的主题: Plasma 走后没人管 Qt 外观了, 交给 qt5ct/qt6ct
  # (选项名叫 "qt5ct", 但它同时装 qt5ct 和 qt6ct, 正好对上已有的 ~/.config/qt{5,6}ct)
  qt = {
    enable = true;
    platformTheme = "qt5ct";
  };

  services.xserver.xkb = {
    layout = "cn";
    variant = "";
  };

  # 虚拟机里没有任何打印机(lpstat: 未添加目标), 打印一律走宿主 Mac。
  # cups 常驻只是空转。需要时改回 true 即可。
  services.printing.enable = false;

  # Parallels 打印机共享: 虚拟机里没有共享打印机, prlshprint 会空转吃满一个 CPU 核
  # 并每秒往 journal 刷 "lpstat: No destinations added."。这里关掉。
  systemd.services.prlshprint.enable = false;

  # Parallels guest 进 s2idle 休眠后无法唤醒(日志停在 "PM: suspend entry",
  # 只能硬重启)。封死所有睡眠路径, 手动误触 session 菜单也不会中招。
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # Pinepuccin rice: 图标字体 (waybar/rofi 图标需要 Nerd Font)
  fonts = {
    packages = with pkgs; [
      nerd-fonts.jetbrains-mono
      jetbrains-mono
      noto-fonts-cjk-sans      # JetBrainsMono 没有汉字, 中文必须靠它回退
    ];

    # 全局字体: 通体 JetBrainsMono Nerd Font, 汉字回退到 Noto Sans CJK SC
    # (Propo = 比例间距版, 适合 UI; Mono = 等宽版, 适合终端)
    # 改之前 fc-match sans-serif:lang=zh-cn 会解析到 DejaVu Sans —— 它一个汉字都没有
    fontconfig.defaultFonts = {
      sansSerif = [ "JetBrainsMono Nerd Font Propo" "Noto Sans CJK SC" ];
      serif     = [ "JetBrainsMono Nerd Font Propo" "Noto Sans CJK SC" ];
      monospace = [ "JetBrainsMono Nerd Font Mono" "Noto Sans Mono CJK SC" ];
      emoji     = [ "Noto Color Emoji" ];
    };
  };

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  users.users."bukowski" = {
    isNormalUser = true;
    description = "bukowski";
    extraGroups = [ "networkmanager" "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBlp57FdJybZ5Jt8ZTQae2yJaYe28BAsEppFmT74Hpmk ruijiazhang76@gmail.com"
    ];
    packages = with pkgs; [
      kdePackages.kate
    ];
  };

  # 用的是 Zen Browser(flatpak), ~/.mozilla 从未创建过, 这个 firefox 白占 368M
  # programs.firefox.enable = true;

  nixpkgs.config.allowUnfree = true;

  # 这台机器是 aarch64 虚拟机, GPU 是 virtio-gpu 且宿主没开 venus,
  # 所以 Vulkan 只能拿到 llvmpipe(CPU 软件渲染)。Zed 检测到非硬件 GPU
  # 会弹 "Unsupported GPU" 拒绝启动, 这个变量让它照常跑(代价是渲染吃 CPU)。
  environment.sessionVariables.ZED_ALLOW_EMULATED_GPU = "1";

  environment.systemPackages = with pkgs; [
    foot
    fuzzel
    waybar
    swaybg
    grim
    slurp
    wl-clipboard
    xwayland-satellite
    noctalia   # 桌面外壳(Material You 主题引擎)
    kitty            # 终端(NyxNiri 用它)
    nautilus         # 文件管理器
    easyeffects      # 音频均衡(护眼配置引用)
    starship         # 命令行提示符
    fish             # shell
    fastfetch        # 系统信息
    mpvpaper         # 视频壁纸
    brightnessctl
    wlsunset
    claude-code      # Claude Code CLI
    rofi             # Pinepuccin rice 启动器
    zed-editor       # 编辑器; 可执行文件叫 zeditor 不是 zed
                     # (官方 install.sh 装的通用二进制在 NixOS 上跑不起来, 已删)

    # Plasma 移除后单独装回来的两个 KDE 应用(有 ~/.config/arkrc 和 gwenviewrc)
    kdePackages.ark
    kdePackages.gwenview

    # Plasma 的 systemsettings 移除后, 补齐系统级设置入口
    # (桌面本身的设置在 noctalia 面板里, Mod+I)
    # 五个加起来增量只有 20.2 MiB 下载 / 93 MiB 解压, 装回 Plasma 要 3.4 GB
    # 图标/光标主题: 删 Plasma 时被一起带走了, 但 gtk settings.ini 仍引用着
    # breeze-dark 和 breeze_cursors, 所以装回这两个包 = 精确还原, 零下载
    kdePackages.breeze-icons   # breeze / breeze-dark 图标
    kdePackages.breeze         # breeze_cursors 光标
    adwaita-icon-theme         # GTK 应用的通用图标兜底
    adw-gtk3                   # GTK 主题; noctalia 的 gtk 模板需要一个已存在的主题才肯注入配色

    networkmanagerapplet   # nm-connection-editor: 图形化网络/WiFi 设置
    pavucontrol            # 音频设备切换与逐应用混音
    nwg-look               # GTK 主题/图标/光标/字体
    mission-center         # 系统监视器(替代 ksysguard)
  ];

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };

  system.stateVersion = "26.05";

  # ====== 新增:8G Swap 文件(缓解内存压力导致的 OOM 卡顿) ======
  swapDevices = [
    { device = "/swapfile"; size = 8192; }
  ];

  # ====== 新增:清华二进制缓存(加速下载) ======
  nix.settings = {
    # flakes: 本机配置已迁到 ~/nixos-config/flake.nix, 版本由 flake.lock 锁定。
    # nix-command 同时解锁 nix search / nix shell / nix run 这些新命令。
    experimental-features = [ "nix-command" "flakes" ];

    substituters = [ "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store" "https://cache.nixos.org" ];
    trusted-public-keys = [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrWYbG6s0qGj4kXj0n4O4QfY=" ];

    # 有 10 个 vCPU, 但盘是移动固态: 同时开 10 个构建会把随机 I/O 打爆, 反而更慢
    max-jobs = 4;
    cores = 4;
    keep-derivations = false;
    keep-outputs = false;
  };

  # store 自动瘦身: 每周清理 + 硬链接去重; 盘剩不到 2G 时自动 GC 到 8G
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;
  nix.extraOptions = ''
    min-free = 2147483648
    max-free = 8589934592
  '';

  # ====== 移动固态上跑 VM 的针对性优化 ======
  # 思路: 让工作集变小 + 内存多留给缓存 + 少往慢盘写, 而不是调读写带宽
  # (实测 O_DIRECT 顺序读写 7~11 GB/s, 那是 macOS 宿主页缓存在兜底, 不是盘的真实速度)

  # 内存压缩交换区, 优先级高于 /swapfile(-2), 先压进内存再考虑写慢盘
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  boot.kernel.sysctl = {
    "vm.swappiness" = 180;              # 只有配 zram 才设这么高
    "vm.page-cluster" = 0;              # zram 不需要预读
    "vm.vfs_cache_pressure" = 50;       # 多留 dentry/inode 缓存, store 全是小文件
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;
    "vm.dirty_ratio" = 10;              # 少攒脏页, 避免一次性大回写把 USB 通道打满
    "vm.dirty_background_ratio" = 5;
  };

  fileSystems."/".options = [ "noatime" ];   # 原来是 relatime

  # 虚拟盘的排队交给宿主做, 客户机这层不必再调度一遍
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="0", ATTR{queue/scheduler}="none"
  '';

  boot.tmp.useTmpfs = true;                  # /tmp 走内存(有 zram 兜底)
  boot.tmp.tmpfsSize = "40%";                # 注意: 编译内核这类大构建要 export TMPDIR=/var/tmp

  boot.loader.timeout = 1;                   # 启动 12.2s 里有 5.2s 是引导菜单在等

  services.journald.extraConfig = ''
    SystemMaxUse=200M
    SystemMaxFileSize=50M
  '';

  # ====== 新增:Flatpak(装 Zen Browser 等) ======
  services.flatpak.enable = true;
  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };
}
