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

PRIMARY_USER="hsiq"
GIT_USER_NAME="Hitalo Siqueira"
GIT_USER_EMAIL="hsiqueira10@gmail.com"
DEFAULT_SWAP_SIZE="4G"
DEFAULT_FS="ext4"
DEFAULT_BOOTLOADER="grub"
DEFAULT_GPU="none"
DEFAULT_SOPS_FILE="secrets/hsiq.yaml"

HOST=""
TARGET=""
DISK=""
FS="${DEFAULT_FS}"
BOOTLOADER=""
BOOTLOADER_SET=0
SWAP_SIZE="${DEFAULT_SWAP_SIZE}"
ENCRYPT=0
LUKS_PASSWORD=""
LAPTOP=0
GPU="${DEFAULT_GPU}"
NO_YUBIKEY=0
SECURE_BOOT=0
ENABLE_BACKUP=0
BACKUP_REPO=""
SOPS_FILE="${DEFAULT_SOPS_FILE}"
AGE_KEY_FILE=""
TAILSCALE_AUTHKEY=""
TAILSCALE_AUTHKEY_FILE=""
REPO_PATH=""
GIT_COMMIT=0
ASSUME_YES=0

usage() {
  cat <<'EOF'
Usage: bootstrap-remote.sh --host <name> --target <user@host> --disk <device> [OPTIONS]

Provision a remote NixOS workstation over SSH using nixos-anywhere + disko.
The target machine should be booted into the custom installer ISO (e.g. root@nixos-installer.local).

Required Options:
  --host <name>                  Hostname to configure (scaffolds hosts/<name>/ if new)
  --target <user@host>           SSH target of the booted installer (e.g. root@nixos-installer.local)
  --disk <device>                Target block device to wipe and partition (e.g. /dev/nvme0n1)

Workstation Options:
  --fs <ext4|btrfs>              Root filesystem (default: ext4)
  --bootloader <grub|systemd-boot>
                                 Bootloader (default: grub hybrid BIOS+UEFI)
  --swap-size <size|none>        Swap partition size (default: 4G; use "none" to disable swap)
  --encrypt                      Enable LUKS2 full-disk encryption for root (and random-key swap)
  --luks-password <pass>         LUKS2 passphrase when --encrypt is enabled (prompted if omitted)
  --laptop                       Enable laptop profile (power-profiles-daemon, thermald, touchpad, lid suspend)
  --gpu <profile>                GPU profile: none, intel, amd, nvidia, nvidia-open (default: none)
  --no-yubikey                   Disable YubiKey PAM U2F / pcscd / udev auto-lock rules
  --secure-boot                  Enable UEFI Secure Boot (lanzaboote auto-provisioning; requires systemd-boot)
  --enable-backup                Enable automated off-site Restic backups (services.workstationBackup)
  --backup-repo <url>            Restic repository URL (default: rclone:gdrive:<host>-restic)
  --sops-file <rel-path>         Repo-relative SOPS secret file (default: secrets/hsiq.yaml)
  --age-key-file <path>          Inject existing age private key into ~/.config/sops/age/keys.txt
  --tailscale-authkey <key>      Inject one-time Tailscale auth key for automatic first-boot join
  --tailscale-authkey-file <p>   Read Tailscale auth key from file (safer than passing on CLI)
  --repo-path <dir>              Local NixOS flake repository path (default: current git repo root)
  --git-commit                   Commit scaffolded hosts/<host>/ files after successful install
  --yes                          Skip destructive disk-wipe confirmation prompt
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
    --target)
      TARGET="${2:-}"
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
      BOOTLOADER_SET=1
      shift 2
      ;;
    --swap-size)
      SWAP_SIZE="${2:-}"
      shift 2
      ;;
    --encrypt)
      ENCRYPT=1
      shift
      ;;
    --luks-password)
      ENCRYPT=1
      LUKS_PASSWORD="${2:-}"
      shift 2
      ;;
    --laptop)
      LAPTOP=1
      shift
      ;;
    --gpu)
      GPU="${2:-}"
      shift 2
      ;;
    --no-yubikey)
      NO_YUBIKEY=1
      shift
      ;;
    --secure-boot)
      SECURE_BOOT=1
      shift
      ;;
    --enable-backup)
      ENABLE_BACKUP=1
      shift
      ;;
    --backup-repo)
      ENABLE_BACKUP=1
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
    --tailscale-authkey)
      TAILSCALE_AUTHKEY="${2:-}"
      shift 2
      ;;
    --tailscale-authkey-file)
      TAILSCALE_AUTHKEY_FILE="${2:-}"
      shift 2
      ;;
    --repo-path)
      REPO_PATH="${2:-}"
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
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help for usage)"
      ;;
  esac
done

[[ -n "${HOST}" ]] || die "--host is required (use --help for usage)"
[[ -n "${TARGET}" ]] || die "--target is required (e.g. root@nixos-installer.local)"
[[ -n "${DISK}" ]] || die "--disk is required (e.g. /dev/nvme0n1)"

