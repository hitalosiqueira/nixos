{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  systemdLib = import ../lib/systemd.nix;
  cfg = config.services.vaultBitronGate;

  pythonEnv = pkgs.python3.withPackages (ps: [
    ps.aioesphomeapi
    ps.aiohttp
  ]);

  effectiveApiTokenFile =
    if cfg.apiTokenFile != null then cfg.apiTokenFile else config.sops.secrets."bitron/api_token".path;
  effectiveEsphomePskFile =
    if cfg.esphomePskFile != null then
      cfg.esphomePskFile
    else
      config.sops.secrets."bitron/esphome_psk".path;
  effectiveNtfyUrlFile =
    if cfg.ntfyUrlFile != null then cfg.ntfyUrlFile else config.sops.secrets."alerts/ntfy_url".path;

  needSops =
    cfg.apiTokenFile == null
    || cfg.esphomePskFile == null
    || (cfg.ntfyEnabled && cfg.ntfyUrlFile == null);

  gatewayBin = pkgs.writeShellApplication {
    name = "bitron-gate-api";
    runtimeInputs = [ pythonEnv ];
    text = ''
      exec python3 ${./bitron-gate/server.py} \
        --listen-host 127.0.0.1 \
        --listen-port ${toString cfg.listenPort} \
        --esp-host ${lib.escapeShellArg cfg.espHost} \
        --esp-port ${toString cfg.espPort} \
        --default-mode ${lib.escapeShellArg cfg.defaultUnlockMode} \
        --cooldown-seconds ${toString cfg.cooldownSeconds} \
        --ring-unlock-delay-ms ${toString cfg.ringUnlockDelayMs}
    '';
  };
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  options.services.vaultBitronGate = {
    enable = lib.mkEnableOption "Bitron video intercom ESPHome gateway behind Tailscale-only Caddy HTTPS";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of the Bitron gate API.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8448;
      description = "Tailscale-only HTTPS port exposed by Caddy for the Bitron gate API.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8090;
      description = "Localhost port on which bitron-gate-api listens behind Caddy.";
    };

    espHost = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.50";
      description = "LAN IP address or hostname of the ESP32 running ESPHome bitron-gate firmware.";
    };

    espPort = lib.mkOption {
      type = lib.types.port;
      default = 6053;
      description = "ESPHome Native API TCP port on the ESP32 controller.";
    };

    defaultUnlockMode = lib.mkOption {
      type = lib.types.enum [
        "wake_unlock"
        "pickup_unlock"
        "unlock"
      ];
      default = "wake_unlock";
      description = "Default button sequence invoked by POST /api/v1/unlock when mode is omitted or 'auto'.";
    };

    cooldownSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "Minimum cooldown in seconds between gate unlock commands.";
    };

    ringUnlockDelayMs = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 800;
      description = "Delay in milliseconds after ring detection before Ring-to-Open triggers unlock.";
    };

    ntfyEnabled = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Send ntfy push alerts on incoming rings and Ring-to-Open auto-unlocks.";
    };

    sopsFile = lib.mkOption {
      type = lib.types.path;
      default = ../secrets/vault.yaml;
      description = "Path to the sops-encrypted YAML file containing bitron/api_token and bitron/esphome_psk.";
    };

    apiTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path for the Bearer API token file; defaults to sops secret bitron/api_token.";
    };

    esphomePskFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path for the ESPHome Noise PSK file; defaults to sops secret bitron/esphome_psk.";
    };

    ntfyUrlFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional override path for the ntfy URL file; defaults to sops secret alerts/ntfy_url.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops = lib.mkIf needSops {
      defaultSopsFile = lib.mkDefault cfg.sopsFile;
      age.sshKeyPaths = lib.mkDefault [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets =
        lib.optionalAttrs (cfg.apiTokenFile == null) {
          "bitron/api_token".mode = "0400";
        }
        // lib.optionalAttrs (cfg.esphomePskFile == null) {
          "bitron/esphome_psk".mode = "0400";
        }
        // lib.optionalAttrs (cfg.ntfyEnabled && cfg.ntfyUrlFile == null) {
          "alerts/ntfy_url".mode = "0400";
        };
    };

    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    systemd.services.bitron-gate = {
      description = "Bitron video intercom ESPHome gateway API";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = systemdLib.hardenedServiceConfig // {
        DynamicUser = true;
        ExecStart = lib.getExe gatewayBin;
        Restart = "on-failure";
        RestartSec = "5s";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        LoadCredential = [
          "api_token:${effectiveApiTokenFile}"
          "esphome_psk:${effectiveEsphomePskFile}"
        ]
        ++ lib.optional cfg.ntfyEnabled "ntfy_url:${effectiveNtfyUrlFile}";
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

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      cfg.port
    ];
  };
}
