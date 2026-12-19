#!/usr/bin/env bash
set -euo pipefail

# Ensure QEMU and SSH tools are available (auto-enters nix shell if needed).
if ! command -v qemu-system-x86_64 >/dev/null 2>&1 || ! command -v qemu-img >/dev/null 2>&1; then
  if [[ "${_TEST_VM_IN_NIX_SHELL:-0}" -eq 1 ]]; then
    echo "ERROR: qemu-system-x86_64 or qemu-img still not found inside nix shell." >&2
    exit 1
  fi
  export _TEST_VM_IN_NIX_SHELL=1
  exec nix shell nixpkgs#qemu_kvm nixpkgs#openssh -c bash "$0" "$@"
fi

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
VM_DIR="${REPO_ROOT}/.vm-test"

HOST="vm-workstation"
DISK_SIZE="30G"
SWAP_SIZE="2G"
MEMORY="4096"
CPUS="4"
SSH_PORT="2222"
USER_PASSWORD="nixos"
ISO_PATH=""
HEADLESS=0
INTERACTIVE=0
INSTALL_ONLY=0
BOOT_ONLY=0
CLEAN=0

QEMU_PID=""

usage() {
  cat <<'EOF'
Usage: test-vm.sh [OPTIONS]

Test the NixOS workstation bootstrap script end-to-end inside a local QEMU/KVM VM.

Options:
  --host <name>           Hostname for the test VM (default: vm-workstation)
  --disk-size <size>      Virtual qcow2 disk size (default: 30G)
  --swap-size <size>      Swap partition size passed to bootstrap.sh (default: 2G)
  --memory <MB>           VM RAM in MiB (default: 4096)
  --cpus <N>              VM vCPU count (default: 4)
  --ssh-port <port>       Localhost port forwarded to VM SSH (default: 2222)
  --user-password <pass>  Login password for hsiq in the VM (default: nixos)
  --iso <path>            Reuse an existing installer ISO instead of building .#installer-iso
  --headless              Boot the installed VM on serial console instead of a GUI window
  --interactive           Boot installer ISO and drop into SSH to run bootstrap.sh manually
  --install-only          Run automated installation, shut down installer VM, and exit
  --boot-only             Skip installation and boot existing .vm-test/<host>.qcow2
  --clean                 Remove .vm-test/ disk images and logs, then exit
  -h, --help              Show this help message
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

cleanup() {
  if [[ -n "${QEMU_PID}" ]] && kill -0 "${QEMU_PID}" 2>/dev/null; then
    kill "${QEMU_PID}" 2>/dev/null || true
    wait "${QEMU_PID}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --disk-size)
      DISK_SIZE="${2:-}"
      shift 2
      ;;
    --swap-size)
      SWAP_SIZE="${2:-}"
      shift 2
      ;;
    --memory)
      MEMORY="${2:-}"
      shift 2
      ;;
    --cpus)
      CPUS="${2:-}"
      shift 2
      ;;
    --ssh-port)
      SSH_PORT="${2:-}"
      shift 2
      ;;
    --user-password)
      USER_PASSWORD="${2:-}"
      shift 2
      ;;
    --iso)
      ISO_PATH="${2:-}"
      shift 2
      ;;
    --headless)
      HEADLESS=1
      shift
      ;;
    --interactive)
      INTERACTIVE=1
      shift
      ;;
    --install-only)
      INSTALL_ONLY=1
      shift
      ;;
    --boot-only)
      BOOT_ONLY=1
      shift
      ;;
    --clean)
      CLEAN=1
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

if [[ ${CLEAN} -eq 1 ]]; then
  log "Removing ${VM_DIR}"
  rm -rf "${VM_DIR}"
  exit 0
fi

mkdir -p "${VM_DIR}"
DISK_IMG="${VM_DIR}/${HOST}.qcow2"
INSTALLER_LOG="${VM_DIR}/${HOST}-installer.log"

KVM_ARGS=()
if [[ -w /dev/kvm ]]; then
  KVM_ARGS=(-enable-kvm -cpu host)
else
  warn "/dev/kvm is not writable; falling back to slow software emulation (TCG)."
  KVM_ARGS=(-cpu max)
fi

SSH_OPTS=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR
  -o ConnectTimeout=3
  -o BatchMode=yes
  -p "${SSH_PORT}"
)

wait_for_ssh() {
  local timeout="${1:-120}"
  local elapsed=0
  log "Waiting for installer SSH on 127.0.0.1:${SSH_PORT} (log: ${INSTALLER_LOG})"
  while [[ ${elapsed} -lt ${timeout} ]]; do
    if ! kill -0 "${QEMU_PID}" 2>/dev/null; then
      die "QEMU exited unexpectedly. Check ${INSTALLER_LOG}."
    fi
    if ssh "${SSH_OPTS[@]}" "root@127.0.0.1" true 2>/dev/null; then
      log "SSH is ready (${elapsed}s)"
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done
  die "Timed out waiting for SSH after ${timeout}s. Check ${INSTALLER_LOG}."
}

