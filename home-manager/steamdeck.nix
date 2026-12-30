{ pkgs, ... }:
let
  deckCli = pkgs.writeShellApplication {
    name = "deck";
    runtimeInputs = with pkgs; [
      avahi
      coreutils
      findutils
      fzf
      gawk
      gnugrep
      jq
      moonlight-qt
      openssh
      rsync
      sshfs
      syncthing
      util-linux
      wakeonlan
    ];
    text = ''
      set -euo pipefail

      DECK_SSH_HOST="''${DECK_SSH_HOST:-steamdeck}"
      DECK_LAN_HOST="''${DECK_LAN_HOST:-steamdeck.local}"
      DECK_MOUNT_DIR="''${DECK_MOUNT_DIR:-$HOME/Mounts/steamdeck}"
      DECK_MAC_FILE="''${DECK_MAC_FILE:-$HOME/.config/steamdeck/mac}"
      LOCAL_HOST="$(uname -n)"

      usage() {
        cat <<'EOF'
      Usage: deck <command> [options]

      Manage and interact with your Steam Deck from hsiq.

      Commands:
        stream [app] [--lan|--tailscale] [--gui] [--no-stop] [--no-gamemode]
                            Start Sunshine on Deck, launch Moonlight (auto LAN vs Tailscale,
                            under GameMode when available), and stop Sunshine on exit (default app: Desktop)
        sunshine <on|off|enable|disable|status>
                            Control Sunshine on Deck (enable for standalone Galaxy Tab S7+ streaming)
        second-screen <start|stop|toggle|status> [--res WxH] [--fps N] [--pos right|left|above|below]
                            Manage extended 2nd monitor on Deck Desktop Mode for Galaxy Tab S7+
        emu <status|mode <nas|travel>|pack [sys]|unpack [sys]|port <list|install|remove>|push|dualscreen>
                            Manage EmuDeck library: NAS vs travel mode, cherry-pick ROMs, or manage native ports
        status              Show Steam Deck health (OS, battery, storage, services, DNS, Flatpaks)
        sync-pair           Auto-pair Syncthing between hsiq and Steam Deck (Tailscale-only)
        harvest             Trigger immediate Ludusavi save + screenshot harvest on Deck
        mount [remote_path] Mount Deck filesystem via sshfs at ~/Mounts/steamdeck (default: /home/deck)
        umount              Unmount ~/Mounts/steamdeck
        push <src...> [dst] Copy files to Deck via rsync (default dst: ~/Downloads/)
        pull <src> [dst]    Copy files from Deck via rsync (default dst: .)
        mode <desktop|gaming>
                            Switch Steam Deck between Desktop Mode and Game Mode
        sleep               Suspend the Steam Deck
        reboot              Reboot the Steam Deck
        poweroff            Power off the Steam Deck
        wake [MAC]          Send Wake-on-LAN packet to docked Deck (or save/read ~/.config/steamdeck/mac)
        vpn <on|off|status> Toggle Tailscale exit-node routing through vault on the Deck
        -h, --help          Show this help message
      EOF
      }

      cmd_stream() {
        local app="Desktop"
        local force_mode=""
        local gui_only=0
        local auto_stop=1
        local use_gamemode=1

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --lan) force_mode="lan"; shift ;;
            --tailscale) force_mode="tailscale"; shift ;;
            --gui) gui_only=1; shift ;;
            --no-stop) auto_stop=0; shift ;;
            --no-gamemode) use_gamemode=0; shift ;;
            -h|--help)
              echo "Usage: deck stream [app] [--lan|--tailscale] [--gui] [--no-stop] [--no-gamemode]"
              return 0
              ;;
            -*)
              echo "Unknown option for stream: $1" >&2
              return 1
              ;;
            *)
              app="$1"
              shift
              ;;
          esac
        done

        local stream_host="$DECK_SSH_HOST"
        if [[ "$force_mode" == "lan" ]]; then
          stream_host="$DECK_LAN_HOST"
        elif [[ "$force_mode" != "tailscale" ]]; then
          local lan_ip=""
          lan_ip="$(avahi-resolve-host-name -4 "$DECK_LAN_HOST" 2>/dev/null | awk '{print $2}' || true)"
          if [[ -n "$lan_ip" ]] && timeout 1 bash -c "exec 3<>/dev/tcp/''${lan_ip}/22" 2>/dev/null; then
            stream_host="$DECK_LAN_HOST"
            echo "==> LAN detected ($DECK_LAN_HOST -> $lan_ip); using native 1500 MTU."
          else
            echo "==> LAN not detected; streaming over Tailscale ($DECK_SSH_HOST)."
          fi
        fi

        echo "==> Starting Sunshine on $DECK_SSH_HOST..."
        ssh "$DECK_SSH_HOST" 'systemctl --user start sunshine.service'

        cleanup_stream() {
          if [[ "$auto_stop" -eq 1 ]]; then
            echo "==> Stopping Sunshine on $DECK_SSH_HOST..."
            ssh "$DECK_SSH_HOST" 'systemctl --user stop sunshine.service' >/dev/null 2>&1 || true
          fi
        }
        trap cleanup_stream EXIT INT TERM

        # Wait up to 10s for Sunshine to listen on port 47989.
        local ready=0
        for _ in $(seq 1 20); do
          if ssh "$DECK_SSH_HOST" "ss -tlnH 'sport = :47989' | grep -q 47989" 2>/dev/null; then
            ready=1
            break
          fi
          sleep 0.5
        done
        if [[ "$ready" -eq 0 ]]; then
          echo "Warning: Sunshine did not report port 47989 ready within 10s; launching Moonlight anyway." >&2
        fi

        local -a moonlight_cmd=(moonlight)
        if [[ "$use_gamemode" -eq 1 ]] && command -v gamemoderun >/dev/null 2>&1; then
          moonlight_cmd=(gamemoderun moonlight)
        fi

        if [[ "$gui_only" -eq 1 ]]; then
          echo "==> Launching Moonlight GUI..."
          "''${moonlight_cmd[@]}"
        else
          echo "==> Launching Moonlight -> $stream_host ($app)..."
          "''${moonlight_cmd[@]}" stream "$stream_host" "$app"
        fi
      }

      cmd_status() {
        ssh "$DECK_SSH_HOST" 'bash -s' <<'REMOTE_EOF'
      set -euo pipefail

      echo "--- System ---"
      if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        printf 'OS:        %s %s (build %s)\n' "''${NAME:-SteamOS}" "''${VERSION_ID:-?}" "''${BUILD_ID:-?}"
      fi
      printf 'Kernel:    %s\n' "$(uname -r)"
      printf 'Uptime:    %s\n' "$(uptime -p 2>/dev/null || uptime)"
      if pgrep -x gamescope-session >/dev/null 2>&1 || pgrep -x gamescope >/dev/null 2>&1; then
        echo "Session:   Game Mode (gamescope)"
      elif pgrep -x plasmashell >/dev/null 2>&1; then
        echo "Session:   Desktop Mode (Plasma)"
      else
        echo "Session:   Headless / Unknown"
      fi

      echo ""
      echo "--- Battery ---"
      if [[ -d /sys/class/power_supply/BAT1 ]]; then
        cap="$(cat /sys/class/power_supply/BAT1/capacity 2>/dev/null || echo '?')"
        st="$(cat /sys/class/power_supply/BAT1/status 2>/dev/null || echo '?')"
        full="$(cat /sys/class/power_supply/BAT1/energy_full 2>/dev/null || echo 0)"
        design="$(cat /sys/class/power_supply/BAT1/energy_full_design 2>/dev/null || echo 0)"
        if [[ "$full" -gt 0 && "$design" -gt 0 ]]; then
          health=$(( full * 100 / design ))
          printf 'Charge:    %s%% (%s) | Health: %s%%\n' "$cap" "$st" "$health"
        else
          printf 'Charge:    %s%% (%s)\n' "$cap" "$st"
        fi
      else
        echo "Battery info unavailable"
      fi

      echo ""
      echo "--- Storage ---"
      df -h / /home /run/media/* 2>/dev/null | awk 'NR==1 || !seen[$1]++'

      echo ""
      echo "--- Services ---"
      for svc in tailscaled sshd systemd-resolved; do
        printf '%-22s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
      done
      for usvc in syncthing.service sunshine.service deck-harvest.timer; do
        printf '%-22s %s\n' "$usvc" "$(systemctl --user is-active "$usvc" 2>/dev/null || true)"
      done
      if systemctl --user cat deck-harvest.service >/dev/null 2>&1; then
        hres="$(systemctl --user show deck-harvest.service -p Result --value 2>/dev/null || true)"
        htime="$(systemctl --user show deck-harvest.service -p ExecMainExitTimestamp --value 2>/dev/null || true)"
        printf '%-22s last result: %s (%s)\n' "deck-harvest.service" "''${hres:-unknown}" "''${htime:-never}"
      fi

      echo ""
      echo "--- SteamOS Drift Check ---"
      resolv_target="$(readlink -f /etc/resolv.conf 2>/dev/null || true)"
      if [[ "$resolv_target" == "/run/systemd/resolve/stub-resolv.conf" ]]; then
        echo "MagicDNS resolv.conf:  OK"
      else
        echo "MagicDNS resolv.conf:  DRIFTED ($resolv_target) — re-run steamdeck-setup"
      fi
      if grep -Fq '/var/opt/tailscale/bin' /etc/security/pam_env.conf 2>/dev/null; then
        echo "Tailscale PAM PATH:    OK"
      else
        echo "Tailscale PAM PATH:    DRIFTED — re-run steamdeck-setup"
      fi

      echo ""
      echo "--- Tailscale ---"
      if command -v tailscale >/dev/null 2>&1; then
        tailscale status --self 2>/dev/null || tailscale status || true
      elif [[ -x /var/opt/tailscale/bin/tailscale ]]; then
        /var/opt/tailscale/bin/tailscale status --self 2>/dev/null || true
      else
        echo "tailscale binary not found"
      fi

      echo ""
      echo "--- Flatpak Updates (user) ---"
      updates="$(flatpak remote-ls --user --updates --columns=application,version 2>/dev/null || true)"
      if [[ -n "$updates" ]]; then
        printf '%s\n' "$updates"
      else
        echo "Up to date (0 pending)"
      fi
      REMOTE_EOF
      }

      cmd_sync_pair() {
        echo "==> Reading Syncthing Device IDs..."
        local local_id remote_id
        local_id="$(syncthing cli show system | jq -r '.myID')"
        remote_id="$(ssh "$DECK_SSH_HOST" '$HOME/.local/bin/syncthing cli show system' | jq -r '.myID')"

        if [[ -z "$local_id" || "$local_id" == "null" || -z "$remote_id" || "$remote_id" == "null" ]]; then
          echo "Error: failed to read Syncthing Device IDs (ensure Syncthing is running on both hosts)." >&2
          return 1
        fi

        echo "  $LOCAL_HOST ID:  $local_id"
        echo "  $DECK_SSH_HOST ID: $remote_id"

        echo "==> Configuring Syncthing on $LOCAL_HOST (Tailscale-only)..."
        syncthing cli config options global-ann-enabled set false >/dev/null
        syncthing cli config options relays-enabled set false >/dev/null
        syncthing cli config options natenabled set false >/dev/null
        if syncthing cli config devices list | grep -Fqx "$remote_id"; then
          if ! syncthing cli config devices "$remote_id" addresses list | grep -Fqx "tcp://''${DECK_SSH_HOST}:22000"; then
            syncthing cli config devices "$remote_id" addresses add "tcp://''${DECK_SSH_HOST}:22000" >/dev/null
          fi
          syncthing cli config devices "$remote_id" compression set metadata >/dev/null
        else
          syncthing cli config devices add \
            --device-id "$remote_id" \
            --name "$DECK_SSH_HOST" \
            --addresses "tcp://''${DECK_SSH_HOST}:22000" \
            --compression metadata >/dev/null
        fi

        local folder_id
        folder_id="$(syncthing cli config dump-json | jq -r --arg p "$HOME/Sync/steamdeck" \
          '.folders[] | select(.path == "~/Sync/steamdeck" or .path == $p or .id == "steamdeck") | .id' | head -n 1 || true)"
        if [[ -z "$folder_id" ]]; then
          folder_id="steamdeck"
          syncthing cli config folders add \
            --id "$folder_id" \
            --label "Steam Deck" \
            --path "$HOME/Sync/steamdeck" >/dev/null
        fi
        if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$remote_id"; then
          syncthing cli config folders "$folder_id" devices add --device-id "$remote_id" >/dev/null
        fi

        echo "==> Configuring Syncthing on $DECK_SSH_HOST (Tailscale-only, folder '$folder_id')..."
        # shellcheck disable=SC2029
        ssh "$DECK_SSH_HOST" "bash -s -- '$local_id' '$LOCAL_HOST' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      PEER_ID="$1"
      PEER_HOST="$2"
      FOLDER_ID="$3"
      ST="$HOME/.local/bin/syncthing"

      "$ST" cli config options global-ann-enabled set false >/dev/null
      "$ST" cli config options relays-enabled set false >/dev/null
      "$ST" cli config options natenabled set false >/dev/null
      if "$ST" cli config devices list | grep -Fqx "$PEER_ID"; then
        if ! "$ST" cli config devices "$PEER_ID" addresses list | grep -Fqx "tcp://''${PEER_HOST}:22000"; then
          "$ST" cli config devices "$PEER_ID" addresses add "tcp://''${PEER_HOST}:22000" >/dev/null
        fi
        "$ST" cli config devices "$PEER_ID" compression set metadata >/dev/null
      else
        "$ST" cli config devices add \
          --device-id "$PEER_ID" \
          --name "$PEER_HOST" \
          --addresses "tcp://''${PEER_HOST}:22000" \
          --compression metadata >/dev/null
      fi
      if ! "$ST" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        "$ST" cli config folders add \
          --id "$FOLDER_ID" \
          --label "Steam Deck" \
          --path "$HOME/Sync/steamdeck" >/dev/null
      fi
      if ! "$ST" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$PEER_ID"; then
        "$ST" cli config folders "$FOLDER_ID" devices add --device-id "$PEER_ID" >/dev/null
      fi
      REMOTE_EOF

        echo "==> Syncthing paired! Both hosts now sync ~/Sync/steamdeck (folder '$folder_id') over Tailscale-only TCP :22000."
      }

      cmd_harvest() {
        echo "==> Running deck-harvest.service on $DECK_SSH_HOST..."
        ssh "$DECK_SSH_HOST" 'systemctl --user start deck-harvest.service && journalctl --user -u deck-harvest.service -n 20 --no-pager'
      }

      cmd_mount() {
        local remote_path="''${1:-/home/deck}"
        mkdir -p "$DECK_MOUNT_DIR"
        if mountpoint -q "$DECK_MOUNT_DIR" 2>/dev/null; then
          echo "Already mounted at $DECK_MOUNT_DIR"
          return 0
        fi
        sshfs "''${DECK_SSH_HOST}:''${remote_path}" "$DECK_MOUNT_DIR" \
          -o reconnect,ServerAliveInterval=15,ServerAliveCountMax=3,follow_symlinks
        echo "Mounted ''${DECK_SSH_HOST}:''${remote_path} -> $DECK_MOUNT_DIR"
      }

      cmd_umount() {
        if ! mountpoint -q "$DECK_MOUNT_DIR" 2>/dev/null; then
          echo "Not mounted: $DECK_MOUNT_DIR"
          return 0
        fi
        if [[ -x /run/wrappers/bin/fusermount3 ]]; then
          /run/wrappers/bin/fusermount3 -u "$DECK_MOUNT_DIR"
        elif command -v fusermount3 >/dev/null 2>&1; then
          fusermount3 -u "$DECK_MOUNT_DIR"
        else
          umount "$DECK_MOUNT_DIR"
        fi
        echo "Unmounted $DECK_MOUNT_DIR"
      }

      cmd_push() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: deck push <src...> [remote_dir]" >&2
          return 1
        fi
        local dst="Downloads/"
        local args=("$@")
        if [[ $# -ge 2 ]]; then
          dst="''${args[$(( $# - 1 ))]}"
          unset 'args[$(( $# - 1 ))]'
        fi
        rsync -avh --progress --partial "''${args[@]}" "''${DECK_SSH_HOST}:''${dst}"
      }

      cmd_pull() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: deck pull <remote_path> [local_dir]" >&2
          return 1
        fi
        local src="$1"
        local dst="''${2:-.}"
        rsync -avh --progress --partial "''${DECK_SSH_HOST}:''${src}" "$dst"
      }

      cmd_mode() {
        case "''${1:-}" in
          desktop|plasma)
            echo "==> Switching $DECK_SSH_HOST to Desktop Mode..."
            ssh "$DECK_SSH_HOST" 'steamos-session-select plasma'
            ;;
          gaming|game|gamescope)
            echo "==> Switching $DECK_SSH_HOST to Game Mode..."
            ssh "$DECK_SSH_HOST" 'steamos-session-select gamescope'
            ;;
          *)
            echo "Usage: deck mode <desktop|gaming>" >&2
            return 1
            ;;
        esac
      }

      cmd_wake() {
        local mac="''${1:-}"
        if [[ -z "$mac" && -r "$DECK_MAC_FILE" ]]; then
          mac="$(tr -d '[:space:]' < "$DECK_MAC_FILE")"
        fi
        if [[ -z "$mac" ]]; then
          echo "Error: pass a MAC address (e.g. deck wake aa:bb:cc:dd:ee:ff) or save it in $DECK_MAC_FILE" >&2
          return 1
        fi
        wakeonlan "$mac"
      }

      cmd_sunshine() {
        case "''${1:-status}" in
          on|start)
            ssh "$DECK_SSH_HOST" 'systemctl --user start sunshine.service'
            echo "Sunshine started on $DECK_SSH_HOST."
            ;;
          off|stop)
            ssh "$DECK_SSH_HOST" 'systemctl --user stop sunshine.service'
            echo "Sunshine stopped on $DECK_SSH_HOST."
            ;;
          enable)
            ssh "$DECK_SSH_HOST" 'systemctl --user enable --now sunshine.service'
            echo "Sunshine enabled at boot on $DECK_SSH_HOST (ready for standalone tablet Moonlight)."
            ;;
          disable)
            ssh "$DECK_SSH_HOST" 'systemctl --user disable --now sunshine.service'
            echo "Sunshine disabled at boot and stopped on $DECK_SSH_HOST."
            ;;
          status)
            ssh "$DECK_SSH_HOST" 'printf "sunshine.service: %s (enabled: %s)\n" "$(systemctl --user is-active sunshine.service 2>/dev/null || true)" "$(systemctl --user is-enabled sunshine.service 2>/dev/null || true)"'
            ;;
          -h|--help)
            echo "Usage: deck sunshine <on|off|enable|disable|status>"
            ;;
          *)
            echo "Usage: deck sunshine <on|off|enable|disable|status>" >&2
            return 1
            ;;
        esac
      }

      cmd_second_screen() {
        local sub="''${1:-status}"
        if [[ "$sub" == "-h" || "$sub" == "--help" ]]; then
          echo "Usage: deck second-screen <start|stop|toggle|status> [--res 1920x1200] [--fps 60] [--pos right|left|above|below]"
          return 0
        fi
        # shellcheck disable=SC2029
        ssh "$DECK_SSH_HOST" "\$HOME/.local/bin/deck-second-screen $(printf '%q ' "$@")"
      }

      cmd_emu() {
        local sub="''${1:-status}"
        if [[ "$sub" == "-h" || "$sub" == "--help" ]]; then
          cat <<'EOF'
      Usage: deck emu <command>

      Commands:
        status                      Show EmuDeck ROM counts, BIOS count, free space, and emulators
        mode [nas|travel|status]    Switch ES-DE between vault NAS (default, ~/Mounts/retro/roms)
                                    and local Deck storage (travel/offline mode)
        pack [system]               Fuzzy-pick games from vault (/mnt/retro/roms) to copy to Deck for travel
                                    (Tab to multi-select; auto-includes multi-disc .m3u targets)
        unpack [system]             Fuzzy-pick local Deck ROMs to delete & free SD space (originals stay on vault)
        port <list|install|remove>  List, install (from vault SMB3), or remove native ports on Deck NVMe
        push <system> <files...>    Transfer owned ROM/disc dumps into EmuDeck roms/<system>/
                                    (systems: wii, wiiu, switch, nds, n3ds, gc, gba, gb, gbc,
                                     snes, nes, n64, psx, ps2, psp, dreamcast, megadrive, saturn, arcade)
        push-bios <files...>        Transfer firmware/keys/BIOS dumps into EmuDeck bios/
        dualscreen                  Show dual-screen emulator status & quick launch guide
      EOF
          return 0
        fi
        shift || true

        detect_remote_emu_root() {
          ssh "$DECK_SSH_HOST" 'bash -s' <<'EMU_ROOT_EOF'
          shopt -s nullglob
          for d in /run/media/deck/*/Emulation "$HOME/Emulation"; do
            if [[ -d "$d" ]]; then
              printf '%s\n' "$d"
              exit 0
            fi
          done
          exit 1
      EMU_ROOT_EOF
        }

        case "$sub" in
          status)
            ssh "$DECK_SSH_HOST" 'if [[ -x "$HOME/.local/bin/deck-emu-check" ]]; then "$HOME/.local/bin/deck-emu-check"; else echo "deck-emu-check not found; run: nix run ~/nixos#steamdeck-setup -- steamdeck" >&2; exit 1; fi'
            ;;
          mode)
            local target="''${1:-status}"
            case "$target" in
              nas|travel|local|status) ;;
              *)
                echo "Usage: deck emu mode [nas|travel|status]" >&2
                return 1
                ;;
            esac
            local root
            root="$(detect_remote_emu_root)" || {
              echo "Error: no Emulation/ folder found on $DECK_SSH_HOST." >&2
              return 1
            }
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "MODE=$(printf '%q' "$target") LOCAL_ROMS=$(printf '%q' "''${root}/roms") bash -s" <<'EMU_MODE_EOF'
      set -euo pipefail
      NAS_ROMS="/home/deck/Mounts/retro/roms"
      CFG=""
      for candidate in "$HOME/ES-DE/settings/es_settings.xml" "$HOME/.config/ES-DE/settings/es_settings.xml"; do
        if [[ -f "$candidate" ]]; then
          CFG="$candidate"
          break
        fi
      done
      if [[ -z "$CFG" ]]; then
        echo "Error: ES-DE es_settings.xml not found (launch ES-DE once first)." >&2
        exit 1
      fi
      current="$(grep -oE '<string name="ROMDirectory" value="[^"]*"' "$CFG" | sed -E 's/.*value="([^"]*)".*/\1/' || true)"
      if [[ "$MODE" == "status" ]]; then
        if [[ "$current" == "$NAS_ROMS" ]]; then
          echo "ES-DE Mode:   nas (vault SMB3 — all games over Wi-Fi)"
        else
          echo "ES-DE Mode:   travel (local Deck storage)"
        fi
        echo "ROMDirectory: ''${current:-<unset>}"
        echo "Config file:  $CFG"
        echo ""
        df -h "$LOCAL_ROMS" | awk 'NR==1 || NR==2 {print "Local disk:   " $0}'
        exit 0
      fi
      if [[ "$MODE" == "nas" ]]; then
        NEW_DIR="$NAS_ROMS"
        if command -v flatpak >/dev/null 2>&1; then
          flatpak override --user --filesystem=/home/deck/Mounts/retro:ro
        fi
        RA_CFG="$HOME/.var/app/org.libretro.RetroArch/config/retroarch/retroarch.cfg"
        if [[ -f "$RA_CFG" ]]; then
          mkdir -p "$HOME/.var/app/org.libretro.RetroArch/cache"
          sed -i -E "s|^cache_directory = \".*\"|cache_directory = \"$HOME/.var/app/org.libretro.RetroArch/cache\"|" "$RA_CFG"
        fi
      else
        NEW_DIR="$LOCAL_ROMS"
      fi
      if grep -q 'name="ROMDirectory"' "$CFG"; then
        sed -i -E "s|(<string name=\"ROMDirectory\" value=\")[^\"]*(\")|\1''${NEW_DIR}\2|" "$CFG"
      else
        sed -i -E "s|(</config>)|  <string name=\"ROMDirectory\" value=\"''${NEW_DIR}\" />\n\1|" "$CFG"
      fi
      echo "Updated ES-DE ROMDirectory -> $NEW_DIR ($MODE mode). Restart ES-DE if it is currently open."
      EMU_MODE_EOF
            ;;
          pack)
            local sys_filter="''${1:-}"
            local retro_roms="/mnt/retro/roms"
            if [[ ! -d "$retro_roms" ]]; then
              echo "Error: $retro_roms is not accessible on $LOCAL_HOST (check vault SMB3 mount)." >&2
              return 1
            fi
            local search_root="$retro_roms"
            if [[ -n "$sys_filter" ]]; then
              search_root="''${retro_roms}/''${sys_filter}"
              if [[ ! -d "$search_root" ]]; then
                echo "Error: system folder not found: $search_root" >&2
                return 1
              fi
            fi
            local root
            root="$(detect_remote_emu_root)" || {
              echo "Error: no Emulation/ folder found on $DECK_SSH_HOST." >&2
              return 1
            }
            local picks
            picks="$(
              find "$search_root" -mindepth 1 -maxdepth 2 -type f \
                ! -path "*/emulators/*" \
                ! -name "systeminfo.txt" \
                ! -name "metadata.txt" \
                -printf '%P\n' \
              | sort \
              | fzf --multi --prompt="Pack for Deck travel (Tab=select, Enter=copy) > " || true
            )"
            if [[ -z "$picks" ]]; then
              echo "No games selected."
              return 0
            fi
            while IFS= read -r rel; do
              [[ -z "$rel" ]] && continue
              local full_rel="$rel"
              if [[ -n "$sys_filter" ]]; then
                full_rel="''${sys_filter}/''${rel}"
              fi
              local sys="''${full_rel%%/*}"
              local src="''${retro_roms}/''${full_rel}"
              local dst="''${root}/roms/''${sys}/"
              local -a files_to_copy=("$src")
              if [[ "$src" == *.m3u ]]; then
                local src_dir
                src_dir="$(dirname "$src")"
                while IFS= read -r disc || [[ -n "$disc" ]]; do
                  disc="''${disc%$'\r'}"
                  [[ -z "$disc" || "$disc" == \#* ]] && continue
                  if [[ -f "''${src_dir}/''${disc}" ]]; then
                    files_to_copy+=("''${src_dir}/''${disc}")
                  fi
                done < "$src"
              fi
              echo "==> Packing ''${full_rel} (''${#files_to_copy[@]} file(s)) -> ''${DECK_SSH_HOST}:''${dst}"
              # shellcheck disable=SC2029
              ssh "$DECK_SSH_HOST" "mkdir -p $(printf '%q' "$dst")"
              rsync -avh --progress --partial "''${files_to_copy[@]}" "''${DECK_SSH_HOST}:''${dst}"
            done <<< "$picks"
            echo ""
            echo "Done! Switch ES-DE to your packed travel games before leaving with: deck emu mode travel"
            ;;
          unpack)
            local sys_filter="''${1:-}"
            local root
            root="$(detect_remote_emu_root)" || {
              echo "Error: no Emulation/ folder found on $DECK_SSH_HOST." >&2
              return 1
            }
            local remote_search="''${root}/roms"
            if [[ -n "$sys_filter" ]]; then
              remote_search="''${root}/roms/''${sys_filter}"
            fi
            local picks
            # shellcheck disable=SC2029
            picks="$(
              ssh "$DECK_SSH_HOST" "find $(printf '%q' "$remote_search") -mindepth 1 -maxdepth 2 -type f ! -name 'systeminfo.txt' ! -name 'metadata.txt' -printf '%P\n' 2>/dev/null | sort" \
              | fzf --multi --prompt="Delete local Deck copy (originals stay on vault) > " || true
            )"
            if [[ -z "$picks" ]]; then
              echo "No local games selected."
              return 0
            fi
            echo "Selected local Deck files to delete (originals remain on vault):"
            printf '  %s\n' "$picks"
            local ans=""
            read -r -p "Delete these local copies from Steam Deck? [y/N] " ans
            if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
              echo "Cancelled."
              return 0
            fi
            while IFS= read -r rel; do
              [[ -z "$rel" ]] && continue
              local target_file="''${remote_search}/''${rel}"
              # shellcheck disable=SC2029
              ssh "$DECK_SSH_HOST" "rm -f $(printf '%q' "$target_file")"
              echo "Removed: $target_file"
            done <<< "$picks"
            ;;
          port)
            local port_sub="''${1:-list}"
            case "$port_sub" in
              list|install|remove) ;;
              *)
                echo "Usage: deck emu port <list|install|remove>" >&2
                return 1
                ;;
            esac

            local inventory
            inventory="$(
              ssh "$DECK_SSH_HOST" 'bash -s' <<'PORT_INV_EOF'
      set -euo pipefail
      PORT_DIR="/home/deck/Mounts/retro/roms/linux"
      if [[ ! -d "$PORT_DIR" ]]; then
        echo "Error: $PORT_DIR not accessible on Steam Deck (check vault SMB3 mount)." >&2
        exit 1
      fi
      shopt -s nullglob
      for f in "$PORT_DIR"/*.tar; do
        name="$(basename "$f")"
        size="$(du -h "$f" | awk '{print $1}')"
        first="$(tar -tf "$f" 2>/dev/null | head -n 1 || true)"
        top="''${first%/}"
        [[ -z "$top" ]] && continue
        if [[ "$top" == .var/* || "$top" == .local/* || "$top" == .config/* ]]; then
          base="$HOME"
        else
          base="$HOME/Games"
        fi
        dest="''${base}/''${top}"
        if [[ -d "$dest" ]]; then
          state="installed"
        else
          state="vault"
        fi
        printf '%s\t%s\t%s\t%s\t%s\n' "$state" "$size" "$name" "$base" "$dest"
      done
      PORT_INV_EOF
            )"

            if [[ -z "$inventory" ]]; then
              echo "No native port .tar archives found in /home/deck/Mounts/retro/roms/linux/."
              return 0
            fi

            case "$port_sub" in
              list)
                printf '%-11s %-7s %-58s %s\n' "STATUS" "SIZE" "PORT ARCHIVE" "DECK PATH"
                printf '%-11s %-7s %-58s %s\n' "------" "----" "------------" "---------"
                while IFS=$'\t' read -r state size name _base dest; do
                  local label="[vault]"
                  [[ "$state" == "installed" ]] && label="[installed]"
                  printf '%-11s %-7s %-58s %s\n' "$label" "$size" "$name" "$dest"
                done <<< "$inventory"
                echo ""
                ssh "$DECK_SSH_HOST" 'df -h "$HOME" | awk "NR==1 || NR==2 {print \"Deck NVMe:  \" \$0}"'
                ;;
              install)
                local picks
                picks="$(
                  while IFS=$'\t' read -r state size name base dest; do
                    printf '[%-9s] %-6s  %s\t%s\t%s\t%s\n' "$state" "$size" "$name" "$name" "$base" "$dest"
                  done <<< "$inventory" \
                  | fzf --multi --with-nth=1 --delimiter=$'\t' --prompt="Install native port to Deck NVMe (Tab=select, Enter=extract) > " || true
                )"
                if [[ -z "$picks" ]]; then
                  echo "No native ports selected."
                  return 0
                fi
                while IFS=$'\t' read -r _display archive base dest; do
                  [[ -z "$archive" ]] && continue
                  echo "==> Installing $archive -> $dest (extracting directly from vault SMB3)..."
                  # shellcheck disable=SC2029
                  ssh "$DECK_SSH_HOST" "mkdir -p $(printf '%q' "$base") && tar -xf $(printf '%q' "/home/deck/Mounts/retro/roms/linux/''${archive}") -C $(printf '%q' "$base")"
                  echo "    Installed: $dest"
                done <<< "$picks"
                ;;
              remove)
                local installed_only
                installed_only="$(printf '%s\n' "$inventory" | awk -F'\t' '$1 == "installed"')"
                if [[ -z "$installed_only" ]]; then
                  echo "No native ports are currently installed locally on Steam Deck."
                  return 0
                fi
                local picks
                picks="$(
                  while IFS=$'\t' read -r _state size name _base dest; do
                    printf '%-6s  %s\t%s\n' "$size" "$name" "$dest"
                  done <<< "$installed_only" \
                  | fzf --multi --with-nth=1 --delimiter=$'\t' --prompt="Remove local native port (archive stays on vault) > " || true
                )"
                if [[ -z "$picks" ]]; then
                  echo "No native ports selected."
                  return 0
                fi
                echo "Selected local Deck directories to delete (archives remain on vault):"
                while IFS=$'\t' read -r _display dest; do
                  printf '  %s\n' "$dest"
                done <<< "$picks"
                local ans=""
                read -r -p "Delete these local native port installs from Steam Deck? [y/N] " ans
                if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
                  echo "Cancelled."
                  return 0
                fi
                while IFS=$'\t' read -r _display dest; do
                  [[ -z "$dest" || "$dest" == "/" || "$dest" == "/home/deck" || "$dest" == "/home/deck/Games" ]] && continue
                  # shellcheck disable=SC2029
                  ssh "$DECK_SSH_HOST" "rm -rf $(printf '%q' "$dest")"
                  echo "Removed: $dest"
                done <<< "$picks"
                ;;
            esac
            ;;
          push)
            if [[ $# -lt 2 ]]; then
              echo "Usage: deck emu push <system> <files...>" >&2
              return 1
            fi
            local sys="$1"
            shift
            case "$sys" in
              wii|wiiu|switch|nds|n3ds|gc|gba|gb|gbc|snes|nes|n64|psx|ps2|psp|dreamcast|megadrive|saturn|arcade) ;;
              *)
                echo "Error: unknown EmuDeck system '$sys' (run 'deck emu --help' for valid systems)." >&2
                return 1
                ;;
            esac
            local root
            root="$(detect_remote_emu_root)" || {
              echo "Error: no Emulation/ folder found on $DECK_SSH_HOST (install EmuDeck first)." >&2
              return 1
            }
            local dst="''${root}/roms/''${sys}/"
            echo "==> Pushing $# item(s) to ''${DECK_SSH_HOST}:''${dst}..."
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "mkdir -p $(printf '%q' "$dst")"
            rsync -avh --progress --partial "$@" "''${DECK_SSH_HOST}:''${dst}"
            ;;
          push-bios)
            if [[ $# -lt 1 ]]; then
              echo "Usage: deck emu push-bios <files...>" >&2
              return 1
            fi
            local root
            root="$(detect_remote_emu_root)" || {
              echo "Error: no Emulation/ folder found on $DECK_SSH_HOST (install EmuDeck first)." >&2
              return 1
            }
            local dst="''${root}/bios/"
            echo "==> Pushing $# BIOS/key file(s) to ''${DECK_SSH_HOST}:''${dst}..."
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "mkdir -p $(printf '%q' "$dst")"
            rsync -avh --progress --partial "$@" "''${DECK_SSH_HOST}:''${dst}"
            ;;
          dualscreen)
            ssh "$DECK_SSH_HOST" 'bash -s' <<'EMU_DS_EOF'
      if [[ -x "$HOME/.local/bin/deck-second-screen" ]]; then
        "$HOME/.local/bin/deck-second-screen" status
      fi
      echo ""
      if [[ -x "$HOME/.local/bin/deck-emu-check" ]]; then
        "$HOME/.local/bin/deck-emu-check"
      fi
      EMU_DS_EOF
            echo ""
            echo "Dual-screen Wii U / DS / 3DS quick flow:"
            echo "  1. Switch Deck to Desktop Mode:       deck mode desktop"
            echo "  2. Start extended 2nd screen:         deck second-screen start --res 1920x1200"
            echo "     (or launch 'Tablet Extended Monitor' / 'Cemu Dual Screen (Wii U)' in Moonlight on Galaxy Tab S7+)"
            echo "  3. In Cemu: Options -> Separate GamePad View -> drag GamePad window onto extended screen (S Pen touch works via Moonlight)."
            ;;
          *)
            echo "Unknown emu subcommand: $sub (use 'deck emu --help')" >&2
            return 1
            ;;
        esac
      }

      cmd_vpn() {
        case "''${1:-status}" in
          on)
            echo "==> Routing $DECK_SSH_HOST through Tailscale exit node 'vault'..."
            ssh "$DECK_SSH_HOST" 'tailscale set --exit-node=vault --exit-node-allow-lan-access=true'
            ;;
          off)
            echo "==> Disabling Tailscale exit node on $DECK_SSH_HOST..."
            ssh "$DECK_SSH_HOST" 'tailscale set --exit-node=""'
            ;;
          status)
            ssh "$DECK_SSH_HOST" 'tailscale status --json' \
              | jq -r 'if .ExitNodeStatus then "Exit node active: " + (.ExitNodeStatus.TailscaleIPs[0] // "yes") else "Exit node: off" end'
            ;;
          *)
            echo "Usage: deck vpn <on|off|status>" >&2
            return 1
            ;;
        esac
      }

      cmd="''${1:-}"
      if [[ -z "$cmd" || "$cmd" == "-h" || "$cmd" == "--help" ]]; then
        usage
        exit 0
      fi
      shift

      case "$cmd" in
        stream)        cmd_stream "$@" ;;
        sunshine)      cmd_sunshine "$@" ;;
        second-screen) cmd_second_screen "$@" ;;
        emu)           cmd_emu "$@" ;;
        status)        cmd_status "$@" ;;
        sync-pair) cmd_sync_pair "$@" ;;
        harvest)   cmd_harvest "$@" ;;
        mount)     cmd_mount "$@" ;;
        umount)    cmd_umount "$@" ;;
        push)      cmd_push "$@" ;;
        pull)      cmd_pull "$@" ;;
        mode)      cmd_mode "$@" ;;
        sleep)     ssh "$DECK_SSH_HOST" 'systemctl suspend' ;;
        reboot)    ssh "$DECK_SSH_HOST" 'systemctl reboot' ;;
        poweroff)  ssh "$DECK_SSH_HOST" 'systemctl poweroff' ;;
        wake)      cmd_wake "$@" ;;
        vpn)       cmd_vpn "$@" ;;
        *)
          echo "Unknown command: $cmd (use 'deck --help')" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  home.packages = with pkgs; [
    deckCli
    deskflow
    moonlight-qt
    rsync
    sshfs
    wakeonlan
  ];

  xdg.desktopEntries.steamdeck-stream = {
    name = "Stream Steam Deck";
    comment = "Start Sunshine on Steam Deck and stream via Moonlight";
    exec = "${deckCli}/bin/deck stream";
    icon = "moonlight";
    terminal = false;
    categories = [ "Game" ];
  };

  xdg.dataFile."zsh/site-functions/_deck".text = ''
    #compdef deck

    local -a commands
    commands=(
      'stream:Start Sunshine on Deck and launch Moonlight'
      'sunshine:Control Sunshine service on Steam Deck (on/off/enable/disable/status)'
      'second-screen:Toggle extended 2nd monitor on Deck Desktop Mode for Galaxy Tab S7+'
      'emu:Inspect EmuDeck library, push owned dumps/BIOS, or check dual-screen setup'
      'status:Show Steam Deck health and SteamOS drift check'
      'sync-pair:Auto-pair Syncthing between hsiq and Steam Deck'
      'harvest:Trigger immediate Ludusavi, EmuDeck, and screenshot harvest'
      'mount:Mount Steam Deck filesystem via sshfs'
      'umount:Unmount ~/Mounts/steamdeck'
      'push:Copy files to Steam Deck via rsync'
      'pull:Copy files from Steam Deck via rsync'
      'mode:Switch between Desktop Mode and Game Mode'
      'sleep:Suspend the Steam Deck'
      'reboot:Reboot the Steam Deck'
      'poweroff:Power off the Steam Deck'
      'wake:Send Wake-on-LAN magic packet to docked Deck'
      'vpn:Toggle Tailscale exit-node routing through vault'
    )

    if (( CURRENT == 2 )); then
      _describe 'deck command' commands
      return
    fi

    case "$words[2]" in
      stream)
        _arguments \
          '--lan[Force LAN streaming via steamdeck.local]' \
          '--tailscale[Force streaming over Tailscale]' \
          '--gui[Open Moonlight GUI instead of direct stream]' \
          '--no-stop[Keep Sunshine running after Moonlight exits]' \
          '--no-gamemode[Launch Moonlight without GameMode]'
        ;;
      sunshine)
        local -a actions
        actions=(
          'on:Start Sunshine now'
          'off:Stop Sunshine now'
          'enable:Enable Sunshine at boot for standalone tablet streaming'
          'disable:Disable Sunshine at boot and stop it'
          'status:Show Sunshine active/enabled state'
        )
        _describe 'sunshine action' actions
        ;;
      second-screen)
        local -a actions
        actions=(
          'start:Start extended second monitor for Galaxy Tab S7+'
          'stop:Stop extended second monitor and restore Sunshine'
          'toggle:Toggle extended second monitor'
          'status:Show display session, outputs, and Sunshine status'
        )
        if (( CURRENT == 3 )); then
          _describe 'second-screen action' actions
        else
          _arguments \
            '--res=[Target resolution]:res:(1920x1200 1280x800 2560x1600 1920x1080)' \
            '--fps=[Refresh rate]:fps:(60 90 120)' \
            '--pos=[Relative position]:pos:(right left above below)'
        fi
        ;;
      emu)
        local -a actions
        actions=(
          'status:Show EmuDeck ROM counts, BIOS count, and installed emulators'
          'mode:Switch ES-DE between vault NAS (nas) and local Deck travel storage (travel)'
          'pack:Fuzzy-pick games from vault (/mnt/retro/roms) to copy to Deck for travel'
          'unpack:Fuzzy-pick local Deck ROMs to delete and reclaim SD space'
          'port:List, install (from vault SMB3), or remove native ports on Deck NVMe'
          'push:Transfer owned ROM/disc dumps into EmuDeck roms/<system>/'
          'push-bios:Transfer BIOS/firmware/key files into EmuDeck bios/'
          'dualscreen:Check dual-screen display & emulator readiness'
        )
        if (( CURRENT == 3 )); then
          _describe 'emu action' actions
        elif [[ "$words[3]" == "mode" && CURRENT == 4 ]]; then
          local -a modes
          modes=('nas:Use vault SMB3 library (~/Mounts/retro/roms)' 'travel:Use local Deck Emulation/roms' 'status:Show current ES-DE ROM mode')
          _describe 'emu mode' modes
        elif [[ "$words[3]" == "port" && CURRENT == 4 ]]; then
          local -a port_actions
          port_actions=('list:List all 19 native ports with install status and sizes' 'install:Fuzzy-pick native ports to extract from vault onto Deck NVMe' 'remove:Fuzzy-pick installed native ports to remove from Deck NVMe')
          _describe 'emu port action' port_actions
        elif [[ ( "$words[3]" == "push" || "$words[3]" == "pack" || "$words[3]" == "unpack" ) && CURRENT == 4 ]]; then
          local -a systems
          systems=(wii wiiu switch nds n3ds gc gba gb gbc snes nes n64 psx ps2 psp dreamcast megadrive saturn arcade)
          _describe 'EmuDeck system' systems
        else
          _files
        fi
        ;;
      mode)
        local -a modes
        modes=('desktop:Switch to KDE Desktop Mode' 'gaming:Switch to Gamescope Game Mode')
        _describe 'session mode' modes
        ;;
      vpn)
        local -a actions
        actions=('on:Route Deck through vault exit node' 'off:Disable exit node' 'status:Show exit node status')
        _describe 'vpn action' actions
        ;;
      push)
        _files
        ;;
    esac
  '';
}
