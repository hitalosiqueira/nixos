{ pkgs, ... }:
let
  deckCli = pkgs.writeShellApplication {
    name = "deck";
    runtimeInputs = with pkgs; [
      avahi
      coreutils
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
        stream)    cmd_stream "$@" ;;
        status)    cmd_status "$@" ;;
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
