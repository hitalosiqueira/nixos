{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../../lib/identity.nix;
  cfg = config.workstation;
in
{
  options.workstation = {
    syncthing = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Syncthing for bidirectional file/save sync over Tailscale (GUI bound to 127.0.0.1:8384).";
      };

      dataDir = lib.mkOption {
        type = lib.types.str;
        default = "/home/${identity.username}/Sync";
        description = "Default Syncthing data directory.";
      };
    };

    steamdeck.deskflow.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow Deskflow KVM & clipboard sharing (TCP 24800) over Tailscale only.";
    };

    kdeconnect = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable KDE Connect for phone notifications, clipboard, and file sharing (TCP/UDP 1714-1764).";
      };

      tailscaleOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Restrict KDE Connect firewall ports (1714-1764) to the Tailscale interface instead of opening them on all interfaces.";
      };
    };

    phoneWebcam.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable v4l2loopback (/dev/video10, 'Pixel Webcam') for using an Android phone as a Linux webcam via scrcpy.";
    };

    retroMount = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Auto-mount vault's read-only SMB3 (CIFS) retro game library on demand (nofail + idle-timeout).";
      };

      server = lib.mkOption {
        type = lib.types.str;
        default = "192.168.1.141";
        description = "IP or hostname of vault serving the SMB3 retro share.";
      };

      share = lib.mkOption {
        type = lib.types.str;
        default = "retro";
        description = "Samba share name on vault for the retro library.";
      };

      mountPoint = lib.mkOption {
        type = lib.types.str;
        default = "/mnt/retro";
        description = "Local mount point for the retro game library.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.syncthing.enable {
      services.syncthing = {
        enable = true;
        user = identity.username;
        group = "users";
        inherit (cfg.syncthing) dataDir;
        configDir = "/home/${identity.username}/.config/syncthing";
        guiAddress = "127.0.0.1:8384";
        openDefaultPorts = false;
        overrideDevices = false;
        overrideFolders = false;
        settings.options = {
          relaysEnabled = false;
          globalAnnounceEnabled = false;
          localAnnounceEnabled = false;
          natEnabled = false;
          urAccepted = -1;
          listenAddresses = [ "tcp://:22000" ];
        };
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.syncthing.dataDir} 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/steamdeck 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/pixel 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/tablet 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/iptv 0750 ${identity.username} users -"
        "d ${cfg.syncthing.dataDir}/notes 0750 ${identity.username} users -"
      ];

      networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
        allowedTCPPorts = [ 22000 ];
        allowedUDPPorts = [ 22000 ];
      };
    })

    (lib.mkIf cfg.steamdeck.deskflow.enable {
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        24800
      ];
    })

    (lib.mkIf (cfg.kdeconnect.enable && !cfg.kdeconnect.tailscaleOnly) {
      programs.kdeconnect.enable = true;
    })

    (lib.mkIf (cfg.kdeconnect.enable && cfg.kdeconnect.tailscaleOnly) {
      environment.systemPackages = [ pkgs.kdePackages.kdeconnect-kde ];
      networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
        allowedTCPPortRanges = [
          {
            from = 1714;
            to = 1764;
          }
        ];
        allowedUDPPortRanges = [
          {
            from = 1714;
            to = 1764;
          }
        ];
      };
    })

    (lib.mkIf cfg.phoneWebcam.enable {
      boot = {
        extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
        kernelModules = [ "v4l2loopback" ];
        extraModprobeConfig = ''
          options v4l2loopback devices=1 video_nr=10 card_label="Pixel Webcam" exclusive_caps=1
        '';
      };
      users.users.${identity.username}.extraGroups = [ "video" ];
    })

    (lib.mkIf cfg.retroMount.enable {
      boot.supportedFilesystems = [ "cifs" ];
      environment.systemPackages = [ pkgs.cifs-utils ];
      fileSystems.${cfg.retroMount.mountPoint} = {
        device = "//${cfg.retroMount.server}/${cfg.retroMount.share}";
        fsType = "cifs";
        options = [
          "ro"
          "guest"
          "vers=3.1.1"
          "noauto"
          "nofail"
          "soft"
          "iocharset=utf8"
          "file_mode=0444"
          "dir_mode=0555"
          "x-systemd.automount"
          "x-systemd.idle-timeout=300"
          "x-systemd.mount-timeout=5s"
        ];
      };
    })
  ];
}
