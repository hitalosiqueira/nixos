{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.myTmux;
  tmuxShared = import ./config.nix { inherit pkgs lib; };
in
{
  options.myTmux = {
    enable = lib.mkEnableOption "portable Tmux configuration with agy-integrated sessionizer";
  };

  config = lib.mkIf cfg.enable {
    programs.tmux = tmuxShared.hmConfig;

    home.packages = [ tmuxShared.sessionizer ];

    xdg.dataFile."zsh/site-functions/_tmux-sessionizer".text = ''
      #compdef tmux-sessionizer ts ta

      _arguments \
        '--projects[Start in project directories mode]' \
        '--agy[Start in agy conversations mode]' \
        '--list-projects[Print tab-delimited project entries]' \
        '--list-agy[Print tab-delimited agy conversation entries]' \
        '(-h --help)'{-h,--help}'[Show help message]' \
        '1:project directory:_directories'
    '';
  };
}
