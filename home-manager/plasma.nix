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

  workspaceToDesktopIndex = ws: if ws == 0 then 10 else ws;

  autostartEntries = lib.filter (entry: entry != null) (
    map (rule: rule.autostart) cfg.workspaceRules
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
      default = "brave";
    };

    launcher = lib.mkOption {
      type = lib.types.str;
      default = "krunner";
    };

    workspaces = lib.mkOption {
      type = lib.types.int;
      default = 10;
    };

    workspaceRules = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            description = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Human-readable description for the KWin window rule.";
            };
            windowClass = lib.mkOption {
              type = lib.types.str;
              description = "Window class (WM_CLASS / Wayland app_id) to match.";
            };
            workspace = lib.mkOption {
              type = lib.types.ints.between 0 9;
              description = "Target workspace number (1-9, or 0 for Desktop 10 / Meta+0).";
            };
            apply = lib.mkOption {
              type = lib.types.enum [
                "initially"
                "force"
                "remember"
                "do-not-affect"
              ];
              default = "initially";
              description = "How KWin applies the virtual desktop rule.";
            };
            autostart = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Optional path to a .desktop file to launch at login via xdg.autostart.";
            };
          };
        }
      );
      default = [ ];
      description = "KWin window rules assigning applications to virtual desktops.";
    };

  };

  config = lib.mkIf cfg.enable {
    assertions = map (rule: {
      assertion = workspaceToDesktopIndex rule.workspace <= cfg.workspaces;
      message = "plasma.workspaceRules: workspace ${toString rule.workspace} (Desktop ${toString (workspaceToDesktopIndex rule.workspace)}) exceeds plasma.workspaces (${toString cfg.workspaces}).";
    }) cfg.workspaceRules;

    xdg.autostart = lib.mkIf (autostartEntries != [ ]) {
      enable = true;
      entries = autostartEntries;
    };

    programs.plasma = {
      enable = true;

      session.sessionRestore.restoreOpenApplicationsOnLogin = "startWithEmptySession";

      kscreenlocker = {
        autoLock = true;
        lockOnResume = true;
        timeout = 5;
        passwordRequired = true;
        passwordRequiredDelay = 0;
      };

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
        "Window Fullscreen" = "Meta+F";

        "Switch One Desktop to the Left" = "Meta+Ctrl+H";
        "Switch One Desktop to the Right" = "Meta+Ctrl+L";
        "Window One Desktop to the Left" = "Meta+Ctrl+Shift+H";
        "Window One Desktop to the Right" = "Meta+Ctrl+Shift+L";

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

      kwin.virtualDesktops = {
        names = map (k: k.key) desktopKeys;
        rows = 1;
      };

      window-rules = map (rule: {
        description =
          if rule.description != null then
            rule.description
          else
            "${rule.windowClass} on workspace ${toString rule.workspace}";
        match = {
          window-class = {
            value = rule.windowClass;
            type = "exact";
            match-whole = false;
          };
          window-types = [ "normal" ];
        };
        apply = {
          desktops = {
            value = "Desktop_${toString (workspaceToDesktopIndex rule.workspace)}";
            inherit (rule) apply;
          };
        };
      }) cfg.workspaceRules;

      configFile.kwinrc = {
        Windows = {
          BorderlessMaximizedWindows = false;
          Placement = "Maximizing";
        };
      };
    };
  };
}
