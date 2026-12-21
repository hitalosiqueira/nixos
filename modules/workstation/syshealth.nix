{ pkgs, ... }:
let
  identity = import ../../lib/identity.nix;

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
      for arg in "$@"; do
        case "$arg" in
          --full) FULL=1 ;;
          --vault) VAULT=1 ;;
          --deck) DECK=1 ;;
          --phone) PHONE=1 ;;
          --all)
            FULL=1
            VAULT=1
            DECK=1
            PHONE=1
            ;;
          -h|--help)
            cat <<'EOF'
      Usage: syshealth [--full] [--vault] [--deck] [--phone] [--all]

      Read-only fleet & workstation health summary (kernel, Secure Boot, swap/zram,
      systemd units, backup timers, Syncthing freshness, Tailscale, and disk usage).

      Options:
        --full    Also check fwupdmgr updates and recent Restic snapshots (uses sudo)
        --vault   Also query vault server health over SSH
        --deck    Also query Steam Deck health over SSH via 'deck status'
        --phone   Also query Pixel phone health via 'phone status'
        --all     Enable --full, --vault, --deck, and --phone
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

      section "Timers (Backups & Maintenance)"
      systemctl list-timers --all --no-pager | grep -E 'NEXT|restic|workstation-backup|nix-gc|podman-prune|fstrim' || true
      for unit in restic-backups-workstation.service restic-workstation-verify.service workstation-backup-check.service; do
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
      NOTES_DIR="/home/${identity.username}/Sync/notes"
      if [ -d "$NOTES_DIR" ]; then
        NOTES_TOTAL="$(find "$NOTES_DIR" -name '*.md' ! -path '*/.obsidian/*' ! -path '*/.trash/*' 2>/dev/null | wc -l)"
        INBOX_COUNT="$(find "$NOTES_DIR/00-Inbox" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l)"
        PROJ_COUNT="$(find "$NOTES_DIR/10-Projects" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l)"
        printf 'Obsidian vault:     %s (%s notes, %s inbox, %s projects)\n' "$NOTES_DIR" "$NOTES_TOTAL" "$INBOX_COUNT" "$PROJ_COUNT"
      fi

      section "Disk Usage"
      df -h / /boot 2>/dev/null || df -h /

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
          /run/wrappers/bin/sudo /run/current-system/sw/bin/restic-workstation snapshots --latest 3 || true
        else
          echo "restic-workstation not configured on this host"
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
          for svc in vaultwarden caddy tailscaled syncthing postgresql ntfy-sh atuin miniflux linkding adguardhome bitron-gate smartd; do
            if systemctl cat "$svc.service" >/dev/null 2>&1; then
              printf "%-16s %s\n" "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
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
    '';
  };
in
{
  environment.systemPackages = [ syshealth ];
}
