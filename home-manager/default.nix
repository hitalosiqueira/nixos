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
    inputs.self.homeModules.tmux
    inputs.self.homeModules.kitty
    inputs.self.homeModules.shell
    inputs.self.homeModules.git
    inputs.nix-index-database.homeModules.nix-index
    ./antigravity.nix
    ./brave.nix
    ./mpv.nix
    ./plasma.nix
    ./vicinae.nix
    ./ssh.nix
    ./steamdeck.nix
    ./phone.nix
    ./tablet.nix
    ./iptv.nix
    ./media.nix
    ./projector.nix
    ./kdeconnect.nix
    ./obsidian.nix
    ./electronics.nix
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
  myTmux.enable = true;
  myKitty.enable = true;
  myShell = {
    enable = true;
    atuinSyncAddress = "https://vault.tail04b7a1.ts.net:8444";
    enablePersonalAliases = true;
    enablePodmanSocket = true;
  };
  myGit = {
    enable = true;
    enablePersonalIdentity = true;
  };
  electronics.enable = true;

  kdeconnect = {
    enable = true;
    deviceName = "hsiq";
    tailscalePeers = [
      "pixel-9-pro-xl"
      "tab-s7-de-hitalo"
      "steamdeck"
    ];
  };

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
        windowClass = "^(brave-browser|com\\.brave\\.Browser)$";
        matchType = "regex";
        workspace = 2;
        autostart = "${pkgs.brave}/share/applications/brave-browser.desktop";
      }
      {
        description = "Kate on workspace 3";
        windowClass = "^(org\\.kde\\.kate|kate)$";
        matchType = "regex";
        workspace = 3;
      }
      {
        description = "Obsidian on workspace 4";
        windowClass = "^(obsidian|md\\.obsidian\\.Obsidian)$";
        matchType = "regex";
        workspace = 4;
      }
      {
        description = "Spotify on workspace 0";
        windowClass = "^[Ss]potify$";
        matchType = "regex";
        workspace = 0;
        apply = "initially";
        autostart = "${pkgs.spotify}/share/applications/spotify.desktop";
      }
    ];
  };
}
