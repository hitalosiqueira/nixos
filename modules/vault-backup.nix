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
  extremeProResticRepo = "${cfg.extremeProRestic.mountPoint}/${cfg.extremeProRestic.repoSubdir}";
  restServerDataDir = "${cfg.restServer.mountPoint}/${cfg.restServer.dataSubdir}";

  vaultBackupPaths = [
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
  ++ lib.optional (lib.attrByPath [
    "services"
    "vaultSyncthing"
    "enable"
  ] false config) "${config.services.vaultSyncthing.dataDir}/steamdeck"
  ++ lib.optional (
    lib.attrByPath [ "services" "vaultMedia" "enable" ] false config
    && lib.attrByPath [ "services" "vaultMedia" "ytSync" "enable" ] false config
  ) "/var/lib/vault-yt-sync";

  vaultBackupExclude = [
    "/srv/media"
    "/var/cache/jellyfin"
    "**/.stfolder"
    "**/.stversions/**"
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

  vaultBackupPruneOpts = [
    "--group-by host"
    "--keep-daily 7"
    "--keep-weekly 4"
    "--keep-monthly 6"
  ];

  mkMountCheckScript =
    name: mountPoint:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        pkgs.coreutils
        pkgs.util-linux
      ];
      text = ''
        set -euo pipefail
        MOUNT_POINT=${lib.escapeShellArg mountPoint}
        ls "$MOUNT_POINT" >/dev/null 2>&1 || true
        mountpoint -q "$MOUNT_POINT"
      '';
    };

  extremeProResticMountCheck = mkMountCheckScript "check-extreme-pro-restic-mount" cfg.extremeProRestic.mountPoint;
  restServerMountCheck = mkMountCheckScript "check-extreme-pro-rest-server-mount" cfg.restServer.mountPoint;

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

  extremeProMirrorScript = pkgs.writeShellApplication {
    name = "vault-steamdeck-extreme-pro-mirror";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.rsync
      pkgs.util-linux
    ];
    text = ''
      set -euo pipefail

      SOURCE_DIR=${lib.escapeShellArg cfg.extremeProMirror.sourceDir}
      MOUNT_POINT=${lib.escapeShellArg cfg.extremeProMirror.mountPoint}
      TARGET_DIR="''${MOUNT_POINT}/${cfg.extremeProMirror.targetSubdir}"

      if [ ! -d "$SOURCE_DIR" ]; then
        echo "Steam Deck Syncthing directory $SOURCE_DIR does not exist yet; skipping mirror."
        exit 0
      fi

      # Trigger systemd automount if the external SSD is attached, then verify it is truly mounted.
      ls "$MOUNT_POINT" >/dev/null 2>&1 || true
      if ! mountpoint -q "$MOUNT_POINT"; then
        echo "External storage $MOUNT_POINT is not mounted (drive unplugged); skipping mirror."
        exit 0
      fi

      mkdir -p "$TARGET_DIR"
      echo "==> Mirroring $SOURCE_DIR -> $TARGET_DIR (exFAT-safe rsync)..."
      rsync -rltD --delete \
        --no-owner --no-group --no-perms \
        --modify-window=2 \
        --exclude='.stfolder' \
        --exclude='.stignore' \
        --exclude='.stversions/' \
        --exclude='.last-mirror' \
        "$SOURCE_DIR/" "$TARGET_DIR/"

      date -u +%Y-%m-%dT%H:%M:%SZ > "$TARGET_DIR/.last-mirror"
      echo "==> Extreme Pro Steam Deck backup mirror complete."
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

    extremeProMirror = {
      enable = lib.mkEnableOption "daily exFAT-safe rsync mirror of Steam Deck saves/screenshots onto external Extreme Pro SSD";

      sourceDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/syncthing/steamdeck";
        description = "Source directory on vault containing synced Steam Deck saves and screenshots.";
      };

      mountPoint = lib.mkOption {
        type = lib.types.str;
        default = "/mnt/extreme-pro";
        description = "Mount point of the external Extreme Pro USB SSD (must be mounted to run).";
      };

      targetSubdir = lib.mkOption {
        type = lib.types.str;
        default = "backups/steamdeck";
        description = "Subdirectory inside mountPoint where Steam Deck saves and screenshots are mirrored.";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "daily";
        description = "Systemd OnCalendar schedule for mirroring Steam Deck backups to Extreme Pro.";
      };
    };

    extremeProRestic = {
      enable = lib.mkEnableOption "secondary encrypted Restic backup of vault services onto external Extreme Pro SSD";

      mountPoint = lib.mkOption {
        type = lib.types.str;
        default = "/mnt/extreme-pro";
        description = "Mount point of the external Extreme Pro USB SSD (skipped cleanly when unplugged).";
      };

      repoSubdir = lib.mkOption {
        type = lib.types.str;
        default = "backups/vault-restic";
        description = "Subdirectory inside mountPoint storing the encrypted vault Restic repository.";
      };

      timerConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "20m";
        };
        description = "Systemd timer schedule for local Extreme Pro Restic backups.";
      };
    };

    restServer = {
      enable = lib.mkEnableOption "Tailscale-only Caddy HTTPS restic-rest-server storing workstation Restic backups on Extreme Pro SSD";

      domain = lib.mkOption {
        type = lib.types.str;
        default = "vault.tail04b7a1.ts.net";
        description = "Tailscale HTTPS domain served by Caddy in front of restic-rest-server.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 8458;
        description = "Tailscale-only HTTPS port exposed by Caddy for restic-rest-server.";
      };

      listenPort = lib.mkOption {
        type = lib.types.port;
        default = 8000;
        description = "Localhost port on which restic-rest-server listens behind Caddy.";
      };

      mountPoint = lib.mkOption {
        type = lib.types.str;
        default = "/mnt/extreme-pro";
        description = "Mount point of the external Extreme Pro USB SSD.";
      };

      dataSubdir = lib.mkOption {
        type = lib.types.str;
        default = "backups/restic";
        description = "Subdirectory inside mountPoint where restic-rest-server stores remote Restic repositories.";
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

    environment.systemPackages = [
      verifyScript
    ]
    ++ lib.optional cfg.extremeProMirror.enable extremeProMirrorScript;

    services.postgresqlBackup = lib.mkIf pgEnabled {
      enable = true;
      backupAll = true;
      location = pgBackupDir;
      compression = "zstd";
      startAt = "daily";
    };

    services.restic.backups = {
      vaultwarden = {
        inherit (cfg) repository timerConfig;
        initialize = true;
        paths = vaultBackupPaths;
        exclude = vaultBackupExclude;
        passwordFile = effectivePasswordFile;
        runCheck = true;
        checkOpts = [
          "--read-data-subset=10%"
        ];
        pruneOpts = vaultBackupPruneOpts;
      }
      // lib.optionalAttrs (effectiveRcloneConfigFile != null) {
        rcloneConfigFile = effectiveRcloneConfigFile;
      };
    }
    // lib.optionalAttrs cfg.extremeProRestic.enable {
      vaultwarden-extreme-pro = {
        repository = extremeProResticRepo;
        inherit (cfg.extremeProRestic) timerConfig;
        initialize = true;
        paths = vaultBackupPaths;
        exclude = vaultBackupExclude;
        passwordFile = effectivePasswordFile;
        runCheck = true;
        checkOpts = [
          "--read-data-subset=10%"
        ];
        pruneOpts = vaultBackupPruneOpts;
      };
    };

    services.restic.server = lib.mkIf cfg.restServer.enable {
      enable = true;
      dataDir = restServerDataDir;
      listenAddress = "127.0.0.1:${toString cfg.restServer.listenPort}";
      extraFlags = [ "--no-auth" ];
    };

    services.tailscale.permitCertUid = lib.mkIf cfg.restServer.enable (
      lib.mkDefault config.services.caddy.user
    );

    services.caddy = lib.mkIf cfg.restServer.enable {
      enable = true;
      virtualHosts."https://${cfg.restServer.domain}:${toString cfg.restServer.port}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "SAMEORIGIN"
          Referrer-Policy "no-referrer"
          -Server
        }

        reverse_proxy 127.0.0.1:${toString cfg.restServer.listenPort} {
          flush_interval -1
        }
      '';
    };

    networking.firewall.interfaces.${config.services.tailscale.interfaceName} =
      lib.mkIf cfg.restServer.enable
        {
          allowedTCPPorts = [ cfg.restServer.port ];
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
    }
    // lib.optionalAttrs cfg.extremeProRestic.enable {
      restic-backups-vaultwarden-extreme-pro = {
        after = [
          "local-fs.target"
          "backup-vaultwarden.service"
        ]
        ++ lib.optional pgEnabled "postgresqlBackup.service";
        requires = [
          "backup-vaultwarden.service"
        ]
        ++ lib.optional pgEnabled "postgresqlBackup.service";
        serviceConfig = systemdLib.hardenedServiceConfig // {
          ExecCondition = lib.getExe extremeProResticMountCheck;
          ExecStartPre = lib.mkBefore [
            "${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg extremeProResticRepo}"
          ];
          Nice = 19;
          IOSchedulingClass = "idle";
          ReadWritePaths = [ "-${cfg.extremeProRestic.mountPoint}" ];
        };
      };
    }
    // lib.optionalAttrs cfg.restServer.enable {
      restic-rest-server = {
        after = [ "local-fs.target" ];
        serviceConfig = {
          ExecCondition = lib.getExe restServerMountCheck;
          ExecStartPre = lib.mkBefore [
            "+${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg restServerDataDir}"
          ];
          ReadWritePaths = lib.mkForce [ "-${restServerDataDir}" ];
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictNamespaces = true;
          LockPersonality = true;
        };
      };
    }
    // lib.optionalAttrs cfg.extremeProMirror.enable {
      vault-steamdeck-extreme-pro-mirror = {
        description = "Mirror Steam Deck saves and screenshots to Extreme Pro external SSD";
        after = [ "local-fs.target" ];
        serviceConfig = systemdLib.hardenedServiceConfig // {
          Type = "oneshot";
          ExecStart = lib.getExe extremeProMirrorScript;
          Nice = 19;
          IOSchedulingClass = "idle";
          ReadOnlyPaths = [ "-${cfg.extremeProMirror.sourceDir}" ];
          ReadWritePaths = [ "-${cfg.extremeProMirror.mountPoint}" ];
        };
      };
    };

    systemd.timers =
      lib.optionalAttrs cfg.verifyTimer.enable {
        restic-vaultwarden-verify = {
          description = "Periodic Vaultwarden Restic restore drill timer";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.verifyTimer.calendar;
            Persistent = true;
            RandomizedDelaySec = "1h";
          };
        };
      }
      // lib.optionalAttrs cfg.extremeProMirror.enable {
        vault-steamdeck-extreme-pro-mirror = {
          description = "Daily Steam Deck save mirror to Extreme Pro external SSD";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.extremeProMirror.calendar;
            Persistent = true;
            RandomizedDelaySec = "15m";
          };
        };
      };
  };
}
