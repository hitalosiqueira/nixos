{
  config,
  inputs,
  lib,
  ...
}:
let
  cfg = config.services.vaultBackup;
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

    services.restic.backups.vaultwarden = {
      inherit (cfg) repository timerConfig;
      initialize = true;
      paths = [ config.services.vaultwarden.backupDir ];
      passwordFile = effectivePasswordFile;
      runCheck = true;
      checkOpts = [
        "--read-data-subset=10%"
      ];
      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
    }
    // lib.optionalAttrs (effectiveRcloneConfigFile != null) {
      rcloneConfigFile = effectiveRcloneConfigFile;
    };

    systemd.services.restic-backups-vaultwarden = {
      after = [
        "network-online.target"
        "backup-vaultwarden.service"
      ];
      wants = [ "network-online.target" ];
      requires = [ "backup-vaultwarden.service" ];
      serviceConfig = {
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
        ReadWritePaths = lib.optional isLocalRepo cfg.repository;
      };
    };
  };
}
