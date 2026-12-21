{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "anon-vm-security-integration";
  node.pkgsReadOnly = false;
  node.specialArgs = { inherit inputs; };

  nodes.anon =
    { lib, ... }:
    {
      imports = [
        ../hosts/anon-vm
      ];

      # Keep the VM test fast and headless while exercising the real anon-vm profile.
      virtualisation.diskImage = null;
      services.greetd.enable = lib.mkForce false;
      fonts.packages = lib.mkForce [ ];
      environment.systemPackages = [ pkgs.socat ];
    };

  testScript = ''
    anon.start()
    anon.wait_for_unit("multi-user.target")

    # 1. Root filesystem is RAM-only tmpfs (ephemeral, zero persistence).
    root_fstype = anon.succeed("findmnt -n -o FSTYPE /").strip()
    assert root_fstype == "tmpfs", f"Expected tmpfs root, got {root_fstype}"

    # 2. Generic, non-identifying identity & unprivileged user (no sudo/wheel).
    assert anon.succeed("hostname").strip() == "anon"
    assert anon.succeed("date +%Z").strip() == "UTC"
    groups = anon.succeed("id -nG anon").split()
    assert "wheel" not in groups, f"anon user must not be in wheel: {groups}"
    anon.fail("command -v sudo")

    # 3. IPv6 is disabled at kernel level to prevent IPv6 leaks.
    anon.fail("test -e /proc/net/if_inet6")

    # 4. Kernel hardening sysctls & volatile journald.
    for key, expected in [
        ("kernel.kptr_restrict", "2"),
        ("kernel.dmesg_restrict", "1"),
        ("kernel.yama.ptrace_scope", "1"),
        ("kernel.unprivileged_bpf_disabled", "1"),
        ("fs.suid_dumpable", "0"),
        ("kernel.sysrq", "0"),
    ]:
        actual = anon.succeed(f"sysctl -n {key}").strip()
        assert actual == expected, f"Expected sysctl {key}={expected}, got {actual}"

    # 5. Tor daemon is active and listening on SOCKS5 (:9050), TransPort (:9040), DNSPort (UDP :9053).
    anon.wait_for_unit("tor.service")
    anon.wait_for_open_port(9050)
    anon.wait_for_open_port(9040)
    dns_udp = anon.succeed("ss -ulnH 'sport = :9053'")
    assert "127.0.0.1:9053" in dns_udp, f"Expected Tor UDP DNSPort on 127.0.0.1:9053:\n{dns_udp}"
    resolv = anon.succeed("cat /etc/resolv.conf")
    assert "127.0.0.1" in resolv, f"Expected 127.0.0.1 in resolv.conf:\n{resolv}"

    # 6. Fail-closed nftables ruleset blocks clearnet, UDP, RFC1918, and Tailscale (100.64.0.0/10).
    nat_rules = anon.succeed("nft list table ip anon-tor-nat")
    assert "dnat to 127.0.0.1:9053" in nat_rules, nat_rules
    assert "dnat to 127.0.0.1:9040" in nat_rules, nat_rules
    assert "10.192.0.0/10" in nat_rules, nat_rules
    assert nat_rules.index("dnat to 127.0.0.1:9053") < nat_rules.index('oifname "lo" return'), (
        f"DNS DNAT must precede loopback return so 127.0.0.1:53 reaches Tor DNSPort:\n{nat_rules}"
    )

    filter_rules = anon.succeed("nft list table inet anon-tor")
    assert "policy drop" in filter_rules, filter_rules
    assert "100.64.0.0/10" in filter_rules, filter_rules
    assert "192.168.0.0/16" in filter_rules, filter_rules
    assert "skuid" in filter_rules, filter_rules

    # 7. Fail-closed runtime check: direct clearnet/LAN TCP or UDP probe as `anon` must fail.
    anon.fail("su -s /bin/sh anon -c 'curl -s --max-time 2 http://192.168.1.1'")
    anon.fail("su -s /bin/sh anon -c 'curl -s --max-time 2 http://100.64.0.1'")

    # 8. Wrapped Tor Browser uses guest Tor SOCKS5 + control socket & `anon` can authenticate to /run/tor/control.
    tb_script = anon.succeed("cat $(command -v tor-browser)")
    assert "TOR_SKIP_LAUNCH=1" in tb_script, tb_script
    assert "TOR_SOCKS_PORT=9050" in tb_script, tb_script
    assert "TOR_CONTROL_IPC_PATH=/run/tor/control" in tb_script, tb_script
    assert "TOR_CONTROL_COOKIE_AUTH_FILE=/run/tor/control.authcookie" in tb_script, tb_script
    assert "TOR_TRANSPROXY" not in tb_script, tb_script
    anon.succeed("command -v tor-check")
    ctrl_out = anon.succeed(
        "su -s /bin/sh anon -c '"
        "cookie=$(od -An -tx1 /run/tor/control.authcookie | tr -d \" \\n\"); "
        "printf \"AUTHENTICATE %s\\r\\nGETINFO version\\r\\nQUIT\\r\\n\" \"$cookie\" "
        "| socat - UNIX-CONNECT:/run/tor/control'"
    )
    assert "250 OK" in ctrl_out and "250-version=" in ctrl_out, f"Tor control auth failed:\n{ctrl_out}"
  '';
}
