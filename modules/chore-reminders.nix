{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.choreReminders;
  effectiveUrlFile =
    if cfg.urlFile != null then cfg.urlFile else config.sops.secrets."alerts/ntfy_url".path;

  reminderScript = pkgs.writeShellApplication {
    name = "chore-reminders";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      gnugrep
    ];
    text = ''
      set -euo pipefail

      mode="''${1:-daily}"
      if [[ "$mode" == "-h" || "$mode" == "--help" ]]; then
        echo "Usage: chore-reminders [daily | weekly]"
        exit 0
      fi

      NTFY_URL="$(cat "${effectiveUrlFile}")"
      VAULT_DIR="${cfg.vaultDir}"
      WEEK="$(date +%G-W%V)"
      DAY="$(LC_ALL=C date +%A)"
      WEEKLY_FILE="$VAULT_DIR/Weekly/''${WEEK}.md"
      HOUSE_FILE="$VAULT_DIR/30-Areas/House.md"

      send_ntfy() {
        local title="$1"
        local tags="$2"
        local body="$3"
        curl -fsS \
          --connect-timeout 10 \
          --max-time 30 \
          --retry 3 \
          --retry-delay 5 \
          --retry-connrefused \
          -H "Title: $title" \
          -H "Priority: default" \
          -H "Tags: $tags" \
          --data-binary "$body" \
          "$NTFY_URL"
      }

      case "$mode" in
        daily)
          src="$WEEKLY_FILE"
          if [[ ! -f "$src" ]]; then
            src="$HOUSE_FILE"
          fi
          if [[ ! -f "$src" ]]; then
            exit 0
          fi

          tasks="$(awk -v day="$DAY" '
            $0 == "### " day { in_day=1; next }
            in_day && /^##/ { in_day=0 }
            in_day && /^- \[ \]/ { print }
          ' "$src")"

          if [[ -z "$tasks" ]]; then
            exit 0
          fi

          body="$(printf 'Source: %s\n\n%s\n' "''${src#"$VAULT_DIR/"}" "$tasks")"
          send_ntfy "House chores ($DAY)" "house,broom" "$body"
          ;;
        weekly)
          if [[ -f "$WEEKLY_FILE" ]]; then
            remaining="$(grep -c '^- \[ \]' "$WEEKLY_FILE" || true)"
            body="$(printf "Week %s has %s unchecked item(s).\n\nReset checklist:\n- Triage 00-Inbox/\n- Review active 10-Projects/\n- Create next week's note (nw)\n" "$WEEK" "$remaining")"
          else
            body="$(printf "No weekly note created yet for %s.\n\nRun nw (note weekly) to start next week's house schedule and triage 00-Inbox/.\n" "$WEEK")"
          fi
          send_ntfy "Weekly reset & house schedule" "calendar,house" "$body"
          ;;
        *)
          echo "Unknown mode: $mode (expected daily or weekly)" >&2
          exit 1
          ;;
      esac
    '';
  };

  mkService = mode: desc: {
    description = desc;
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe reminderScript} ${mode}";
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = true;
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
      ReadOnlyPaths = [ cfg.vaultDir ];
    };
  };
in
{
  options.services.choreReminders = {
    enable = lib.mkEnableOption "scheduled ntfy.sh house chore reminders read from the synced Obsidian vault";

    vaultDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/syncthing/notes";
      description = "Path to the synced Obsidian vault directory containing Weekly/ and 30-Areas/House.md.";
    };

    urlFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path to the ntfy.sh URL file; defaults to sops secret alerts/ntfy_url.";
    };

    dailyCalendar = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "*-*-* 08:30:00";
      description = "Systemd OnCalendar schedule for daily morning chore reminders (null to disable).";
    };

    weeklyCalendar = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "Sun *-*-* 19:00:00";
      description = "Systemd OnCalendar schedule for Sunday weekly reset reminders (null to disable).";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services =
      lib.optionalAttrs (cfg.dailyCalendar != null) {
        chore-reminders-daily = mkService "daily" "Send daily house chore reminder via ntfy.sh";
      }
      // lib.optionalAttrs (cfg.weeklyCalendar != null) {
        chore-reminders-weekly = mkService "weekly" "Send weekly house schedule reset reminder via ntfy.sh";
      };

    systemd.timers =
      lib.optionalAttrs (cfg.dailyCalendar != null) {
        chore-reminders-daily = {
          description = "Daily morning house chore reminder timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.dailyCalendar;
            Persistent = false;
          };
        };
      }
      // lib.optionalAttrs (cfg.weeklyCalendar != null) {
        chore-reminders-weekly = {
          description = "Weekly Sunday house schedule reset reminder timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.weeklyCalendar;
            Persistent = false;
          };
        };
      };
  };
}
