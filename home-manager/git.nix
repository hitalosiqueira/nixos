let
  identity = import ../lib/identity.nix;
in
{
  programs = {
    git = {
      enable = true;
      ignores = [
        "*~"
        "*.swp"
        "*.swo"
        ".DS_Store"
        ".direnv/"
        ".envrc.local"
        "result"
        "result-*"
      ];
      signing = {
        format = "ssh";
        key = "~/.ssh/id_ed25519_sk.pub";
        signByDefault = true;
        allowedSigners = builtins.concatStringsSep "\n" (
          map (k: "${identity.email} ${k}") identity.sshKeys
        );
      };
      settings = {
        user = {
          name = identity.fullName;
          inherit (identity) email;
        };
        alias = {
          br = "branch";
          ci = "commit";
          co = "checkout";
          di = "diff";
          st = "status";
        };
        init.defaultBranch = "main";
        branch.sort = "-committerdate";
        commit.verbose = true;
        diff.algorithm = "histogram";
        fetch.prune = true;
        pull.rebase = true;
        push.autoSetupRemote = true;
        merge.conflictStyle = "zdiff3";
        rerere.enabled = true;
      };
    };

    delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        navigate = true;
        side-by-side = true;
        syntax-theme = "Catppuccin Mocha";
      };
    };

    gh = {
      enable = true;
      gitCredentialHelper.enable = false;
      settings = {
        git_protocol = "ssh";
        prompt = "enabled";
      };
    };

    lazygit = {
      enable = true;
      settings = {
        gui = {
          nerdFontsVersion = "3";
          theme = {
            activeBorderColor = [
              "#89b4fa"
              "bold"
            ];
            inactiveBorderColor = [ "#a6adc8" ];
            optionsTextColor = [ "#89b4fa" ];
            selectedLineBgColor = [ "#313244" ];
            cherryPickedCommitBgColor = [ "#45475a" ];
            cherryPickedCommitFgColor = [ "#89b4fa" ];
            unstagedChangesColor = [ "#f38ba8" ];
            defaultFgColor = [ "#cdd6f4" ];
            searchingActiveBorderColor = [ "#f9e2af" ];
          };
          authorColors."*" = "#b4befe";
        };
        git.pagers = [
          {
            colorArg = "always";
            pager = "delta --dark --paging=never";
          }
        ];
      };
    };
  };
}
