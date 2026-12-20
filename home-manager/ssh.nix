let
  identity = import ../lib/identity.nix;
in
{
  services.ssh-agent.enable = true;

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    settings = {
      "*" = {
        hashKnownHosts = true;
        identitiesOnly = true;
        addKeysToAgent = "4h";
        serverAliveInterval = 60;
        serverAliveCountMax = 3;
      };
      "github github.com" = {
        hostname = "github.com";
        user = "git";
        addKeysToAgent = "no";
        identityFile = [
          "~/.ssh/id_ed25519_sk"
          "~/.ssh/id_ed25519"
        ];
      };
      vault = {
        hostname = "vault";
        user = identity.username;
        addKeysToAgent = "no";
        controlMaster = "auto";
        controlPath = "~/.ssh/cm-%r@%h:%p";
        controlPersist = "10m";
        identityFile = [
          "~/.ssh/id_ed25519_sk"
          "~/.ssh/id_ed25519"
        ];
      };
      steamdeck = {
        hostname = "steamdeck";
        user = "deck";
        addKeysToAgent = "no";
        controlMaster = "auto";
        controlPath = "~/.ssh/cm-%r@%h:%p";
        controlPersist = "10m";
        identityFile = [
          "~/.ssh/id_ed25519_sk"
          "~/.ssh/id_ed25519"
        ];
      };
    };
  };
}
