#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAFFOLD_LIB="${BOOTSTRAP_LIB:-${SCRIPT_DIR}/lib/scaffold.sh}"
if [[ ! -f "${SCAFFOLD_LIB}" ]]; then
  printf '\033[1;31mERROR:\033[0m Required library not found: %s\n' "${SCAFFOLD_LIB}" >&2
  exit 1
fi
# shellcheck source=lib/scaffold.sh disable=SC1091
source "${SCAFFOLD_LIB}"

DEFAULT_REPO_URL="https://github.com/hitalosiqueira/nixos.git"
PRIMARY_USER="hsiq"
GIT_USER_NAME="Hitalo Siqueira"
GIT_USER_EMAIL="hsiqueira10@gmail.com"
DEFAULT_SWAP_SIZE="4G"
DEFAULT_FS="ext4"
DEFAULT_BOOTLOADER="grub"
DEFAULT_GPU="none"
DEFAULT_SOPS_FILE="secrets/hsiq.yaml"

HOST=""
DISK=""
FS=""
BOOTLOADER=""
SWAP_SIZE=""
REPO_URL="${DEFAULT_REPO_URL}"
BRANCH=""
REPO_PATH=""
USER_PASSWORD=""
ENCRYPT=0
ENCRYPT_SET=0
LUKS_PASSWORD=""
LAPTOP=0
LAPTOP_SET=0
GPU=""
NO_YUBIKEY=0
NO_YUBIKEY_SET=0
SECURE_BOOT=0
SECURE_BOOT_SET=0
ENABLE_BACKUP=0
ENABLE_BACKUP_SET=0
BACKUP_REPO=""
SOPS_FILE="${DEFAULT_SOPS_FILE}"
AGE_KEY_FILE=""
RESTORE_FROM=""
RESTORE_SNAPSHOT="latest"
RESTIC_PASSWORD_FILE=""
RCLONE_CONFIG=""
TAILSCALE_AUTHKEY=""
TAILSCALE_AUTHKEY_FILE=""
GIT_COMMIT=0
ASSUME_YES=0
NO_REBOOT=0

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [OPTIONS]

Bootstrap a new NixOS workstation directly from a NixOS live ISO.

Core Options:
  --host <name>                  Hostname to configure (scaffolds hosts/<name>/ if new)
  --disk <device>                Target block device to wipe and partition (e.g. /dev/nvme0n1, /dev/vda)
  --fs <ext4|btrfs>              Root filesystem (default: ext4; btrfs uses @, @home, @nix, @log subvolumes)
  --bootloader <grub|systemd-boot>
                                 Bootloader (default: grub hybrid BIOS+UEFI; systemd-boot requires UEFI)
  --swap-size <size|none>        Swap partition size (default: 4G; use "none" to disable swap)
  --encrypt                      Enable LUKS2 full-disk encryption for root (and random-key swap)
  --luks-password <pass>         LUKS2 passphrase when --encrypt is enabled (prompted if omitted)
  --user-password <pass>         Set login password for primary user (prompted if omitted)

Hardware & Profile Options:
  --laptop                       Enable laptop profile (power-profiles-daemon, thermald, touchpad, lid suspend)
  --gpu <profile>                GPU profile: none, intel, amd, nvidia, nvidia-open (default: none)
  --no-yubikey                   Disable YubiKey PAM U2F / pcscd / udev auto-lock rules
  --secure-boot                  Enable UEFI Secure Boot (lanzaboote auto-provisioning; requires systemd-boot)

Backup & Disaster-Recovery Restore Options:
  --enable-backup                Enable automated off-site Restic backups (services.workstationBackup)
  --backup-repo <url>            Restic repository URL (default: rclone:gdrive:<host>-restic)
  --sops-file <rel-path>         Repo-relative SOPS secret file (default: secrets/hsiq.yaml)
  --age-key-file <path>          Install existing age private key to ~/.config/sops/age/keys.txt
  --restore-from <repo>          Restore user data/keys from a Restic repo after install
  --restore-snapshot <id>        Restic snapshot ID to restore (default: latest)
  --restic-password-file <path>  Explicit Restic password file (auto-decrypted via --age-key-file if omitted)
  --rclone-config <path>         Explicit Rclone config file (auto-decrypted via --age-key-file if omitted)

