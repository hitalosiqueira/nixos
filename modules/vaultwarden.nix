{
  config,
  inputs,
  pkgs,
  ...
}:
let
  opensslConfig = pkgs.writeText "vault.cnf" ''
    [req]
    prompt = no
    distinguished_name = req_dn
    req_extensions = req_ext

    [req_dn]
    CN = vault.local

    [req_ext]
    subjectAltName = @alt_names
    extendedKeyUsage = serverAuth

    [alt_names]
    DNS.1 = vault.local
  '';

  generateVaultCert = pkgs.writeShellApplication {
    name = "generate-vault-cert";

    runtimeInputs = [
      pkgs.openssl
      pkgs.coreutils
      pkgs.systemd
    ];

    text = ''
      set -euxo pipefail

      CERTDIR=/var/lib/caddy/certs

      mkdir -p "$CERTDIR"

      if [ -s "$CERTDIR/vault.local.crt" ]; then
        if openssl x509 -checkend 2592000 \
            -noout \
            -in "$CERTDIR/vault.local.crt"; then
          exit 0
        fi
      fi

      openssl genrsa \
        -out "$CERTDIR/vault.local.key" \
        2048

      openssl req \
        -new \
        -key "$CERTDIR/vault.local.key" \
        -out "$CERTDIR/vault.local.csr" \
        -config ${opensslConfig}

      openssl x509 \
        -req \
        -in "$CERTDIR/vault.local.csr" \
        -CA ${../secrets/certs/ca.crt} \
        -CAkey ${config.sops.secrets.ca-key.path} \
        -CAcreateserial \
        -CAserial "$CERTDIR/ca.srl" \
        -out "$CERTDIR/vault.local.crt" \
        -days 825 \
        -extfile ${opensslConfig} \
        -extensions req_ext

      chown root:caddy "$CERTDIR/vault.local.key"
      chmod 640 "$CERTDIR/vault.local.key"

      chown root:root "$CERTDIR/vault.local.crt"
      chmod 644 "$CERTDIR/vault.local.crt"

      systemctl try-reload-or-restart caddy.service
    '';
  };
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  sops = {
    defaultSopsFile = ../secrets/secrets.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

    secrets.ca-key = {
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };

  services.vaultwarden = {
    enable = true;
    backupDir = "/var/backup/vaultwarden";

    config = {
      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = 8222;
      DOMAIN = "https://vault.tail04b7a1.ts.net";

      SIGNUPS_ALLOWED = false;
      WEBSOCKET_ENABLED = true;
    };
  };

  services.caddy = {
    enable = true;

    virtualHosts."http://:80".extraConfig = ''
      handle /ca.crt {
        header Content-Type application/x-x509-ca-cert
        header Content-Disposition "attachment; filename=ca.crt"
        root * ${../secrets/certs}
        file_server
      }

      handle {
        redir https://vault.local{uri} permanent
      }
    '';

    virtualHosts."https://vault.local".extraConfig = ''
      tls /var/lib/caddy/certs/vault.local.crt \
          /var/lib/caddy/certs/vault.local.key

      reverse_proxy 127.0.0.1:8222
    '';
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  systemd.tmpfiles.rules = [
    "d /var/lib/caddy/certs 0750 caddy caddy -"
  ];

  systemd.services.generate-vault-cert = {
    description = "Generate or renew Vaultwarden TLS certificate";

    before = [ "caddy.service" ];
    wantedBy = [ "caddy.service" ];

    serviceConfig.Type = "oneshot";

    script = "${generateVaultCert}/bin/generate-vault-cert";
  };

  systemd.timers.generate-vault-cert = {
    description = "Weekly check to renew Vaultwarden TLS certificate";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
    };
  };
}
