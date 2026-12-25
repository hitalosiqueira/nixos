{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "workstation-security-integration";
  node.pkgsReadOnly = false;
  node.specialArgs = { inherit inputs; };

  nodes.hsiq =
    { lib, pkgs, ... }:
    {
      imports = [
        ../modules/workstation.nix
      ];

      networking.hostName = "hsiq";

      # Keep the VM test fast and headless while exercising workstation.nix security controls.
      home-manager.users = lib.mkForce { };
      services.xserver.enable = lib.mkForce false;
      services.displayManager.sddm.enable = lib.mkForce false;
      services.desktopManager.plasma6.enable = lib.mkForce false;
      services.printing.enable = lib.mkForce false;
      hardware.bluetooth.enable = lib.mkForce false;
      fonts.packages = lib.mkForce [ ];

      workstation.phoneWebcam.enable = true;

      workstation = {
        yubikey.enable = true;
        laptop = {
          enable = true;
          batteryConservation.enable = true;
        };
        containers.enable = false;
        syncthing.enable = true;
        steamdeck.deskflow.enable = true;
        kdeconnect = {
          enable = true;
          tailscaleOnly = true;
        };
        usbguard = {
          enable = true;
          rules = ''
            allow id 046d:c548 name "USB Receiver"
          '';
        };
      };

      environment.systemPackages = [
        pkgs.jq
      ];
    };

  testScript = ''
    hsiq.start()
    hsiq.wait_for_unit("multi-user.target")

    # 1. Managed Brave security/privacy policy is valid JSON with expected keys
    brave_policy = hsiq.succeed("jq -e . /etc/brave/policies/managed/default.json")
    for key, expected in [
        ("BraveRewardsDisabled", "true"),
        ("BraveWalletDisabled", "true"),
        ("BraveAIChatEnabled", "false"),
        ("BraveP3AEnabled", "false"),
        ("PasswordManagerEnabled", "false"),
        ("DnsOverHttpsMode", "off"),
        ("WebRtcIPHandling", "disable_non_proxied_udp"),
    ]:
        actual = hsiq.succeed(f"jq -r '.{key}' /etc/brave/policies/managed/default.json").strip()
        assert actual == expected, f"Expected Brave policy {key}={expected}, got {actual} ({brave_policy})"

    # 2. Kernel and network sysctl hardening
    for key, expected in [
        ("kernel.sysrq", "0"),
        ("kernel.kptr_restrict", "2"),
        ("kernel.dmesg_restrict", "1"),
        ("kernel.yama.ptrace_scope", "1"),
        ("kernel.unprivileged_bpf_disabled", "1"),
        ("net.core.bpf_jit_harden", "2"),
        ("fs.suid_dumpable", "0"),
        ("net.ipv4.tcp_syncookies", "1"),
        ("net.ipv4.conf.all.rp_filter", "2"),
    ]:
        actual = hsiq.succeed(f"sysctl -n {key}").strip()
        assert actual == expected, f"Expected sysctl {key}={expected}, got {actual}"

    # 3. sudo is restricted to @wheel (execWheelOnly)
    sudo_stat = hsiq.succeed("stat -c '%U:%G %a' /run/wrappers/bin/sudo").strip()
    assert sudo_stat == "root:wheel 4510", f"Unexpected sudo permissions: {sudo_stat}"

    # 4. USBGuard is active with block default, USB hub allow, YubiKey allow, and custom rule
    hsiq.wait_for_unit("usbguard.service")
    implicit_target = hsiq.succeed("usbguard get-parameter ImplicitPolicyTarget").strip()
    assert implicit_target == "block", f"Unexpected USBGuard ImplicitPolicyTarget: {implicit_target}"
    usbguard_rules = hsiq.succeed("usbguard list-rules")
    assert "09:00:*" in usbguard_rules, usbguard_rules
    assert "09:00:* 09:00:*" in usbguard_rules, usbguard_rules
    assert "1050:0407" in usbguard_rules, usbguard_rules
    assert "046d:c548" in usbguard_rules, usbguard_rules

    # 5. YubiKey PAM U2F wiring (sudo & polkit-1 enabled; login disabled for pam_kwallet5) + udev auto-lock
    assert "pam_u2f.so" in hsiq.succeed("cat /etc/pam.d/sudo")
    assert "pam_u2f.so" in hsiq.succeed("cat /etc/pam.d/polkit-1")
    assert "pam_u2f.so" not in hsiq.succeed("cat /etc/pam.d/login")
    udev_rules = hsiq.succeed("cat /etc/udev/rules.d/99-local.rules")
    assert "1050" in udev_rules and "loginctl lock-sessions" in udev_rules, udev_rules

    # 6. Core workstation services (earlyoom, pcscd, systemd-resolved, nftables)
    hsiq.wait_for_unit("earlyoom.service")
    hsiq.wait_for_unit("pcscd.socket")
    hsiq.wait_for_unit("systemd-resolved.service")
    resolved_conf = hsiq.succeed("cat /etc/systemd/resolved.conf")
    assert "DNSOverTLS=opportunistic" in resolved_conf, resolved_conf
    assert "MulticastDNS=false" in resolved_conf, resolved_conf
    hsiq.succeed("nft list table inet nixos-fw")

    # 7. Pinned nixpkgs flake registry (verified offline via /etc/nix/registry.json)
    registry_nixpkgs = hsiq.succeed("jq -e '.flakes[] | select(.from.id == \"nixpkgs\") | .to.path' /etc/nix/registry.json").strip()
    assert "/nix/store/" in registry_nixpkgs, registry_nixpkgs

    # 8. Syncthing (localhost-only GUI + ~/Sync/steamdeck dir + tailscale0-only firewall)
    hsiq.wait_for_unit("syncthing.service")
    hsiq.wait_for_open_port(8384)
    ss_out = hsiq.succeed("ss -tlnH 'sport = :8384'")
    assert "127.0.0.1:8384" in ss_out, ss_out
    assert "0.0.0.0:8384" not in ss_out, ss_out
    hsiq.succeed("test -d /home/hsiq/Sync/steamdeck")
    hsiq.succeed("test -d /home/hsiq/Sync/pixel")
    hsiq.succeed("test -d /home/hsiq/Sync/tablet")
    hsiq.succeed("test -d /home/hsiq/Sync/iptv")
    hsiq.succeed("test -d /home/hsiq/Sync/notes")

    nft_rules = hsiq.succeed("nft list table inet nixos-fw")
    ts_rules = "\n".join(line for line in nft_rules.splitlines() if 'iifname "tailscale0"' in line)
    assert "22000" in ts_rules, f"Expected Syncthing port 22000 on tailscale0:\n{nft_rules}"
    assert "24800" in ts_rules, f"Expected Deskflow port 24800 on tailscale0:\n{nft_rules}"
    assert "1714-1764" in ts_rules, f"Expected KDE Connect ports 1714-1764 on tailscale0:\n{nft_rules}"
    non_ts_rules = "\n".join(line for line in nft_rules.splitlines() if 'iifname "tailscale0"' not in line)
    assert "1714-1764" not in non_ts_rules, f"KDE Connect should be restricted to tailscale0:\n{nft_rules}"

    # 9. syshealth supports fleet flags (--vault, --deck, --phone, --tablet, --all)
    syshealth_help = hsiq.succeed("syshealth --help")
    for flag in ["--vault", "--deck", "--phone", "--tablet", "--all"]:
        assert flag in syshealth_help, f"Missing {flag} in syshealth --help:\n{syshealth_help}"

    # 10. PipeWire RNNoise virtual microphone & laptop battery conservation
    rnnoise_conf = hsiq.succeed("cat /etc/pipewire/pipewire.conf.d/99-input-denoising.conf")
    assert "librnnoise_ladspa.so" in rnnoise_conf, rnnoise_conf
    assert "Noise Canceling Microphone" in rnnoise_conf, rnnoise_conf
    assert "Long_Life" in udev_rules, udev_rules
    bat_help = hsiq.succeed("battery-mode --help")
    assert "conservation" in bat_help, bat_help

    # 11. GameMode & driverless SANE airscan scanning
    user_groups = hsiq.succeed("id -nG hsiq").split()
    for group in ["gamemode", "scanner", "lp"]:
        assert group in user_groups, f"Expected hsiq in group {group}, got {user_groups}"
    hsiq.succeed("command -v gamemoderun")
    hsiq.succeed("test -r /etc/sane-config/airscan.conf && grep -q airscan /etc/sane-config/dll.d/airscan")

    # 12. USBGuard desktop UX (usb CLI + usbguard-notifier user service) & declarative Syncthing lockdown
    usb_help = hsiq.succeed("usb --help")
    assert "blocked" in usb_help and "rule" in usb_help, usb_help
    hsiq.succeed("test -r /etc/systemd/user/usbguard-notifier.service")
    hsiq.wait_for_unit("syncthing-init.service")
    syncthing_cfg = hsiq.succeed("cat /home/hsiq/.config/syncthing/config.xml")
    assert "<relaysEnabled>false</relaysEnabled>" in syncthing_cfg, syncthing_cfg
    assert "<globalAnnounceEnabled>false</globalAnnounceEnabled>" in syncthing_cfg, syncthing_cfg
    assert "<localAnnounceEnabled>false</localAnnounceEnabled>" in syncthing_cfg, syncthing_cfg
    assert "<natEnabled>false</natEnabled>" in syncthing_cfg, syncthing_cfg
    assert "<urAccepted>-1</urAccepted>" in syncthing_cfg, syncthing_cfg
  '';
}
