{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../../lib/identity.nix;
  metricsCfg = config.workstation.metricsAgent;
  metricsAgentReady =
    metricsCfg.enable && (metricsCfg.publicKey != "" || metricsCfg.environmentFile != null);

  syshealth = pkgs.writeShellApplication {
    name = "syshealth";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnugrep
      openssh
      procps
      systemd
      util-linux
    ];
    text = ''
      FULL=0
      VAULT=0
      DECK=0
      PHONE=0
      TABLET=0
      for arg in "$@"; do
        case "$arg" in
          --full) FULL=1 ;;
          --vault) VAULT=1 ;;
          --deck) DECK=1 ;;
          --phone) PHONE=1 ;;
          --tablet) TABLET=1 ;;
          --all)
            FULL=1
            VAULT=1
            DECK=1
            PHONE=1
            TABLET=1
            ;;
          -h|--help)
            cat <<'EOF'
      Usage: syshealth [--full] [--vault] [--deck] [--phone] [--tablet] [--all]

      Read-only fleet & workstation health summary (kernel, Secure Boot, swap/zram,
      systemd units, backup timers, Syncthing freshness, Tailscale, and disk usage).

      Options:
        --full    Also check fwupdmgr updates and recent Restic snapshots (uses sudo)
        --vault   Also query vault server health over SSH
        --deck    Also query Steam Deck health over SSH via 'deck status'
        --phone   Also query Pixel phone health via 'phone status'
        --tablet  Also query Galaxy Tab S7+ health via 'tablet status'
        --all     Enable --full, --vault, --deck, --phone, and --tablet
      EOF
            exit 0
            ;;
          *)
            echo "Unknown option: $arg (use --help)" >&2
            exit 1
            ;;
        esac
      done

      section() {
        printf '\n=== %s ===\n' "$1"
      }

      section "Host & Kernel"
      printf 'Host:    %s\n' "$(uname -n)"
      BOOTED_KERNEL="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
      CURRENT_KERNEL="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
      printf 'Booted:  %s\n' "$(uname -r)"
      if [ -n "$BOOTED_KERNEL" ] && [ -n "$CURRENT_KERNEL" ] && [ "$BOOTED_KERNEL" != "$CURRENT_KERNEL" ]; then
        printf 'Status:  WARNING - kernel updated; reboot required\n'
      else
        printf 'Status:  OK (up to date)\n'
      fi

      section "Secure Boot & TPM2"
      BOOTCTL_OUT="$(bootctl status 2>/dev/null || true)"
      if ! printf '%s\n' "$BOOTCTL_OUT" | grep -E 'Secure Boot:|TPM2 Support:|Measured UKI:|Measured OS:'; then
        echo "bootctl status unavailable"
      fi

      section "Memory & Swap"
      free -h
      echo ""
      swapon --show
      if swapon --show=NAME --noheadings | grep -qv '^/dev/zram'; then
        printf 'WARNING: Non-zram disk swap is active!\n'
      fi
      zramctl 2>/dev/null || true

      section "Failed Systemd Units"
      systemctl --failed --no-pager --no-legend || true
      FAILED_COUNT="$(systemctl --failed --no-legend | wc -l)"
      if [ "$FAILED_COUNT" -eq 0 ]; then
        echo "OK (0 failed units)"
      fi

      section "Core Services"
      for svc in tailscaled usbguard boltd earlyoom smartd pcscd fwupd systemd-resolved syncthing; do
        printf '%-20s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
      done
      if systemctl cat beszel-agent.service >/dev/null 2>&1; then
        printf '%-20s %s\n' "beszel-agent" "$(systemctl is-active beszel-agent 2>/dev/null || true)"
      fi

      section "Timers (Backups & Maintenance)"
      systemctl list-timers --all --no-pager | grep -E 'NEXT|restic|workstation-backup|nix-gc|nh-clean|podman-prune|fstrim' || true
      USER_TIMERS="$(systemctl --user list-timers --all --no-pager 2>/dev/null | grep -E 'podman-prune' || true)"
      if [ -n "$USER_TIMERS" ]; then
        printf 'User timers:\n%s\n' "$USER_TIMERS"
      fi
      for unit in restic-backups-workstation.service restic-backups-workstation-extreme-pro.service restic-workstation-verify.service workstation-backup-check.service; do
        if systemctl cat "$unit" >/dev/null 2>&1; then
          RESULT="$(systemctl show "$unit" -p Result --value 2>/dev/null || true)"
          printf '%-36s last result: %s\n' "$unit" "$RESULT"
        fi
      done

      section "Syncthing & Harvest Freshness"
      NOW_EPOCH="$(date +%s)"
      DECK_STAMP="/home/${identity.username}/Sync/steamdeck/.last-harvest"
      if [ -f "$DECK_STAMP" ]; then
        STAMP_EPOCH="$(stat -c %Y "$DECK_STAMP" 2>/dev/null || echo 0)"
        AGE_H=$(( (NOW_EPOCH - STAMP_EPOCH) / 3600 ))
        printf 'Steam Deck harvest: %dh ago (%s)\n' "$AGE_H" "$(date -d "@$STAMP_EPOCH" '+%Y-%m-%d %H:%M')"
      else
        echo "Steam Deck harvest: stamp not found ($DECK_STAMP)"
      fi
      PIXEL_DIR="/home/${identity.username}/Sync/pixel"
      if [ -d "$PIXEL_DIR" ]; then
        PIXEL_COUNT="$(find "$PIXEL_DIR" -mindepth 1 -maxdepth 2 2>/dev/null | wc -l)"
        printf 'Pixel sync dir:     %s (%s entries)\n' "$PIXEL_DIR" "$PIXEL_COUNT"
      fi
      TABLET_DIR="/home/${identity.username}/Sync/tablet"
      if [ -d "$TABLET_DIR" ]; then
        TABLET_COUNT="$(find "$TABLET_DIR" -mindepth 1 -maxdepth 2 2>/dev/null | wc -l)"
        printf 'Tablet sync dir:    %s (%s entries)\n' "$TABLET_DIR" "$TABLET_COUNT"
      fi
      IPTV_DIR="/home/${identity.username}/Sync/iptv"
      if [ -d "$IPTV_DIR" ]; then
        IPTV_COUNT="$(find "$IPTV_DIR" -maxdepth 2 \( -name '*.m3u' -o -name '*.m3u8' \) 2>/dev/null | wc -l)"
        printf 'IPTV playlists:     %s (%s playlists)\n' "$IPTV_DIR" "$IPTV_COUNT"
      fi
      NOTES_DIR="/home/${identity.username}/Sync/notes"
      if [ -d "$NOTES_DIR" ]; then
        NOTES_TOTAL="$(find "$NOTES_DIR" -name '*.md' ! -path '*/.obsidian/*' ! -path '*/.trash/*' 2>/dev/null | wc -l)"
        INBOX_COUNT="$(find "$NOTES_DIR/00-Inbox" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l)"
        PROJ_COUNT="$(find "$NOTES_DIR/10-Projects" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l)"
        printf 'Obsidian vault:     %s (%s notes, %s inbox, %s projects)\n' "$NOTES_DIR" "$NOTES_TOTAL" "$INBOX_COUNT" "$PROJ_COUNT"
      fi

      section "Disk Usage"
      df -h / /boot 2>/dev/null || df -h /
      GEN_COUNT="$(find /nix/var/nix/profiles -maxdepth 1 -name 'system-*-link' 2>/dev/null | wc -l)"
      printf 'System generations: %s\n' "$GEN_COUNT"
      journalctl --disk-usage 2>/dev/null || true

      if [ -d /sys/class/power_supply/BAT0 ]; then
        section "Battery"
        BAT_CAP="$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo '?')"
        BAT_STAT="$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo '?')"
        printf 'Charge:  %s%% (%s)\n' "$BAT_CAP" "$BAT_STAT"
        if [ -r /sys/class/power_supply/BAT0/charge_types ]; then
          printf 'Mode:    %s\n' "$(cat /sys/class/power_supply/BAT0/charge_types)"
        fi
      fi

      section "Tailscale"
      if command -v tailscale >/dev/null 2>&1; then
        tailscale status 2>&1 || true
      else
        echo "tailscale not installed"
      fi

      if [ "$FULL" -eq 1 ]; then
        section "Firmware Updates (fwupdmgr)"
        if command -v fwupdmgr >/dev/null 2>&1; then
          fwupdmgr get-updates 2>&1 || true
        else
          echo "fwupdmgr not installed"
        fi

        section "Recent Workstation Restic Snapshots (sudo)"
        if [ -x /run/current-system/sw/bin/restic-workstation ]; then
          /run/wrappers/bin/sudo /run/current-system/sw/bin/restic-workstation snapshots --latest 3 --group-by host || true
        else
          echo "restic-workstation not configured on this host"
        fi
        if [ -x /run/current-system/sw/bin/restic-workstation-extreme-pro ]; then
          echo ""
          echo "--- Extreme Pro Secondary Snapshots ---"
          /run/wrappers/bin/sudo /run/current-system/sw/bin/restic-workstation-extreme-pro snapshots --latest 3 --group-by host || true
        fi
      fi
      if [ "$VAULT" -eq 1 ]; then
        section "Vault Server (SSH)"
        ssh -o ConnectTimeout=5 -o BatchMode=yes vault '
          echo "Uptime:  $(uptime -p)"
          BK="$(readlink -f /run/booted-system/kernel 2>/dev/null || true)"
          CK="$(readlink -f /run/current-system/kernel 2>/dev/null || true)"
          if [ -n "$BK" ] && [ -n "$CK" ] && [ "$BK" != "$CK" ]; then
            echo "Kernel:  WARNING - reboot required"
          else
            echo "Kernel:  OK ($(uname -r))"
          fi
          echo "Disk /:  $(df -h / --output=used,size,pcent | tail -n 1 | tr -s " ")"
          if [ -d /srv/media ]; then
            echo "Media:   $(du -sh /srv/media 2>/dev/null | awk "{print \$1}") (/srv/media)"
          fi
          ls /mnt/extreme-pro >/dev/null 2>&1 || true
          if mountpoint -q /mnt/extreme-pro 2>/dev/null; then
            echo "ExtPro:  mounted ($(df -h /mnt/extreme-pro --output=used,size,pcent | tail -n 1 | tr -s " "))"
          else
            echo "ExtPro:  not mounted"
          fi
          for svc in vaultwarden caddy tailscaled syncthing postgresql ntfy-sh atuin miniflux linkding adguardhome bitron-gate jellyfin seerr sonarr radarr bazarr prowlarr qbittorrent vpn-netns-wg-torrent glance beszel-hub beszel-agent restic-rest-server smartd; do
            if systemctl cat "$svc.service" >/dev/null 2>&1; then
              printf "%-22s %s\n" "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
            fi
          done
        ' || echo "Unable to reach vault over SSH"
      fi
      if [ "$DECK" -eq 1 ]; then
        section "Steam Deck"
        if command -v deck >/dev/null 2>&1; then
          deck status || true
        else
          echo "deck CLI not found on PATH"
        fi
      fi
      if [ "$PHONE" -eq 1 ]; then
        section "Pixel Phone"
        if command -v phone >/dev/null 2>&1; then
          phone status || true
        else
          echo "phone CLI not found on PATH"
        fi
      fi
      if [ "$TABLET" -eq 1 ]; then
        section "Galaxy Tab S7+"
        if command -v tablet >/dev/null 2>&1; then
          tablet status || true
        else
          echo "tablet CLI not found on PATH"
        fi
      fi
    '';
  };
in
{
  options.workstation.metricsAgent = {
    enable = lib.mkEnableOption "Beszel live metrics agent listening on tailscale0 only";

    port = lib.mkOption {
      type = lib.types.port;
      default = 45876;
      description = "TCP port on which Beszel Agent listens (allowed on tailscale0 only).";
    };

    smartmon = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable NVMe/SATA S.M.A.R.T. health telemetry in Beszel Agent.";
    };

    publicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Public SSH key displayed by Beszel Hub during first-run setup (agent activates once set).";
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional environment file containing KEY=... for Beszel Agent.";
    };
  };

  config = {
    environment.systemPackages = [ syshealth ];

    services.beszel.agent = lib.mkIf metricsAgentReady (
      {
        enable = true;
        openFirewall = false;
        smartmon.enable = metricsCfg.smartmon;
        environment = {
          LISTEN = toString metricsCfg.port;
        }
        // lib.optionalAttrs (metricsCfg.publicKey != "") {
          KEY = metricsCfg.publicKey;
        };
      }
      // lib.optionalAttrs (metricsCfg.environmentFile != null) {
        inherit (metricsCfg) environmentFile;
      }
    );

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts =
      lib.optional metricsAgentReady metricsCfg.port;
  };
}
