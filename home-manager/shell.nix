{ pkgs, ... }:
{
  programs.zsh = {
    enable = true;
    autosuggestion.enable = true;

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
        [ -z "$TMUX" ] && exec tmux new-session -A -s main
      fi
    '';

    shellAliases = {
      update = "nixos-rebuild switch --sudo --flake ~/nixos#hsiq";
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
}
