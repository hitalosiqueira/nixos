#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: steamdeck-setup [OPTIONS] <user@host>

Provision a SteamOS Steam Deck over SSH without disabling steamos-readonly:
  1. Installs SSH authorized keys from lib/identity.nix and enables sshd
  2. Installs update-proof Tailscale in /var/opt/tailscale + systemd service + MagicDNS
  3. Installs update-proof Syncthing in ~/.local/bin + lingered user service
  4. Installs declarative Flathub Flatpaks (Sunshine, Bitwarden, Deskflow, VLC,
     ProtonUp-Qt, Flatseal) + standalone Sunshine toggle, extended tablet second
     monitor helper (`deck-second-screen`), and Desktop Mode display prep hooks
  5. Installs static Ludusavi + daily deck-harvest.timer + `deck-emu-check`
     (saves & screenshots -> ~/Sync/steamdeck, retro library status)
  6. Installs portable $HOME CLI tools (rg, fd, fzf, zoxide, btop), Catppuccin tmux & bashrc.d

Options:
  --hostname <name>   Tailscale MagicDNS hostname (default: steamdeck)
  --harden-ssh        Disable SSH password auth in /etc/ssh/sshd_config.d/99-hardening.conf
  --upgrade           Re-download latest Tailscale, Syncthing, Ludusavi & CLI binaries, and update Flatpaks
  --skip-flatpaks     Skip installing/updating Flatpaks
  --skip-harvest      Skip installing Ludusavi and deck-harvest.timer
  --skip-cli          Skip installing portable $HOME CLI tools and dotfiles
  -h, --help          Show this help message

Example:
  nix run ~/nixos#steamdeck-setup -- deck@steamdeck.local
  nix run ~/nixos#steamdeck-setup -- --harden-ssh steamdeck
  nix run ~/nixos#steamdeck-setup -- --upgrade steamdeck
EOF
}

TARGET=""
TS_HOSTNAME="steamdeck"
HARDEN_SSH=0
UPGRADE=0
SKIP_FLATPAKS=0
SKIP_HARVEST=0
SKIP_CLI=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --hostname)
      [[ $# -ge 2 ]] || { echo "Error: --hostname requires a value" >&2; exit 1; }
      TS_HOSTNAME="$2"
      shift 2
      ;;
    --harden-ssh)
      HARDEN_SSH=1
      shift
      ;;
    --upgrade)
      UPGRADE=1
      shift
      ;;
    --skip-flatpaks)
      SKIP_FLATPAKS=1
      shift
      ;;
    --skip-harvest)
      SKIP_HARVEST=1
      shift
      ;;
    --skip-cli)
      SKIP_CLI=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Unknown option: $1 (use --help)" >&2
      exit 1
      ;;
    *)
      if [[ -n "$TARGET" ]]; then
        echo "Unexpected positional argument: $1" >&2
        exit 1
      fi
      TARGET="$1"
      shift
      ;;
  esac
done

if [[ -z "$TARGET" ]]; then
  echo "Error: missing target (e.g. deck@steamdeck.local or steamdeck)" >&2
  usage >&2
  exit 1
fi

AUTHORIZED_KEYS_FILE="${AUTHORIZED_KEYS_FILE:-}"
if [[ -z "$AUTHORIZED_KEYS_FILE" || ! -r "$AUTHORIZED_KEYS_FILE" ]]; then
  echo "Error: AUTHORIZED_KEYS_FILE is not set or unreadable (run via: nix run ~/nixos#steamdeck-setup -- $TARGET)" >&2
  exit 1
fi

TMPDIR_LOCAL="$(mktemp -d)"
CTRL_SOCK="${TMPDIR_LOCAL}/ssh.sock"
REMOTE_TMP="/tmp/steamdeck-setup-$$"

cleanup() {
  ssh -S "$CTRL_SOCK" -O exit "$TARGET" >/dev/null 2>&1 || true
  rm -rf "$TMPDIR_LOCAL"
}
trap cleanup EXIT

SSH_OPTS=(
  -o ControlMaster=auto
  -o "ControlPath=${CTRL_SOCK}"
  -o ControlPersist=120
)

echo "==> Connecting to ${TARGET}..."
# shellcheck disable=SC2029
ssh "${SSH_OPTS[@]}" "$TARGET" "mkdir -p '${REMOTE_TMP}' && chmod 700 '${REMOTE_TMP}'"

echo "==> Uploading authorized keys and provisioning script..."
# shellcheck disable=SC2029
ssh "${SSH_OPTS[@]}" "$TARGET" "cat > '${REMOTE_TMP}/authorized_keys' && chmod 600 '${REMOTE_TMP}/authorized_keys'" < "$AUTHORIZED_KEYS_FILE"

# shellcheck disable=SC2029
ssh "${SSH_OPTS[@]}" "$TARGET" "cat > '${REMOTE_TMP}/provision.sh' && chmod 700 '${REMOTE_TMP}/provision.sh'" <<'REMOTE_EOF'
#!/usr/bin/env bash
set -euo pipefail

REMOTE_TMP="$1"
TS_HOSTNAME="$2"
HARDEN_SSH="$3"
UPGRADE="$4"
SKIP_FLATPAKS="$5"
SKIP_HARVEST="$6"
SKIP_CLI="$7"

install_github_tar_bin() {
  local repo="$1"
  local pattern="$2"
  local bin_name="$3"
  local dest="$HOME/.local/bin/${bin_name}"

  if [[ "$UPGRADE" -eq 0 && -x "$dest" ]]; then
    echo "  ${bin_name} already installed (pass --upgrade to update)."
    return 0
  fi

  local url
  url="$(curl -fsSL "https://api.github.com/repos/${repo}/releases/latest" \
    | grep -oE "https://[^\"]+${pattern}" | head -n 1 || true)"
  if [[ -z "$url" ]]; then
    echo "  Warning: could not resolve ${bin_name} release URL from ${repo}; skipping." >&2
    return 0
  fi

  echo "  Downloading ${bin_name} (${url##*/})..."
  local workdir="${REMOTE_TMP}/pkg-${bin_name}"
  rm -rf "$workdir"
  mkdir -p "$workdir"
  local archive="${workdir}/${url##*/}"
  curl -fsSL "$url" -o "$archive"

  case "$archive" in
    *.tar.gz|*.tgz) tar -xzf "$archive" -C "$workdir" ;;
    *.tar.bz2|*.tbz) tar -xjf "$archive" -C "$workdir" ;;
    *.tar.xz) tar -xJf "$archive" -C "$workdir" ;;
    *)
      echo "  Warning: unsupported archive format for ${bin_name}: ${archive}" >&2
      return 0
      ;;
  esac

  local found
  found="$(find "$workdir" -type f -name "$bin_name" | head -n 1 || true)"
  if [[ -n "$found" ]]; then
    install -m 755 "$found" "$dest"
  else
    echo "  Warning: binary ${bin_name} not found inside ${archive}" >&2
  fi
}

