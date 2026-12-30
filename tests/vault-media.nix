{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "vault-media-integration";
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
        ../modules/adguardhome.nix
        ../modules/media-server.nix
      ];

      virtualisation.memorySize = 4096;
      virtualisation.diskSize = 4096;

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
      services.vaultAdguard.enable = true;

      services.vaultMedia = {
        enable = true;
        lanIp = "192.168.1.141";
        openLanAccess = true;
        hardwareTranscoding.enable = false;
        arr.qbittorrent = {
          enable = true;
          vpn = {
            enable = true;
            addresses = [ "10.64.0.2/32" ];
            dns = [ "10.64.0.1" ];
            # Deterministic non-secret test key (32 bytes of 0x01) for offline VM netns verification.
            privateKeyFile = toString (
              pkgs.writeText "test-wg-key" "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE="
            );
            forwardedPort = 51413;
            peer = {
              publicKey = "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=";
              endpoint = "127.0.0.1:51820";
            };
          };
        };
      };

      environment.systemPackages = [
        pkgs.caddy
        pkgs.curl
        pkgs.dnsutils
        pkgs.jq
        pkgs.python3
      ];
    };

  testScript = ''
    vault.start()
    vault.wait_for_unit("multi-user.target")

    # 1. Media stack services start cleanly, bind expected interfaces, and wire OnFailure alerts
    vault.wait_for_unit("jellyfin.service")
    vault.wait_for_open_port(8096)
    vault.wait_until_succeeds("curl -fsS http://127.0.0.1:8096/health | grep -qx Healthy")

    for unit, port, health_url in [
        ("seerr.service", 5055, "http://127.0.0.1:5055/api/v1/status"),
        ("sonarr.service", 8989, "http://127.0.0.1:8989/ping"),
        ("radarr.service", 7878, "http://127.0.0.1:7878/ping"),
        ("prowlarr.service", 9696, "http://127.0.0.1:9696/ping"),
        ("bazarr.service", 6767, "http://127.0.0.1:6767/"),
    ]:
        vault.wait_for_unit(unit)
        vault.wait_for_open_port(port)
        svc_listen = vault.succeed(f"ss -tlnH 'sport = :{port}'")
        assert f"127.0.0.1:{port}" in svc_listen, f"Expected {unit} on 127.0.0.1:{port}, got: {svc_listen}"
        assert f"0.0.0.0:{port}" not in svc_listen, f"{unit} should not bind 0.0.0.0: {svc_listen}"
        vault.wait_until_succeeds(f"curl -fsSL {health_url} >/dev/null")
        on_fail = vault.succeed(f"systemctl show {unit} -p OnFailure --value").strip()
        assert "notify-failure@" in on_fail, f"Expected OnFailure on {unit}, got: {on_fail}"

    jf_fail = vault.succeed("systemctl show jellyfin.service -p OnFailure --value").strip()
    assert "notify-failure@" in jf_fail, f"Expected OnFailure on jellyfin.service, got: {jf_fail}"

    # qBittorrent runs inside isolated WireGuard netns (wg-torrent) with systemd-socket-proxyd WebUI bridge
    vault.wait_for_unit("vpn-netns-wg-torrent.service")
    vault.wait_for_unit("vpn-netns-wg-torrent-proxy-8085.socket")
    vault.wait_for_unit("qbittorrent.service")
    vault.wait_for_open_port(8085)

    netns_ifaces = vault.succeed("ip netns exec wg-torrent ip -o link show | awk -F': ' '{print $2}' | cut -d'@' -f1").strip().splitlines()
    assert set(netns_ifaces) == {"lo", "wg0"}, f"Expected only lo and wg0 inside wg-torrent, got: {netns_ifaces}"
    assert vault.succeed("ip netns exec wg-torrent sysctl -n net.ipv6.conf.all.disable_ipv6").strip() == "1"
    assert "nameserver 10.64.0.1" in vault.succeed("cat /etc/netns/wg-torrent/resolv.conf")
    netns_nft = vault.succeed("ip netns exec wg-torrent nft list ruleset")
    assert "policy drop" in netns_nft, netns_nft
    assert "51413" in netns_nft, netns_nft
    vault.succeed("vpn-netns-check wg-torrent")

    qbit_ns = vault.succeed("systemctl show qbittorrent.service -p NetworkNamespacePath --value").strip()
    assert qbit_ns == "/var/run/netns/wg-torrent", f"Expected qbittorrent in wg-torrent netns, got: {qbit_ns}"
    qbit_fail = vault.succeed("systemctl show qbittorrent.service -p OnFailure --value").strip()
    assert "notify-failure@" in qbit_fail, f"Expected OnFailure on qbittorrent.service, got: {qbit_fail}"
    vpn_fail = vault.succeed("systemctl show vpn-netns-wg-torrent.service -p OnFailure --value").strip()
    assert "notify-failure@" in vpn_fail, f"Expected OnFailure on vpn-netns-wg-torrent.service, got: {vpn_fail}"

    # Host loopback socket proxy reaches qBittorrent WebUI inside wg-torrent without any veth/IP route
    qbit_listen = vault.succeed("ss -tlnH 'sport = :8085'")
    assert "127.0.0.1:8085" in qbit_listen, f"Expected socket proxy on 127.0.0.1:8085, got: {qbit_listen}"
    assert "0.0.0.0:8085" not in qbit_listen, f"Socket proxy should not bind 0.0.0.0: {qbit_listen}"
    qbit_body = vault.wait_until_succeeds("curl -fsS http://127.0.0.1:8085/")
    assert "qbittorrent" in qbit_body.lower(), f"Expected qBittorrent WebUI HTML, got: {qbit_body[:200]}"

    # 2. Caddy validates cleanly and proxies LAN HTTP hostnames (media.home, requests.home)
    vault.wait_for_unit("caddy.service")
    vault.succeed("caddy validate --config /etc/caddy/caddy_config --adapter caddyfile")
    vault.wait_for_open_port(80)
    vault.succeed("curl -fsS -H 'Host: media.home' http://127.0.0.1:80/health | grep -qx Healthy")
    vault.succeed("curl -fsS -H 'Host: jellyfin.home' http://127.0.0.1:80/health | grep -qx Healthy")
    vault.succeed("curl -fsS -H 'Host: requests.home' http://127.0.0.1:80/api/v1/status | grep -q version")

    # 3. AdGuard Home resolves local LAN DNS rewrites for media.home & requests.home
    vault.wait_for_unit("adguardhome.service")
    vault.wait_for_open_port(53)
    for host in ["media.home", "jellyfin.home", "requests.home", "seerr.home"]:
        ans = vault.wait_until_succeeds(f"dig +short +time=2 +tries=1 @127.0.0.1 {host} A | tr -d '\\n'")
        assert ans == "192.168.1.141", f"Expected {host} -> 192.168.1.141, got: {ans!r}"

    # 4. Firewall allows LAN HTTP/Jellyfin/discovery and Tailscale-only admin ports (including 8455 for qBittorrent)
    fw = vault.succeed("nft list table inet nixos-fw")
    fw_lines = fw.splitlines()
    ts_blob = "\n".join(line for line in fw_lines if 'iifname "tailscale0"' in line and "accept" in line)
    for port in ["8449", "8450", "8451", "8452", "8453", "8454", "8455"]:
        assert port in ts_blob, f"Expected Tailscale port {port} in nftables rules:\n{fw}"
    assert any("tcp dport" in line and "80" in line and "8096" in line and "accept" in line for line in fw_lines) or (
        any("tcp dport" in line and "80" in line and "accept" in line for line in fw_lines)
        and any("tcp dport" in line and "8096" in line and "accept" in line for line in fw_lines)
    ), f"Expected LAN TCP 80 and 8096 in nftables rules:\n{fw}"
    assert any("udp dport" in line and "7359" in line and "accept" in line for line in fw_lines), f"Expected LAN UDP 7359 in nftables rules:\n{fw}"

    # 5. Shared /srv/media permissions, IPTV Syncthing symlink readability by jellyfin, and atomic hardlinks
    mode_grp = vault.succeed("stat -c '%a:%G' /srv/media/library/movies").strip()
    assert mode_grp == "2775:media", f"Expected 2775:media on /srv/media/library/movies, got: {mode_grp}"
    music_grp = vault.succeed("stat -c '%a:%G' /srv/media/library/music").strip()
    assert music_grp == "2775:media", f"Expected 2775:media on /srv/media/library/music, got: {music_grp}"
    vault.wait_for_unit("vault-yt-sync.timer")
    yt_fail = vault.succeed("systemctl show vault-yt-sync.service -p OnFailure --value").strip()
    assert "notify-failure@" in yt_fail, f"Expected OnFailure on vault-yt-sync.service, got: {yt_fail}"
    vault.succeed("test -f /var/lib/vault-yt-sync/playlists.json")
    vault.succeed("systemctl start vault-yt-sync.service")
    iptv_link = vault.succeed("readlink -f /srv/media/iptv").strip()
    assert iptv_link == "/var/lib/syncthing/iptv", f"Unexpected /srv/media/iptv target: {iptv_link}"
    vault.succeed("""
      printf '#EXTM3U\n#EXTINF:-1,Test Channel\nhttp://example.invalid/stream.m3u8\n' > /var/lib/syncthing/iptv/test.m3u
      chown syncthing:syncthing /var/lib/syncthing/iptv/test.m3u
      chmod 0640 /var/lib/syncthing/iptv/test.m3u
    """)
    jf_m3u = vault.succeed("su -s /bin/sh jellyfin -c 'cat /srv/media/iptv/test.m3u'")
    assert "Test Channel" in jf_m3u, f"jellyfin could not read synced IPTV playlist: {jf_m3u}"

    vault.succeed("""
      echo "sample-movie-bytes" > /srv/media/downloads/complete/movies/sample.mkv
      ln /srv/media/downloads/complete/movies/sample.mkv /srv/media/library/movies/sample.mkv
    """)
    ino_dl = vault.succeed("stat -c '%i' /srv/media/downloads/complete/movies/sample.mkv").strip()
    ino_lib = vault.succeed("stat -c '%i' /srv/media/library/movies/sample.mkv").strip()
    assert ino_dl == ino_lib, f"Expected shared hardlink inode, got {ino_dl} != {ino_lib}"

    # 6. Restic backup captures lightweight media configs/DBs while strictly excluding /srv/media
    vault.succeed("systemctl start backup-vaultwarden.service")
    vault.succeed("systemctl start restic-backups-vaultwarden.service")
    snap_paths = vault.succeed("restic-vaultwarden ls latest")
    assert "/var/lib/jellyfin/config" in snap_paths, snap_paths
    assert "/var/lib/private/seerr/settings.json" in snap_paths, snap_paths
    assert "/var/lib/sonarr/.config/NzbDrone/sonarr.db" in snap_paths, snap_paths
    assert "/var/lib/radarr/.config/Radarr/radarr.db" in snap_paths, snap_paths
    assert "/var/lib/private/prowlarr/prowlarr.db" in snap_paths, snap_paths
    assert "/srv/media" not in snap_paths, f"/srv/media must be excluded from Restic backups:\n{snap_paths}"
    assert "sample.mkv" not in snap_paths, f"Media files must be excluded from Restic backups:\n{snap_paths}"

    # 7. Kill-switch verification: stopping vpn-netns-wg-torrent immediately stops qbittorrent and tears down netns
    vault.succeed("systemctl stop vpn-netns-wg-torrent.service")
    vault.fail("systemctl is-active qbittorrent.service")
    vault.fail("ip netns list | awk '{print $1}' | grep -qx wg-torrent")
  '';
}
