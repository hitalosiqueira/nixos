{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.vaultMoonlight;
  moonlightUser = "moonlight";

  kioskLaunch = pkgs.writeShellApplication {
    name = "vault-moonlight-launch";
    runtimeInputs = with pkgs; [
      cage
      coreutils
      moonlight-qt
      wireplumber
    ];
    text = ''
      set -euo pipefail

      export HOME="/var/lib/moonlight"
      export XDG_CONFIG_HOME="$HOME/.config"
      export XDG_CACHE_HOME="$HOME/.cache"
      export XDG_DATA_HOME="$HOME/.local/share"
      uid="$(id -u)"
      export XDG_RUNTIME_DIR="/run/user/$uid"
      export LIBVA_DRIVER_NAME="radeonsi"
      export QT_QPA_PLATFORM="wayland"
      export WLR_NO_HARDWARE_CURSORS="1"

      # Prefer HDMI audio sink if available (PipeWire/WirePlumber).
      if command -v wpctl >/dev/null 2>&1; then
        hdmi_id="$(wpctl status 2>/dev/null | awk '/Sinks:/,/Sources:/ { if (tolower($0) ~ /hdmi/) { gsub(/[^0-9]/, "", $2); if ($2 != "") { print $2; exit } } }' || true)"
        if [[ -n "$hdmi_id" ]]; then
          wpctl set-default "$hdmi_id" >/dev/null 2>&1 || true
        fi
      fi

      mode="''${1:-stream}"
      if [[ "$mode" == "ui" ]]; then
        exec cage -s -- ${pkgs.moonlight-qt}/bin/moonlight
      fi

      exec cage -s -- ${pkgs.moonlight-qt}/bin/moonlight stream \
        ${lib.escapeShellArg cfg.deckHost} \
        ${lib.escapeShellArg cfg.deckApp} \
        --resolution ${lib.escapeShellArg (toString cfg.resolution)} \
        --fps ${lib.escapeShellArg (toString cfg.fps)} \
        --bitrate ${lib.escapeShellArg (toString cfg.bitrateKbps)} \
        --video-codec ${lib.escapeShellArg cfg.videoCodec} \
        --video-decoder hardware \
        --fullscreen \
        --quit-after
    '';
  };

  triggerScript = pkgs.writeShellApplication {
    name = "vault-moonlight-trigger";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      systemd
    ];
    text = ''
      set -euo pipefail

      PATTERN=${lib.escapeShellArg cfg.controllerPattern}
      was_connected=0
      echo "vault-moonlight-trigger: watching /proc/bus/input/devices for '$PATTERN'"

      while true; do
        if grep -Eiq "^N: Name=.*''${PATTERN}" /proc/bus/input/devices 2>/dev/null; then
          if [[ "$was_connected" -eq 0 ]]; then
            echo "vault-moonlight-trigger: controller connected — starting vault-moonlight.service"
            systemctl start --no-block vault-moonlight.service || true
          fi
          was_connected=1
        else
          if [[ "$was_connected" -eq 1 ]]; then
            echo "vault-moonlight-trigger: controller disconnected"
            was_connected=0
          fi
        fi
        sleep 3
      done
    '';
  };

  cliScript = pkgs.writeShellApplication {
    name = "vault-moonlight";
    runtimeInputs = with pkgs; [
      bluez
      coreutils
      moonlight-qt
      systemd
    ];
    text = ''
      set -euo pipefail

      SUDO="/run/wrappers/bin/sudo"
      cmd="''${1:-status}"
      case "$cmd" in
        start)
          "$SUDO" systemctl stop vault-moonlight-ui.service 2>/dev/null || true
          "$SUDO" systemctl start vault-moonlight.service
          echo "Started vault-moonlight.service (${cfg.deckHost} -> ${cfg.deckApp}, ${toString cfg.resolution}p${toString cfg.fps} @ ${toString cfg.bitrateKbps} kbps)."
          ;;
        ui)
          "$SUDO" systemctl stop vault-moonlight.service 2>/dev/null || true
          "$SUDO" systemctl start vault-moonlight-ui.service
          echo "Started vault-moonlight-ui.service (full Moonlight GUI on HDMI)."
          ;;
        stop)
          "$SUDO" systemctl stop vault-moonlight.service vault-moonlight-ui.service 2>/dev/null || true
          echo "Stopped Moonlight kiosk."
          ;;
        restart)
          "$SUDO" systemctl restart vault-moonlight.service
          ;;
        status)
          systemctl --no-pager status vault-moonlight.service vault-moonlight-trigger.service || true
          echo ""
          echo "=== DRM Outputs ==="
          for f in /sys/class/drm/card*-*/status; do
            [[ -r "$f" ]] && printf '%s: %s\n' "$f" "$(cat "$f")"
          done
          echo ""
          echo "=== Bluetooth ==="
          bluetoothctl list || true
          ;;
        pair)
          host="''${2:-${cfg.deckHost}}"
          pin="''${3:-4242}"
          echo "Pairing Moonlight (user ${moonlightUser}) with Sunshine host $host using PIN $pin..."
          echo "Enter PIN $pin at https://localhost:47990 -> PIN (use SSH tunnel if remote)."
          cd /
          "$SUDO" -u ${moonlightUser} -H env HOME=/var/lib/moonlight QT_QPA_PLATFORM=offscreen \
            ${pkgs.moonlight-qt}/bin/moonlight pair --pin "$pin" "$host"
          ;;
        bt-pair)
          echo "Put your Nintendo Switch Pro Controller in pairing mode (hold top sync button until LEDs cycle)."
          echo "Inside bluetoothctl, run:"
          echo "  power on"
          echo "  agent on"
          echo "  default-agent"
          echo "  scan on"
          echo "  # wait for 'Pro Controller' <MAC>, then:"
          echo "  pair <MAC>"
          echo "  trust <MAC>"
          echo "  connect <MAC>"
          echo "  quit"
          echo ""
          exec "$SUDO" bluetoothctl
          ;;
        -h|--help|help)
          cat <<'EOF'
      Usage: vault-moonlight <command>

      Commands:
        start         Start full-screen Moonlight stream kiosk on HDMI (tty7)
        ui            Start full Moonlight GUI on HDMI (tty7)
        stop          Stop Moonlight kiosk
        restart       Restart Moonlight stream kiosk
        status        Show service, DRM output, and Bluetooth controller status
        pair [host]   Pair Moonlight with Sunshine host (default: ${cfg.deckHost})
        bt-pair       Interactive bluetoothctl helper to pair Switch Pro Controller
      EOF
          ;;
        *)
          echo "Unknown command: $cmd (run: vault-moonlight help)" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  options.services.vaultMoonlight = {
    enable = lib.mkEnableOption "On-demand Wayland Moonlight kiosk on vault HDMI (Vega 8 VA-API + PipeWire + Bluetooth Switch Pro Controller)";

    deckHost = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.199";
      description = "LAN IP or hostname of the Steam Deck Sunshine host.";
    };

    deckApp = lib.mkOption {
      type = lib.types.str;
      default = "Desktop";
      description = "Sunshine application name to launch.";
    };

    resolution = lib.mkOption {
      type = lib.types.int;
      default = 1080;
      description = "Stream height in pixels (e.g. 720, 1080, 1440, 2160).";
    };

    fps = lib.mkOption {
      type = lib.types.int;
      default = 60;
      description = "Target stream frame rate.";
    };

    bitrateKbps = lib.mkOption {
      type = lib.types.int;
      default = 30000;
      description = "Target video bitrate in Kbps (wired Gigabit LAN).";
    };

    videoCodec = lib.mkOption {
      type = lib.types.enum [
        "H.264"
        "HEVC"
        "AV1"
      ];
      default = "H.264";
      description = "Video codec requested from Sunshine.";
    };

    autoTrigger = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Automatically start vault-moonlight.service when a matching controller connects to vault.";
    };

    controllerPattern = lib.mkOption {
      type = lib.types.str;
      default = "Pro Controller";
      description = "Case-insensitive regex matched against /proc/bus/input/devices Name lines.";
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.graphics.enable = true;

    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings.General.FastConnectable = true;
    };

    boot.kernelModules = [ "hid-nintendo" ];

    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
      wireplumber.enable = true;
    };

    users.groups.${moonlightUser} = { };
    users.users.${moonlightUser} = {
      isNormalUser = true;
      group = moonlightUser;
      home = "/var/lib/moonlight";
      createHome = true;
      linger = true;
      extraGroups = [
        "audio"
        "input"
        "render"
        "video"
      ];
    };

    environment.systemPackages = with pkgs; [
      bluez
      cliScript
      libva-utils
      moonlight-qt
    ];

    systemd.services.vault-moonlight = {
      description = "Moonlight Wayland kiosk on vault HDMI (Steam Deck stream)";
      after = [
        "network-online.target"
        "bluetooth.target"
        "systemd-user-sessions.service"
      ];
      wants = [ "network-online.target" ];
      conflicts = [ "vault-moonlight-ui.service" ];
      serviceConfig = {
        Type = "simple";
        User = moonlightUser;
        Group = moonlightUser;
        PAMName = "login";
        TTYPath = "/dev/tty7";
        TTYReset = true;
        TTYVHangup = true;
        TTYVTDisallocate = true;
        StandardInput = "tty";
        StandardOutput = "journal";
        StandardError = "journal";
        ExecStartPre = "+${pkgs.kbd}/bin/chvt 7";
        ExecStart = "${kioskLaunch}/bin/vault-moonlight-launch stream";
      };
    };

    systemd.services.vault-moonlight-ui = {
      description = "Moonlight Wayland GUI on vault HDMI";
      after = [
        "network-online.target"
        "systemd-user-sessions.service"
      ];
      wants = [ "network-online.target" ];
      conflicts = [ "vault-moonlight.service" ];
      serviceConfig = {
        Type = "simple";
        User = moonlightUser;
        Group = moonlightUser;
        PAMName = "login";
        TTYPath = "/dev/tty7";
        TTYReset = true;
        TTYVHangup = true;
        TTYVTDisallocate = true;
        StandardInput = "tty";
        StandardOutput = "journal";
        StandardError = "journal";
        ExecStartPre = "+${pkgs.kbd}/bin/chvt 7";
        ExecStart = "${kioskLaunch}/bin/vault-moonlight-launch ui";
      };
    };

    systemd.services.vault-moonlight-trigger = lib.mkIf cfg.autoTrigger {
      description = "Auto-launch vault Moonlight kiosk when Switch Pro Controller connects";
      after = [
        "multi-user.target"
        "bluetooth.target"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${triggerScript}/bin/vault-moonlight-trigger";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
