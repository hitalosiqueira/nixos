#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: steamdeck-setup [OPTIONS] <user@host>

Provision a SteamOS Steam Deck over SSH without disabling steamos-readonly:
  1. Installs SSH authorized keys from lib/identity.nix and enables sshd
  2. Installs update-proof Tailscale in /var/opt/tailscale + systemd service
  3. Installs update-proof Syncthing in ~/.local/bin + lingered user service
  4. Installs Sunshine (with on-demand user service) & Bitwarden Flatpaks from Flathub

Options:
  --hostname <name>   Tailscale MagicDNS hostname (default: steamdeck)
  --harden-ssh        Disable SSH password auth in /etc/ssh/sshd_config.d/99-hardening.conf
  --upgrade           Re-download latest Tailscale and Syncthing binaries
  --skip-flatpaks     Skip installing Sunshine and Bitwarden Flatpaks
  -h, --help          Show this help message

Example:
  nix run ~/nixos#steamdeck-setup -- deck@steamdeck.local
  nix run ~/nixos#steamdeck-setup -- --harden-ssh steamdeck
EOF
}

TARGET=""
TS_HOSTNAME="steamdeck"
HARDEN_SSH=0
UPGRADE=0
SKIP_FLATPAKS=0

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

echo ""
echo "=== [1/4] SSH Keys & sshd ==="
mkdir -p "$HOME/.ssh"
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
echo "=== [2/4] Update-Proof Tailscale (/var/opt/tailscale) ==="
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

mkdir -p "$HOME/.local/bin"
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
echo "=== [3/4] Update-Proof Syncthing (~/.local/bin/syncthing) ==="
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

mkdir -p "$HOME/.config/systemd/user" "$HOME/Sync/steamdeck"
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
echo "=== [4/4] Flatpak Apps (Sunshine & Bitwarden) + On-Demand Sunshine Service ==="
if [[ "$SKIP_FLATPAKS" -eq 0 ]]; then
  flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install --user -y flathub dev.lizardbyte.app.Sunshine com.bitwarden.desktop
else
  echo "Skipping Flatpak installation (--skip-flatpaks)."
fi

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

# Default Sunshine to AMD VA-API on Steam Deck (avoids buggy RADV Vulkan Video HEVC on Van Gogh).
SUNSHINE_CONF="$HOME/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine/sunshine.conf"
mkdir -p "$(dirname "$SUNSHINE_CONF")"
touch "$SUNSHINE_CONF"
if ! grep -Eq '^[[:space:]]*encoder[[:space:]]*=' "$SUNSHINE_CONF"; then
  printf 'encoder = vaapi\n' >> "$SUNSHINE_CONF"
fi

systemctl --user daemon-reload

echo ""
echo "=== Setup Complete ==="
"${TS_BIN_DIR}/tailscale" status || true
echo ""
echo "Next steps:"
echo "  1. Verify key-based SSH:  ssh ${TS_HOSTNAME}"
echo "  2. Harden SSH once verified:  nix run ~/nixos#steamdeck-setup -- --harden-ssh ${TS_HOSTNAME}"
echo "  3. Pair Syncthing:  ssh -L 8385:127.0.0.1:8384 ${TS_HOSTNAME}  (open http://127.0.0.1:8385 & http://127.0.0.1:8384)"
echo "  4. Stream Deck -> hsiq:  run 'stream-on' on hsiq, tunnel UI (ssh -L 47990:127.0.0.1:47990 ${TS_HOSTNAME}), pair Moonlight on hsiq with '${TS_HOSTNAME}'"
echo "  5. Vaultwarden:  open https://vault.tail04b7a1.ts.net on Deck browser or Bitwarden Flatpak"
REMOTE_EOF

echo "==> Running provisioning on ${TARGET} (sudo password may be requested)..."
# shellcheck disable=SC2029
ssh -t "${SSH_OPTS[@]}" "$TARGET" "bash '${REMOTE_TMP}/provision.sh' '${REMOTE_TMP}' '${TS_HOSTNAME}' '${HARDEN_SSH}' '${UPGRADE}' '${SKIP_FLATPAKS}'; rc=\$?; rm -rf '${REMOTE_TMP}'; exit \$rc"
