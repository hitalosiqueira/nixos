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
      VAULT_SSH_HOST="''${VAULT_SSH_HOST:-vault}"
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
        emu <status|mode <hybrid|nas|travel>|pin [sys] [--nvme|--sd]|unpin [sys]|list [sys]|sync|port|push|dualscreen>
                            Manage EmuDeck hybrid library (NVMe > SD > Vault NAS), pin/unpin ROMs, or manage native ports
        status              Show Steam Deck health (OS, battery, storage, services, DNS, Flatpaks)
        sync-pair [--no-vault|--vault-only]
                            Auto-pair Syncthing between Steam Deck, hsiq, and vault (Tailscale-only)
        harvest             Trigger immediate Ludusavi save + screenshot harvest on Deck
        clean [--dry-run]   Find and interactively remove orphaned Steam compatdata & shadercache
        update [args...]    Run steamdeck-setup --upgrade against Deck and check drift/status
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
        ssh "$DECK_SSH_HOST" 'sudo -n systemctl start sunshine-deck.service'

        cleanup_stream() {
          if [[ "$auto_stop" -eq 1 ]]; then
            echo "==> Stopping Sunshine on $DECK_SSH_HOST..."
            ssh "$DECK_SSH_HOST" 'sudo -n systemctl stop sunshine-deck.service' >/dev/null 2>&1 || true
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
      for svc in tailscaled sshd systemd-resolved sunshine-deck.service home-deck-Mounts-retro.automount; do
        printf '%-34s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
      done
      for usvc in syncthing.service beszel-agent.service deck-harvest.timer deck-emu-sync.timer; do
        printf '%-34s %s\n' "$usvc" "$(systemctl --user is-active "$usvc" 2>/dev/null || true)"
      done
      if systemctl --user cat deck-harvest.service >/dev/null 2>&1; then
        hres="$(systemctl --user show deck-harvest.service -p Result --value 2>/dev/null || true)"
        htime="$(systemctl --user show deck-harvest.service -p ExecMainExitTimestamp --value 2>/dev/null || true)"
        printf '%-34s last result: %s (%s)\n' "deck-harvest.service" "''${hres:-unknown}" "''${htime:-never}"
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
      sunshine_bin="$HOME/.local/opt/sunshine/usr/bin/sunshine"
      if [[ -f "$HOME/.local/opt/sunshine/usr/bin/.rpath-patched" ]] && getcap "$sunshine_bin" 2>/dev/null | grep -Fq 'cap_sys_admin'; then
        echo "Sunshine KMS setcap:   OK"
      else
        echo "Sunshine KMS setcap:   DRIFTED — re-run steamdeck-setup"
      fi
      if [[ -e /etc/sudoers.d/90-sunshine-deck ]]; then
        echo "Sunshine sudoers:      OK"
      else
        echo "Sunshine sudoers:      MISSING — re-run steamdeck-setup"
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
        local pair_local=1
        local pair_vault=1
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --no-vault) pair_vault=0; shift ;;
            --vault-only) pair_local=0; pair_vault=1; shift ;;
            -h|--help)
              echo "Usage: deck sync-pair [--no-vault|--vault-only]"
              echo "Auto-pair ~/Sync/steamdeck (folder 'steamdeck') over Tailscale-only TCP :22000"
              echo "between Steam Deck, $LOCAL_HOST, and $VAULT_SSH_HOST (when reachable)."
              return 0
              ;;
            *)
              echo "Unknown option for sync-pair: $1" >&2
              return 1
              ;;
          esac
        done

        echo "==> Reading Syncthing Device IDs..."
        local local_id="" remote_id="" vault_id=""
        remote_id="$(ssh "$DECK_SSH_HOST" '$HOME/.local/bin/syncthing cli show system' | jq -r '.myID')"
        if [[ -z "$remote_id" || "$remote_id" == "null" ]]; then
          echo "Error: failed to read Steam Deck Syncthing Device ID (ensure syncthing.service is running)." >&2
          return 1
        fi
        echo "  $DECK_SSH_HOST ID: $remote_id"

        local folder_id="steamdeck"
        if [[ "$pair_local" -eq 1 ]]; then
          local_id="$(syncthing cli show system | jq -r '.myID')"
          if [[ -z "$local_id" || "$local_id" == "null" ]]; then
            echo "Error: failed to read local Syncthing Device ID (ensure Syncthing is running on $LOCAL_HOST)." >&2
            return 1
          fi
          echo "  $LOCAL_HOST ID:  $local_id"
          folder_id="$(syncthing cli config dump-json | jq -r --arg p "$HOME/Sync/steamdeck" \
            '.folders[] | select(.path == "~/Sync/steamdeck" or .path == $p or .id == "steamdeck") | .id' | head -n 1 || true)"
          folder_id="''${folder_id:-steamdeck}"
        fi

        if [[ "$pair_vault" -eq 1 ]]; then
          if ssh -o BatchMode=yes -o ConnectTimeout=3 "$VAULT_SSH_HOST" true 2>/dev/null; then
            vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' 2>/dev/null | jq -r '.myID' || true)"
            if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
              echo "  $VAULT_SSH_HOST ID:      $vault_id"
            else
              echo "Warning: $VAULT_SSH_HOST Syncthing unavailable; skipping vault pairing." >&2
              vault_id=""
            fi
          else
            if [[ "$pair_local" -eq 0 ]]; then
              echo "Error: $VAULT_SSH_HOST is unreachable over SSH." >&2
              return 1
            fi
            echo "Warning: $VAULT_SSH_HOST unreachable; pairing $LOCAL_HOST <-> $DECK_SSH_HOST only." >&2
          fi
        fi

        if [[ "$pair_local" -eq 1 ]]; then
          echo "==> Configuring Syncthing on $LOCAL_HOST (Tailscale-only, folder '$folder_id')..."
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
          if ! syncthing cli config folders list | grep -Fqx "$folder_id"; then
            syncthing cli config folders add \
              --id "$folder_id" \
              --label "Steam Deck" \
              --path "$HOME/Sync/steamdeck" >/dev/null
          fi
          if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$remote_id"; then
            syncthing cli config folders "$folder_id" devices add --device-id "$remote_id" >/dev/null
          fi
          if [[ -n "$vault_id" ]]; then
            if ! syncthing cli config devices list | grep -Fqx "$vault_id"; then
              syncthing cli config devices add \
                --device-id "$vault_id" \
                --name "$VAULT_SSH_HOST" \
                --addresses "tcp://''${VAULT_SSH_HOST}:22000" \
                --compression metadata >/dev/null
            fi
            if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$vault_id"; then
              syncthing cli config folders "$folder_id" devices add --device-id "$vault_id" >/dev/null
            fi
          fi
        fi

        if [[ -n "$vault_id" ]]; then
          echo "==> Configuring Syncthing on $VAULT_SSH_HOST (Tailscale-only, folder '$folder_id' -> /var/lib/syncthing/steamdeck)..."
          # shellcheck disable=SC2029
          ssh "$VAULT_SSH_HOST" "sudo -u syncthing bash -s -- '$remote_id' '$DECK_SSH_HOST' '$local_id' '$LOCAL_HOST' '$folder_id'" <<'VAULT_EOF'
      set -euo pipefail
      DECK_ID="$1"; DECK_NAME="$2"
      LOC_ID="$3"; LOC_NAME="$4"
      FOLDER_ID="$5"
      ST_ARGS=(--home /var/lib/syncthing/.config/syncthing)

      syncthing "''${ST_ARGS[@]}" cli config options global-ann-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options relays-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options natenabled set false >/dev/null

      add_dev() {
        local id="$1" nm="$2" addr="tcp://''${2}:22000"
        [[ -n "$id" ]] || return 0
        if syncthing "''${ST_ARGS[@]}" cli config devices list | grep -Fqx "$id"; then
          if ! syncthing "''${ST_ARGS[@]}" cli config devices "$id" addresses list | grep -Fqx "$addr"; then
            syncthing "''${ST_ARGS[@]}" cli config devices "$id" addresses add "$addr" >/dev/null
          fi
          syncthing "''${ST_ARGS[@]}" cli config devices "$id" compression set metadata >/dev/null
        else
          syncthing "''${ST_ARGS[@]}" cli config devices add \
            --device-id "$id" --name "$nm" --addresses "$addr" --compression metadata >/dev/null
        fi
      }

      add_dev "$DECK_ID" "$DECK_NAME"
      add_dev "$LOC_ID" "$LOC_NAME"

      if ! syncthing "''${ST_ARGS[@]}" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders add \
          --id "$FOLDER_ID" --label "Steam Deck" --path "/var/lib/syncthing/steamdeck" >/dev/null
      fi
      if ! syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$DECK_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices add --device-id "$DECK_ID" >/dev/null
      fi
      if [[ -n "$LOC_ID" ]] && ! syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$LOC_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices add --device-id "$LOC_ID" >/dev/null
      fi
      VAULT_EOF
        fi

        echo "==> Configuring Syncthing on $DECK_SSH_HOST (Tailscale-only, folder '$folder_id')..."
        # shellcheck disable=SC2029
        ssh "$DECK_SSH_HOST" "bash -s -- '$local_id' '$LOCAL_HOST' '$vault_id' '$VAULT_SSH_HOST' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      LOC_ID="$1"; LOC_HOST="$2"
      VLT_ID="$3"; VLT_HOST="$4"
      FOLDER_ID="$5"
      ST="$HOME/.local/bin/syncthing"

      "$ST" cli config options global-ann-enabled set false >/dev/null
      "$ST" cli config options relays-enabled set false >/dev/null
      "$ST" cli config options natenabled set false >/dev/null

      add_peer() {
        local id="$1" host="$2"
        [[ -n "$id" ]] || return 0
        if "$ST" cli config devices list | grep -Fqx "$id"; then
          if ! "$ST" cli config devices "$id" addresses list | grep -Fqx "tcp://''${host}:22000"; then
            "$ST" cli config devices "$id" addresses add "tcp://''${host}:22000" >/dev/null
          fi
          "$ST" cli config devices "$id" compression set metadata >/dev/null
        else
          "$ST" cli config devices add \
            --device-id "$id" \
            --name "$host" \
            --addresses "tcp://''${host}:22000" \
            --compression metadata >/dev/null
        fi
      }

      add_peer "$LOC_ID" "$LOC_HOST"
      add_peer "$VLT_ID" "$VLT_HOST"

      if ! "$ST" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        "$ST" cli config folders add \
          --id "$FOLDER_ID" \
          --label "Steam Deck" \
          --path "$HOME/Sync/steamdeck" >/dev/null
      fi
      if [[ -n "$LOC_ID" ]] && ! "$ST" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$LOC_ID"; then
        "$ST" cli config folders "$FOLDER_ID" devices add --device-id "$LOC_ID" >/dev/null
      fi
      if [[ -n "$VLT_ID" ]] && ! "$ST" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$VLT_ID"; then
        "$ST" cli config folders "$FOLDER_ID" devices add --device-id "$VLT_ID" >/dev/null
      fi
      REMOTE_EOF

        echo "==> Syncthing paired! Folder '$folder_id' now syncs over Tailscale-only TCP :22000."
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
            ssh "$DECK_SSH_HOST" 'sudo -n systemctl start sunshine-deck.service'
            echo "Sunshine started on $DECK_SSH_HOST."
            ;;
          off|stop)
            ssh "$DECK_SSH_HOST" 'sudo -n systemctl stop sunshine-deck.service'
            echo "Sunshine stopped on $DECK_SSH_HOST."
            ;;
          enable)
            ssh "$DECK_SSH_HOST" 'sudo -n systemctl enable --now sunshine-deck.service'
            echo "Sunshine enabled at boot on $DECK_SSH_HOST (ready for standalone tablet/projector streaming)."
            ;;
          disable)
            ssh "$DECK_SSH_HOST" 'sudo -n systemctl disable --now sunshine-deck.service'
            echo "Sunshine disabled at boot and stopped on $DECK_SSH_HOST."
            ;;
          status)
            ssh "$DECK_SSH_HOST" 'printf "sunshine-deck.service: %s (enabled: %s)\n" "$(systemctl is-active sunshine-deck.service 2>/dev/null || true)" "$(systemctl is-enabled sunshine-deck.service 2>/dev/null || true)"'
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
        status                      Show EmuDeck ROM counts, hybrid link summary, BIOS count, and emulators
        mode [hybrid|nas|travel|status]
                                    Switch ES-DE between hybrid (NVMe > SD > Vault NAS), travel (offline NVMe+SD),
                                    or direct vault NAS (~/Mounts/retro/roms)
        pin [system] [--nvme|--sd]  Fuzzy-pick games from vault to pin on Deck NVMe or SD card for fast loading
                                    (alias: pack; Tab=multi-select; auto-includes .m3u discs; moves across tiers)
        unpin [system]              Fuzzy-pick local NVMe/SD ROMs to remove & revert to vault NAS (alias: unpack)
        list [system]               List locally pinned games on Deck NVMe and SD card with sizes & free space
        sync [--offline]            Rebuild ~/Emulation/roms-library symlinks (NVMe > SD > Vault NAS)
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
              hybrid|nas|travel|local|status) ;;
              *)
                echo "Usage: deck emu mode [hybrid|nas|travel|status]" >&2
                return 1
                ;;
            esac
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "MODE=$(printf '%q' "$target") bash -s" <<'EMU_MODE_EOF'
      set -euo pipefail
      NAS_ROMS="/home/deck/Mounts/retro/roms"
      LIB_ROMS="$HOME/Emulation/roms-library"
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
        if [[ "$current" == "$LIB_ROMS" ]]; then
          nas_links="$(find "$LIB_ROMS" -mindepth 2 -maxdepth 2 -type l -exec readlink {} + 2>/dev/null | grep -c "^''${NAS_ROMS}/" || true)"
          if [[ "$nas_links" -gt 0 ]]; then
            echo "ES-DE Mode:   hybrid (NVMe > SD Card > Vault NAS)"
          else
            echo "ES-DE Mode:   travel (offline NVMe + SD pinned games only)"
          fi
        elif [[ "$current" == "$NAS_ROMS" ]]; then
          echo "ES-DE Mode:   nas (direct vault SMB3 — all games over Wi-Fi)"
        else
          echo "ES-DE Mode:   custom ($current)"
        fi
        echo "ROMDirectory: ''${current:-<unset>}"
        echo "Config file:  $CFG"
        echo ""
        df -h "$HOME" /run/media/deck/* 2>/dev/null | awk 'NR==1 || !seen[$1]++ {print "Storage:      " $0}'
        exit 0
      fi
      if command -v flatpak >/dev/null 2>&1; then
        flatpak override --user --filesystem=/home/deck/Mounts/retro:ro
        flatpak override --user --filesystem=/home/deck/Emulation
        flatpak override --user --filesystem=/run/media/deck
      fi
      RA_CFG="$HOME/.var/app/org.libretro.RetroArch/config/retroarch/retroarch.cfg"
      if [[ -f "$RA_CFG" ]]; then
        mkdir -p "$HOME/.var/app/org.libretro.RetroArch/cache"
        sed -i -E "s|^cache_directory = \".*\"|cache_directory = \"$HOME/.var/app/org.libretro.RetroArch/cache\"|" "$RA_CFG"
      fi
      mkdir -p "$HOME/.config/deck-emu"
      case "$MODE" in
        hybrid)
          printf 'hybrid\n' > "$HOME/.config/deck-emu/mode"
          NEW_DIR="$LIB_ROMS"
          if [[ -x "$HOME/.local/bin/deck-emu-sync" ]]; then
            "$HOME/.local/bin/deck-emu-sync"
          else
            echo "Error: deck-emu-sync not found; run: nix run ~/nixos#steamdeck-setup -- steamdeck" >&2
            exit 1
          fi
          ;;
        travel|local)
          printf 'travel\n' > "$HOME/.config/deck-emu/mode"
          NEW_DIR="$LIB_ROMS"
          if [[ -x "$HOME/.local/bin/deck-emu-sync" ]]; then
            "$HOME/.local/bin/deck-emu-sync" --offline
          else
            echo "Error: deck-emu-sync not found; run: nix run ~/nixos#steamdeck-setup -- steamdeck" >&2
            exit 1
          fi
          ;;
        nas)
          printf 'hybrid\n' > "$HOME/.config/deck-emu/mode"
          NEW_DIR="$NAS_ROMS"
          ;;
      esac
      if grep -q 'name="ROMDirectory"' "$CFG"; then
        sed -i -E "s|(<string name=\"ROMDirectory\" value=\")[^\"]*(\")|\1''${NEW_DIR}\2|" "$CFG"
      else
        sed -i -E "s|(</config>)|  <string name=\"ROMDirectory\" value=\"''${NEW_DIR}\" />\n\1|" "$CFG"
      fi
      echo "Updated ES-DE ROMDirectory -> $NEW_DIR ($MODE mode). Restart ES-DE if it is currently open."
      EMU_MODE_EOF
            ;;
          sync)
            local sync_args=()
            while [[ $# -gt 0 ]]; do
              case "$1" in
                --offline|--quiet|-q) sync_args+=("$1"); shift ;;
                -h|--help)
                  echo "Usage: deck emu sync [--offline] [--quiet]"
                  return 0
                  ;;
                *)
                  echo "Unknown option for sync: $1" >&2
                  return 1
                  ;;
              esac
            done
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "\$HOME/.local/bin/deck-emu-sync $(printf '%q ' "''${sync_args[@]}")"
            ;;
          list|pinned)
            local sys_filter="''${1:-}"
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "SYS_FILTER=$(printf '%q' "$sys_filter") bash -s" <<'EMU_LIST_EOF'
      set -euo pipefail
      NVME_ROMS="$HOME/Emulation/roms"
      SD_ROMS=""
      shopt -s nullglob
      for d in /run/media/deck/*/Emulation/roms; do
        if [[ -d "$d" ]]; then
          SD_ROMS="$d"
          break
        fi
      done
      shopt -u nullglob

      printf '%-7s %-7s %s\n' "TIER" "SIZE" "GAME"
      printf '%-7s %-7s %s\n' "----" "----" "----"
      found=0
      for tier in nvme sd; do
        root="$NVME_ROMS"
        [[ "$tier" == "sd" ]] && root="$SD_ROMS"
        [[ -n "$root" && -d "$root" ]] || continue
        search="$root"
        if [[ -n "$SYS_FILTER" ]]; then
          search="''${root}/''${SYS_FILTER}"
          [[ -d "$search" ]] || continue
        fi
        while IFS= read -r entry; do
          [[ -n "$entry" ]] || continue
          rel="''${entry#"''${root}/"}"
          size="$(du -sh "$entry" 2>/dev/null | awk '{print $1}')"
          printf '[%-4s]  %-7s %s\n' "$tier" "$size" "$rel"
          found=1
        done < <(
          if [[ -n "$SYS_FILTER" ]]; then
            find "$search" -mindepth 1 -maxdepth 1 ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
          else
            find "$search" -mindepth 2 -maxdepth 2 ! -path '*/emulators/*' ! -path '*/linux/*' ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
          fi
        )
      done
      if [[ "$found" -eq 0 ]]; then
        echo "(no locally pinned games found)"
      fi
      echo ""
      df -h "$HOME" /run/media/deck/* 2>/dev/null | awk 'NR==1 || !seen[$1]++ {print "Storage: " $0}'
      EMU_LIST_EOF
            ;;
          pin|pack)
            local sys_filter=""
            local target_tier=""
            while [[ $# -gt 0 ]]; do
              case "$1" in
                --nvme) target_tier="nvme"; shift ;;
                --sd)   target_tier="sd"; shift ;;
                -h|--help)
                  echo "Usage: deck emu pin [system] [--nvme|--sd]"
                  return 0
                  ;;
                -*)
                  echo "Unknown option for pin: $1" >&2
                  return 1
                  ;;
                *)
                  sys_filter="$1"
                  shift
                  ;;
              esac
            done

            local inventory
            # shellcheck disable=SC2029
            inventory="$(
              ssh "$DECK_SSH_HOST" "SYS_FILTER=$(printf '%q' "$sys_filter") bash -s" <<'PIN_INV_EOF'
      set -euo pipefail
      NAS_ROMS="/home/deck/Mounts/retro/roms"
      NVME_ROMS="$HOME/Emulation/roms"
      SD_ROMS=""
      shopt -s nullglob
      for d in /run/media/deck/*/Emulation/roms; do
        if [[ -d "$d" ]]; then
          SD_ROMS="$d"
          break
        fi
      done
      shopt -u nullglob

      if [[ ! -d "$NAS_ROMS" ]]; then
        echo "Error: $NAS_ROMS is not accessible on Steam Deck (check vault SMB3 mount)." >&2
        exit 1
      fi
      search="$NAS_ROMS"
      if [[ -n "$SYS_FILTER" ]]; then
        search="''${NAS_ROMS}/''${SYS_FILTER}"
        if [[ ! -d "$search" ]]; then
          echo "Error: system folder not found on vault: $search" >&2
          exit 1
        fi
      fi
      while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        rel="''${entry#"''${NAS_ROMS}/"}"
        tier="nas"
        if [[ -e "''${NVME_ROMS}/''${rel}" ]]; then
          tier="nvme"
        elif [[ -n "$SD_ROMS" && -e "''${SD_ROMS}/''${rel}" ]]; then
          tier="sd"
        fi
        size="$(du -sh "$entry" 2>/dev/null | awk '{print $1}')"
        printf '[%-4s] %-6s  %s\t%s\n' "$tier" "$size" "$rel" "$rel"
      done < <(
        if [[ -n "$SYS_FILTER" ]]; then
          find "$search" -mindepth 1 -maxdepth 1 ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
        else
          find "$search" -mindepth 2 -maxdepth 2 ! -path '*/emulators/*' ! -path '*/linux/*' ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
        fi
      )
      PIN_INV_EOF
            )"
            if [[ -z "$inventory" ]]; then
              echo "No games found on vault."
              return 0
            fi

            local picks
            picks="$(printf '%s\n' "$inventory" | fzf --multi --with-nth=1 --delimiter=$'\t' --prompt="Pin to Deck storage (Tab=select, Enter=confirm) > " | cut -f2 || true)"
            if [[ -z "$picks" ]]; then
              echo "No games selected."
              return 0
            fi

            if [[ -z "$target_tier" ]]; then
              echo ""
              ssh "$DECK_SSH_HOST" 'df -h "$HOME" /run/media/deck/* 2>/dev/null | awk "NR==1 || !seen[\$1]++"'
              echo ""
              local choice=""
              read -r -p "Pin selected game(s) to [n]vme or [s]d card? [N/s] " choice
              case "$choice" in
                s|S|sd|SD) target_tier="sd" ;;
                *) target_tier="nvme" ;;
              esac
            fi

            local picks_b64
            picks_b64="$(printf '%s\n' "$picks" | base64 -w0)"
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "TIER=$(printf '%q' "$target_tier") PICKS_B64=$(printf '%q' "$picks_b64") bash -s" <<'PIN_COPY_EOF'
      set -euo pipefail
      NAS_ROMS="/home/deck/Mounts/retro/roms"
      NVME_ROMS="$HOME/Emulation/roms"
      SD_ROMS=""
      shopt -s nullglob
      for d in /run/media/deck/*/Emulation/roms; do
        if [[ -d "$d" ]]; then
          SD_ROMS="$d"
          break
        fi
      done
      if [[ -z "$SD_ROMS" ]]; then
        for m in /run/media/deck/*; do
          if [[ -d "$m" && -w "$m" ]]; then
            SD_ROMS="''${m}/Emulation/roms"
            break
          fi
        done
      fi
      shopt -u nullglob

      if [[ "$TIER" == "sd" ]]; then
        if [[ -z "$SD_ROMS" ]]; then
          echo "Error: no writable SD card found under /run/media/deck/." >&2
          exit 1
        fi
        DST_ROOT="$SD_ROMS"
        OTHER_ROOT="$NVME_ROMS"
      else
        DST_ROOT="$NVME_ROMS"
        OTHER_ROOT="$SD_ROMS"
      fi

      while IFS= read -r rel; do
        [[ -z "$rel" ]] && continue
        sys="''${rel%%/*}"
        src="''${NAS_ROMS}/''${rel}"
        dst_dir="''${DST_ROOT}/''${sys}"
        mkdir -p "$dst_dir"
        files_to_copy=("$src")
        if [[ "$src" == *.m3u && -f "$src" ]]; then
          src_dir="$(dirname "$src")"
          while IFS= read -r disc || [[ -n "$disc" ]]; do
            disc="''${disc%$'\r'}"
            [[ -z "$disc" || "$disc" == \#* ]] && continue
            if [[ -e "''${src_dir}/''${disc}" ]]; then
              files_to_copy+=("''${src_dir}/''${disc}")
            fi
          done < "$src"
        fi
        echo "==> Pinning ''${rel} -> ''${TIER^^} (''${dst_dir}/)..."
        rsync -ah --info=progress2 --partial "''${files_to_copy[@]}" "''${dst_dir}/"
        if [[ -n "$OTHER_ROOT" && -e "''${OTHER_ROOT}/''${rel}" ]]; then
          for f in "''${files_to_copy[@]}"; do
            rm -rf "''${OTHER_ROOT:?}/''${sys}/$(basename "$f")"
          done
          echo "    Moved from other local tier (removed duplicate)."
        fi
      done < <(printf '%s' "$PICKS_B64" | base64 -d)

      if [[ -x "$HOME/.local/bin/deck-emu-sync" ]]; then
        "$HOME/.local/bin/deck-emu-sync"
      fi
      PIN_COPY_EOF
            ;;
          unpin|unpack)
            local sys_filter="''${1:-}"
            local inventory
            # shellcheck disable=SC2029
            inventory="$(
              ssh "$DECK_SSH_HOST" "SYS_FILTER=$(printf '%q' "$sys_filter") bash -s" <<'UNPIN_INV_EOF'
      set -euo pipefail
      NVME_ROMS="$HOME/Emulation/roms"
      SD_ROMS=""
      shopt -s nullglob
      for d in /run/media/deck/*/Emulation/roms; do
        if [[ -d "$d" ]]; then
          SD_ROMS="$d"
          break
        fi
      done
      shopt -u nullglob

      for tier in nvme sd; do
        root="$NVME_ROMS"
        [[ "$tier" == "sd" ]] && root="$SD_ROMS"
        [[ -n "$root" && -d "$root" ]] || continue
        search="$root"
        if [[ -n "$SYS_FILTER" ]]; then
          search="''${root}/''${SYS_FILTER}"
          [[ -d "$search" ]] || continue
        fi
        while IFS= read -r entry; do
          [[ -n "$entry" ]] || continue
          rel="''${entry#"''${root}/"}"
          size="$(du -sh "$entry" 2>/dev/null | awk '{print $1}')"
          printf '[%-4s] %-6s  %s\t%s\t%s\n' "$tier" "$size" "$rel" "$tier" "$rel"
        done < <(
          if [[ -n "$SYS_FILTER" ]]; then
            find "$search" -mindepth 1 -maxdepth 1 ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
          else
            find "$search" -mindepth 2 -maxdepth 2 ! -path '*/emulators/*' ! -path '*/linux/*' ! -name 'systeminfo.txt' ! -name 'metadata.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | sort
          fi
        )
      done
      UNPIN_INV_EOF
            )"
            if [[ -z "$inventory" ]]; then
              echo "No locally pinned games found on Steam Deck."
              return 0
            fi
            local picks
            picks="$(printf '%s\n' "$inventory" | fzf --multi --with-nth=1 --delimiter=$'\t' --prompt="Unpin local Deck copy (originals stay on vault) > " || true)"
            if [[ -z "$picks" ]]; then
              echo "No local games selected."
              return 0
            fi
            echo "Selected local Deck copies to delete (originals remain on vault):"
            printf '%s\n' "$picks" | cut -f1 | sed 's/^/  /'
            local ans=""
            read -r -p "Delete these local copies and revert to Vault NAS? [y/N] " ans
            if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
              echo "Cancelled."
              return 0
            fi
            local del_b64
            del_b64="$(printf '%s\n' "$picks" | cut -f2,3 | base64 -w0)"
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "DEL_B64=$(printf '%q' "$del_b64") bash -s" <<'UNPIN_DEL_EOF'
      set -euo pipefail
      NVME_ROMS="$HOME/Emulation/roms"
      SD_ROMS=""
      shopt -s nullglob
      for d in /run/media/deck/*/Emulation/roms; do
        if [[ -d "$d" ]]; then
          SD_ROMS="$d"
          break
        fi
      done
      shopt -u nullglob

      while IFS=$'\t' read -r tier rel; do
        [[ -z "$rel" ]] && continue
        root="$NVME_ROMS"
        [[ "$tier" == "sd" ]] && root="$SD_ROMS"
        target="''${root}/''${rel}"
        if [[ "$target" == *.m3u && -f "$target" ]]; then
          tdir="$(dirname "$target")"
          while IFS= read -r disc || [[ -n "$disc" ]]; do
            disc="''${disc%$'\r'}"
            [[ -z "$disc" || "$disc" == \#* ]] && continue
            rm -rf "''${tdir}/''${disc}"
          done < "$target"
        fi
        rm -rf "$target"
        echo "Unpinned [$tier]: $rel"
      done < <(printf '%s' "$DEL_B64" | base64 -d)

      if [[ -x "$HOME/.local/bin/deck-emu-sync" ]]; then
        "$HOME/.local/bin/deck-emu-sync"
      fi
      UNPIN_DEL_EOF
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

      cmd_update() {
        for arg in "$@"; do
          case "$arg" in
            -h|--help)
              echo "Usage: deck update [--skip-flatpaks] [--skip-harvest] [--skip-cli]"
              echo "Run nix run ~/nixos#steamdeck-setup -- --upgrade against $DECK_SSH_HOST and verify status."
              return 0
              ;;
          esac
        done
        echo "==> Upgrading $DECK_SSH_HOST via ~/nixos#steamdeck-setup..."
        nix run "$HOME/nixos#steamdeck-setup" -- --upgrade "$@" "$DECK_SSH_HOST"
        echo ""
        cmd_status
      }

      cmd_clean() {
        local dry_run=0
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --dry-run) dry_run=1; shift ;;
            -h|--help)
              echo "Usage: deck clean [--dry-run]"
              echo "Find and interactively remove orphaned Steam compatdata and shadercache folders"
              echo "for uninstalled Steam games (preserves installed games, redistributables, and non-Steam shortcuts)."
              return 0
              ;;
            *)
              echo "Unknown option for clean: $1" >&2
              return 1
              ;;
          esac
        done

        echo "==> Scanning Steam libraries on $DECK_SSH_HOST for orphaned compatdata & shadercache..."
        local scan_out
        scan_out="$(
          ssh "$DECK_SSH_HOST" 'bash -s' <<'CLEAN_SCAN_EOF'
      set -euo pipefail
      shopt -s nullglob

      declare -A INSTALLED=()
      # Always preserve Steamworks Common Redistributables and Proton/system ID 0
      INSTALLED["0"]=1
      INSTALLED["228980"]=1

      steamapps_dirs=()
      for d in "$HOME/.local/share/Steam/steamapps" /run/media/deck/*/steamapps; do
        [[ -d "$d" ]] && steamapps_dirs+=("$d")
      done

      for sa in "''${steamapps_dirs[@]}"; do
        for acf in "$sa"/appmanifest_*.acf; do
          fname="$(basename "$acf")"
          appid="''${fname#appmanifest_}"
          appid="''${appid%.acf}"
          [[ "$appid" =~ ^[0-9]+$ ]] && INSTALLED["$appid"]=1
        done
      done

      nonsteam_cnt=0
      for sa in "''${steamapps_dirs[@]}"; do
        for kind in compatdata shadercache; do
          [[ -d "$sa/$kind" ]] || continue
          for entry in "$sa/$kind"/*; do
            [[ -d "$entry" ]] || continue
            appid="$(basename "$entry")"
            [[ "$appid" =~ ^[0-9]+$ ]] || continue
            [[ -n "''${INSTALLED[$appid]+x}" ]] && continue
            # Non-Steam shortcuts use 32-bit CRC IDs >= 2000000000; never flag for auto-deletion.
            if [[ "$appid" -ge 2000000000 ]]; then
              nonsteam_cnt=$(( nonsteam_cnt + 1 ))
              continue
            fi
            size_kb="$(du -sk "$entry" 2>/dev/null | awk '{print $1}')"
            size_h="$(du -sh "$entry" 2>/dev/null | awk '{print $1}')"
            printf '%s\t%-11s %-7s appid=%-10s %s\t%s\n' "$size_kb" "$kind" "$size_h" "$appid" "$entry" "$entry"
          done
        done
      done | sort -rn

      if [[ "$nonsteam_cnt" -gt 0 ]]; then
        printf 'INFO\tPreserved %d non-Steam shortcut prefix/cache dir(s) (appid >= 2000000000).\n' "$nonsteam_cnt" >&2
      fi
      CLEAN_SCAN_EOF
        )"

        if [[ -z "$scan_out" ]]; then
          echo "No orphaned Steam compatdata or shadercache directories found."
          return 0
        fi

        local total_kb total_mb
        total_kb="$(printf '%s\n' "$scan_out" | awk -F'\t' '{s+=$1} END {print s+0}')"
        total_mb="$(( total_kb / 1024 ))"

        if [[ "$dry_run" -eq 1 ]]; then
          echo "Orphaned Steam directories (~''${total_mb} MiB total):"
          printf '%s\n' "$scan_out" | cut -f2 | sed 's/^/  /'
          return 0
        fi

        local picks
        picks="$(printf '%s\n' "$scan_out" | fzf --multi --with-nth=2 --delimiter=$'\t' --prompt="Delete orphaned Steam data (~''${total_mb} MiB total, Tab=select) > " || true)"
        if [[ -z "$picks" ]]; then
          echo "No directories selected."
          return 0
        fi

        echo "Selected orphaned Steam directories to delete:"
        printf '%s\n' "$picks" | cut -f2 | sed 's/^/  /'
        local ans=""
        read -r -p "Permanently delete these directories on $DECK_SSH_HOST? [y/N] " ans
        if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
          echo "Cancelled."
          return 0
        fi

        local del_b64
        del_b64="$(printf '%s\n' "$picks" | cut -f3 | base64 -w0)"
        # shellcheck disable=SC2029
        ssh "$DECK_SSH_HOST" "DEL_B64=$(printf '%q' "$del_b64") bash -s" <<'CLEAN_DEL_EOF'
      set -euo pipefail
      while IFS= read -r target; do
        [[ -z "$target" ]] && continue
        case "$target" in
          "$HOME/.local/share/Steam/steamapps/compatdata/"*|"$HOME/.local/share/Steam/steamapps/shadercache/"*|/run/media/deck/*/steamapps/compatdata/*|/run/media/deck/*/steamapps/shadercache/*)
            rm -rf "$target"
            echo "Deleted: $target"
            ;;
          *)
            echo "Skipping unexpected path: $target" >&2
            ;;
        esac
      done < <(printf '%s' "$DEL_B64" | base64 -d)
      echo ""
      df -h "$HOME" /run/media/deck/* 2>/dev/null | awk 'NR==1 || !seen[$1]++'
      CLEAN_DEL_EOF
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
        clean)     cmd_clean "$@" ;;
        update)    cmd_update "$@" ;;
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
      'sync-pair:Auto-pair Syncthing between Steam Deck, hsiq, and vault'
      'harvest:Trigger immediate Ludusavi, EmuDeck, and screenshot harvest'
      'clean:Find and remove orphaned Steam compatdata and shadercache'
      'update:Upgrade Steam Deck binaries/Flatpaks via steamdeck-setup --upgrade'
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
          'status:Show EmuDeck ROM counts, hybrid link summary, BIOS count, and emulators'
          'mode:Switch ES-DE between hybrid (NVMe > SD > NAS), travel (offline), and nas'
          'pin:Fuzzy-pick vault games to pin on Deck NVMe or SD card for fast loading'
          'unpin:Fuzzy-pick local NVMe/SD ROMs to remove and revert to vault NAS'
          'list:List locally pinned games on Deck NVMe and SD card with sizes'
          'sync:Rebuild ~/Emulation/roms-library symlinks (NVMe > SD > Vault NAS)'
          'pack:Alias for pin'
          'unpack:Alias for unpin'
          'port:List, install (from vault SMB3), or remove native ports on Deck NVMe'
          'push:Transfer owned ROM/disc dumps into EmuDeck roms/<system>/'
          'push-bios:Transfer BIOS/firmware/key files into EmuDeck bios/'
          'dualscreen:Check dual-screen display & emulator readiness'
        )
        if (( CURRENT == 3 )); then
          _describe 'emu action' actions
        elif [[ "$words[3]" == "mode" && CURRENT == 4 ]]; then
          local -a modes
          modes=(
            'hybrid:Full library with NVMe > SD Card > Vault NAS precedence'
            'travel:Offline travel mode (only NVMe + SD pinned games, preserves metadata)'
            'nas:Direct vault SMB3 mount only (~/Mounts/retro/roms)'
            'status:Show current ES-DE ROM mode and storage'
          )
          _describe 'emu mode' modes
        elif [[ "$words[3]" == "sync" ]]; then
          _arguments '--offline[Omit NAS symlinks (offline travel view)]' '--quiet[Suppress summary output]'
        elif [[ "$words[3]" == "port" && CURRENT == 4 ]]; then
          local -a port_actions
          port_actions=('list:List all 19 native ports with install status and sizes' 'install:Fuzzy-pick native ports to extract from vault onto Deck NVMe' 'remove:Fuzzy-pick installed native ports to remove from Deck NVMe')
          _describe 'emu port action' port_actions
        elif [[ ( "$words[3]" == "push" || "$words[3]" == "pin" || "$words[3]" == "unpin" || "$words[3]" == "list" || "$words[3]" == "pack" || "$words[3]" == "unpack" ) && CURRENT == 4 ]]; then
          local -a systems
          systems=(wii wiiu switch nds n3ds gc gba gb gbc snes nes n64 psx ps2 psp dreamcast megadrive saturn arcade)
          _describe 'EmuDeck system' systems
        elif [[ ( "$words[3]" == "pin" || "$words[3]" == "pack" ) ]]; then
          _arguments '--nvme[Pin directly to Deck NVMe]' '--sd[Pin directly to Deck SD card]'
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
      sync-pair)
        _arguments \
          '--no-vault[Skip pairing with vault]' \
          '--vault-only[Pair Steam Deck with vault only]'
        ;;
      clean)
        _arguments '--dry-run[List orphaned compatdata/shadercache without deleting]'
        ;;
      update)
        _arguments \
          '--skip-flatpaks[Skip Flatpak updates]' \
          '--skip-harvest[Skip Ludusavi/harvest setup]' \
          '--skip-cli[Skip portable CLI tools]'
        ;;
      push)
        _files
        ;;
    esac
  '';
}
