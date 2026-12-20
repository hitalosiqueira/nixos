{ lib, pkgs, ... }:
let
  catppuccinMocha = pkgs.catppuccin.override {
    variant = "mocha";
    themeList = [
      "bat"
      "btop"
    ];
  };
in
{
  home.file.".p10k.zsh".source = ./p10k.zsh;

  xdg.configFile."btop/themes/catppuccin_mocha.theme".source =
    "${catppuccinMocha}/btop/catppuccin_mocha.theme";

  xdg.dataFile."zsh/site-functions/_syshealth".text = ''
    #compdef syshealth

    _arguments \
      '--full[Also check fwupdmgr updates and recent Restic snapshots]' \
      '--vault[Also query vault server health over SSH]' \
      '--deck[Also query Steam Deck health over SSH]' \
      '--phone[Also query Pixel phone health via phone status]' \
      '--all[Enable --full, --vault, --deck, and --phone]' \
      '(-h --help)'{-h,--help}'[Show help message]'
  '';

  xdg.dataFile."zsh/site-functions/_battery-mode".text = ''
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

  xdg.dataFile."zsh/site-functions/_usb".text = ''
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
      colors = {
        "bg+" = "#313244";
        bg = "#1E1E2E";
        spinner = "#F5E0DC";
        hl = "#F38BA8";
        fg = "#CDD6F4";
        header = "#F38BA8";
        info = "#CBA6F7";
        pointer = "#F5E0DC";
        marker = "#B4BEFE";
        "fg+" = "#CDD6F4";
        prompt = "#CBA6F7";
        "hl+" = "#F38BA8";
        "selected-bg" = "#45475A";
        border = "#6C7086";
        label = "#CDD6F4";
      };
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
        src = catppuccinMocha;
        file = "bat/Catppuccin Mocha.tmTheme";
      };
    };

    btop = {
      enable = true;
      settings = {
        color_theme = "catppuccin_mocha";
        theme_background = false;
      };
    };

    atuin = {
      enable = true;
      enableZshIntegration = true;
      settings = {
        auto_sync = true;
        sync_frequency = "10m";
        sync_address = "https://vault.tail04b7a1.ts.net:8444";
        update_check = false;
        filter_mode_shell_up_key_binding = "session";
        style = "compact";
      };
    };

    yazi = {
      enable = true;
      enableZshIntegration = true;
      shellWrapperName = "y";
      theme = {
        mgr = {
          cwd = {
            fg = "#94E2D5";
          };
          hovered = {
            reversed = true;
            bold = true;
          };
          preview_hovered = {
            underline = true;
          };
          find_keyword = {
            fg = "#F9E2AF";
            bold = true;
            italic = true;
            underline = true;
          };
          find_position = {
            fg = "#F5C2E7";
            bg = "reset";
            bold = true;
            italic = true;
          };
          marker_copied = {
            fg = "#A6E3A1";
            bg = "#A6E3A1";
          };
          marker_cut = {
            fg = "#F38BA8";
            bg = "#F38BA8";
          };
          marker_marked = {
            fg = "#94E2D5";
            bg = "#94E2D5";
          };
          marker_selected = {
            fg = "#F9E2AF";
            bg = "#F9E2AF";
          };
          count_copied = {
            fg = "#1E1E2E";
            bg = "#A6E3A1";
          };
          count_cut = {
            fg = "#1E1E2E";
            bg = "#F38BA8";
          };
          count_selected = {
            fg = "#1E1E2E";
            bg = "#F9E2AF";
          };
          border_symbol = "│";
          border_style = {
            fg = "#7F849C";
          };
        };
        tabs = {
          active = {
            fg = "#1E1E2E";
            bg = "#89B4FA";
            bold = true;
          };
          inactive = {
            fg = "#89B4FA";
            bg = "#313244";
          };
        };
        mode = {
          normal_main = {
            fg = "#1E1E2E";
            bg = "#89B4FA";
            bold = true;
          };
          normal_alt = {
            fg = "#89B4FA";
            bg = "#313244";
          };
          select_main = {
            fg = "#1E1E2E";
            bg = "#A6E3A1";
            bold = true;
          };
          select_alt = {
            fg = "#A6E3A1";
            bg = "#313244";
          };
          unset_main = {
            fg = "#1E1E2E";
            bg = "#F2CDCD";
            bold = true;
          };
          unset_alt = {
            fg = "#F2CDCD";
            bg = "#313244";
          };
        };
        status = {
          overall = {
            fg = "#CDD6F4";
            bg = "#181825";
          };
          progress_label = {
            fg = "#CDD6F4";
            bold = true;
          };
          progress_normal = {
            fg = "#89B4FA";
            bg = "#45475A";
          };
          progress_error = {
            fg = "#F38BA8";
            bg = "#45475A";
          };
          perm_type = {
            fg = "#89B4FA";
          };
          perm_read = {
            fg = "#F9E2AF";
          };
          perm_write = {
            fg = "#F38BA8";
          };
          perm_exec = {
            fg = "#A6E3A1";
          };
          perm_sep = {
            fg = "#7F849C";
          };
        };
        input = {
          border = {
            fg = "#89B4FA";
          };
          title = { };
          value = { };
          selected = {
            reversed = true;
          };
        };
        pick = {
          border = {
            fg = "#89B4FA";
          };
          active = {
            fg = "#F5C2E7";
            bold = true;
          };
          inactive = { };
        };
        confirm = {
          border = {
            fg = "#89B4FA";
          };
          title = {
            fg = "#89B4FA";
          };
          content = { };
          list = { };
          btn_yes = {
            reversed = true;
          };
          btn_no = { };
        };
        cmp = {
          border = {
            fg = "#89B4FA";
          };
        };
        tasks = {
          border = {
            fg = "#89B4FA";
          };
          title = { };
          hovered = {
            fg = "#F5C2E7";
            underline = true;
          };
        };
        which = {
          mask = {
            bg = "#313244";
          };
          cand = {
            fg = "#94E2D5";
          };
          rest = {
            fg = "#9399B2";
          };
          desc = {
            fg = "#F5C2E7";
          };
          separator = "  ";
          separator_style = {
            fg = "#585B70";
          };
        };
        help = {
          on = {
            fg = "#94E2D5";
          };
          run = {
            fg = "#F5C2E7";
          };
          hovered = {
            reversed = true;
            bold = true;
          };
          footer = {
            fg = "#313244";
            bg = "#CDD6F4";
          };
        };
        notify = {
          title_info = {
            fg = "#A6E3A1";
          };
          title_warn = {
            fg = "#F9E2AF";
          };
          title_error = {
            fg = "#F38BA8";
          };
        };
        filetype.rules = [
          {
            mime = "image/*";
            fg = "#94E2D5";
          }
          {
            mime = "{audio,video}/*";
            fg = "#F9E2AF";
          }
          {
            mime = "application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}";
            fg = "#F5C2E7";
          }
          {
            mime = "application/{pdf,doc,rtf}";
            fg = "#A6E3A1";
          }
          {
            url = "*";
            fg = "#CDD6F4";
          }
          {
            url = "*/";
            fg = "#89B4FA";
          }
        ];
      };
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
          if [[ -S "''${XDG_RUNTIME_DIR:-/run/user/$UID}/podman/podman.sock" ]]; then
            export DOCKER_HOST="unix://''${XDG_RUNTIME_DIR:-/run/user/$UID}/podman/podman.sock"
          fi
          [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
          if command -v tmux >/dev/null 2>&1; then
            [[ -z "$TMUX" && -t 0 && -z "$INSIDE_EMACS" && "''${TERM_PROGRAM:-}" != "vscode" ]] && exec tmux new-session -A -s main
          fi
        ''
      ];

      shellAliases = {
        update = "nh os switch ~/nixos";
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

      history = {
        size = 100000;
        save = 100000;
        ignoreSpace = true;
        ignorePatterns = [
          "rm *"
          "pkill *"
          "*PASSWORD*"
          "*TOKEN*"
          "*SECRET*"
        ];
      };
    };
  };
}
