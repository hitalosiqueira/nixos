{ pkgs, ... }:
let
  projectorCli = pkgs.writeShellApplication {
    name = "projector";
    runtimeInputs = with pkgs; [
      android-tools
      avahi
      coreutils
      gawk
      gnugrep
      gnused
      iproute2
      wakeonlan
    ];
    text = ''
      set -euo pipefail

      CONFIG_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/projector"
      TARGET_FILE="$CONFIG_DIR/target"
      MAC_FILE="$CONFIG_DIR/mac"
      JELLYFIN_PKG="''${PROJECTOR_JELLYFIN_PKG:-org.jellyfin.androidtv}"

      usage() {
        cat <<'EOF'
      Usage: projector <command> [options]

      Control and automate your Android TV / Google TV projector over LAN wireless ADB.

      Commands:
        setup <ip[:port]> [mac]     Save projector LAN IP[:port] (default :5555) & optional WoL MAC, then connect
        pair <ip:port> [code]       Pair Android 11+ Wireless Debugging (Settings -> Developer Options)
        connect [ip[:port]]         Connect wireless ADB to projector (saved target or Avahi mDNS)
        disconnect                  Disconnect projector wireless ADB session
        on | wake                   Wake projector (optional Wake-on-LAN + ADB KEYCODE_WAKEUP)
        off | sleep                 Put projector to sleep (ADB KEYCODE_SLEEP)
        power                       Toggle power (ADB KEYCODE_POWER)
        movie                       Movie Night scene: wake projector and launch Jellyfin Android TV
        game [deck-mac]             Game Night scene: wake docked Steam Deck (WoL) + projector and launch Moonlight
        launch <app|package>        Launch Android TV app (jellyfin, moonlight, vlc, youtube, smarttube, netflix, spotify, stremio, settings, home, or pkg)
        input <source>              Switch input (hdmi1, hdmi2, hdmi3, hdmi4, tv, source)
        key <keyname>               Send remote key (up, down, left, right, ok, back, home, menu, play, pause, playpause, stop, next, prev, mute, volup, voldown)
        vol <up|down|mute|0-15>     Adjust Android TV media volume
        text <string...>            Type search text into the focused Android TV input box
        install <apk-path>          Sideload an APK onto the projector over wireless ADB
        status                      Show ADB connection, power state, foreground app, volume, and Android version
        -h, --help                  Show this help message
      EOF
      }

      normalize_target() {
        local raw="$1"
        if [[ "$raw" == *:* ]]; then
          printf '%s\n' "$raw"
        else
          printf '%s:5555\n' "$raw"
        fi
      }

      saved_target() {
        if [[ -r "$TARGET_FILE" ]]; then
          tr -d '[:space:]' < "$TARGET_FILE"
        fi
      }

      saved_mac() {
        if [[ -r "$MAC_FILE" ]]; then
          tr -d '[:space:]' < "$MAC_FILE"
        fi
      }

      discover_mdns_target() {
        local candidates
        candidates="$(avahi-browse -rtp _adb-tls-connect._tcp 2>/dev/null \
          | awk -F';' '$1=="=" && $3=="IPv4" && $8!="" && $9!="" { print $8 ":" $9 }' || true)"
        [[ -n "$candidates" ]] || return 0
        local count
        count="$(printf '%s\n' "$candidates" | grep -c . || true)"
        if [[ "$count" -eq 1 ]]; then
          printf '%s\n' "$candidates"
        fi
      }

      resolve_target() {
        if [[ -n "''${1:-}" ]]; then
          normalize_target "$1"
          return 0
        fi
        if [[ -n "''${PROJECTOR_ADB_TARGET:-}" ]]; then
          normalize_target "$PROJECTOR_ADB_TARGET"
          return 0
        fi
        local saved
        saved="$(saved_target)"
        if [[ -n "$saved" ]]; then
          normalize_target "$saved"
          return 0
        fi
        local mdns
        mdns="$(discover_mdns_target)"
        if [[ -n "$mdns" ]]; then
          printf '%s\n' "$mdns"
          return 0
        fi
        echo "Error: no projector target configured. Run: projector setup <projector-ip> [mac]" >&2
        return 1
      }

      discover_mac_ip() {
        local mac
        mac="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
        ip -4 neigh show 2>/dev/null \
          | awk -v m="$mac" 'tolower($5)==m && $1 ~ /^[0-9]+\./ { print $1; exit }' || true
      }

      capture_mac_for_ip() {
        local ip="$1"
        ip -4 neigh show "$ip" 2>/dev/null \
          | awk '$5 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ { print tolower($5); exit }' || true
      }

      ensure_connected() {
        local target
        target="$(resolve_target "''${1:-}")"
        if ! adb devices | awk 'NR>1 && $2=="device" { print $1 }' | grep -Fxq "$target"; then
          adb connect "$target" >/dev/null 2>&1 || true
        fi
        if ! adb devices | awk 'NR>1 && $2=="device" { print $1 }' | grep -Fxq "$target"; then
          local mac new_ip port new_target
          mac="$(saved_mac)"
          if [[ -n "$mac" ]]; then
            new_ip="$(discover_mac_ip "$mac")"
            port="''${target##*:}"
            if [[ -n "$new_ip" && "$new_ip" != "''${target%:*}" ]]; then
              new_target="''${new_ip}:''${port}"
              echo "==> Projector IP changed (MAC $mac -> $new_ip); updating target to $new_target" >&2
              mkdir -p "$CONFIG_DIR"
              printf '%s\n' "$new_target" > "$TARGET_FILE"
              target="$new_target"
              adb connect "$target" >/dev/null 2>&1 || true
            fi
          fi
        fi
        if ! adb devices | awk 'NR>1 && $2=="device" { print $1 }' | grep -Fxq "$target"; then
          echo "Error: could not connect to projector at $target (check Network/Wireless Debugging and accept RSA prompt on screen)." >&2
          return 1
        fi
        printf '%s\n' "$target"
      }

      send_keyevent() {
        local target="$1"
        local code="$2"
        adb -s "$target" shell input keyevent "$code"
      }

      cmd_setup() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector setup <ip[:port]> [mac-address]" >&2
          exit 1
        fi
        local target
        target="$(normalize_target "$1")"
        mkdir -p "$CONFIG_DIR"
        printf '%s\n' "$target" > "$TARGET_FILE"
        echo "Saved projector ADB target: $target"

        if [[ -n "''${2:-}" ]]; then
          printf '%s\n' "$2" > "$MAC_FILE"
          echo "Saved projector MAC: $2"
        fi

        echo "==> Connecting to $target (accept the Allow USB/Network Debugging prompt on the projector)..."
        adb connect "$target"

        if [[ ! -s "$MAC_FILE" ]]; then
          local detected_mac
          detected_mac="$(capture_mac_for_ip "''${target%:*}")"
          if [[ -n "$detected_mac" ]]; then
            printf '%s\n' "$detected_mac" > "$MAC_FILE"
            echo "Auto-saved projector MAC for WoL & IP self-healing: $detected_mac"
          fi
        fi
      }

      cmd_pair() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector pair <ip:port> [pairing-code]" >&2
          exit 1
        fi
        if [[ $# -ge 2 ]]; then
          adb pair "$1" "$2"
        else
          adb pair "$1"
        fi
      }

      cmd_connect() {
        local target
        target="$(resolve_target "''${1:-}")"
        mkdir -p "$CONFIG_DIR"
        printf '%s\n' "$target" > "$TARGET_FILE"
        adb connect "$target"
      }

      cmd_disconnect() {
        local target
        target="$(resolve_target "''${1:-}")"
        adb disconnect "$target"
      }

      cmd_wake() {
        local mac
        mac="$(saved_mac)"
        if [[ -n "$mac" ]]; then
          echo "==> Sending Wake-on-LAN packet to $mac..."
          wakeonlan "$mac" >/dev/null || true
        fi
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" KEYCODE_WAKEUP
        echo "Sent WAKEUP to projector ($target)."
      }

      cmd_sleep() {
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" KEYCODE_SLEEP
        echo "Sent SLEEP to projector ($target)."
      }

      cmd_power() {
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" KEYCODE_POWER
        echo "Toggled POWER on projector ($target)."
      }

      resolve_app_pkg() {
        case "$1" in
          jellyfin|jf) printf '%s\n' "$JELLYFIN_PKG" ;;
          moonlight|ml) printf 'com.limelight\n' ;;
          vlc) printf 'org.videolan.vlc\n' ;;
          youtube|yt) printf 'com.google.android.youtube.tv\n' ;;
          smarttube|st) printf 'com.teamsmart.videomanager.tv\n' ;;
          netflix) printf 'com.netflix.ninja\n' ;;
          spotify) printf 'com.spotify.tv.android\n' ;;
          stremio) printf 'com.stremio.one\n' ;;
          settings) printf 'com.android.tv.settings\n' ;;
          *) printf '%s\n' "$1" ;;
        esac
      }

      launch_pkg() {
        local target="$1"
        local app="$2"
        if [[ "$app" == "home" ]]; then
          send_keyevent "$target" KEYCODE_HOME
          echo "Returned projector ($target) to Home."
          return 0
        fi
        local pkg
        pkg="$(resolve_app_pkg "$app")"
        if [[ "$pkg" == "$JELLYFIN_PKG" ]]; then
          if adb -s "$target" shell am start -n "''${JELLYFIN_PKG}/.ui.startup.StartupActivity" >/dev/null 2>&1; then
            echo "Launched Jellyfin ($pkg) on projector ($target)."
            return 0
          fi
        fi
        adb -s "$target" shell monkey -p "$pkg" -c android.intent.category.LEANBACK_LAUNCHER 1 >/dev/null 2>&1 \
          || adb -s "$target" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null
        echo "Launched $pkg on projector ($target)."
      }

      cmd_movie() {
        local mac
        mac="$(saved_mac)"
        if [[ -n "$mac" ]]; then
          wakeonlan "$mac" >/dev/null || true
        fi
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" KEYCODE_WAKEUP
        sleep 1
        launch_pkg "$target" jellyfin
      }

      cmd_game() {
        local deck_mac="''${1:-98:fc:84:e2:0e:69}"
        echo "==> Sending Wake-on-LAN packet to Steam Deck ($deck_mac)..."
        wakeonlan -i 192.168.1.255 "$deck_mac" >/dev/null || true
        local mac
        mac="$(saved_mac)"
        if [[ -n "$mac" ]]; then
          wakeonlan "$mac" >/dev/null || true
        fi
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" KEYCODE_WAKEUP
        sleep 1
        launch_pkg "$target" moonlight
      }

      cmd_launch() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector launch <jellyfin|moonlight|vlc|youtube|smarttube|netflix|spotify|stremio|settings|home|package>" >&2
          exit 1
        fi
        local target
        target="$(ensure_connected)"
        launch_pkg "$target" "$1"
      }

      cmd_input() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector input <hdmi1|hdmi2|hdmi3|hdmi4|tv|source>" >&2
          exit 1
        fi
        local code
        case "$1" in
          hdmi1) code="KEYCODE_TV_INPUT_HDMI_1" ;;
          hdmi2) code="KEYCODE_TV_INPUT_HDMI_2" ;;
          hdmi3) code="KEYCODE_TV_INPUT_HDMI_3" ;;
          hdmi4) code="KEYCODE_TV_INPUT_HDMI_4" ;;
          tv) code="KEYCODE_TV" ;;
          source|input) code="KEYCODE_TV_INPUT" ;;
          *)
            echo "Error: unknown input '$1' (expected: hdmi1, hdmi2, hdmi3, hdmi4, tv, source)" >&2
            exit 1
            ;;
        esac
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" "$code"
        echo "Switched projector ($target) input -> $1 ($code)."
      }

      cmd_key() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector key <up|down|left|right|ok|back|home|menu|play|pause|playpause|stop|next|prev|mute|volup|voldown>" >&2
          exit 1
        fi
        local code
        case "$1" in
          up) code="KEYCODE_DPAD_UP" ;;
          down) code="KEYCODE_DPAD_DOWN" ;;
          left) code="KEYCODE_DPAD_LEFT" ;;
          right) code="KEYCODE_DPAD_RIGHT" ;;
          ok|enter|select|center) code="KEYCODE_DPAD_CENTER" ;;
          back) code="KEYCODE_BACK" ;;
          home) code="KEYCODE_HOME" ;;
          menu) code="KEYCODE_MENU" ;;
          play) code="KEYCODE_MEDIA_PLAY" ;;
          pause) code="KEYCODE_MEDIA_PAUSE" ;;
          playpause|toggle) code="KEYCODE_MEDIA_PLAY_PAUSE" ;;
          stop) code="KEYCODE_MEDIA_STOP" ;;
          next) code="KEYCODE_MEDIA_NEXT" ;;
          prev|previous) code="KEYCODE_MEDIA_PREVIOUS" ;;
          mute) code="KEYCODE_VOLUME_MUTE" ;;
          volup|+) code="KEYCODE_VOLUME_UP" ;;
          voldown|-) code="KEYCODE_VOLUME_DOWN" ;;
          *)
            echo "Error: unknown key '$1'" >&2
            exit 1
            ;;
        esac
        local target
        target="$(ensure_connected)"
        send_keyevent "$target" "$code"
      }

      cmd_vol() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector vol <up|down|mute|0-15>" >&2
          exit 1
        fi
        local target
        target="$(ensure_connected)"
        case "$1" in
          up|+) send_keyevent "$target" KEYCODE_VOLUME_UP ;;
          down|-) send_keyevent "$target" KEYCODE_VOLUME_DOWN ;;
          mute) send_keyevent "$target" KEYCODE_VOLUME_MUTE ;;
          *)
            if [[ "$1" =~ ^[0-9]+$ ]]; then
              adb -s "$target" shell cmd media_session volume --stream 3 --set "$1"
            else
              echo "Error: invalid volume '$1' (expected: up, down, mute, or integer level)" >&2
              exit 1
            fi
            ;;
        esac
      }

      cmd_text() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: projector text <string...>" >&2
          exit 1
        fi
        local raw="$*"
        # Escape spaces as %s for Android `input text`
        local escaped="''${raw// /%s}"
        local target
        target="$(ensure_connected)"
        adb -s "$target" shell input text "$escaped"
      }

      cmd_install() {
        if [[ $# -lt 1 || ! -f "$1" ]]; then
          echo "Usage: projector install <path-to.apk>" >&2
          exit 1
        fi
        local target
        target="$(ensure_connected)"
        adb -s "$target" install -r "$1"
      }

      cmd_status() {
        local saved mac
        saved="$(saved_target)"
        mac="$(saved_mac)"
        printf 'Saved target: %s\n' "''${saved:-<unset — run projector setup <ip>>}"
        [[ -n "$mac" ]] && printf 'WoL MAC:      %s\n' "$mac"

        local target
        if ! target="$(ensure_connected 2>/dev/null)"; then
          echo "Connection:   offline / unreachable"
          return 0
        fi

        echo "Connection:   connected ($target)"
        local model android wake focus vol
        model="$(adb -s "$target" shell getprop ro.product.model 2>/dev/null | tr -d '\r' || echo '?')"
        android="$(adb -s "$target" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r' || echo '?')"
        wake="$(adb -s "$target" shell dumpsys power 2>/dev/null | grep -m1 -E 'mWakefulness=|Display Power:' | tr -d '\r' | sed 's/^[[:space:]]*//' || echo '?')"
        focus="$(adb -s "$target" shell dumpsys window 2>/dev/null | grep -m1 -E 'mCurrentFocus|mFocusedApp' | tr -d '\r' | sed 's/^[[:space:]]*//' || echo '?')"
        vol="$(adb -s "$target" shell cmd media_session volume --stream 3 --get 2>/dev/null | tr -d '\r' | grep -m1 'volume is' || echo '?')"

        printf 'Model:        %s (Android %s)\n' "$model" "$android"
        printf 'Power:        %s\n' "$wake"
        printf 'Foreground:   %s\n' "$focus"
        printf 'Media volume: %s\n' "$vol"
      }

      cmd="''${1:-help}"
      shift || true

      case "$cmd" in
        setup) cmd_setup "$@" ;;
        pair) cmd_pair "$@" ;;
        connect) cmd_connect "$@" ;;
        disconnect) cmd_disconnect "$@" ;;
        on|wake) cmd_wake "$@" ;;
        off|sleep) cmd_sleep "$@" ;;
        power) cmd_power "$@" ;;
        movie) cmd_movie "$@" ;;
        game) cmd_game "$@" ;;
        launch) cmd_launch "$@" ;;
        input) cmd_input "$@" ;;
        key) cmd_key "$@" ;;
        vol) cmd_vol "$@" ;;
        text) cmd_text "$@" ;;
        install) cmd_install "$@" ;;
        status) cmd_status "$@" ;;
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
  home.packages = [ projectorCli ];

  xdg.desktopEntries.projector-movie-night = {
    name = "Projector Movie Night";
    comment = "Wake Android TV projector and launch Jellyfin";
    exec = "${projectorCli}/bin/projector movie";
    icon = "video-projector";
    terminal = false;
    categories = [
      "AudioVideo"
      "TV"
    ];
  };

  xdg.dataFile."zsh/site-functions/_projector".text = ''
    #compdef projector

    local -a commands
    commands=(
      'setup:Save projector LAN IP[:port] and optional WoL MAC, then connect'
      'pair:Pair Android 11+ Wireless Debugging (ip:port [code])'
      'connect:Connect wireless ADB to projector'
      'disconnect:Disconnect wireless ADB session'
      'on:Wake projector (optional WoL + KEYCODE_WAKEUP)'
      'off:Put projector to sleep (KEYCODE_SLEEP)'
      'power:Toggle projector power'
      'movie:Movie Night scene (wake projector + launch Jellyfin)'
      'game:Game Night scene (wake Steam Deck WoL + projector + launch Moonlight)'
      'launch:Launch Android TV app (jellyfin, moonlight, vlc, youtube, smarttube, netflix, spotify, stremio, settings, home)'
      'input:Switch projector input (hdmi1..hdmi4, tv, source)'
      'key:Send remote control keyevent (up/down/left/right/ok/back/home/play/pause/mute/volup/voldown)'
      'vol:Adjust media volume (up, down, mute, or 0-15)'
      'text:Type search text into focused Android TV input box'
      'install:Sideload an APK onto the projector over ADB'
      'status:Show ADB connection, power state, foreground app, and volume'
    )

    if (( CURRENT == 2 )); then
      _describe 'projector command' commands
      return
    fi

    case "$words[2]" in
      launch)
        _values 'app' jellyfin moonlight vlc youtube smarttube netflix spotify stremio settings home
        ;;
      input)
        _values 'input' hdmi1 hdmi2 hdmi3 hdmi4 tv source
        ;;
      key)
        _values 'key' up down left right ok back home menu play pause playpause stop next prev mute volup voldown
        ;;
      vol)
        _values 'volume' up down mute
        ;;
      install)
        _files -g '*.apk'
        ;;
    esac
  '';
}
