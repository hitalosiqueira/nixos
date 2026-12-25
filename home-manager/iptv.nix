{
  config,
  lib,
  pkgs,
  ...
}:
let
  iptvDir = "${config.home.homeDirectory}/Sync/iptv";

  iptvReadmeSeed = pkgs.writeText "iptv-sync-readme.txt" ''
    Cross-Device IPTV Playlists (~/Sync/iptv)
    =========================================

    Drop .m3u / .m3u8 playlists here or fetch them from hsiq:
      iptv fetch <name> <m3u-url>
      iptv refresh
      iptv play
      iptv channel

    Synced over Tailscale-only Syncthing via vault:
      - hsiq:           iptv play / iptv channel (VLC or --mpv)
      - Galaxy Tab S7+: VLC for Android -> Browse -> Internal storage -> Sync/iptv
      - Pixel 9 Pro XL: VLC for Android -> Browse -> Internal storage -> Sync/iptv
      - Steam Deck:     VLC Flatpak -> Open File -> ~/Sync/iptv

    Pair devices from hsiq:
      iptv sync-pair vault
      iptv sync-pair steamdeck
      iptv sync-pair pixel <PIXEL-DEVICE-ID>
      iptv sync-pair tablet <TABLET-DEVICE-ID>
  '';

  iptvCli = pkgs.writeShellApplication {
    name = "iptv";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      findutils
      fzf
      gawk
      gnugrep
      gnused
      jq
      openssh
      syncthing
      vlc
    ];
    text = ''
      set -euo pipefail

      IPTV_DIR="''${IPTV_DIR:-$HOME/Sync/iptv}"
      SOURCES_FILE="''${IPTV_DIR}/.sources.json"
      LOCAL_HOST="$(hostname -s 2>/dev/null || echo hsiq)"
      VAULT_SSH_HOST="''${IPTV_VAULT_HOST:-vault}"
      DECK_SSH_HOST="''${IPTV_DECK_HOST:-steamdeck}"
      PIXEL_TS_HOST="''${IPTV_PIXEL_HOST:-pixel-9-pro-xl}"
      TABLET_TS_HOST="''${IPTV_TABLET_HOST:-tab-s7-de-hitalo}"

      usage() {
        cat <<'EOF'
      Usage: iptv <command> [options]

      Manage and play synced IPTV playlists (.m3u/.m3u8 in ~/Sync/iptv) with VLC across devices.

      Commands:
        list                        List playlists in ~/Sync/iptv with channel counts
        play [playlist] [--mpv]     Open a playlist (or fuzzy-pick) in VLC (or mpv)
        channel [playlist] [--mpv]  Fuzzy-search channels across playlists and stream in VLC (or mpv)
        fetch <name> <url>          Download an M3U/M3U8 playlist and save its source URL for refresh
        refresh                     Re-download all saved playlist URLs in ~/Sync/iptv/.sources.json
        sync-pair <vault | steamdeck | pixel <id> | tablet <id>>
                                    Pair ~/Sync/iptv over Tailscale-only Syncthing
        sync-status                 Show Syncthing folder & peer connection status for ~/Sync/iptv
        -h, --help                  Show this help message
      EOF
      }

      slugify() {
        printf '%s' "$1" \
          | tr '[:upper:]' '[:lower:]' \
          | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
      }

      list_playlists() {
        mkdir -p "$IPTV_DIR"
        find "$IPTV_DIR" -maxdepth 2 -type f \( -name '*.m3u' -o -name '*.m3u8' \) | sort
      }

      resolve_playlist() {
        local arg="''${1:-}"
        if [[ -n "$arg" ]]; then
          if [[ -f "$arg" ]]; then
            printf '%s\n' "$arg"
            return 0
          elif [[ -f "$IPTV_DIR/$arg" ]]; then
            printf '%s\n' "$IPTV_DIR/$arg"
            return 0
          elif [[ -f "$IPTV_DIR/''${arg}.m3u" ]]; then
            printf '%s\n' "$IPTV_DIR/''${arg}.m3u"
            return 0
          elif [[ -f "$IPTV_DIR/''${arg}.m3u8" ]]; then
            printf '%s\n' "$IPTV_DIR/''${arg}.m3u8"
            return 0
          else
            echo "Error: playlist not found: $arg" >&2
            return 1
          fi
        fi

        local files=()
        mapfile -t files < <(list_playlists)
        if [[ ''${#files[@]} -eq 0 ]]; then
          echo "No playlists in $IPTV_DIR. Add a .m3u/.m3u8 file or run: iptv fetch <name> <url>" >&2
          return 1
        elif [[ ''${#files[@]} -eq 1 ]]; then
          printf '%s\n' "''${files[0]}"
          return 0
        fi

        local picked
        picked="$(printf '%s\n' "''${files[@]}" | sed "s|^''${IPTV_DIR}/||" | fzf --prompt='IPTV playlist > ' || true)"
        [[ -n "$picked" ]] || return 1
        printf '%s/%s\n' "$IPTV_DIR" "$picked"
      }

      launch_player() {
        local player="$1"
        local target="$2"
        if [[ "$player" == "mpv" ]]; then
          if command -v mpv >/dev/null 2>&1; then
            exec mpv "$target"
          else
            echo "Error: mpv not found on PATH." >&2
            return 1
          fi
        else
          exec vlc "$target"
        fi
      }

      cmd_list() {
        local files=()
        mapfile -t files < <(list_playlists)
        if [[ ''${#files[@]} -eq 0 ]]; then
          echo "No playlists found in $IPTV_DIR."
          echo "Add a .m3u/.m3u8 file or run: iptv fetch <name> <url>"
          return 0
        fi
        printf 'IPTV playlists in %s (%d):\n' "$IPTV_DIR" "''${#files[@]}"
        local f cnt rel
        for f in "''${files[@]}"; do
          rel="''${f#"$IPTV_DIR/"}"
          cnt="$(grep -Ec '^#EXTINF:' "$f" || true)"
          printf '  - %-32s (%s channels)\n' "$rel" "$cnt"
        done
      }

      cmd_play() {
        local player="vlc"
        local target_arg=""
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --mpv) player="mpv"; shift ;;
            --vlc) player="vlc"; shift ;;
            -h|--help)
              echo "Usage: iptv play [playlist] [--mpv]"
              return 0
              ;;
            *)
              target_arg="$1"
              shift
              ;;
          esac
        done

        local playlist
        playlist="$(resolve_playlist "$target_arg")" || return 1
        echo "==> Launching $player -> $playlist"
        launch_player "$player" "$playlist"
      }

      cmd_channel() {
        local player="vlc"
        local target_arg=""
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --mpv) player="mpv"; shift ;;
            --vlc) player="vlc"; shift ;;
            -h|--help)
              echo "Usage: iptv channel [playlist] [--mpv]"
              return 0
              ;;
            *)
              target_arg="$1"
              shift
              ;;
          esac
        done

        local files=()
        if [[ -n "$target_arg" ]]; then
          local resolved
          resolved="$(resolve_playlist "$target_arg")" || return 1
          files=("$resolved")
        else
          mapfile -t files < <(list_playlists)
        fi

        if [[ ''${#files[@]} -eq 0 ]]; then
          echo "No playlists found in $IPTV_DIR." >&2
          return 1
        fi

        local selection
        selection="$(
          awk -F'\t' '
            /^#EXTINF:/ {
              title = $0
              sub(/^#EXTINF:[^,]*,/, "", title)
              gsub(/\r$/, "", title)
              next
            }
            /^#/ || /^[[:space:]]*$/ { next }
            {
              url = $0
              gsub(/\r$/, "", url)
              if (title == "") title = url
              printf "%s\t%s\n", title, url
              title = ""
            }
          ' "''${files[@]}" \
          | fzf --delimiter=$'\t' --with-nth=1 --prompt='IPTV channel > ' || true
        )"
        [[ -n "$selection" ]] || return 0

        local title url
        title="$(printf '%s\n' "$selection" | cut -f1)"
        url="$(printf '%s\n' "$selection" | cut -f2)"
        echo "==> Streaming '$title' via $player..."
        launch_player "$player" "$url"
      }

      cmd_fetch() {
        if [[ $# -lt 2 ]]; then
          echo "Usage: iptv fetch <name> <url>" >&2
          return 1
        fi
        local raw_name="$1"
        local url="$2"
        local slug
        slug="$(slugify "$raw_name")"
        if [[ -z "$slug" ]]; then
          echo "Error: invalid playlist name '$raw_name'" >&2
          return 1
        fi
        mkdir -p "$IPTV_DIR"
        local dest="$IPTV_DIR/''${slug}.m3u"
        local tmp
        tmp="$(mktemp "$IPTV_DIR/.fetch-XXXXXX")"
        trap 'rm -f "$tmp"' RETURN

        echo "==> Downloading $slug playlist..."
        curl -fsSL "$url" -o "$tmp"
        chmod 0644 "$tmp"
        mv "$tmp" "$dest"
        trap - RETURN

        if [[ ! -f "$SOURCES_FILE" ]]; then
          printf '{}\n' > "$SOURCES_FILE"
        fi
        local updated
        updated="$(jq --arg k "$slug" --arg v "$url" '.[$k] = $v' "$SOURCES_FILE")"
        printf '%s\n' "$updated" > "$SOURCES_FILE"

        local cnt
        cnt="$(grep -Ec '^#EXTINF:' "$dest" || true)"
        echo "Saved $dest ($cnt channels). Syncthing will sync it to paired devices."
      }

      cmd_refresh() {
        if [[ ! -f "$SOURCES_FILE" ]]; then
          echo "No tracked playlist sources in $SOURCES_FILE (add one with 'iptv fetch <name> <url>')."
          return 0
        fi
        local name url
        while IFS=$'\t' read -r name url; do
          [[ -n "$name" && -n "$url" ]] || continue
          cmd_fetch "$name" "$url"
        done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' "$SOURCES_FILE")
      }

      enforce_local_tailscale_only() {
        syncthing cli config options global-ann-enabled set false >/dev/null
        syncthing cli config options relays-enabled set false >/dev/null
        syncthing cli config options natenabled set false >/dev/null
      }

      ensure_local_iptv_folder() {
        mkdir -p "$IPTV_DIR"
        local folder_id
        folder_id="$(syncthing cli config dump-json | jq -r --arg p "$IPTV_DIR" \
          '.folders[] | select(.path == "~/Sync/iptv" or .path == $p or .id == "iptv") | .id' | head -n 1 || true)"
        if [[ -z "$folder_id" ]]; then
          folder_id="iptv"
          syncthing cli config folders add \
            --id "$folder_id" \
            --label "IPTV" \
            --path "$IPTV_DIR" >/dev/null
        fi
        printf '%s\n' "$folder_id"
      }

      add_local_device() {
        local dev_id="$1" dev_name="$2" dev_addr="$3"
        if syncthing cli config devices list | grep -Fqx "$dev_id"; then
          if ! syncthing cli config devices "$dev_id" addresses list | grep -Fqx "$dev_addr"; then
            syncthing cli config devices "$dev_id" addresses add "$dev_addr" >/dev/null
          fi
          syncthing cli config devices "$dev_id" compression set metadata >/dev/null
        else
          syncthing cli config devices add \
            --device-id "$dev_id" \
            --name "$dev_name" \
            --addresses "$dev_addr" \
            --compression metadata >/dev/null
        fi
      }

      configure_vault_peer() {
        local peer_id="$1" peer_name="$2" peer_addr="$3" folder_id="$4"
        # shellcheck disable=SC2029
        ssh "$VAULT_SSH_HOST" "sudo -u syncthing bash -s -- '$peer_id' '$peer_name' '$peer_addr' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      PEER_ID="$1"; PEER_NAME="$2"; PEER_ADDR="$3"; FOLDER_ID="$4"
      ST_ARGS=(--home /var/lib/syncthing/.config/syncthing)
      syncthing "''${ST_ARGS[@]}" cli config options global-ann-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options relays-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options natenabled set false >/dev/null
      if syncthing "''${ST_ARGS[@]}" cli config devices list | grep -Fqx "$PEER_ID"; then
        if ! syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" addresses list | grep -Fqx "$PEER_ADDR"; then
          syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" addresses add "$PEER_ADDR" >/dev/null
        fi
        syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" compression set metadata >/dev/null
      else
        syncthing "''${ST_ARGS[@]}" cli config devices add --device-id "$PEER_ID" --name "$PEER_NAME" --addresses "$PEER_ADDR" --compression metadata >/dev/null
      fi
      if ! syncthing "''${ST_ARGS[@]}" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders add --id "$FOLDER_ID" --label "IPTV" --path "/var/lib/syncthing/iptv" >/dev/null
      fi
      if ! syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$PEER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices add --device-id "$PEER_ID" >/dev/null
      fi
      REMOTE_EOF
      }

      pair_mobile_peer() {
        local label="$1" ts_host="$2" peer_id="$3" local_id="$4" folder_id="$5"
        echo "==> Pairing $ts_host on $LOCAL_HOST (folder '$folder_id')..."
        add_local_device "$peer_id" "$ts_host" "tcp://''${ts_host}:22000"
        if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$peer_id"; then
          syncthing cli config folders "$folder_id" devices add --device-id "$peer_id" >/dev/null
        fi
        local vault_id=""
        if ssh -o BatchMode=yes -o ConnectTimeout=3 "$VAULT_SSH_HOST" true 2>/dev/null; then
          vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' 2>/dev/null | jq -r '.myID' || true)"
          if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
            echo "==> Pairing $ts_host on $VAULT_SSH_HOST..."
            configure_vault_peer "$peer_id" "$ts_host" "tcp://''${ts_host}:22000" "$folder_id"
          fi
        fi
        echo ""
        echo "==> On your $label (Syncthing-Fork), accept folder '$folder_id' (path: Sync/iptv) from:"
        echo "  1. $LOCAL_HOST ($local_id) -> tcp://''${LOCAL_HOST}:22000"
        if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
          echo "  2. $VAULT_SSH_HOST ($vault_id) -> tcp://''${VAULT_SSH_HOST}:22000"
        fi
      }

      cmd_sync_pair() {
        local target="''${1:-}"
        if [[ -z "$target" || "$target" == "-h" || "$target" == "--help" ]]; then
          echo "Usage: iptv sync-pair <vault | steamdeck | pixel <device-id> | tablet <device-id>>"
          return 0
        fi
        shift

        local local_id folder_id
        local_id="$(syncthing cli show system | jq -r '.myID')"
        if [[ -z "$local_id" || "$local_id" == "null" ]]; then
          echo "Error: failed to read local Syncthing Device ID." >&2
          return 1
        fi
        enforce_local_tailscale_only
        folder_id="$(ensure_local_iptv_folder)"

        case "$target" in
          vault)
            local vault_id
            vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' | jq -r '.myID')"
            add_local_device "$vault_id" "$VAULT_SSH_HOST" "tcp://''${VAULT_SSH_HOST}:22000"
            if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$vault_id"; then
              syncthing cli config folders "$folder_id" devices add --device-id "$vault_id" >/dev/null
            fi
            configure_vault_peer "$local_id" "$LOCAL_HOST" "tcp://''${LOCAL_HOST}:22000" "$folder_id"
            echo "==> Paired! $LOCAL_HOST <-> $VAULT_SSH_HOST now sync ~/Sync/iptv (folder '$folder_id')."
            ;;
          steamdeck)
            local deck_id
            deck_id="$(ssh "$DECK_SSH_HOST" '$HOME/.local/bin/syncthing cli show system' | jq -r '.myID')"
            add_local_device "$deck_id" "$DECK_SSH_HOST" "tcp://''${DECK_SSH_HOST}:22000"
            if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$deck_id"; then
              syncthing cli config folders "$folder_id" devices add --device-id "$deck_id" >/dev/null
            fi
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "bash -s -- '$local_id' '$LOCAL_HOST' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      PEER_ID="$1"; PEER_HOST="$2"; FOLDER_ID="$3"
      ST="$HOME/.local/bin/syncthing"
      mkdir -p "$HOME/Sync/iptv"
      "$ST" cli config options global-ann-enabled set false >/dev/null
      "$ST" cli config options relays-enabled set false >/dev/null
      "$ST" cli config options natenabled set false >/dev/null
      if ! "$ST" cli config devices list | grep -Fqx "$PEER_ID"; then
        "$ST" cli config devices add --device-id "$PEER_ID" --name "$PEER_HOST" --addresses "tcp://''${PEER_HOST}:22000" --compression metadata >/dev/null
      fi
      if ! "$ST" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        "$ST" cli config folders add --id "$FOLDER_ID" --label "IPTV" --path "$HOME/Sync/iptv" >/dev/null
      fi
      if ! "$ST" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$PEER_ID"; then
        "$ST" cli config folders "$FOLDER_ID" devices add --device-id "$PEER_ID" >/dev/null
      fi
      REMOTE_EOF
            if ssh -o BatchMode=yes -o ConnectTimeout=3 "$VAULT_SSH_HOST" true 2>/dev/null; then
              configure_vault_peer "$deck_id" "$DECK_SSH_HOST" "tcp://''${DECK_SSH_HOST}:22000" "$folder_id"
            fi
            echo "==> Paired! $LOCAL_HOST <-> $DECK_SSH_HOST now sync ~/Sync/iptv (folder '$folder_id')."
            ;;
          pixel)
            local pixel_id="''${1:-}"
            [[ -n "$pixel_id" ]] || { echo "Usage: iptv sync-pair pixel <PIXEL-DEVICE-ID>" >&2; return 1; }
            pair_mobile_peer "Pixel 9 Pro XL" "$PIXEL_TS_HOST" "$pixel_id" "$local_id" "$folder_id"
            ;;
          tablet)
            local tablet_id="''${1:-}"
            [[ -n "$tablet_id" ]] || { echo "Usage: iptv sync-pair tablet <TABLET-DEVICE-ID>" >&2; return 1; }
            pair_mobile_peer "Galaxy Tab S7+" "$TABLET_TS_HOST" "$tablet_id" "$local_id" "$folder_id"
            ;;
          *)
            echo "Unknown sync-pair target: $target (expected vault|steamdeck|pixel|tablet)" >&2
            return 1
            ;;
        esac
      }

      cmd_sync_status() {
        local cfg conns
        cfg="$(syncthing cli config dump-json)"
        conns="$(syncthing cli show connections)"
        printf '%s\n' "$cfg" | jq -r --arg p "$IPTV_DIR" --argjson conns "$conns" '
          (.devices | map({ (.deviceID): .name }) | add) as $names
          | (.folders[] | select(.path == "~/Sync/iptv" or .path == $p or .id == "iptv")) as $f
          | "Folder: \($f.id) (\($f.path))",
            "Peers:",
            ($f.devices[] | .deviceID as $id |
              "  - \($names[$id] // $id) [\($id[0:12])...]: \(if ($conns.connections[$id].connected // false) then "connected (\($conns.connections[$id].address))" else "disconnected" end)")
        '
      }

      cmd="''${1:-}"
      if [[ -z "$cmd" || "$cmd" == "-h" || "$cmd" == "--help" ]]; then
        usage
        exit 0
      fi
      shift

      case "$cmd" in
        list)        cmd_list ;;
        play)        cmd_play "$@" ;;
        channel)     cmd_channel "$@" ;;
        fetch)       cmd_fetch "$@" ;;
        refresh)     cmd_refresh ;;
        sync-pair)   cmd_sync_pair "$@" ;;
        sync-status) cmd_sync_status ;;
        *)
          echo "Unknown command: $cmd (use 'iptv --help')" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  home = {
    packages = with pkgs; [
      vlc
      iptvCli
    ];

    activation.initIptvDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir -p "${iptvDir}"
      if [ ! -e "${iptvDir}/README.txt" ]; then
        run install -m 644 "${iptvReadmeSeed}" "${iptvDir}/README.txt"
      fi
    '';
  };

  xdg.desktopEntries.iptv-vlc = {
    name = "IPTV (VLC)";
    comment = "Play synced IPTV playlists (~/Sync/iptv) in VLC";
    exec = "${iptvCli}/bin/iptv play";
    icon = "vlc";
    terminal = true;
    categories = [
      "AudioVideo"
      "Video"
    ];
  };

  xdg.dataFile."zsh/site-functions/_iptv".text = ''
    #compdef iptv

    local -a commands
    commands=(
      'list:List IPTV playlists in ~/Sync/iptv with channel counts'
      'play:Open a synced playlist in VLC (or --mpv)'
      'channel:Fuzzy-search channels across synced playlists and play in VLC'
      'fetch:Download an M3U/M3U8 playlist and save its URL for refresh'
      'refresh:Re-download all saved playlist URLs'
      'sync-pair:Pair ~/Sync/iptv over Tailscale-only Syncthing'
      'sync-status:Show Syncthing peer status for ~/Sync/iptv'
    )

    if (( CURRENT == 2 )); then
      _describe 'iptv command' commands
      return
    fi

    case "$words[2]" in
      play|channel)
        _arguments '--mpv[Play in mpv instead of VLC]'
        ;;
      sync-pair)
        local -a targets
        targets=(
          'vault:Pair ~/Sync/iptv with always-on vault server'
          'steamdeck:Pair ~/Sync/iptv with Steam Deck'
          'pixel:Pair ~/Sync/iptv with Pixel 9 Pro XL (pass Device ID)'
          'tablet:Pair ~/Sync/iptv with Galaxy Tab S7+ (pass Device ID)'
        )
        if (( CURRENT == 3 )); then
          _describe 'sync-pair target' targets
        fi
        ;;
    esac
  '';
}
