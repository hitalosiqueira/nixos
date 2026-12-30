{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../../lib/identity.nix;
  systemdLib = import ../../lib/systemd.nix;

  sddmSyncKwinOutputs = pkgs.writeShellApplication {
    name = "sddm-sync-kwin-outputs";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      SRC="/home/${identity.username}/.config/kwinoutputconfig.json"
      DST="/var/lib/sddm/.config/kwinoutputconfig.json"
      if [ ! -f "$SRC" ] || [ -L "$SRC" ]; then
        echo "Refusing to sync missing or symlinked $SRC" >&2
        exit 1
      fi
      install -D -m 644 -o sddm -g sddm "$SRC" "$DST"
    '';
  };
in
{
  config = lib.mkMerge [
    {
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        users.${identity.username} = import ../../home-manager;
        extraSpecialArgs = { inherit inputs; };
      };

      # Use nh clean on workstations (prunes both system and user profiles with count + age retention).
      nix.gc.automatic = false;

      programs.nh = {
        enable = true;
        flake = "/home/${identity.username}/nixos";
        clean = {
          enable = true;
          dates = "weekly";
          extraArgs = "--keep 10 --keep-since 3d";
        };
      };

      systemd.services.nh-clean.serviceConfig = {
        IOSchedulingClass = "idle";
        Nice = 19;
      };
      systemd.timers.nh-clean.timerConfig.RandomizedDelaySec = "45m";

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
        wayland = {
          enable = lib.mkDefault true;
          compositor = lib.mkDefault "kwin";
        };
      };
      services.desktopManager.plasma6.enable = true;

      # Use native Wayland for Chromium/Brave and Electron apps on Wayland sessions.
      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
      };

      # Declarative system fonts and fontconfig defaults (Nerd Fonts for terminal/editor icons).
      fonts = {
        packages = with pkgs; [
          inter
          roboto
          liberation_ttf
          noto-fonts
          noto-fonts-cjk-sans
          noto-fonts-color-emoji
          nerd-fonts.jetbrains-mono
          nerd-fonts.meslo-lg
        ];
        fontconfig = {
          antialias = true;
          hinting = {
            enable = true;
            style = "slight";
            autohint = false;
          };
          subpixel = {
            rgba = "rgb";
            lcdfilter = "default";
          };
          defaultFonts = {
            sansSerif = [
              "Inter"
              "Noto Sans"
            ];
            serif = [
              "Noto Serif"
            ];
            monospace = [
              "JetBrainsMono Nerd Font"
              "MesloLGS Nerd Font"
            ];
            emoji = [ "Noto Color Emoji" ];
          };
          localConf = ''
            <?xml version="1.0"?>
            <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
            <fontconfig>
              <match target="pattern">
                <test qual="any" name="family"><string>Segoe UI</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>Helvetica Neue</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>SF Pro Text</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>SF Pro Display</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>-apple-system</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
              <match target="pattern">
                <test qual="any" name="family"><string>BlinkMacSystemFont</string></test>
                <edit name="family" mode="assign" binding="same"><string>Inter</string></edit>
              </match>
            </fontconfig>
          '';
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

    (lib.mkIf
      (config.services.displayManager.sddm.enable && config.services.desktopManager.plasma6.enable)
      {
        systemd.paths.sddm-sync-kwin-outputs = {
          description = "Watch Plasma KWin output configuration for SDDM sync";
          wantedBy = [ "multi-user.target" ];
          pathConfig = {
            PathChanged = "/home/${identity.username}/.config/kwinoutputconfig.json";
            Unit = "sddm-sync-kwin-outputs.service";
          };
        };

        systemd.services.sddm-sync-kwin-outputs = {
          description = "Sync Plasma KWin multi-monitor layout to SDDM";
          wantedBy = [ "multi-user.target" ];
          unitConfig.ConditionPathExists = "/home/${identity.username}/.config/kwinoutputconfig.json";
          serviceConfig = systemdLib.hardenedServiceConfig // {
            Type = "oneshot";
            ExecStart = lib.getExe sddmSyncKwinOutputs;
            PrivateNetwork = true;
            ProtectHome = "read-only";
            ReadWritePaths = [ "/var/lib/sddm/.config" ];
          };
        };
      }
    )
  ];
}
