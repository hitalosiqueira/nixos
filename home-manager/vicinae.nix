{
  programs.vicinae = {
    enable = true;
    mutableSettings = true;
    enableFirefoxIntegration = false;
    enableLibrewolfIntegration = false;

    systemd = {
      enable = true;
      autoStart = true;
      target = "graphical-session.target";
    };

    themes.catppuccin-mocha = {
      meta = {
        version = 1;
        name = "Catppuccin Mocha";
        description = "Catppuccin Mocha palette for Vicinae";
        variant = "dark";
        inherits = "vicinae-dark";
      };

      colors = {
        core = {
          background = "#1E1E2E";
          foreground = "#CDD6F4";
          secondary_background = "#181825";
          border = "#313244";
          accent = "#89B4FA";
        };
        accents = {
          blue = "#89B4FA";
          green = "#A6E3A1";
          magenta = "#F5C2E7";
          orange = "#FAB387";
          purple = "#CBA6F7";
          red = "#F38BA8";
          yellow = "#F9E2AF";
          cyan = "#94E2D5";
        };
      };
    };

    settings = {
      keybinding = "vim";
      close_on_focus_loss = true;
      pop_to_root_on_close = true;
      favicon_service = "none";
      input_server.enabled = false;
      tray.enabled = false;
      updates.show_notice = false;
      telemetry.system_info = false;

      font.normal = {
        family = "Inter";
        size = 11;
      };

      theme = {
        dark = {
          name = "catppuccin-mocha";
          icon_theme = "breeze-dark";
        };
        light = {
          name = "catppuccin-mocha";
          icon_theme = "breeze-dark";
        };
      };

      launcher_window = {
        opacity = 0.92;
        layer_shell = {
          enabled = true;
          keyboard_interactivity = "on_demand";
        };
      };
    };
  };
}
