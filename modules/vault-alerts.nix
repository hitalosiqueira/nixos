{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  systemdLib = import ../lib/systemd.nix;
  cfg = config.services.vaultAlerts;
  choreEnabled = lib.attrByPath [ "services" "choreReminders" "enable" ] false config;
  choreDaily = lib.attrByPath [ "services" "choreReminders" "dailyCalendar" ] null config;
  choreWeekly = lib.attrByPath [ "services" "choreReminders" "weeklyCalendar" ] null config;
  bitronEnabled = lib.attrByPath [ "services" "vaultBitronGate" "enable" ] false config;
  ytSyncEnabled =
    lib.attrByPath [ "services" "vaultMedia" "enable" ] false config
    && lib.attrByPath [ "services" "vaultMedia" "ytSync" "enable" ] false config;
  extremeProResticEnabled =
    config.services.vaultBackup.enable
    && (lib.attrByPath [ "services" "vaultBackup" "extremeProRestic" "enable" ] false config);
  extremeProMountPoint = lib.attrByPath [
    "services"
    "vaultBackup"
    "extremeProRestic"
    "mountPoint"
  ] "/mnt/extreme-pro" config;
  enabledVpnNetns = map (name: "vpn-netns-${name}") (
    builtins.attrNames (
      lib.filterAttrs (_: inst: inst.enable) (lib.attrByPath [ "services" "vpnNetns" ] { } config)
    )
  );
  effectiveUrlFile =
    if cfg.urlFile != null then cfg.urlFile else config.sops.secrets."alerts/ntfy_url".path;

  checkedServices = [
    "vaultwarden"
    "caddy"
    "tailscaled"
  ]
  ++ lib.optional config.services.postgresql.enable "postgresql"
  ++ lib.optional config.services.ntfy-sh.enable "ntfy-sh"
  ++ lib.optional config.services.atuin.enable "atuin"
  ++ lib.optional config.services.miniflux.enable "miniflux"
  ++ lib.optional config.services.linkding.enable "linkding"
  ++ lib.optional config.services.adguardhome.enable "adguardhome"
  ++ lib.optional bitronEnabled "bitron-gate"
  ++ lib.optional config.services.jellyfin.enable "jellyfin"
  ++ lib.optional config.services.seerr.enable "seerr"
  ++ lib.optional config.services.sonarr.enable "sonarr"
  ++ lib.optional config.services.radarr.enable "radarr"
  ++ lib.optional config.services.bazarr.enable "bazarr"
  ++ lib.optional config.services.prowlarr.enable "prowlarr"
  ++ lib.optional config.services.qbittorrent.enable "qbittorrent"
  ++ enabledVpnNetns
  ++ lib.optional config.services.glance.enable "glance"
  ++ lib.optional config.services.beszel.hub.enable "beszel-hub"
  ++ lib.optional config.services.beszel.agent.enable "beszel-agent"
  ++ lib.optional config.services.syncthing.enable "syncthing"
  ++ lib.optional cfg.smartd.enable "smartd";

  heartbeatScript = pkgs.writeShellApplication {
    name = "vault-heartbeat";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.systemd
      pkgs.util-linux
    ];
    text = ''
      NTFY_URL="$(cat "${effectiveUrlFile}")"
      UPTIME="$(${pkgs.procps}/bin/uptime -p)"
      DISK="$(df -h / --output=used,size,pcent | tail -n 1 | tr -s ' ')"
      DISK_PCT="$(df --output=pcent / | tail -n 1 | tr -dc '0-9')"

      ATTN=0
      WARNINGS=""
      SERVICES=""
      for svc in ${lib.concatStringsSep " " checkedServices}; do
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
        SNAP_TIME="$("$RESTIC_BIN" --no-lock --cache-dir /var/cache/vault-heartbeat snapshots --latest 1 --json 2>/dev/null | jq -r 'max_by(.time).time // empty' || true)"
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

      EXTREME_PRO_INFO=""
      ${lib.optionalString extremeProResticEnabled ''
        EP_MOUNT=${lib.escapeShellArg extremeProMountPoint}
        EP_BIN="/run/current-system/sw/bin/restic-vaultwarden-extreme-pro"
        ls "$EP_MOUNT" >/dev/null 2>&1 || true
        if mountpoint -q "$EP_MOUNT" 2>/dev/null; then
          if [ -x "$EP_BIN" ]; then
            EP_SNAP_TIME="$("$EP_BIN" --no-lock --cache-dir /var/cache/vault-heartbeat snapshots --latest 1 --json 2>/dev/null | jq -r 'max_by(.time).time // empty' || true)"
            if [ -n "$EP_SNAP_TIME" ]; then
              EP_SNAP_EPOCH="$(date -d "$EP_SNAP_TIME" +%s 2>/dev/null || echo 0)"
              EP_NOW_EPOCH="$(date +%s)"
              EP_AGE_HOURS=$(( (EP_NOW_EPOCH - EP_SNAP_EPOCH) / 3600 ))
              EXTREME_PRO_INFO="''${EP_SNAP_TIME} (''${EP_AGE_HOURS}h ago)"
              if [ "$EP_SNAP_EPOCH" -eq 0 ] || [ "$EP_AGE_HOURS" -gt ${toString cfg.heartbeat.maxBackupAgeHours} ]; then
                ATTN=1
                WARNINGS="''${WARNINGS}- Latest Extreme Pro Restic snapshot is ''${EP_AGE_HOURS}h old (threshold: ${toString cfg.heartbeat.maxBackupAgeHours}h)"$'\n'
              fi
            else
              ATTN=1
              EXTREME_PRO_INFO="unavailable (failed to query Extreme Pro Restic repo)"
              WARNINGS="''${WARNINGS}- Failed to query latest Extreme Pro Restic snapshot"$'\n'
            fi
          fi
        else
          EXTREME_PRO_INFO="skipped (SSD not mounted)"
        fi
      ''}

      BOOTED_KERNEL="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
      CURRENT_KERNEL="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
      if [ -n "$BOOTED_KERNEL" ] && [ -n "$CURRENT_KERNEL" ] && [ "$BOOTED_KERNEL" != "$CURRENT_KERNEL" ]; then
        REBOOT_STATUS="yes (kernel updated)"
        ATTN=1
        WARNINGS="''${WARNINGS}- Kernel updated; reboot required"$'\n'
      else
        REBOOT_STATUS="no"
      fi

      EP_LINE=""
      if [ -n "$EXTREME_PRO_INFO" ]; then
        EP_LINE=$'\n'"Extreme Pro backup: ''${EXTREME_PRO_INFO}"
      fi

      if [ "$ATTN" -ne 0 ]; then
        TITLE="${config.networking.hostName}: weekly heartbeat (ATTENTION)"
        PRIORITY="high"
        TAGS="warning,rotating_light"
        BODY="$(printf 'ATTENTION:\n%s\nUptime: %s\nRoot disk:%s\nReboot required: %s\nLatest backup: %s%s\n\nServices:\n%s' \
          "$WARNINGS" "$UPTIME" "$DISK" "$REBOOT_STATUS" "$BACKUP_INFO" "$EP_LINE" "$SERVICES")"
      else
        TITLE="${config.networking.hostName}: weekly heartbeat"
        PRIORITY="low"
        TAGS="white_check_mark,heart"
        BODY="$(printf 'Uptime: %s\nRoot disk:%s\nReboot required: %s\nLatest backup: %s%s\n\nServices:\n%s' \
          "$UPTIME" "$DISK" "$REBOOT_STATUS" "$BACKUP_INFO" "$EP_LINE" "$SERVICES")"
      fi

      curl -fsS \
        --connect-timeout 10 \
        --max-time 30 \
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

in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
    ./ntfy-alerts.nix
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

    urlFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path to the ntfy.sh URL file; defaults to the sops-nix secret.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops = lib.mkIf (cfg.urlFile == null) {
      defaultSopsFile = lib.mkDefault cfg.sopsFile;
      age.sshKeyPaths = lib.mkDefault [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets."alerts/ntfy_url".mode = "0400";
    };

    services.ntfyAlerts = {
      enable = true;
      urlFile = effectiveUrlFile;
      smartd.enable = cfg.smartd.enable;
      services =
        cfg.services
        ++ lib.optional (
          config.services.vaultBackup.enable && config.services.vaultBackup.verifyTimer.enable
        ) "restic-vaultwarden-verify"
        ++ lib.optional (
          config.services.vaultBackup.enable && config.services.vaultBackup.extremeProRestic.enable
        ) "restic-backups-vaultwarden-extreme-pro"
        ++ lib.optional (
          config.services.vaultBackup.enable && config.services.vaultBackup.extremeProMirror.enable
        ) "vault-steamdeck-extreme-pro-mirror"
        ++ lib.optionals config.services.postgresql.enable [
          "postgresql"
        ]
        ++ lib.optional config.services.postgresqlBackup.enable "postgresqlBackup"
        ++ lib.optional config.services.ntfy-sh.enable "ntfy-sh"
        ++ lib.optional config.services.atuin.enable "atuin"
        ++ lib.optional config.services.miniflux.enable "miniflux"
        ++ lib.optionals config.services.linkding.enable [
          "linkding"
          "linkding-background-tasks"
        ]
        ++ lib.optional config.services.adguardhome.enable "adguardhome"
        ++ lib.optional bitronEnabled "bitron-gate"
        ++ lib.optional config.services.jellyfin.enable "jellyfin"
        ++ lib.optional config.services.seerr.enable "seerr"
        ++ lib.optional config.services.sonarr.enable "sonarr"
        ++ lib.optional config.services.radarr.enable "radarr"
        ++ lib.optional config.services.bazarr.enable "bazarr"
        ++ lib.optional config.services.prowlarr.enable "prowlarr"
        ++ lib.optional config.services.qbittorrent.enable "qbittorrent"
        ++ enabledVpnNetns
        ++ lib.optional config.services.glance.enable "glance"
        ++ lib.optional config.services.beszel.hub.enable "beszel-hub"
        ++ lib.optional config.services.beszel.agent.enable "beszel-agent"
        ++ lib.optional ytSyncEnabled "vault-yt-sync"
        ++ lib.optional (config.services.projectorGameTrigger.enable or false) "projector-game-trigger"
        ++ lib.optional config.services.syncthing.enable "syncthing"
        ++ lib.optional (choreEnabled && choreDaily != null) "chore-reminders-daily"
        ++ lib.optional (choreEnabled && choreWeekly != null) "chore-reminders-weekly"
        ++ lib.optional cfg.heartbeat.enable "vault-heartbeat";
    };

    systemd.services = lib.optionalAttrs cfg.heartbeat.enable {
      vault-heartbeat = {
        description = "Send weekly vault health heartbeat to ntfy.sh";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment.XDG_CACHE_HOME = "/var/cache/vault-heartbeat";
        serviceConfig = systemdLib.hardenedServiceConfig // {
          Type = "oneshot";
          ExecStart = lib.getExe heartbeatScript;
          CacheDirectory = "vault-heartbeat";
          ReadOnlyPaths = lib.optional extremeProResticEnabled "-${extremeProMountPoint}";
        };
      };
    };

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
