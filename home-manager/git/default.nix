{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.myGit;
  identity = import ../../lib/identity.nix;
  gitShared = import ./config.nix { inherit pkgs lib; };
in
{
  options.myGit = {
    enable = lib.mkEnableOption "portable Git UX (delta, lazygit, zdiff3, histogram, aliases)";

    enablePersonalIdentity = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Configure personal name/email from lib/identity.nix and YubiKey SSH commit signing.";
    };

    enableGh = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable GitHub CLI (gh) with SSH protocol.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs = {
      git = {
        enable = true;
        ignores = gitShared.sharedIgnores;
        signing = lib.mkIf cfg.enablePersonalIdentity {
          format = "ssh";
          key = "~/.ssh/id_ed25519_sk.pub";
          signByDefault = true;
          allowedSigners = builtins.concatStringsSep "\n" (
            map (k: "${identity.email} ${k}") identity.sshKeys
          );
        };
        settings =
          gitShared.sharedGitSettings
          // lib.optionalAttrs cfg.enablePersonalIdentity {
            user = {
              name = identity.fullName;
              inherit (identity) email;
            };
          };
      };

      delta = {
        enable = true;
        enableGitIntegration = true;
        options = gitShared.deltaOptions;
      };

      gh = lib.mkIf cfg.enableGh {
        enable = true;
        gitCredentialHelper.enable = false;
        settings = {
          git_protocol = "ssh";
          prompt = "enabled";
        };
      };

      lazygit = {
        enable = true;
        settings = gitShared.lazygitSettings;
      };
    };
  };
}
