{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.workstation.anonVm;

  anonVmSystem = inputs.nixpkgs.lib.nixosSystem {
    system = pkgs.stdenv.hostPlatform.system;
    modules = [ ../../hosts/anon-vm ];
  };

  storeImage = pkgs.callPackage "${inputs.nixpkgs}/nixos/lib/make-squashfs.nix" {
    fileName = "anon-vm-store";
    storeContents = [ anonVmSystem.config.system.build.toplevel ];
    comp = "zstd -Xcompression-level 3";
  };

  guestKernel = "${anonVmSystem.config.system.build.kernel}/bzImage";
  guestInitrd = "${anonVmSystem.config.system.build.initialRamdisk}/initrd";
  guestInit = "${anonVmSystem.config.system.build.toplevel}/init";
  guestKernelParams = lib.concatStringsSep " " anonVmSystem.config.boot.kernelParams;

  anonVmCli = pkgs.writeShellApplication {
    name = "anon-vm";
    runtimeInputs = with pkgs; [
      coreutils
      qemu_kvm
    ];
    text = ''
      headless=0
      offline=0
      share_dir=""
      share_rw=0
      ram="${toString cfg.defaultRamMb}"
      cpus="${toString cfg.defaultCpus}"

      usage() {
        cat <<EOF
      Usage: anon-vm [options]

      Launch an ephemeral, RAM-only, Tor-enforced anonymous NixOS VM.
      All runtime state lives in tmpfs and is destroyed on poweroff.

      Options:
        --headless          Boot into serial console CLI (no GUI window; Ctrl-a x or poweroff to exit)
        --offline           Airgapped mode (no virtual NIC, Tor disabled)
        --share <dir>       Mount host <dir> read-only at ~/shared in guest
        --share-rw <dir>    Mount host <dir> read-write at ~/shared in guest
        --ram <MB>          Guest RAM in MiB (default: ${toString cfg.defaultRamMb})
        --cpus <N>          Guest vCPUs (default: ${toString cfg.defaultCpus})
        -h, --help          Show this help message
      EOF
      }

      while [ "$#" -gt 0 ]; do
        case "$1" in
          --headless)
            headless=1
            shift
            ;;
          --offline)
            offline=1
            shift
            ;;
          --share)
            if [ -z "''${2:-}" ]; then
              echo "Missing directory argument for --share" >&2
              exit 1
            fi
            share_dir="$2"
            share_rw=0
            shift 2
            ;;
          --share-rw)
            if [ -z "''${2:-}" ]; then
              echo "Missing directory argument for --share-rw" >&2
              exit 1
            fi
            share_dir="$2"
            share_rw=1
            shift 2
            ;;
          --ram)
            if [ -z "''${2:-}" ]; then
              echo "Missing MiB argument for --ram" >&2
              exit 1
            fi
            ram="$2"
            shift 2
            ;;
          --cpus)
            if [ -z "''${2:-}" ]; then
              echo "Missing count argument for --cpus" >&2
              exit 1
            fi
            cpus="$2"
            shift 2
            ;;
          -h|--help)
            usage
            exit 0
            ;;
          *)
            echo "Unknown option: $1 (use --help)" >&2
            exit 1
            ;;
        esac
      done

      qemu_args=(
        -name "anon-vm"
        -machine q35
        -m "$ram"
        -smp "$cpus"
        -nodefaults
        -device virtio-rng-pci
        -drive "file=${storeImage},format=raw,if=virtio,readonly=on"
        -kernel "${guestKernel}"
        -initrd "${guestInitrd}"
      )

      if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
        qemu_args+=(-enable-kvm -cpu host)
      fi

      cmdline="init=${guestInit} ${guestKernelParams}"

      if [ "$offline" -eq 1 ]; then
        qemu_args+=(-nic none)
        cmdline="$cmdline anon.offline=1"
      else
        # Random locally-administered unicast MAC address per boot.
        mac_tail="$(od -An -N3 -tx1 /dev/urandom | tr -d ' \n')"
        mac="52:54:00:''${mac_tail:0:2}:''${mac_tail:2:2}:''${mac_tail:4:2}"
        qemu_args+=(
          -netdev "user,id=net0"
          -device "virtio-net-pci,netdev=net0,mac=$mac"
        )
      fi

      if [ "$headless" -eq 1 ]; then
        qemu_args+=(-nographic -serial mon:stdio)
        cmdline="$cmdline systemd.unit=multi-user.target console=ttyS0"
      else
        qemu_args+=(
          -device virtio-vga-gl
          -display "gtk,gl=on"
          -device virtio-keyboard-pci
          -device virtio-tablet-pci
        )
      fi

      if [ -n "$share_dir" ]; then
        if [ ! -d "$share_dir" ]; then
          echo "Shared directory does not exist: $share_dir" >&2
          exit 1
        fi
        resolved_share="$(readlink -f "$share_dir")"
        virtfs_opts="local,path=$resolved_share,mount_tag=hostshare,security_model=none"
        if [ "$share_rw" -eq 0 ]; then
          virtfs_opts="$virtfs_opts,readonly=on"
        fi
        qemu_args+=(-virtfs "$virtfs_opts")
        cmdline="$cmdline anon.share=1"
      fi

      qemu_args+=(-append "$cmdline")

      exec qemu-system-x86_64 "''${qemu_args[@]}"
    '';
  };
in
{
  options.workstation.anonVm = {
    enable = lib.mkEnableOption "ephemeral RAM-only Tor-enforced anonymous NixOS VM (`anon-vm` CLI)";

    defaultRamMb = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4096;
      description = "Default RAM allocation (in MiB) for `anon-vm`.";
    };

    defaultCpus = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = "Default vCPU count for `anon-vm`.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ anonVmCli ];
  };
}
