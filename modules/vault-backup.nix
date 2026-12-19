{
  config,
  inputs,
  lib,
  ...
}:
let
  cfg = config.services.vaultBackup;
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
    sops = {
      defaultSopsFile = cfg.sopsFile;
      age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets = {
        "restic/password".mode = "0400";
        "restic/rclone_conf".mode = "0400";
      };
    };

    services.restic.backups.vaultwarden = {
      inherit (cfg) repository timerConfig;
      initialize = true;
      paths = [ config.services.vaultwarden.backupDir ];
      passwordFile = config.sops.secrets."restic/password".path;
      rcloneConfigFile = config.sops.secrets."restic/rclone_conf".path;
      runCheck = true;
      checkOpts = [
        "--read-data-subset=10%"
      ];
      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
    };

    systemd.services.restic-backups-vaultwarden = {
      after = [
        "network-online.target"
        "backup-vaultwarden.service"
      ];
      wants = [ "network-online.target" ];
      requires = [ "backup-vaultwarden.service" ];
    };
  };
}
