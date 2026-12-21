{
  config,
  lib,
  pkgs,
  ...
}:
let
  torUid = toString config.ids.uids.tor;

  torBrowserWrapped = pkgs.writeShellApplication {
    name = "tor-browser";
    runtimeInputs = [ pkgs.tor-browser ];
    text = ''
      export MOZ_ENABLE_WAYLAND=1
      export TOR_SKIP_LAUNCH=1
      export TOR_SOCKS_HOST=127.0.0.1
      export TOR_SOCKS_PORT=9050
      export TOR_CONTROL_IPC_PATH=/run/tor/control
      export TOR_CONTROL_COOKIE_AUTH_FILE=/run/tor/control.authcookie
      exec tor-browser "$@"
    '';
  };

  torCheck = pkgs.writeShellApplication {
    name = "tor-check";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gnugrep
      jq
    ];
    text = ''
      if grep -qw 'anon.offline=1' /proc/cmdline; then
        echo "Mode: OFFLINE (airgapped — no virtual NIC, Tor disabled)"
        exit 0
      fi
      echo "Checking Tor connectivity via https://check.torproject.org/api/ip ..."
      curl -fsS --max-time 25 https://check.torproject.org/api/ip | jq .
    '';
  };

  anonWelcome = pkgs.writeShellApplication {
    name = "anon-welcome";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      util-linux
    ];
    text = ''
      clear || true
      mode="TOR-ENFORCED (fail-closed nftables)"
      if grep -qw 'anon.offline=1' /proc/cmdline; then
        mode="OFFLINE AIRGAPPED (no NIC)"
      fi

      cat <<EOF
      ============================================================
        anon-vm — Ephemeral RAM-only Anonymous NixOS Environment
      ============================================================
        Network : $mode
        Root FS : tmpfs (RAM-only — wiped on poweroff)
        User    : anon (unprivileged, no sudo)
        Shortcuts (GUI):
          Super+B        Launch Tor Browser
          Super+Return   New terminal (foot)
          Super+D        App launcher (fuzzel)
          Super+Q        Close window
          Super+Shift+E  Poweroff & wipe VM
        CLI helpers:
          tor-check      Verify Tor exit IP
          poweroff       Shut down & destroy VM
      EOF

      if mountpoint -q /home/anon/shared 2>/dev/null; then
        echo "  Shared  : /home/anon/shared (mounted)"
      fi
      echo "============================================================"
      echo
      exec bash -l
    '';
  };

  waybarStatus = pkgs.writeShellApplication {
    name = "anon-waybar-status";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      systemd
    ];
    text = ''
      if grep -qw 'anon.offline=1' /proc/cmdline; then
        echo '{"text": "ANON | OFFLINE", "class": "offline"}'
      elif systemctl is-active --quiet tor.service; then
        echo '{"text": "ANON | TOR", "class": "tor"}'
      else
        echo '{"text": "ANON | TOR STARTING", "class": "starting"}'
      fi
    '';
  };

  labwcRc = pkgs.writeText "labwc-rc.xml" ''
    <?xml version="1.0"?>
    <labwc_config>
      <theme>
        <cornerRadius>4</cornerRadius>
      </theme>
      <keyboard>
        <default />
        <keybind key="W-Return">
          <action name="Execute" command="foot" />
        </keybind>
        <keybind key="W-b">
          <action name="Execute" command="tor-browser" />
        </keybind>
        <keybind key="W-d">
          <action name="Execute" command="fuzzel" />
        </keybind>
        <keybind key="W-q">
          <action name="Close" />
        </keybind>
        <keybind key="W-S-e">
          <action name="Execute" command="systemctl poweroff" />
        </keybind>
      </keyboard>
    </labwc_config>
  '';

  labwcAutostart = pkgs.writeShellScript "labwc-autostart" ''
    waybar &
    foot -e anon-welcome &
  '';

  labwcMenu = pkgs.writeText "labwc-menu.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <openbox_menu>
      <menu id="root-menu" label="anon-vm">
        <item label="Tor Browser">
          <action name="Execute" command="tor-browser" />
        </item>
        <item label="Terminal (foot)">
          <action name="Execute" command="foot" />
        </item>
        <item label="App Launcher (fuzzel)">
          <action name="Execute" command="fuzzel" />
        </item>
        <item label="File Manager (yazi)">
          <action name="Execute" command="foot -e yazi" />
        </item>
        <separator />
        <item label="Poweroff &amp; Wipe VM">
          <action name="Execute" command="systemctl poweroff" />
        </item>
      </menu>
    </openbox_menu>
  '';

  waybarConfig = pkgs.writeText "waybar-config.json" (
    builtins.toJSON {
      layer = "top";
      position = "top";
      height = 28;
      modules-left = [
        "custom/mode"
      ];
      modules-right = [
        "memory"
        "clock"
      ];
      "custom/mode" = {
        exec = "${waybarStatus}/bin/anon-waybar-status";
        return-type = "json";
        interval = 5;
      };
      memory = {
        format = "RAM {used:0.1f}G/{total:0.1f}G";
        interval = 5;
      };
      clock = {
        format = "{:%Y-%m-%d %H:%M UTC}";
      };
    }
  );

  waybarStyle = pkgs.writeText "waybar-style.css" ''
    * {
      font-family: monospace;
      font-size: 13px;
      min-height: 0;
    }
    window#waybar {
      background: #181825;
      color: #cdd6f4;
      border-bottom: 1px solid #313244;
    }
    #custom-mode, #memory, #clock {
      padding: 0 12px;
    }
    #custom-mode.tor {
      background: #7c3aed;
      color: #ffffff;
      font-weight: bold;
    }
    #custom-mode.offline {
      background: #d97706;
      color: #11111b;
      font-weight: bold;
    }
    #custom-mode.starting {
      background: #45475a;
      color: #f9e2af;
      font-weight: bold;
    }
  '';

  labwcSession = pkgs.writeShellApplication {
    name = "anon-labwc-session";
    runtimeInputs = with pkgs; [
      coreutils
      labwc
    ];
    text = ''
      mkdir -p "$HOME/.config/labwc" "$HOME/.config/waybar"
      ln -sfn ${labwcRc} "$HOME/.config/labwc/rc.xml"
      ln -sfn ${labwcAutostart} "$HOME/.config/labwc/autostart"
      ln -sfn ${labwcMenu} "$HOME/.config/labwc/menu.xml"
      ln -sfn ${waybarConfig} "$HOME/.config/waybar/config"
      ln -sfn ${waybarStyle} "$HOME/.config/waybar/style.css"
      export XDG_CURRENT_DESKTOP=wlroots
      export WLR_NO_HARDWARE_CURSORS=1
      exec labwc
    '';
  };
