let
  identity = import ../lib/identity.nix;
in
{
  programs.git = {
    enable = true;
    settings = {
      user.name = identity.fullName;
      user.email = identity.email;
      alias = {
        br = "branch";
        ci = "commit";
        co = "checkout";
        di = "diff";
        st = "status";
      };
      extraConfig = {
        init = {
          defaultBranch = "main";
        };
        commit.verbose = true;
        pull.rebase = true;
        merge = {
          conflictStyle = "zdiff3";
        };
      };
    };
  };
}
