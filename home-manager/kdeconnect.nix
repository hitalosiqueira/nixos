{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.kdeconnect;

  kdeconnectSyncPeers = pkgs.writeShellApplication {
    name = "kdeconnect-sync-peers";
    runtimeInputs = with pkgs; [
      coreutils
      kdePackages.kconfig
      kdePackages.kdeconnect-kde
      systemd
      tailscale
    ];
    text = ''
      set -euo pipefail

      usage() {
        cat <<'EOF'
      Usage: kdeconnect-sync-peers [--quiet]

      Resolve declarative Tailscale peer hostnames to IPv4 addresses, write them
      to KDE Connect's customDevices (~/.config/kdeconnect/config), update the
      running kdeconnectd daemon over D-Bus, and trigger a peer refresh.
      EOF
      }

      quiet=0
      while [[ $# -gt 0 ]]; do
        case "$1" in
          -q|--quiet) quiet=1; shift ;;
          -h|--help)
            usage
            exit 0
            ;;
          *)
            echo "Unknown option: $1 (use 'kdeconnect-sync-peers --help')" >&2
            exit 1
            ;;
        esac
      done

      log() {
        if [[ "$quiet" -eq 0 ]]; then
          printf '%s\n' "$*"
        fi
      }

      cfg_file="''${XDG_CONFIG_HOME:-$HOME/.config}/kdeconnect/config"
      mkdir -p "$(dirname "$cfg_file")"

      kwriteconfig6 --file "$cfg_file" --group General --key name ${lib.escapeShellArg cfg.deviceName}

      peers=(${lib.escapeShellArgs cfg.tailscalePeers})
      extra_ips=(${lib.escapeShellArgs cfg.extraCustomDevices})
      ips=()

      add_ip() {
        local candidate="$1"
        [[ -n "$candidate" ]] || return 0
        local existing
        for existing in "''${ips[@]}"; do
          [[ "$existing" == "$candidate" ]] && return 0
        done
        ips+=("$candidate")
      }

      for peer in "''${peers[@]}"; do
        ip="$(tailscale ip -4 "$peer" 2>/dev/null | head -n 1 || true)"
        if [[ -n "$ip" ]]; then
          add_ip "$ip"
        else
          log "Warning: could not resolve Tailscale IPv4 for '$peer'"
        fi
      done

      for ip in "''${extra_ips[@]}"; do
        add_ip "$ip"
      done

      if [[ ''${#ips[@]} -eq 0 ]]; then
        log "No KDE Connect custom device IPs resolved; skipping update."
        exit 0
      fi

      csv="$(IFS=,; printf '%s' "''${ips[*]}")"
      kwriteconfig6 --file "$cfg_file" --group General --key customDevices "$csv"
      log "Configured KDE Connect customDevices: $csv"

      uid="$(id -u)"
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$uid}"
      if [[ -S "$runtime_dir/bus" ]]; then
        export XDG_RUNTIME_DIR="$runtime_dir"
        export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$runtime_dir/bus}"
        if busctl --user status org.kde.kdeconnect >/dev/null 2>&1; then
          busctl --user set-property org.kde.kdeconnect /modules/kdeconnect \
            org.kde.kdeconnect.daemon customDevices as "''${#ips[@]}" "''${ips[@]}"
          sleep 1
          kdeconnect-cli --refresh >/dev/null 2>&1 || true
          log "Updated live kdeconnectd customDevices and triggered refresh."
        fi
      fi
    '';
  };
in
{
  options.kdeconnect = {
    enable = lib.mkEnableOption "declarative Tailscale peer sync for KDE Connect";

    deviceName = lib.mkOption {
      type = lib.types.str;
      default = "hsiq";
      description = "Device name advertised by KDE Connect.";
    };

    tailscalePeers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "pixel-9-pro-xl"
        "steamdeck"
      ];
      description = "Tailscale peer hostnames resolved to IPv4 addresses for KDE Connect customDevices.";
    };

    extraCustomDevices = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Additional static IP addresses to include in KDE Connect customDevices.";
    };

    refreshInterval = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "5m";
      description = "Periodic systemd user timer interval to re-probe Tailscale peers (null to disable).";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ kdeconnectSyncPeers ];

    systemd.user = {
      services.kdeconnect-sync-peers = {
        Unit = {
          Description = "Sync Tailscale peer IPs into KDE Connect customDevices";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe kdeconnectSyncPeers} --quiet";
        };
        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };

      timers.kdeconnect-sync-peers = lib.mkIf (cfg.refreshInterval != null) {
        Unit.Description = "Periodically re-probe Tailscale peers for KDE Connect";
        Timer = {
          OnBootSec = "30s";
          OnUnitActiveSec = cfg.refreshInterval;
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };

    home.activation.syncKdeConnectPeers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${lib.getExe kdeconnectSyncPeers} --quiet || true
    '';
  };
}
