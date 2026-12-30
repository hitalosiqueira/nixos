{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.projectorGameTrigger;
  systemdLib = import ../lib/systemd.nix;

  triggerScript = pkgs.writeShellApplication {
    name = "projector-game-trigger";
    runtimeInputs = with pkgs; [
      android-tools
      coreutils
      gnugrep
      netcat
      wakeonlan
    ];
    text = ''
      set -euo pipefail

      TARGET=${lib.escapeShellArg cfg.projectorTarget}
      PATTERN=${lib.escapeShellArg cfg.controllerPattern}
      DECK_MAC=${lib.escapeShellArg cfg.deckMac}
      BROADCAST=${lib.escapeShellArg cfg.broadcastAddress}
      DECK_HOST=${lib.escapeShellArg cfg.deckHost}
      SUNSHINE_PORT=${lib.escapeShellArg (toString cfg.sunshinePort)}
      MOONLIGHT_PKG=${lib.escapeShellArg cfg.moonlightPackage}
      POLL_SEC=${lib.escapeShellArg (toString cfg.pollIntervalSec)}
      OFFLINE_SEC=${lib.escapeShellArg (toString cfg.offlineIntervalSec)}
      COOLDOWN_SEC=${lib.escapeShellArg (toString cfg.cooldownSec)}

      mkdir -p "$ANDROID_USER_HOME"

      was_connected=0
      last_trigger=0

      echo "projector-game-trigger: watching $TARGET for controller matching '$PATTERN' -> WoL $DECK_MAC ($DECK_HOST:$SUNSHINE_PORT) + $MOONLIGHT_PKG"

      while true; do
        # Ensure ADB connection to projector (backs off when projector is asleep/off).
        if ! adb devices | grep -Eq "^''${TARGET}[[:space:]]+device$"; then
          adb connect "$TARGET" >/dev/null 2>&1 || true
        fi

        if ! adb devices | grep -Eq "^''${TARGET}[[:space:]]+device$"; then
          if [[ "$was_connected" -eq 1 ]]; then
            echo "projector-game-trigger: projector offline; resetting controller state"
            was_connected=0
          fi
          sleep "$OFFLINE_SEC"
          continue
        fi

        # Check kernel input devices directly (zero system_server lock, unlike dumpsys input).
        if adb -s "$TARGET" shell getevent -p 2>/dev/null | grep -Eiq "name:.*''${PATTERN}"; then
          now="$(date +%s)"
          if [[ "$was_connected" -eq 0 && $(( now - last_trigger )) -ge "$COOLDOWN_SEC" ]]; then
            echo "projector-game-trigger: controller connected on $TARGET — waking Steam Deck ($DECK_MAC) and launching $MOONLIGHT_PKG"
            for _ in 1 2 3; do
              wakeonlan -i "$BROADCAST" "$DECK_MAC" >/dev/null 2>&1 || true
              sleep 1
            done

            # Wait up to 25s for Steam Deck + Sunshine to become reachable.
            ready=0
            for _ in $(seq 1 12); do
              if nc -z -w 2 "$DECK_HOST" "$SUNSHINE_PORT" >/dev/null 2>&1; then
                ready=1
                break
              fi
              sleep 2
            done
            if [[ "$ready" -eq 1 ]]; then
              echo "projector-game-trigger: Steam Deck Sunshine reachable at $DECK_HOST:$SUNSHINE_PORT"
            else
              echo "projector-game-trigger: Sunshine not yet reachable after 25s; launching $MOONLIGHT_PKG anyway"
            fi

            adb -s "$TARGET" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
            sleep 1
            adb -s "$TARGET" shell monkey -p "$MOONLIGHT_PKG" -c android.intent.category.LEANBACK_LAUNCHER 1 >/dev/null 2>&1 \
              || adb -s "$TARGET" shell monkey -p "$MOONLIGHT_PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
              || echo "projector-game-trigger: warning: failed to launch $MOONLIGHT_PKG" >&2

            last_trigger="$(date +%s)"
          fi
          was_connected=1
        else
          if [[ "$was_connected" -eq 1 ]]; then
            echo "projector-game-trigger: controller disconnected from $TARGET"
            was_connected=0
          fi
        fi

        sleep "$POLL_SEC"
      done
    '';
  };
in
{
  options.services.projectorGameTrigger = {
    enable = lib.mkEnableOption "Watch Android TV projector over ADB for controller connect, wake docked Steam Deck via WoL, and launch Moonlight";

    projectorTarget = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.161:5555";
      description = "LAN IP:port of the Android TV projector wireless ADB endpoint.";
    };

    controllerPattern = lib.mkOption {
      type = lib.types.str;
      default = "Pro Controller";
      description = "Case-insensitive extended regex matched against Android getevent -p input device name entries.";
    };

    deckMac = lib.mkOption {
      type = lib.types.str;
      default = "98:fc:84:e2:0e:69";
      description = "Wired Ethernet MAC address of the docked Steam Deck for Wake-on-LAN.";
    };

    broadcastAddress = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.255";
      description = "Directed LAN subnet broadcast address for Wake-on-LAN magic packets.";
    };

    deckHost = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.199";
      description = "LAN IP or hostname of the docked Steam Deck running Sunshine.";
    };

    sunshinePort = lib.mkOption {
      type = lib.types.port;
      default = 47989;
      description = "Sunshine HTTP port polled to confirm the Steam Deck is awake before launching Moonlight.";
    };

    moonlightPackage = lib.mkOption {
      type = lib.types.str;
      default = "com.limelight";
      description = "Android package name of Moonlight installed on the projector.";
    };

    pollIntervalSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "Polling interval in seconds while the projector is reachable over ADB.";
    };

    offlineIntervalSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Backoff polling interval in seconds while the projector is asleep/offline.";
    };

    cooldownSec = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 30;
      description = "Minimum seconds between consecutive wake/launch triggers.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.projector-trigger = {
      isSystemUser = true;
      group = "projector-trigger";
      home = "/var/lib/projector-game-trigger";
    };
    users.groups.projector-trigger = { };

    systemd.services.projector-game-trigger = {
      description = "Auto-wake Steam Deck and launch Moonlight when Switch Pro Controller connects to projector";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      environment = {
        HOME = "/var/lib/projector-game-trigger";
        ANDROID_USER_HOME = "/var/lib/projector-game-trigger/.android";
      };

      serviceConfig = systemdLib.hardenedServiceConfig // {
        Type = "simple";
        User = "projector-trigger";
        Group = "projector-trigger";
        StateDirectory = "projector-game-trigger";
        StateDirectoryMode = "0700";
        ExecStart = lib.getExe triggerScript;
        Restart = "on-failure";
        RestartSec = "10s";
      };
    };
  };
}
