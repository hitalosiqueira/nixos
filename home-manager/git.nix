let
  identity = import ../lib/identity.nix;
in
{
  programs = {
    git = {
      enable = true;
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
        commit.verbose = true;
        pull.rebase = true;
        merge.conflictStyle = "zdiff3";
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
  };
}
