{ pkgs, ... }:
let
  mediaCli = pkgs.writeShellApplication {
    name = "media";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      findutils
      gnugrep
      openssh
      rsync
      xdg-utils
      yt-dlp
    ];
    text = ''
      set -euo pipefail

      VAULT_SSH_HOST="''${MEDIA_VAULT_HOST:-vault}"
      VAULT_DOMAIN="''${MEDIA_VAULT_DOMAIN:-vault.tail04b7a1.ts.net}"
      REMOTE_MEDIA_DIR="''${MEDIA_REMOTE_DIR:-/srv/media}"
      CONFIG_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/media"
      API_KEY_FILE="$CONFIG_DIR/jellyfin-api-key"

      usage() {
        cat <<'EOF'
      Usage: media <command> [options]

      Manage your self-hosted Jellyfin & *arr media library on vault from hsiq.

      Commands:
        status                      Show vault media disk usage, library counts, and service health
        push <type> <path...> [--subdir <name>]
                                    Upload files/folders via rsync to vault:/srv/media/library/<type>
                                    Types: movies (movie), tv (show), music, clips (clip), home (home-videos)
        yt <url> [--clips|--movies|--tv <show>|--home]
                                    Download video via yt-dlp (MKV + EN/PT subs + thumbnail) and push to vault
        playlist <add|list|remove|sync|stop>
                                    Track YouTube playlists on vault (default: 5 most recent, auto-delete watched)
        iptv                        Inspect ~/Sync/iptv -> vault:/srv/media/iptv Live TV M3U paths
        open [service]              Open a media UI in Brave or launch desktop client
                                    Services: jellyfin (default), desktop, seerr, sonarr, radarr, bazarr, prowlarr, qbit
        scan [set-key <api-key>]    Trigger a Jellyfin library refresh (or save API key to ~/.config/media/ & vault)
        -h, --help                  Show this help message
      EOF
      }

      map_library_type() {
        case "$1" in
          movie|movies) printf 'movies\n' ;;
          tv|show|shows|series) printf 'tv\n' ;;
          music|audio) printf 'music\n' ;;
          clip|clips) printf 'clips\n' ;;
          home|home-video|home-videos) printf 'home-videos\n' ;;
          *)
            echo "Error: unknown library type '$1' (expected: movies, tv, music, clips, home)" >&2
            return 1
            ;;
        esac
      }

      trigger_scan() {
        local quiet="''${1:-0}"
        if [[ ! -r "$API_KEY_FILE" ]]; then
          if [[ "$quiet" -eq 0 ]]; then
            echo "No Jellyfin API key saved at $API_KEY_FILE." >&2
            echo "Create one in Jellyfin -> Dashboard -> API Keys, then run:" >&2
            echo "  media scan set-key <YOUR-API-KEY>" >&2
            return 1
          fi
          return 0
        fi
        local api_key
        api_key="$(tr -d '[:space:]' < "$API_KEY_FILE")"
        if [[ -z "$api_key" ]]; then
          [[ "$quiet" -eq 0 ]] && echo "Error: $API_KEY_FILE is empty." >&2
          return 1
        fi
        curl -fsS -X POST \
          -H "Authorization: MediaBrowser Token=\"$api_key\"" \
          "https://''${VAULT_DOMAIN}:8449/Library/Refresh"
        echo "Triggered Jellyfin library refresh on ''${VAULT_DOMAIN}:8449."
      }

      cmd_status() {
        ssh -o ConnectTimeout=5 -o BatchMode=yes "$VAULT_SSH_HOST" \
          "REMOTE_MEDIA_DIR='$REMOTE_MEDIA_DIR'"' bash -s' <<'REMOTE'
      set -euo pipefail
      echo "=== Storage ($REMOTE_MEDIA_DIR) ==="
      if [ -d "$REMOTE_MEDIA_DIR" ]; then
        df -h "$REMOTE_MEDIA_DIR" --output=source,size,used,avail,pcent,target
        echo ""
        du -sh "$REMOTE_MEDIA_DIR/library" "$REMOTE_MEDIA_DIR/downloads" 2>/dev/null || true
      else
        echo "Directory $REMOTE_MEDIA_DIR does not exist yet (deploy vault first)."
      fi

      echo ""
      echo "=== Library Counts ==="
      for sub in movies tv music clips home-videos; do
        dir="$REMOTE_MEDIA_DIR/library/$sub"
        if [ -d "$dir" ]; then
          cnt="$(find "$dir" -type f 2>/dev/null | wc -l)"
          printf "%-14s %s files\n" "$sub:" "$cnt"
        fi
      done
      if [ -d "$REMOTE_MEDIA_DIR/iptv" ]; then
        iptv_cnt="$(find "$REMOTE_MEDIA_DIR/iptv/" -maxdepth 2 \( -name '*.m3u' -o -name '*.m3u8' \) 2>/dev/null | wc -l)"
        printf "%-14s %s playlists\n" "iptv:" "$iptv_cnt"
      fi

      echo ""
      echo "=== Media Services ==="
      for svc in jellyfin seerr sonarr radarr bazarr prowlarr qbittorrent; do
        if systemctl cat "$svc.service" >/dev/null 2>&1; then
          printf "%-14s %s\n" "$svc" "$(systemctl is-active "$svc" 2>/dev/null || true)"
        else
          printf "%-14s %s\n" "$svc" "disabled"
        fi
      done
      REMOTE
      }

      cmd_push() {
        if [[ $# -lt 2 ]]; then
          echo "Usage: media push <movies|tv|clips|home> <path...> [--subdir <name>]" >&2
          exit 1
        fi

        local lib_type
        lib_type="$(map_library_type "$1")"
        shift

        local subdir=""
        local paths=()
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --subdir)
              if [[ $# -lt 2 ]]; then
                echo "Error: --subdir requires a name" >&2
                exit 1
              fi
              subdir="$2"
              shift 2
              ;;
            -h|--help)
              usage
              exit 0
              ;;
            *)
              paths+=("$1")
              shift
              ;;
          esac
        done

        if [[ ''${#paths[@]} -eq 0 ]]; then
          echo "Error: specify at least one file or directory to upload" >&2
          exit 1
        fi

        local dest="$REMOTE_MEDIA_DIR/library/$lib_type"
        if [[ -n "$subdir" ]]; then
          dest="$dest/$subdir"
        fi

        echo "==> Uploading ''${#paths[@]} item(s) to ''${VAULT_SSH_HOST}:''${dest}/"
        ssh "$VAULT_SSH_HOST" -- mkdir -p "$dest"
        rsync -ahP --chmod=Dg+s,ug+rwX,o+rX -- "''${paths[@]}" "''${VAULT_SSH_HOST}:''${dest}/"
        trigger_scan 1 || true
      }

      cmd_yt() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: media yt <url> [--clips|--movies|--tv <show>|--home]" >&2
          exit 1
        fi

        local url=""
        local lib_type="clips"
        local subdir=""
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --clips) lib_type="clips"; shift ;;
            --movies) lib_type="movies"; shift ;;
            --home) lib_type="home-videos"; shift ;;
            --tv)
              if [[ $# -lt 2 ]]; then
                echo "Error: --tv requires a show name" >&2
                exit 1
              fi
              lib_type="tv"
              subdir="$2"
              shift 2
              ;;
            -h|--help)
              usage
              exit 0
              ;;
            *)
              if [[ -z "$url" ]]; then
                url="$1"
                shift
              else
                echo "Error: unexpected argument '$1'" >&2
                exit 1
              fi
              ;;
          esac
        done

        if [[ -z "$url" ]]; then
          echo "Error: URL is required" >&2
          exit 1
        fi

        YT_TMP_DIR="$(mktemp -d)"
        cleanup_yt() {
          rm -rf "$YT_TMP_DIR"
        }
        trap cleanup_yt EXIT

        echo "==> Downloading via yt-dlp into staging dir..."
        yt-dlp \
          --format "bv*+ba/b" \
          --merge-output-format mkv \
          --embed-subs \
          --sub-langs "en.*,pt.*" \
          --embed-thumbnail \
          --embed-metadata \
          --output "$YT_TMP_DIR/%(title).120B [%(id)s].%(ext)s" \
          "$url"

        local files=()
        mapfile -t files < <(find "$YT_TMP_DIR" -maxdepth 1 -type f | sort)
        if [[ ''${#files[@]} -eq 0 ]]; then
          echo "Error: yt-dlp produced no files" >&2
          exit 1
        fi

        if [[ -n "$subdir" ]]; then
          cmd_push "$lib_type" "''${files[@]}" --subdir "$subdir"
        else
          cmd_push "$lib_type" "''${files[@]}"
        fi
      }

      cmd_iptv() {
        echo "=== Local ~/Sync/iptv ==="
        if [[ -d "$HOME/Sync/iptv" ]]; then
          find "$HOME/Sync/iptv" -maxdepth 2 -type f \( -name '*.m3u' -o -name '*.m3u8' \) | sort || true
        else
          echo "(not found locally)"
        fi

        echo ""
        echo "=== Vault Live TV Paths (paste into Jellyfin -> Dashboard -> Live TV -> M3U Tuner) ==="
        ssh -o ConnectTimeout=5 -o BatchMode=yes "$VAULT_SSH_HOST" \
          "REMOTE_MEDIA_DIR='$REMOTE_MEDIA_DIR'"' bash -s' <<'REMOTE'
      set -euo pipefail
      if [ ! -e "$REMOTE_MEDIA_DIR/iptv" ]; then
        echo "Symlink $REMOTE_MEDIA_DIR/iptv not found (ensure vaultMedia + vaultSyncthing are deployed)."
        exit 0
      fi
      found=0
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        printf '  %s\n' "$f"
        found=1
      done < <(find "$REMOTE_MEDIA_DIR/iptv/" -maxdepth 2 -type f \( -name '*.m3u' -o -name '*.m3u8' \) 2>/dev/null | sort)
      if [ "$found" -eq 0 ]; then
        echo "  (no playlists synced yet — run: iptv fetch <name> <url> && iptv sync-pair vault)"
      fi
      REMOTE
      }

      cmd_open() {
        local target="''${1:-jellyfin}"
        case "$target" in
          desktop|app)
            exec jellyfin-desktop
            ;;
          jellyfin|jf)
            xdg-open "https://''${VAULT_DOMAIN}:8449" >/dev/null 2>&1 &
            ;;
          seerr|requests)
            xdg-open "https://''${VAULT_DOMAIN}:8450" >/dev/null 2>&1 &
            ;;
          sonarr)
            xdg-open "https://''${VAULT_DOMAIN}:8451" >/dev/null 2>&1 &
            ;;
          radarr)
            xdg-open "https://''${VAULT_DOMAIN}:8452" >/dev/null 2>&1 &
            ;;
          bazarr)
            xdg-open "https://''${VAULT_DOMAIN}:8453" >/dev/null 2>&1 &
            ;;
          prowlarr)
            xdg-open "https://''${VAULT_DOMAIN}:8454" >/dev/null 2>&1 &
            ;;
          qbit|qbittorrent)
            xdg-open "https://''${VAULT_DOMAIN}:8455" >/dev/null 2>&1 &
            ;;
          *)
            echo "Unknown service: $target (expected: jellyfin, desktop, seerr, sonarr, radarr, bazarr, prowlarr, qbit)" >&2
            exit 1
            ;;
        esac
      }

      cmd_playlist() {
        local sub="''${1:-list}"
        shift || true
        case "$sub" in
          add)
            if [[ $# -lt 2 ]]; then
              echo "Usage: media playlist add <name> <youtube-playlist-url> [--audio|--video] [--max N] [--order oldest-first|newest-first] [--keep-watched]" >&2
              exit 1
            fi
            local name="$1"
            local url="$2"
            shift 2
            local mode="audio"
            local max_items="5"
            local order="oldest-first"
            local delete_watched="true"
            while [[ $# -gt 0 ]]; do
              case "$1" in
                --audio) mode="audio"; shift ;;
                --video) mode="video"; shift ;;
                --max)
                  if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then
                    echo "Error: --max requires a non-negative integer (e.g. --max 5, or 0 for unlimited)" >&2
                    exit 1
                  fi
                  max_items="$2"
                  shift 2
                  ;;
                --order)
                  if [[ $# -lt 2 || ( "$2" != "oldest-first" && "$2" != "newest-first" ) ]]; then
                    echo "Error: --order must be 'oldest-first' or 'newest-first'" >&2
                    exit 1
                  fi
                  order="$2"
                  shift 2
                  ;;
                --keep-watched) delete_watched="false"; shift ;;
                --delete-watched) delete_watched="true"; shift ;;
                *)
                  echo "Error: unknown option '$1'" >&2
                  exit 1
                  ;;
              esac
            done
            ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" \
              "PL_NAME=$(printf '%q' "$name") PL_URL=$(printf '%q' "$url") PL_MODE=$(printf '%q' "$mode") PL_MAX=$(printf '%q' "$max_items") PL_ORDER=$(printf '%q' "$order") PL_PRUNE=$(printf '%q' "$delete_watched") bash -s" <<'REMOTE'
      set -euo pipefail
      FILE="/var/lib/vault-yt-sync/playlists.json"
      if [ ! -f "$FILE" ]; then
        printf '{"playlists":[]}\n' > "$FILE"
      fi
      TMP="$(mktemp)"
      trap 'rm -f "$TMP"' EXIT
      jq --arg n "$PL_NAME" --arg u "$PL_URL" --arg m "$PL_MODE" \
         --argjson max "$PL_MAX" --arg ord "$PL_ORDER" --argjson del "$PL_PRUNE" '
        .playlists = (
          ((.playlists // []) | map(select((.name | ascii_downcase) != ($n | ascii_downcase))))
          + [{name: $n, url: $u, mode: $m, maxItems: $max, order: $ord, deleteWatched: $del}]
        )
      ' "$FILE" > "$TMP"
      cat "$TMP" > "$FILE"
      echo "Saved [$PL_MODE, max=$PL_MAX, order=$PL_ORDER, deleteWatched=$PL_PRUNE] playlist '$PL_NAME' -> $PL_URL"
      REMOTE
            ;;
          list)
            ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" bash -s <<'REMOTE'
      set -euo pipefail
      DECL="/etc/vault-yt-sync/declarative.json"
      DYN="/var/lib/vault-yt-sync/playlists.json"
      ARCH="/var/lib/vault-yt-sync/archives"
      slugify() {
        printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
      }
      print_rows() {
        local src="$1"
        local json="$2"
        while IFS=$'\t' read -r name mode max_items order del url; do
          [ -n "$name" ] || continue
          slug="$(slugify "$name")"
          cnt=0
          [ -f "$ARCH/''${slug}.txt" ] && cnt="$(wc -l < "$ARCH/''${slug}.txt")"
          printf "%-11s %-5s %-4s %-12s %-5s %-22s %4s  %s\n" "$src" "$mode" "$max_items" "$order" "$del" "$name" "$cnt" "$url"
        done < <(printf '%s\n' "$json" | jq -r '.[] | "\(.name)\t\(.mode // "audio")\t\(.maxItems // 5)\t\(.order // "oldest-first")\t\(.deleteWatched // true)\t\(.url)"')
      }
      printf "%-11s %-5s %-4s %-12s %-5s %-22s %4s  %s\n" "SOURCE" "MODE" "MAX" "ORDER" "PRUNE" "NAME" "SEEN" "URL"
      [ -r "$DECL" ] && print_rows "declarative" "$(cat "$DECL")"
      [ -r "$DYN" ] && print_rows "cli" "$(jq -c '.playlists // []' "$DYN")"
      REMOTE
            ;;
          remove|rm)
            if [[ $# -lt 1 ]]; then
              echo "Usage: media playlist remove <name>" >&2
              exit 1
            fi
            local name="$1"
            ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" \
              "PL_NAME=$(printf '%q' "$name") bash -s" <<'REMOTE'
      set -euo pipefail
      FILE="/var/lib/vault-yt-sync/playlists.json"
      if [ ! -f "$FILE" ]; then
        echo "No CLI playlists file at $FILE."
        exit 0
      fi
      TMP="$(mktemp)"
      trap 'rm -f "$TMP"' EXIT
      jq --arg n "$PL_NAME" '
        .playlists = ((.playlists // []) | map(select((.name | ascii_downcase) != ($n | ascii_downcase))))
      ' "$FILE" > "$TMP"
      cat "$TMP" > "$FILE"
      echo "Removed CLI playlist '$PL_NAME' (already-downloaded files were kept)."
      REMOTE
            ;;
          sync)
            echo "==> Starting vault-yt-sync.service on $VAULT_SSH_HOST (streaming logs)..."
            ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" bash -s <<'REMOTE'
      set -euo pipefail
      sudo systemctl start --no-block vault-yt-sync.service
      sudo journalctl -u vault-yt-sync.service -n 0 -f --no-pager &
      JPID=$!
      trap 'kill "$JPID" 2>/dev/null || true' EXIT
      sleep 1
      while systemctl is-active --quiet vault-yt-sync.service; do
        sleep 1
      done
      sleep 1
      kill "$JPID" 2>/dev/null || true
      REMOTE
            ;;
          stop)
            echo "==> Stopping vault-yt-sync.service on $VAULT_SSH_HOST..."
            ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" 'sudo systemctl stop vault-yt-sync.service'
            echo "Stopped."
            ;;
          -h|--help|help)
            cat <<'EOF'
      Usage: media playlist <add|list|remove|sync|stop>

        add <name> <url> [--audio|--video] [--max N] [--order oldest-first|newest-first] [--keep-watched]
            Track a YouTube playlist (defaults: --audio, --max 5, --order oldest-first, auto-delete watched)
        list        List declarative and CLI-managed YouTube playlists
        remove <name>
                    Stop tracking a CLI-managed playlist (keeps downloaded files)
        sync        Run vault-yt-sync immediately and stream live logs
        stop        Cancel an in-progress vault-yt-sync run
      EOF
            ;;
          *)
            echo "Unknown playlist command: $sub (expected: add, list, remove, sync, stop)" >&2
            exit 1
            ;;
        esac
      }

      cmd_scan() {
        if [[ "''${1:-}" == "set-key" ]]; then
          if [[ -z "''${2:-}" ]]; then
            echo "Usage: media scan set-key <jellyfin-api-key>" >&2
            exit 1
          fi
          mkdir -p "$CONFIG_DIR"
          umask 077
          printf '%s\n' "$2" > "$API_KEY_FILE"
          chmod 600 "$API_KEY_FILE"
          echo "Saved Jellyfin API key to $API_KEY_FILE"
          if ssh -o ConnectTimeout=5 -o BatchMode=yes "$VAULT_SSH_HOST" 'test -d /var/lib/vault-yt-sync' 2>/dev/null; then
            printf '%s\n' "$2" | ssh -o ConnectTimeout=5 "$VAULT_SSH_HOST" \
              'umask 027 && cat > /var/lib/vault-yt-sync/jellyfin-api-key && chmod 640 /var/lib/vault-yt-sync/jellyfin-api-key'
            echo "Synced Jellyfin API key to vault:/var/lib/vault-yt-sync/jellyfin-api-key for auto-refresh."
          fi
          return 0
        fi
        trigger_scan 0
      }

      cmd="''${1:-help}"
      shift || true

      case "$cmd" in
        status) cmd_status "$@" ;;
        push) cmd_push "$@" ;;
        yt) cmd_yt "$@" ;;
        playlist) cmd_playlist "$@" ;;
        iptv) cmd_iptv "$@" ;;
        open) cmd_open "$@" ;;
        scan) cmd_scan "$@" ;;
        -h|--help|help) usage ;;
        *)
          echo "Unknown command: $cmd (use --help)" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  home.packages = [
    mediaCli
    pkgs.jellyfin-desktop
    pkgs.yt-dlp
  ];

  xdg.dataFile."zsh/site-functions/_media".text = ''
    #compdef media

    local -a commands
    commands=(
      'status:Show vault media disk usage, library counts, and service health'
      'push:Upload local files/folders via rsync to vault:/srv/media/library'
      'yt:Download video via yt-dlp and push to vault media library'
      'playlist:Track YouTube playlists on vault (add, list, remove, sync)'
      'iptv:Inspect ~/Sync/iptv -> vault:/srv/media/iptv Live TV M3U paths'
      'open:Open a vault media web UI in Brave or launch jellyfin-desktop'
      'scan:Trigger a Jellyfin library refresh (or set-key)'
    )

    if (( CURRENT == 2 )); then
      _describe 'media command' commands
      return
    fi

    case "$words[2]" in
      push)
        if (( CURRENT == 3 )); then
          _values 'library' movies tv music clips home
        else
          _files
        fi
        ;;
      playlist)
        if (( CURRENT == 3 )); then
          _values 'action' add list remove sync stop
        fi
        ;;
      open)
        _values 'service' jellyfin desktop seerr sonarr radarr bazarr prowlarr qbit
        ;;
      scan)
        _values 'action' set-key
        ;;
    esac
  '';
}