stop_installer_vm() {
  if [[ -n "${QEMU_PID}" ]] && kill -0 "${QEMU_PID}" 2>/dev/null; then
    log "Powering off installer VM"
    ssh "${SSH_OPTS[@]}" "root@127.0.0.1" "poweroff" 2>/dev/null || true
    local waited=0
    while kill -0 "${QEMU_PID}" 2>/dev/null && [[ ${waited} -lt 30 ]]; do
      sleep 1
      waited=$((waited + 1))
    done
    if kill -0 "${QEMU_PID}" 2>/dev/null; then
      kill "${QEMU_PID}" 2>/dev/null || true
    fi
    wait "${QEMU_PID}" 2>/dev/null || true
    QEMU_PID=""
  fi
}

if [[ ${BOOT_ONLY} -ne 1 ]]; then
  if [[ -z "${ISO_PATH}" ]]; then
    log "Building custom installer ISO (.#installer-iso)"
    nix build "${REPO_ROOT}#installer-iso" -o "${VM_DIR}/iso-result"
    ISO_PATH="$(find "${VM_DIR}/iso-result/iso" -maxdepth 1 -name '*.iso' | head -n 1)"
  fi
  [[ -f "${ISO_PATH}" ]] || die "Installer ISO not found: ${ISO_PATH}"

  log "Creating fresh ${DISK_SIZE} virtual disk: ${DISK_IMG}"
  rm -f "${DISK_IMG}"
  qemu-img create -f qcow2 "${DISK_IMG}" "${DISK_SIZE}" >/dev/null

  log "Booting installer ISO in QEMU/KVM (${MEMORY} MiB RAM, ${CPUS} vCPUs)"
  rm -f "${INSTALLER_LOG}"
  qemu-system-x86_64 \
    "${KVM_ARGS[@]}" \
    -m "${MEMORY}" \
    -smp "${CPUS}" \
    -boot d \
    -cdrom "${ISO_PATH}" \
    -drive "file=${DISK_IMG},format=qcow2,if=virtio" \
    -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" \
    -display none \
    -serial "file:${INSTALLER_LOG}" \
    -monitor none &
  QEMU_PID=$!

  wait_for_ssh 120

  log "Syncing local NixOS repository into VM (/tmp/nixos-src)"
  ssh "${SSH_OPTS[@]}" "root@127.0.0.1" "rm -rf /tmp/nixos-src && mkdir -p /tmp/nixos-src"
  tar -C "${REPO_ROOT}" \
    --exclude='.vm-test' \
    --exclude='result' \
    --exclude='result-*' \
    -cf - . \
    | ssh "${SSH_OPTS[@]}" "root@127.0.0.1" "tar -C /tmp/nixos-src -xf -"

  if [[ ${INTERACTIVE} -eq 1 ]]; then
    log "Opening interactive SSH session into installer VM"
    cat <<EOF
Hint: Run the bootstrap script against your synced local repo with:
  /tmp/nixos-src/scripts/bootstrap.sh --repo-path /tmp/nixos-src --disk /dev/vda --no-reboot
EOF
    ssh \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR \
      -p "${SSH_PORT}" \
      "root@127.0.0.1" || true
  else
    log "Running bootstrap.sh inside installer VM (host=${HOST}, disk=/dev/vda, swap=${SWAP_SIZE})"
    # shellcheck disable=SC2029
    ssh "${SSH_OPTS[@]}" "root@127.0.0.1" \
      "bash /tmp/nixos-src/scripts/bootstrap.sh \
        --host '${HOST}' \
        --disk /dev/vda \
        --swap-size '${SWAP_SIZE}' \
        --repo-path /tmp/nixos-src \
        --user-password '${USER_PASSWORD}' \
        --yes \
        --no-reboot"
  fi

  stop_installer_vm
fi

if [[ ${INSTALL_ONLY} -eq 1 ]]; then
  log "Installation complete (--install-only). Boot later with:"
  echo "  ./scripts/test-vm.sh --boot-only --host ${HOST}"
  exit 0
fi

[[ -f "${DISK_IMG}" ]] || die "Virtual disk not found: ${DISK_IMG} (run without --boot-only first)"

DISPLAY_ARGS=(-vga virtio -display default)
if [[ ${HEADLESS} -eq 1 ]]; then
  DISPLAY_ARGS=(-nographic)
fi

log "Booting installed workstation '${HOST}' from ${DISK_IMG}"
if [[ ${HEADLESS} -eq 0 ]]; then
  echo "  Login user: hsiq / password: ${USER_PASSWORD}"
  echo "  Close the QEMU window when done."
else
  echo "  Press Ctrl-A then X to exit QEMU serial console."
fi

exec qemu-system-x86_64 \
  "${KVM_ARGS[@]}" \
  -m "${MEMORY}" \
  -smp "${CPUS}" \
  -drive "file=${DISK_IMG},format=qcow2,if=virtio" \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" \
  "${DISPLAY_ARGS[@]}"
