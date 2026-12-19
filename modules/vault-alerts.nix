{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.vaultAlerts;
  notifyScript = pkgs.writeShellApplication {
    name = "vault-notify-failure";
    runtimeInputs = [
      pkgs.curl
      pkgs.systemd
    ];
    text = ''
      UNIT="''${1:-unknown}"
      NTFY_URL="$(cat "${config.sops.secrets."alerts/ntfy_url".path}")"
      LOGS="$(journalctl -u "$UNIT" -n 20 --no-pager 2>&1 || true)"

      curl -fsS \
        --retry 3 \
        --retry-delay 5 \
        --retry-connrefused \
        -H "Title: ${config.networking.hostName}: ''${UNIT} failed" \
        -H "Priority: high" \
        -H "Tags: warning,rotating_light" \
        --data-binary "$LOGS" \
        "$NTFY_URL"
    '';
  };

  smartdNotifyScript = pkgs.writeShellApplication {
    name = "vault-notify-smartd";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      NTFY_URL="$(cat "${config.sops.secrets."alerts/ntfy_url".path}")"
      TITLE="${config.networking.hostName}: ''${SMARTD_SUBJECT:-SMART alert on ''${SMARTD_DEVICE:-disk}}"
      BODY="$(head -c 3500 || true)"

      curl -fsS \
        --retry 3 \
        --retry-delay 5 \
        --retry-connrefused \
        -H "Title: $TITLE" \
        -H "Priority: urgent" \
        -H "Tags: warning,cd" \
        --data-binary "$BODY" \
        "$NTFY_URL"
    '';
  };

  heartbeatScript = pkgs.writeShellApplication {
    name = "vault-heartbeat";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.systemd
    ];
    text = ''
      NTFY_URL="$(cat "${config.sops.secrets."alerts/ntfy_url".path}")"
      UPTIME="$(${pkgs.procps}/bin/uptime -p)"
      DISK="$(df -h / --output=used,size,pcent | tail -n 1 | tr -s ' ')"
      DISK_PCT="$(df --output=pcent / | tail -n 1 | tr -dc '0-9')"

      ATTN=0
      WARNINGS=""
      SERVICES=""
      for svc in vaultwarden caddy smartd tailscaled; do
        STATE="$(systemctl is-active "$svc" || true)"
        SERVICES="''${SERVICES}''${svc}: ''${STATE}"$'\n'
        if [ "$STATE" != "active" ]; then
          ATTN=1
          WARNINGS="''${WARNINGS}- Service ''${svc} is ''${STATE}"$'\n'
        fi
      done

      if [ -n "$DISK_PCT" ] && [ "$DISK_PCT" -ge ${toString cfg.heartbeat.diskWarnPercent} ]; then
        ATTN=1
        WARNINGS="''${WARNINGS}- Root disk usage is ''${DISK_PCT}% (threshold: ${toString cfg.heartbeat.diskWarnPercent}%)"$'\n'
      fi

      RESTIC_BIN="/run/current-system/sw/bin/restic-vaultwarden"
      if [ -x "$RESTIC_BIN" ]; then
        SNAP_TIME="$("$RESTIC_BIN" snapshots --latest 1 --json 2>/dev/null | jq -r '.[0].time // empty' || true)"
        if [ -n "$SNAP_TIME" ]; then
          SNAP_EPOCH="$(date -d "$SNAP_TIME" +%s 2>/dev/null || echo 0)"
          NOW_EPOCH="$(date +%s)"
          AGE_HOURS=$(( (NOW_EPOCH - SNAP_EPOCH) / 3600 ))
          BACKUP_INFO="''${SNAP_TIME} (''${AGE_HOURS}h ago)"
          if [ "$SNAP_EPOCH" -eq 0 ] || [ "$AGE_HOURS" -gt ${toString cfg.heartbeat.maxBackupAgeHours} ]; then
            ATTN=1
            WARNINGS="''${WARNINGS}- Latest Restic snapshot is ''${AGE_HOURS}h old (threshold: ${toString cfg.heartbeat.maxBackupAgeHours}h)"$'\n'
          fi
        else
          ATTN=1
          BACKUP_INFO="unavailable (failed to query Restic repository)"
          WARNINGS="''${WARNINGS}- Failed to query latest Restic snapshot"$'\n'
        fi
      else
        BACKUP_RESULT="$(systemctl show restic-backups-vaultwarden.service -p Result --value || true)"
        BACKUP_TIME="$(systemctl show restic-backups-vaultwarden.service -p ExecMainExitTimestamp --value || true)"
        BACKUP_INFO="''${BACKUP_RESULT} (''${BACKUP_TIME})"
      fi

      BOOTED_KERNEL="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
      CURRENT_KERNEL="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
      if [ -n "$BOOTED_KERNEL" ] && [ -n "$CURRENT_KERNEL" ] && [ "$BOOTED_KERNEL" != "$CURRENT_KERNEL" ]; then
        REBOOT_STATUS="yes (kernel updated)"
      else
        REBOOT_STATUS="no"
      fi

      if [ "$ATTN" -ne 0 ]; then
        TITLE="${config.networking.hostName}: weekly heartbeat (ATTENTION)"
        PRIORITY="high"
        TAGS="warning,rotating_light"
        BODY="$(printf 'ATTENTION:\n%s\nUptime: %s\nRoot disk:%s\nReboot required: %s\nLatest backup: %s\n\nServices:\n%s' \
          "$WARNINGS" "$UPTIME" "$DISK" "$REBOOT_STATUS" "$BACKUP_INFO" "$SERVICES")"
      else
        TITLE="${config.networking.hostName}: weekly heartbeat"
        PRIORITY="low"
        TAGS="white_check_mark,heart"
        BODY="$(printf 'Uptime: %s\nRoot disk:%s\nReboot required: %s\nLatest backup: %s\n\nServices:\n%s' \
          "$UPTIME" "$DISK" "$REBOOT_STATUS" "$BACKUP_INFO" "$SERVICES")"
      fi

      curl -fsS \
        --retry 3 \
        --retry-delay 5 \
        --retry-connrefused \
        -H "Title: $TITLE" \
        -H "Priority: $PRIORITY" \
        -H "Tags: $TAGS" \
        --data-binary "$BODY" \
        "$NTFY_URL"
    '';
  };

  monitoredServices = cfg.services ++ lib.optional cfg.smartd.enable "smartd";
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  options.services.vaultAlerts = {
    enable = lib.mkEnableOption "ntfy.sh failure alerts for critical vault services";

    services = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "vaultwarden"
        "caddy"
        "backup-vaultwarden"
        "restic-backups-vaultwarden"
      ];
      description = "Systemd service names (without .service) that trigger ntfy.sh alerts on failure.";
    };

    smartd.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable smartd disk health monitoring with ntfy.sh alerts.";
    };

    heartbeat = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Send a periodic low-priority heartbeat status message to ntfy.sh.";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "Sun 09:00";
        description = "Systemd OnCalendar schedule for the vault heartbeat.";
      };

      diskWarnPercent = lib.mkOption {
        type = lib.types.ints.between 1 100;
        default = 80;
        description = "Escalate heartbeat alert priority when root disk usage meets or exceeds this percentage.";
      };

      maxBackupAgeHours = lib.mkOption {
        type = lib.types.ints.positive;
        default = 48;
        description = "Escalate heartbeat alert priority when the latest Restic snapshot is older than this many hours.";
      };
    };

    sopsFile = lib.mkOption {
      type = lib.types.path;
      default = ../secrets/vault.yaml;
      description = "Path to the sops-encrypted YAML file containing alerts/ntfy_url.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops = {
      defaultSopsFile = lib.mkDefault cfg.sopsFile;
      age.sshKeyPaths = lib.mkDefault [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets."alerts/ntfy_url".mode = "0400";
    };

    services.smartd = lib.mkIf cfg.smartd.enable {
      enable = true;
      autodetect = true;
      notifications = {
        wall.enable = false;
        mail = {
          enable = true;
          recipient = "ntfy";
          mailer = lib.getExe smartdNotifyScript;
        };
      };
    };

    systemd.services = {
      "notify-failure@" = {
        description = "Send ntfy.sh alert when %i fails";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe notifyScript} %i";
        };
      };
    }
    // lib.optionalAttrs cfg.heartbeat.enable {
      vault-heartbeat = {
        description = "Send weekly vault health heartbeat to ntfy.sh";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.OnFailure = "notify-failure@%n.service";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe heartbeatScript;
        };
      };
    }
    // lib.genAttrs monitoredServices (_: {
      unitConfig.OnFailure = "notify-failure@%n.service";
    });

    systemd.timers = lib.mkIf cfg.heartbeat.enable {
      vault-heartbeat = {
        description = "Weekly vault health heartbeat timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.heartbeat.calendar;
          Persistent = true;
        };
      };
    };
  };
}
