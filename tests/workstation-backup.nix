{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "workstation-backup-integration";
  node.specialArgs = { inherit inputs; };

  nodes.hsiq =
    { pkgs, ... }:
    {
      imports = [
        ../modules/common.nix
        ../modules/workstation-backup.nix
      ];

      networking.hostName = "hsiq";

      services.workstationBackup = {
        enable = true;
        repository = "/var/lib/test-workstation-repo";
        passwordFile = toString (pkgs.writeText "test-ws-restic-password" "test-ws-passphrase");
        urlFile = "/run/test-ntfy-url";
        smartd.enable = false;
        paths = [
          "/home/hsiq/.ssh"
          "/home/hsiq/Documents"
          "/home/hsiq/Projects"
        ];
        freshnessCheck.stampFiles = [
          {
            path = "/home/hsiq/Sync/steamdeck/.last-harvest";
            label = "Steam Deck harvest sync";
            maxAgeHours = 24;
          }
        ];
      };

      environment.systemPackages = [
        pkgs.jq
        pkgs.python3
      ];
    };

  testScript = ''
    hsiq.start()
    hsiq.wait_for_unit("multi-user.target")

    # 1. Seed tracked user files, excluded .direnv cache, and fresh Steam Deck harvest stamp
    hsiq.succeed("""
      set -euo pipefail
      install -d -m 0700 -o hsiq -g users /home/hsiq/.ssh
      install -d -m 0755 -o hsiq -g users /home/hsiq/Documents /home/hsiq/Projects/app/.direnv /home/hsiq/Sync/steamdeck
      echo "important-document" > /home/hsiq/Documents/notes.txt
      echo "private-key-placeholder" > /home/hsiq/.ssh/id_test
      echo "ephemeral-direnv-cache" > /home/hsiq/Projects/app/.direnv/cache.txt
      date -u +%Y-%m-%dT%H:%M:%SZ > /home/hsiq/Sync/steamdeck/.last-harvest
    """)

    # 2. Run Restic workstation backup under strict sandboxing, verify snapshot, restore, and check exclusions
    restic_unit = hsiq.succeed("systemctl show restic-backups-workstation.service -p ProtectSystem -p ProtectHome -p NoNewPrivileges -p MemoryDenyWriteExecute -p Nice -p IOSchedulingClass")
    assert "ProtectSystem=strict" in restic_unit, restic_unit
    assert "ProtectHome=read-only" in restic_unit, restic_unit
    assert "NoNewPrivileges=yes" in restic_unit, restic_unit
    assert "MemoryDenyWriteExecute=yes" in restic_unit, restic_unit
    assert "Nice=19" in restic_unit, restic_unit
    assert "IOSchedulingClass=3" in restic_unit, restic_unit
    hsiq.succeed("systemctl start restic-backups-workstation.service")
    snap_count = hsiq.succeed("restic-workstation snapshots --json | jq length").strip()
    assert snap_count == "1", f"Expected 1 snapshot, got: {snap_count}"
    latest_snap_id = hsiq.succeed("restic-workstation snapshots --json | jq -r '.[0].short_id'").strip()

    # Seed an older snapshot with a different path set to reproduce Restic's default
    # (host, paths) grouping and ensure verify/freshness scripts still pick the newest snapshot.
    hsiq.succeed('restic-workstation backup --time "2020-01-01 00:00:00" /home/hsiq/Documents')

    hsiq.succeed("restic-workstation restore latest --target /tmp/ws-restore")
    assert hsiq.succeed("cat /tmp/ws-restore/home/hsiq/Documents/notes.txt").strip() == "important-document"
    assert hsiq.succeed("cat /tmp/ws-restore/home/hsiq/.ssh/id_test").strip() == "private-key-placeholder"
    hsiq.fail("test -e /tmp/ws-restore/home/hsiq/Projects/app/.direnv/cache.txt")
    verify_out = hsiq.succeed("restic-workstation-verify")
    assert f"Latest snapshot: {latest_snap_id}" in verify_out, verify_out
    assert "bytes restored, cleaned up on exit" in verify_out, verify_out

    # 3. Start mock ntfy HTTP server
    hsiq.succeed("echo 'http://127.0.0.1:18080/ws-test' > /run/test-ntfy-url")
    hsiq.succeed("""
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
    hsiq.wait_for_open_port(18080)

    # 4. Sandboxed workstation-backup-check stays silent when backup is fresh
    check_unit = hsiq.succeed("systemctl show workstation-backup-check.service -p PrivateDevices -p ProtectClock -p RestrictSUIDSGID -p MemoryDenyWriteExecute -p SystemCallArchitectures")
    assert "PrivateDevices=yes" in check_unit, check_unit
    assert "ProtectClock=yes" in check_unit, check_unit
    assert "RestrictSUIDSGID=yes" in check_unit, check_unit
    assert "MemoryDenyWriteExecute=yes" in check_unit, check_unit
    assert "SystemCallArchitectures=native" in check_unit, check_unit
    hsiq.succeed("rm -f /run/ntfy-received.json")
    hsiq.succeed("systemctl start workstation-backup-check.service")
    hsiq.fail("test -e /run/ntfy-received.json")

    # 5. Sandboxed workstation-backup-check alerts when repository is unreachable
    hsiq.succeed("mv /var/lib/test-workstation-repo /var/lib/test-workstation-repo.bak")
    hsiq.succeed("systemctl start workstation-backup-check.service")
    hsiq.wait_for_file("/run/ntfy-received.json")
    stale = hsiq.succeed("cat /run/ntfy-received.json")
    assert '"path": "/ws-test"' in stale, stale
    assert '"title": "hsiq: workstation health alert"' in stale, stale
    assert '"priority": "high"' in stale, stale
    assert "Failed to query latest workstation Restic snapshot" in stale, stale

    # 5b. Sandboxed workstation-backup-check alerts when a sync stamp file is stale
    hsiq.succeed("mv /var/lib/test-workstation-repo.bak /var/lib/test-workstation-repo")
    hsiq.succeed("touch -d '48 hours ago' /home/hsiq/Sync/steamdeck/.last-harvest")
    hsiq.succeed("rm -f /run/ntfy-received.json")
    hsiq.succeed("systemctl start workstation-backup-check.service")
    hsiq.wait_for_file("/run/ntfy-received.json")
    stamp_stale = hsiq.succeed("cat /run/ntfy-received.json")
    assert "Steam Deck harvest sync is" in stamp_stale, stamp_stale

    # 6. Sandboxed notify-failure@ delivers workstation backup failure alert
    notify_unit = hsiq.succeed("systemctl show notify-failure@restic-backups-workstation.service -p PrivateDevices -p ProtectClock -p RestrictSUIDSGID -p MemoryDenyWriteExecute -p SystemCallArchitectures")
    assert "PrivateDevices=yes" in notify_unit, notify_unit
    assert "ProtectClock=yes" in notify_unit, notify_unit
    assert "RestrictSUIDSGID=yes" in notify_unit, notify_unit
    assert "MemoryDenyWriteExecute=yes" in notify_unit, notify_unit
    assert "SystemCallArchitectures=native" in notify_unit, notify_unit
    hsiq.succeed("rm -f /run/ntfy-received.json")
    hsiq.succeed("systemctl start notify-failure@restic-backups-workstation.service")
    hsiq.wait_for_file("/run/ntfy-received.json")
    failed = hsiq.succeed("cat /run/ntfy-received.json")
    assert '"title": "hsiq: restic-backups-workstation failed"' in failed, failed
    assert '"priority": "high"' in failed, failed

    # 7. Scheduled sandboxed restic-workstation-verify timer & service
    hsiq.wait_for_unit("restic-workstation-verify.timer")
    hsiq.succeed("systemctl start restic-workstation-verify.service")
    verify_unit = hsiq.succeed("systemctl show restic-workstation-verify.service -p OnFailure -p ProtectSystem -p NoNewPrivileges")
    assert "notify-failure@restic-workstation-verify" in verify_unit, verify_unit
    assert "ProtectSystem=strict" in verify_unit, verify_unit
    assert "NoNewPrivileges=yes" in verify_unit, verify_unit
  '';
}