if [[ ${SECURE_BOOT} -eq 1 && ${BOOTLOADER_SET} -eq 0 ]]; then
  BOOTLOADER="systemd-boot"
elif [[ -z "${BOOTLOADER}" ]]; then
  BOOTLOADER="${DEFAULT_BOOTLOADER}"
fi

validate_bootstrap_options "${HOST}" "${FS}" "${BOOTLOADER}" "${GPU}" "${SECURE_BOOT}"

for cmd in git nix ssh; do
  command -v "${cmd}" >/dev/null 2>&1 || die "Required command not found: ${cmd}"
done

if [[ -n "${AGE_KEY_FILE}" && ! -f "${AGE_KEY_FILE}" ]]; then
  die "Age key file not found: ${AGE_KEY_FILE}"
fi
if [[ -n "${TAILSCALE_AUTHKEY_FILE}" && ! -f "${TAILSCALE_AUTHKEY_FILE}" ]]; then
  die "Tailscale auth key file not found: ${TAILSCALE_AUTHKEY_FILE}"
fi

if [[ -z "${REPO_PATH}" ]]; then
  REPO_PATH="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
fi
[[ -f "${REPO_PATH}/flake.nix" ]] || die "flake.nix not found in ${REPO_PATH}; pass --repo-path <dir>"

if [[ ${ENABLE_BACKUP} -eq 1 && -z "${BACKUP_REPO}" ]]; then
  BACKUP_REPO="rclone:gdrive:${HOST}-restic"
fi

TAILSCALE_ENABLED=0
if [[ -n "${TAILSCALE_AUTHKEY}" || -n "${TAILSCALE_AUTHKEY_FILE}" ]]; then
  TAILSCALE_ENABLED=1
fi

INTERACTIVE=0
if [[ -t 0 ]]; then
  INTERACTIVE=1
fi