in
{
  # Ephemeral RAM-only root + read-only isolated SquashFS /nix/store.
  fileSystems."/" = lib.mkDefault {
    device = "none";
    fsType = "tmpfs";
    options = [
      "defaults"
      "size=50%"
      "mode=755"
    ];
  };

  fileSystems."/nix/store" = lib.mkDefault {
    device = "/dev/vda";
    fsType = "squashfs";
    options = [ "ro" ];
    neededForBoot = true;
  };

  boot = {
    loader.grub.enable = false;
    initrd.availableKernelModules = [
      "virtio_pci"
      "virtio_blk"
      "virtio_net"
      "virtio_console"
      "virtio_gpu"
      "9p"
      "9pnet_virtio"
      "squashfs"
    ];
    kernelParams = [
      "ipv6.disable=1"
      "quiet"
    ];
    kernel.sysctl = {
      "kernel.kptr_restrict" = 2;
      "kernel.dmesg_restrict" = 1;
      "kernel.yama.ptrace_scope" = 1;
      "kernel.unprivileged_bpf_disabled" = 1;
      "net.core.bpf_jit_harden" = 2;
      "fs.suid_dumpable" = 0;
      "kernel.sysrq" = 0;
      "net.ipv4.conf.all.route_localnet" = 1;
      "net.ipv4.conf.default.route_localnet" = 1;
    };
  };

  # Generic, non-identifying guest identity.
  networking = {
    hostName = "anon";
    enableIPv6 = false;
    useDHCP = true;
    nameservers = [ "127.0.0.1" ];
    dhcpcd.extraConfig = "nohook resolv.conf";
    firewall.enable = false;
    nftables = {
      enable = true;
      tables = {
        anon-tor-nat = {
          family = "ip";
          content = ''
            chain output {
              type nat hook output priority -100; policy accept;

              # Never redirect Tor's own traffic.
              meta skuid ${torUid} return

              # Redirect all DNS (including 127.0.0.1:53 from /etc/resolv.conf) to Tor DNSPort.
              udp dport 53 dnat to 127.0.0.1:9053
              tcp dport 53 dnat to 127.0.0.1:9053

              # Never redirect other loopback traffic (SOCKS5 :9050, TransPort :9040, etc.).
              oifname "lo" return
              ip daddr 127.0.0.0/8 return

              # Redirect .onion virtual addresses (10.192.0.0/10) to Tor TransPort.
              ip daddr 10.192.0.0/10 ip protocol tcp dnat to 127.0.0.1:9040

              # Do not redirect private/LAN/Tailscale ranges so filter output drops them.
              ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16 } return

              # Redirect all remaining TCP traffic through Tor TransPort.
              ip protocol tcp dnat to 127.0.0.1:9040
            }
          '';
        };

        anon-tor = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority 0; policy drop;
              iifname "lo" accept
              ct state established,related accept
            }

            chain forward {
              type filter hook forward priority 0; policy drop;
            }

            chain output {
              type filter hook output priority 0; policy drop;

              # Loopback (includes NAT-redirected TransPort/DNSPort and SOCKS5).
              oifname "lo" accept
              ip daddr 127.0.0.1 tcp dport 9040 accept
              ip daddr 127.0.0.1 udp dport 9053 accept
              ip daddr 127.0.0.1 tcp dport 9053 accept
              ct state established,related accept

              # DHCP lease acquisition on virtual NIC.
              udp sport 68 udp dport 67 accept

              # Tor daemon may only connect to public TCP endpoints (never LAN/Tailscale).
              meta skuid ${torUid} ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } drop
              meta skuid ${torUid} tcp dport 1-65535 accept
            }
          '';
        };
      };
    };
  };

  time.timeZone = "UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # No Nix daemon, no persistent logs, no SSH server.
  nix.enable = false;
  services.journald.settings.Journal.Storage = "volatile";
  documentation.enable = false;

  # Tor daemon with SOCKS5 (:9050), TransPort (:9040), DNSPort (:9053), and control socket.
  services.tor = {
    enable = true;
    openFirewall = false;
    controlSocket.enable = true;
    client = {
      enable = true;
      transparentProxy.enable = true;
      dns.enable = true;
    };
    settings = {
      AutomapHostsOnResolve = true;
      VirtualAddrNetworkIPv4 = "10.192.0.0/10";
      CookieAuthentication = true;
      CookieAuthFile = "/run/tor/control.authcookie";
      CookieAuthFileGroupReadable = true;
      Sandbox = true;
    };
  };

  systemd.services.tor.unitConfig.ConditionKernelCommandLine = "!anon.offline=1";

  # Unprivileged guest user (no wheel/sudo so guest apps cannot tamper with nftables).
  users.mutableUsers = false;
  users.allowNoPasswordLogin = true;
  users.users.anon = {
    isNormalUser = true;
    uid = 1000;
    hashedPassword = "";
    extraGroups = [
      "video"
      "tor"
    ];
  };
  security.sudo.enable = false;
  security.polkit = {
    enable = true;
    extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (
          subject.user == "anon" &&
          (action.id == "org.freedesktop.login1.power-off" ||
            action.id == "org.freedesktop.login1.power-off-multiple-sessions")
        ) {
          return polkit.Result.YES;
        }
      });
    '';
  };

  # Wayland GUI session via greetd + labwc (active on graphical.target).
  hardware.graphics.enable = true;
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${labwcSession}/bin/anon-labwc-session";
        user = "anon";
      };
    };
  };

  # Headless serial console autologin as unprivileged user `anon`.
  systemd.services."serial-getty@ttyS0" = {
    overrideStrategy = "asDropin";
    serviceConfig.ExecStart = [
      ""
      "@${pkgs.util-linux}/sbin/agetty agetty --login-program ${pkgs.shadow}/bin/login --autologin anon --noclear --keep-baud 115200,38400,9600 %I $TERM"
    ];
  };

  # Opt-in host directory share (only when host CLI passes --share / --share-rw).
  systemd.services.anon-share = {
    description = "Mount opt-in 9p host shared directory";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionKernelCommandLine = "anon.share=1";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      mkdir -p /home/anon/shared
      chown anon:users /home/anon/shared
      ${pkgs.util-linux}/bin/mount -t 9p -o trans=virtio,version=9p2000.L,msize=104857600 hostshare /home/anon/shared
    '';
  };

  fonts.packages = with pkgs; [
    dejavu_fonts
    noto-fonts
  ];

  environment.systemPackages = with pkgs; [
    torBrowserWrapped
    torCheck
    anonWelcome
    foot
    fuzzel
    waybar
    zathura
    imv
    yazi
    curl
    xh
    jq
    ripgrep
    fd
    vim
    git
    file
    exiftool
  ];

  system.stateVersion = "26.05";
}