echo ""
echo "=== [1/6] SSH Keys & sshd ==="
mkdir -p "$HOME/.ssh" "$HOME/.local/bin"
chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"

while IFS= read -r key; do
  [[ -z "$key" ]] && continue
  if ! grep -Fqx "$key" "$HOME/.ssh/authorized_keys"; then
    printf '%s\n' "$key" >> "$HOME/.ssh/authorized_keys"
    echo "Added SSH public key."
  fi
done < "${REMOTE_TMP}/authorized_keys"

sudo systemctl enable --now sshd

if [[ "$HARDEN_SSH" -eq 1 ]]; then
  echo "Applying SSH key-only hardening (/etc/ssh/sshd_config.d/99-hardening.conf)..."
  sudo install -d -m 755 /etc/ssh/sshd_config.d
  sudo tee /etc/ssh/sshd_config.d/99-hardening.conf >/dev/null <<'SSHD_EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowAgentForwarding no
X11Forwarding no
MaxAuthTries 3
SSHD_EOF
  sudo sshd -t
  sudo systemctl reload sshd
  echo "SSH hardened (key-only authentication enabled)."
else
  echo "Skipping SSH password-auth disable (re-run with --harden-ssh after verifying key login)."
fi

echo ""
echo "=== [2/6] Update-Proof Tailscale (/var/opt/tailscale) ==="
TS_BIN_DIR="/var/opt/tailscale/bin"
if [[ "$UPGRADE" -eq 1 || ! -x "${TS_BIN_DIR}/tailscaled" || ! -x "${TS_BIN_DIR}/tailscale" ]]; then
  TS_TARBALL="$(curl -fsSL "https://pkgs.tailscale.com/stable/" | grep -oE 'tailscale_[0-9]+\.[0-9]+\.[0-9]+_amd64\.tgz' | head -n 1)"
  if [[ -z "$TS_TARBALL" ]]; then
    echo "Error: failed to resolve latest Tailscale amd64 tarball URL" >&2
    exit 1
  fi
  echo "Downloading ${TS_TARBALL}..."
  curl -fsSL "https://pkgs.tailscale.com/stable/${TS_TARBALL}" -o "${REMOTE_TMP}/tailscale.tgz"
  tar -xzf "${REMOTE_TMP}/tailscale.tgz" -C "${REMOTE_TMP}"
  TS_EXTRACTED="$(find "${REMOTE_TMP}" -maxdepth 1 -type d -name 'tailscale_*_amd64' | head -n 1)"
  sudo install -d -m 755 "${TS_BIN_DIR}" /var/lib/tailscale
  sudo systemctl stop tailscaled 2>/dev/null || true
  sudo install -m 755 "${TS_EXTRACTED}/tailscaled" "${TS_BIN_DIR}/tailscaled"
  sudo install -m 755 "${TS_EXTRACTED}/tailscale" "${TS_BIN_DIR}/tailscale"
else
  echo "Tailscale already installed at ${TS_BIN_DIR} (pass --upgrade to update)."
fi

ln -sfn "${TS_BIN_DIR}/tailscale" "$HOME/.local/bin/tailscale"

# Expose /var/opt/tailscale/bin on PATH for both interactive and non-interactive SSH sessions.
sudo install -d -m 755 /etc/profile.d
sudo tee /etc/profile.d/tailscale.sh >/dev/null <<'TS_PROFILE_EOF'
case ":${PATH}:" in
  *:/var/opt/tailscale/bin:*) ;;
  *) export PATH="${PATH}:/var/opt/tailscale/bin" ;;
esac
TS_PROFILE_EOF
sudo chmod 644 /etc/profile.d/tailscale.sh

if grep -Fq 'PATH DEFAULT=/usr/local/sbin:/usr/local/bin:/usr/bin:/var/opt/tailscale/bin' /etc/security/pam_env.conf 2>/dev/null; then
  sudo sed -i 's|^PATH DEFAULT=/usr/local/sbin:/usr/local/bin:/usr/bin:/var/opt/tailscale/bin$|PATH OVERRIDE=/usr/local/sbin:/usr/local/bin:/usr/bin:/var/opt/tailscale/bin|' /etc/security/pam_env.conf
elif ! grep -Fq '/var/opt/tailscale/bin' /etc/security/pam_env.conf 2>/dev/null; then
  printf '\n# Added by steamdeck-setup for non-interactive SSH\nPATH OVERRIDE=/usr/local/sbin:/usr/local/bin:/usr/bin:/var/opt/tailscale/bin\n' | sudo tee -a /etc/security/pam_env.conf >/dev/null
fi

# Wire NetworkManager and systemd-resolved together so Tailscale MagicDNS works on SteamOS.
DNS_CHANGED=0
if [[ ! -f /etc/NetworkManager/conf.d/dns.conf ]] || ! grep -Fq 'dns=systemd-resolved' /etc/NetworkManager/conf.d/dns.conf; then
  sudo install -d -m 755 /etc/NetworkManager/conf.d
  sudo tee /etc/NetworkManager/conf.d/dns.conf >/dev/null <<'NM_DNS_EOF'
[main]
dns=systemd-resolved
NM_DNS_EOF
  DNS_CHANGED=1
fi

if [[ "$(readlink -f /etc/resolv.conf 2>/dev/null || true)" != "/run/systemd/resolve/stub-resolv.conf" ]]; then
  sudo systemctl enable --now systemd-resolved
  sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
  DNS_CHANGED=1
fi

sudo tee /etc/systemd/system/tailscaled.service >/dev/null <<'TS_UNIT_EOF'
[Unit]
Description=Tailscale node agent (SteamOS update-proof)
Documentation=https://tailscale.com/kb/
Wants=network-pre.target
After=network-pre.target NetworkManager.service systemd-resolved.service

[Service]
ExecStartPre=/var/opt/tailscale/bin/tailscaled --cleanup
ExecStart=/var/opt/tailscale/bin/tailscaled --state=/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock --port=41641
ExecStopPost=/var/opt/tailscale/bin/tailscaled --cleanup
Restart=on-failure
RuntimeDirectory=tailscale
RuntimeDirectoryMode=0755
StateDirectory=tailscale
StateDirectoryMode=0700
CacheDirectory=tailscale
CacheDirectoryMode=0750
Type=notify

[Install]
WantedBy=multi-user.target
TS_UNIT_EOF

sudo systemctl daemon-reload
if [[ "$DNS_CHANGED" -eq 1 ]]; then
  echo "Reloading systemd-resolved and NetworkManager for MagicDNS..."
  sudo systemctl restart systemd-resolved NetworkManager
  sudo systemctl enable tailscaled
  sudo systemctl restart tailscaled
else
  sudo systemctl enable --now tailscaled
fi
if "${TS_BIN_DIR}/tailscale" status --json 2>/dev/null | grep -Fq '"BackendState": "Running"'; then
  sudo "${TS_BIN_DIR}/tailscale" set --hostname="${TS_HOSTNAME}" --operator="${USER}"
