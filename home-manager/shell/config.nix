{
  pkgs,
  lib,
  excludePackages ? [ ],
}:
let
  tomlFormat = pkgs.formats.toml { };

  catppuccinMocha = pkgs.catppuccin.override {
    variant = "mocha";
    themeList = [
      "bat"
      "btop"
    ];
  };

  fzfColors = {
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

  fzfColorArg = lib.concatStringsSep "," (lib.mapAttrsToList (k: v: "${k}:${v}") fzfColors);

  yaziTheme = {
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

  atuinBaseSettings = {
    update_check = false;
    filter_mode_shell_up_key_binding = "session";
    style = "compact";
  };

  atuinLocalConfig = tomlFormat.generate "atuin-local-config.toml" (
    atuinBaseSettings
    // {
      auto_sync = false;
    }
  );

  yaziThemeFile = tomlFormat.generate "yazi-theme.toml" yaziTheme;

  btopSettings = {
    color_theme = "catppuccin_mocha";
    theme_background = false;
  };

  btopConfigFile = pkgs.writeText "btop.conf" ''
    color_theme = "catppuccin_mocha"
    theme_background = False
  '';

  batConfigFile = pkgs.writeText "bat-config" ''
    --theme='Catppuccin Mocha'
  '';

  zshHistory = {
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

  tmuxAutoAttachSnippet = ''
    if command -v tmux >/dev/null 2>&1; then
      if [[ -z "''${TMUX:-}" && -t 0 && -z "''${NO_TMUX:-}" && -z "''${INSIDE_EMACS:-}" \
         && "''${TERM:-}" != "dumb" \
         && "''${TERM_PROGRAM:-}" != "vscode" \
         && "''${TERMINAL_EMULATOR:-}" != "JetBrains-JediTerm" ]]; then
        exec tmux new-session -A -s main
      fi
    fi
  '';

  p10kFile = ../p10k.zsh;

  portableCliPackages = with pkgs; [
    atuin
    bat
    btop
    delta
    direnv
    doggo
    duf
    dust
    eza
    fd
    fzf
    jq
    lazydocker
    lazygit
    mtr
    ripgrep
    xh
    yazi
    zoxide
  ];

  initZsh = pkgs.writeText "hsiq-shell-init.zsh" ''
    # Managed by hsiq/nixos portable shell (sourced via ~/.zshrc hook)
    export XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$HOME/.config}"
    export EDITOR="nvim"
    export VISUAL="nvim"

    # History (matches Home Manager zsh history settings)
    export HISTFILE="''${HISTFILE:-$HOME/.zsh_history}"
    export HISTSIZE=${toString zshHistory.size}
    export SAVEHIST=${toString zshHistory.save}
    setopt HIST_IGNORE_SPACE HIST_IGNORE_DUPS SHARE_HISTORY EXTENDED_HISTORY
    export HISTORY_IGNORE='(${lib.concatStringsSep "|" zshHistory.ignorePatterns})'

    # Catppuccin Mocha fzf styling (Atuin owns Ctrl-R)
    export FZF_DEFAULT_OPTS="''${FZF_DEFAULT_OPTS:+$FZF_DEFAULT_OPTS }--color=${fzfColorArg}"
    export FZF_CTRL_R_COMMAND=""

    # Powerlevel10k prompt
    if [[ -r "${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme" ]]; then
      source "${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme"
    fi
    if [[ -r "$HOME/.p10k.zsh.local" ]]; then
      source "$HOME/.p10k.zsh.local"
    else
      source "${p10kFile}"
    fi

    # Zsh autosuggestions
    if [[ -r "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]; then
      source "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
    fi

    # Modern CLI integrations
    if command -v direnv >/dev/null 2>&1; then
      eval "$(direnv hook zsh)"
    fi
    if command -v zoxide >/dev/null 2>&1; then
      eval "$(zoxide init zsh)"
    fi
    if command -v fzf >/dev/null 2>&1; then
      eval "$(fzf --zsh)"
    fi
    if command -v atuin >/dev/null 2>&1; then
      eval "$(atuin init zsh)"
    fi

    # eza aliases (matches Home Manager programs.eza)
    if command -v eza >/dev/null 2>&1; then
      alias ls='eza --git --icons=auto'
      alias ll='eza -l --git --icons=auto'
      alias la='eza -a --git --icons=auto'
      alias lla='eza -la --git --icons=auto'
      alias lt='eza --tree --git --icons=auto'
    fi

    # Yazi cwd-changing wrapper (`y`)
    if command -v yazi >/dev/null 2>&1; then
      function y() {
        local tmp cwd
        tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
        yazi "$@" --cwd-file="$tmp"
        if cwd="$(command cat -- "$tmp")" && [[ -n "$cwd" && "$cwd" != "$PWD" ]]; then
          builtin cd -- "$cwd"
        fi
        rm -f -- "$tmp"
      }
    fi

    # Zsh syntax highlighting (must be sourced after widgets/integrations)
    if [[ -r "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]; then
      source "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
    fi

    # Machine-local overrides (work PATHs, proxies, TMUX_SESSIONIZER_DIRS, NO_TMUX=1, etc.)
    if [[ -r "$HOME/.zshrc.local" ]]; then
      source "$HOME/.zshrc.local"
    fi

    ${tmuxAutoAttachSnippet}
  '';

  shellShare = pkgs.runCommand "hsiq-shell-share" { } ''
    mkdir -p "$out/share/hsiq-shell/bat/themes" "$out/share/hsiq-shell/btop/themes" "$out/share/hsiq-shell/yazi" "$out/share/hsiq-shell/atuin"
    cp ${initZsh} "$out/share/hsiq-shell/init.zsh"
    cp ${p10kFile} "$out/share/hsiq-shell/p10k.zsh"
    cp ${batConfigFile} "$out/share/hsiq-shell/bat/config"
    cp "${catppuccinMocha}/bat/Catppuccin Mocha.tmTheme" "$out/share/hsiq-shell/bat/themes/Catppuccin Mocha.tmTheme"
    cp ${btopConfigFile} "$out/share/hsiq-shell/btop/btop.conf"
    cp "${catppuccinMocha}/btop/catppuccin_mocha.theme" "$out/share/hsiq-shell/btop/themes/catppuccin_mocha.theme"
    cp ${yaziThemeFile} "$out/share/hsiq-shell/yazi/theme.toml"
    cp ${atuinLocalConfig} "$out/share/hsiq-shell/atuin/config.toml"
  '';
in
{
  inherit
    atuinBaseSettings
    atuinLocalConfig
    batConfigFile
    btopConfigFile
    btopSettings
    catppuccinMocha
    fzfColors
    initZsh
    p10kFile
    portableCliPackages
    shellShare
    tmuxAutoAttachSnippet
    yaziTheme
    yaziThemeFile
    zshHistory
    ;

  package = pkgs.buildEnv {
    name = "hsiq-shell";
    paths = (lib.subtractLists excludePackages portableCliPackages) ++ [ shellShare ];
  };
}
