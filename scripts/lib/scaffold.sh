# shellcheck shell=bash
# Shared NixOS workstation host scaffolding helpers.
# Sourced by scripts/bootstrap.sh and scripts/bootstrap-remote.sh.

validate_bootstrap_options() {
  local host="$1"
  local fs="$2"
  local bootloader="$3"
  local gpu="$4"
  local secure_boot="${5:-0}"

  if [[ ! "${host}" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
    die "Invalid hostname '${host}'. Use alphanumeric characters, '-' or '_'."
  fi
  if [[ "${host}" == "installer" ]]; then
    die "Hostname 'installer' is reserved for the installer ISO."
  fi

  case "${fs}" in
    ext4|btrfs) ;;
    *) die "Invalid filesystem '${fs}'. Expected 'ext4' or 'btrfs'." ;;
  esac

  case "${bootloader}" in
    grub|systemd-boot) ;;
    *) die "Invalid bootloader '${bootloader}'. Expected 'grub' or 'systemd-boot'." ;;
  esac

  case "${gpu}" in
    none|intel|amd|nvidia|nvidia-open) ;;
    *) die "Invalid GPU profile '${gpu}'. Expected one of: none, intel, amd, nvidia, nvidia-open." ;;
  esac

  if [[ "${secure_boot}" -eq 1 && "${bootloader}" != "systemd-boot" ]]; then
    die "--secure-boot requires --bootloader systemd-boot (UEFI only)."
  fi
}

