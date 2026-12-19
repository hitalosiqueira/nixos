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
      pkgs.systemd
    ];
    text = ''
      NTFY_URL="$(cat "${config.sops.secrets."alerts/ntfy_url".path}")"
      UPTIME="$(${pkgs.procps}/bin/uptime -p)"
      DISK="$(df -h / --output=used,size,pcent | tail -n 1 | tr -s ' ')"
      SERVICES=""
      for svc in vaultwarden caddy smartd tailscaled; do
        STATE="$(systemctl is-active "$svc" || true)"
        SERVICES="''${SERVICES}''${svc}: ''${STATE}"$'\n'
      done
      BACKUP_RESULT="$(systemctl show restic-backups-vaultwarden.service -p Result --value || true)"
      BACKUP_TIME="$(systemctl show restic-backups-vaultwarden.service -p ExecMainExitTimestamp --value || true)"

      BODY="$(printf 'Uptime: %s\nRoot disk:%s\nLast backup: %s (%s)\n\nServices:\n%s' \
        "$UPTIME" "$DISK" "$BACKUP_RESULT" "$BACKUP_TIME" "$SERVICES")"

      curl -fsS \
        --retry 3 \
        --retry-delay 5 \
        --retry-connrefused \
        -H "Title: ${config.networking.hostName}: weekly heartbeat" \
        -H "Priority: low" \
        -H "Tags: white_check_mark,heart" \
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
