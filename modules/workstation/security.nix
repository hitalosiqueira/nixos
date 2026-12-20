{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../../lib/identity.nix;
  cfg = config.workstation;

  usbCli = pkgs.writeShellApplication {
    name = "usb";
    runtimeInputs = with pkgs; [
      coreutils
      gnused
      usbguard
    ];
    text = ''
      usage() {
        cat <<'EOF'
      Usage: usb <command> [device-id]

      Inspect and manage USBGuard devices on this workstation.

      Commands:
        status | list   List all USB devices known to USBGuard
        blocked         List currently blocked USB devices
        allow <id>      Temporarily allow a blocked USB device by numeric ID
        block <id>      Block a USB device by numeric ID
        rule <id>       Print a port-independent Nix allow rule for workstation.usbguard.rules
        -h, --help      Show this help message
      EOF
      }

      cmd="''${1:-status}"
      shift || true

      case "$cmd" in
        -h|--help)
          usage
          ;;
        status|list)
          usbguard list-devices
          ;;
        blocked)
          usbguard list-devices -b
          ;;
        allow)
          if [ -z "''${1:-}" ]; then
            echo "Usage: usb allow <device-id>" >&2
            exit 1
          fi
          usbguard allow-device "$1"
          ;;
        block)
          if [ -z "''${1:-}" ]; then
            echo "Usage: usb block <device-id>" >&2
            exit 1
          fi
          usbguard block-device "$1"
          ;;
        rule)
          if [ -z "''${1:-}" ]; then
            echo "Usage: usb rule <device-id>" >&2
            exit 1
          fi
          line="$(usbguard list-devices | sed -n "s/^''${1}: //p")"
          if [ -z "$line" ]; then
            echo "No USBGuard device found with ID: $1" >&2
            exit 1
          fi
          printf '%s\n' "$line" | sed -E 's/^(block|reject|allow) /allow /; s/ via-port "[^"]*"//g; s/ parent-hash "[^"]*"//g'
          ;;
        *)
          echo "Unknown command: $cmd (use 'usb --help')" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  options.workstation = {
    yubikey.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable YubiKey PAM U2F authentication, pcscd, and auto-lock on removal.";
    };

    secureBoot = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable UEFI Secure Boot signing via lanzaboote (requires /var/lib/sbctl keys or autoProvision).";
      };

      lockdown = lib.mkOption {
        type = lib.types.enum [
          "none"
          "integrity"
          "confidentiality"
        ];
        default = "none";
        description = "Optional Linux kernel lockdown mode to enforce when Secure Boot is enabled (integrity/confidentiality require a custom-built kernel with signed modules, since stock nixpkgs kernels leave CONFIG_MODULE_SIG_KEY empty).";
      };

      autoProvision = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Automatically generate /var/lib/sbctl keys and prepare systemd-boot auto-enrollment (with Microsoft keys) on first boot. Disable after enrollment for strict allowUnsigned = false.";
      };
    };

    usbguard = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable USBGuard to block newly inserted unknown USB devices while allowing boot-time devices.";
      };

      rules = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional USBGuard rules appended to the default YubiKey and USB hub allow rules.";
      };
    };
  };

  config = lib.mkMerge [
    {
      # Authorize Thunderbolt devices via boltd (integrates with KDE Plasma System Settings).
      services.hardware.bolt.enable = lib.mkDefault true;

      # Block kexec kernel replacement, unencrypted hibernation, and Magic SysRq keyboard triggers.
      security.protectKernelImage = lib.mkDefault true;
      boot.kernel.sysctl."kernel.sysrq" = lib.mkDefault 0;
    }

    (lib.mkIf cfg.yubikey.enable {
      services.udev.packages = [ pkgs.yubikey-personalization ];
      services.udev.extraRules = ''
        ACTION=="remove",\
         ENV{ID_BUS}=="usb",\
         ENV{ID_MODEL_ID}=="0407",\
         ENV{ID_VENDOR_ID}=="1050",\
         ENV{ID_VENDOR}=="Yubico",\
         RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
      '';

      security.pam = {
        u2f = {
          enable = true;
          settings.cue = true;
        };
        services = {
          # Require password at initial login (SDDM includes `login`) so
          # pam_kwallet5 receives it and unlocks kdewallet automatically.
          login.u2f.enable = false;
          sddm.u2f.enable = false;
          sudo.u2f.enable = true;
          kde.u2f.enable = true;
          polkit-1.u2f.enable = true;
        };
      };
      services.pcscd.enable = true;

      environment.systemPackages = [ pkgs.pam_u2f ];
    })

    (lib.mkIf cfg.secureBoot.enable {
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
      boot.kernelParams = lib.optional (
        cfg.secureBoot.lockdown != "none"
      ) "lockdown=${cfg.secureBoot.lockdown}";
      boot.lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        configurationLimit = lib.mkDefault 10;
        settings.editor = lib.mkDefault false;
        autoGenerateKeys.enable = cfg.secureBoot.autoProvision;
        autoEnrollKeys = {
          enable = cfg.secureBoot.autoProvision;
          autoReboot = false;
          includeMicrosoftKeys = true;
        };
      };
      security.tpm2 = {
        enable = true;
        pkcs11.enable = true;
        tctiEnvironment.enable = true;
      };
      users.users.${identity.username}.extraGroups = [ "tss" ];
    })

    (lib.mkIf cfg.usbguard.enable {
      services.usbguard = {
        enable = true;
        dbus.enable = true;
        presentControllerPolicy = "allow";
        presentDevicePolicy = "allow";
        implicitPolicyTarget = "block";
        IPCAllowedUsers = [
          "root"
          identity.username
        ];
        rules = lib.concatStringsSep "\n" (
          lib.filter (s: s != "") [
            # Allow single-interface and multi-TT USB hubs (devices behind hubs are still evaluated individually).
            "allow with-interface equals { 09:00:* }"
            "allow with-interface equals { 09:00:* 09:00:* }"
            (lib.optionalString cfg.yubikey.enable "allow id 1050:0407")
            cfg.usbguard.rules
          ]
        );
      };

      systemd.user.services.usbguard-notifier = {
        description = "USBGuard desktop notifications";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.usbguard-notifier}/bin/usbguard-notifier";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };

      environment.systemPackages = [
        pkgs.usbguard-notifier
        usbCli
      ];
    })
  ];
}
