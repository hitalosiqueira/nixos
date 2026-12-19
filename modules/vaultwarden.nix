{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultwardenServer;
  listenAddress = "127.0.0.1";
  listenPort = 8222;
in
{
  options.services.vaultwardenServer = {
    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Vaultwarden.";
    };
  };

  config = {
    services.tailscale.permitCertUid = config.services.caddy.user;

    services.vaultwarden = {
      enable = true;
      backupDir = "/var/backup/vaultwarden";

      config = {
        ROCKET_ADDRESS = listenAddress;
        ROCKET_PORT = listenPort;
        DOMAIN = "https://${cfg.domain}";

        SIGNUPS_ALLOWED = false;
        INVITATIONS_ALLOWED = false;
        SHOW_PASSWORD_HINT = false;
        WEBSOCKET_ENABLED = true;
        DISABLE_ICON_DOWNLOAD = true;
      };
    };

    systemd.services.vaultwarden.serviceConfig = {
      IPAddressDeny = "any";
      IPAddressAllow = "localhost";
    };

    systemd.services.backup-vaultwarden.serviceConfig = {
      UMask = "0077";
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      PrivateNetwork = true;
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
      CapabilityBoundingSet = "";
      ReadWritePaths = [
        "/var/lib/vaultwarden"
        config.services.vaultwarden.backupDir
      ];
    };

    services.caddy = {
      enable = true;
      globalConfig = ''
        auto_https disable_redirects
      '';

      virtualHosts."https://${cfg.domain}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "DENY"
          Referrer-Policy "no-referrer"
          Permissions-Policy "geolocation=(), microphone=(), camera=()"
          -Server
        }

        reverse_proxy ${listenAddress}:${toString listenPort}
      '';
    };

    systemd.services.caddy = {
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
      serviceConfig = {
        PrivateTmp = true;
        ProtectSystem = "strict";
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

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      443
    ];
  };
}
