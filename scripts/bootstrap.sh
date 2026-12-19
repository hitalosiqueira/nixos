#!/usr/bin/env bash
set -euo pipefail

DEFAULT_REPO_URL="https://github.com/hitalosiqueira/nixos.git"
PRIMARY_USER="hsiq"
DEFAULT_SWAP_SIZE="4G"

HOST=""
DISK=""
SWAP_SIZE=""
REPO_URL="${DEFAULT_REPO_URL}"
BRANCH=""
REPO_PATH=""
USER_PASSWORD=""
ENCRYPT=0
LUKS_PASSWORD=""
ASSUME_YES=0
NO_REBOOT=0

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [OPTIONS]

Bootstrap a new NixOS workstation directly from a NixOS live ISO.

Options:
  --host <name>            Hostname to configure (scaffolds hosts/<name>/ if new)
  --disk <device>          Target block device to wipe and partition (e.g. /dev/nvme0n1, /dev/vda)
  --swap-size <size|none>  Swap partition size (default: 4G; use "none" to disable swap)
  --repo-url <url>         Git repository URL to clone (default: https://github.com/hitalosiqueira/nixos.git)
  --branch <branch>        Optional git branch or tag to checkout
  --repo-path <dir>        Use an existing local repository checkout instead of cloning
  --user-password <pass>   Set login password for primary user (prompted interactively if omitted)
  --encrypt                Enable LUKS2 full-disk encryption for root (and random-key swap)
  --luks-password <pass>   LUKS2 passphrase when --encrypt is enabled (prompted interactively if omitted)
  --yes                    Skip destructive disk-wipe confirmation prompt
  --no-reboot              Do not reboot automatically after installation
  -h, --help               Show this help message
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
      shift
      ;;
    --luks-password)
      ENCRYPT=1
      LUKS_PASSWORD="${2:-}"
      shift 2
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

if [[ ! "${HOST}" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
  die "Invalid hostname '${HOST}'. Use alphanumeric characters, '-' or '_'."
fi
if [[ "${HOST}" == "installer" ]]; then
  die "Hostname 'installer' is reserved for the installer ISO."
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

# Prompt for swap size if omitted
if [[ -z "${SWAP_SIZE}" ]]; then
  if [[ ${INTERACTIVE} -eq 1 ]]; then
    read -r -p "Swap partition size [${DEFAULT_SWAP_SIZE}, or 'none']: " SWAP_SIZE
  fi
  SWAP_SIZE="${SWAP_SIZE:-${DEFAULT_SWAP_SIZE}}"
fi

# Prompt for LUKS2 full-disk encryption if not already enabled
if [[ ${ENCRYPT} -eq 0 && ${INTERACTIVE} -eq 1 ]]; then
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

if [[ ! -f "${HOST_DIR}/default.nix" ]]; then
  log "Scaffolding new workstation host: hosts/${HOST}"
  mkdir -p "${HOST_DIR}"
  SCAFFOLDED=1

  SWAP_BLOCK=""
  if [[ "${SWAP_SIZE}" != "none" && "${SWAP_SIZE}" != "0" ]]; then
    SWAP_RANDOM_ENCRYPTION="false"
    if [[ ${ENCRYPT} -eq 1 ]]; then
      SWAP_RANDOM_ENCRYPTION="true"
    fi
    SWAP_BLOCK=$(cat <<EOF
          swap = {
            name = "swap";
            size = "${SWAP_SIZE}";
            content = {
              type = "swap";
              randomEncryption = ${SWAP_RANDOM_ENCRYPTION};
            };
          };
EOF
)
  fi

  if [[ ${ENCRYPT} -eq 1 ]]; then
    LUKS_KEYFILE="${WORK_DIR}/luks.key"
    (umask 077 && printf '%s' "${LUKS_PASSWORD}" > "${LUKS_KEYFILE}")
    ROOT_BLOCK=$(cat <<EOF
          luks = {
            name = "luks";
            size = "100%";
            content = {
              type = "luks";
              name = "crypted";
              passwordFile = "${LUKS_KEYFILE}";
              settings = {
                allowDiscards = true;
              };
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
              };
            };
          };
EOF
)
  else
    ROOT_BLOCK=$(cat <<EOF
          root = {
            name = "root";
            size = "100%";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
EOF
)
  fi

  cat > "${HOST_DIR}/disko.nix" <<EOF
{ ... }:
{
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "${DISK}";
      content = {
        type = "gpt";
        partitions = {
          boot = {
            name = "boot";
            size = "1M";
            type = "EF02";
          };
          esp = {
            name = "ESP";
            size = "512M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
${SWAP_BLOCK}
${ROOT_BLOCK}
        };
      };
    };
  };
}
EOF

  cat > "${HOST_DIR}/default.nix" <<EOF
{ inputs, ... }:
{
  imports = [
    inputs.disko.nixosModules.disko
    ./hardware-configuration.nix
    ./disko.nix
    ../../modules/workstation.nix
  ];

  # Hybrid BIOS + UEFI bootloader (disko sets boot.loader.grub.device from EF02).
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
    configurationLimit = 10;
  };

  networking.hostName = "${HOST}";

  system.stateVersion = "26.05";
}
EOF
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
echo "  Swap size:   ${SWAP_SIZE}"
echo "  Encryption:  $([[ ${ENCRYPT} -eq 1 ]] && echo "LUKS2 (root + random-key swap)" || echo "none")"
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
  sed -i 's|passwordFile = ".*";|askPassword = true;|' "${HOST_DIR}/disko.nix"
fi

log "Generating hardware-configuration.nix (without filesystems)"
nixos-generate-config --no-filesystems --root /mnt --show-hardware-config \
  > "${HOST_DIR}/hardware-configuration.nix"

# Ensure Nix flakes can see newly created/modified host files.
git -C "${REPO_DIR}" add "hosts/${HOST}"

log "Installing NixOS flake: ${REPO_DIR}#${HOST}"
nixos-install --no-root-passwd --no-channel-copy --flake "${REPO_DIR}#${HOST}"

log "Copying flake repository to /mnt/home/${PRIMARY_USER}/nixos"
mkdir -p "/mnt/home/${PRIMARY_USER}"
rsync -a --delete "${REPO_DIR}/" "/mnt/home/${PRIMARY_USER}/nixos/"
nixos-enter --root /mnt -c "chown -R ${PRIMARY_USER}:users /home/${PRIMARY_USER}/nixos"

if [[ -n "${USER_PASSWORD}" ]]; then
  log "Setting password for user '${PRIMARY_USER}'"
  printf '%s:%s\n' "${PRIMARY_USER}" "${USER_PASSWORD}" | nixos-enter --root /mnt -c "chpasswd"
fi

log "Installation complete!"
cat <<EOF

Next steps after rebooting into '${HOST}':
  1. Log in as '${PRIMARY_USER}' in SDDM / KDE Plasma 6.
  2. Authenticate Tailscale:  sudo tailscale up
  3. (Optional) Register YubiKey U2F:  mkdir -p ~/.config/Yubico && pamu2fcfg > ~/.config/Yubico/u2f_keys
  4. Commit your new host config in ~/nixos:  git status && git commit -m "Add ${HOST} host"
EOF

if [[ ${NO_REBOOT} -eq 1 ]]; then
  log "--no-reboot specified; skipping reboot."
else
  log "Rebooting in 5 seconds (Ctrl-C to cancel)..."
  sleep 5
  reboot
fi
