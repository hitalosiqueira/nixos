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
  };

  config = lib.mkIf cfg.enable {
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
    // lib.genAttrs cfg.services (_: {
      unitConfig.OnFailure = "notify-failure@%n.service";
    });
  };
}