Post-Install & Source Options:
  --tailscale-authkey <key>      Configure one-time Tailscale auth key for automatic first-boot join
  --tailscale-authkey-file <p>   Read Tailscale auth key from file (safer than passing on CLI)
  --git-commit                   Commit scaffolded hosts/<host>/ files in /home/hsiq/nixos
  --repo-url <url>               Git repository URL to clone (default: https://github.com/hitalosiqueira/nixos.git)
  --branch <branch>              Optional git branch or tag to checkout
  --repo-path <dir>              Use an existing local repository checkout instead of cloning
  --yes                          Skip destructive disk-wipe confirmation prompt
  --no-reboot                    Do not reboot automatically after installation
  -h, --help                     Show this help message
EOF
}

log() {
  printf '\n\033[1;34m==>\033[0m %s\n' "$*"
}

warn() {
  printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2
}

die() {
  printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --disk)
      DISK="${2:-}"
      shift 2
      ;;
    --fs)
      FS="${2:-}"
      shift 2
      ;;
    --bootloader)
      BOOTLOADER="${2:-}"
      shift 2
      ;;
    --swap-size)
      SWAP_SIZE="${2:-}"
      shift 2
      ;;
    --repo-url)
      REPO_URL="${2:-}"
      shift 2
      ;;
    --branch)
      BRANCH="${2:-}"
      shift 2
      ;;
    --repo-path)
      REPO_PATH="${2:-}"
      shift 2
      ;;
    --user-password)
      USER_PASSWORD="${2:-}"
      shift 2
      ;;
    --encrypt)
      ENCRYPT=1
      ENCRYPT_SET=1
      shift
      ;;
    --luks-password)
      ENCRYPT=1
      ENCRYPT_SET=1
      LUKS_PASSWORD="${2:-}"
      shift 2
      ;;
    --laptop)
      LAPTOP=1
      LAPTOP_SET=1
      shift
      ;;
    --gpu)
      GPU="${2:-}"
      shift 2
      ;;
    --no-yubikey)
      NO_YUBIKEY=1
      NO_YUBIKEY_SET=1
      shift
      ;;
    --secure-boot)
      SECURE_BOOT=1
      SECURE_BOOT_SET=1
      shift
      ;;
    --enable-backup)
      ENABLE_BACKUP=1
      ENABLE_BACKUP_SET=1
      shift
      ;;
    --backup-repo)
      ENABLE_BACKUP=1
      ENABLE_BACKUP_SET=1
      BACKUP_REPO="${2:-}"
      shift 2
      ;;
    --sops-file)
      SOPS_FILE="${2:-}"
      shift 2
      ;;
    --age-key-file)
      AGE_KEY_FILE="${2:-}"
      shift 2
      ;;
    --restore-from)
      RESTORE_FROM="${2:-}"
      shift 2
      ;;
    --restore-snapshot)
      RESTORE_SNAPSHOT="${2:-}"
      shift 2
      ;;
    --restic-password-file)
      RESTIC_PASSWORD_FILE="${2:-}"
      shift 2
      ;;
    --rclone-config)
      RCLONE_CONFIG="${2:-}"
      shift 2
      ;;
    --tailscale-authkey)
      TAILSCALE_AUTHKEY="${2:-}"
      shift 2
      ;;
    --tailscale-authkey-file)
      TAILSCALE_AUTHKEY_FILE="${2:-}"
      shift 2
      ;;
    --git-commit)
      GIT_COMMIT=1
      shift
      ;;
    --yes)
      ASSUME_YES=1
      shift
      ;;
    --no-reboot)
      NO_REBOOT=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help for usage)"
      ;;
  esac
done

if [[ ${EUID} -ne 0 ]]; then
  die "This script must be run as root (try: sudo $0 $*)"
fi

for cmd in git nixos-generate-config nixos-install nixos-enter lsblk rsync; do
  command -v "${cmd}" >/dev/null 2>&1 || die "Required command not found: ${cmd}"
