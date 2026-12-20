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
        mirror [--usb|--wifi] [--screen-off] [--no-audio] [scrcpy args...]
                            Mirror phone screen via scrcpy (auto USB or saved wireless ADB)
        pair <host:port> [code]
                            Pair Android 11+ Wireless Debugging (Settings -> Developer Options)
        connect [host:port] Connect wireless ADB (saves/reuses ~/.config/phone/adb-target)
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

      ensure_wifi_connected() {
        if adb devices | awk 'NR>1 && $2=="device" && $1 ~ /:/ { found=1 } END { exit !found }'; then
          return 0
        fi
        local target=""
        target="$(discover_wifi_target)"
        if [[ -z "$target" && -r "$PHONE_TARGET_FILE" ]]; then
          target="$(tr -d '[:space:]' < "$PHONE_TARGET_FILE")"
        fi
        if [[ -n "$target" ]]; then
          mkdir -p "$PHONE_CONFIG_DIR"
          printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
          echo "==> Connecting wireless ADB ($target)..."
          adb connect "$target" >/dev/null
          return 0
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
            --screen-off) scrcpy_args+=(--turn-screen-off); shift ;;
            --no-audio) scrcpy_args+=(--no-audio); shift ;;
            -h|--help)
              echo "Usage: phone mirror [--usb|--wifi] [--screen-off] [--no-audio] [scrcpy args...]"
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
        elif [[ "$mode" == "wifi" ]]; then
          ensure_wifi_connected || {
            echo "Error: no wireless ADB target saved. Run 'phone connect <host:port>' first." >&2
            return 1
          }
          exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
        else
          if has_usb_device; then
            echo "==> USB device detected; launching scrcpy over USB..."
            exec scrcpy --select-usb "''${scrcpy_args[@]}"
          elif ensure_wifi_connected; then
            echo "==> Launching scrcpy over wireless ADB..."
            exec scrcpy --select-tcpip "''${scrcpy_args[@]}"
          else
            echo "Error: no USB device detected and no wireless ADB target saved." >&2
            echo "Connect via USB or run: phone pair <ip:port> && phone connect <ip:port>" >&2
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
        local target="''${1:-}"
        if [[ -z "$target" ]]; then
          target="$(discover_wifi_target)"
        fi
        if [[ -z "$target" && -r "$PHONE_TARGET_FILE" ]]; then
          target="$(tr -d '[:space:]' < "$PHONE_TARGET_FILE")"
        fi
        if [[ -z "$target" ]]; then
          echo "Usage: phone connect [host:port] (auto-discovers via mDNS when omitted)" >&2
          return 1
        fi
        mkdir -p "$PHONE_CONFIG_DIR"
        printf '%s\n' "$target" > "$PHONE_TARGET_FILE"
        adb connect "$target"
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
          '--screen-off[Turn phone screen off while mirroring]' \
          '--no-audio[Disable audio forwarding]'
        ;;
      push|screenshot)
        _files
        ;;
    esac
  '';
}
