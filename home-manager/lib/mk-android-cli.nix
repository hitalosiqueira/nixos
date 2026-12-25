{
  pkgs,
  lib,
  name,
  label,
  defaultTsHost,
  configDirName ? name,
  envPrefix ? lib.toUpper name,
  screenshotPrefix ? name,
  syncFolderName ? name,
  syncFolderLabel ? label,
  usbSerial ? "",
  excludeUsbSerials ? [ ],
  enableWebcam ? false,
  desktopEntryName ? "Mirror ${label}",
  desktopIcon ? "phone",
}:
let
  excludedSerialsBash = lib.concatMapStringsSep " " lib.escapeShellArg excludeUsbSerials;

  cli = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      android-tools
      avahi
      coreutils
      gawk
      gnugrep
      jq
      openssh
      scrcpy
      syncthing
      tailscale
    ];
    text = ''
      set -euo pipefail

      DEVICE_NAME=${lib.escapeShellArg name}
      DEVICE_LABEL=${lib.escapeShellArg label}
      CONFIG_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/${configDirName}"
      TARGET_FILE="''${CONFIG_DIR}/adb-target"
      TS_HOST="''${${envPrefix}_TS_HOST:-${defaultTsHost}}"
      PINNED_USB_SERIAL="''${${envPrefix}_USB_SERIAL:-${usbSerial}}"
      EXCLUDED_USB_SERIALS=(${excludedSerialsBash})
      SCREENSHOT_PREFIX=${lib.escapeShellArg screenshotPrefix}
      SYNC_DIR="''${${envPrefix}_SYNC_DIR:-$HOME/Sync/${syncFolderName}}"
      SYNC_FOLDER_ID=${lib.escapeShellArg syncFolderName}
      SYNC_FOLDER_LABEL=${lib.escapeShellArg syncFolderLabel}
      VAULT_SSH_HOST="''${${envPrefix}_VAULT_HOST:-vault}"
      LOCAL_HOST="$(hostname -s 2>/dev/null || echo hsiq)"

      usage() {
        cat <<EOF
      Usage: $DEVICE_NAME <command> [options]

      Manage and mirror your $DEVICE_LABEL ($TS_HOST) from hsiq.

      Commands:
        mirror [--usb|--wifi|--tailscale] [--screen-off] [--no-audio] [scrcpy args...]
                            Mirror screen via scrcpy (auto USB, LAN mDNS, saved, or Tailscale)
      ${lib.optionalString enableWebcam ''
        webcam [--usb|--wifi|--tailscale] [--facing=back|front] [--size=1920x1080] [--fps=30] [--audio] [scrcpy args...]
                            Stream camera to v4l2loopback (/dev/video10, 'Pixel Webcam')
      ''}  pair <host:port> [code]
                            Pair Android 11+ Wireless Debugging (Settings -> Developer Options)
        connect [--tailscale] [host:port | port]
                            Connect wireless ADB (auto-discovers LAN mDNS; --tailscale uses Tailscale IP)
        disconnect          Disconnect this device's wireless ADB session
        status              Show ADB status, battery, Android version, and Tailscale status
        push <src...> [dst] Copy files to device via adb push (default dst: /sdcard/Download/)
        pull <src> [dst]    Copy files from device via adb pull (default dst: .)
        screenshot [out]    Capture screenshot to ~/Pictures/''${SCREENSHOT_PREFIX}-<timestamp>.png (or path)
        sync-pair <device-id>
                            Pair ~/Sync/''${SYNC_FOLDER_ID} over Tailscale-only Syncthing (hsiq + vault)
        -h, --help          Show this help message
      EOF
      }

      is_excluded_serial() {
        local candidate="$1"
        local ex
        for ex in "''${EXCLUDED_USB_SERIALS[@]}"; do
          [[ "$candidate" == "$ex" ]] && return 0
        done
        return 1
      }

      resolve_usb_serial() {
        local s
        while IFS= read -r s; do
          [[ -n "$s" ]] || continue
          if [[ -n "$PINNED_USB_SERIAL" ]]; then
            if [[ "$s" == "$PINNED_USB_SERIAL" ]]; then
              printf '%s\n' "$s"
              return 0
            fi
          elif ! is_excluded_serial "$s"; then
            printf '%s\n' "$s"
            return 0
          fi
        done < <(adb devices | awk 'NR>1 && $2=="device" && $1 !~ /:/ { print $1 }')
        return 1
      }

      resolve_tailscale_ip() {
        tailscale ip -4 "$TS_HOST" 2>/dev/null | head -n 1 || true
      }

      saved_target() {
        if [[ -r "$TARGET_FILE" ]]; then
          tr -d '[:space:]' < "$TARGET_FILE"
        fi
      }

      saved_port() {
        local saved
        saved="$(saved_target)"
        if [[ "$saved" == *:* ]]; then
          printf '%s\n' "''${saved##*:}"
        fi
      }

      discover_wifi_target() {
        local ts_ip saved saved_host
        ts_ip="$(resolve_tailscale_ip)"
        saved="$(saved_target)"
        saved_host=""
        [[ "$saved" == *:* ]] && saved_host="''${saved%:*}"

        local candidates
        candidates="$(avahi-browse -rtp _adb-tls-connect._tcp 2>/dev/null \
          | awk -F';' '$1=="=" && $3=="IPv4" && $8!="" && $9!="" { print $8 ":" $9 }' || true)"
        [[ -n "$candidates" ]] || return 0

        # Prefer an mDNS entry matching our saved LAN/Tailscale host if present.
        if [[ -n "$saved_host" ]]; then
          local match
          match="$(printf '%s\n' "$candidates" | awk -F: -v h="$saved_host" '$1==h { print; exit }')"
          if [[ -n "$match" ]]; then
            printf '%s\n' "$match"
            return 0
          fi
        fi
        if [[ -n "$ts_ip" ]]; then
          local ts_match
          ts_match="$(printf '%s\n' "$candidates" | awk -F: -v h="$ts_ip" '$1==h { print; exit }')"
          if [[ -n "$ts_match" ]]; then
            printf '%s\n' "$ts_match"
            return 0
          fi
        fi

        # If only a single wireless ADB device is advertising on LAN, select it.
        local count
        count="$(printf '%s\n' "$candidates" | grep -c . || true)"
        if [[ "$count" -eq 1 ]]; then
          printf '%s\n' "$candidates"
        fi
      }

      find_connected_wifi_serial() {
        local saved ts_ip s
        saved="$(saved_target)"
        ts_ip="$(resolve_tailscale_ip)"

        while IFS= read -r s; do
          [[ -n "$s" ]] || continue
          if [[ -n "$saved" && "$s" == "$saved" ]]; then
            printf '%s\n' "$s"
            return 0
          fi
          if [[ -n "$ts_ip" && "$s" == "''${ts_ip}:"* ]]; then
            printf '%s\n' "$s"
            return 0
          fi
        done < <(adb devices | awk 'NR>1 && $2=="device" && $1 ~ /:/ { print $1 }')
        return 1
      }

      connect_target() {
        local target="$1"
        local out=""
        out="$(adb connect "$target" 2>&1 || true)"
        printf '%s\n' "$out"
        [[ "$out" == *"connected to"* || "$out" == *"already connected"* ]]
      }

      ensure_wifi_serial() {
        local force_ts="''${1:-0}"
        local existing=""
        if [[ "$force_ts" -eq 0 ]]; then
          existing="$(find_connected_wifi_serial || true)"
          if [[ -n "$existing" ]]; then
            printf '%s\n' "$existing"
            return 0
          fi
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
            echo "==> Connecting wireless ADB over Tailscale ($target)..." >&2
            if connect_target "$target" >/dev/null; then
              mkdir -p "$CONFIG_DIR"
              printf '%s\n' "$target" > "$TARGET_FILE"
              printf '%s\n' "$target"
              return 0
            fi
          fi
          return 1
        fi

        target="$(discover_wifi_target)"
        if [[ -n "$target" ]]; then
          echo "==> Connecting wireless ADB via mDNS ($target)..." >&2
          if connect_target "$target" >/dev/null; then
            mkdir -p "$CONFIG_DIR"
            printf '%s\n' "$target" > "$TARGET_FILE"
            printf '%s\n' "$target"
            return 0
          fi
        fi

        target="$(saved_target)"
        if [[ -n "$target" ]]; then
          echo "==> Connecting wireless ADB ($target)..." >&2
          if connect_target "$target" >/dev/null; then
            printf '%s\n' "$target"
            return 0
          fi
        fi

        # Final fallback: try Tailscale IP with last known port.
        local ts_ip port
        ts_ip="$(resolve_tailscale_ip)"
        port="$(saved_port)"
        if [[ -n "$ts_ip" && -n "$port" ]]; then
          target="''${ts_ip}:''${port}"
          echo "==> Falling back to Tailscale wireless ADB ($target)..." >&2
          if connect_target "$target" >/dev/null; then
            mkdir -p "$CONFIG_DIR"
            printf '%s\n' "$target" > "$TARGET_FILE"
            printf '%s\n' "$target"
            return 0
          fi
        fi
        return 1
      }

      resolve_any_serial() {
        local serial=""
        serial="$(resolve_usb_serial || true)"
        if [[ -n "$serial" ]]; then
          printf '%s\n' "$serial"
          return 0
        fi
        serial="$(find_connected_wifi_serial || true)"
        if [[ -n "$serial" ]]; then
          printf '%s\n' "$serial"
          return 0
        fi
        ensure_wifi_serial 0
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
              echo "Usage: $DEVICE_NAME mirror [--usb|--wifi|--tailscale] [--screen-off] [--no-audio] [scrcpy args...]"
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

        local serial=""
        if [[ "$mode" == "usb" ]]; then
          serial="$(resolve_usb_serial || true)"
          if [[ -z "$serial" ]]; then
            echo "Error: no matching USB device detected for $DEVICE_LABEL." >&2
            return 1
          fi
          exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
        elif [[ "$mode" == "tailscale" ]]; then
          serial="$(ensure_wifi_serial 1 || true)"
          if [[ -z "$serial" ]]; then
            echo "Error: could not connect over Tailscale. Run '$DEVICE_NAME connect --tailscale <port>' first." >&2
            return 1
          fi
          exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
        elif [[ "$mode" == "wifi" ]]; then
          serial="$(ensure_wifi_serial 0 || true)"
          if [[ -z "$serial" ]]; then
            echo "Error: no wireless ADB target found. Run '$DEVICE_NAME connect <host:port>' first." >&2
            return 1
          fi
          exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
        else
          serial="$(resolve_usb_serial || true)"
          if [[ -n "$serial" ]]; then
            echo "==> USB device detected ($serial); launching scrcpy over USB..."
            exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
          fi
          serial="$(ensure_wifi_serial 0 || true)"
          if [[ -n "$serial" ]]; then
            echo "==> Launching scrcpy over wireless ADB ($serial)..."
            exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
          fi
          echo "Error: no USB device detected and no wireless ADB target reachable for $DEVICE_LABEL." >&2
          echo "Connect via USB or run: $DEVICE_NAME pair <ip:port> && $DEVICE_NAME connect [ip:port]" >&2
          return 1
        fi
      }

      ${lib.optionalString enableWebcam ''
        cmd_webcam() {
          local mode="auto"
          local facing="back"
          local size="1920x1080"
          local fps="30"
          local v4l2_dev="''${${envPrefix}_WEBCAM_DEV:-/dev/video10}"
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
                echo "Usage: $DEVICE_NAME webcam [--usb|--wifi|--tailscale] [--facing=back|front] [--size=1920x1080] [--fps=30] [--device=/dev/video10] [--audio] [scrcpy args...]"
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

          local serial=""
          if [[ "$mode" == "usb" ]]; then
            serial="$(resolve_usb_serial || true)"
            if [[ -z "$serial" ]]; then
              echo "Error: no matching USB device detected for $DEVICE_LABEL." >&2
              return 1
            fi
          elif [[ "$mode" == "tailscale" ]]; then
            serial="$(ensure_wifi_serial 1 || true)"
            if [[ -z "$serial" ]]; then
              echo "Error: could not connect over Tailscale. Run '$DEVICE_NAME connect --tailscale <port>' first." >&2
              return 1
            fi
          elif [[ "$mode" == "wifi" ]]; then
            serial="$(ensure_wifi_serial 0 || true)"
            if [[ -z "$serial" ]]; then
              echo "Error: no wireless ADB target found. Run '$DEVICE_NAME connect <host:port>' first." >&2
              return 1
            fi
          else
            serial="$(resolve_usb_serial || true)"
            if [[ -z "$serial" ]]; then
              serial="$(ensure_wifi_serial 0 || true)"
            fi
            if [[ -z "$serial" ]]; then
              echo "Error: no USB device detected and no wireless ADB target reachable." >&2
              return 1
            fi
          fi

          echo "==> Streaming $DEVICE_LABEL ($facing camera, $size @ ''${fps}fps) via $serial to $v4l2_dev (Ctrl+C to stop)..."
          exec scrcpy -s "$serial" "''${scrcpy_args[@]}"
        }
      ''}

      cmd_pair() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: $DEVICE_NAME pair <host:port> [pairing_code]" >&2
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
              echo "Usage: $DEVICE_NAME connect [--tailscale] [host:port | port]"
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
            echo "Error: could not resolve Tailscale IP for $TS_HOST" >&2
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
            echo "Usage: $DEVICE_NAME connect --tailscale <port> (no saved port yet)" >&2
            return 1
          fi
          target="''${ts_ip}:''${port}"
        else
          target="$arg"
          if [[ -z "$target" ]]; then
            target="$(discover_wifi_target)"
          fi
          if [[ -z "$target" ]]; then
            target="$(saved_target)"
          fi
          if [[ -z "$target" ]]; then
            echo "Usage: $DEVICE_NAME connect [--tailscale] [host:port | port]" >&2
            return 1
          fi
        fi

        mkdir -p "$CONFIG_DIR"
        printf '%s\n' "$target" > "$TARGET_FILE"
        connect_target "$target"
      }

      cmd_disconnect() {
        local serial=""
        serial="$(find_connected_wifi_serial || true)"
        if [[ -n "$serial" ]]; then
          adb disconnect "$serial"
          return 0
        fi
        local saved
        saved="$(saved_target)"
        if [[ -n "$saved" ]]; then
          adb disconnect "$saved"
        else
          echo "No active or saved wireless ADB target for $DEVICE_LABEL."
        fi
      }

      cmd_status() {
        echo "--- Tailscale ($TS_HOST) ---"
        tailscale status 2>/dev/null | grep -F "$TS_HOST" || echo "Not found in tailscale status"

        echo ""
        echo "--- ADB Devices ---"
        adb devices -l

        local serial=""
        serial="$(resolve_usb_serial || find_connected_wifi_serial || true)"
        if [[ -n "$serial" ]]; then
          echo ""
          echo "--- Device Info ($serial) ---"
          local model android_ver batt
          model="$(adb -s "$serial" shell getprop ro.product.model 2>/dev/null | tr -d '\r' || echo '?')"
          android_ver="$(adb -s "$serial" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r' || echo '?')"
          batt="$(adb -s "$serial" shell dumpsys battery 2>/dev/null | tr -d '\r' | awk '
            /^[[:space:]]*level:/ { lvl=$2 }
            /^[[:space:]]*status:/ { st=$2 }
            END {
              s = (st==2 ? "Charging" : st==3 ? "Discharging" : st==4 ? "Not charging" : st==5 ? "Full" : "Unknown")
              printf "%s%% (%s)", lvl, s
            }' || echo '?')"
          printf 'Model:     %s (Android %s)\n' "$model" "$android_ver"
          printf 'Battery:   %s\n' "$batt"
        else
          echo ""
          echo "No active ADB session for $DEVICE_LABEL (run '$DEVICE_NAME connect' or plug in USB)."
        fi
      }

      cmd_push() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: $DEVICE_NAME push <src...> [remote_dir]" >&2
          return 1
        fi
        local serial
        serial="$(resolve_any_serial)" || {
          echo "Error: no ADB connection available for $DEVICE_LABEL." >&2
          return 1
        }
        local dst="/sdcard/Download/"
        local args=("$@")
        if [[ $# -ge 2 ]]; then
          dst="''${args[$(( $# - 1 ))]}"
          unset 'args[$(( $# - 1 ))]'
        fi
        adb -s "$serial" push "''${args[@]}" "$dst"
      }

      cmd_pull() {
        if [[ $# -lt 1 ]]; then
          echo "Usage: $DEVICE_NAME pull <remote_path> [local_dir]" >&2
          return 1
        fi
        local serial
        serial="$(resolve_any_serial)" || {
          echo "Error: no ADB connection available for $DEVICE_LABEL." >&2
          return 1
        }
        local src="$1"
        local dst="''${2:-.}"
        adb -s "$serial" pull "$src" "$dst"
      }

      cmd_screenshot() {
        local serial
        serial="$(resolve_any_serial)" || {
          echo "Error: no ADB connection available for $DEVICE_LABEL." >&2
          return 1
        }
        local out="''${1:-$HOME/Pictures/''${SCREENSHOT_PREFIX}-$(date +%Y%m%d-%H%M%S).png}"
        mkdir -p "$(dirname "$out")"
        adb -s "$serial" exec-out screencap -p > "$out"
        echo "Saved screenshot: $out"
      }

      cmd_sync_pair() {
        local dev_id="''${1:-}"
        if [[ -z "$dev_id" || "$dev_id" == "-h" || "$dev_id" == "--help" ]]; then
          echo "Usage: $DEVICE_NAME sync-pair <SYNCTHING-DEVICE-ID>" >&2
          echo "Pairs $SYNC_DIR over Tailscale-only Syncthing with $TS_HOST (and vault when reachable)." >&2
          return 0
        fi

        mkdir -p "$SYNC_DIR"
        local local_id folder_id
        local_id="$(syncthing cli show system | jq -r '.myID')"
        if [[ -z "$local_id" || "$local_id" == "null" ]]; then
          echo "Error: failed to read local Syncthing Device ID (is syncthing.service running?)." >&2
          return 1
        fi

        syncthing cli config options global-ann-enabled set false >/dev/null
        syncthing cli config options relays-enabled set false >/dev/null
        syncthing cli config options natenabled set false >/dev/null

        local dev_addr="tcp://''${TS_HOST}:22000"
        if syncthing cli config devices list | grep -Fqx "$dev_id"; then
          if ! syncthing cli config devices "$dev_id" addresses list | grep -Fqx "$dev_addr"; then
            syncthing cli config devices "$dev_id" addresses add "$dev_addr" >/dev/null
          fi
          syncthing cli config devices "$dev_id" compression set metadata >/dev/null
        else
          syncthing cli config devices add \
            --device-id "$dev_id" \
            --name "$TS_HOST" \
            --addresses "$dev_addr" \
            --compression metadata >/dev/null
        fi

        folder_id="$(syncthing cli config dump-json | jq -r --arg p "$SYNC_DIR" --arg id "$SYNC_FOLDER_ID" \
          '.folders[] | select(.path == ("~/Sync/" + $id) or .path == $p or .id == $id) | .id' | head -n 1 || true)"
        if [[ -z "$folder_id" ]]; then
          folder_id="$SYNC_FOLDER_ID"
          syncthing cli config folders add \
            --id "$folder_id" \
            --label "$SYNC_FOLDER_LABEL" \
            --path "$SYNC_DIR" >/dev/null
        fi
        if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$dev_id"; then
          syncthing cli config folders "$folder_id" devices add --device-id "$dev_id" >/dev/null
        fi

        local vault_id=""
        if ssh -o BatchMode=yes -o ConnectTimeout=3 "$VAULT_SSH_HOST" true 2>/dev/null; then
          vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' 2>/dev/null | jq -r '.myID' || true)"
          if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
            echo "==> $VAULT_SSH_HOST is reachable; pairing $TS_HOST and $LOCAL_HOST for folder '$folder_id'..."
            # shellcheck disable=SC2029
            ssh "$VAULT_SSH_HOST" "sudo -u syncthing bash -s -- '$dev_id' '$TS_HOST' '$dev_addr' '$local_id' '$LOCAL_HOST' 'tcp://''${LOCAL_HOST}:22000' '$folder_id' '$SYNC_FOLDER_LABEL' '/var/lib/syncthing/$SYNC_FOLDER_ID'" <<'REMOTE_EOF'
      set -euo pipefail
      DEV_ID="$1"; DEV_NAME="$2"; DEV_ADDR="$3"
      LOC_ID="$4"; LOC_NAME="$5"; LOC_ADDR="$6"
      FOLDER_ID="$7"; FOLDER_LABEL="$8"; FOLDER_PATH="$9"
      ST_ARGS=(--home /var/lib/syncthing/.config/syncthing)

      syncthing "''${ST_ARGS[@]}" cli config options global-ann-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options relays-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options natenabled set false >/dev/null

      add_dev() {
        local id="$1" nm="$2" addr="$3"
        if syncthing "''${ST_ARGS[@]}" cli config devices list | grep -Fqx "$id"; then
          if ! syncthing "''${ST_ARGS[@]}" cli config devices "$id" addresses list | grep -Fqx "$addr"; then
            syncthing "''${ST_ARGS[@]}" cli config devices "$id" addresses add "$addr" >/dev/null
          fi
          syncthing "''${ST_ARGS[@]}" cli config devices "$id" compression set metadata >/dev/null
        else
          syncthing "''${ST_ARGS[@]}" cli config devices add --device-id "$id" --name "$nm" --addresses "$addr" --compression metadata >/dev/null
        fi
      }

      add_dev "$DEV_ID" "$DEV_NAME" "$DEV_ADDR"
      add_dev "$LOC_ID" "$LOC_NAME" "$LOC_ADDR"

      if ! syncthing "''${ST_ARGS[@]}" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders add --id "$FOLDER_ID" --label "$FOLDER_LABEL" --path "$FOLDER_PATH" >/dev/null
      fi
      for pid in "$DEV_ID" "$LOC_ID"; do
        if ! syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$pid"; then
          syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices add --device-id "$pid" >/dev/null
        fi
      done
      REMOTE_EOF
            if ! syncthing cli config devices list | grep -Fqx "$vault_id"; then
              syncthing cli config devices add --device-id "$vault_id" --name "$VAULT_SSH_HOST" --addresses "tcp://''${VAULT_SSH_HOST}:22000" --compression metadata >/dev/null
            fi
            if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$vault_id"; then
              syncthing cli config folders "$folder_id" devices add --device-id "$vault_id" >/dev/null
            fi
          fi
        fi

        echo ""
        echo "==> On your $DEVICE_LABEL (Syncthing-Fork), add these Tailscale-only peers and accept folder '$folder_id':"
        echo "  1. $LOCAL_HOST"
        echo "     Device ID: $local_id"
        echo "     Address:   tcp://''${LOCAL_HOST}:22000"
        if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
          echo "  2. $VAULT_SSH_HOST"
          echo "     Device ID: $vault_id"
          echo "     Address:   tcp://''${VAULT_SSH_HOST}:22000"
        fi
      }

      cmd="''${1:-}"
      if [[ -z "$cmd" || "$cmd" == "-h" || "$cmd" == "--help" ]]; then
        usage
        exit 0
      fi
      shift

      case "$cmd" in
        mirror)     cmd_mirror "$@" ;;
      ${lib.optionalString enableWebcam "  webcam)     cmd_webcam \"$@\" ;;"}
        pair)       cmd_pair "$@" ;;
        connect)    cmd_connect "$@" ;;
        disconnect) cmd_disconnect ;;
        status)     cmd_status ;;
        push)       cmd_push "$@" ;;
        pull)       cmd_pull "$@" ;;
        screenshot) cmd_screenshot "$@" ;;
        sync-pair)  cmd_sync_pair "$@" ;;
        *)
          echo "Unknown command: $cmd (use '$DEVICE_NAME --help')" >&2
          exit 1
          ;;
      esac
    '';
  };

  desktopEntry = {
    name = desktopEntryName;
    comment = "Mirror ${label} screen via scrcpy (USB or wireless ADB)";
    exec = "${cli}/bin/${name} mirror";
    icon = desktopIcon;
    terminal = false;
    categories = [ "Utility" ];
  };

  zshCompletion = ''
    #compdef ${name}

    local -a commands
    commands=(
      'mirror:Mirror ${label} screen via scrcpy'
    ${lib.optionalString enableWebcam "  'webcam:Stream ${label} camera to v4l2loopback (/dev/video10)'"}
      'pair:Pair Android 11+ Wireless Debugging'
      'connect:Connect wireless ADB and save target'
      'disconnect:Disconnect this device wireless ADB session'
      'status:Show ADB status, battery, and Tailscale status'
      'push:Copy files to ${label} via adb push'
      'pull:Copy files from ${label} via adb pull'
      'screenshot:Capture ${label} screenshot to ~/Pictures'
      'sync-pair:Pair ~/Sync/${syncFolderName} over Tailscale-only Syncthing'
    )

    if (( CURRENT == 2 )); then
      _describe '${name} command' commands
      return
    fi

    case "$words[2]" in
      mirror)
        _arguments \
          '--usb[Force USB connection]' \
          '--wifi[Force wireless ADB connection]' \
          '--tailscale[Force wireless ADB over Tailscale]' \
          '--screen-off[Turn device screen off while mirroring]' \
          '--no-audio[Disable audio forwarding]'
        ;;
    ${lib.optionalString enableWebcam ''
      webcam)
        _arguments \
          '--usb[Force USB connection]' \
          '--wifi[Force wireless ADB connection]' \
          '--tailscale[Force wireless ADB over Tailscale]' \
          '--facing=[Camera facing]:facing:(back front)' \
          '--size=[Camera resolution]:size:(1920x1080 1280x720 3840x2160)' \
          '--fps=[Camera framerate]:fps:(30 60)' \
          '--device=[v4l2loopback device path]:device:_files' \
          '--audio[Forward microphone audio]' \
          '--no-audio[Disable audio forwarding (default)]'
        ;;
    ''}
      connect)
        _arguments '--tailscale[Connect via ${defaultTsHost} Tailscale IP]'
        ;;
      push|screenshot)
        _files
        ;;
    esac
  '';
in
{
  inherit cli desktopEntry zshCompletion;
}
