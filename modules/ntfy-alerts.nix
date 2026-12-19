{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ntfyAlerts;

  notifyScript = pkgs.writeShellApplication {
    name = "ntfy-notify-failure";
    runtimeInputs = [
      pkgs.curl
      pkgs.systemd
    ];
    text = ''
      UNIT="''${1:-unknown}"
      NTFY_URL="$(cat "${cfg.urlFile}")"
      LOGS="$(journalctl -u "$UNIT" -n 20 --no-pager 2>&1 || true)"

      curl -fsS \
        --connect-timeout 10 \
        --max-time 30 \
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
    name = "ntfy-notify-smartd";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      NTFY_URL="$(cat "${cfg.urlFile}")"
      TITLE="${config.networking.hostName}: ''${SMARTD_SUBJECT:-SMART alert on ''${SMARTD_DEVICE:-disk}}"
      BODY="$(head -c 3500 || true)"

      curl -fsS \
        --connect-timeout 10 \
        --max-time 30 \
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
  options.services.ntfyAlerts = {
    enable = lib.mkEnableOption "systemd OnFailure push alerts via ntfy.sh";

    urlFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to a file containing the ntfy.sh topic URL.";
    };

    services = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Systemd service names (without .service) wired to notify-failure@ on failure.";
    };

    smartd.enable = lib.mkEnableOption "smartd disk health monitoring with ntfy.sh push alerts";
  };

  config = lib.mkIf cfg.enable {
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
        };
      };
    }
    // lib.genAttrs monitoredServices (_: {
      unitConfig.OnFailure = "notify-failure@%n.service";
    });
  };
}
