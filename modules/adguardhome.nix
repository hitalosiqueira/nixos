{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultAdguard;
in
{
  options.services.vaultAdguard = {
    enable = lib.mkEnableOption "declarative AdGuard Home DNS adblocker behind Tailscale-only Caddy UI";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of the AdGuard Home Web UI.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8447;
      description = "Tailscale-only HTTPS port exposed by Caddy for the AdGuard Home Web UI.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 3000;
      description = "Localhost port on which the AdGuard Home Web UI listens behind Caddy.";
    };

    openDnsOnLan = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open DNS (53/tcp and 53/udp) on all interfaces for home LAN + Tailscale; when false, allow DNS on tailscale0 only.";
    };

    rewrites = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            domain = lib.mkOption {
              type = lib.types.str;
              description = "Local domain name to rewrite (e.g. media.home).";
            };
            answer = lib.mkOption {
              type = lib.types.str;
              description = "IP address or target hostname returned by AdGuard Home.";
            };
          };
        }
      );
      default = [ ];
      description = "Declarative AdGuard Home DNS rewrites for LAN services.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Free port 53 so AdGuard Home can bind 0.0.0.0:53 while keeping systemd-resolved active for vault itself.
    services.resolved.settings.Resolve.DNSStubListener = "no";

    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.adguardhome = {
      enable = true;
      mutableSettings = false;
      openFirewall = false;
      settings = {
        http.address = "127.0.0.1:${toString cfg.listenPort}";
        users = [ ];
        dns = {
          bind_hosts = [ "0.0.0.0" ];
          port = 53;
          upstream_dns = [
            "tls://1.1.1.1"
            "tls://1.0.0.1"
            "tls://9.9.9.9"
            "tls://149.112.112.112"
          ];
          upstream_mode = "load_balance";
          bootstrap_dns = [
            "1.1.1.1"
            "9.9.9.9"
          ];
          fallback_dns = [
            "https://dns.cloudflare.com/dns-query"
            "https://dns.quad9.net/dns-query"
          ];
          enable_dnssec = true;
          cache_size = 4194304;
          cache_optimistic = true;
          ratelimit = 0;
          protection_enabled = true;
          filtering_enabled = true;
        };
        filtering = {
          protection_enabled = true;
          filtering_enabled = true;
          filters_update_interval = 24;
          rewrites = map (r: {
            inherit (r) domain answer;
            enabled = true;
          }) cfg.rewrites;
        };
        filters = [
          {
            id = 1;
            enabled = true;
            name = "AdGuard DNS filter";
            url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
          }
          {
            id = 2;
            enabled = true;
            name = "HaGeZi's Pro Blocklist";
            url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/pro.txt";
          }
        ];
        querylog = {
          enabled = true;
          interval = "168h";
        };
        statistics = {
          enabled = true;
          interval = "168h";
        };
        dhcp.enabled = false;
      };
    };

    services.caddy = {
      enable = true;
      virtualHosts."https://${cfg.domain}:${toString cfg.port}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "SAMEORIGIN"
          Referrer-Policy "no-referrer"
          -Server
        }

        reverse_proxy 127.0.0.1:${toString cfg.listenPort}
      '';
    };

    networking.firewall = {
      allowedTCPPorts = lib.optional cfg.openDnsOnLan 53;
      allowedUDPPorts = lib.optional cfg.openDnsOnLan 53;
      interfaces.${config.services.tailscale.interfaceName} = {
        allowedTCPPorts = [ cfg.port ] ++ lib.optional (!cfg.openDnsOnLan) 53;
        allowedUDPPorts = lib.optional (!cfg.openDnsOnLan) 53;
      };
    };
  };
}