else
  sudo "${TS_BIN_DIR}/tailscale" up --hostname="${TS_HOSTNAME}" --operator="${USER}"
fi

echo ""
echo "=== [3/6] Update-Proof Syncthing (~/.local/bin/syncthing) ==="
ST_BIN="$HOME/.local/bin/syncthing"
if [[ "$UPGRADE" -eq 1 || ! -x "$ST_BIN" ]]; then
  ST_URL="$(curl -fsSL "https://api.github.com/repos/syncthing/syncthing/releases/latest" | grep -oE 'https://[^"]+syncthing-linux-amd64-v[^"]+\.tar\.gz' | head -n 1)"
  if [[ -z "$ST_URL" ]]; then
    echo "Error: failed to resolve latest Syncthing linux-amd64 release URL" >&2
    exit 1
  fi
  echo "Downloading ${ST_URL}..."
  curl -fsSL "$ST_URL" -o "${REMOTE_TMP}/syncthing.tar.gz"
  tar -xzf "${REMOTE_TMP}/syncthing.tar.gz" -C "${REMOTE_TMP}"
  ST_EXTRACTED="$(find "${REMOTE_TMP}" -maxdepth 1 -type d -name 'syncthing-linux-amd64-*' | head -n 1)"
  systemctl --user stop syncthing.service 2>/dev/null || true
  install -m 755 "${ST_EXTRACTED}/syncthing" "$ST_BIN"
else
  echo "Syncthing already installed at ${ST_BIN} (pass --upgrade to update)."
fi

mkdir -p "$HOME/.config/systemd/user" "$HOME/Sync/steamdeck/saves" "$HOME/Sync/steamdeck/screenshots"
cat > "$HOME/.config/systemd/user/syncthing.service" <<'ST_UNIT_EOF'
[Unit]
Description=Syncthing - Open Source Continuous File Synchronization
Documentation=man:syncthing(1)
After=network-online.target

[Service]
ExecStart=%h/.local/bin/syncthing serve --no-browser --no-restart --gui-address=127.0.0.1:8384
Restart=on-failure
RestartSec=5
SuccessExitStatus=3 4
RestartForceExitStatus=3 4

[Install]
WantedBy=default.target
ST_UNIT_EOF

sudo loginctl enable-linger "${USER}"
systemctl --user daemon-reload
systemctl --user enable --now syncthing.service

echo ""
echo "=== [4/6] Declarative Flatpaks + On-Demand Sunshine & Display Prep ==="
FLATPAKS=(
  dev.lizardbyte.app.Sunshine
  com.bitwarden.desktop
  org.deskflow.deskflow
  org.videolan.VLC
  net.davidotek.pupgui2
  com.github.tchx84.Flatseal
)

if [[ "$SKIP_FLATPAKS" -eq 0 ]]; then
  flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install --user -y flathub "${FLATPAKS[@]}"
  if [[ "$UPGRADE" -eq 1 ]]; then
    echo "Updating user Flatpaks..."
    flatpak update --user -y
  fi
  # Allow Sunshine Flatpak to invoke host sunshine-display-prep via flatpak-spawn.
  flatpak override --user --talk-name=org.freedesktop.Flatpak dev.lizardbyte.app.Sunshine
else
  echo "Skipping Flatpak installation (--skip-flatpaks)."
fi

cat > "$HOME/.local/bin/sunshine-display-prep" <<'PREP_EOF'
#!/usr/bin/env bash
set -euo pipefail

# Leave eDP-1 untouched when running in extended second-screen mode.
if [[ -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/deck-second-screen.active" ]]; then
  exit 0
fi

# In Gaming Mode (Gamescope, no plasmashell), toggle GAMESCOPE_COMPOSITE_FORCE so
# Gamescope always composites onto DRM plane 0 while streaming (prevents KMS
# "Couldn't get drm fb for plane [0]: Invalid argument" grey screens & frame drops).
if ! pgrep -x plasmashell >/dev/null 2>&1; then
  if command -v xprop >/dev/null 2>&1 && [[ -S /tmp/.X11-unix/X0 ]]; then
    case "${1:-}" in
      do)
        DISPLAY=:0 xprop -root -f GAMESCOPE_COMPOSITE_FORCE 32c -set GAMESCOPE_COMPOSITE_FORCE 1 >/dev/null 2>&1 || true
        ;;
      undo)
        DISPLAY=:0 xprop -root -f GAMESCOPE_COMPOSITE_FORCE 32c -set GAMESCOPE_COMPOSITE_FORCE 0 >/dev/null 2>&1 || true
        ;;
    esac
  fi
  exit 0
fi

if ! command -v kscreen-doctor >/dev/null 2>&1; then
  exit 0
fi

output="$(kscreen-doctor -o 2>/dev/null | sed -E 's/\x1B\[[0-9;]*[mK]//g' | awk '/Output:/ {print $3; exit}')"
[[ -n "$output" ]] || exit 0

case "${1:-}" in
  do)
    w="${SUNSHINE_CLIENT_WIDTH:-}"
    h="${SUNSHINE_CLIENT_HEIGHT:-}"
    fps="${SUNSHINE_CLIENT_FPS:-60}"
    if [[ -n "$w" && -n "$h" ]]; then
      kscreen-doctor "output.${output}.mode.${w}x${h}@${fps}" >/dev/null 2>&1 || true
    fi
    ;;
  undo)
    kscreen-doctor "output.${output}.mode.1280x800@60" >/dev/null 2>&1 || true
    ;;
esac
PREP_EOF
chmod 755 "$HOME/.local/bin/sunshine-display-prep"

cat > "$HOME/.local/bin/deck-stream-toggle" <<'TOGGLE_EOF'
#!/usr/bin/env bash
set -euo pipefail

notify() {
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "Sunshine" "Steam Deck Streaming" "$1" 2>/dev/null || true
  fi
  echo "$1"
}

action="${1:-toggle}"
case "$action" in
  on|start)
    systemctl --user start sunshine.service
    notify "Sunshine started — connect Moonlight to steamdeck.local (LAN) or steamdeck (Tailscale)."
    ;;
  off|stop)
    systemctl --user stop sunshine.service
    notify "Sunshine stopped."
    ;;
  enable)
    systemctl --user enable --now sunshine.service
    notify "Sunshine enabled at boot and running (standalone tablet streaming ready)."
    ;;
  disable)
    systemctl --user disable --now sunshine.service
    notify "Sunshine disabled at boot and stopped."
    ;;
  status)
    printf 'sunshine.service: %s (enabled: %s)\n' \
      "$(systemctl --user is-active sunshine.service 2>/dev/null || true)" \
      "$(systemctl --user is-enabled sunshine.service 2>/dev/null || true)"
    ;;
  toggle)
    if systemctl --user is-active --quiet sunshine.service; then
      systemctl --user stop sunshine.service
      notify "Sunshine stopped."
    else
      systemctl --user start sunshine.service
      notify "Sunshine started — ready for Moonlight (steamdeck.local / steamdeck)."
    fi
    ;;
  -h|--help)
    echo "Usage: deck-stream-toggle [toggle|on|off|enable|disable|status]"
    ;;
  *)
    echo "Unknown action: $action (expected toggle|on|off|enable|disable|status)" >&2
    exit 1
    ;;
