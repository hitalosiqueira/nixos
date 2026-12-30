{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.myShell;
  shellShared = import ./config.nix { inherit pkgs lib; };
in
{
  options.myShell = {
    enable = lib.mkEnableOption "portable Catppuccin Mocha Zsh & CLI environment";

    atuinSyncAddress = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional Atuin sync server URL. When null, Atuin runs strictly local-only.";
    };

    enablePersonalAliases = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable hsiq workstation-specific shell aliases (update, deploy-vault, deck-*, phone-*, tablet-*, note, devShells).";
    };

    enablePodmanSocket = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Export DOCKER_HOST pointing to rootless Podman user socket when present.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.file.".p10k.zsh".source = shellShared.p10kFile;

    xdg.configFile."btop/themes/catppuccin_mocha.theme".source =
      "${shellShared.catppuccinMocha}/btop/catppuccin_mocha.theme";

    xdg.dataFile = lib.mkIf cfg.enablePersonalAliases {
      "zsh/site-functions/_syshealth".text = ''
        #compdef syshealth

        _arguments \
          '--full[Also check fwupdmgr updates and recent Restic snapshots]' \
          '--vault[Also query vault server health over SSH]' \
          '--deck[Also query Steam Deck health over SSH]' \
          '--phone[Also query Pixel phone health via phone status]' \
          '--tablet[Also query Galaxy Tab S7+ health via tablet status]' \
          '--all[Enable --full, --vault, --deck, --phone, and --tablet]' \
          '(-h --help)'{-h,--help}'[Show help message]'
      '';

      "zsh/site-functions/_battery-mode".text = ''
        #compdef battery-mode

        local -a commands
        commands=(
          'status:Show current battery charge and conservation mode'
          'conservation:Enable Long_Life (~80% charge cap, requires sudo)'
          'full:Enable Standard (100% charge, requires sudo)'
        )

        if (( CURRENT == 2 )); then
          _describe 'battery-mode command' commands
        fi
      '';

      "zsh/site-functions/_usb".text = ''
        #compdef usb

        local -a commands
        commands=(
          'status:List all USB devices known to USBGuard'
          'list:List all USB devices known to USBGuard'
          'blocked:List currently blocked USB devices'
          'allow:Temporarily allow a blocked USB device by ID'
          'block:Block a USB device by ID'
          'rule:Print a port-independent Nix allow rule for a device ID'
        )

        if (( CURRENT == 2 )); then
          _describe 'usb command' commands
        fi
      '';
    };

    programs = {
      direnv = {
        enable = true;
        nix-direnv.enable = true;
        enableZshIntegration = true;
      };

      fzf = {
        enable = true;
        enableZshIntegration = true;
        historyWidget.command = "";
        colors = shellShared.fzfColors;
      };

      zoxide = {
        enable = true;
        enableZshIntegration = true;
      };

      eza = {
        enable = true;
        enableZshIntegration = true;
        git = true;
        icons = "auto";
      };

      bat = {
        enable = true;
        config.theme = "Catppuccin Mocha";
        themes."Catppuccin Mocha" = {
          src = shellShared.catppuccinMocha;
          file = "bat/Catppuccin Mocha.tmTheme";
        };
      };

      btop = {
        enable = true;
        settings = shellShared.btopSettings;
      };

      atuin = {
        enable = true;
        enableZshIntegration = true;
        settings =
          shellShared.atuinBaseSettings
          // (
            if cfg.atuinSyncAddress != null then
              {
                auto_sync = true;
                sync_frequency = "10m";
                sync_address = cfg.atuinSyncAddress;
              }
            else
              {
                auto_sync = false;
              }
          );
      };

      yazi = {
        enable = true;
        enableZshIntegration = true;
        shellWrapperName = "y";
        theme = shellShared.yaziTheme;
      };

      zsh = {
        enable = true;
        autosuggestion.enable = true;
        syntaxHighlighting.enable = true;

        plugins = [
          {
            name = "powerlevel10k";
            src = pkgs.zsh-powerlevel10k;
            file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
          }
        ];

        initContent = lib.mkMerge [
          (lib.mkOrder 550 ''
            fpath=("$HOME/.local/share/zsh/site-functions" $fpath)
          '')
          ''
            ${lib.optionalString cfg.enablePodmanSocket ''
              if [[ -S "''${XDG_RUNTIME_DIR:-/run/user/$UID}/podman/podman.sock" ]]; then
                export DOCKER_HOST="unix://''${XDG_RUNTIME_DIR:-/run/user/$UID}/podman/podman.sock"
              fi
            ''}
            [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
            [[ ! -r ~/.zshrc.local ]] || source ~/.zshrc.local
            ${shellShared.tmuxAutoAttachSnippet}
          ''
        ];

        shellAliases = lib.mkIf cfg.enablePersonalAliases {
          update = "nh os switch ~/nixos";
          clean = "nh clean all --keep 10";
          deploy-vault = "deploy ~/nixos#vault";
          stream-on = "ssh steamdeck 'systemctl --user start sunshine'";
          stream-off = "ssh steamdeck 'systemctl --user stop sunshine'";
          stream-status = "ssh steamdeck 'systemctl --user status sunshine --no-pager'";
          deck-stream = "deck stream";
          deck-status = "deck status";
          deck-mount = "deck mount";
          deck-umount = "deck umount";
          phone-mirror = "phone mirror";
          phone-webcam = "phone webcam";
          phone-status = "phone status";
          tablet-mirror = "tablet mirror";
          tablet-status = "tablet status";
          jf = "jellyfin-desktop";
          proj = "projector";
          movie-night = "projector movie";
          game-night = "projector game";
          ngo = "nix develop ~/nixos#go";
          npy = "nix develop ~/nixos#python";
          nnode = "nix develop ~/nixos#node";
          nrust = "nix develop ~/nixos#rust";
          ni = "note idea";
          np = "note project";
          nl = "note learn";
          nd = "note daily";
          nw = "note weekly";
          nc = "note chores";
          ns = "note search";
          notes = "cd ~/Sync/notes";
        };

        history = shellShared.zshHistory;
      };
    };
  };
}
