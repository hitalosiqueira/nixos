{
  config,
  lib,
  pkgs,
  ...
}:
let
  enabledInstances = lib.filterAttrs (_: inst: inst.enable) config.services.vpnNetns;
  anyEnabled = enabledInstances != { };

  mkUpScript =
    name: inst:
    let
      iface = inst.interfaceName;
      dnsLines = lib.concatMapStringsSep "\n" (d: "nameserver ${d}") inst.dns;
      tcpInboundRule = lib.optionalString (inst.inboundPorts.tcp != [ ]) ''
        iifname "${iface}" tcp dport { ${
          lib.concatMapStringsSep ", " toString inst.inboundPorts.tcp
        } } accept
      '';
      udpInboundRule = lib.optionalString (inst.inboundPorts.udp != [ ]) ''
        iifname "${iface}" udp dport { ${
          lib.concatMapStringsSep ", " toString inst.inboundPorts.udp
        } } accept
      '';
      nftRules = ''
        flush ruleset
        table inet vpn_killswitch {
          chain input {
            type filter hook input priority 0; policy drop;
            iifname "lo" accept
            ct state established,related accept
            ${tcpInboundRule}
            ${udpInboundRule}
          }
          chain forward {
            type filter hook forward priority 0; policy drop;
          }
          chain output {
            type filter hook output priority 0; policy drop;
            oifname "lo" accept
            oifname "${iface}" accept
          }
        }
      '';
      nftFile = pkgs.writeText "vpn-netns-${name}.nft" nftRules;
      resolvFile = pkgs.writeText "vpn-netns-${name}-resolv.conf" "${dnsLines}\n";
    in
    pkgs.writeShellApplication {
      name = "vpn-netns-${name}-up";
      runtimeInputs = with pkgs; [
        coreutils
        iproute2
        nftables
        procps
        wireguard-tools
      ];
      text = ''
        set -euo pipefail

        NETNS=${lib.escapeShellArg name}
        IFACE=${lib.escapeShellArg iface}
        PRIV_KEY=${lib.escapeShellArg inst.privateKeyFile}
        PUB_KEY=${lib.escapeShellArg inst.peer.publicKey}
        ENDPOINT=${lib.escapeShellArg inst.peer.endpoint}
        ALLOWED_IPS=${lib.escapeShellArg (lib.concatStringsSep "," inst.peer.allowedIPs)}

        if [ ! -r "$PRIV_KEY" ]; then
          echo "ERROR: WireGuard private key file not readable: $PRIV_KEY" >&2
          exit 1
        fi

        # Clean up any leftover state from an interrupted previous run.
        ip link del "$IFACE" 2>/dev/null || true
        if ip netns list | awk '{print $1}' | grep -qx "$NETNS"; then
          ip netns exec "$NETNS" ip link del "$IFACE" 2>/dev/null || true
          ip netns del "$NETNS"
        fi

        # Prepare per-namespace resolv.conf (used via BindReadOnlyPaths & ip netns exec).
        install -d -m 0755 "/etc/netns/$NETNS"
        install -m 0644 ${lib.escapeShellArg (toString resolvFile)} "/etc/netns/$NETNS/resolv.conf"

        # Create isolated network namespace.
        ip netns add "$NETNS"

        # Create & configure WireGuard interface in the HOST namespace so its outer
        # encrypted UDP socket remains bound to the host's routing table, then move
        # the interface into the isolated namespace.
        ip link add "$IFACE" type wireguard
        wg_args=(
          set "$IFACE"
          private-key "$PRIV_KEY"
          peer "$PUB_KEY"
          endpoint "$ENDPOINT"
          allowed-ips "$ALLOWED_IPS"
          persistent-keepalive ${toString inst.peer.persistentKeepalive}
        )
        ${lib.optionalString (inst.presharedKeyFile != null) ''
          if [ ! -r ${lib.escapeShellArg inst.presharedKeyFile} ]; then
            echo "ERROR: WireGuard preshared key file not readable: ${inst.presharedKeyFile}" >&2
            ip link del "$IFACE" 2>/dev/null || true
            ip netns del "$NETNS" 2>/dev/null || true
            exit 1
          fi
          wg_args+=(preshared-key ${lib.escapeShellArg inst.presharedKeyFile})
        ''}
        wg "''${wg_args[@]}"
        ip link set "$IFACE" netns "$NETNS"

        ${lib.optionalString inst.disableIPv6 ''
          ip netns exec "$NETNS" sysctl -q -w net.ipv6.conf.all.disable_ipv6=1
          ip netns exec "$NETNS" sysctl -q -w net.ipv6.conf.default.disable_ipv6=1
        ''}

        ip netns exec "$NETNS" ip link set lo up
        ${lib.concatMapStringsSep "\n" (addr: ''
          ip netns exec "$NETNS" ip addr add ${lib.escapeShellArg addr} dev "$IFACE"
        '') inst.addresses}
        ${lib.optionalString (inst.mtu != null) ''
          ip netns exec "$NETNS" ip link set "$IFACE" mtu ${toString inst.mtu}
        ''}
        ip netns exec "$NETNS" ip link set "$IFACE" up
        ip netns exec "$NETNS" ip route replace default dev "$IFACE"
        ${lib.optionalString (!inst.disableIPv6) ''
          ip netns exec "$NETNS" ip -6 route replace default dev "$IFACE"
        ''}

        # Enforce fail-closed nftables kill-switch inside the isolated namespace.
        ip netns exec "$NETNS" nft -f ${lib.escapeShellArg (toString nftFile)}
      '';
    };

  mkDownScript =
    name: inst:
    pkgs.writeShellApplication {
      name = "vpn-netns-${name}-down";
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        gnugrep
        iproute2
      ];
      text = ''
        set -euo pipefail
        NETNS=${lib.escapeShellArg name}
        IFACE=${lib.escapeShellArg inst.interfaceName}

        if ip netns list | awk '{print $1}' | grep -qx "$NETNS"; then
          ip netns exec "$NETNS" ip link del "$IFACE" 2>/dev/null || true
          ip netns del "$NETNS" 2>/dev/null || true
        fi
        ip link del "$IFACE" 2>/dev/null || true
      '';
    };

  checkScript = pkgs.writeShellApplication {
    name = "vpn-netns-check";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      gnugrep
      iproute2
      nftables
      wireguard-tools
    ];
    text = ''
      set -euo pipefail
      NETNS="''${1:-wg-torrent}"

      if ! ip netns list | awk '{print $1}' | grep -qx "$NETNS"; then
        echo "ERROR: network namespace '$NETNS' does not exist." >&2
        exit 1
      fi

      echo "=== Interfaces ($NETNS) ==="
      ip netns exec "$NETNS" ip -brief addr

      echo ""
      echo "=== Routes ($NETNS) ==="
      ip netns exec "$NETNS" ip route

      echo ""
      echo "=== WireGuard ($NETNS) ==="
      ip netns exec "$NETNS" wg show

      echo ""
      echo "=== DNS (/etc/netns/$NETNS/resolv.conf) ==="
      cat "/etc/netns/$NETNS/resolv.conf" 2>/dev/null || echo "(missing)"

      echo ""
      echo "=== nftables ($NETNS) ==="
      ip netns exec "$NETNS" nft list ruleset

      if [ "''${2:-}" = "--ip" ]; then
        echo ""
        echo "=== External IP ($NETNS) ==="
        ip netns exec "$NETNS" curl -fsS --max-time 10 https://ifconfig.me/ip
        echo ""
      fi
    '';
  };
