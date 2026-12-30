{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../../lib/identity.nix;
  cfg = config.workstation;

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
  options.workstation = {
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
  };

  config = lib.mkMerge [
    {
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

      # Enable I2C for DDC/CI hardware brightness control on external monitors via PowerDevil.
      hardware.i2c.enable = lib.mkDefault true;
      users.users.${identity.username}.extraGroups = [
        "i2c"
        "scanner"
        "lp"
        "gamemode"
      ];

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
    }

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

      # Rootless Podman uses a per-user store not touched by system podman-prune.
      systemd.user.services.podman-prune = {
        description = "Prune rootless Podman resources";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.podman}/bin/podman system prune --force --filter until=168h";
          IOSchedulingClass = "idle";
          Nice = 19;
        };
      };

      systemd.user.timers.podman-prune = {
        description = "Weekly rootless Podman prune";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "weekly";
          Persistent = true;
          RandomizedDelaySec = "45m";
        };
      };

      environment.systemPackages = [ pkgs.podman-compose ];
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
  ];
}
