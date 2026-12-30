{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultPortal;

  bitronEnabled = lib.attrByPath [ "services" "vaultBitronGate" "enable" ] false config;
  mediaEnabled = lib.attrByPath [ "services" "vaultMedia" "enable" ] false config;
  metricsEnabled = lib.attrByPath [ "services" "vaultMetrics" "enable" ] false config;
  retroRommEnabled =
    (lib.attrByPath [ "services" "vaultRetroNas" "enable" ] false config)
    && (lib.attrByPath [ "services" "vaultRetroNas" "romm" "enable" ] false config);

  coreSites = [
    {
      title = "Vaultwarden";
      url = "https://${cfg.domain}";
      check-url = "http://127.0.0.1:8222/alive";
      icon = "si:bitwarden";
    }
  ]
  ++ lib.optional config.services.adguardhome.enable {
    title = "AdGuard Home";
    url = "https://${cfg.domain}:${toString config.services.vaultAdguard.port}";
    check-url = "http://127.0.0.1:${toString config.services.vaultAdguard.listenPort}/";
    icon = "si:adguard";
  }
  ++ lib.optional metricsEnabled {
    title = "Beszel Metrics";
    url = "https://${cfg.domain}:${toString config.services.vaultMetrics.port}";
    check-url = "http://127.0.0.1:${toString config.services.vaultMetrics.listenPort}/";
    icon = "si:prometheus";
  }
  ++ lib.optional config.services.miniflux.enable {
    title = "Miniflux RSS";
    url = "https://${cfg.domain}:${toString config.services.vaultMiniflux.port}";
    check-url = "http://127.0.0.1:8080/healthcheck";
    icon = "si:rss";
  }
  ++ lib.optional config.services.linkding.enable {
    title = "Linkding";
    url = "https://${cfg.domain}:${toString config.services.vaultLinkding.port}";
    check-url = "http://127.0.0.1:9090/health";
    icon = "si:bookmarks";
  }
  ++ lib.optional config.services.ntfy-sh.enable {
    title = "ntfy";
    url = "https://${cfg.domain}:${toString config.services.vaultNtfy.port}";
    check-url = "http://127.0.0.1:2586/v1/health";
    icon = "si:ntfy";
  }
  ++ lib.optional config.services.atuin.enable {
    title = "Atuin Sync";
    url = "https://${cfg.domain}:${toString config.services.vaultAtuin.port}";
    check-url = "http://127.0.0.1:8888/healthz";
    icon = "si:gnubash";
  }
  ++ lib.optional bitronEnabled {
    title = "Bitron Gate";
    url = "https://${cfg.domain}:${toString config.services.vaultBitronGate.port}";
    check-url = "http://127.0.0.1:${toString config.services.vaultBitronGate.listenPort}/health";
    icon = "si:esphome";
  };

  mediaSites =
    lib.optionals mediaEnabled (
      [
        {
          title = "Jellyfin";
          url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.jellyfin}";
          check-url = "http://127.0.0.1:8096/health";
          icon = "si:jellyfin";
        }
      ]
      ++ lib.optional config.services.seerr.enable {
        title = "Seerr Requests";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.seerr}";
        check-url = "http://127.0.0.1:${toString config.services.vaultMedia.seerr.listenPort}/api/v1/status";
        icon = "si:plex";
      }
      ++ lib.optional config.services.sonarr.enable {
        title = "Sonarr";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.sonarr}";
        check-url = "http://127.0.0.1:8989/ping";
        icon = "si:sonarr";
      }
      ++ lib.optional config.services.radarr.enable {
        title = "Radarr";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.radarr}";
        check-url = "http://127.0.0.1:7878/ping";
        icon = "si:radarr";
      }
      ++ lib.optional config.services.bazarr.enable {
        title = "Bazarr";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.bazarr}";
        check-url = "http://127.0.0.1:6767/";
        icon = "si:subtitles";
      }
      ++ lib.optional config.services.prowlarr.enable {
        title = "Prowlarr";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.prowlarr}";
        check-url = "http://127.0.0.1:9696/ping";
        icon = "si:prowlarr";
      }
      ++ lib.optional config.services.qbittorrent.enable {
        title = "qBittorrent (VPN)";
        url = "https://${cfg.domain}:${toString config.services.vaultMedia.ports.qbittorrent}";
        check-url = "http://127.0.0.1:${toString config.services.vaultMedia.arr.qbittorrent.webuiPort}/";
        icon = "si:qbittorrent";
      }
    )
    ++ lib.optional retroRommEnabled {
      title = "RomM Retro Games";
      url = "https://${cfg.domain}:${toString config.services.vaultRetroNas.romm.port}";
      check-url = "http://127.0.0.1:${toString config.services.vaultRetroNas.romm.apiPort}/api/heartbeat";
      icon = "si:retroarch";
    };

  lanBookmarkLinks =
    lib.optionals (mediaEnabled && config.services.vaultMedia.openLanAccess) [
      {
        title = "Jellyfin (LAN)";
        url = "http://${config.services.vaultMedia.lanDomains.media}";
      }
    ]
    ++
      lib.optionals
        (mediaEnabled && config.services.vaultMedia.openLanAccess && config.services.seerr.enable)
        [
          {
            title = "Seerr (LAN)";
            url = "http://${config.services.vaultMedia.lanDomains.requests}";
          }
        ]
    ++ lib.optionals (retroRommEnabled && config.services.vaultRetroNas.openLanAccess) [
      {
        title = "RomM Games (LAN)";
        url = "http://${config.services.vaultRetroNas.romm.lanDomain}";
      }
    ];

  lanRewriteEntries = map (domain: {
    inherit domain;
    answer = cfg.lanIp;
  }) cfg.lanDomains;
