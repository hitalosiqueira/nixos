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