esac
TOGGLE_EOF
chmod 755 "$HOME/.local/bin/deck-stream-toggle"

cat > "$HOME/.local/bin/deck-second-screen" <<'SECOND_EOF'
#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
STATE_FILE="${STATE_DIR}/deck-second-screen.active"
VMON_PID_FILE="${STATE_DIR}/deck-second-screen-vmon.pid"
SUNSHINE_CONF="$HOME/.config/sunshine/sunshine.conf"
SUNSHINE_BAK="${STATE_DIR}/sunshine.conf.pre-second-screen"

RES="${SUNSHINE_CLIENT_WIDTH:+${SUNSHINE_CLIENT_WIDTH}x${SUNSHINE_CLIENT_HEIGHT:-1200}}"
RES="${RES:-1920x1200}"
FPS="${SUNSHINE_CLIENT_FPS:-60}"
POS="right"
SCALE="1"

notify() {
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "Tablet Second Monitor" "Steam Deck Extended Display" "$1" 2>/dev/null || true
  fi
  echo "$1"
}

list_outputs() {
  kscreen-doctor -o 2>/dev/null | sed -E 's/\x1B\[[0-9;]*[mK]//g' | awk '/Output:/ { print $3 }'
}

set_sunshine_output() {
  local idx="$1"
  mkdir -p "$(dirname "$SUNSHINE_CONF")"
  touch "$SUNSHINE_CONF"
  if [[ ! -f "$SUNSHINE_BAK" ]]; then
    cp "$SUNSHINE_CONF" "$SUNSHINE_BAK"
  fi
  if grep -Eq '^[[:space:]]*output_name[[:space:]]*=' "$SUNSHINE_CONF"; then
    sed -i -E "s|^[[:space:]]*output_name[[:space:]]*=.*|output_name = ${idx}|" "$SUNSHINE_CONF"
  else
    printf 'output_name = %s\n' "$idx" >> "$SUNSHINE_CONF"
  fi
}

restore_sunshine_conf() {
  if [[ -f "$SUNSHINE_BAK" ]]; then
    mv "$SUNSHINE_BAK" "$SUNSHINE_CONF"
  fi
}

cmd_status() {
  echo "--- Session ---"
  if pgrep -x gamescope-session >/dev/null 2>&1 || pgrep -x gamescope >/dev/null 2>&1; then
    echo "Mode:       Game Mode (Gamescope — single display; use Moonlight mirror)"
  elif pgrep -x plasmashell >/dev/null 2>&1; then
    echo "Mode:       Desktop Mode (KDE Plasma, ${XDG_SESSION_TYPE:-unknown})"
  else
    echo "Mode:       Headless / Unknown"
  fi
  if [[ -f "$STATE_FILE" ]]; then
    echo "Extended:   ACTIVE ($(cat "$STATE_FILE"))"
  else
    echo "Extended:   inactive"
  fi
  printf 'krfb-vmon:  %s\n' "$(command -v krfb-virtualmonitor 2>/dev/null || echo 'not installed')"
  printf 'Sunshine:   %s (enabled: %s)\n' \
    "$(systemctl --user is-active sunshine.service 2>/dev/null || true)" \
    "$(systemctl --user is-enabled sunshine.service 2>/dev/null || true)"
  if command -v kscreen-doctor >/dev/null 2>&1; then
    echo ""
    echo "--- Outputs ---"
    kscreen-doctor -o 2>/dev/null | sed -E 's/\x1B\[[0-9;]*[mK]//g' | grep -E 'Output:|enabled|disabled|Geometry:' || true
  fi
}

cmd_stop() {
  if [[ -f "$VMON_PID_FILE" ]]; then
    vpid="$(cat "$VMON_PID_FILE" 2>/dev/null || true)"
    if [[ -n "$vpid" ]] && kill -0 "$vpid" 2>/dev/null; then
      kill "$vpid" 2>/dev/null || true
    fi
    rm -f "$VMON_PID_FILE"
  fi
  restore_sunshine_conf
  rm -f "$STATE_FILE"
  if systemctl --user is-active --quiet sunshine.service; then
    systemctl --user restart sunshine.service || true
  fi
  notify "Extended tablet second monitor stopped; Sunshine restored to primary display."
}

cmd_start() {
  if ! command -v kscreen-doctor >/dev/null 2>&1 || ! pgrep -x plasmashell >/dev/null 2>&1; then
    echo "Error: extended second monitor requires KDE Desktop Mode (switch via 'deck mode desktop')." >&2
    echo "Tip: In Game Mode (Gamescope), launch Moonlight -> 'Desktop' to mirror the Deck onto your Galaxy Tab S7+." >&2
    return 1
  fi

  local primary secondary=""
  primary="$(list_outputs | head -n 1 || true)"
  secondary="$(list_outputs | sed -n '2p' || true)"

  if [[ -z "$primary" ]]; then
    echo "Error: could not detect primary display via kscreen-doctor." >&2
    return 1
  fi

  if [[ -z "$secondary" ]]; then
    if [[ -n "${WAYLAND_DISPLAY:-}" ]] && command -v krfb-virtualmonitor >/dev/null 2>&1; then
      echo "==> Spawning KWin Wayland virtual monitor (TabletExt ${RES}, scale ${SCALE})..."
      krfb-virtualmonitor --name TabletExt --resolution "$RES" --scale "$SCALE" --port 5999 --password "$(head -c 12 /dev/urandom | base64)" >/dev/null 2>&1 &
      echo "$!" > "$VMON_PID_FILE"
      for _ in $(seq 1 10); do
        sleep 0.4
        secondary="$(list_outputs | grep -Fxv "$primary" | head -n 1 || true)"
        [[ -n "$secondary" ]] && break
      done
    fi
  fi

  if [[ -z "$secondary" ]]; then
    echo "Error: no secondary output detected and krfb-virtualmonitor is unavailable in this session (${XDG_SESSION_TYPE:-unknown})." >&2
    echo "Options:" >&2
    echo "  1. Mirror mode (works immediately in Game & Desktop Mode): connect Moonlight -> 'Desktop'." >&2
    echo "  2. Hardware-accelerated extended 2nd screen (X11 & Wayland): plug an HDMI/USB-C EDID dummy plug into a USB-C hub." >&2
    echo "  3. Software virtual display: requires a KDE Plasma 6 Wayland session with krfb-virtualmonitor." >&2
    return 1
  fi

  local px=0 py=0 sx=1280 sy=0
  local w="${RES%x*}"
  local h="${RES#*x}"
  case "$POS" in
    right) sx=1280; sy=0 ;;
    left)  px="$w"; py=0; sx=0; sy=0 ;;
    above) px=0; py="$h"; sx=0; sy=0 ;;
    below) sx=0; sy=800 ;;
  esac

  kscreen-doctor \
    "output.${primary}.enable" \
    "output.${primary}.position.${px},${py}" \
    "output.${secondary}.enable" \
    "output.${secondary}.mode.${RES}@${FPS}" \
    "output.${secondary}.position.${sx},${sy}" >/dev/null 2>&1 \
    || kscreen-doctor "output.${primary}.enable" "output.${secondary}.enable" "output.${secondary}.position.${sx},${sy}" >/dev/null 2>&1 || true

  printf '%s (%s %s@%s pos=%s)\n' "$secondary" "$primary" "$RES" "$FPS" "$POS" > "$STATE_FILE"
  set_sunshine_output "1"
  systemctl --user restart sunshine.service
  notify "Extended 2nd monitor ready ($secondary ${RES}@${FPS} ${POS} of $primary). Connect Moonlight on Galaxy Tab S7+."
}

