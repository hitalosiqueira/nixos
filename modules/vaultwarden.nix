{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  domain = "vault.local";
  certDir = "/var/lib/caddy/certs";
  certFile = "${certDir}/${domain}.crt";
  keyFile = "${certDir}/${domain}.key";
  csrFile = "${certDir}/${domain}.csr";
  caCertDir = ../secrets/certs;
  caCertFile = "${caCertDir}/ca.crt";
  listenAddress = "127.0.0.1";
  listenPort = 8222;

  opensslConfig = pkgs.writeText "vault.cnf" ''
    [req]
    prompt = no
    distinguished_name = req_dn
    req_extensions = req_ext

    [req_dn]
    CN = ${domain}

    [req_ext]
    subjectAltName = @alt_names
    extendedKeyUsage = serverAuth

    [alt_names]
    DNS.1 = ${domain}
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

      CERTDIR=${lib.escapeShellArg certDir}
      CERT=${lib.escapeShellArg certFile}
      KEY=${lib.escapeShellArg keyFile}
      CSR=${lib.escapeShellArg csrFile}

      mkdir -p "$CERTDIR"

      if [ -s "$CERT" ]; then
        if openssl x509 -checkend 2592000 \
            -noout \
            -in "$CERT"; then
          exit 0
        fi
      fi

      openssl genrsa \
        -out "$KEY" \
        2048

      openssl req \
        -new \
        -key "$KEY" \
        -out "$CSR" \
        -config ${opensslConfig}

      openssl x509 \
        -req \
        -in "$CSR" \
        -CA ${caCertFile} \
        -CAkey ${config.sops.secrets.ca-key.path} \
        -CAcreateserial \
        -CAserial "$CERTDIR/ca.srl" \
        -out "$CERT" \
        -days 825 \
        -extfile ${opensslConfig} \
        -extensions req_ext

      chown root:caddy "$KEY"
      chmod 640 "$KEY"

      chown root:root "$CERT"
      chmod 644 "$CERT"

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
      ROCKET_ADDRESS = listenAddress;
      ROCKET_PORT = listenPort;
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
        root * ${caCertDir}
        file_server
      }

      handle {
        redir https://${domain}{uri} permanent
      }
    '';

    virtualHosts."https://${domain}".extraConfig = ''
      tls ${certFile} \
          ${keyFile}

      reverse_proxy ${listenAddress}:${toString listenPort}
    '';
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  systemd.tmpfiles.rules = [
    "d ${certDir} 0750 caddy caddy -"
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
