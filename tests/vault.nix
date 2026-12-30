{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "vault-integration";
  node.specialArgs = { inherit inputs; };

  nodes.vault =
    { config, pkgs, ... }:
    {
      imports = [
        ../modules/common.nix
        ../modules/remote-access.nix
        ../modules/vaultwarden.nix
        ../modules/vault-backup.nix
        ../modules/vault-alerts.nix
        ../modules/syncthing-vault.nix
        ../modules/chore-reminders.nix
        ../modules/ntfy-server.nix
        ../modules/atuin-server.nix
        ../modules/miniflux.nix
        ../modules/linkding.nix
        ../modules/adguardhome.nix
        ../modules/bitron-gate.nix
        ../modules/vault-portal.nix
        ../modules/vault-metrics.nix
      ];

      virtualisation.memorySize = 2048;

      networking.hostName = "vault";

      services.avahi.enable = false;
      services.openssh.openFirewall = false;
      networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        22
      ];
      services.tailscale.useRoutingFeatures = "server";

      services.vaultAlerts = {
        enable = true;
        smartd.enable = false;
        urlFile = "/run/test-ntfy-url";
      };

      services.vaultBackup = {
        enable = true;
        repository = "/var/lib/test-restic-repo";
        passwordFile = toString (pkgs.writeText "test-restic-password" "test-passphrase-for-vm");
      };

      services.vaultSyncthing.enable = true;

      services.choreReminders = {
        enable = true;
        urlFile = "/run/test-ntfy-url";
      };

      services.vaultNtfy.enable = true;
      services.vaultAtuin.enable = true;
      services.vaultMiniflux.enable = true;
      services.vaultLinkding.enable = true;
      services.vaultAdguard.enable = true;
      services.vaultBitronGate = {
        enable = true;
        espHost = "127.0.0.1";
        espPort = 6053;
        apiTokenFile = toString (pkgs.writeText "test-bitron-token" "vm-test-bearer-token");
        esphomePskFile = toString (
          pkgs.writeText "test-bitron-psk" "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA="
        );
        ntfyUrlFile = toString (pkgs.writeText "test-bitron-ntfy-url" "http://127.0.0.1:18080/bitron-test");
      };

      services.vaultPortal = {
        enable = true;
        lanIp = "192.168.1.141";
        openLanAccess = true;
      };
      services.vaultMetrics = {
        enable = true;
        agent = {
          smartmon = false;
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB";
        };
      };

      environment.systemPackages = [
        pkgs.caddy
        pkgs.curl
        pkgs.dnsutils
        pkgs.jq
        pkgs.openssh
        pkgs.python3
      ];
    };

  testScript = ''
    vault.start()
    vault.wait_for_unit("multi-user.target")

    # 1. Vaultwarden responds locally on 127.0.0.1:8222 only and blocks outbound network egress
    vault.wait_for_unit("vaultwarden.service")
    vault.wait_for_open_port(8222)
    vw_deny = vault.succeed("systemctl show vaultwarden.service -p IPAddressDeny --value").strip().split()
    vw_allow = vault.succeed("systemctl show vaultwarden.service -p IPAddressAllow --value").strip().split()
    assert set(vw_deny) == {"0.0.0.0/0", "::/0"}, f"Unexpected IPAddressDeny: {vw_deny}"
    assert set(vw_allow) == {"127.0.0.0/8", "::1/128"}, f"Unexpected IPAddressAllow: {vw_allow}"
    vault.succeed("curl -fsS http://127.0.0.1:8222/alive")
    listen = vault.succeed("ss -tlnH 'sport = :8222'")
    assert "127.0.0.1:8222" in listen, f"Expected Vaultwarden on 127.0.0.1:8222, got: {listen}"
    assert "0.0.0.0:8222" not in listen, f"Vaultwarden should not bind 0.0.0.0: {listen}"

    # 2. Local Vaultwarden backup runs under strict sandboxing and enforces UMask 0077
    backup_unit = vault.succeed("systemctl show backup-vaultwarden.service -p PrivateNetwork -p ProtectSystem")
    assert "PrivateNetwork=yes" in backup_unit, backup_unit
    assert "ProtectSystem=strict" in backup_unit, backup_unit
    vault.succeed("systemctl start backup-vaultwarden.service")
    vault.succeed("test -f /var/backup/vaultwarden/db.sqlite3")
    mode = vault.succeed("stat -c '%a' /var/backup/vaultwarden/db.sqlite3").strip()
    assert mode == "600", f"Expected backup db mode 600, got: {mode}"

    # 3. Caddy starts under systemd sandboxing, includes all security headers, and validates cleanly
    vault.wait_for_unit("caddy.service")
    caddy_conf = vault.succeed("cat /etc/caddy/caddy_config")
    for header in [
        "Strict-Transport-Security",
        "X-Content-Type-Options",
        "X-Frame-Options",
        "Referrer-Policy",
        "Permissions-Policy",
    ]:
        assert header in caddy_conf, f"Missing security header {header} in Caddyfile"
    vault.succeed("caddy validate --config /etc/caddy/caddy_config --adapter caddyfile")

    # 3b. systemd-resolved is active with DNS-over-TLS, DNSStubListener=no (for AdGuard Home), and MulticastDNS=false
    vault.wait_for_unit("systemd-resolved.service")
    resolved_conf = vault.succeed("cat /etc/systemd/resolved.conf")
    assert "DNSOverTLS=opportunistic" in resolved_conf, resolved_conf
    assert "DNSStubListener=no" in resolved_conf, resolved_conf
    assert "MulticastDNS=false" in resolved_conf, resolved_conf

    # 4. Hardened SSH, Avahi disabled & Tailscale-only firewall rules
    vault.fail("systemctl is-active avahi-daemon.service")
    vault.wait_for_unit("sshd.service")
    vault.succeed("sshd -t -f /etc/ssh/sshd_config")
    sshd_cfg = vault.succeed("cat /etc/ssh/sshd_config")
    assert "PasswordAuthentication no" in sshd_cfg, sshd_cfg
    assert "PermitRootLogin no" in sshd_cfg, sshd_cfg
    assert "X11Forwarding no" in sshd_cfg, sshd_cfg
    assert "ClientAliveInterval 300" in sshd_cfg, sshd_cfg
    assert "AllowTcpForwarding local" in sshd_cfg, sshd_cfg
    assert "PermitOpen 127.0.0.1:8384" in sshd_cfg, sshd_cfg
    fw = vault.succeed("nft list table inet nixos-fw")
    ts_rules = [line for line in fw.splitlines() if 'iifname "tailscale0"' in line and "accept" in line]
    ts_blob = "\n".join(ts_rules)
    assert "22" in ts_blob, f"Expected Tailscale SSH port 22 in nftables rules:\n{fw}"
    assert "443" in ts_blob, f"Expected Tailscale HTTPS port 443 in nftables rules:\n{fw}"
    assert "22000" in ts_blob, f"Expected Tailscale Syncthing port 22000 in nftables rules:\n{fw}"
    for port in ["8443", "8444", "8445", "8446", "8447", "8448"]:
        assert port in ts_blob, f"Expected Tailscale service port {port} in nftables rules:\n{fw}"
    assert any("tcp dport" in line and "53" in line and "accept" in line for line in fw.splitlines()), f"Expected TCP DNS port 53 in nftables rules:\n{fw}"
    assert any("udp dport" in line and "53" in line and "accept" in line for line in fw.splitlines()), f"Expected UDP DNS port 53 in nftables rules:\n{fw}"

    # 4b. Syncthing is active with localhost-only GUI
    vault.wait_for_unit("syncthing.service")
    vault.wait_for_open_port(8384)
    st_listen = vault.succeed("ss -tlnH 'sport = :8384'")
    assert "127.0.0.1:8384" in st_listen, st_listen
    assert "0.0.0.0:8384" not in st_listen, st_listen

    # 4c. Self-hosted services (ntfy, Atuin, Miniflux, Linkding, AdGuard Home) bind localhost-only UI and pass health checks
    vault.wait_for_unit("postgresql.service")
    for unit, port, health_url in [
        ("ntfy-sh.service", 2586, "http://127.0.0.1:2586/v1/health"),
        ("atuin.service", 8888, "http://127.0.0.1:8888/healthz"),
        ("miniflux.service", 8080, "http://127.0.0.1:8080/healthcheck"),
        ("linkding.service", 9090, "http://127.0.0.1:9090/health"),
        ("adguardhome.service", 3000, "http://127.0.0.1:3000/"),
        ("bitron-gate.service", 8090, "http://127.0.0.1:8090/healthz"),
    ]:
        vault.wait_for_unit(unit)
        vault.wait_for_open_port(port)
        svc_listen = vault.succeed(f"ss -tlnH 'sport = :{port}'")
        assert f"127.0.0.1:{port}" in svc_listen, f"Expected {unit} on 127.0.0.1:{port}, got: {svc_listen}"
        assert f"0.0.0.0:{port}" not in svc_listen, f"{unit} should not bind 0.0.0.0: {svc_listen}"
        vault.succeed(f"curl -fsS {health_url}")
        on_fail = vault.succeed(f"systemctl show {unit} -p OnFailure --value").strip()
        assert "notify-failure@" in on_fail, f"Expected OnFailure on {unit}, got: {on_fail}"
    vault.succeed("miniflux-manage -flush-sessions")
    dns_udp = vault.succeed("ss -ulnH 'sport = :53'")
    dns_tcp = vault.succeed("ss -tlnH 'sport = :53'")
    assert ":53" in dns_udp, f"Expected AdGuard Home listening on UDP :53, got: {dns_udp}"
    assert ":53" in dns_tcp, f"Expected AdGuard Home listening on TCP :53, got: {dns_tcp}"

    # 4d. bitron-gate systemd hardening, Bearer auth enforcement, arm/disarm state, and offline 503 handling
    bg_unit = vault.succeed("systemctl show bitron-gate.service -p DynamicUser -p ProtectSystem -p NoNewPrivileges")
    assert "DynamicUser=yes" in bg_unit, bg_unit
    assert "ProtectSystem=strict" in bg_unit, bg_unit
    assert "NoNewPrivileges=yes" in bg_unit, bg_unit
    assert vault.succeed("curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8090/api/v1/status").strip() == "401"
    bg_hdr = "Authorization: " + "Bearer vm-test-bearer-token"
    bg_status = vault.succeed(f"curl -fsS -H '{bg_hdr}' http://127.0.0.1:8090/api/v1/status")
    assert '"esp_connected": false' in bg_status, bg_status
    assert '"armed": false' in bg_status, bg_status
    bg_arm = vault.succeed(f"curl -fsS -X POST -H '{bg_hdr}' -H 'Content-Type: application/json' -d '{{\"ttl_seconds\": 120}}' http://127.0.0.1:8090/api/v1/arm")
    assert '"armed": true' in bg_arm, bg_arm
    assert '"mode": "pickup_unlock"' in bg_arm, bg_arm
    bg_disarm = vault.succeed(f"curl -fsS -X POST -H '{bg_hdr}' http://127.0.0.1:8090/api/v1/disarm")
    assert '"armed": false' in bg_disarm, bg_disarm
    assert vault.succeed(f"curl -s -o /dev/null -w '%{{http_code}}' -X POST -H '{bg_hdr}' http://127.0.0.1:8090/api/v1/unlock").strip() == "503"

    # 5. Kernel & network sysctl hardening (Tailscale-safe rp_filter=2 + exit-node forwarding)
    assert vault.succeed("sysctl -n net.ipv4.tcp_syncookies").strip() == "1"
    assert vault.succeed("sysctl -n net.ipv4.ip_forward").strip() == "1"
    assert vault.succeed("sysctl -n net.ipv4.conf.all.rp_filter").strip() == "2"
    assert vault.succeed("sysctl -n kernel.kptr_restrict").strip() == "2"
    assert vault.succeed("sysctl -n kernel.dmesg_restrict").strip() == "1"
    assert vault.succeed("sysctl -n kernel.yama.ptrace_scope").strip() == "1"
    assert vault.succeed("sysctl -n kernel.unprivileged_bpf_disabled").strip() == "1"
    assert vault.succeed("sysctl -n net.core.bpf_jit_harden").strip() == "2"
    assert vault.succeed("sysctl -n fs.suid_dumpable").strip() == "0"

    # 6. Shared notify-failure@ unit delivers logs and headers via HTTP POST
    vault.succeed("echo 'http://127.0.0.1:18080/vault-test' > /run/test-ntfy-url")
    vault.succeed("""
      systemd-run --unit=mock-ntfy ${pkgs.python3}/bin/python3 -c '
    import http.server, json
    class H(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            n = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(n).decode("utf-8", "replace")
            with open("/run/ntfy-received.json", "w") as f:
                json.dump({"path": self.path, "title": self.headers.get("Title"), "priority": self.headers.get("Priority"), "body": body}, f)
            self.send_response(200)
            self.end_headers()
    http.server.HTTPServer(("127.0.0.1", 18080), H).serve_forever()
    '
    """)
    vault.wait_for_open_port(18080)
    notify_unit = vault.succeed("systemctl show notify-failure@vaultwarden.service -p PrivateDevices -p ProtectClock -p RestrictSUIDSGID -p MemoryDenyWriteExecute -p SystemCallArchitectures")
    assert "PrivateDevices=yes" in notify_unit, notify_unit
    assert "ProtectClock=yes" in notify_unit, notify_unit
    assert "RestrictSUIDSGID=yes" in notify_unit, notify_unit
    assert "MemoryDenyWriteExecute=yes" in notify_unit, notify_unit
    assert "SystemCallArchitectures=native" in notify_unit, notify_unit
    vault.succeed("systemctl start notify-failure@vaultwarden.service")
    vault.wait_for_file("/run/ntfy-received.json")
    received = vault.succeed("cat /run/ntfy-received.json")
    assert '"path": "/vault-test"' in received, received
    assert '"title": "vault: vaultwarden failed"' in received, received
    assert '"priority": "high"' in received, received

    # 7. End-to-end Restic backup -> wipe -> restore disaster-recovery drill under strict sandboxing
    restic_unit = vault.succeed("systemctl show restic-backups-vaultwarden.service -p ProtectSystem -p ProtectHome -p NoNewPrivileges -p MemoryDenyWriteExecute")
    assert "ProtectSystem=strict" in restic_unit, restic_unit
    assert "ProtectHome=yes" in restic_unit, restic_unit
    assert "NoNewPrivileges=yes" in restic_unit, restic_unit
    assert "MemoryDenyWriteExecute=yes" in restic_unit, restic_unit
    vault.succeed("systemctl start restic-backups-vaultwarden.service")
    vault.succeed("test -f /var/backup/postgresql/all.sql.zstd")
    snap_count = vault.succeed("restic-vaultwarden snapshots --json | jq length").strip()
    assert snap_count == "1", f"Expected 1 Restic snapshot, got: {snap_count}"
    latest_snap_id = vault.succeed("restic-vaultwarden snapshots --json | jq -r '.[0].short_id'").strip()
    # Seed an older snapshot with a different path set to reproduce Restic's default
    # (host, paths) grouping and ensure verify/heartbeat scripts still pick the newest snapshot.
    vault.succeed('restic-vaultwarden backup --time "2020-01-01 00:00:00" /var/backup/vaultwarden')
    snap_paths = vault.succeed("restic-vaultwarden ls latest")
    assert "/var/backup/postgresql/all.sql.zstd" in snap_paths, snap_paths
    assert "/var/lib/linkding" in snap_paths, snap_paths
    assert "/var/lib/beszel-hub" in snap_paths, snap_paths
    verify_out = vault.succeed("restic-vaultwarden-verify")
    assert f"Latest snapshot: {latest_snap_id}" in verify_out, verify_out
    assert "SQLite integrity: ok" in verify_out, verify_out
    vault.wait_for_unit("restic-vaultwarden-verify.timer")
    vault.succeed("systemctl start restic-vaultwarden-verify.service")
    verify_unit = vault.succeed("systemctl show restic-vaultwarden-verify.service -p OnFailure -p ProtectSystem -p NoNewPrivileges")
    assert "notify-failure@restic-vaultwarden-verify" in verify_unit, verify_unit
    assert "ProtectSystem=strict" in verify_unit, verify_unit
    assert "NoNewPrivileges=yes" in verify_unit, verify_unit

    vault.succeed("""
      set -euo pipefail
      systemctl stop vaultwarden.service
      rm -rf /tmp/vw-restore
      restic-vaultwarden restore latest --target /tmp/vw-restore
      rm -f /var/lib/vaultwarden/db.sqlite3 /var/lib/vaultwarden/db.sqlite3-wal /var/lib/vaultwarden/db.sqlite3-shm
      cp -a /tmp/vw-restore/var/backup/vaultwarden/. /var/lib/vaultwarden/
      chown -R vaultwarden:vaultwarden /var/lib/vaultwarden
      rm -rf /tmp/vw-restore
      systemctl start vaultwarden.service
    """)
    vault.wait_for_unit("vaultwarden.service")
    vault.wait_for_open_port(8222)
    vault.succeed("curl -fsS http://127.0.0.1:8222/alive")

    # 8. Sandboxed vault-heartbeat sends healthy (low) and degraded (high) ntfy alerts
    hb_unit = vault.succeed("systemctl show vault-heartbeat.service -p PrivateDevices -p ProtectClock -p RestrictSUIDSGID -p MemoryDenyWriteExecute -p SystemCallArchitectures")
    assert "PrivateDevices=yes" in hb_unit, hb_unit
    assert "ProtectClock=yes" in hb_unit, hb_unit
    assert "RestrictSUIDSGID=yes" in hb_unit, hb_unit
    assert "MemoryDenyWriteExecute=yes" in hb_unit, hb_unit
    assert "SystemCallArchitectures=native" in hb_unit, hb_unit
    vault.succeed("rm -f /run/ntfy-received.json")
    vault.succeed("systemctl start vault-heartbeat.service")
    vault.wait_for_file("/run/ntfy-received.json")
    hb_ok = vault.succeed("cat /run/ntfy-received.json")
    assert '"title": "vault: weekly heartbeat"' in hb_ok, hb_ok
    assert '"priority": "low"' in hb_ok, hb_ok
    assert "Latest backup:" in hb_ok, hb_ok
    for svc in ["postgresql: active", "ntfy-sh: active", "atuin: active", "miniflux: active", "linkding: active", "adguardhome: active", "bitron-gate: active", "glance: active", "beszel-hub: active", "beszel-agent: active"]:
        assert svc in hb_ok, f"Expected {svc} in heartbeat body: {hb_ok}"

    vault.succeed("systemctl stop vaultwarden.service")
    vault.succeed("rm -f /run/ntfy-received.json")
    vault.succeed("systemctl start vault-heartbeat.service")
    vault.wait_for_file("/run/ntfy-received.json")
    hb_warn = vault.succeed("cat /run/ntfy-received.json")
    assert '"title": "vault: weekly heartbeat (ATTENTION)"' in hb_warn, hb_warn
    assert '"priority": "high"' in hb_warn, hb_warn
    assert "Service vaultwarden is inactive" in hb_warn, hb_warn
    vault.succeed("systemctl start vaultwarden.service")

    # 9. Chore reminders read synced Obsidian vault and deliver daily & weekly alerts + OnFailure wiring
    for unit in ["chore-reminders-daily.service", "chore-reminders-weekly.service"]:
        cr_fail = vault.succeed(f"systemctl show {unit} -p OnFailure --value").strip()
        assert "notify-failure@" in cr_fail, f"Expected OnFailure on {unit}, got: {cr_fail}"
    vault.succeed("""
      mkdir -p /var/lib/syncthing/notes/30-Areas /var/lib/syncthing/notes/Weekly
      DAY="$(LC_ALL=C date +%A)"
      printf '## Weekly Schedule\n\n### %s\n- [ ] Take out trash\n- [x] Already done\n' "$DAY" > /var/lib/syncthing/notes/30-Areas/House.md
    """)
    vault.succeed("rm -f /run/ntfy-received.json")
    vault.succeed("systemctl start chore-reminders-daily.service")
    vault.wait_for_file("/run/ntfy-received.json")
    cr_daily = vault.succeed("cat /run/ntfy-received.json")
    assert "House chores (" in cr_daily, cr_daily
    assert "Take out trash" in cr_daily, cr_daily
    assert "Already done" not in cr_daily, cr_daily

    vault.succeed("rm -f /run/ntfy-received.json")
    vault.succeed("systemctl start chore-reminders-weekly.service")
    vault.wait_for_file("/run/ntfy-received.json")
    cr_weekly = vault.succeed("cat /run/ntfy-received.json")
    assert "Weekly reset & house schedule" in cr_weekly, cr_weekly

    # 10. Glance homelab portal (:8082 / LAN vault.home & home.home) and Beszel live metrics (:8092 / agent :45876)
    for unit, port in [("glance.service", 8082), ("beszel-hub.service", 8092), ("beszel-agent.service", 45876)]:
        vault.wait_for_unit(unit)
        vault.wait_for_open_port(port)
        svc_listen = vault.succeed(f"ss -tlnH 'sport = :{port}'")
        assert f"127.0.0.1:{port}" in svc_listen, f"Expected {unit} on 127.0.0.1:{port}, got: {svc_listen}"
        assert f"0.0.0.0:{port}" not in svc_listen, f"{unit} should not bind 0.0.0.0: {svc_listen}"
        on_fail = vault.succeed(f"systemctl show {unit} -p OnFailure --value").strip()
        assert "notify-failure@" in on_fail, f"Expected OnFailure on {unit}, got: {on_fail}"

    glance_local = vault.wait_until_succeeds("curl -fsS http://127.0.0.1:8082/")
    assert "Vault" in glance_local, "Expected 'Vault' page title from Glance"
    glance_home = vault.succeed("curl -fsS -H 'Host: vault.home' http://127.0.0.1:80/")
    assert "Vault" in glance_home, "Expected 'Vault' page title via vault.home"
    glance_home2 = vault.succeed("curl -fsS -H 'Host: home.home' http://127.0.0.1:80/")
    assert "Vault" in glance_home2, "Expected 'Vault' page title via home.home"
    vault.wait_until_succeeds("curl -fsS http://127.0.0.1:8092/ >/dev/null")

    for host in ["vault.home", "home.home"]:
        ans = vault.wait_until_succeeds(f"dig +short +time=2 +tries=1 @127.0.0.1 {host} A | tr -d '\\n'")
        assert ans == "192.168.1.141", f"Expected {host} -> 192.168.1.141, got: {ans!r}"

    fw_portal = vault.succeed("nft list table inet nixos-fw")
    ts_portal = "\n".join(line for line in fw_portal.splitlines() if 'iifname "tailscale0"' in line and "accept" in line)
    for port in ["8442", "8456"]:
        assert port in ts_portal, f"Expected Tailscale port {port} in nftables rules:\n{fw_portal}"
  '';
}
