{
  inputs,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
in
{
  imports = [
    inputs.self.homeModules.nixvim
    ./kitty.nix
    ./shell.nix
    ./git.nix
    ./tmux.nix
    ./plasma.nix
    ./ssh.nix
  ];

  home.username = identity.username;
  home.homeDirectory = "/home/${identity.username}";
  home.stateVersion = "26.05";

  home.packages = with pkgs; [
    kdePackages.kate
    spotify
    librepods
    yubioath-flutter
    brave
    inter
    nixfmt
    ripgrep
    fd
    jq
    btop
    deploy-rs
    google-antigravity-cli # comando: agy
  ];

  programs.home-manager.enable = true;

  programs.nh = {
    enable = true;
    flake = "/home/${identity.username}/nixos";
  };

  myNixvim.enable = true;

  plasma = {
    enable = true;
    terminal = "kitty";
    browser = "brave";
  };
}
