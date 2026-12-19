{ pkgs, ... }:
{
  home.file.".p10k.zsh".source = ./p10k.zsh;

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

    bat.enable = true;

    atuin = {
      enable = true;
      enableZshIntegration = true;
      settings = {
        auto_sync = false;
        update_check = false;
        filter_mode_shell_up_key_binding = "session";
        style = "compact";
      };
    };

    yazi = {
      enable = true;
      enableZshIntegration = true;
      shellWrapperName = "y";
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

      initContent = ''
        [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
        if command -v tmux >/dev/null 2>&1; then
          [[ -z "$TMUX" && -t 0 && -z "$INSIDE_EMACS" && "''${TERM_PROGRAM:-}" != "vscode" ]] && exec tmux new-session -A -s main
        fi
      '';

      shellAliases = {
        update = "nh os switch ~/nixos";
        deploy-vault = "deploy ~/nixos#vault";
        ngo = "nix develop ~/nixos#go";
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
