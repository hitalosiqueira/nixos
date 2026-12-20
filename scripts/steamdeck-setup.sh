#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: steamdeck-setup [OPTIONS] <user@host>

Provision a SteamOS Steam Deck over SSH without disabling steamos-readonly:
  1. Installs SSH authorized keys from lib/identity.nix and enables sshd
  2. Installs update-proof Tailscale in /var/opt/tailscale + systemd service + MagicDNS
  3. Installs update-proof Syncthing in ~/.local/bin + lingered user service
  4. Installs declarative Flathub Flatpaks (Sunshine, Bitwarden, Deskflow, ProtonUp-Qt,
     Flatseal) + on-demand Sunshine service with Desktop Mode display prep hook
  5. Installs static Ludusavi + daily deck-harvest.timer (saves & screenshots -> ~/Sync/steamdeck)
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
sudo "${TS_BIN_DIR}/tailscale" up --hostname="${TS_HOSTNAME}" --operator="${USER}"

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

# Only adjust resolution in KDE Desktop Mode; leave Game Mode (Gamescope) untouched.
if ! command -v kscreen-doctor >/dev/null 2>&1 || ! pgrep -x plasmashell >/dev/null 2>&1; then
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

cat > "$HOME/.config/systemd/user/sunshine.service" <<'SUNSHINE_UNIT_EOF'
[Unit]
Description=Sunshine self-hosted game stream host (on-demand)
After=network-online.target

[Service]
ExecStart=/usr/bin/flatpak run dev.lizardbyte.app.Sunshine
ExecStop=-/usr/bin/flatpak kill dev.lizardbyte.app.Sunshine
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
SUNSHINE_UNIT_EOF

# Default Sunshine to AMD VA-API on Steam Deck (avoids buggy RADV Vulkan Video HEVC on Van Gogh)
# and wire the Desktop Mode display prep hook.
SUNSHINE_CONF="$HOME/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine/sunshine.conf"
mkdir -p "$(dirname "$SUNSHINE_CONF")"
touch "$SUNSHINE_CONF"
if ! grep -Eq '^[[:space:]]*encoder[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'encoder = vaapi\n' >> "$SUNSHINE_CONF"
fi
if ! grep -Eq '^[[:space:]]*global_prep_cmd[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'global_prep_cmd = [{"do":"flatpak-spawn --host %s/.local/bin/sunshine-display-prep do","undo":"flatpak-spawn --host %s/.local/bin/sunshine-display-prep undo"}]\n' "$HOME" "$HOME" >> "$SUNSHINE_CONF"
fi

systemctl --user daemon-reload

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
