{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  systemdLib = import ../lib/systemd.nix;
  cfg = config.services.vaultBackup;
  pgEnabled = config.services.postgresql.enable;
  pgBackupDir = "/var/backup/postgresql";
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
  isLocalRepo = lib.hasPrefix "/" cfg.repository;

  verifyScript = pkgs.writeShellApplication {
    name = "restic-vaultwarden-verify";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.sqlite
    ];
    text = ''
      RESTIC_BIN="/run/current-system/sw/bin/restic-vaultwarden"
      if [ ! -x "$RESTIC_BIN" ]; then
        echo "ERROR: $RESTIC_BIN not found." >&2
        exit 1
      fi

      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT

      echo "==> Checking latest Vaultwarden snapshot..."
      SNAP_ID="$("$RESTIC_BIN" --no-lock snapshots --latest 1 --json | jq -r 'max_by(.time).short_id // empty')"
      if [ -z "$SNAP_ID" ]; then
        echo "ERROR: No snapshots found in Vaultwarden Restic repository." >&2
        exit 1
      fi
      echo "Latest snapshot: $SNAP_ID"

      echo "==> Running repository integrity check (5% data subset)..."
      "$RESTIC_BIN" check --read-data-subset=5%

      echo "==> Restoring Vaultwarden SQLite database into temporary directory..."
      "$RESTIC_BIN" --no-lock restore "$SNAP_ID" --target "$TMP_DIR" --include "${config.services.vaultwarden.backupDir}/db.sqlite3"

      RESTORED_DB="$TMP_DIR${config.services.vaultwarden.backupDir}/db.sqlite3"
      if [ ! -s "$RESTORED_DB" ]; then
        echo "ERROR: Restored database missing or empty: $RESTORED_DB" >&2
        exit 1
      fi

      echo "==> Running SQLite PRAGMA integrity_check..."
      CHECK_RES="$(sqlite3 "$RESTORED_DB" "PRAGMA integrity_check;")"
      if [ "$CHECK_RES" != "ok" ]; then
        echo "ERROR: SQLite integrity_check failed: $CHECK_RES" >&2
        exit 1
      fi
      echo "OK: Vaultwarden snapshot $SNAP_ID verified ($(stat -c %s "$RESTORED_DB") bytes, SQLite integrity: ok)."
    '';
  };
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  options.services.vaultBackup = {
    enable = lib.mkEnableOption "automated off-site Restic backups for Vaultwarden via Rclone";

    repository = lib.mkOption {
      type = lib.types.str;
      example = "rclone:gdrive:vaultwarden-restic";
      description = "Restic Rclone repository URL (e.g. Google Drive remote).";
    };

    sopsFile = lib.mkOption {
      type = lib.types.path;
      default = ../secrets/vault.yaml;
      description = "Path to the sops-encrypted YAML file containing restic/password and restic/rclone_conf.";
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

    timerConfig = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {
        OnCalendar = "daily";
        Persistent = true;
      };
      description = "Systemd timer schedule for off-site Restic backups.";
    };

    verifyTimer = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Periodically run restic-vaultwarden-verify (5% check + SQLite restore & PRAGMA integrity_check).";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "monthly";
        description = "Systemd OnCalendar schedule for automated Vaultwarden restore drills.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    sops = lib.mkIf useSops {
      defaultSopsFile = cfg.sopsFile;
      age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets = {
        "restic/password".mode = "0400";
        "restic/rclone_conf".mode = "0400";
      };
    };

    systemd.tmpfiles.rules = lib.optional isLocalRepo "d ${cfg.repository} 0700 root root -";

    environment.systemPackages = [ verifyScript ];

    services.postgresqlBackup = lib.mkIf pgEnabled {
      enable = true;
      backupAll = true;
      location = pgBackupDir;
      compression = "zstd";
      startAt = "daily";
    };

    services.restic.backups.vaultwarden = {
      inherit (cfg) repository timerConfig;
      initialize = true;
      paths = [
        config.services.vaultwarden.backupDir
      ]
      ++ lib.optional pgEnabled pgBackupDir
      ++ lib.optional config.services.linkding.enable config.services.linkding.dataDir
      ++ lib.optional config.services.ntfy-sh.enable "/var/lib/ntfy-sh"
      ++ lib.optionals config.services.jellyfin.enable [
        config.services.jellyfin.configDir
        "${config.services.jellyfin.dataDir}/data"
      ]
      ++ lib.optional config.services.seerr.enable (
        if config.services.seerr.stateRevision >= 1 then
          "/var/lib/private/seerr"
        else
          "/var/lib/private/jellyseerr/config"
      )
      ++ lib.optional config.services.sonarr.enable config.services.sonarr.dataDir
      ++ lib.optional config.services.radarr.enable config.services.radarr.dataDir
      ++ lib.optional config.services.bazarr.enable config.services.bazarr.dataDir
      ++ lib.optional config.services.prowlarr.enable "/var/lib/private/prowlarr"
      ++ lib.optional config.services.beszel.hub.enable config.services.beszel.hub.dataDir
      ++ lib.optional (
        lib.attrByPath [ "services" "vaultMedia" "enable" ] false config
        && lib.attrByPath [ "services" "vaultMedia" "ytSync" "enable" ] false config
      ) "/var/lib/vault-yt-sync";
      exclude = [
        "/srv/media"
        "/var/cache/jellyfin"
        "**/transcodes/**"
        "**/metadata/**"
        "**/MediaCover/**"
        "**/Backups/**"
        "**/logs/**"
        "**/log/**"
        "**/cache/**"
        "**/Sentry/**"
        "*.log"
        "*.db-wal"
        "*.db-shm"
      ];
      passwordFile = effectivePasswordFile;
      runCheck = true;
      checkOpts = [
        "--read-data-subset=10%"
      ];
      pruneOpts = [
        "--group-by host"
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
    }
    // lib.optionalAttrs (effectiveRcloneConfigFile != null) {
      rcloneConfigFile = effectiveRcloneConfigFile;
    };

    systemd.services = {
      restic-backups-vaultwarden = {
        after = [
          "network-online.target"
          "backup-vaultwarden.service"
        ]
        ++ lib.optional pgEnabled "postgresqlBackup.service";
        wants = [ "network-online.target" ];
        requires = [
          "backup-vaultwarden.service"
        ]
        ++ lib.optional pgEnabled "postgresqlBackup.service";
        serviceConfig = systemdLib.hardenedServiceConfig // {
          ReadWritePaths = lib.optional isLocalRepo cfg.repository;
        };
      };
    }
    // lib.optionalAttrs cfg.verifyTimer.enable {
      restic-vaultwarden-verify = {
        description = "Monthly Vaultwarden Restic restore drill and SQLite integrity check";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = systemdLib.hardenedServiceConfig // {
          Type = "oneshot";
          ExecStart = lib.getExe verifyScript;
          CacheDirectory = "restic-backups-vaultwarden";
          Nice = 19;
          IOSchedulingClass = "idle";
          ReadWritePaths = lib.optional isLocalRepo cfg.repository;
        };
      };
    };

    systemd.timers = lib.mkIf cfg.verifyTimer.enable {
      restic-vaultwarden-verify = {
        description = "Periodic Vaultwarden Restic restore drill timer";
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
