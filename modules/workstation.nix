{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
  cfg = config.workstation;
in
{
  imports = [
    ./common.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.lanzaboote.nixosModules.lanzaboote
  ];

  options.workstation = {
    yubikey.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable YubiKey PAM U2F authentication, pcscd, and auto-lock on removal.";
    };

    laptop.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable laptop power management, thermald, touchpad support, and lid-switch suspend.";
    };

    gpu = lib.mkOption {
      type = lib.types.enum [
        "none"
        "intel"
        "amd"
        "nvidia"
        "nvidia-open"
      ];
      default = "none";
      description = "Optional GPU driver and hardware acceleration profile.";
    };

    containers.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable rootless Podman with Docker CLI compatibility and podman-compose.";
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
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        users.${identity.username} = import ../home-manager;
        extraSpecialArgs = { inherit inputs; };
      };

      hardware.bluetooth = {
        enable = true;
        powerOnBoot = true;
        settings = {
          General = {
            Experimental = true;
            FastConnectable = true;
          };
          Policy = {
            AutoEnable = true;
          };
        };
      };

      programs.gnupg.agent = {
        enable = true;
        enableSSHSupport = false;
      };

      # Select internationalisation properties.
      i18n.defaultLocale = "en_US.UTF-8";

      i18n.extraLocaleSettings = lib.genAttrs [
        "LC_ADDRESS"
        "LC_IDENTIFICATION"
        "LC_MEASUREMENT"
        "LC_MONETARY"
        "LC_NAME"
        "LC_NUMERIC"
        "LC_PAPER"
        "LC_TELEPHONE"
        "LC_TIME"
      ] (_: "pt_PT.UTF-8");

      # Enable the X11 windowing system.
      services.xserver.enable = true;

      # Enable the KDE Plasma Desktop Environment.
      services.displayManager.sddm = {
        enable = true;
        wayland.enable = lib.mkDefault true;
      };
      services.desktopManager.plasma6.enable = true;

      # Declarative system fonts and fontconfig defaults (Nerd Fonts for terminal/editor icons).
      fonts = {
        packages = with pkgs; [
          inter
          noto-fonts
          noto-fonts-color-emoji
          nerd-fonts.jetbrains-mono
          nerd-fonts.meslo-lg
        ];
        fontconfig.defaultFonts = {
          sansSerif = [
            "Inter"
            "Noto Sans"
          ];
          monospace = [
            "JetBrainsMono Nerd Font"
            "MesloLGS Nerd Font"
          ];
          emoji = [ "Noto Color Emoji" ];
        };
      };

      # Configure keymap in X11
      services.xserver.xkb = {
        layout = "us";
        variant = "";
        options = "caps:ctrl_modifier";
      };

      # Make zsh the default shell
      programs.zsh.enable = true;
      users.defaultUserShell = pkgs.zsh;

      # Enable CUPS to print documents.
      services.printing.enable = true;

      # Enable LVFS firmware updates.
      services.fwupd.enable = true;

      # Authorize Thunderbolt devices via boltd (integrates with KDE Plasma System Settings).
      services.hardware.bolt.enable = lib.mkDefault true;

      # Block kexec kernel replacement, unencrypted hibernation, and Magic SysRq keyboard triggers.
      security.protectKernelImage = lib.mkDefault true;
      boot.kernel.sysctl."kernel.sysrq" = lib.mkDefault 0;

      # Proactively kill runaway processes before the desktop freezes under OOM pressure.
      services.earlyoom.enable = lib.mkDefault true;

      # Enable sound with pipewire.
      services.pulseaudio.enable = false;
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };

      # Allow unfree packages
      nixpkgs.config.allowUnfree = true;

      environment.systemPackages = with pkgs; [
        wl-clipboard
        openssl
        scrcpy
        android-tools
        age
        sops
        ssh-to-age
        sbctl
      ];

      nixpkgs.overlays = [
        inputs.antigravity-nix.overlays.default
      ];

      # Managed Brave policies (Brave reads /etc/brave/policies/managed, not /etc/chromium).
      environment.etc."brave/policies/managed/default.json".text = builtins.toJSON {
        BraveRewardsDisabled = true;
        BraveWalletDisabled = true;
        BraveVPNDisabled = 1;
        BraveAIChatEnabled = false;
        BraveNewsDisabled = true;
        BraveStatsPingEnabled = false;
        BraveP3AEnabled = false;
        MetricsReportingEnabled = false;
        PasswordManagerEnabled = false;
        AutofillAddressEnabled = false;
        AutofillCreditCardEnabled = false;
        DnsOverHttpsMode = "off";
        WebRtcIPHandling = "disable_non_proxied_udp";
        DefaultBrowserSettingEnabled = false;
      };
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

    (lib.mkIf cfg.laptop.enable {
      services.power-profiles-daemon.enable = lib.mkDefault true;
      services.upower = {
        enable = lib.mkDefault true;
        criticalPowerAction = lib.mkDefault "PowerOff";
      };
      services.libinput.enable = lib.mkDefault true;
      services.thermald.enable = lib.mkDefault config.hardware.cpu.intel.updateMicrocode;
      services.logind.settings.Login.HandleLidSwitch = lib.mkDefault "suspend";
    })

    (lib.mkIf cfg.containers.enable {
      virtualisation.containers.enable = true;
      virtualisation.podman = {
        enable = true;
        dockerCompat = true;
        defaultNetwork.settings.dns_enabled = true;
        autoPrune = {
          enable = true;
          dates = "weekly";
        };
      };

      environment.systemPackages = [ pkgs.podman-compose ];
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
            # Allow USB hubs (devices behind the hub are still evaluated individually).
            "allow with-interface equals { 09:00:* }"
            (lib.optionalString cfg.yubikey.enable "allow id 1050:0407")
            cfg.usbguard.rules
          ]
        );
      };
    })

    (lib.mkIf (cfg.gpu == "intel") {
      hardware.graphics = {
        enable = true;
        extraPackages = with pkgs; [
          intel-media-driver
          vpl-gpu-rt
        ];
      };
    })

    (lib.mkIf (cfg.gpu == "amd") {
      hardware.graphics = {
        enable = true;
        enable32Bit = true;
      };
      services.xserver.videoDrivers = [ "amdgpu" ];
    })

    (lib.mkIf (cfg.gpu == "nvidia" || cfg.gpu == "nvidia-open") {
      hardware.graphics.enable = true;
      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.nvidia = {
        modesetting.enable = true;
        open = cfg.gpu == "nvidia-open";
        nvidiaSettings = true;
        powerManagement.enable = lib.mkDefault true;
      };
    })
  ];
}
