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
    inputs.nix-index-database.homeModules.nix-index
    ./brave.nix
    ./kitty.nix
    ./mpv.nix
    ./shell.nix
    ./git.nix
    ./tmux.nix
    ./plasma.nix
    ./vicinae.nix
    ./ssh.nix
    ./steamdeck.nix
    ./phone.nix
  ];

  home.username = identity.username;
  home.homeDirectory = "/home/${identity.username}";
  home.stateVersion = "26.05";

  home.packages = with pkgs; [
    kdePackages.kate
    spotify
    librepods
    yubioath-flutter
    nixfmt
    shfmt
    ripgrep
    fd
    jq
    duf
    dust
    lazydocker
    xh
    doggo
    mtr
    ffmpeg
    deploy-rs
    google-antigravity-cli # comando: agy
  ];

  programs.home-manager.enable = true;

  programs.nix-index = {
    enable = true;
    enableZshIntegration = true;
  };
  programs.nix-index-database.comma.enable = true;

  programs.nh = {
    enable = true;
    flake = "/home/${identity.username}/nixos";
  };

  myNixvim.enable = true;

  plasma = {
    enable = true;
    terminal = "kitty";
    browser = "brave";
    launcher = "vicinae toggle";
    workspaceRules = [
      {
        description = "kitty on workspace 1";
        windowClass = "kitty";
        workspace = 1;
        autostart = "${pkgs.kitty}/share/applications/kitty.desktop";
      }
      {
        description = "Brave on workspace 2";
        windowClass = "brave-browser";
        workspace = 2;
        autostart = "${pkgs.brave}/share/applications/brave-browser.desktop";
      }
      {
        description = "Kate on workspace 3";
        windowClass = "org.kde.kate";
        workspace = 3;
      }
      {
        description = "Spotify on workspace 0";
        windowClass = "Spotify";
        workspace = 0;
        apply = "initially";
        autostart = "${pkgs.spotify}/share/applications/spotify.desktop";
      }
    ];
  };
}
