{
  config,
  lib,
  pkgs,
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

  iconTasksWidget = {
    iconTasks = {
      launchers = [ ];
      behavior.showTasks = {
        onlyInCurrentScreen = true;
        onlyInCurrentDesktop = true;
      };
    };
  };

  mkPanel = screenIdx: {
    location = "bottom";
    screen = screenIdx;
    widgets =
      if screenIdx == 0 then
        [
          "local.workspace.indicator"
          iconTasksWidget
          "org.kde.plasma.marginsseparator"
          "org.kde.plasma.systemtray"
          "org.kde.plasma.digitalclock"
          "org.kde.plasma.showdesktop"
        ]
      else
        [
          iconTasksWidget
          "org.kde.plasma.marginsseparator"
          "org.kde.plasma.digitalclock"
        ];
  };

  wallpaperPaths = [
    "${pkgs.kdePackages.plasma-workspace-wallpapers}/share/wallpapers"
    "${pkgs.cosmic-wallpapers}/share/backgrounds"
    "${pkgs.pop-wallpapers}/share/backgrounds"
    "${pkgs.gnome-backgrounds}/share/backgrounds"
    "${config.home.homeDirectory}/Pictures/wallpapers"
  ]
  ++ cfg.wallpapers.extraPaths;

  displays = pkgs.writeShellApplication {
    name = "displays";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      kdePackages.libkscreen
    ];
    text = ''
      cmd="''${1:-status}"
      pos="''${2:-below}"

      usage() {
        cat <<'EOF'
      Usage: displays [status | extend [below|above|left|right] | external | laptop]

      Quick multi-monitor helper backed by kscreen-doctor (persists per-desk via KWin).

      Commands:
        status                      Show connected outputs, mode, scale, and position
        extend [below|above|left|right]
                                    Enable external monitor(s) as primary + laptop panel (default: below)
        external                    Enable external monitor(s) only (disable internal laptop panel)
        laptop                      Enable internal laptop panel only (disable external monitors)
      EOF
      }

      case "$cmd" in
        -h|--help|help)
          usage
          exit 0
          ;;
      esac

      json="$(kscreen-doctor -j)"

      case "$cmd" in
        status)
          printf '%-10s %-9s %-8s %-18s %-6s %s\n' "OUTPUT" "STATE" "PRIMARY" "MODE" "SCALE" "POSITION"
          printf '%s\n' "$json" | jq -r '
            .outputs[]
            | select(.connected)
            | (.currentModeId as $cid | (.modes[] | select(.id == $cid) | .name) // "unknown") as $mode
            | [
                .name,
                (if .enabled then "enabled" else "disabled" end),
                (if .priority == 1 and .enabled then "yes" else "no" end),
                $mode,
                (.scale | tostring),
                "\(.pos.x),\(.pos.y)"
              ]
            | @tsv
          ' | while IFS=$'\t' read -r name state primary mode scale position; do
            printf '%-10s %-9s %-8s %-18s %-6s %s\n' "$name" "$state" "$primary" "$mode" "$scale" "$position"
          done
          ;;
        external)
          mapfile -t args < <(printf '%s\n' "$json" | jq -r '
            def best_mode: (.modes | sort_by(.size.width * .size.height, .refreshRate) | last);
            def logical_w($m; $s): ((($m.size.width / ($s // 1)) + 0.5) | floor);

            ([.outputs[] | select(.connected and (.name | test("^eDP") | not))] | sort_by(.name)) as $exts
            | ([.outputs[] | select(.connected and (.name | test("^eDP")))]) as $ints
            | if ($exts | length) == 0 then
                error("No external monitor connected")
              else
                (
                  reduce range(0; $exts | length) as $i (
                    { x: 0, cmds: [] };
                    ($exts[$i]) as $o
                    | ($o | best_mode) as $m
                    | .cmds += [
                        "output.\($o.name).enable",
                        "output.\($o.name).mode.\($m.id)",
                        "output.\($o.name).position.\(.x),0",
                        "output.\($o.name).priority.\($i + 1)"
                      ]
                    | .x += logical_w($m; $o.scale)
                  ) | .cmds[]
                ),
                ($ints[] | "output.\(.name).disable")
              end
          ')
          kscreen-doctor "''${args[@]}"
          ;;
        laptop)
          mapfile -t args < <(printf '%s\n' "$json" | jq -r '
            def best_mode: (.modes | sort_by(.size.width * .size.height, .refreshRate) | last);

            ([.outputs[] | select(.connected and (.name | test("^eDP")))]) as $ints
            | ([.outputs[] | select(.connected and (.name | test("^eDP") | not))]) as $exts
            | if ($ints | length) == 0 then
                error("No internal eDP panel found")
              else
                (
                  $ints[0] as $o
                  | ($o | best_mode) as $m
                  | "output.\($o.name).enable",
                    "output.\($o.name).mode.\($m.id)",
                    "output.\($o.name).position.0,0",
                    "output.\($o.name).priority.1"
                ),
                ($exts[] | "output.\(.name).disable")
              end
          ')
          kscreen-doctor "''${args[@]}"
          ;;
        extend)
          case "$pos" in
            below|above|left|right) ;;
            *)
              echo "Invalid position: $pos (expected: below, above, left, or right)" >&2
              exit 1
              ;;
          esac
          mapfile -t args < <(printf '%s\n' "$json" | jq -r --arg pos "$pos" '
            def best_mode: (.modes | sort_by(.size.width * .size.height, .refreshRate) | last);
            def logical_w($m; $s): ((($m.size.width / ($s // 1)) + 0.5) | floor);
            def logical_h($m; $s): ((($m.size.height / ($s // 1)) + 0.5) | floor);

            ([.outputs[] | select(.connected and (.name | test("^eDP") | not))] | sort_by(.name)) as $exts
            | ([.outputs[] | select(.connected and (.name | test("^eDP")))]) as $ints
            | if ($exts | length) == 0 or ($ints | length) == 0 then
                error("extend requires both an internal panel and at least one external monitor")
              else
                ($ints[0]) as $int
                | ($int | best_mode) as $im
                | logical_w($im; $int.scale) as $iw
                | logical_h($im; $int.scale) as $ih
                | ($exts[0] | best_mode) as $em0
                | logical_w($em0; $exts[0].scale) as $ew0
                | logical_h($em0; $exts[0].scale) as $eh0
                | (if $pos == "left" then $iw else 0 end) as $ext_start_x
                | (if $pos == "above" then $ih else 0 end) as $ext_start_y
                | (
                    reduce range(0; $exts | length) as $i (
                      { x: $ext_start_x, cmds: [] };
                      ($exts[$i]) as $o
                      | ($o | best_mode) as $m
                      | .cmds += [
                          "output.\($o.name).enable",
                          "output.\($o.name).mode.\($m.id)",
                          "output.\($o.name).position.\(.x),\($ext_start_y)",
                          "output.\($o.name).priority.\($i + 1)"
                        ]
                      | .x += logical_w($m; $o.scale)
                    )
                  ) as $ext_layout
                | (
                    if $pos == "below" then
                      { x: ([0, (($ew0 - $iw) / 2 | floor)] | max), y: $eh0 }
                    elif $pos == "above" then
                      { x: ([0, (($ew0 - $iw) / 2 | floor)] | max), y: 0 }
                    elif $pos == "left" then
                      { x: 0, y: 0 }
                    else
                      { x: $ext_layout.x, y: 0 }
                    end
                  ) as $int_pos
                | $ext_layout.cmds[],
                  "output.\($int.name).enable",
                  "output.\($int.name).mode.\($im.id)",
                  "output.\($int.name).position.\($int_pos.x),\($int_pos.y)",
                  "output.\($int.name).priority.\(($exts | length) + 1)"
              end
          ')
          kscreen-doctor "''${args[@]}"
          ;;
        *)
          echo "Unknown command: $cmd" >&2
          usage >&2
          exit 1
          ;;
      esac
    '';
  };

  workspaceIndicatorPlasmoid =
    let
      metadata = pkgs.writeText "metadata.json" (
        builtins.toJSON {
          KPackageStructure = "Plasma/Applet";
          KPlugin = {
            Id = "local.workspace.indicator";
            Name = "Current Workspace Number";
            Description = "Minimal indicator displaying only the current virtual desktop number.";
            Category = "Windows and Tasks";
            EnabledByDefault = true;
            FormFactors = [ "desktop" ];
            Icon = "org.kde.plasma.pager";
            Version = "1.0";
            License = "MIT";
          };
          "X-Plasma-API-Minimum-Version" = "6.0";
        }
      );
      mainQml = pkgs.writeText "main.qml" ''
        import QtQuick
        import QtQuick.Layouts
        import org.kde.kirigami as Kirigami
        import org.kde.plasma.components as PlasmaComponents
        import org.kde.plasma.plasmoid
        import org.kde.taskmanager 0.1 as TaskManager

        PlasmoidItem {
            id: root

            preferredRepresentation: fullRepresentation

            TaskManager.VirtualDesktopInfo {
                id: virtualDesktopInfo
            }

            readonly property int currentIndex: virtualDesktopInfo.desktopIds.indexOf(virtualDesktopInfo.currentDesktop)
            readonly property string currentLabel: {
                if (currentIndex >= 0 && currentIndex < virtualDesktopInfo.desktopNames.length) {
                    return virtualDesktopInfo.desktopNames[currentIndex];
                }
                return currentIndex >= 0 ? String(currentIndex + 1) : "1";
            }

            fullRepresentation: Item {
                implicitWidth: Math.max(badge.width + Kirigami.Units.smallSpacing * 2, Kirigami.Units.gridUnit * 2)
                implicitHeight: Kirigami.Units.gridUnit * 1.6
                Layout.minimumWidth: implicitWidth
                Layout.preferredWidth: implicitWidth
                Layout.fillHeight: true

                Rectangle {
                    id: badge
                    anchors.centerIn: parent
                    width: Math.max(label.implicitWidth + Kirigami.Units.smallSpacing * 4, Kirigami.Units.gridUnit * 1.6)
                    height: Math.max(Kirigami.Units.gridUnit * 1.4, label.implicitHeight + Kirigami.Units.smallSpacing * 2)
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.alpha(Kirigami.Theme.highlightColor, 0.25)
                    border.width: 1
                    border.color: Qt.alpha(Kirigami.Theme.highlightColor, 0.65)

                    PlasmaComponents.Label {
                        id: label
                        anchors.centerIn: parent
                        text: root.currentLabel
                        font.bold: true
                        color: Kirigami.Theme.textColor
                    }
                }

                WheelHandler {
                    onWheel: function(event) {
                        const count = virtualDesktopInfo.desktopIds.length;
                        if (count <= 1 || root.currentIndex < 0) {
                            return;
                        }
                        const delta = event.angleDelta.y < 0 ? 1 : -1;
                        const next = (root.currentIndex + delta + count) % count;
                        virtualDesktopInfo.requestActivate(virtualDesktopInfo.desktopIds[next]);
                    }
                }
            }
        }
      '';
    in
    pkgs.runCommand "plasma-workspace-indicator" { } ''
      pkg="$out/share/plasma/plasmoids/local.workspace.indicator"
      install -D -m 644 ${metadata} "$pkg/metadata.json"
      install -D -m 644 ${mainQml} "$pkg/contents/ui/main.qml"
    '';

  stickyLaptopScreenScript =
    let
      metadata = pkgs.writeText "metadata.json" (
        builtins.toJSON {
          KPlugin = {
            Id = "sticky-laptop-screen";
            Name = "Static Laptop Screen";
            Description = "Keep eDP-* static across workspace switches when an external monitor is connected, backed by Space ${toString cfg.staticLaptopScreen.defaultWorkspace}.";
            Version = "1.0";
            License = "MIT";
          };
          "X-Plasma-API" = "javascript";
          "X-Plasma-MainScript" = "code/main.js";
          KPackageStructure = "KWin/Script";
        }
      );
      mainJs = pkgs.writeText "main.js" ''
        const DEFAULT_DESKTOP_ID = "Desktop_${toString (workspaceToDesktopIndex cfg.staticLaptopScreen.defaultWorkspace)}";
        const DEFAULT_DESKTOP_NAME = "${toString cfg.staticLaptopScreen.defaultWorkspace}";
        const pinnedByScript = new Set();
        const hookedWindows = new Set();
        const bounceTimer = new QTimer();
        bounceTimer.singleShot = true;
        bounceTimer.interval = 0;
        let lastNonDefaultDesktop = null;
        let pendingFallback = null;
        let pendingFocusInternal = null;
        let updating = false;

        function isManagedWindow(w) {
            return Boolean(
                w &&
                w.normalWindow &&
                !w.desktopWindow &&
                !w.dock &&
                !w.skipTaskbar &&
                !w.specialWindow
            );
        }

        function getScreenState() {
            const screens = workspace.screens || [];
            let internalScreen = null;
            const externalScreens = [];
            for (const s of screens) {
                if (!s || !s.name) {
                    continue;
                }
                if (s.name.startsWith("eDP")) {
                    internalScreen = s;
                } else {
                    externalScreens.push(s);
                }
            }
            return {
                internalScreen,
                externalScreens,
                dualMode: Boolean(internalScreen && externalScreens.length > 0),
            };
        }

        function getDefaultDesktop() {
            const desktops = workspace.desktops || [];
            for (const d of desktops) {
                if (d && (d.id === DEFAULT_DESKTOP_ID || d.name === DEFAULT_DESKTOP_NAME)) {
                    return d;
                }
            }
            return desktops.length > 0 ? desktops[desktops.length - 1] : null;
        }

        function isOnDefaultDesktopOnly(w, defaultDesktop) {
            if (!defaultDesktop || w.onAllDesktops) {
                return false;
            }
            const ds = w.desktops || [];
            return ds.length === 1 && ds[0] === defaultDesktop;
        }

        function syncWindow(w, state) {
            if (updating || !isManagedWindow(w)) {
                return;
            }
            const s = state || getScreenState();
            const defaultDesktop = getDefaultDesktop();
            updating = true;
            try {
                if (s.dualMode) {
                    if (w.output === s.internalScreen) {
                        if (!w.onAllDesktops) {
                            w.onAllDesktops = true;
                        }
                        pinnedByScript.add(w);
                    } else if (isOnDefaultDesktopOnly(w, defaultDesktop)) {
                        workspace.sendClientToScreen(w, s.internalScreen);
                        w.onAllDesktops = true;
                        pinnedByScript.add(w);
                    } else if (pinnedByScript.has(w)) {
                        pinnedByScript.delete(w);
                        if (w.onAllDesktops) {
                            w.onAllDesktops = false;
                        }
                    }
                } else if (pinnedByScript.has(w)) {
                    pinnedByScript.delete(w);
                    if (defaultDesktop) {
                        w.onAllDesktops = false;
                        w.desktops = [defaultDesktop];
                    } else if (w.onAllDesktops) {
                        w.onAllDesktops = false;
                    }
                }
            } finally {
                updating = false;
            }
        }

        function hookWindow(w) {
            if (!w || hookedWindows.has(w)) {
                return;
            }
            hookedWindows.add(w);
            if (w.outputChanged) {
                w.outputChanged.connect(() => syncWindow(w));
            }
            if (w.desktopsChanged) {
                w.desktopsChanged.connect(() => syncWindow(w));
            }
            syncWindow(w);
        }

        function focusInternalScreen(internalScreen) {
            if (!internalScreen) {
                return;
            }
            let topWindow = null;
            for (const w of workspace.windowList()) {
                if (isManagedWindow(w) && w.output === internalScreen && !w.minimized) {
                    if (!topWindow || w.stackingOrder > topWindow.stackingOrder) {
                        topWindow = w;
                    }
                }
            }
            if (topWindow) {
                workspace.activeWindow = topWindow;
            }
        }

        bounceTimer.timeout.connect(() => {
            if (pendingFallback) {
                workspace.currentDesktop = pendingFallback;
                pendingFallback = null;
            }
            if (pendingFocusInternal) {
                focusInternalScreen(pendingFocusInternal);
                pendingFocusInternal = null;
            }
        });

        function enforceExternalWorkspaces(state, focusInternal) {
            const s = state || getScreenState();
            const defaultDesktop = getDefaultDesktop();
            if (!defaultDesktop) {
                return;
            }
            const current = workspace.currentDesktop;
            if (current && current !== defaultDesktop) {
                lastNonDefaultDesktop = current;
                return;
            }
            if (!s.dualMode) {
                return;
            }
            const fallback =
                (lastNonDefaultDesktop && lastNonDefaultDesktop !== defaultDesktop
                    ? lastNonDefaultDesktop
                    : (workspace.desktops || []).find((d) => d && d !== defaultDesktop)) || null;
            pendingFallback = fallback;
            pendingFocusInternal = focusInternal ? s.internalScreen : null;
            bounceTimer.start();
        }

        function syncAllWindows() {
            const state = getScreenState();
            for (const w of workspace.windowList()) {
                hookWindow(w);
                syncWindow(w, state);
            }
            enforceExternalWorkspaces(state, false);
        }

        workspace.windowAdded.connect(hookWindow);
        workspace.windowRemoved.connect((w) => {
            pinnedByScript.delete(w);
            hookedWindows.delete(w);
        });
        workspace.screensChanged.connect(syncAllWindows);
        workspace.currentDesktopChanged.connect(() => {
            enforceExternalWorkspaces(null, true);
        });

        syncAllWindows();
      '';
    in
    pkgs.runCommand "kwin-sticky-laptop-screen" { } ''
      pkg="$out/share/kwin/scripts/sticky-laptop-screen"
      install -D -m 644 ${metadata} "$pkg/metadata.json"
      install -D -m 644 ${mainJs} "$pkg/contents/code/main.js"
    '';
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
      default = "vicinae toggle";
    };

    clipboard = lib.mkOption {
      type = lib.types.str;
      default = "vicinae deeplink vicinae://launch/clipboard/history";
    };

    workspaces = lib.mkOption {
      type = lib.types.int;
      default = 10;
    };

    maxMonitors = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "Number of monitor slots to pre-create declarative Plasma panels for.";
    };

    staticLaptopScreen = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Keep eDP-* static across workspace switches when an external monitor is active, using defaultWorkspace as its backing space.";
      };

      defaultWorkspace = lib.mkOption {
        type = lib.types.ints.between 0 9;
        default = 0;
        description = "Workspace number (0 = Desktop_10) mapped to the static laptop screen in dual-monitor mode.";
      };
    };

    wallpapers = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable randomized Plasma wallpaper slideshow across curated nixpkgs collections and ~/Pictures/wallpapers.";
      };

      interval = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1800;
        description = "Wallpaper rotation interval in seconds (default: 1800 / 30 minutes).";
      };

      extraPaths = lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [ ];
        description = "Additional wallpaper directories to include in the slideshow rotation.";
      };
    };

    tiling = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable clean built-in KWin quick tiling and default 50/50 custom tile layout.";
      };

      padding = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 4;
        description = "Tile padding in pixels for KWin custom tile layouts.";
      };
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
            matchType = lib.mkOption {
              type = lib.types.enum [
                "exact"
                "substring"
                "regex"
              ];
              default = "exact";
              description = "How KWin matches windowClass (exact, substring, or regex).";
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

    home.packages = [
      displays
      workspaceIndicatorPlasmoid
    ]
    ++ lib.optional cfg.staticLaptopScreen.enable stickyLaptopScreenScript;

    home.activation.ensureWallpaperDir = lib.mkIf cfg.wallpapers.enable (
      lib.hm.dag.entryBefore [ "configure-plasma" ] ''
        run mkdir -p "${config.home.homeDirectory}/Pictures/wallpapers"
      ''
    );

    home.activation.normalizeKwinTiling = lib.mkIf cfg.tiling.enable (
      lib.hm.dag.entryAfter [ "configure-plasma" ] ''
        kwinrc="${config.xdg.configHome}/kwinrc"
        if [ -f "$kwinrc" ]; then
          run ${pkgs.python3}/bin/python3 - "$kwinrc" "${toString cfg.tiling.padding}" <<'EOF'
        import pathlib, re, sys

        path = pathlib.Path(sys.argv[1])
        padding = sys.argv[2]
        stock_layout = '{"layoutDirection":"horizontal","tiles":[{"width":0.25},{"width":0.5},{"width":0.25}]}'
        clean_layout = '{"layoutDirection":"horizontal","tiles":[{"width":0.5},{"width":0.5}]}'

        lines = path.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)
        out = []
        in_tiling = False
        changed = False
        for line in lines:
            stripped = line.strip()
            if stripped.startswith("[") and stripped.endswith("]"):
                in_tiling = bool(re.match(r"^\[Tiling\]\[[^\]]+\]\[[^\]]+\]$", stripped))
                out.append(line)
                continue
            if in_tiling and stripped == f"tiles={stock_layout}":
                out.append(f"tiles={clean_layout}\n")
                changed = True
            elif in_tiling and stripped.startswith("padding=") and stripped != f"padding={padding}":
                out.append(f"padding={padding}\n")
                changed = True
            else:
                out.append(line)

        if changed:
            path.write_text("".join(out), encoding="utf-8")
        EOF
        fi
      ''
    );

    home.activation.refreshPlasmaSycoca =
      lib.hm.dag.entryAfter
        [
          "configure-plasma"
          "normalizeKwinTiling"
          "installPackages"
        ]
        ''
          uid="$(id -u)"
          runtime_dir="/run/user/$uid"
          if [ -S "$runtime_dir/bus" ]; then
            XDG_RUNTIME_DIR="$runtime_dir" \
              DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime_dir/bus" \
              run --silence ${pkgs.systemd}/bin/systemd-run --user --wait --collect \
                ${lib.getExe' pkgs.kdePackages.kservice "kbuildsycoca6"} --noincremental || true
            XDG_RUNTIME_DIR="$runtime_dir" \
              DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime_dir/bus" \
              run --silence ${pkgs.systemd}/bin/busctl --user call \
                org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s sticky-laptop-screen || true
            XDG_RUNTIME_DIR="$runtime_dir" \
              DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime_dir/bus" \
              run --silence ${pkgs.systemd}/bin/busctl --user call \
                org.kde.KWin /KWin org.kde.KWin reconfigure || true
          fi
        '';

    programs.plasma = {
      enable = true;

      session.sessionRestore.restoreOpenApplicationsOnLogin = "startWithEmptySession";

      kscreenlocker = {
        autoLock = true;
        lockOnResume = true;
        timeout = 5;
        passwordRequired = true;
        passwordRequiredDelay = 0;
        appearance.wallpaperSlideShow = lib.mkIf cfg.wallpapers.enable {
          path = wallpaperPaths;
          inherit (cfg.wallpapers) interval;
        };
      };

      workspace = {
        lookAndFeel = "org.kde.breezedark.desktop";
        wallpaperFillMode = lib.mkIf cfg.wallpapers.enable "preserveAspectCrop";
        wallpaperSlideShow = lib.mkIf cfg.wallpapers.enable {
          path = wallpaperPaths;
          inherit (cfg.wallpapers) interval;
        };
      };

      panels = map mkPanel (lib.range 0 (cfg.maxMonitors - 1));

      powerdevil = {
        AC = {
          autoSuspend.action = "nothing";
          powerButtonAction = "nothing";
          whenLaptopLidClosed = "sleep";
          inhibitLidActionWhenExternalMonitorConnected = true;
        };
        battery = {
          whenLaptopLidClosed = "sleep";
          inhibitLidActionWhenExternalMonitorConnected = true;
        };
      };

      configFile.kdeglobals = {
        KDE = {
          AnimationDurationFactor = 0;
        };
        KScreen = {
          XwaylandClientsScale = true;
        };
      };

      shortcuts.org_kde_powerdevil = {
        "powerProfile" = "";
      };

      shortcuts.powerdevil = {
        "powerProfile" = "";
      };

      shortcuts."KDE Keyboard Layout Switcher" = {
        "Switch to Next Keyboard Layout" = "";
        "Switch to Last-Used Keyboard Layout" = "";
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
        "Window Quick Tile Bottom" = "Meta+Shift+J";
        "Window Quick Tile Down" = "";
        "Window Maximize" = "Meta+Shift+F";
        "Window Fullscreen" = "Meta+F";

        "Switch One Desktop to the Left" = "Meta+Ctrl+H";
        "Switch One Desktop to the Right" = "Meta+Ctrl+L";
        "Window One Desktop to the Left" = "Meta+Ctrl+Shift+H";
        "Window One Desktop to the Right" = "Meta+Ctrl+Shift+L";

        # Multi-monitor focus & window movement (Alt = screen layer)
        "Switch to Screen to the Left" = "Meta+Alt+H";
        "Switch to Screen Below" = "Meta+Alt+J";
        "Switch to Screen Above" = "Meta+Alt+K";
        "Switch to Screen to the Right" = "Meta+Alt+L";
        "Switch to Next Screen" = "Meta+O";
        "Switch to Previous Screen" = "";

        "Window One Screen to the Left" = "Meta+Alt+Shift+H";
        "Window One Screen Down" = "Meta+Alt+Shift+J";
        "Window One Screen Up" = "Meta+Alt+Shift+K";
        "Window One Screen to the Right" = "Meta+Alt+Shift+L";
        "Window to Next Screen" = "Meta+Shift+O";
        "Window to Previous Screen" = "";

        "Show Desktop" = "";
        "view_actual_size" = "";
        "Move Window Left" = "";
        "Move Window Right" = "";
        "Move Window Up" = "";
        "Move Window Down" = "";
      };
      shortcuts.plasmashell = taskManagerUnbinds // {
        "show-on-mouse-pos" = "";
        "manage activities" = "";
        "activate application launcher" = "";
      };
      shortcuts."services/org.kde.krunner.desktop" = {
        "_launch" = [ ];
        "RunClipboard" = [ ];
      };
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

        clipboard = {
          name = "Clipboard History";
          key = "Meta+V";
          command = cfg.clipboard;
        };
      };

      kwin = {
        virtualDesktops = {
          names = map (k: k.key) desktopKeys;
          rows = 1;
        };
        nightLight = {
          enable = true;
          mode = "times";
          time = {
            morning = "07:00";
            evening = "20:00";
          };
          temperature = {
            day = 6500;
            night = 4000;
          };
          transitionTime = 30;
        };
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
            type = rule.matchType;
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

      configFile.kwinrulesrc = lib.mkIf (cfg.workspaceRules != [ ]) {
        General = {
          Order = lib.concatStringsSep "," (map toString (lib.range 1 (builtins.length cfg.workspaceRules)));
        };
      };

      configFile.kwinrc = {
        ModifierOnlyShortcuts = {
          Meta = "";
        };
        Windows = {
          BorderlessMaximizedWindows = false;
          Placement = "Maximizing";
          SeparateScreenFocus = true;
          ActiveMouseScreen = false;
          ElectricBorderTiling = cfg.tiling.enable;
          ElectricBorderMaximize = cfg.tiling.enable;
          ElectricBorderCornerRatio = 0.25;
          BorderSnapZone = 10;
          WindowSnapZone = 10;
        };
        EdgeBarrier = {
          EdgeBarrier = 0;
          CornerBarrier = false;
        };
        Plugins = lib.mkIf cfg.staticLaptopScreen.enable {
          sticky-laptop-screenEnabled = true;
        };
      };
    };

    xdg.dataFile."zsh/site-functions/_displays".text = ''
      #compdef displays

      local -a commands
      commands=(
        'status:Show connected displays and current mode'
        'extend:Extend desktop across external and laptop screens'
        'external:Use external monitor only'
        'laptop:Use internal laptop screen only'
      )

      if (( CURRENT == 2 )); then
        _describe 'displays command' commands
        return
      fi

      if [[ "$words[2]" == "extend" && CURRENT == 3 ]]; then
        local -a positions
        positions=('below:Place laptop below external' 'above:Place laptop above external' 'left:Place laptop left of external' 'right:Place laptop right of external')
        _describe 'laptop position' positions
      fi
    '';
  };
}
