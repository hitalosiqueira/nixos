{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.vaultSyncthing;
in
{
  options.services.vaultSyncthing = {
    enable = lib.mkEnableOption "always-on Tailscale-only Syncthing peer on vault";

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/syncthing";
      description = "Directory where Syncthing stores synced folders on vault.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.syncthing = {
      enable = true;
      inherit (cfg) dataDir;
      configDir = "${cfg.dataDir}/.config/syncthing";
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

    systemd.services.syncthing.serviceConfig = {
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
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
      SystemCallArchitectures = "native";
    };

    services.openssh.settings = {
      AllowTcpForwarding = "local";
      PermitOpen = "127.0.0.1:8384";
    };

    environment.systemPackages = [ pkgs.syncthing ];

    systemd.tmpfiles.rules = [
      "z ${cfg.dataDir} 0750 syncthing syncthing -"
      "d ${cfg.dataDir}/notes 0750 syncthing syncthing -"
      "d ${cfg.dataDir}/tablet 0750 syncthing syncthing -"
      "d ${cfg.dataDir}/iptv 0750 syncthing syncthing -"
      "d ${cfg.dataDir}/steamdeck 0750 syncthing syncthing -"
    ];

    networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
      allowedTCPPorts = [ 22000 ];
      allowedUDPPorts = [ 22000 ];
    };
  };
}
