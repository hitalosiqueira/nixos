{ pkgs, lib }:
let
  yamlFormat = pkgs.formats.yaml { };

  sharedIgnores = [
    "*~"
    "*.swp"
    "*.swo"
    ".DS_Store"
    ".direnv/"
    ".envrc.local"
    "result"
    "result-*"
  ];

  sharedGitSettings = {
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

  deltaOptions = {
    navigate = true;
    side-by-side = true;
    syntax-theme = "Catppuccin Mocha";
  };

  lazygitSettings = {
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

  gitignoreGlobal = pkgs.writeText "hsiq-gitignore" (lib.concatStringsSep "\n" sharedIgnores + "\n");

  # Identity-free portable Git UX (never sets user.name/email or signing keys)
  gitconfigShared = pkgs.writeText "hsiq-gitconfig" (
    lib.generators.toGitINI (
      sharedGitSettings
      // {
        core = {
          pager = "delta";
          excludesFile = "~/.config/hsiq-dev/gitignore";
        };
        interactive.diffFilter = "delta --color-only";
        delta = deltaOptions;
      }
    )
  );

  lazygitConfig = yamlFormat.generate "lazygit-config.yml" lazygitSettings;
in
{
  inherit
    deltaOptions
    gitconfigShared
    gitignoreGlobal
    lazygitConfig
    lazygitSettings
    sharedGitSettings
    sharedIgnores
    ;
}
