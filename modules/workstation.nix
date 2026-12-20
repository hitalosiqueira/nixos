{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
  cfg = config.workstation;

  syshealth = pkgs.writeShellApplication {
    name = "syshealth";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnugrep
      openssh
      procps
      systemd
      util-linux
    ];
    text = ''
      FULL=0
      VAULT=0
      DECK=0
      PHONE=0
      for arg in "$@"; do
        case "$arg" in
          --full) FULL=1 ;;
          --vault) VAULT=1 ;;
          --deck) DECK=1 ;;
          --phone) PHONE=1 ;;
          --all)
            FULL=1
            VAULT=1
            DECK=1
            PHONE=1
            ;;
          -h|--help)
            cat <<'EOF'
      Usage: syshealth [--full] [--vault] [--deck] [--phone] [--all]

      Read-only fleet & workstation health summary (kernel, Secure Boot, swap/zram,
      systemd units, backup timers, Syncthing freshness, Tailscale, and disk usage).

      Options:
        --full    Also check fwupdmgr updates and recent Restic snapshots (uses sudo)
        --vault   Also query vault server health over SSH
        --deck    Also query Steam Deck health over SSH via 'deck status'
        --phone   Also query Pixel phone health via 'phone status'
        --all     Enable --full, --vault, --deck, and --phone
      EOF
            exit 0
            ;;
          *)
            echo "Unknown option: $arg (use --help)" >&2
            exit 1
            ;;
        esac
      done

      section() {
        printf '\n=== %s ===\n' "$1"
      }

      section "Host & Kernel"
      printf 'Host:    %s\n' "$(uname -n)"
      BOOTED_KERNEL="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
      CURRENT_KERNEL="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
      printf 'Booted:  %s\n' "$(uname -r)"
      if [ -n "$BOOTED_KERNEL" ] && [ -n "$CURRENT_KERNEL" ] && [ "$BOOTED_KERNEL" != "$CURRENT_KERNEL" ]; then
        printf 'Status:  WARNING - kernel updated; reboot required\n'
      else
        printf 'Status:  OK (up to date)\n'
      fi

      section "Secure Boot & TPM2"
      BOOTCTL_OUT="$(bootctl status 2>/dev/null || true)"
      if ! printf '%s\n' "$BOOTCTL_OUT" | grep -E 'Secure Boot:|TPM2 Support:|Measured UKI:|Measured OS:'; then
        echo "bootctl status unavailable"
      fi

      section "Memory & Swap"
      free -h
      echo ""
      swapon --show
      if swapon --show=NAME --noheadings | grep -qv '^/dev/zram'; then
        printf 'WARNING: Non-zram disk swap is active!\n'
      fi
      zramctl 2>/dev/null || true

      section "Failed Systemd Units"
      systemctl --failed --no-pager --no-legend || true
      FAILED_COUNT="$(systemctl --failed --no-legend | wc -l)"
      if [ "$FAILED_COUNT" -eq 0 ]; then
        echo "OK (0 failed units)"
      fi

      section "Core Services"
      for svc in tailscaled usbguard boltd earlyoom smartd pcscd fwupd systemd-resolved syncthing; do
        printf '%-20s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
      done

      section "Timers (Backups & Maintenance)"
      systemctl list-timers --all --no-pager | grep -E 'NEXT|restic|workstation-backup|nix-gc|podman-prune|fstrim' || true
      for unit in restic-backups-workstation.service workstation-backup-check.service; do
        if systemctl cat "$unit" >/dev/null 2>&1; then
          RESULT="$(systemctl show "$unit" -p Result --value 2>/dev/null || true)"
          printf '%-36s last result: %s\n' "$unit" "$RESULT"
        fi
      done

      section "Syncthing & Harvest Freshness"
      NOW_EPOCH="$(date +%s)"
      DECK_STAMP="/home/${identity.username}/Sync/steamdeck/.last-harvest"
      if [ -f "$DECK_STAMP" ]; then
        STAMP_EPOCH="$(stat -c %Y "$DECK_STAMP" 2>/dev/null || echo 0)"
        AGE_H=$(( (NOW_EPOCH - STAMP_EPOCH) / 3600 ))
        printf 'Steam Deck harvest: %dh ago (%s)\n' "$AGE_H" "$(date -d "@$STAMP_EPOCH" '+%Y-%m-%d %H:%M')"
      else
        echo "Steam Deck harvest: stamp not found ($DECK_STAMP)"
      fi
      PIXEL_DIR="/home/${identity.username}/Sync/pixel"
      if [ -d "$PIXEL_DIR" ]; then
        PIXEL_COUNT="$(find "$PIXEL_DIR" -mindepth 1 -maxdepth 2 2>/dev/null | wc -l)"
        printf 'Pixel sync dir:     %s (%s entries)\n' "$PIXEL_DIR" "$PIXEL_COUNT"
      fi

      section "Disk Usage"
      df -h / /boot 2>/dev/null || df -h /

      if [ -d /sys/class/power_supply/BAT0 ]; then
        section "Battery"
        BAT_CAP="$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo '?')"
        BAT_STAT="$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo '?')"
        printf 'Charge:  %s%% (%s)\n' "$BAT_CAP" "$BAT_STAT"
        if [ -r /sys/class/power_supply/BAT0/charge_types ]; then
          printf 'Mode:    %s\n' "$(cat /sys/class/power_supply/BAT0/charge_types)"
        fi
      fi

      section "Tailscale"
      if command -v tailscale >/dev/null 2>&1; then
        tailscale status 2>&1 || true
      else
        echo "tailscale not installed"
      fi

      if [ "$FULL" -eq 1 ]; then
        section "Firmware Updates (fwupdmgr)"
        if command -v fwupdmgr >/dev/null 2>&1; then
          fwupdmgr get-updates 2>&1 || true
        else
          echo "fwupdmgr not installed"
        fi

        section "Recent Workstation Restic Snapshots (sudo)"
        if [ -x /run/current-system/sw/bin/restic-workstation ]; then
          /run/wrappers/bin/sudo /run/current-system/sw/bin/restic-workstation snapshots --latest 3 || true
        else
          echo "restic-workstation not configured on this host"
        fi
      fi
      if [ "$VAULT" -eq 1 ]; then
        section "Vault Server (SSH)"
        ssh -o ConnectTimeout=5 -o BatchMode=yes vault '
          echo "Uptime:  $(uptime -p)"
          BK="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
          CK="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
          if [ -n "$BK" ] && [ -n "$CK" ] && [ "$BK" != "$CK" ]; then
            echo "Kernel:  WARNING - reboot required"
          else
            echo "Kernel:  OK ($(uname -r))"
          fi
          echo "Disk /:  $(df -h / --output=used,size,pcent | tail -n 1 | tr -s " ")"
          for svc in vaultwarden caddy tailscaled syncthing smartd; do
            if systemctl cat "$svc.service" >/dev/null 2>&1; then
              printf "%-16s %s\n" "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
            fi
          done
        ' || echo "Unable to reach vault over SSH"
      fi
      if [ "$DECK" -eq 1 ]; then
        section "Steam Deck"
        if command -v deck >/dev/null 2>&1; then
          deck status || true
        else
          echo "deck CLI not found on PATH"
        fi
      fi
      if [ "$PHONE" -eq 1 ]; then
        section "Pixel Phone"
        if command -v phone >/dev/null 2>&1; then
          phone status || true
        else
          echo "phone CLI not found on PATH"
        fi
      fi
    '';
  };

  sddmSyncKwinOutputs = pkgs.writeShellApplication {
    name = "sddm-sync-kwin-outputs";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      SRC="/home/${identity.username}/.config/kwinoutputconfig.json"
      DST="/var/lib/sddm/.config/kwinoutputconfig.json"
      if [ ! -f "$SRC" ] || [ -L "$SRC" ]; then
        echo "Refusing to sync missing or symlinked $SRC" >&2
        exit 1
      fi
      install -D -m 644 -o sddm -g sddm "$SRC" "$DST"
    '';
  };

  batteryMode = pkgs.writeShellApplication {
    name = "battery-mode";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      BAT_DIR="/sys/class/power_supply/BAT0"
      CHARGE_TYPES="$BAT_DIR/charge_types"
      CONSERVATION_FILE="/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode"

      usage() {
        cat <<'EOF'
      Usage: battery-mode [status | conservation | full]

      Inspect or toggle laptop battery charge conservation mode (~80% Long_Life vs 100% Standard).
      Changing mode requires root (run with sudo).
      EOF
      }

      cmd="''${1:-status}"
      case "$cmd" in
        -h|--help)
          usage
          exit 0
          ;;
        status)
          if [ ! -d "$BAT_DIR" ]; then
            echo "No battery found at $BAT_DIR"
            exit 1
          fi
          cap="$(cat "$BAT_DIR/capacity" 2>/dev/null || echo '?')"
          st="$(cat "$BAT_DIR/status" 2>/dev/null || echo '?')"
          printf 'Battery: %s%% (%s)\n' "$cap" "$st"
          if [ -r "$CHARGE_TYPES" ]; then
            printf 'Mode:    %s\n' "$(cat "$CHARGE_TYPES")"
          elif [ -r "$CONSERVATION_FILE" ]; then
            printf 'Conservation mode: %s\n' "$(cat "$CONSERVATION_FILE")"
          else
            echo "Mode:    unsupported on this hardware"
          fi
          ;;
        conservation|long-life|80)
          if [ -w "$CHARGE_TYPES" ]; then
            printf 'Long_Life\n' > "$CHARGE_TYPES"
            printf 'Set %s -> %s\n' "$CHARGE_TYPES" "$(cat "$CHARGE_TYPES")"
          elif [ -w "$CONSERVATION_FILE" ]; then
            printf '1\n' > "$CONSERVATION_FILE"
            echo "Enabled Lenovo conservation mode (~80%)"
          else
            echo "Cannot write battery mode (run with sudo, or hardware unsupported)." >&2
            exit 1
          fi
          ;;
        full|standard|100)
          if [ -w "$CHARGE_TYPES" ]; then
            printf 'Standard\n' > "$CHARGE_TYPES"
            printf 'Set %s -> %s\n' "$CHARGE_TYPES" "$(cat "$CHARGE_TYPES")"
          elif [ -w "$CONSERVATION_FILE" ]; then
            printf '0\n' > "$CONSERVATION_FILE"
            echo "Disabled Lenovo conservation mode (100% Standard)"
          else
            echo "Cannot write battery mode (run with sudo, or hardware unsupported)." >&2
            exit 1
          fi
          ;;
        *)
          echo "Unknown command: $cmd (use --help)" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  imports = [
    ./common.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.lanzaboote.nixosModules.lanzaboote
  ];

  options.workstation = {
    yubikey.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable YubiKey PAM U2F authentication, pcscd, and auto-lock on removal.";
    };

    laptop = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable laptop power management, thermald, touchpad support, and lid-switch suspend.";
      };

      batteryConservation.enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable hardware battery conservation mode (Long_Life ~80% charge cap via BAT* charge_types) and install the battery-mode CLI helper.";
      };
    };

    audio.noiseCancellation.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose a zero-idle-CPU PipeWire RNNoise virtual microphone ('Noise Canceling Microphone').";
    };

    gpu = lib.mkOption {
      type = lib.types.enum [
        "none"
        "intel"
        "amd"
        "nvidia"
        "nvidia-open"
      ];
      default = "none";
      description = "Optional GPU driver and hardware acceleration profile.";
    };

    containers.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable rootless Podman with Docker CLI compatibility and podman-compose.";
    };

    secureBoot = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable UEFI Secure Boot signing via lanzaboote (requires /var/lib/sbctl keys or autoProvision).";
      };

      lockdown = lib.mkOption {
        type = lib.types.enum [
          "none"
          "integrity"
          "confidentiality"
        ];
        default = "none";
        description = "Optional Linux kernel lockdown mode to enforce when Secure Boot is enabled (integrity/confidentiality require a custom-built kernel with signed modules, since stock nixpkgs kernels leave CONFIG_MODULE_SIG_KEY empty).";
      };

      autoProvision = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Automatically generate /var/lib/sbctl keys and prepare systemd-boot auto-enrollment (with Microsoft keys) on first boot. Disable after enrollment for strict allowUnsigned = false.";
      };
    };

    usbguard = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable USBGuard to block newly inserted unknown USB devices while allowing boot-time devices.";
      };

      rules = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional USBGuard rules appended to the default YubiKey and USB hub allow rules.";
      };
    };

    syncthing = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Syncthing for bidirectional file/save sync over Tailscale (GUI bound to 127.0.0.1:8384).";
      };

      dataDir = lib.mkOption {
        type = lib.types.str;
        default = "/home/${identity.username}/Sync";
        description = "Default Syncthing data directory.";
      };
    };

    steamdeck.deskflow.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow Deskflow KVM & clipboard sharing (TCP 24800) over Tailscale only.";
    };

    kdeconnect = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable KDE Connect for phone notifications, clipboard, and file sharing (TCP/UDP 1714-1764).";
      };

      tailscaleOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Restrict KDE Connect firewall ports (1714-1764) to the Tailscale interface instead of opening them on all interfaces.";
      };
    };

    phoneWebcam.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable v4l2loopback (/dev/video10, 'Pixel Webcam') for using an Android phone as a Linux webcam via scrcpy.";
    };
  };

  config = lib.mkMerge [
    {
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        users.${identity.username} = import ../home-manager;
        extraSpecialArgs = { inherit inputs; };
      };

      hardware.bluetooth = {
        enable = true;
        powerOnBoot = true;
        settings = {
          General = {
            Experimental = true;
            FastConnectable = true;
          };
          Policy = {
            AutoEnable = true;
          };
        };
      };

      programs.gnupg.agent = {
        enable = true;
        enableSSHSupport = false;
      };

      # Select internationalisation properties.
      i18n.defaultLocale = "en_US.UTF-8";

      i18n.extraLocaleSettings = lib.genAttrs [
        "LC_ADDRESS"
        "LC_IDENTIFICATION"
        "LC_MEASUREMENT"
        "LC_MONETARY"
        "LC_NAME"
        "LC_NUMERIC"
        "LC_PAPER"
        "LC_TELEPHONE"
        "LC_TIME"
      ] (_: "pt_PT.UTF-8");

      # Enable the X11 windowing system.
      services.xserver.enable = true;

      # Enable the KDE Plasma Desktop Environment.
      services.displayManager.sddm = {
        enable = true;
        wayland = {
          enable = lib.mkDefault true;
          compositor = lib.mkDefault "kwin";
        };
      };
      services.desktopManager.plasma6.enable = true;

      # Enable I2C for DDC/CI hardware brightness control on external monitors via PowerDevil.
      hardware.i2c.enable = lib.mkDefault true;
      users.users.${identity.username}.extraGroups = [
        "i2c"
        "scanner"
        "lp"
        "gamemode"
      ];

      # Use native Wayland for Chromium/Brave and Electron apps on Wayland sessions.
      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
      };

      # Declarative system fonts and fontconfig defaults (Nerd Fonts for terminal/editor icons).
      fonts = {
        packages = with pkgs; [
          inter
          roboto
          liberation_ttf
          noto-fonts
          noto-fonts-cjk-sans
          noto-fonts-color-emoji
          nerd-fonts.jetbrains-mono
          nerd-fonts.meslo-lg
        ];
        fontconfig = {
          antialias = true;
          hinting = {
            enable = true;
            style = "slight";
            autohint = false;
          };
          subpixel = {
            rgba = "rgb";
            lcdfilter = "default";
          };
          defaultFonts = {
            sansSerif = [
              "Inter"
              "Noto Sans"
            ];
            serif = [
              "Noto Serif"
            ];
            monospace = [
              "JetBrainsMono Nerd Font"
              "MesloLGS Nerd Font"
            ];
            emoji = [ "Noto Color Emoji" ];
          };
          localConf = ''
            <?xml version="1.0"?>
            <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
            <fontconfig>
              <match target="pattern">
                <test qual="any" name="family"><string>Segoe UI</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>Helvetica Neue</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>SF Pro Text</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>SF Pro Display</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>-apple-system</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>BlinkMacSystemFont</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
            </fontconfig>
          '';
        };
      };

      # Configure keymap in X11
      services.xserver.xkb = {
        layout = "us";
        variant = "";
        options = "caps:ctrl_modifier";
      };

      # Make zsh the default shell
      programs.zsh.enable = true;
      users.defaultUserShell = pkgs.zsh;

      # Enable CUPS printing (with Gutenprint drivers) and driverless eSCL/WSD scanning.
      services.printing = {
        enable = true;
        drivers = [ pkgs.gutenprint ];
      };

      hardware.sane = {
        enable = lib.mkDefault true;
        extraBackends = [ pkgs.sane-airscan ];
      };

      # Enable GameMode for local gaming and streaming performance tuning.
      programs.gamemode = {
        enable = lib.mkDefault true;
        settings.general.renice = 10;
      };

      # Enable LVFS firmware updates.
      services.fwupd.enable = true;

      # Authorize Thunderbolt devices via boltd (integrates with KDE Plasma System Settings).
      services.hardware.bolt.enable = lib.mkDefault true;

      # Block kexec kernel replacement, unencrypted hibernation, and Magic SysRq keyboard triggers.
      security.protectKernelImage = lib.mkDefault true;
      boot.kernel.sysctl."kernel.sysrq" = lib.mkDefault 0;

      # Proactively kill runaway processes before the desktop freezes under OOM pressure.
      services.earlyoom.enable = lib.mkDefault true;

      # Enable sound with pipewire.
      services.pulseaudio.enable = false;
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
        extraConfig.pipewire = lib.mkIf cfg.audio.noiseCancellation.enable {
          "99-input-denoising" = {
            "context.modules" = [
              {
                name = "libpipewire-module-filter-chain";
                args = {
                  "node.description" = "Noise Canceling Microphone";
                  "media.name" = "Noise Canceling Microphone";
                  "filter.graph" = {
                    nodes = [
                      {
                        type = "ladspa";
                        name = "rnnoise";
                        plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so";
                        label = "noise_suppressor_mono";
                        control = {
                          "VAD Threshold (%)" = 50.0;
                          "VAD Grace Period (ms)" = 200;
                          "Retroactive VAD Grace (ms)" = 0;
                        };
                      }
                    ];
                  };
                  "capture.props" = {
                    "node.name" = "capture.rnnoise_source";
                    "node.passive" = true;
                    "audio.rate" = 48000;
                  };
                  "playback.props" = {
                    "node.name" = "rnnoise_source";
                    "media.class" = "Audio/Source";
                    "audio.rate" = 48000;
                  };
                };
              }
            ];
          };
        };
      };

      # Allow unfree packages
      nixpkgs.config.allowUnfree = true;

      environment.systemPackages = with pkgs; [
        wl-clipboard
        openssl
        scrcpy
        android-tools
        age
        sops
        ssh-to-age
        sbctl
        syshealth
      ];

      nixpkgs.overlays = [
        inputs.antigravity-nix.overlays.default
      ];

      # Managed Brave policies (Brave reads /etc/brave/policies/managed, not /etc/chromium).
      environment.etc."brave/policies/managed/default.json".text = builtins.toJSON {
        BraveRewardsDisabled = true;
        BraveWalletDisabled = true;
        BraveVPNDisabled = 1;
        BraveAIChatEnabled = false;
        BraveNewsDisabled = true;
        BraveStatsPingEnabled = false;
        BraveP3AEnabled = false;
        MetricsReportingEnabled = false;
        PasswordManagerEnabled = false;
        AutofillAddressEnabled = false;
        AutofillCreditCardEnabled = false;
        DnsOverHttpsMode = "off";
        WebRtcIPHandling = "disable_non_proxied_udp";
        DefaultBrowserSettingEnabled = false;
      };
    }

    (lib.mkIf cfg.yubikey.enable {
      services.udev.packages = [ pkgs.yubikey-personalization ];
      services.udev.extraRules = ''
        ACTION=="remove",\
         ENV{ID_BUS}=="usb",\
         ENV{ID_MODEL_ID}=="0407",\
         ENV{ID_VENDOR_ID}=="1050",\
         ENV{ID_VENDOR}=="Yubico",\
         RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
      '';

      security.pam = {
        u2f = {
          enable = true;
          settings.cue = true;
        };
        services = {
          # Require password at initial login (SDDM includes `login`) so
          # pam_kwallet5 receives it and unlocks kdewallet automatically.
          login.u2f.enable = false;
          sddm.u2f.enable = false;
          sudo.u2f.enable = true;
          kde.u2f.enable = true;
          polkit-1.u2f.enable = true;
        };
      };
      services.pcscd.enable = true;

      environment.systemPackages = [ pkgs.pam_u2f ];
    })

    (lib.mkIf
      (config.services.displayManager.sddm.enable && config.services.desktopManager.plasma6.enable)
      {
        systemd.paths.sddm-sync-kwin-outputs = {
          description = "Watch Plasma KWin output configuration for SDDM sync";
          wantedBy = [ "multi-user.target" ];
          pathConfig = {
            PathChanged = "/home/${identity.username}/.config/kwinoutputconfig.json";
            Unit = "sddm-sync-kwin-outputs.service";
          };
        };

        systemd.services.sddm-sync-kwin-outputs = {
          description = "Sync Plasma KWin multi-monitor layout to SDDM";
          wantedBy = [ "multi-user.target" ];
          unitConfig.ConditionPathExists = "/home/${identity.username}/.config/kwinoutputconfig.json";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe sddmSyncKwinOutputs;
            NoNewPrivileges = true;
            PrivateTmp = true;
            PrivateDevices = true;
            PrivateNetwork = true;
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            ReadWritePaths = [ "/var/lib/sddm/.config" ];
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            SystemCallArchitectures = "native";
          };
        };
      }
    )

    (lib.mkIf cfg.laptop.enable {
      services.power-profiles-daemon.enable = lib.mkDefault true;
      services.upower = {
        enable = lib.mkDefault true;
        criticalPowerAction = lib.mkDefault "PowerOff";
      };
      services.libinput.enable = lib.mkDefault true;
      services.thermald.enable = lib.mkDefault config.hardware.cpu.intel.updateMicrocode;
      services.logind.settings.Login = {
        HandleLidSwitch = lib.mkDefault "suspend";
        HandleLidSwitchDocked = lib.mkDefault "ignore";
        HandleLidSwitchExternalPower = lib.mkDefault "suspend";
      };
    })

    (lib.mkIf (cfg.laptop.enable && cfg.laptop.batteryConservation.enable) {
      services.udev.extraRules = ''
        SUBSYSTEM=="power_supply", KERNEL=="BAT*", ATTR{charge_types}=="*Long_Life*", ATTR{charge_types}="Long_Life"
      '';
      environment.systemPackages = [ batteryMode ];
    })

    (lib.mkIf cfg.containers.enable {
      virtualisation.containers.enable = true;
      virtualisation.podman = {
        enable = true;
        dockerCompat = true;
        defaultNetwork.settings.dns_enabled = true;
        autoPrune = {
          enable = true;
          dates = "weekly";
        };
      };

      systemd.user.sockets.podman.wantedBy = [ "sockets.target" ];

      environment.systemPackages = [ pkgs.podman-compose ];
    })

    (lib.mkIf cfg.secureBoot.enable {
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
      boot.kernelParams = lib.optional (
        cfg.secureBoot.lockdown != "none"
      ) "lockdown=${cfg.secureBoot.lockdown}";
      boot.lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        configurationLimit = lib.mkDefault 10;
        settings.editor = lib.mkDefault false;
        autoGenerateKeys.enable = cfg.secureBoot.autoProvision;
        autoEnrollKeys = {
          enable = cfg.secureBoot.autoProvision;
          autoReboot = false;
          includeMicrosoftKeys = true;
        };
      };
      security.tpm2 = {
        enable = true;
        pkcs11.enable = true;
        tctiEnvironment.enable = true;
      };
      users.users.${identity.username}.extraGroups = [ "tss" ];
    })

    (lib.mkIf cfg.usbguard.enable {
      services.usbguard = {
        enable = true;
        dbus.enable = true;
        presentControllerPolicy = "allow";
        presentDevicePolicy = "allow";
        implicitPolicyTarget = "block";
        IPCAllowedUsers = [
          "root"
          identity.username
        ];
        rules = lib.concatStringsSep "\n" (
          lib.filter (s: s != "") [
            # Allow single-interface and multi-TT USB hubs (devices behind hubs are still evaluated individually).
            "allow with-interface equals { 09:00:* }"
            "allow with-interface equals { 09:00:* 09:00:* }"
            (lib.optionalString cfg.yubikey.enable "allow id 1050:0407")
            cfg.usbguard.rules
          ]
        );
      };
    })

    (lib.mkIf (cfg.gpu == "intel") {
      hardware.graphics = {
        enable = true;
        extraPackages = with pkgs; [
          intel-media-driver
          vpl-gpu-rt
        ];
      };
    })

    (lib.mkIf (cfg.gpu == "amd") {
      hardware.graphics = {
        enable = true;
        enable32Bit = true;
      };
      services.xserver.videoDrivers = [ "amdgpu" ];
    })

    (lib.mkIf (cfg.gpu == "nvidia" || cfg.gpu == "nvidia-open") {
      hardware.graphics.enable = true;
      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.nvidia = {
        modesetting.enable = true;
        open = cfg.gpu == "nvidia-open";
        nvidiaSettings = true;
        powerManagement.enable = lib.mkDefault true;
      };
    })

    (lib.mkIf cfg.syncthing.enable {
      services.syncthing = {
        enable = true;
        user = identity.username;
        group = "users";
        inherit (cfg.syncthing) dataDir;
        configDir = "/home/${identity.username}/.config/syncthing";
        guiAddress = "127.0.0.1:8384";
        openDefaultPorts = false;
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.syncthing.dataDir} 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/steamdeck 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/pixel 0750 ${identity.username} users -"
      ];

      networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
        allowedTCPPorts = [ 22000 ];
        allowedUDPPorts = [ 22000 ];
      };
    })

    (lib.mkIf cfg.steamdeck.deskflow.enable {
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        24800
      ];
    })

    (lib.mkIf (cfg.kdeconnect.enable && !cfg.kdeconnect.tailscaleOnly) {
      programs.kdeconnect.enable = true;
    })

    (lib.mkIf (cfg.kdeconnect.enable && cfg.kdeconnect.tailscaleOnly) {
      environment.systemPackages = [ pkgs.kdePackages.kdeconnect-kde ];
      networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
        allowedTCPPortRanges = [
          {
            from = 1714;
            to = 1764;
          }
        ];
        allowedUDPPortRanges = [
          {
            from = 1714;
            to = 1764;
          }
        ];
      };
    })

    (lib.mkIf cfg.phoneWebcam.enable {
      boot = {
        extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
        kernelModules = [ "v4l2loopback" ];
        extraModprobeConfig = ''
          options v4l2loopback devices=1 video_nr=10 card_label="Pixel Webcam" exclusive_caps=1
        '';
      };
      users.users.${identity.username}.extraGroups = [ "video" ];
    })
  ];
}