scaffold_workstation_host() {
  local host_dir="$1"
  local host="$2"
  local disk="$3"
  local fs="$4"
  local bootloader="$5"
  local swap_size="$6"
  local encrypt="$7"
  local luks_keyfile="$8"
  local laptop="$9"
  local gpu="${10}"
  local no_yubikey="${11}"
  local enable_backup="${12}"
  local backup_repo="${13}"
  local sops_file="${14}"
  local tailscale_authkey="${15}"
  local secure_boot="${16:-0}"

  mkdir -p "${host_dir}"

  local boot_block=""
  if [[ "${bootloader}" == "grub" ]]; then
    boot_block=$(cat <<'EOF'
          boot = {
            name = "boot";
            size = "1M";
            type = "EF02";
          };
EOF
)
  fi

  local swap_block=""
  if [[ "${swap_size}" != "none" && "${swap_size}" != "0" ]]; then
    local swap_random_encryption="false"
    if [[ "${encrypt}" -eq 1 ]]; then
      swap_random_encryption="true"
    fi
    swap_block=$(cat <<EOF
          swap = {
            name = "swap";
            size = "${swap_size}";
            content = {
              type = "swap";
              randomEncryption = ${swap_random_encryption};
            };
          };
EOF
)
  fi

  local fs_content=""
  if [[ "${fs}" == "btrfs" ]]; then
    if [[ "${encrypt}" -eq 1 ]]; then
      fs_content=$(cat <<'EOF'
                type = "btrfs";
                extraArgs = [ "-f" ];
                subvolumes = {
                  "/@" = {
                    mountpoint = "/";
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  };
                  "/@home" = {
                    mountpoint = "/home";
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  };
                  "/@nix" = {
                    mountpoint = "/nix";
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  };
                  "/@log" = {
                    mountpoint = "/var/log";
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  };
                };
EOF
)
    else
      fs_content=$(cat <<'EOF'
              type = "btrfs";
              extraArgs = [ "-f" ];
              subvolumes = {
                "/@" = {
                  mountpoint = "/";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
                "/@home" = {
                  mountpoint = "/home";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
                "/@nix" = {
                  mountpoint = "/nix";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
                "/@log" = {
                  mountpoint = "/var/log";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
              };
EOF
)
    fi
  else
    if [[ "${encrypt}" -eq 1 ]]; then
      fs_content=$(cat <<'EOF'
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
EOF
)
    else
      fs_content=$(cat <<'EOF'
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
EOF
)
    fi
  fi

  local root_block=""
  if [[ "${encrypt}" -eq 1 ]]; then
    root_block=$(cat <<EOF
          luks = {
            name = "luks";
            size = "100%";
            content = {
              type = "luks";
              name = "crypted";
              passwordFile = "${luks_keyfile}";
              settings = {
                allowDiscards = true;
              };
              content = {
${fs_content}
              };
            };
          };
EOF
)
  else
    root_block=$(cat <<EOF
          root = {
            name = "root";
            size = "100%";
            content = {
${fs_content}
            };
          };
EOF
)
  fi

  {
    cat <<EOF
{ ... }:
{
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "${disk}";
      content = {
        type = "gpt";
        partitions = {
EOF
    if [[ -n "${boot_block}" ]]; then
      printf '%s\n' "${boot_block}"
    fi
    cat <<'EOF'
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
EOF
    if [[ -n "${swap_block}" ]]; then
      printf '%s\n' "${swap_block}"
    fi
    printf '%s\n' "${root_block}"
    cat <<'EOF'
        };
      };
    };
  };
}
EOF
  } > "${host_dir}/disko.nix"

  # Build default.nix
  {
    cat <<'EOF'
{ inputs, ... }:
{
  imports = [
    inputs.disko.nixosModules.disko
    ./hardware-configuration.nix
    ./disko.nix
    ../../modules/workstation.nix
EOF
    if [[ "${enable_backup}" -eq 1 ]]; then
      echo "    ../../modules/workstation-backup.nix"
    fi
    cat <<'EOF'
  ];

EOF

    if [[ "${secure_boot}" -eq 1 ]]; then
      cat <<'EOF'
  # UEFI bootloader (lanzaboote via workstation.secureBoot.enable).
  boot.loader.efi.canTouchEfiVariables = true;
EOF
    elif [[ "${bootloader}" == "systemd-boot" ]]; then
      cat <<'EOF'
  # UEFI bootloader.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 10;
  };
  boot.loader.efi.canTouchEfiVariables = true;
EOF
    else
      cat <<'EOF'
  # Hybrid BIOS + UEFI bootloader (disko sets boot.loader.grub.device from EF02).
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
    configurationLimit = 10;
  };
EOF
    fi

    cat <<EOF

  networking.hostName = "${host}";
EOF

    if [[ "${fs}" == "btrfs" ]]; then
      cat <<'EOF'

  services.btrfs.autoScrub.enable = true;
EOF
    fi

    if [[ "${laptop}" -eq 1 || "${gpu}" != "none" || "${no_yubikey}" -eq 1 || "${secure_boot}" -eq 1 ]]; then
      printf '\n  workstation = {\n'
      if [[ "${no_yubikey}" -eq 1 ]]; then
        echo "    yubikey.enable = false;"
      fi
      if [[ "${laptop}" -eq 1 ]]; then
        echo "    laptop.enable = true;"
      fi
      if [[ "${gpu}" != "none" ]]; then
        echo "    gpu = \"${gpu}\";"
      fi
      if [[ "${secure_boot}" -eq 1 ]]; then
        cat <<'EOF'
    secureBoot = {
      enable = true;
      autoProvision = true;
    };
EOF
      fi
      printf '  };\n'
    fi

    if [[ "${enable_backup}" -eq 1 ]]; then
      printf '\n  # Off-site encrypted Restic backups to Google Drive via Rclone + sops-nix.\n'
      printf '  services.workstationBackup = {\n'
      echo "    enable = true;"
      echo "    repository = \"${backup_repo}\";"
      if [[ -n "${sops_file}" && "${sops_file}" != "secrets/hsiq.yaml" ]]; then
        echo "    sopsFile = ../../${sops_file};"
      fi
      printf '  };\n'
    fi

    if [[ "${tailscale_authkey}" -eq 1 ]]; then
      cat <<'EOF'

  services.tailscale.authKeyFile = "/var/lib/tailscale/authkey";
EOF
    fi

    cat <<'EOF'

  system.stateVersion = "26.05";
}
EOF
  } > "${host_dir}/default.nix"
}

finalize_luks_disko() {
  local disko_file="$1"
  sed -i 's|passwordFile = ".*";|askPassword = true;|' "${disko_file}"
}
