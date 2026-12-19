{
  config,
  lib,
  inputs,
  ...
}:

let
  cfg = config.plasma;

  desktopKeys = lib.take cfg.workspaces [
    {
      key = "1";
      shifted = "!";
    }
    {
      key = "2";
      shifted = "@";
    }
    {
      key = "3";
      shifted = "#";
    }
    {
      key = "4";
      shifted = "$";
    }
    {
      key = "5";
      shifted = "%";
    }
    {
      key = "6";
      shifted = "^";
    }
    {
      key = "7";
      shifted = "&";
    }
    {
      key = "8";
      shifted = "*";
    }
    {
      key = "9";
      shifted = "(";
    }
    {
      key = "0";
      shifted = ")";
    }
  ];

  desktopShortcuts = lib.listToAttrs (
    lib.concatLists (
      lib.imap1 (i: k: [
        (lib.nameValuePair "Switch to Desktop ${toString i}" "Meta+${k.key}")
        (lib.nameValuePair "Window to Desktop ${toString i}" "Meta+${k.shifted}")
      ]) desktopKeys
    )
  );

  taskManagerUnbinds = lib.listToAttrs (
    map (i: lib.nameValuePair "activate task manager entry ${toString i}" "") (lib.range 1 10)
  );
in
{
  imports = [
    inputs.plasma-manager.homeModules.plasma-manager
  ];

  options.plasma = {
    enable = lib.mkEnableOption "Plasma setup";

    terminal = lib.mkOption {
      type = lib.types.str;
      default = "konsole";
    };

    browser = lib.mkOption {
      type = lib.types.str;
      default = "firefox";
    };

    launcher = lib.mkOption {
      type = lib.types.str;
      default = "krunner";
    };

    workspaces = lib.mkOption {
      type = lib.types.int;
      default = 10;
    };

  };

  config = lib.mkIf cfg.enable {

    programs.plasma = {
      enable = true;

      workspace = {
        lookAndFeel = "org.kde.breezedark.desktop";
      };

      configFile.kdeglobals.KDE = {
        AnimationDurationFactor = 0;
      };

      shortcuts.org_kde_powerdevil = {
        "powerProfile" = "";
      };

      shortcuts.kwin = desktopShortcuts // {
        "Window Close" = "Meta+Q";

        # Focus windows
        "Switch Window Left" = "Meta+H";
        "Switch Window Down" = "Meta+J";
        "Switch Window Up" = "Meta+K";
        "Switch Window Right" = "Meta+L";

        "Overview" = "Meta+Space";

        "Window Quick Tile Left" = "Meta+Shift+H";
        "Window Quick Tile Right" = "Meta+Shift+L";
        "Window Quick Tile Top" = "Meta+Shift+K";
        "Window Quick Tile Down" = "Meta+Shift+J";
        "Window Maximize" = "Meta+Shift+F";

        "Show Desktop" = "";
        "Move Window Left" = "";
        "Move Window Right" = "";
        "Move Window Up" = "";
        "Move Window Down" = "";
      };
      shortcuts.plasmashell = taskManagerUnbinds;
      shortcuts.ksmserver = {
        "Lock Session" = [
          "Meta+Esc"
          "Screensaver"
        ];
      };

      #
      # Launchers
      #
      hotkeys.commands = {
        terminal = {
          name = "Terminal";
          key = "Meta+Return";
          command = cfg.terminal;
        };

        browser = {
          name = "Browser";
          key = "Meta+B";
          command = cfg.browser;
        };

        launcher = {
          name = "Launcher";
          key = "Meta+D";
          command = cfg.launcher;
        };
      };

      configFile.krunnerrc = {
        General = {
          FreeFloating = true;
          historyBehavior = "Disabled";
        };

        Plugins = {
          browserhistoryEnabled = false;
          browsertabsEnabled = false;
          calculatorEnabled = true;
          krunner_appstreamEnabled = true;
          krunner_bookmarksrunnerEnabled = false;
          krunner_katesessionsEnabled = false;
          krunner_konsoleprofilesEnabled = false;
          krunner_locationsrunnerEnabled = false;
          krunner_recentdocumentsEnabled = false;
          krunner_sessionsEnabled = false;
          krunner_shellEnabled = true;
          krunner_systemsettingsEnabled = true;
          krunner_webshortcutsEnabled = false;
          windowsEnabled = true;
        };
      };

      configFile.kwinrc = {
        Windows = {
          BorderlessMaximizedWindows = false;
          Placement = "Maximizing";
        };

        Desktops = {
          Number = cfg.workspaces;
        };

      };
    };
  };
}