action="${1:-status}"
if [[ "$action" != -* ]]; then
  shift || true
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --res=*) RES="${1#*=}"; shift ;;
    --res) RES="${2:?--res requires WxH}"; shift 2 ;;
    --fps=*) FPS="${1#*=}"; shift ;;
    --fps) FPS="${2:?--fps requires number}"; shift 2 ;;
    --pos=*) POS="${1#*=}"; shift ;;
    --pos) POS="${2:?--pos requires right|left|above|below}"; shift 2 ;;
    --scale=*) SCALE="${1#*=}"; shift ;;
    --scale) SCALE="${2:?--scale requires number}"; shift 2 ;;
    -h|--help)
      echo "Usage: deck-second-screen <start|stop|toggle|status> [--res 1920x1200] [--fps 60] [--pos right|left|above|below] [--scale 1]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

case "$action" in
  start)  cmd_start ;;
  stop)   cmd_stop ;;
  toggle)
    if [[ -f "$STATE_FILE" ]]; then
      cmd_stop
    else
      cmd_start
    fi
    ;;
  status) cmd_status ;;
  -h|--help)
    echo "Usage: deck-second-screen <start|stop|toggle|status> [--res 1920x1200] [--fps 60] [--pos right|left|above|below] [--scale 1]"
    ;;
  *)
    echo "Unknown command: $action (expected start|stop|toggle|status)" >&2
    exit 1
    ;;
esac
SECOND_EOF
chmod 755 "$HOME/.local/bin/deck-second-screen"

mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/deck-stream-toggle.desktop" <<DESKTOP_EOF
[Desktop Entry]
Type=Application
Name=Toggle Sunshine Stream
Comment=Start or stop Sunshine streaming for Galaxy Tab S7+ / hsiq
Exec=${HOME}/.local/bin/deck-stream-toggle toggle
Icon=video-display
Terminal=false
Categories=Game;Utility;
DESKTOP_EOF

cat > "$HOME/.local/share/applications/deck-second-screen.desktop" <<DESKTOP_EOF
[Desktop Entry]
Type=Application
Name=Tablet Second Monitor
Comment=Toggle extended second monitor (1920x1200) for Galaxy Tab S7+ in Desktop Mode
Exec=${HOME}/.local/bin/deck-second-screen toggle
Icon=preferences-desktop-display
Terminal=false
Categories=Game;Utility;
DESKTOP_EOF

SUNSHINE_OPT="$HOME/.local/opt/sunshine"
# Clean up any legacy global ld.so.conf.d entry (never shadow SteamOS system libs).
if [[ -f /etc/ld.so.conf.d/sunshine.conf ]]; then
  sudo rm -f /etc/ld.so.conf.d/sunshine.conf
  sudo ldconfig
fi
if [[ -d "${SUNSHINE_OPT}.tmp" && ! -d "${SUNSHINE_OPT}" ]]; then
  mv "${SUNSHINE_OPT}.tmp" "${SUNSHINE_OPT}"
fi

# Install extracted official Sunshine AppImage in ~/.local/opt/sunshine (on /home, not the tiny /var partition).
# The binary's DT_RPATH is patched with patchelf (from hsiq) to an absolute path so ld.so still finds bundled
# libs under AT_SECURE=1 when file Permitted capabilities (cap_sys_admin,cap_sys_nice+p) are applied for KMS
# capture in Gaming Mode (Gamescope). Do NOT use AmbientCapabilities= (Sunshine drops CapPrm when it sees
# Effective CAP_SYS_ADMIN at startup).
sudo rm -rf /var/opt/sunshine 2>/dev/null || true
if [[ "$UPGRADE" -eq 1 || ! -x "${SUNSHINE_OPT}/usr/bin/sunshine" ]]; then
  echo "Installing official Sunshine AppImage into ${SUNSHINE_OPT} (for Gaming Mode KMS capture)..."
  SUNSHINE_URL="$(curl -fsSL "https://api.github.com/repos/LizardByte/Sunshine/releases/latest" \
    | grep -oE 'https://[^"]+Sunshine_[^"]+_x86_64\.AppImage' | head -n 1 || true)"
  if [[ -z "$SUNSHINE_URL" ]]; then
    echo "Error: failed to resolve latest Sunshine x86_64 AppImage URL" >&2
    exit 1
  fi
  curl -fsSL -o "${REMOTE_TMP}/sunshine.AppImage" "$SUNSHINE_URL"
  chmod +x "${REMOTE_TMP}/sunshine.AppImage"
  (cd "${REMOTE_TMP}" && ./sunshine.AppImage --appimage-extract >/dev/null)
  sudo systemctl stop sunshine-deck.service 2>/dev/null || true
  systemctl --user disable --now sunshine.service 2>/dev/null || true
  flatpak kill dev.lizardbyte.app.Sunshine 2>/dev/null || true
  mkdir -p "$(dirname "${SUNSHINE_OPT}")"
  rm -rf "${SUNSHINE_OPT}"
  mv "${REMOTE_TMP}/squashfs-root" "${SUNSHINE_OPT}"
else
  echo "Sunshine already installed at ${SUNSHINE_OPT} (pass --upgrade to update)."
fi

# Remove bundled Ubuntu libva libs (hardcoded /usr/lib/x86_64-linux-gnu/dri) so Sunshine loads SteamOS's
# native /usr/lib/libva*.so.2, which searches /usr/lib/dri even under AT_SECURE=1 (setcap).
rm -f "${SUNSHINE_OPT}/usr/lib/libva.so.2" "${SUNSHINE_OPT}/usr/lib/libva-drm.so.2"

# Install Sunshine's uinput/uhid udev rules for virtual gamepad input.
# Apply file Permitted capabilities (+p only, NOT +ep / AmbientCapabilities) once DT_RPATH is patched.
if [[ -f "${SUNSHINE_OPT}/usr/bin/.rpath-patched" && -x "${SUNSHINE_OPT}/usr/bin/sunshine" ]]; then
  sudo setcap cap_sys_admin,cap_sys_nice+p "${SUNSHINE_OPT}/usr/bin/sunshine"
