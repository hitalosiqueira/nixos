{
  programs.kitty = {
    enable = true;
    themeFile = "Catppuccin-Mocha";
    font = {
      name = "JetBrainsMono Nerd Font";
      size = 14;
    };
    settings = {
      enable_audio_bell = false;
      window_padding_width = 6;
      scrollback_lines = 10000;
      confirm_os_window_close = 0;
      background_opacity = 0.8;
      shell_integration = "enabled";
    };
  };
}
