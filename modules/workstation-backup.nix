{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
  systemdLib = import ../lib/systemd.nix;
  cfg = config.services.workstationBackup;
  homeDir = "/home/${cfg.user}";
  useSops = cfg.passwordFile == null;
  effectivePasswordFile =
    if cfg.passwordFile != null then cfg.passwordFile else config.sops.secrets."restic/password".path;
  effectiveRcloneConfigFile =
    if cfg.rcloneConfigFile != null then
      cfg.rcloneConfigFile
    else if useSops then
      config.sops.secrets."restic/rclone_conf".path
    else
      null;
  effectiveUrlFile =
    if cfg.urlFile != null then cfg.urlFile else config.sops.secrets."alerts/ntfy_url".path;
  lanzabooteEnabled = lib.attrByPath [ "boot" "lanzaboote" "enable" ] false config;
  lanzabootePkiBundle = lib.attrByPath [ "boot" "lanzaboote" "pkiBundle" ] null config;
  isLocalRepo = lib.hasPrefix "/" cfg.repository;
  isSecondaryLocalRepo = cfg.secondary.enable && lib.hasPrefix "/" cfg.secondary.repository;

  backupPaths =
    cfg.paths
    ++ cfg.extraPaths
    ++ lib.optional (cfg.backupSecureBootKeys && lanzabootePkiBundle != null) lanzabootePkiBundle;

  backupPruneOpts = [
    "--group-by host"
    "--keep-daily 7"
    "--keep-weekly 4"
    "--keep-monthly 6"
  ];

  backupExtraArgs = [
    "--one-file-system"
    "--exclude-caches"
  ];

  secondaryHealthCheckScript = pkgs.writeShellApplication {
    name = "workstation-backup-secondary-check";
    runtimeInputs = [
      pkgs.curl
    ];
    text = ''
      set -euo pipefail
      URL=${
        lib.escapeShellArg (
          if cfg.secondary.healthCheckUrl != null then cfg.secondary.healthCheckUrl else ""
        )
      }
      code="$(curl -sS --connect-timeout 5 --max-time 8 -o /dev/null -w '%{http_code}' "$URL" || true)"
      [ -n "$code" ] && [ "$code" != "000" ] && [ "$code" -lt 500 ]
    '';
  };

  freshnessCheckScript = pkgs.writeShellApplication {
    name = "workstation-backup-check";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      NTFY_URL="$(cat "${effectiveUrlFile}")"
      RESTIC_BIN="/run/current-system/sw/bin/restic-workstation"
      NOW_EPOCH="$(date +%s)"

      WARN=""
      if [ -x "$RESTIC_BIN" ]; then
        SNAP_TIME="$("$RESTIC_BIN" --no-lock --cache-dir /var/cache/workstation-backup-check snapshots --latest 1 --json 2>/dev/null | jq -r 'max_by(.time).time // empty' || true)"
        if [ -n "$SNAP_TIME" ]; then
          SNAP_EPOCH="$(date -d "$SNAP_TIME" +%s 2>/dev/null || echo 0)"
          AGE_HOURS=$(( (NOW_EPOCH - SNAP_EPOCH) / 3600 ))
          if [ "$SNAP_EPOCH" -eq 0 ] || [ "$AGE_HOURS" -gt ${toString cfg.freshnessCheck.maxBackupAgeHours} ]; then
            WARN="''${WARN}- Latest workstation Restic snapshot is ''${AGE_HOURS}h old (last: ''${SNAP_TIME}, threshold: ${toString cfg.freshnessCheck.maxBackupAgeHours}h)."$'\n'
          fi
        else
          WARN="''${WARN}- Failed to query latest workstation Restic snapshot (possible rclone/OAuth or network error)."$'\n'
        fi
      else
        WARN="''${WARN}- Restic wrapper $RESTIC_BIN not found."$'\n'
      fi

      ${lib.optionalString cfg.secondary.enable ''
        SEC_BIN="/run/current-system/sw/bin/restic-${cfg.secondary.name}"
        SEC_CHECK_OK=1
        ${lib.optionalString (cfg.secondary.healthCheckUrl != null) ''
          SEC_CODE="$(curl -sS --connect-timeout 5 --max-time 8 -o /dev/null -w '%{http_code}' ${lib.escapeShellArg cfg.secondary.healthCheckUrl} || true)"
          if [ -z "$SEC_CODE" ] || [ "$SEC_CODE" = "000" ] || [ "$SEC_CODE" -ge 500 ]; then
            SEC_CHECK_OK=0
          fi
        ''}
        if [ "$SEC_CHECK_OK" -eq 1 ] && [ -x "$SEC_BIN" ]; then
          SEC_TIME="$("$SEC_BIN" --no-lock --cache-dir /var/cache/workstation-backup-check snapshots --latest 1 --json 2>/dev/null | jq -r 'max_by(.time).time // empty' || true)"
          if [ -n "$SEC_TIME" ]; then
            SEC_EPOCH="$(date -d "$SEC_TIME" +%s 2>/dev/null || echo 0)"
            SEC_AGE_HOURS=$(( (NOW_EPOCH - SEC_EPOCH) / 3600 ))
            if [ "$SEC_EPOCH" -eq 0 ] || [ "$SEC_AGE_HOURS" -gt ${toString cfg.freshnessCheck.maxBackupAgeHours} ]; then
              WARN="''${WARN}- Latest secondary Restic snapshot (${cfg.secondary.name}) is ''${SEC_AGE_HOURS}h old (last: ''${SEC_TIME}, threshold: ${toString cfg.freshnessCheck.maxBackupAgeHours}h)."$'\n'
            fi
          else
            WARN="''${WARN}- Failed to query latest secondary Restic snapshot (${cfg.secondary.name})."$'\n'
          fi
        fi
      ''}

      DISK_PCT="$(df --output=pcent / | tail -n 1 | tr -dc '0-9')"
      if [ -n "$DISK_PCT" ] && [ "$DISK_PCT" -ge ${toString cfg.freshnessCheck.diskWarnPercent} ]; then
        WARN="''${WARN}- Root disk usage is ''${DISK_PCT}% (threshold: ${toString cfg.freshnessCheck.diskWarnPercent}%)."$'\n'
      fi

      ${lib.concatMapStringsSep "\n" (stamp: ''
        if [ -f ${lib.escapeShellArg stamp.path} ]; then
          STAMP_EPOCH="$(stat -c %Y ${lib.escapeShellArg stamp.path} 2>/dev/null || echo 0)"
          STAMP_AGE_HOURS=$(( (NOW_EPOCH - STAMP_EPOCH) / 3600 ))
          if [ "$STAMP_EPOCH" -eq 0 ] || [ "$STAMP_AGE_HOURS" -gt ${toString stamp.maxAgeHours} ]; then
            WARN="''${WARN}- ${stamp.label} is ''${STAMP_AGE_HOURS}h old (file: ${stamp.path}, threshold: ${toString stamp.maxAgeHours}h)."$'\n'
          fi
        else
          WARN="''${WARN}- ${stamp.label} stamp file missing (${stamp.path})."$'\n'
        fi
      '') cfg.freshnessCheck.stampFiles}

      if [ -n "$WARN" ]; then
        curl -fsS \
          --connect-timeout 10 \
          --max-time 30 \
          --retry 3 \
          --retry-delay 5 \
          --retry-connrefused \
          -H "Title: ${config.networking.hostName}: workstation health alert" \
          -H "Priority: high" \
          -H "Tags: warning,rotating_light" \
          --data-binary "$WARN" \
          "$NTFY_URL"
      fi
    '';
  };

  verifyScript = pkgs.writeShellApplication {
    name = "restic-workstation-verify";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      RESTIC_BIN="/run/current-system/sw/bin/restic-workstation"
      if [ ! -x "$RESTIC_BIN" ]; then
        echo "ERROR: $RESTIC_BIN not found." >&2
        exit 1
      fi

      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT

      echo "==> Checking latest workstation snapshot..."
      SNAP_ID="$("$RESTIC_BIN" --no-lock snapshots --latest 1 --json | jq -r 'max_by(.time).short_id // empty')"
      if [ -z "$SNAP_ID" ]; then
        echo "ERROR: No snapshots found in workstation Restic repository." >&2
        exit 1
      fi
      echo "Latest snapshot: $SNAP_ID"

      echo "==> Running repository integrity check (1% data subset)..."
      "$RESTIC_BIN" check --read-data-subset=1%

      echo "==> Selecting canary file from snapshot $SNAP_ID..."
      CANARY="$("$RESTIC_BIN" --no-lock ls --json "$SNAP_ID" | jq -r 'select(.type == "file") | .path' | head -n 1)"
      if [ -z "$CANARY" ]; then
        echo "ERROR: Latest snapshot $SNAP_ID contains no files." >&2
        exit 1
      fi
      echo "Restoring canary: $CANARY"
      "$RESTIC_BIN" --no-lock restore "$SNAP_ID" --target "$TMP_DIR" --include "$CANARY"

      RESTORED="$TMP_DIR$CANARY"
      if [ ! -f "$RESTORED" ]; then
        echo "ERROR: Canary file failed to restore to $RESTORED." >&2
        exit 1
      fi
      echo "OK: Workstation snapshot $SNAP_ID verified ($(stat -c %s "$RESTORED") bytes restored, cleaned up on exit)."
    '';
  };
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
    ./ntfy-alerts.nix
  ];

  options.services.workstationBackup = {
    enable = lib.mkEnableOption "automated off-site Restic backups for workstation data via Rclone";

    user = lib.mkOption {
      type = lib.types.str;
      default = identity.username;
      description = "Username whose home directory paths are backed up.";
    };

    repository = lib.mkOption {
      type = lib.types.str;
      example = "rclone:gdrive:hsiq-restic";
      description = "Restic Rclone repository URL (e.g. Google Drive remote).";
    };

    sopsFile = lib.mkOption {
      type = lib.types.path;
      default = ../secrets/hsiq.yaml;
      description = "Path to the sops-encrypted YAML file containing restic and alert secrets.";
    };

    ageKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/home/${identity.username}/.config/sops/age/keys.txt";
      description = "Path to the age private key file used by sops-nix to decrypt secrets.";
    };

    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path to the Restic password file; defaults to the sops-nix secret.";
    };

    rcloneConfigFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path to the Rclone config file; defaults to the sops-nix secret when sops is used.";
    };

    urlFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path to the ntfy.sh URL file; defaults to the sops-nix secret.";
    };

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "${homeDir}/.ssh"
        "${homeDir}/.gnupg"
        "${homeDir}/.yubico"
        "${homeDir}/.config/sops"
        "${homeDir}/.local/share/atuin"
        "${homeDir}/Documents"
        "${homeDir}/Pictures"
        "${homeDir}/Projects"
        "${homeDir}/workspace"
      ];
      description = "List of paths to include in the workstation Restic backup.";
    };

    extraPaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Additional paths appended to services.workstationBackup.paths.";
    };

    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "**/node_modules"
        "**/target"
        "**/.venv"
        "**/__pycache__"
        "**/.direnv"
        "**/result"
        "*.iso"
        "*.chd"
        "*.nsp"
        "*.xci"
        "*.rvz"
        "*.wua"
      ];
      description = "Glob patterns excluded from the workstation Restic backup.";
    };

    backupSecureBootKeys = lib.mkOption {
      type = lib.types.bool;
      default = lanzabooteEnabled;
      description = "Include the lanzaboote/sbctl PKI bundle (/var/lib/sbctl) in the encrypted Restic backup when Secure Boot is enabled.";
    };

    timerConfig = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "30m";
      };
      description = "Systemd timer schedule for workstation Restic backups.";
    };

    secondary = {
      enable = lib.mkEnableOption "secondary encrypted Restic backup target (e.g. vault Extreme Pro REST server over Tailscale)";

      name = lib.mkOption {
        type = lib.types.str;
        default = "workstation-extreme-pro";
        description = "Restic backup job name (creates restic-<name> CLI and restic-backups-<name>.service).";
      };

      repository = lib.mkOption {
        type = lib.types.str;
        default = "rest:https://vault.tail04b7a1.ts.net:8458/hsiq-restic";
        description = "Secondary Restic repository URL (REST server or local path).";
      };

      healthCheckUrl = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional HTTPS URL checked in ExecCondition (skips cleanly if unreachable or HTTP >= 500).";
      };

      timerConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "45m";
        };
        description = "Systemd timer schedule for secondary workstation Restic backups.";
      };
    };

    verifyTimer = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Periodically run restic-workstation-verify (1% check + canary restore drill).";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "monthly";
        description = "Systemd OnCalendar schedule for automated workstation restore drills.";
      };
    };

    alerts.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Send ntfy.sh push alerts when the workstation backup service fails.";
    };

    smartd.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable smartd disk health monitoring with ntfy.sh alerts when alerts are enabled.";
    };

    freshnessCheck = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Periodically verify that the latest workstation Restic snapshot is recent, alerting via ntfy.sh only when stale or unreachable.";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "Sun 10:00";
        description = "Systemd OnCalendar schedule for the workstation backup freshness check.";
      };

      maxBackupAgeHours = lib.mkOption {
        type = lib.types.ints.positive;
        default = 72;
        description = "Send an alert if the latest workstation Restic snapshot is older than this many hours.";
      };

      diskWarnPercent = lib.mkOption {
        type = lib.types.ints.between 1 100;
        default = 85;
        description = "Send an alert when root disk usage meets or exceeds this percentage.";
      };

      stampFiles = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              path = lib.mkOption {
                type = lib.types.str;
                description = "Path to a stamp file whose mtime is checked for freshness.";
              };

              label = lib.mkOption {
                type = lib.types.str;
                description = "Human-readable label included in ntfy.sh alerts.";
              };

              maxAgeHours = lib.mkOption {
                type = lib.types.ints.positive;
                default = 336;
                description = "Send an alert if the stamp file is missing or older than this many hours.";
              };
            };
          }
        );
        default = [ ];
        description = "Optional external sync/harvest stamp files checked for freshness alongside the Restic snapshot.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    sops = lib.mkIf useSops {
      defaultSopsFile = cfg.sopsFile;
      age = {
        keyFile = cfg.ageKeyFile;
        sshKeyPaths = [ ];
      };

      secrets = {
        "restic/password".mode = "0400";
        "restic/rclone_conf".mode = "0400";
      }
      // lib.optionalAttrs cfg.alerts.enable {
        "alerts/ntfy_url".mode = "0400";
      };
    };

    services.restic.backups = {
      workstation = {
        inherit (cfg)
          repository
          exclude
          timerConfig
          ;
        paths = backupPaths;
        initialize = true;
        passwordFile = effectivePasswordFile;
        runCheck = true;
        checkOpts = [
          "--read-data-subset=5%"
        ];
        pruneOpts = backupPruneOpts;
        extraBackupArgs = backupExtraArgs;
      }
      // lib.optionalAttrs (effectiveRcloneConfigFile != null) {
        rcloneConfigFile = effectiveRcloneConfigFile;
      };
    }
    // lib.optionalAttrs cfg.secondary.enable {
      ${cfg.secondary.name} = {
        inherit (cfg) exclude;
        inherit (cfg.secondary) repository timerConfig;
        paths = backupPaths;
        initialize = true;
        passwordFile = effectivePasswordFile;
        runCheck = true;
        checkOpts = [
          "--read-data-subset=5%"
        ];
        pruneOpts = backupPruneOpts;
        extraBackupArgs = backupExtraArgs;
      };
    };

    services.ntfyAlerts = lib.mkIf cfg.alerts.enable {
      enable = true;
      urlFile = effectiveUrlFile;
      smartd.enable = cfg.smartd.enable;
      services = [
        "restic-backups-workstation"
      ]
      ++ lib.optional cfg.secondary.enable "restic-backups-${cfg.secondary.name}"
      ++ lib.optional cfg.verifyTimer.enable "restic-workstation-verify"
      ++ lib.optional cfg.freshnessCheck.enable "workstation-backup-check";
    };

    systemd.tmpfiles.rules =
      lib.optional isLocalRepo "d ${cfg.repository} 0700 root root -"
      ++ lib.optional isSecondaryLocalRepo "d ${cfg.secondary.repository} 0700 root root -";

    environment.systemPackages = [ verifyScript ];

    systemd.services = {
      restic-backups-workstation = {
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = systemdLib.hardenedServiceConfig // {
          ProtectHome = "read-only";
          Nice = 19;
          IOSchedulingClass = "idle";
          ReadWritePaths = lib.optional isLocalRepo cfg.repository;
        };
      };
    }
    // lib.optionalAttrs cfg.secondary.enable {
      "restic-backups-${cfg.secondary.name}" = {
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig =
          systemdLib.hardenedServiceConfig
          // {
            ProtectHome = "read-only";
            Nice = 19;
            IOSchedulingClass = "idle";
            ReadWritePaths = lib.optional isSecondaryLocalRepo cfg.secondary.repository;
          }
          // lib.optionalAttrs (cfg.secondary.healthCheckUrl != null) {
            ExecCondition = lib.getExe secondaryHealthCheckScript;
          };
      };
    }
    // lib.optionalAttrs cfg.verifyTimer.enable {
      restic-workstation-verify = {
        description = "Monthly workstation Restic restore drill (canary restore & integrity check)";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = systemdLib.hardenedServiceConfig // {
          Type = "oneshot";
          ExecStart = lib.getExe verifyScript;
          CacheDirectory = "restic-backups-workstation";
          Nice = 19;
          IOSchedulingClass = "idle";
          ReadWritePaths = lib.optional isLocalRepo cfg.repository;
        };
      };
    }
    // lib.optionalAttrs (cfg.alerts.enable && cfg.freshnessCheck.enable) {
      workstation-backup-check = {
        description = "Check workstation Restic backup freshness and alert via ntfy.sh if stale";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment.XDG_CACHE_HOME = "/var/cache/workstation-backup-check";
        serviceConfig = systemdLib.hardenedServiceConfig // {
          Type = "oneshot";
          ExecStart = lib.getExe freshnessCheckScript;
          CacheDirectory = "workstation-backup-check";
          ProtectHome = if cfg.freshnessCheck.stampFiles != [ ] then "read-only" else true;
        };
      };
    };

    systemd.timers =
      lib.optionalAttrs (cfg.alerts.enable && cfg.freshnessCheck.enable) {
        workstation-backup-check = {
          description = "Periodic workstation Restic backup freshness check timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.freshnessCheck.calendar;
            Persistent = true;
          };
        };
      }
      // lib.optionalAttrs cfg.verifyTimer.enable {
        restic-workstation-verify = {
          description = "Periodic workstation Restic restore drill timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.verifyTimer.calendar;
            Persistent = true;
            RandomizedDelaySec = "1h";
          };
        };
      };
  };
}
