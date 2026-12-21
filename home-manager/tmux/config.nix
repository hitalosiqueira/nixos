{ pkgs, lib }:
let
  sessionizerBin = pkgs.writeShellApplication {
    name = "tmux-sessionizer";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      fd
      findutils
      fzf
      gawk
      gnugrep
      gnused
      tmux
    ];
    text = ''
      export TMUX_SESSIONIZER_BIN="$0"
      exec bash ${./sessionizer.sh} "$@"
    '';
  };

  tsBin = pkgs.writeShellApplication {
    name = "ts";
    runtimeInputs = [ sessionizerBin ];
    text = ''
      exec tmux-sessionizer "$@"
    '';
  };

  taBin = pkgs.writeShellApplication {
    name = "ta";
    runtimeInputs = [ sessionizerBin ];
    text = ''
      if [[ "''${1:-}" == "-h" || "''${1:-}" == "--help" ]]; then
        exec tmux-sessionizer --help
      fi
      exec tmux-sessionizer --agy "$@"
    '';
  };

  sessionizer = pkgs.symlinkJoin {
    name = "tmux-sessionizer-bundle";
    paths = [
      sessionizerBin
      tsBin
      taBin
    ];
  };

  pluginSpecs = with pkgs.tmuxPlugins; [
    {
      plugin = yank;
      extraConfig = "";
    }
    {
      plugin = sensible;
      extraConfig = "";
    }
    {
      plugin = vim-tmux-navigator;
      extraConfig = "";
    }
    {
      plugin = catppuccin;
      extraConfig = ''
        set -g @catppuccin_flavour 'mocha'
      '';
    }
    {
      plugin = resurrect;
      extraConfig = ''
        set -g @resurrect-capture-pane-contents 'on'
        set -g @resurrect-strategy-nvim 'session'
      '';
    }
    {
      plugin = continuum;
      extraConfig = ''
        set -g @continuum-restore 'on'
        set -g @continuum-save-interval '15'
      '';
    }
  ];

  commonExtraConfig = ''
    set -as terminal-overrides ",xterm-kitty:RGB,xterm-256color:RGB"
    set -g allow-passthrough on
    set -ga update-environment TERM
    set -ga update-environment TERM_PROGRAM

    setw -g pane-base-index 1
    set -g renumber-windows on

    # Preserve current working directory when creating windows or splits
    bind c new-window -c "#{pane_current_path}"
    bind '"' split-window -v -c "#{pane_current_path}"
    bind % split-window -h -c "#{pane_current_path}"
    bind | split-window -h -c "#{pane_current_path}"
    bind - split-window -v -c "#{pane_current_path}"

    bind -r j resize-pane -D 5
    bind -r k resize-pane -U 5
    bind -r l resize-pane -R 5
    bind -r h resize-pane -L 5

    # Sessionizer & Antigravity (agy) conversation switcher
    bind f display-popup -E -w 85% -h 80% "${sessionizer}/bin/tmux-sessionizer"
    bind a display-popup -E -w 85% -h 80% "${sessionizer}/bin/tmux-sessionizer --agy"
    bind A display-popup -E -w 90% -h 85% "agy agentview"

    # Compact Catppuccin Mocha badge when agy windows (@agy_conv_id) are open
    set -g status-right-length 100
    set -ag status-right " #(${sessionizer}/bin/tmux-sessionizer --status-badge)"

    # don't exit copy mode after dragging with mouse
    unbind -T copy-mode-vi MouseDragEnd1Pane
  '';

  renderPlugin =
    spec:
    lib.concatStringsSep "\n" (
      lib.filter (s: s != "") [
        (lib.trim spec.extraConfig)
        "run-shell ${spec.plugin.rtp}"
      ]
    );

  tmuxBaseConf = pkgs.writeText "tmux-base.conf" ''
    set  -g default-terminal "tmux-256color"
    set  -g base-index      1
    setw -g pane-base-index 1

    set -g status-keys vi
    set -g mode-keys   vi

    set  -g mouse             on
    set  -g focus-events      on
    setw -g clock-mode-style  24
    set  -s escape-time       0
    set  -g history-limit     50000

    ${lib.concatMapStringsSep "\n\n" renderPlugin pluginSpecs}

    ${commonExtraConfig}
  '';

  tmuxConf = pkgs.writeText "tmux.conf" ''
    source-file ${tmuxBaseConf}
    bind r source-file ${tmuxBaseConf} \; display-message "tmux config reloaded"
  '';

  wrappedTmux = pkgs.writeShellApplication {
    name = "tmux";
    runtimeInputs = [ pkgs.tmux ];
    text = ''
      has_config=0
      for arg in "$@"; do
        case "$arg" in
          -f | -f*)
            has_config=1
            break
            ;;
          --)
            break
            ;;
        esac
      done

      if [[ "$has_config" -eq 1 ]]; then
        exec ${pkgs.tmux}/bin/tmux "$@"
      else
        exec ${pkgs.tmux}/bin/tmux -f ${tmuxConf} "$@"
      fi
    '';
  };
in
{
  inherit sessionizer tmuxConf;

  hmConfig = {
    enable = true;
    baseIndex = 1;
    escapeTime = 0;
    focusEvents = true;
    keyMode = "vi";
    clock24 = true;
    mouse = true;
    historyLimit = 50000;
    terminal = "tmux-256color";
    plugins = map (
      spec:
      if spec.extraConfig == "" then
        spec.plugin
      else
        {
          inherit (spec) plugin extraConfig;
        }
    ) pluginSpecs;
    extraConfig = ''
      ${commonExtraConfig}
      bind r source-file ~/.config/tmux/tmux.conf \; display-message "tmux config reloaded"
    '';
  };

  package = pkgs.symlinkJoin {
    name = "hsiq-tmux";
    paths = [
      wrappedTmux
      sessionizer
    ];
  };
}