in
{
  options.services.vpnNetns = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          enable = lib.mkEnableOption "isolated WireGuard Linux network namespace with fail-closed kill-switch";

          interfaceName = lib.mkOption {
            type = lib.types.str;
            default = "wg0";
            description = "WireGuard interface name created and moved into the network namespace.";
          };

          addresses = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "10.64.0.2/32" ];
            description = "Tunnel IPv4/IPv6 CIDR addresses assigned to the WireGuard interface inside the namespace.";
          };

          dns = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ "10.64.0.1" ];
            description = "VPN DNS server IPs written to /etc/netns/<name>/resolv.conf.";
          };

          disableIPv6 = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Disable IPv6 inside the isolated namespace to prevent IPv6 leaks when using an IPv4-only VPN tunnel.";
          };

          mtu = lib.mkOption {
            type = lib.types.nullOr lib.types.ints.positive;
            default = null;
            description = "Optional MTU override for the WireGuard interface.";
          };

          privateKeyFile = lib.mkOption {
            type = lib.types.str;
            description = "Path to the WireGuard private key file (e.g. sops-nix secret path).";
          };

          presharedKeyFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional path to a WireGuard preshared key file.";
          };

          peer = {
            publicKey = lib.mkOption {
              type = lib.types.str;
              description = "WireGuard peer public key.";
            };

            endpoint = lib.mkOption {
              type = lib.types.str;
              example = "198.51.100.10:51820";
              description = "WireGuard peer host:port endpoint.";
            };

            allowedIPs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "0.0.0.0/0" ];
              description = "WireGuard AllowedIPs routed through the peer.";
            };

            persistentKeepalive = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 25;
              description = "WireGuard PersistentKeepalive interval in seconds.";
            };
          };

          inboundPorts = {
            tcp = lib.mkOption {
              type = lib.types.listOf lib.types.port;
              default = [ ];
              description = "Optional TCP ports allowed inbound on the WireGuard interface (e.g. VPN port forwarding).";
            };

            udp = lib.mkOption {
              type = lib.types.listOf lib.types.port;
              default = [ ];
              description = "Optional UDP ports allowed inbound on the WireGuard interface (e.g. VPN port forwarding).";
            };
          };

          portForwards = lib.mkOption {
            type = lib.types.listOf (
              lib.types.submodule {
                options = {
                  hostAddress = lib.mkOption {
                    type = lib.types.str;
                    default = "127.0.0.1";
                    description = "Host-namespace bind address for systemd-socket-proxyd.";
                  };
                  hostPort = lib.mkOption {
                    type = lib.types.port;
                    description = "Host-namespace TCP listening port.";
                  };
                  targetPort = lib.mkOption {
                    type = lib.types.port;
                    description = "Target localhost TCP port inside the isolated network namespace.";
                  };
                };
              }
            );
            default = [ ];
            description = "Host-to-netns localhost TCP bridges using systemd-socket-proxyd (zero veth / zero IP routing).";
          };
        };
      }
    );
    default = { };
    description = "Isolated WireGuard Linux network namespaces with fail-closed nftables kill-switches.";
  };

  config = lib.mkIf anyEnabled {
    boot.kernelModules = [ "wireguard" ];
    environment.systemPackages = [ checkScript ];

    assertions = lib.flatten (
      lib.mapAttrsToList (name: inst: [
        {
          assertion = inst.addresses != [ ];
          message = "services.vpnNetns.${name}.addresses must not be empty.";
        }
        {
          assertion = inst.peer.publicKey != "";
          message = "services.vpnNetns.${name}.peer.publicKey must not be empty.";
        }
        {
          assertion = inst.peer.endpoint != "";
          message = "services.vpnNetns.${name}.peer.endpoint must not be empty.";
        }
      ]) enabledInstances
    );

    systemd.services = lib.mkMerge (
      lib.mapAttrsToList (
        name: inst:
        {
          "vpn-netns-${name}" = {
            description = "Isolated WireGuard network namespace (${name})";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = lib.getExe (mkUpScript name inst);
              ExecStop = lib.getExe (mkDownScript name inst);
            };
          };
        }
        // lib.listToAttrs (
          map (pf: {
            name = "vpn-netns-${name}-proxy-${toString pf.hostPort}";
            value = {
              description = "Socket proxy from host ${pf.hostAddress}:${toString pf.hostPort} into netns ${name} 127.0.0.1:${toString pf.targetPort}";
              bindsTo = [ "vpn-netns-${name}.service" ];
              after = [ "vpn-netns-${name}.service" ];
              serviceConfig = {
                ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString pf.targetPort}";
                NetworkNamespacePath = "/var/run/netns/${name}";
                PrivateTmp = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                NoNewPrivileges = true;
                ProtectKernelTunables = true;
                ProtectKernelModules = true;
                ProtectControlGroups = true;
              };
            };
          }) inst.portForwards
        )
      ) enabledInstances
    );

    systemd.sockets = lib.mkMerge (
      lib.mapAttrsToList (
        name: inst:
        lib.listToAttrs (
          map (pf: {
            name = "vpn-netns-${name}-proxy-${toString pf.hostPort}";
            value = {
              description = "Host loopback socket for netns ${name} port ${toString pf.targetPort}";
              wantedBy = [ "multi-user.target" ];
              bindsTo = [ "vpn-netns-${name}.service" ];
              after = [ "vpn-netns-${name}.service" ];
              listenStreams = [ "${pf.hostAddress}:${toString pf.hostPort}" ];
            };
          }) inst.portForwards
        )
      ) enabledInstances
    );
  };
}