in
{
  options.services.vaultPortal = {
    enable = lib.mkEnableOption "Glance homelab portal for vault services (Tailscale HTTPS + optional LAN .home)";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Glance.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8442;
      description = "Tailscale-only HTTPS port exposed by Caddy for Glance.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8082;
      description = "Localhost port on which Glance listens behind Caddy.";
    };

    lanIp = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.141";
      description = "Static home LAN IP of vault used for AdGuard Home local DNS rewrites.";
    };

    lanDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "vault.home"
        "home.home"
      ];
      description = "LAN HTTP hostnames routed by Caddy to Glance and registered in AdGuard Home.";
    };

    openLanAccess = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose Glance on LAN HTTP (:80) for vault.home / home.home and register AdGuard Home DNS rewrites.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.glance = {
      enable = true;
      openFirewall = false;
      settings = {
        server = {
          host = "127.0.0.1";
          port = cfg.listenPort;
        };
        # Catppuccin Mocha palette matching workstation & Obsidian.
        theme = {
          background-color = "240 21 15";
          contrast-multiplier = 1.2;
          primary-color = "217 92 76";
          positive-color = "115 54 76";
          negative-color = "343 81 75";
        };
        pages = [
          {
            name = "Vault";
            columns = [
              {
                size = "small";
                widgets = [
                  {
                    type = "clock";
                    hour-format = "24h";
                  }
                  {
                    type = "server-stats";
                    servers = [
                      {
                        type = "local";
                        name = "vault";
                      }
                    ];
                  }
                ]
                ++ lib.optional (lanBookmarkLinks != [ ]) {
                  type = "bookmarks";
                  groups = [
                    {
                      title = "Living Room (LAN)";
                      links = lanBookmarkLinks;
                    }
                  ];
                };
              }
              {
                size = "full";
                widgets = [
                  {
                    type = "monitor";
                    cache = "1m";
                    title = "Core & Personal Services";
                    sites = coreSites;
                  }
                ]
                ++ lib.optional (mediaSites != [ ]) {
                  type = "monitor";
                  cache = "1m";
                  title = "Media Stack";
                  sites = mediaSites;
                };
              }
            ];
          }
        ];
      };
    };

    services.vaultAdguard.rewrites = lib.mkIf (
      cfg.openLanAccess && config.services.vaultAdguard.enable
    ) lanRewriteEntries;

    services.caddy = {
      enable = true;
      virtualHosts = lib.mkMerge [
        {
          "https://${cfg.domain}:${toString cfg.port}".extraConfig = ''
            header {
              Strict-Transport-Security "max-age=31536000; includeSubDomains"
              X-Content-Type-Options "nosniff"
              X-Frame-Options "SAMEORIGIN"
              Referrer-Policy "no-referrer"
              -Server
            }

            reverse_proxy 127.0.0.1:${toString cfg.listenPort}
          '';
        }
        (lib.mkIf (cfg.openLanAccess && cfg.lanDomains != [ ]) {
          "${lib.concatMapStringsSep ", " (h: "http://${h}") cfg.lanDomains}".extraConfig = ''
            header {
              X-Content-Type-Options "nosniff"
              X-Frame-Options "SAMEORIGIN"
              Referrer-Policy "no-referrer"
              -Server
            }

            reverse_proxy 127.0.0.1:${toString cfg.listenPort}
          '';
        })
      ];
    };

    networking.firewall = {
      allowedTCPPorts = lib.optional cfg.openLanAccess 80;
      interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        cfg.port
      ];
    };
  };
}