if [[ ${ENCRYPT} -eq 1 && -z "${LUKS_PASSWORD}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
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

WORK_DIR="$(mktemp -d /tmp/nixos-bootstrap-remote.XXXXXX)"
cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

HOST_DIR="${REPO_PATH}/hosts/${HOST}"
SCAFFOLDED=0

if [[ ! -f "${HOST_DIR}/default.nix" ]]; then
  log "Scaffolding new workstation host: hosts/${HOST}"
  SCAFFOLDED=1

  scaffold_workstation_host \
    "${HOST_DIR}" \
    "${HOST}" \
    "${DISK}" \
    "${FS}" \
    "${BOOTLOADER}" \
    "${SWAP_SIZE}" \
    "${ENCRYPT}" \
    "/tmp/luks.key" \
    "${LAPTOP}" \
    "${GPU}" \
    "${NO_YUBIKEY}" \
    "${ENABLE_BACKUP}" \
    "${BACKUP_REPO}" \
    "${SOPS_FILE}" \
    "${TAILSCALE_ENABLED}" \
    "${SECURE_BOOT}"

  if [[ ! -f "${HOST_DIR}/hardware-configuration.nix" ]]; then
    printf '{ ... }: { }\n' > "${HOST_DIR}/hardware-configuration.nix"
  fi
else
  log "Using existing host configuration: hosts/${HOST}"
  if [[ ! -f "${HOST_DIR}/disko.nix" ]]; then
    die "Host '${HOST}' exists but has no hosts/${HOST}/disko.nix."
  fi
fi

printf '\n'
echo "========================================"
echo "  Remote NixOS Workstation Bootstrap"
echo "========================================"
echo "  Host:        ${HOST} ($([[ ${SCAFFOLDED} -eq 1 ]] && echo "new workstation" || echo "existing host"))"
echo "  SSH target:  ${TARGET}"
echo "  Target disk: ${DISK}"
echo "  Filesystem:  ${FS}"
echo "  Bootloader:  ${BOOTLOADER}"
echo "  Swap size:   ${SWAP_SIZE}"
echo "  Encryption:  $([[ ${ENCRYPT} -eq 1 ]] && echo "LUKS2 (root + random-key swap)" || echo "none")"
echo "  Profile:     laptop=$([[ ${LAPTOP} -eq 1 ]] && echo "yes" || echo "no"), gpu=${GPU}, yubikey=$([[ ${NO_YUBIKEY} -eq 1 ]] && echo "no" || echo "yes"), secure-boot=$([[ ${SECURE_BOOT} -eq 1 ]] && echo "lanzaboote (auto-provision)" || echo "no")"
echo "  Backups:     $([[ ${ENABLE_BACKUP} -eq 1 ]] && echo "enabled (${BACKUP_REPO})" || echo "disabled")"
echo "  Tailscale:   $([[ ${TAILSCALE_ENABLED} -eq 1 ]] && echo "auto-join on first boot" || echo "manual")"
echo "  Local repo:  ${REPO_PATH}"
echo "========================================"
warn "ALL DATA ON ${DISK} ON ${TARGET} WILL BE PERMANENTLY DESTROYED!"

if [[ ${ASSUME_YES} -ne 1 ]]; then
  if [[ ${INTERACTIVE} -ne 1 ]]; then
    die "Refusing to wipe ${DISK} on ${TARGET} without --yes in non-interactive mode."
  fi
  read -r -p "Type 'yes' to continue: " confirm
  if [[ "${confirm}" != "yes" ]]; then
    die "Aborted by user."
  fi
fi

# Stage host files so Nix flakes can evaluate them
git -C "${REPO_PATH}" add "hosts/${HOST}"

ANYWHERE_ARGS=(
  --flake "${REPO_PATH}#${HOST}"
  --generate-hardware-config nixos-generate-config "${HOST_DIR}/hardware-configuration.nix"
  --target-host "${TARGET}"
)

if [[ ${ENCRYPT} -eq 1 ]]; then
  LOCAL_LUKS_KEY="${WORK_DIR}/luks.key"
  (umask 077 && printf '%s' "${LUKS_PASSWORD}" > "${LOCAL_LUKS_KEY}")
  ANYWHERE_ARGS+=(--disk-encryption-keys /tmp/luks.key "${LOCAL_LUKS_KEY}")
fi

EXTRA_DIR="${WORK_DIR}/extra-files"
HAS_EXTRA=0

if [[ -n "${AGE_KEY_FILE}" ]]; then
  HAS_EXTRA=1
  mkdir -p "${EXTRA_DIR}/home/${PRIMARY_USER}/.config/sops/age"
  install -m 0600 "${AGE_KEY_FILE}" "${EXTRA_DIR}/home/${PRIMARY_USER}/.config/sops/age/keys.txt"
  chmod 0700 "${EXTRA_DIR}/home/${PRIMARY_USER}/.config/sops/age"
fi

if [[ ${TAILSCALE_ENABLED} -eq 1 ]]; then
  HAS_EXTRA=1
  mkdir -p "${EXTRA_DIR}/var/lib/tailscale"
  if [[ -n "${TAILSCALE_AUTHKEY_FILE}" ]]; then
    install -m 0600 "${TAILSCALE_AUTHKEY_FILE}" "${EXTRA_DIR}/var/lib/tailscale/authkey"
  else
    (umask 077 && printf '%s' "${TAILSCALE_AUTHKEY}" > "${EXTRA_DIR}/var/lib/tailscale/authkey")
  fi
fi

if [[ ${HAS_EXTRA} -eq 1 ]]; then
  ANYWHERE_ARGS+=(--extra-files "${EXTRA_DIR}")
fi

log "Running nixos-anywhere against ${TARGET}"
if command -v nixos-anywhere >/dev/null 2>&1; then
  nixos-anywhere "${ANYWHERE_ARGS[@]}"
else
  nix --extra-experimental-features 'nix-command flakes' \
    run github:nix-community/nixos-anywhere -- "${ANYWHERE_ARGS[@]}"
fi

if [[ ${SCAFFOLDED} -eq 1 && ${ENCRYPT} -eq 1 ]]; then
  finalize_luks_disko "${HOST_DIR}/disko.nix"
fi

git -C "${REPO_PATH}" add "hosts/${HOST}"

if [[ ${GIT_COMMIT} -eq 1 && ${SCAFFOLDED} -eq 1 ]]; then
  log "Committing scaffolded host configuration in ${REPO_PATH}"
  if ! git -C "${REPO_PATH}" diff --cached --quiet; then
    git -C "${REPO_PATH}" \
      -c user.name="${GIT_USER_NAME}" \
      -c user.email="${GIT_USER_EMAIL}" \
      commit -m "Add ${HOST} workstation host"
  fi
fi

log "Remote workstation installation complete!"
cat <<EOF

Next steps on '${HOST}':
  1. Set a login password for '${PRIMARY_USER}' (e.g. via console/TTY or SSH: sudo passwd ${PRIMARY_USER}).
  2. Clone this repo on '${HOST}':  git clone https://github.com/hitalosiqueira/nixos.git ~/nixos
$([[ -n "${AGE_KEY_FILE}" ]] && echo "  3. Fix ownership of injected age key if needed:  sudo chown -R ${PRIMARY_USER}:users /home/${PRIMARY_USER}/.config/sops" || true)
$([[ ${TAILSCALE_ENABLED} -eq 1 ]] && echo "  4. Verify Tailscale auto-join:  tailscale status (then remove /var/lib/tailscale/authkey)" || echo "  4. Authenticate Tailscale:  sudo tailscale up")
$([[ ${GIT_COMMIT} -eq 1 && ${SCAFFOLDED} -eq 1 ]] && echo "  5. Push your committed host config:  git push" || echo "  5. Review and commit hosts/${HOST}/:  git status && git commit -m \"Add ${HOST} host\"")
$([[ ${SECURE_BOOT} -eq 1 ]] && echo "  6. Secure Boot: ensure UEFI is in Setup Mode, reboot once to auto-enroll keys, verify with 'sudo sbctl status', then remove 'autoProvision = true;' from hosts/${HOST}/default.nix and rebuild." || true)
EOF
