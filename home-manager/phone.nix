{ pkgs, ... }:
let
  phoneCli = pkgs.writeShellApplication {
    name = "phone";
    runtimeInputs = with pkgs; [
      android-tools
      avahi
      coreutils
      gawk
      gnugrep
      scrcpy
      tailscale
    ];
    text = ''
      set -euo pipefail

      PHONE_CONFIG_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/phone"
      PHONE_TARGET_FILE="''${PHONE_CONFIG_DIR}/adb-target"
      PHONE_TS_HOST="''${PHONE_TS_HOST:-pixel-9-pro-xl}"

      usage() {
        cat <<'EOF'
      Usage: phone <command> [options]

      Manage and mirror your Android phone (Pixel 9 Pro XL) from hsiq.

      Commands:
        mirror [--usb|--wifi|--tailscale] [--screen-off] [--no-audio] [scrcpy args...]
                            Mirror phone screen via scrcpy (auto USB, LAN mDNS, saved, or Tailscale)
        webcam [--usb|--wifi|--tailscale] [--facing=back|front] [--size=1920x1080] [--fps=30] [--audio] [scrcpy args...]
                            Stream Pixel camera to v4l2loopback (/dev/video10, 'Pixel Webcam')
        pair <host:port> [code]
                            Pair Android 11+ Wireless Debugging (Settings -> Developer Options)
        connect [--tailscale] [host:port | port]
                            Connect wireless ADB (auto-discovers LAN mDNS; --tailscale uses Tailscale IP)
        disconnect          Disconnect all wireless ADB sessions
        status              Show ADB devices, battery, Android version, and Tailscale status
        push <src...> [dst] Copy files to phone via adb push (default dst: /sdcard/Download/)
        pull <src> [dst]    Copy files from phone via adb pull (default dst: .)
        screenshot [out]    Capture screenshot to ~/Pictures/pixel-<timestamp>.png (or path)
        -h, --help          Show this help message
      EOF
      }

      has_usb_device() {
        adb devices | awk 'NR>1 && $2=="device" && $1 !~ /:/ { found=1 } END { exit !found }'
      }

      discover_wifi_target() {
        avahi-browse -rtp _adb-tls-connect._tcp 2>/dev/null \
          | awk -F';' '$1=="=" && $3=="IPv4" && $8!="" && $9!="" { print $8 ":" $9; exit }' || true
      }

      resolve_tailscale_ip() {
        tailscale ip -4 "$PHONE_TS_HOST" 2>/dev/null | head -n 1 || true
      }

      saved_port() {
        if [[ -r "$PHONE_TARGET_FILE" ]]; then
          local saved
          saved="$(tr -d '[:space:]' < "$PHONE_TARGET_FILE")"
          if [[ "$saved" == *:* ]]; then
            printf '%s\n' "''${saved##*:}"
          fi
        fi
      }

      connect_target() {
        local target="$1"
        local out=""
        out="$(adb connect "$target" 2>&1 || true)"
        printf '%s\n' "$out"
        [[ "$out" == *"connected to"* || "$out" == *"already connected"* ]]
      }

      ensure_wifi_connected() {
        local force_ts="''${1:-0}"
        if [[ "$force_ts" -eq 0 ]] && adb devices | awk 'NR>1 && $2=="device" && $1 ~ /:/ { found=1 } END { exit !found }'; then
          return 0
        fi

        local target=""
        if [[ "$force_ts" -eq 1 ]]; then
          local ts_ip port
          ts_ip="$(resolve_tailscale_ip)"
          port="$(saved_port)"
          if [[ -z "$port" ]]; then
            local lan_t
            lan_t="$(discover_wifi_target)"
            [[ "$lan_t" == *:* ]] && port="''${lan_t##*:}"
          fi
          if [[ -n "$ts_ip" && -n "$port" ]]; then
            target="''${ts_ip}:''${port}"
            echo "==> Connecting wireless ADB over Tailscale ($target)..."
            if connect_target "$target" >/dev/null; then
              mkdir -p "$PHONE_CONFIG_DIR"
              printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
              return 0
            fi
          fi
          return 1
        fi

        target="$(discover_wifi_target)"
        if [[ -n "$target" ]]; then
          echo "==> Connecting wireless ADB via mDNS ($target)..."
          if connect_target "$target" >/dev/null; then
            mkdir -p "$PHONE_CONFIG_DIR"
            printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
            return 0
          fi
        fi

        if [[ -r "$PHONE_TARGET_FILE" ]]; then
          target="$(tr -d '[:space:]' < "$PHONE_TARGET_FILE")"
          if [[ -n "$target" ]]; then
            echo "==> Connecting wireless ADB ($target)..."
            if connect_target "$target" >/dev/null; then
              return 0
            fi
          fi
        fi

        # Final fallback: try Tailscale IP with last known port.
        local ts_ip port
        ts_ip="$(resolve_tailscale_ip)"
        port="$(saved_port)"
        if [[ -n "$ts_ip" && -n "$port" ]]; then
          target="''${ts_ip}:''${port}"
          echo "==> Falling back to Tailscale wireless ADB ($target)..."
          if connect_target "$target" >/dev/null; then
            mkdir -p "$PHONE_CONFIG_DIR"
            printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
            return 0
          fi
        fi
        return 1
      }

      cmd_mirror() {
        local mode="auto"
        local scrcpy_args=(--stay-awake)

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --usb) mode="usb"; shift ;;
            --wifi) mode="wifi"; shift ;;
            --tailscale) mode="tailscale"; shift ;;
            --screen-off) scrcpy_args+=(--turn-screen-off); shift ;;
            --no-audio) scrcpy_args+=(--no-audio); shift ;;
            -h|--help)
              echo "Usage: phone mirror [--usb|--wifi|--tailscale] [--screen-off] [--no-audio] [scrcpy args...]"
              return 0
              ;;
            --)
              shift
              scrcpy_args+=("$@")
              break
              ;;
            *)
              scrcpy_args+=("$1")
              shift
              ;;
          esac
        done

        if [[ "$mode" == "usb" ]]; then
          exec scrcpy --select-usb "''${scrcpy_args[@]}"
        elif [[ "$mode" == "tailscale" ]]; then
          ensure_wifi_connected 1 || {
            echo "Error: could not connect over Tailscale. Run 'phone connect --tailscale <port>' first." >&2
            return 1
          }
          exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
        elif [[ "$mode" == "wifi" ]]; then
          ensure_wifi_connected 0 || {
            echo "Error: no wireless ADB target found. Run 'phone connect <host:port>' first." >&2
            return 1
          }
          exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
        else
          if has_usb_device; then
            echo "==> USB device detected; launching scrcpy over USB..."
            exec scrcpy --select-usb "''${scrcpy_args[@]}"
          elif ensure_wifi_connected 0; then
            echo "==> Launching scrcpy over wireless ADB..."
            exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
          else
            echo "Error: no USB device detected and no wireless ADB target reachable." >&2
            echo "Connect via USB or run: phone pair <ip:port> && phone connect [ip:port]" >&2
            return 1
          fi
        fi
      }

      cmd_webcam() {
        local mode="auto"
        local facing="back"
        local size="1920x1080"
        local fps="30"
        local v4l2_dev="''${PHONE_WEBCAM_DEV:-/dev/video10}"
        local with_audio=0
        local extra_args=()

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --usb) mode="usb"; shift ;;
            --wifi) mode="wifi"; shift ;;
            --tailscale) mode="tailscale"; shift ;;
            --facing=*) facing="''${1#*=}"; shift ;;
            --facing) facing="''${2:?--facing requires back or front}"; shift 2 ;;
            --size=*) size="''${1#*=}"; shift ;;
            --size) size="''${2:?--size requires WxH}"; shift 2 ;;
            --fps=*) fps="''${1#*=}"; shift ;;
            --fps) fps="''${2:?--fps requires a number}"; shift 2 ;;
            --device=*) v4l2_dev="''${1#*=}"; shift ;;
            --device) v4l2_dev="''${2:?--device requires a path}"; shift 2 ;;
            --audio) with_audio=1; shift ;;
            --no-audio) with_audio=0; shift ;;
            -h|--help)
              echo "Usage: phone webcam [--usb|--wifi|--tailscale] [--facing=back|front] [--size=1920x1080] [--fps=30] [--device=/dev/video10] [--audio] [scrcpy args...]"
              return 0
              ;;
            --)
              shift
              extra_args+=("$@")
              break
              ;;
            *)
              extra_args+=("$1")
              shift
              ;;
          esac
        done

        if [[ ! -e "$v4l2_dev" ]]; then
          echo "Error: v4l2loopback device $v4l2_dev not found." >&2
          echo "Ensure workstation.phoneWebcam.enable = true is active and rebooted." >&2
          return 1
        fi

        local scrcpy_args=(
          --video-source=camera
          "--camera-facing=$facing"
          "--camera-size=$size"
          "--camera-fps=$fps"
          "--v4l2-sink=$v4l2_dev"
          --no-playback
        )
        if [[ "$with_audio" -eq 0 ]]; then
          scrcpy_args+=(--no-audio)
        fi
        scrcpy_args+=("''${extra_args[@]}")

        echo "==> Streaming Pixel ($facing camera, $size @ ''${fps}fps) to $v4l2_dev (Ctrl+C to stop)..."
        if [[ "$mode" == "usb" ]]; then
          exec scrcpy --select-usb "''${scrcpy_args[@]}"
        elif [[ "$mode" == "tailscale" ]]; then
          ensure_wifi_connected 1 || {
            echo "Error: could not connect over Tailscale. Run 'phone connect --tailscale <port>' first." >&2
            return 1
          }
          exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
        elif [[ "$mode" == "wifi" ]]; then
          ensure_wifi_connected 0 || {
            echo "Error: no wireless ADB target found. Run 'phone connect <host:port>' first." >&2
            return 1
          }
          exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
        else
          if has_usb_device; then
            exec scrcpy --select-usb "''${scrcpy_args[@]}"
          elif ensure_wifi_connected 0; then
            exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
          else
            echo "Error: no USB device detected and no wireless ADB target reachable." >&2
            return 1
          fi
        fi
      }

      cmd_pair() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: phone pair <host:port> [pairing_code]" >&2
          return 1
        fi
        if [[ $# -ge 2 ]]; then
          adb pair "$1" "$2"
        else
          adb pair "$1"
        fi
      }

      cmd_connect() {
        local use_ts=0
        local arg=""
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --tailscale) use_ts=1; shift ;;
            -h|--help)
              echo "Usage: phone connect [--tailscale] [host:port | port]"
              return 0
              ;;
            *)
              arg="$1"
              shift
              ;;
          esac
        done

        local target=""
        if [[ "$use_ts" -eq 1 ]]; then
          local ts_ip port=""
          ts_ip="$(resolve_tailscale_ip)"
          if [[ -z "$ts_ip" ]]; then
            echo "Error: could not resolve Tailscale IP for $PHONE_TS_HOST" >&2
            return 1
          fi
          if [[ -n "$arg" ]]; then
            port="''${arg##*:}"
          else
            port="$(saved_port)"
            if [[ -z "$port" ]]; then
              local lan_t
              lan_t="$(discover_wifi_target)"
              [[ "$lan_t" == *:* ]] && port="''${lan_t##*:}"
            fi
          fi
          if [[ -z "$port" ]]; then
            echo "Usage: phone connect --tailscale <port> (no saved port yet)" >&2
            return 1
          fi
          target="''${ts_ip}:''${port}"
        else
          target="$arg"
          if [[ -z "$target" ]]; then
            target="$(discover_wifi_target)"
          fi
          if [[ -z "$target" && -r "$PHONE_TARGET_FILE" ]]; then
            target="$(tr -d '[:space:]' < "$PHONE_TARGET_FILE")"
          fi
          if [[ -z "$target" ]]; then
            echo "Usage: phone connect [--tailscale] [host:port | port]" >&2
            return 1
          fi
        fi

        mkdir -p "$PHONE_CONFIG_DIR"
        printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
        connect_target "$target"
      }

      cmd_status() {
        echo "--- Tailscale ($PHONE_TS_HOST) ---"
        tailscale status 2>/dev/null | grep -F "$PHONE_TS_HOST" || echo "Not found in tailscale status"

        echo ""
        echo "--- ADB Devices ---"
        adb devices -l

        if adb get-state >/dev/null 2>&1; then
          echo ""
          echo "--- Device Info ---"
          local model android_ver batt
          model="$(adb shell getprop ro.product.model 2>/dev/null | tr -d '\r' || echo '?')"
          android_ver="$(adb shell getprop ro.build.version.release 2>/dev/null | tr -d '\r' || echo '?')"
          batt="$(adb shell dumpsys battery 2>/dev/null | tr -d '\r' | awk '
            /^[[:space:]]*level:/ { lvl=$2 }
            /^[[:space:]]*status:/ { st=$2 }
            END {
              s = (st==2 ? "Charging" : st==3 ? "Discharging" : st==4 ? "Not charging" : st==5 ? "Full" : "Unknown")
              printf "%s%% (%s)", lvl, s
            }' || echo '?')"
          printf 'Model:     %s (Android %s)\n' "$model" "$android_ver"
          printf 'Battery:   %s\n' "$batt"
        fi
      }

      cmd_push() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: phone push <src...> [remote_dir]" >&2
          return 1
        fi
        local dst="/sdcard/Download/"
        local args=("$@")
        if [[ $# -ge 2 ]]; then
          dst="''${args[$(( $# - 1 ))]}"
          unset 'args[$(( $# - 1 ))]'
        fi
        adb push "''${args[@]}" "$dst"
      }

      cmd_pull() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: phone pull <remote_path> [local_dir]" >&2
          return 1
        fi
        local src="$1"
        local dst="''${2:-.}"
        adb pull "$src" "$dst"
      }

      cmd_screenshot() {
        local out="''${1:-$HOME/Pictures/pixel-$(date +%Y%m%d-%H%M%S).png}"
        mkdir -p "$(dirname "$out")"
        adb exec-out screencap -p > "$out"
        echo "Saved screenshot: $out"
      }

      cmd="''${1:-}"
      if [[ -z "$cmd" || "$cmd" == "-h" || "$cmd" == "--help" ]]; then
        usage
        exit 0
      fi
      shift

      case "$cmd" in
        mirror)     cmd_mirror "$@" ;;
        webcam)     cmd_webcam "$@" ;;
        pair)       cmd_pair "$@" ;;
        connect)    cmd_connect "$@" ;;
        disconnect) adb disconnect ;;
        status)     cmd_status ;;
        push)       cmd_push "$@" ;;
        pull)       cmd_pull "$@" ;;
        screenshot) cmd_screenshot "$@" ;;
        *)
          echo "Unknown command: $cmd (use 'phone --help')" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  home.packages = [ phoneCli ];

  xdg.desktopEntries.phone-mirror = {
    name = "Mirror Pixel 9 Pro XL";
    comment = "Mirror Android screen via scrcpy (USB or wireless ADB)";
    exec = "${phoneCli}/bin/phone mirror";
    icon = "phone";
    terminal = false;
    categories = [ "Utility" ];
  };

  xdg.dataFile."zsh/site-functions/_phone".text = ''
    #compdef phone

    local -a commands
    commands=(
      'mirror:Mirror phone screen via scrcpy'
      'webcam:Stream Pixel camera to v4l2loopback (/dev/video10)'
      'pair:Pair Android 11+ Wireless Debugging'
      'connect:Connect wireless ADB and save target'
      'disconnect:Disconnect wireless ADB sessions'
      'status:Show ADB devices, battery, and Tailscale status'
      'push:Copy files to phone via adb push'
      'pull:Copy files from phone via adb pull'
      'screenshot:Capture phone screenshot to ~/Pictures'
    )

    if (( CURRENT == 2 )); then
      _describe 'phone command' commands
      return
    fi

    case "$words[2]" in
      mirror)
        _arguments \
          '--usb[Force USB connection]' \
          '--wifi[Force wireless ADB connection]' \
          '--tailscale[Force wireless ADB over Tailscale]' \
          '--screen-off[Turn phone screen off while mirroring]' \
          '--no-audio[Disable audio forwarding]'
        ;;
      webcam)
        _arguments \
          '--usb[Force USB connection]' \
          '--wifi[Force wireless ADB connection]' \
          '--tailscale[Force wireless ADB over Tailscale]' \
          '--facing=[Camera facing]:facing:(back front)' \
          '--size=[Camera resolution]:size:(1920x1080 1280x720 3840x2160)' \
          '--fps=[Camera framerate]:fps:(30 60)' \
          '--device=[v4l2loopback device path]:device:_files' \
          '--audio[Forward phone microphone audio]' \
          '--no-audio[Disable audio forwarding (default)]'
        ;;
      connect)
        _arguments '--tailscale[Connect via pixel-9-pro-xl Tailscale IP]'
        ;;
      push|screenshot)
        _files
        ;;
    esac
  '';
}
