{ config, pkgs, ... }:

{
  imports =
    [ ./hardware-configuration.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # /boot 只有 1022M。每个带新内核的世代都要往里塞一份 kernel+initrd(~100M),
  # 按这个 rebuild 频率不设上限迟早撑爆。注意这只限制引导菜单里的条目数,
  # 不删世代本身 —— 删世代是上面 nix.gc 的活。
  boot.loader.systemd-boot.configurationLimit = 10;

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

    # XWayland 上报的物理尺寸是假的(4608x2592 @ 1219x685mm, 算出来 96 DPI),
    # 而 niri 输出实际 Scale=2。classicui 的 XCB 后端默认按 XRandR 那份假尺寸
    # 算 DPI, 于是 X11 客户端(目前只有微信)里的候选框只有应有大小的一半。
    # 关掉它, 改读 xwayland-hidpi-fcitx5 服务设的 Xft.dpi=192。
    # 只影响 XCB 后端; Wayland 后端走 ForceWaylandDPI/EnableFractionalScale,
    # 所以原生 Wayland 程序里的候选框大小不受这一项影响。
    fcitx5.settings.addons.classicui.globalSection = {
      PerScreenDPI = "False";
      Font = "Noto Sans CJK SC 13";
    };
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

  # ====== XWayland: HiDPI + 让 fcitx5 真正连上 X ======
  # 症状: 微信(flatpak, 跑在 XWayland 上)能打出中文, 但看不到候选框。
  # 两个独立成因叠在一起:
  #
  # 1) 候选框根本不出现 —— 一个启动竞态, fcitx5 每次都输
  #    niri 的 xwayland-satellite 是 socket 激活、按需拉起的; fcitx5 由 XDG
  #    autostart 启动(单元 app-org.fcitx.Fcitx5@autostart.service, 生成自
  #    /run/current-system/sw/etc/xdg/autostart/org.fcitx.Fcitx5.desktop)。
  #    两者都只声明 After=graphical-session.target, 彼此没有先后约束。
  #    fcitx5 的 XCB 后端一旦连不上就永久放弃、不重试, 于是从不注册
  #    x11:$DISPLAY 这个 display, XIM_SERVERS 也不会出现在 root window 上。
  #
  #    而微信 4.x 不走 GTK/Qt/XIM 任何一条常规通路 —— 它自己实现了 fcitx 的
  #    DBus 客户端(二进制里能翻出 CreateInputContext / org.fcitx.Fcitx.
  #    InputMethod1 / "x11:" / "wayland:" / XDG_SESSION_TYPE 这些字符串),
  #    按环境拼出 "x11:$DISPLAY" 上报。fcitx5 查无此 display, 该输入上下文
  #    就落在所有 focus group 之外, classicui 选不出绘制后端 -> 候选框无处可画。
  #    但按键处理和上屏走 DBus 直连、不经过 classicui, 所以表现成
  #    "中文能打出来, 就是看不见候选框"。改 GTK_IM_MODULE/QT_IM_MODULE/
  #    XMODIFIERS 对它全是空转, 问题压根不在那一层。
  #
  # 2) 候选框出来了但只有一半大 —— 见上面 classicui.PerScreenDPI 的注释。
  #
  # 下面这个 oneshot 排在 fcitx5 之前: 先主动连一次 X(这一下本身就会触发 niri
  # 把 xwayland-satellite 拉起来), 等它真能应答之后设好 Xft.dpi, 再放 fcitx5
  # 启动 —— 这次它就连得上了。
  #
  systemd.user.services.xwayland-hidpi-fcitx5 = {
    description = "XWayland HiDPI 与 fcitx5 接入 (须在 XWayland 就绪后)";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    before = [ "app-org.fcitx.Fcitx5@autostart.service" ];
    path = with pkgs; [ xrdb coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if [ -z "''${DISPLAY:-}" ]; then
        for s in /tmp/.X11-unix/X*; do
          [ -e "$s" ] || continue
          export DISPLAY=":''${s##*/X}"
          break
        done
      fi
      if [ -z "''${DISPLAY:-}" ]; then
        echo "没有 DISPLAY, 这个会话没有 XWayland, 跳过"
        exit 0
      fi
      for _ in $(seq 1 50); do
        xrdb -query >/dev/null 2>&1 && break
        sleep 0.2
      done
      if ! xrdb -query >/dev/null 2>&1; then
        echo "XWayland ($DISPLAY) 起不来, 跳过"
        exit 0
      fi
      echo "Xft.dpi: 192" | xrdb -merge
      echo "已在 $DISPLAY 上设 Xft.dpi=192"
    '';
  };

  systemd.user.services.xwayland-fcitx-watch = {
    description = "监控 XWayland 重启并自动重连 fcitx5 / 恢复 HiDPI";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    path = with pkgs; [ xrdb coreutils procps fcitx5 dbus ];
    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = 3;
    };
    script = ''
      set -o pipefail
      if [ -z "''${DISPLAY:-}" ]; then
        for s in /tmp/.X11-unix/X*; do
          [ -e "$s" ] || continue
          export DISPLAY=":''${s##*/X}"
          break
        done
      fi
      [ -n "''${DISPLAY:-}" ] || { echo "无 DISPLAY, 等待 10s"; sleep 10; exec "$0"; }
      echo "[watch] 监控 $DISPLAY / fcitx5 X11 连接"
      while true; do
        sleep 2
        if ! xrdb -query >/dev/null 2>&1; then
          continue
        fi
        if busctl --user call org.fcitx.Fcitx5 /controller org.fcitx.Fcitx.Controller1 DebugInfo 2>/dev/null | grep -q 'Group \[x11:'; then
          :
        else
          echo "[watch] 检测到 fcitx5 X11 连接丢失 ($DISPLAY), 执行 fcitx5-remote -x"
          fcitx5-remote -x 2>&1 || true
          sleep 0.5
          echo "Xft.dpi: 192" | xrdb -merge 2>&1 || true
          echo "[watch] 已重连, 候选框应已恢复; 如微信仍不显示, 请重新聚焦微信窗口或重启微信"
        fi
      done
    '';
  };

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
    gh               # GitHub CLI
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
    (pkgs.callPackage ./tools/nix-apps { })  # nix-apps: 应用管理 TUI(本仓库 tools/)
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

  # store 自动瘦身: 定期清理 + 硬链接去重; 盘剩不到 2G 时自动 GC 到 8G
  #
  # 原来是 weekly + 14d, 等于没开: 一天就能 rebuild 十几次(2026-08-04 当天堆了
  # 16 个世代), 全都不满 14 天, 每周那次清理一个也删不掉。实测 store 涨到 19G,
  # 而当前真正需要的闭包只有 8.3G —— 10.7G 全是旧世代和 dead path 占着。
  #
  # 改成 daily + 3d 的滚动窗口。同一天内的世代彼此共享几乎全部 store path,
  # 留几十个也不占地方; 真正吃盘的是 flake.lock 一更新就换一整套 nixpkgs 闭包,
  # 3 天窗口正好把这种切换的代价兜住。
  # 代价: 超过 3 天的世代回不去了。但配置本身在 git 里, 回退走
  # `git checkout <rev> && nixos-rebuild switch --flake .` 更可靠。
  nix.gc = {
    automatic = true;
    dates = "daily";
    options = "--delete-older-than 3d";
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

  # 让 qoderclicn 等按通用 Linux 环境编译的动态链接二进制可以运行。
  programs.nix-ld.enable = true;

  # ====== 新增:Flatpak(装 Zen Browser 等) ======
  services.flatpak.enable = true;
  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };
}
