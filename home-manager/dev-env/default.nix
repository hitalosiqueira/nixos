{
  pkgs,
  shellShared,
  gitShared,
  kittyShared,
}:
pkgs.writeShellApplication {
  name = "dev-env-setup";
  runtimeInputs = with pkgs; [
    bash
    bat
    coreutils
    diffutils
    gawk
    git
    gnugrep
    gnused
  ];
  text = ''
    export HSIQ_SHELL_SHARE="${shellShared.shellShare}/share/hsiq-shell"
    export HSIQ_GITCONFIG_SHARED="${gitShared.gitconfigShared}"
    export HSIQ_GITIGNORE_GLOBAL="${gitShared.gitignoreGlobal}"
    export HSIQ_LAZYGIT_CONFIG="${gitShared.lazygitConfig}"
    export HSIQ_KITTY_SYNC="${kittyShared.syncConfig}/bin/kitty-sync-config"
    export HSIQ_FONTS_DIR="${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono"
    exec bash ${./setup.sh} "$@"
  '';
}