done

if [[ -n "${AGE_KEY_FILE}" && ! -f "${AGE_KEY_FILE}" ]]; then
  die "Age key file not found: ${AGE_KEY_FILE}"
fi
if [[ -n "${TAILSCALE_AUTHKEY_FILE}" && ! -f "${TAILSCALE_AUTHKEY_FILE}" ]]; then
  die "Tailscale auth key file not found: ${TAILSCALE_AUTHKEY_FILE}"
fi
if [[ -n "${RESTIC_PASSWORD_FILE}" && ! -f "${RESTIC_PASSWORD_FILE}" ]]; then
  die "Restic password file not found: ${RESTIC_PASSWORD_FILE}"
fi
if [[ -n "${RCLONE_CONFIG}" && ! -f "${RCLONE_CONFIG}" ]]; then
  die "Rclone config file not found: ${RCLONE_CONFIG}"
fi

INTERACTIVE=0
if [[ -t 0 ]]; then
  INTERACTIVE=1
fi

# Prompt for hostname if omitted
if [[ -z "${HOST}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    read -r -p "Enter hostname for this workstation: " HOST
  else
    die "--host is required in non-interactive mode"
  fi
fi

# Prompt for disk if omitted
if [[ -z "${DISK}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    log "Available block devices:"
    lsblk -d -p -o NAME,SIZE,MODEL,TRAN
    printf '\n'
    read -r -p "Enter target disk device (e.g. /dev/nvme0n1 or /dev/vda): " DISK
  else
    die "--disk is required in non-interactive mode"
  fi
fi

if [[ ! -b "${DISK}" ]]; then
  die "Block device not found: ${DISK}"
fi

# Prompt for filesystem if omitted
if [[ -z "${FS}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    read -r -p "Root filesystem [ext4/btrfs, default: ${DEFAULT_FS}]: " FS
  fi
  FS="${FS:-${DEFAULT_FS}}"
fi

# Prompt for bootloader if omitted (auto-select systemd-boot when --secure-boot is requested)
if [[ -z "${BOOTLOADER}" ]]; then
  if [[ ${SECURE_BOOT} -eq 1 ]]; then
    BOOTLOADER="systemd-boot"
  else
    if [[ ${INTERACTIVE} -eq 1 ]]; then
      read -r -p "Bootloader [grub/systemd-boot, default: ${DEFAULT_BOOTLOADER}]: " BOOTLOADER
    fi
    BOOTLOADER="${BOOTLOADER:-${DEFAULT_BOOTLOADER}}"
  fi
fi

# Prompt for Secure Boot when using UEFI systemd-boot in interactive mode
if [[ "${BOOTLOADER}" == "systemd-boot" && ${SECURE_BOOT_SET} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
  read -r -p "Enable UEFI Secure Boot (lanzaboote auto-provisioning)? [y/N]: " sb_choice
  if [[ "${sb_choice}" =~ ^[Yy]$ ]]; then
    SECURE_BOOT=1
  fi
fi

# Prompt for swap size if omitted
if [[ -z "${SWAP_SIZE}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    read -r -p "Swap partition size [${DEFAULT_SWAP_SIZE}, or 'none']: " SWAP_SIZE
  fi
  SWAP_SIZE="${SWAP_SIZE:-${DEFAULT_SWAP_SIZE}}"
fi

# Prompt for LUKS2 full-disk encryption if not explicitly set
if [[ ${ENCRYPT_SET} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
  read -r -p "Enable LUKS2 full-disk encryption? [y/N]: " encrypt_choice
  if [[ "${encrypt_choice}" =~ ^[Yy]$ ]]; then
    ENCRYPT=1
  fi
fi

# Prompt for LUKS passphrase if encryption is enabled and password was omitted
if [[ ${ENCRYPT} -eq 1 && -z "${LUKS_PASSWORD}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    printf '\n'
    while true; do
      read -r -s -p "Set LUKS2 disk encryption passphrase: " luks1
      printf '\n'
      if [[ -z "${luks1}" ]]; then
        warn "LUKS2 passphrase cannot be empty."
        continue
      fi
      read -r -s -p "Confirm LUKS2 disk encryption passphrase: " luks2
      printf '\n'
      if [[ "${luks1}" == "${luks2}" ]]; then
        LUKS_PASSWORD="${luks1}"
        break
      fi
      warn "Passphrases did not match, please try again."
    done
  else
    die "--luks-password is required when --encrypt is used in non-interactive mode"
  fi
fi

# Prompt for hardware/profile options if interactive and not explicitly set
if [[ ${LAPTOP_SET} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
  read -r -p "Enable laptop profile (power management, thermald, lid suspend)? [y/N]: " laptop_choice
  if [[ "${laptop_choice}" =~ ^[Yy]$ ]]; then
    LAPTOP=1
  fi
fi

if [[ -z "${GPU}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    read -r -p "GPU profile [none/intel/amd/nvidia/nvidia-open, default: ${DEFAULT_GPU}]: " GPU
  fi
  GPU="${GPU:-${DEFAULT_GPU}}"
fi

if [[ ${NO_YUBIKEY_SET} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
  read -r -p "Enable YubiKey PAM U2F & auto-lock? [Y/n]: " yk_choice
  if [[ "${yk_choice}" =~ ^[Nn]$ ]]; then
    NO_YUBIKEY=1
  fi
fi

if [[ ${ENABLE_BACKUP_SET} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
  read -r -p "Enable automated off-site Restic backups? [y/N]: " backup_choice
  if [[ "${backup_choice}" =~ ^[Yy]$ ]]; then
    ENABLE_BACKUP=1
  fi
fi

if [[ ${ENABLE_BACKUP} -eq 1 && -z "${BACKUP_REPO}" ]]; then
  BACKUP_REPO="rclone:gdrive:${HOST}-restic"
fi

# Validate options via shared helper
validate_bootstrap_options "${HOST}" "${FS}" "${BOOTLOADER}" "${GPU}" "${SECURE_BOOT}"

if [[ "${BOOTLOADER}" == "systemd-boot" && ! -d /sys/firmware/efi/efivars ]]; then
  if [[ ${ASSUME_YES} -ne 1 ]]; then
    die "systemd-boot requires booting the live installer in UEFI mode (/sys/firmware/efi/efivars not found). Use --bootloader grub or boot in UEFI mode."
  fi
  warn "systemd-boot requested, but /sys/firmware/efi/efivars was not found."
fi

# Prompt for user password if omitted in interactive mode
if [[ -z "${USER_PASSWORD}" && ${INTERACTIVE} -eq 1 ]]; then
  printf '\n'
  while true; do
    read -r -s -p "Set login password for '${PRIMARY_USER}' (leave empty to skip): " pw1
    printf '\n'
    if [[ -z "${pw1}" ]]; then
      warn "Skipping password setup. You will need to set a password before logging in via SDDM."
      break
    fi
    read -r -s -p "Confirm password for '${PRIMARY_USER}': " pw2
    printf '\n'
    if [[ "${pw1}" == "${pw2}" ]]; then
      USER_PASSWORD="${pw1}"
      break
    fi
    warn "Passwords did not match, please try again."
  done
fi

TAILSCALE_ENABLED=0
if [[ -n "${TAILSCALE_AUTHKEY}" || -n "${TAILSCALE_AUTHKEY_FILE}" ]]; then
  TAILSCALE_ENABLED=1
fi

WORK_DIR="$(mktemp -d /tmp/nixos-bootstrap.XXXXXX)"
cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

REPO_DIR="${WORK_DIR}/repo"

if [[ -n "${REPO_PATH}" ]]; then
  [[ -d "${REPO_PATH}" ]] || die "Local repository path not found: ${REPO_PATH}"
  log "Copying local repository from ${REPO_PATH}"
  mkdir -p "${REPO_DIR}"
  rsync -a --exclude='.vm-test' --exclude='.direnv' --exclude='result' --exclude='result-*' "${REPO_PATH}/" "${REPO_DIR}/"
  chown -R root:root "${REPO_DIR}"
  if [[ ! -d "${REPO_DIR}/.git" ]]; then
    git -C "${REPO_DIR}" init -q
    git -C "${REPO_DIR}" add -A
  fi
else
  log "Cloning NixOS configuration from ${REPO_URL}"
  if [[ -n "${BRANCH}" ]]; then
    git clone --branch "${BRANCH}" "${REPO_URL}" "${REPO_DIR}"
  else
    git clone "${REPO_URL}" "${REPO_DIR}"
  fi
fi

HOST_DIR="${REPO_DIR}/hosts/${HOST}"
SCAFFOLDED=0
LUKS_KEYFILE=""

if [[ ! -f "${HOST_DIR}/default.nix" ]]; then
  log "Scaffolding new workstation host: hosts/${HOST}"
  SCAFFOLDED=1

  if [[ ${ENCRYPT} -eq 1 ]]; then
    LUKS_KEYFILE="${WORK_DIR}/luks.key"
    (umask 077 && printf '%s' "${LUKS_PASSWORD}" > "${LUKS_KEYFILE}")
  fi

  scaffold_workstation_host \
    "${HOST_DIR}" \
    "${HOST}" \
    "${DISK}" \
    "${FS}" \
    "${BOOTLOADER}" \
    "${SWAP_SIZE}" \
    "${ENCRYPT}" \
    "${LUKS_KEYFILE}" \
    "${LAPTOP}" \
    "${GPU}" \
    "${NO_YUBIKEY}" \
    "${ENABLE_BACKUP}" \
    "${BACKUP_REPO}" \
    "${SOPS_FILE}" \
    "${TAILSCALE_ENABLED}" \
    "${SECURE_BOOT}"
else
  log "Using existing host configuration: hosts/${HOST}"
  if [[ ! -f "${HOST_DIR}/disko.nix" ]]; then
    die "Host '${HOST}' exists but has no hosts/${HOST}/disko.nix. Choose a new hostname or add a disko.nix."
  fi
fi

printf '\n'
echo "========================================"
echo "  NixOS Workstation Bootstrap Summary"
echo "========================================"
echo "  Host:        ${HOST} ($([[ ${SCAFFOLDED} -eq 1 ]] && echo "new workstation" || echo "existing host"))"
echo "  Target disk: ${DISK}"
echo "  Filesystem:  ${FS}"
echo "  Bootloader:  ${BOOTLOADER}"
echo "  Swap size:   ${SWAP_SIZE}"
echo "  Encryption:  $([[ ${ENCRYPT} -eq 1 ]] && echo "LUKS2 (root + random-key swap)" || echo "none")"
echo "  Profile:     laptop=$([[ ${LAPTOP} -eq 1 ]] && echo "yes" || echo "no"), gpu=${GPU}, yubikey=$([[ ${NO_YUBIKEY} -eq 1 ]] && echo "no" || echo "yes"), secure-boot=$([[ ${SECURE_BOOT} -eq 1 ]] && echo "lanzaboote (auto-provision)" || echo "no")"
echo "  Backups:     $([[ ${ENABLE_BACKUP} -eq 1 ]] && echo "enabled (${BACKUP_REPO})" || echo "disabled")"
echo "  Restore:     ${RESTORE_FROM:-none}"
echo "  Tailscale:   $([[ ${TAILSCALE_ENABLED} -eq 1 ]] && echo "auto-join on first boot" || echo "manual")"
echo "  Repo source: ${REPO_PATH:-${REPO_URL}}"
echo "  User:        ${PRIMARY_USER} (password: $([[ -n "${USER_PASSWORD}" ]] && echo "will be set" || echo "not set"))"
echo "========================================"
warn "ALL DATA ON ${DISK} WILL BE PERMANENTLY DESTROYED!"

if [[ ${ASSUME_YES} -ne 1 ]]; then
  if [[ ${INTERACTIVE} -ne 1 ]]; then
    die "Refusing to wipe ${DISK} without --yes in non-interactive mode."
  fi
  read -r -p "Type 'yes' to continue: " confirm
  if [[ "${confirm}" != "yes" ]]; then
    die "Aborted by user."
  fi
fi

log "Partitioning, formatting, and mounting ${DISK} with disko"
DISKO_ARGS=(--mode "destroy,format,mount" --yes-wipe-all-disks)
if grep -q 'inputs\.disko' "${HOST_DIR}/disko.nix"; then
  git -C "${REPO_DIR}" add "hosts/${HOST}"
  DISKO_ARGS+=(--flake "${REPO_DIR}#${HOST}")
else
  DISKO_ARGS+=("${HOST_DIR}/disko.nix")
fi

if command -v disko >/dev/null 2>&1; then
  disko "${DISKO_ARGS[@]}"
else
  nix --extra-experimental-features 'nix-command flakes' \
    run github:nix-community/disko -- "${DISKO_ARGS[@]}"
fi

if [[ ${SCAFFOLDED} -eq 1 && ${ENCRYPT} -eq 1 ]]; then
  finalize_luks_disko "${HOST_DIR}/disko.nix"
fi

log "Generating hardware-configuration.nix (without filesystems)"
nixos-generate-config --no-filesystems --root /mnt --show-hardware-config \
  > "${HOST_DIR}/hardware-configuration.nix"

# Ensure Nix flakes can see newly created/modified host files.
git -C "${REPO_DIR}" add "hosts/${HOST}"

log "Installing NixOS flake: ${REPO_DIR}#${HOST}"
nixos-install --no-root-passwd --no-channel-copy --flake "${REPO_DIR}#${HOST}"

# Optional disaster-recovery Restic restore
if [[ -n "${RESTORE_FROM}" ]]; then
  command -v restic >/dev/null 2>&1 || die "restic is required for --restore-from"
  log "Restoring user data from Restic repository: ${RESTORE_FROM} (snapshot: ${RESTORE_SNAPSHOT})"

  EFFECTIVE_RESTIC_PW="${RESTIC_PASSWORD_FILE}"
  EFFECTIVE_RCLONE_CONF="${RCLONE_CONFIG}"

  if [[ -z "${EFFECTIVE_RESTIC_PW}" ]]; then
    if [[ -n "${AGE_KEY_FILE}" && -f "${REPO_DIR}/${SOPS_FILE}" ]]; then
      command -v sops >/dev/null 2>&1 || die "sops is required to decrypt ${SOPS_FILE}"
      EFFECTIVE_RESTIC_PW="${WORK_DIR}/restic.pw"
      (umask 077 && SOPS_AGE_KEY_FILE="${AGE_KEY_FILE}" sops -d --extract '["restic"]["password"]' "${REPO_DIR}/${SOPS_FILE}" > "${EFFECTIVE_RESTIC_PW}")
      if [[ -z "${EFFECTIVE_RCLONE_CONF}" && "${RESTORE_FROM}" == rclone:* ]]; then
        EFFECTIVE_RCLONE_CONF="${WORK_DIR}/rclone.conf"
        (umask 077 && SOPS_AGE_KEY_FILE="${AGE_KEY_FILE}" sops -d --extract '["restic"]["rclone_conf"]' "${REPO_DIR}/${SOPS_FILE}" > "${EFFECTIVE_RCLONE_CONF}")
      fi
    else
      die "--restore-from requires either --restic-password-file or --age-key-file with ${SOPS_FILE}."
    fi
  fi

  RESTIC_ENV=()
  if [[ -n "${EFFECTIVE_RCLONE_CONF}" ]]; then
    command -v rclone >/dev/null 2>&1 || die "rclone is required for rclone-backed Restic restore"
    RESTIC_ENV+=(RCLONE_CONFIG="${EFFECTIVE_RCLONE_CONF}")
  fi

  env "${RESTIC_ENV[@]}" restic \
    -r "${RESTORE_FROM}" \
    --password-file "${EFFECTIVE_RESTIC_PW}" \
    restore "${RESTORE_SNAPSHOT}" \
    --target /mnt

  nixos-enter --root /mnt -c "chown -R ${PRIMARY_USER}:users /home/${PRIMARY_USER}"
fi

# Install age private key if provided
if [[ -n "${AGE_KEY_FILE}" ]]; then
  log "Installing sops age key to /mnt/home/${PRIMARY_USER}/.config/sops/age/keys.txt"
  mkdir -p "/mnt/home/${PRIMARY_USER}/.config/sops/age"
  install -m 0600 "${AGE_KEY_FILE}" "/mnt/home/${PRIMARY_USER}/.config/sops/age/keys.txt"
  chmod 0700 "/mnt/home/${PRIMARY_USER}/.config/sops/age"
  nixos-enter --root /mnt -c "chown -R ${PRIMARY_USER}:users /home/${PRIMARY_USER}/.config/sops"
fi

# Install Tailscale auth key if provided
if [[ ${TAILSCALE_ENABLED} -eq 1 ]]; then
  log "Installing Tailscale auth key to /mnt/var/lib/tailscale/authkey"
  mkdir -p /mnt/var/lib/tailscale
  if [[ -n "${TAILSCALE_AUTHKEY_FILE}" ]]; then
    install -m 0600 "${TAILSCALE_AUTHKEY_FILE}" /mnt/var/lib/tailscale/authkey
  else
    (umask 077 && printf '%s' "${TAILSCALE_AUTHKEY}" > /mnt/var/lib/tailscale/authkey)
  fi
fi

log "Copying flake repository to /mnt/home/${PRIMARY_USER}/nixos"
mkdir -p "/mnt/home/${PRIMARY_USER}"
rsync -a --delete "${REPO_DIR}/" "/mnt/home/${PRIMARY_USER}/nixos/"

if [[ ${GIT_COMMIT} -eq 1 && ${SCAFFOLDED} -eq 1 ]]; then
  log "Committing scaffolded host configuration in /mnt/home/${PRIMARY_USER}/nixos"
  git -C "/mnt/home/${PRIMARY_USER}/nixos" add "hosts/${HOST}"
  if ! git -C "/mnt/home/${PRIMARY_USER}/nixos" diff --cached --quiet; then
    git -C "/mnt/home/${PRIMARY_USER}/nixos" \
      -c user.name="${GIT_USER_NAME}" \
      -c user.email="${GIT_USER_EMAIL}" \
      commit -m "Add ${HOST} workstation host"
  fi
fi

nixos-enter --root /mnt -c "chown -R ${PRIMARY_USER}:users /home/${PRIMARY_USER}/nixos"

if [[ -n "${USER_PASSWORD}" ]]; then
  log "Setting password for user '${PRIMARY_USER}'"
  printf '%s:%s\n' "${PRIMARY_USER}" "${USER_PASSWORD}" | nixos-enter --root /mnt -c "chpasswd"
fi

log "Installation complete!"
cat <<EOF

Next steps after rebooting into '${HOST}':
  1. Log in as '${PRIMARY_USER}' in SDDM / KDE Plasma 6.
$([[ ${TAILSCALE_ENABLED} -eq 1 ]] && echo "  2. Verify Tailscale auto-join:  tailscale status (then remove /var/lib/tailscale/authkey)" || echo "  2. Authenticate Tailscale:  sudo tailscale up")
$([[ ${NO_YUBIKEY} -eq 1 ]] && echo "  3. YubiKey U2F is disabled on this host." || echo "  3. (Optional) Register YubiKey U2F:  mkdir -p ~/.config/Yubico && pamu2fcfg > ~/.config/Yubico/u2f_keys")
$([[ ${GIT_COMMIT} -eq 1 && ${SCAFFOLDED} -eq 1 ]] && echo "  4. Push your committed host config in ~/nixos:  git push" || echo "  4. Commit your new host config in ~/nixos:  git status && git commit -m \"Add ${HOST} host\"")
$([[ ${SECURE_BOOT} -eq 1 ]] && echo "  5. Secure Boot: ensure UEFI is in Setup Mode, reboot once to auto-enroll keys, verify with 'sudo sbctl status', then remove 'autoProvision = true;' from hosts/${HOST}/default.nix and rebuild." || true)
EOF

if [[ ${NO_REBOOT} -eq 1 ]]; then
  log "--no-reboot specified; skipping reboot."
else
  log "Rebooting in 5 seconds (Ctrl-C to cancel)..."
  sleep 5
  reboot
fi
