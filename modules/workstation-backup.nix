{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
  cfg = config.services.workstationBackup;
  homeDir = "/home/${cfg.user}";

  notifyScript = pkgs.writeShellApplication {
    name = "workstation-notify-failure";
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
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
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

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "${homeDir}/.ssh"
        "${homeDir}/.gnupg"
        "${homeDir}/.yubico"
        "${homeDir}/.config/sops"
        "${homeDir}/Documents"
        "${homeDir}/Pictures"
        "${homeDir}/Projects"
        "${homeDir}/workspace"
      ];
      description = "List of paths to include in the workstation Restic backup.";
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
      ];
      description = "Glob patterns excluded from the workstation Restic backup.";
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

    alerts.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Send ntfy.sh push alerts when the workstation backup service fails.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops = {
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

    services.restic.backups.workstation = {
      inherit (cfg)
        repository
        paths
        exclude
        timerConfig
        ;
      initialize = true;
      passwordFile = config.sops.secrets."restic/password".path;
      rcloneConfigFile = config.sops.secrets."restic/rclone_conf".path;
      runCheck = true;
      checkOpts = [
        "--read-data-subset=5%"
      ];
      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
      extraBackupArgs = [
        "--one-file-system"
        "--exclude-caches"
      ];
    };

    systemd.services = {
      restic-backups-workstation = {
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.OnFailure = lib.mkIf cfg.alerts.enable "notify-failure@%n.service";
      };
    }
    // lib.optionalAttrs cfg.alerts.enable {
      "notify-failure@" = {
        description = "Send ntfy.sh alert when %i fails";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe notifyScript} %i";
        };
      };
    };
  };
}
