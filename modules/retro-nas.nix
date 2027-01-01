{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.vaultRetroNas;
  rommEnabled = cfg.romm.enable;
  retroPath = "${cfg.mountPoint}/${cfg.retroSubdir}";
  tsIface = config.services.tailscale.interfaceName;
  rommConfigFile = pkgs.writeText "romm-config.yml" ''
    exclude:
      platforms:
        - emulators
      roms:
        single_file:
          names:
            - systeminfo.txt

    system:
      platforms:
        gc: "ngc"
        dreamcast: "dc"
        mastersystem: "sms"
        pcengine: "tg16"
        pcenginecd: "turbografx-cd"
        neogeo: "neogeoaes"

    emulatorjs:
      settings:
        default:
          vsync: "disabled"
        mame2003_plus:
          rewindEnabled: "disabled"
  '';
in
{
  options.services.vaultRetroNas = {
    enable = lib.mkEnableOption "Retro game library NAS (NFSv4 + Samba) and optional RomM web portal on vault";

    deviceUuid = lib.mkOption {
      type = lib.types.str;
      default = "52E9-D325";
      description = "Filesystem UUID of the external USB SSD holding the retro game library.";
    };

    fsType = lib.mkOption {
      type = lib.types.str;
      default = "exfat";
      description = "Filesystem type of the external USB SSD.";
    };

    exfatWriteGroupGid = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      description = "Optional numeric GID granted group write access on exfat mounts (dmask=0002,fmask=0113) while keeping others read-only.";
    };

    mountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/extreme-pro";
      description = "Mount point for the external USB SSD on vault.";
    };

    retroSubdir = lib.mkOption {
      type = lib.types.str;
      default = "retro";
      description = "Subdirectory inside mountPoint containing roms/ and bios/.";
    };

    lanIp = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.141";
      description = "Static home LAN IP of vault used for AdGuard Home local DNS rewrites.";
    };

    lanSubnet = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.0/24";
      description = "Home LAN CIDR allowed to access NFSv4 and Samba shares.";
    };

    openLanAccess = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Allow LAN clients to access NFS/Samba shares and RomM HTTP (:80).";
    };

    nfs.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Export the retro library read-only over NFSv4 (requires an NFS-exportable filesystem such as ext4/btrfs; unsupported on exfat).";
    };

    samba.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Export the retro library read-only over Samba SMB (guest read-only on LAN + Tailscale).";
    };

    romm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run RomM web ROM manager & EmulatorJS browser player behind Caddy.";
      };

      domain = lib.mkOption {
        type = lib.types.str;
        default = "vault.tail04b7a1.ts.net";
        description = "Tailscale HTTPS domain served by Caddy for RomM.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 8457;
        description = "Tailscale-only HTTPS port exposed by Caddy for RomM.";
      };

      lanDomain = lib.mkOption {
        type = lib.types.str;
        default = "games.home";
        description = "LAN HTTP hostname routed by Caddy to RomM and registered in AdGuard Home.";
      };

      apiPort = lib.mkOption {
        type = lib.types.port;
        default = 8087;
        description = "Localhost port for the RomM backend API.";
      };

      nginxPort = lib.mkOption {
        type = lib.types.port;
        default = 8088;
        description = "Localhost port for RomM's internal nginx frontend (proxied by Caddy).";
      };

      useSopsEnv = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Load RomM metadata API keys (IGDB, SteamGridDB, RetroAchievements, ScreenScraper) from SOPS secret romm/env in secrets/vault.yaml.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    boot.supportedFilesystems = lib.optional (cfg.fsType == "exfat") "exfat";

    # Auto-mount external USB SSD with nofail so vault always boots cleanly when unplugged.
    fileSystems.${cfg.mountPoint} = {
      device = "/dev/disk/by-uuid/${cfg.deviceUuid}";
      inherit (cfg) fsType;
      options = [
        "nofail"
        "x-systemd.automount"
        "x-systemd.device-timeout=5s"
        "x-systemd.idle-timeout=300"
      ]
      ++ lib.optionals (cfg.fsType == "exfat") (
        if cfg.exfatWriteGroupGid != null then
          [
            "gid=${toString cfg.exfatWriteGroupGid}"
            "dmask=0002"
            "fmask=0113"
          ]
        else
          [
            "umask=0022"
          ]
      );
    };

    # Read-only NFSv4 export for low-latency Linux mounts (Steam Deck, hsiq).
    services.nfs.server = lib.mkIf cfg.nfs.enable {
      enable = true;
      exports = ''
        ${retroPath} ${lib.optionalString cfg.openLanAccess "${cfg.lanSubnet}(ro,sync,no_subtree_check,all_squash) "}100.64.0.0/10(ro,sync,no_subtree_check,all_squash)
      '';
    };

    # Read-only Samba SMB share for Steam Deck, hsiq, Android/Tablet, and file managers.
    services.samba = lib.mkIf cfg.samba.enable {
      enable = true;
      openFirewall = false;
      nmbd.enable = false;
      winbindd.enable = false;
      settings = {
        global = {
          "workgroup" = "WORKGROUP";
          "server string" = "vault retro NAS";
          "security" = "user";
          "map to guest" = "Bad User";
          "guest account" = "nobody";
          "server min protocol" = "SMB3";
          "hosts allow" =
            "${lib.optionalString cfg.openLanAccess "${cfg.lanSubnet} "}100.64.0.0/10 127.0.0.1";
          "hosts deny" = "0.0.0.0/0";
        };
        retro = {
          path = retroPath;
          browseable = "yes";
          "read only" = "yes";
          "guest ok" = "yes";
          "follow symlinks" = "yes";
        };
      };
    };

    sops.secrets."romm/env" = lib.mkIf (rommEnabled && cfg.romm.useSopsEnv) {
      sopsFile = ../secrets/vault.yaml;
      owner = config.services.romm.user;
      group = config.services.romm.group;
      mode = "0400";
      restartUnits = [
        "romm.service"
        "romm-worker.service"
        "romm-scan-worker.service"
        "romm-scheduler.service"
        "romm-streaming-worker.service"
      ];
    };

    # Native RomM web library + EmulatorJS browser player (served via internal nginx -> Caddy).
    services.romm = lib.mkIf rommEnabled {
      enable = true;
      listenAddress = "127.0.0.1";
      port = cfg.romm.apiPort;
      database.createLocally = true;
      redis.createLocally = true;
      watcher.enable = false;
      environmentFile = lib.mkIf cfg.romm.useSopsEnv config.sops.secrets."romm/env".path;
      extraEnvironment = {
        HASHEOUS_API_ENABLED = "true";
        LAUNCHBOX_API_ENABLED = "true";
        HLTB_API_ENABLED = "true";
        PLAYMATCH_API_ENABLED = "true";
        TGDB_API_ENABLED = "true";
        ENABLE_SCHEDULED_UPDATE_LAUNCHBOX_METADATA = "true";
      };
      nginx = {
        enable = true;
        virtualHost = cfg.romm.lanDomain;
      };
    };

    # Bind RomM's internal nginx strictly to loopback so Caddy owns :80 and :443.
    services.nginx.virtualHosts.${cfg.romm.lanDomain} = lib.mkIf rommEnabled {
      listen = [
        {
          addr = "127.0.0.1";
          port = cfg.romm.nginxPort;
        }
      ];
    };

    # Point RomM's library path at the mounted SSD retro/ directory and link declarative config.yml.
    systemd.tmpfiles.rules = lib.mkIf rommEnabled [
      "L+ /var/lib/romm/library - - - - ${retroPath}"
      "L+ /var/lib/romm/config/config.yml - - - - ${rommConfigFile}"
    ];

    systemd.services.romm = lib.mkIf rommEnabled {
      restartTriggers = [ rommConfigFile ];
    };

    services.vaultAdguard.rewrites =
      lib.mkIf (rommEnabled && cfg.openLanAccess && config.services.vaultAdguard.enable)
        [
          {
            domain = cfg.romm.lanDomain;
            answer = cfg.lanIp;
          }
        ];

    services.caddy = lib.mkIf rommEnabled {
      enable = true;
      virtualHosts = lib.mkMerge [
        {
          "https://${cfg.romm.domain}:${toString cfg.romm.port}".extraConfig = ''
            header {
              Strict-Transport-Security "max-age=31536000; includeSubDomains"
              X-Content-Type-Options "nosniff"
              -Server
            }

            reverse_proxy 127.0.0.1:${toString cfg.romm.nginxPort} {
              header_up Host ${cfg.romm.lanDomain}
            }
          '';
        }
        (lib.mkIf cfg.openLanAccess {
          "http://${cfg.romm.lanDomain}".extraConfig = ''
            header {
              X-Content-Type-Options "nosniff"
              -Server
            }

            reverse_proxy 127.0.0.1:${toString cfg.romm.nginxPort} {
              header_up Host ${cfg.romm.lanDomain}
            }
          '';
        })
      ];
    };

    networking.firewall = {
      allowedTCPPorts =
        lib.optional (rommEnabled && cfg.openLanAccess) 80
        ++ lib.optional (cfg.nfs.enable && cfg.openLanAccess) 2049
        ++ lib.optional (cfg.samba.enable && cfg.openLanAccess) 445;
      interfaces.${tsIface}.allowedTCPPorts =
        lib.optional rommEnabled cfg.romm.port
        ++ lib.optional cfg.nfs.enable 2049
        ++ lib.optional cfg.samba.enable 445;
    };

    environment.systemPackages = lib.optionals (cfg.fsType == "exfat") [ pkgs.exfatprogs ];
  };
}
