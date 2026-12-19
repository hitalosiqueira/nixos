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
    // lib.genAttrs monitoredServices (_: {
      unitConfig.OnFailure = "notify-failure@%n.service";
    });
  };
}