fi
if [[ -f "${SUNSHINE_OPT}/usr/share/sunshine/udev/rules.d/60-sunshine.rules" ]]; then
  sudo mkdir -p /etc/udev/rules.d
  sudo cp "${SUNSHINE_OPT}/usr/share/sunshine/udev/rules.d/60-sunshine.rules" /etc/udev/rules.d/60-sunshine.rules
  sudo modprobe uhid || true
  sudo udevadm control --reload-rules
  sudo udevadm trigger --property-match=DEVNAME=/dev/uinput || true
  sudo udevadm trigger --property-match=DEVNAME=/dev/uhid || true
fi

# Migrate existing Flatpak Sunshine config (Moonlight pairings, credentials, apps.json) into ~/.config/sunshine.
SUNSHINE_CONF="$HOME/.config/sunshine/sunshine.conf"
FLATPAK_SUNSHINE_DIR="$HOME/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine"
mkdir -p "$(dirname "$SUNSHINE_CONF")"
if [[ -d "$FLATPAK_SUNSHINE_DIR" ]]; then
  cp -rn "${FLATPAK_SUNSHINE_DIR}/." "$(dirname "$SUNSHINE_CONF")/" 2>/dev/null || true
fi

systemctl --user disable --now sunshine.service 2>/dev/null || true
sudo tee /etc/systemd/system/sunshine-deck.service >/dev/null <<SUNSHINE_UNIT_EOF
[Unit]
Description=Sunshine self-hosted game stream host (KMS Gaming Mode + Desktop Mode)
After=network-online.target

[Service]
User=${USER}
Group=${USER}
Environment=HOME=${HOME}
Environment=XDG_RUNTIME_DIR=/run/user/$(id -u)
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus
Environment=LIBVA_DRIVERS_PATH=/usr/lib/dri
Environment=LIBVA_DRIVER_NAME=radeonsi
WorkingDirectory=${SUNSHINE_OPT}
ExecStart=${SUNSHINE_OPT}/usr/bin/sunshine
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
SUNSHINE_UNIT_EOF
sudo systemctl daemon-reload
sudo systemctl enable sunshine-deck.service
if [[ -f "${SUNSHINE_OPT}/usr/bin/.rpath-patched" ]]; then
  sudo systemctl restart sunshine-deck.service
fi

# Default Sunshine to AMD VA-API on Steam Deck (avoids buggy RADV Vulkan Video HEVC on Van Gogh)
# and wire the Desktop Mode display prep hook (native host paths, no flatpak-spawn).
touch "$SUNSHINE_CONF"
sed -i 's|flatpak-spawn --host ||g' "$SUNSHINE_CONF"
if ! grep -Eq '^[[:space:]]*encoder[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'encoder = vaapi\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*hevc_mode[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'hevc_mode = 1\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*vaapi_strict_rc_buffer[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'vaapi_strict_rc_buffer = enabled\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*vaapi_quality[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'vaapi_quality = balanced\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*system_tray[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'system_tray = disabled\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*global_prep_cmd[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'global_prep_cmd = [{"do":"%s/.local/bin/sunshine-display-prep do","undo":"%s/.local/bin/sunshine-display-prep undo"}]\n' "$HOME" "$HOME" >> "$SUNSHINE_CONF"
fi

# Idempotently merge Tablet Extended Monitor & Cemu Dual Screen entries into Sunshine apps.json.
SUNSHINE_APPS="$(dirname "$SUNSHINE_CONF")/apps.json"
if [[ -f "$SUNSHINE_APPS" ]]; then
  sed -i 's|flatpak-spawn --host ||g' "$SUNSHINE_APPS"
fi
python3 - "$SUNSHINE_APPS" "$HOME" <<'PY_APPS_EOF'
import json, pathlib, sys

apps_path = pathlib.Path(sys.argv[1])
home = sys.argv[2]

if apps_path.exists():
    data = json.loads(apps_path.read_text(encoding="utf-8"))
else:
    data = {
        "env": {"PATH": "$(PATH):$(HOME)/.local/bin"},
        "apps": [{"name": "Desktop", "image-path": "desktop.png"}],
    }

apps = data.setdefault("apps", [])
existing = {a.get("name") for a in apps if isinstance(a, dict)}

managed = [
    {
        "name": "Tablet Extended Monitor",
        "image-path": "desktop.png",
        "prep-cmd": [
            {
                "do": f"{home}/.local/bin/deck-second-screen start",
                "undo": f"{home}/.local/bin/deck-second-screen stop",
            }
        ],
    },
    {
        "name": "Cemu Dual Screen (Wii U)",
        "detached": [
            "bash -c 'if flatpak info info.cemu.Cemu >/dev/null 2>&1; then exec flatpak run info.cemu.Cemu; elif [[ -x \"$HOME/Applications/Cemu.AppImage\" ]]; then exec \"$HOME/Applications/Cemu.AppImage\"; fi'"
        ],
        "prep-cmd": [
            {
                "do": f"{home}/.local/bin/deck-second-screen start",
                "undo": f"{home}/.local/bin/deck-second-screen stop",
            }
        ],
    },
]

changed = not apps_path.exists()
for entry in managed:
    if entry["name"] not in existing:
        apps.append(entry)
        changed = True

if changed:
    apps_path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
PY_APPS_EOF

systemctl --user daemon-reload
if systemctl --user is-enabled --quiet sunshine.service 2>/dev/null; then
  systemctl --user restart sunshine.service
fi

cat > "$HOME/.local/bin/deck-emu-check" <<'EMU_EOF'
#!/usr/bin/env bash
set -euo pipefail

shopt -s nullglob
emu_roots=()
for d in /run/media/deck/*/Emulation "$HOME/Emulation"; do
  [[ -d "$d" ]] && emu_roots+=("$d")
done
shopt -u nullglob

if [[ "${#emu_roots[@]}" -eq 0 ]]; then
  echo "No EmuDeck Emulation/ directory found on SD card or $HOME/Emulation."
  exit 0
fi

for root in "${emu_roots[@]}"; do
  echo "=== Emulation Root: $root ==="
  df -h "$root" | awk 'NR==2 { printf "Storage:   %s used / %s total (%s free, %s)\n", $3, $2, $4, $5 }'
  if [[ -d "$root/roms" ]]; then
    echo "ROMs per system:"
    found_any=0
    for sys in wii wiiu switch nds n3ds gc gba gb gbc snes nes n64 psx ps2 psp dreamcast megadrive saturn arcade; do
      if [[ -d "$root/roms/$sys" ]]; then
        cnt="$(find "$root/roms/$sys" -mindepth 1 -maxdepth 2 -type f ! -name 'systeminfo.txt' ! -name 'README*' ! -name '.*' 2>/dev/null | wc -l)"
        if [[ "$cnt" -gt 0 ]]; then
          printf '  %-12s %s files\n' "$sys" "$cnt"
          found_any=1
        fi
      fi
    done
    if [[ "$found_any" -eq 0 ]]; then
      echo "  (no ROMs detected yet in standard EmuDeck folders)"
    fi
  fi
  if [[ -d "$root/bios" ]]; then
    bcnt="$(find "$root/bios" -maxdepth 3 -type f ! -name '.*' ! -name 'README*' 2>/dev/null | wc -l)"
    printf 'BIOS/keys: %s files in %s/bios\n' "$bcnt" "$root"
  fi
done

echo ""
echo "=== Dual-Screen Emulators ==="
for app in info.cemu.Cemu org.DolphinEmu.dolphin-emu net.kuribo64.melonDS org.azahar_emu.Azahar; do
  if flatpak info "$app" >/dev/null 2>&1; then
    printf '  %-32s installed (Flatpak)\n' "$app"
  fi
done
if [[ -x "$HOME/Applications/Cemu.AppImage" ]]; then
  printf '  %-32s installed (AppImage)\n' "Cemu.AppImage"
fi
if [[ -x "$HOME/Applications/azahar.AppImage" ]]; then
  printf '  %-32s installed (AppImage)\n' "azahar.AppImage"
fi
EMU_EOF
chmod 755 "$HOME/.local/bin/deck-emu-check"

echo ""
echo "=== [5/6] Automated Save & Screenshot Harvesting (Ludusavi + Timer) ==="
if [[ "$SKIP_HARVEST" -eq 0 ]]; then
  install_github_tar_bin "mtkennerly/ludusavi" 'ludusavi-v[^"]+-linux\.tar\.gz' "ludusavi"

  cat > "$HOME/.local/bin/deck-harvest" <<'HARVEST_EOF'
#!/usr/bin/env bash
set -euo pipefail

SYNC_ROOT="$HOME/Sync/steamdeck"
SAVES_DIR="${SYNC_ROOT}/saves"
SHOTS_DIR="${SYNC_ROOT}/screenshots"
mkdir -p "$SAVES_DIR" "$SHOTS_DIR"

if [[ -x "$HOME/.local/bin/ludusavi" ]]; then
  echo "==> Backing up detected game saves via Ludusavi..."
  "$HOME/.local/bin/ludusavi" backup --force --path "$SAVES_DIR" --format simple || true
fi

if [[ -d "$HOME/.local/share/Steam/userdata" ]]; then
  echo "==> Harvesting Steam screenshots..."
  while IFS= read -r -d '' shot_dir; do
    rsync -a --include='*/' --include='*.jpg' --include='*.png' --exclude='*' "${shot_dir}/" "${SHOTS_DIR}/"
  done < <(find "$HOME/.local/share/Steam/userdata" -type d -path '*/760/remote/*/screenshots' -print0 2>/dev/null)
fi

shopt -s nullglob
for emu_dir in "$HOME/Emulation" /run/media/deck/*/Emulation; do
  [[ -d "$emu_dir" ]] || continue
  if [[ -d "${emu_dir}/saves" ]]; then
    echo "==> Harvesting EmuDeck saves from ${emu_dir}/saves..."
    mkdir -p "${SYNC_ROOT}/emulation/saves"
    rsync -aL --max-size=50m "${emu_dir}/saves/" "${SYNC_ROOT}/emulation/saves/" || true
  fi
  if [[ -d "${emu_dir}/bios" ]]; then
    echo "==> Harvesting EmuDeck BIOS from ${emu_dir}/bios..."
    mkdir -p "${SYNC_ROOT}/emulation/bios"
    rsync -aL --max-size=50m "${emu_dir}/bios/" "${SYNC_ROOT}/emulation/bios/" || true
  fi
done
shopt -u nullglob

date -u +%Y-%m-%dT%H:%M:%SZ > "${SYNC_ROOT}/.last-harvest"
echo "==> Harvest complete."
HARVEST_EOF
  chmod 755 "$HOME/.local/bin/deck-harvest"

  cat > "$HOME/.config/systemd/user/deck-harvest.service" <<'HARVEST_SVC_EOF'
[Unit]
Description=Harvest Steam Deck saves (Ludusavi) and screenshots into ~/Sync/steamdeck
After=local-fs.target

[Service]
Type=oneshot
Nice=19
IOSchedulingClass=idle
ExecStart=%h/.local/bin/deck-harvest
HARVEST_SVC_EOF

  cat > "$HOME/.config/systemd/user/deck-harvest.timer" <<'HARVEST_TMR_EOF'
[Unit]
Description=Daily Steam Deck save and screenshot harvest

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=15m

[Install]
WantedBy=timers.target
HARVEST_TMR_EOF

  systemctl --user daemon-reload
  systemctl --user enable --now deck-harvest.timer
else
  echo "Skipping save & screenshot harvesting (--skip-harvest)."
fi

echo ""
echo "=== [6/6] Portable \$HOME CLI Tools & Dotfiles ==="
if [[ "$SKIP_CLI" -eq 0 ]]; then
  install_github_tar_bin "BurntSushi/ripgrep" 'ripgrep-[0-9.]+-x86_64-unknown-linux-musl\.tar\.gz' "rg"
  install_github_tar_bin "sharkdp/fd" 'fd-v[0-9.]+-x86_64-unknown-linux-musl\.tar\.gz' "fd"
  install_github_tar_bin "junegunn/fzf" 'fzf-[0-9.]+-linux_amd64\.tar\.gz' "fzf"
  install_github_tar_bin "ajeetdsouza/zoxide" 'zoxide-[0-9.]+-x86_64-unknown-linux-musl\.tar\.gz' "zoxide"
  install_github_tar_bin "aristocratos/btop" 'btop-x86_64-unknown-linux-musl\.tbz' "btop"

  cat > "$HOME/.tmux.conf" <<'TMUX_EOF'
# Managed by steamdeck-setup (Catppuccin Mocha)
set -g default-terminal "tmux-256color"
set -g mouse on
set -g history-limit 50000
set -g base-index 1
setw -g pane-base-index 1
set -g renumber-windows on
setw -g mode-keys vi

# Vim-style pane navigation
bind -n C-h select-pane -L
bind -n C-j select-pane -D
bind -n C-k select-pane -U
bind -n C-l select-pane -R

# Catppuccin Mocha status bar
set -g status-style "bg=#1e1e2e,fg=#cdd6f4"
set -g status-left "#[bg=#89b4fa,fg=#1e1e2e,bold] #S #[default] "
set -g status-right "#[fg=#a6adc8]%H:%M %d-%b "
setw -g window-status-current-style "bg=#313244,fg=#89b4fa,bold"
setw -g window-status-current-format " #I:#W "
setw -g window-status-format " #I:#W "
set -g pane-border-style "fg=#45475a"
set -g pane-active-border-style "fg=#89b4fa"
TMUX_EOF

  mkdir -p "$HOME/.bashrc.d"
  cat > "$HOME/.bashrc.d/steamdeck.sh" <<'BASHRC_EOF'
# Managed by steamdeck-setup
case ":${PATH}:" in
  *:"$HOME/.local/bin":*) ;;
  *) export PATH="$HOME/.local/bin:${PATH}" ;;
esac
case ":${PATH}:" in
  *:/var/opt/tailscale/bin:*) ;;
  *) export PATH="${PATH}:/var/opt/tailscale/bin" ;;
esac

export EDITOR="vim"
alias ll="ls -lah"
alias gs="git status -sb"

if command -v zoxide >/dev/null 2>&1; then
  eval "$(zoxide init bash)"
fi
if command -v fzf >/dev/null 2>&1; then
  eval "$(fzf --bash 2>/dev/null || true)"
fi
BASHRC_EOF

  touch "$HOME/.bashrc"
  if ! grep -Fq '.bashrc.d/*.sh' "$HOME/.bashrc"; then
    cat >> "$HOME/.bashrc" <<'BASHRC_HOOK_EOF'

# Source modular user shell snippets (added by steamdeck-setup)
if [ -d "$HOME/.bashrc.d" ]; then
  for _rc in "$HOME/.bashrc.d"/*.sh; do
    [ -r "$_rc" ] && . "$_rc"
  done
  unset _rc
fi
BASHRC_HOOK_EOF
  fi
else
  echo "Skipping portable CLI tools & dotfiles (--skip-cli)."
fi

echo ""
echo "=== Configuring vault Retro Library SMB3 Automount (~/Mounts/retro) ==="
mkdir -p "$HOME/Mounts/retro"
sudo tee /etc/systemd/system/home-deck-Mounts-retro.mount >/dev/null <<'RETRO_MOUNT_EOF'
[Unit]
Description=Vault Retro Game Library (SMB3 read-only)
After=network-online.target

[Mount]
What=//192.168.1.141/retro
Where=/home/deck/Mounts/retro
Type=cifs
Options=ro,guest,vers=3.1.1,nofail,soft,iocharset=utf8,file_mode=0444,dir_mode=0555
TimeoutSec=5s

[Install]
WantedBy=multi-user.target
RETRO_MOUNT_EOF

sudo tee /etc/systemd/system/home-deck-Mounts-retro.automount >/dev/null <<'RETRO_AUTOMOUNT_EOF'
[Unit]
Description=Automount Vault Retro Game Library (SMB3 read-only)

[Automount]
Where=/home/deck/Mounts/retro
TimeoutIdleSec=300

[Install]
WantedBy=multi-user.target
RETRO_AUTOMOUNT_EOF

sudo systemctl daemon-reload
sudo systemctl enable --now home-deck-Mounts-retro.automount

if command -v flatpak >/dev/null 2>&1; then
  flatpak override --user --filesystem=/home/deck/Mounts/retro:ro
fi
RA_CFG="$HOME/.var/app/org.libretro.RetroArch/config/retroarch/retroarch.cfg"
if [[ -f "$RA_CFG" ]]; then
  mkdir -p "$HOME/.var/app/org.libretro.RetroArch/cache"
  sed -i -E "s|^cache_directory = \".*\"|cache_directory = \"$HOME/.var/app/org.libretro.RetroArch/cache\"|" "$RA_CFG"
fi

if command -v nmcli >/dev/null 2>&1; then
  while IFS=: read -r conn_name conn_type; do
    if [[ "$conn_type" == "802-3-ethernet" ]]; then
      sudo nmcli connection modify "$conn_name" 802-3-ethernet.wake-on-lan magic || true
    fi
  done < <(nmcli -t -f NAME,TYPE connection show 2>/dev/null || true)
fi

sudo mkdir -p /etc/udev/rules.d
sudo tee /etc/udev/rules.d/99-usb-wol.rules >/dev/null <<'USB_WOL_EOF'
# Enable USB wakeup for docked Realtek RTL8153 Ethernet WoL chain
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="8153", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="2109", ATTR{idProduct}=="0822", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="1d6b", ATTR{idProduct}=="0003", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"
USB_WOL_EOF
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=usb || true

echo ""
echo "=== Setup Complete ==="
"${TS_BIN_DIR}/tailscale" status || true
echo ""
echo "Next steps from hsiq:"
echo "  1. Verify SSH & health:       deck status"
echo "  2. Harden SSH once verified:  nix run ~/nixos#steamdeck-setup -- --harden-ssh ${TS_HOSTNAME}"
echo "  3. Auto-pair Syncthing:       deck sync-pair"
echo "  4. Run first save harvest:    deck harvest"
echo "  5. Stream Deck -> hsiq:       deck stream  (or Vicinae -> 'Stream Steam Deck')"
echo "  6. Vaultwarden:               open https://vault.tail04b7a1.ts.net or Bitwarden Flatpak"
echo "  7. Deskflow KVM (optional):   launch Deskflow on hsiq (server) & Deck Desktop Mode (client -> hsiq:24800)"
REMOTE_EOF

echo "==> Running provisioning on ${TARGET} (sudo password may be requested)..."
# shellcheck disable=SC2029
ssh -t "${SSH_OPTS[@]}" "$TARGET" "bash '${REMOTE_TMP}/provision.sh' '${REMOTE_TMP}' '${TS_HOSTNAME}' '${HARDEN_SSH}' '${UPGRADE}' '${SKIP_FLATPAKS}' '${SKIP_HARVEST}' '${SKIP_CLI}'; rc=\$?; rm -rf '${REMOTE_TMP}'; exit \$rc"

# Patch Sunshine's ELF DT_RPATH to an absolute path from hsiq so ld.so resolves bundled libs under AT_SECURE=1
# when file Permitted capabilities (cap_sys_admin,cap_sys_nice+p) are set for Gaming Mode KMS capture.
REMOTE_HOME="$(ssh "${SSH_OPTS[@]}" "$TARGET" 'printf %s "$HOME"')"
# shellcheck disable=SC2029
if ! ssh "${SSH_OPTS[@]}" "$TARGET" "test -f '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/.rpath-patched'"; then
  echo "==> Patching Sunshine DT_RPATH with patchelf for AT_SECURE setcap..."
  # shellcheck disable=SC2029
  ssh "${SSH_OPTS[@]}" "$TARGET" "cat '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine'" > "${TMPDIR_LOCAL}/sunshine"
  patchelf --force-rpath --set-rpath "${REMOTE_HOME}/.local/opt/sunshine/usr/lib" "${TMPDIR_LOCAL}/sunshine"
  # shellcheck disable=SC2029
  ssh "${SSH_OPTS[@]}" "$TARGET" "cat > '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine.patched'" < "${TMPDIR_LOCAL}/sunshine"
  # shellcheck disable=SC2029
  ssh -t "${SSH_OPTS[@]}" "$TARGET" "chmod 755 '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine.patched' && mv '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine.patched' '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine' && touch '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/.rpath-patched' && sudo setcap cap_sys_admin,cap_sys_nice+p '${REMOTE_HOME}/.local/opt/sunshine/usr/bin/sunshine' && sudo systemctl restart sunshine-deck.service"
fi
