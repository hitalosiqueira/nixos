{
  config,
  lib,
  pkgs,
  ...
}:
let
  vaultRelPath = "Sync/notes";
  vaultDir = "${config.home.homeDirectory}/${vaultRelPath}";

  catppuccinMochaCss = ''
    /* Catppuccin Mocha palette for Obsidian (matches Vicinae, Kitty, Yazi, and NixVim) */
    .theme-dark {
      --background-primary: #1e1e2e;
      --background-primary-alt: #181825;
      --background-secondary: #181825;
      --background-secondary-alt: #11111b;
      --background-modifier-hover: rgba(69, 71, 90, 0.55);
      --background-modifier-active-hover: rgba(137, 180, 250, 0.18);
      --background-modifier-border: #313244;
      --background-modifier-border-hover: #45475a;
      --background-modifier-border-focus: #89b4fa;
      --background-modifier-form-field: #181825;

      --text-normal: #cdd6f4;
      --text-muted: #a6adc8;
      --text-faint: #6c7086;
      --text-accent: #89b4fa;
      --text-accent-hover: #b4befe;
      --text-selection: rgba(137, 180, 250, 0.28);

      --interactive-normal: #313244;
      --interactive-hover: #45475a;
      --interactive-accent: #89b4fa;
      --interactive-accent-hover: #b4befe;

      --code-background: #181825;
      --code-normal: #cdd6f4;
      --code-comment: #6c7086;
      --code-keyword: #cba6f7;
      --code-string: #a6e3a1;
      --code-function: #89b4fa;

      --tag-color: #94e2d5;
      --tag-background: rgba(148, 226, 213, 0.12);
      --tag-background-hover: rgba(148, 226, 213, 0.22);

      --h1-color: #f38ba8;
      --h2-color: #fab387;
      --h3-color: #f9e2af;
      --h4-color: #a6e3a1;
      --h5-color: #89b4fa;
      --h6-color: #cba6f7;

      --blockquote-border-color: #cba6f7;
      --checkbox-color: #a6e3a1;
      --checkbox-color-hover: #94e2d5;
      --graph-line: #45475a;
      --graph-node: #89b4fa;
      --graph-node-focused: #cba6f7;
    }
  '';

  stignoreSeed = pkgs.writeText "obsidian-stignore" ''
    // Keep desktop Nix-managed .obsidian symlinks and local UI state out of Syncthing
    // so Android (Pixel) and vault server stay conflict-free.
    .obsidian
    .trash
    .DS_Store
  '';

  homeMdSeed = pkgs.writeText "obsidian-home.md" ''
    ---
    type: index
    tags:
      - home
      - moc
    ---

    # Home

    Welcome to your **Hybrid PARA + Learnings** vault (`~/Sync/notes`).

    ## Structure

    - `00-Inbox/` — Raw ideas, quick captures, and thoughts waiting to be triaged (`note idea`, `ni`)
    - `10-Projects/` — Active initiatives with a concrete goal and finish line (`note project`, `np`)
    - `20-Learnings/` — Evergreen concepts, books, articles, and deep-dives (`note learn`, `nl`)
    - `30-Areas/` — Ongoing responsibilities and domains without an end date (e.g. [[30-Areas/House]])
    - `40-Archive/` — Completed projects and dormant notes
    - `Daily/` — Daily logs and scratchpads (`note daily`, `nd`)
    - `Weekly/` — Weekly schedules, house chores, and reviews (`note weekly`, `nw`, `nc`)
    - `Templates/` — Note templates for Obsidian, `note` CLI, and NixVim

    ## Inbox Ideas

    ![[Dashboards.base#Inbox Ideas]]

    ## Active Projects

    ![[Dashboards.base#Active Projects]]

    ## Recent Learnings

    ![[Dashboards.base#Recent Learnings]]

    ## Weekly Logs

    ![[Dashboards.base#Weekly Logs]]
  '';

  dashboardsBaseSeed = pkgs.writeText "obsidian-dashboards.base" ''
    views:
      - type: table
        name: Inbox Ideas
        filters:
          and:
            - type == "idea"
            - status == "inbox"
        order:
          - file.name
          - created
          - tags
      - type: table
        name: Active Projects
        filters:
          and:
            - type == "project"
            - status == "active"
        order:
          - file.name
          - area
          - created
          - tags
      - type: table
        name: Recent Learnings
        filters:
          and:
            - type == "learning"
        order:
          - file.name
          - topic
          - status
          - created
      - type: table
        name: Weekly Logs
        filters:
          and:
            - type == "weekly"
        order:
          - file.name
          - week
          - created
  '';

  templateIdeaSeed = pkgs.writeText "obsidian-template-idea.md" ''
    ---
    type: idea
    status: inbox
    created: "{{date}}"
    tags:
      - idea
    ---

    # {{title}}

    ## Core Spark

    ## Why It Matters

    ## Next Step / Promotion Target
    - [ ] Promote to `10-Projects/`, distill into `20-Learnings/`, or move to `40-Archive/`
  '';

  templateProjectSeed = pkgs.writeText "obsidian-template-project.md" ''
    ---
    type: project
    status: active
    area: ""
    created: "{{date}}"
    tags:
      - project
    ---

    # {{title}}

    ## Goal / Done Criteria

    ## Next Actions
    - [ ]

    ## Log & Decisions
    - {{date}}: Project created.

    ## Related Learnings & Links
  '';

  templateLearningSeed = pkgs.writeText "obsidian-template-learning.md" ''
    ---
    type: learning
    status: budding
    topic: ""
    source: ""
    created: "{{date}}"
    tags:
      - learning
    ---

    # {{title}}

    ## Key Takeaways

    ## Mental Model / Explanation

    ## Examples / Snippets

    ## Open Questions & Links
  '';

  templateAreaSeed = pkgs.writeText "obsidian-template-area.md" ''
    ---
    type: area
    created: "{{date}}"
    tags:
      - area
    ---

    # {{title}}

    ## Scope & Standards

    ## Active Projects

    ## Reference Notes
  '';

  templateDailySeed = pkgs.writeText "obsidian-template-daily.md" ''
    ---
    type: daily
    created: "{{date}}"
    tags:
      - daily
    ---

    # {{date}}

    ## Focus
    - [ ]

    ## Daily Chores
    - [ ] Kitchen reset & dishes
    - [ ] Quick 5-minute tidy
    - [ ] Check trash / recycling

    ## Quick Capture

    ## Links Today
  '';

  templateWeeklySeed = pkgs.writeText "obsidian-template-weekly.md" ''
    ---
    type: weekly
    week: "{{week}}"
    created: "{{date}}"
    tags:
      - weekly
      - house
    ---

    # {{week}}

    Related: [[30-Areas/House]]

    ## Weekly Focus
    - [ ]

    ## Daily Chores Tracker
    | Chore | Mon | Tue | Wed | Thu | Fri | Sat | Sun |
    | :--- | :-: | :-: | :-: | :-: | :-: | :-: | :-: |
    | Kitchen reset & dishes | | | | | | | |
    | Quick 5-min tidy | | | | | | | |
    | Trash / recycling check | | | | | | | |

    ## Weekly House Schedule

    ### Monday
    - [ ] Laundry (wash & hang/fold)
    - [ ] Wipe kitchen counters & stove

    ### Tuesday
    - [ ] Vacuum / sweep main rooms
    - [ ] Water plants

    ### Wednesday
    - [ ] Clean bathroom (sink, mirror, toilet)
    - [ ] Check groceries & meal plan

    ### Thursday
    - [ ] Change bed sheets & towels
    - [ ] Empty all trash & recycling bins

    ### Friday
    - [ ] Mop floors
    - [ ] Declutter desk & living area

    ### Saturday
    - [ ] Grocery shopping & fridge cleanout
    - [ ] Weekly errands / maintenance task

    ### Sunday
    - [ ] Meal prep / kitchen reset
    - [ ] Review [[30-Areas/House]] & plan next week

    ## Weekly Review & Reset
    - [ ] Triage `00-Inbox/`
    - [ ] Review active `10-Projects/`
    - [ ] Create next week's note (`nw`)
  '';

  houseAreaSeed = pkgs.writeText "obsidian-area-house.md" ''
    ---
    type: area
    created: "2026-12-20"
    tags:
      - area
      - house
    ---

    # House Management

    Master schedule for daily routines, weekly chores, and periodic maintenance.
    Customize `Templates/Weekly.md` so every new weekly note (`note weekly` / `nw`) uses your updated schedule.

    ## Daily Routine
    - [ ] Kitchen reset & dishes
    - [ ] Quick 5-minute tidy
    - [ ] Check trash / recycling

    ## Weekly Schedule

    ### Monday
    - [ ] Laundry (wash & hang/fold)
    - [ ] Wipe kitchen counters & stove

    ### Tuesday
    - [ ] Vacuum / sweep main rooms
    - [ ] Water plants

    ### Wednesday
    - [ ] Clean bathroom (sink, mirror, toilet)
    - [ ] Check groceries & meal plan

    ### Thursday
    - [ ] Change bed sheets & towels
    - [ ] Empty all trash & recycling bins

    ### Friday
    - [ ] Mop floors
    - [ ] Declutter desk & living area

    ### Saturday
    - [ ] Grocery shopping & fridge cleanout
    - [ ] Weekly errands / maintenance task

    ### Sunday
    - [ ] Meal prep / kitchen reset
    - [ ] Plan next week (`nw`)

    ## Monthly / Seasonal Maintenance
    - [ ] Clean dishwasher & washing machine filters
    - [ ] Deep-clean fridge, oven, and microwave
    - [ ] Dust vents, baseboards, and electronics
    - [ ] Check household supplies & restock

    ## Weekly History

    ![[Dashboards.base#Weekly Logs]]
  '';

  noteCli = pkgs.writeShellApplication {
    name = "note";
    runtimeInputs = with pkgs; [
      bat
      coreutils
      findutils
      fzf
      gawk
      gnugrep
      gnused
      jq
      openssh
      ripgrep
      syncthing
      xdg-utils
    ];
    text = ''
      set -euo pipefail

      VAULT_DIR="''${OBSIDIAN_VAULT_DIR:-$HOME/${vaultRelPath}}"
      EDITOR_BIN="''${EDITOR:-nvim}"
      LOCAL_HOST="$(hostname -s 2>/dev/null || echo hsiq)"
      VAULT_SSH_HOST="''${NOTE_VAULT_HOST:-vault}"
      PIXEL_TS_HOST="''${NOTE_PIXEL_HOST:-pixel-9-pro-xl}"
      TABLET_TS_HOST="''${NOTE_TABLET_HOST:-tab-s7-de-hitalo}"
      DECK_SSH_HOST="''${NOTE_DECK_HOST:-steamdeck}"

      usage() {
        cat <<'EOF'
      Usage: note <command> [options]

      Quick-capture and search CLI for your Obsidian vault (~/Sync/notes).

      Commands:
        idea <title...> [--quick <body...>]
                            Create an idea note in 00-Inbox/ (or quick-save without opening editor)
        project <title...> [--area <area>]
                            Create a project note in 10-Projects/
        learn <title...> [--topic <topic>] [--source <url>]
                            Create a learning note in 20-Learnings/
        daily [text...]     Open today's Daily/YYYY-MM-DD.md, or append a quick capture bullet
        weekly [task...]    Open this week's Weekly/YYYY-Www.md, or append a weekly task
        chores              Show today's unchecked house chores from the current weekly note
        inbox               List untriaged notes in 00-Inbox/
        search [query]      Fuzzy-search vault contents with ripgrep + fzf + bat
        open                Launch Obsidian directly to the notes vault
        sync-pair <vault | pixel <device-id> | tablet <device-id>>
                            Pair ~/Sync/notes over Tailscale-only Syncthing with vault, Pixel, or Galaxy Tab S7+
        sync-unpair <peer> [--delete-remote-folder]
                            Revoke a peer's access to ~/Sync/notes on hsiq & vault (e.g. steamdeck)
        sync-status         Show Syncthing folder & peer connection status for ~/Sync/notes
        -h, --help          Show this help message
      EOF
      }

      ensure_vault() {
        mkdir -p \
          "$VAULT_DIR/00-Inbox" \
          "$VAULT_DIR/10-Projects" \
          "$VAULT_DIR/20-Learnings" \
          "$VAULT_DIR/30-Areas" \
          "$VAULT_DIR/40-Archive" \
          "$VAULT_DIR/Daily" \
          "$VAULT_DIR/Weekly" \
          "$VAULT_DIR/Templates"
      }

      slugify() {
        printf '%s' "$1" \
          | tr '[:upper:]' '[:lower:]' \
          | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
      }

      yaml_quote() {
        local s="$1"
        s="''${s//\\/\\\\}"
        s="''${s//\"/\\\"}"
        printf '"%s"' "$s"
      }

      cmd_idea() {
        local quick=0
        local quick_body=""
        local title_parts=()

        while [[ $# -gt 0 ]]; do
          case "$1" in
            -q|--quick)
              quick=1
              shift
              if [[ $# -gt 0 ]]; then
                quick_body="$*"
                break
              fi
              ;;
            -h|--help)
              echo "Usage: note idea <title...> [--quick <body...>]"
              return 0
              ;;
            *)
              title_parts+=("$1")
              shift
              ;;
          esac
        done

        if [[ ''${#title_parts[@]} -eq 0 ]]; then
          echo "Usage: note idea <title...> [--quick <body...>]" >&2
          return 1
        fi

        ensure_vault
        local title="''${title_parts[*]}"
        local today slug file
        today="$(date +%Y-%m-%d)"
        slug="$(slugify "$title")"
        [[ -n "$slug" ]] || slug="idea-$(date +%H%M%S)"
        file="$VAULT_DIR/00-Inbox/''${today}-''${slug}.md"

        if [[ ! -f "$file" ]]; then
          cat > "$file" <<EOF
      ---
      type: idea
      status: inbox
      created: "$today"
      tags:
        - idea
      ---

      # $title

      ## Core Spark
      $quick_body

      ## Why It Matters

      ## Next Step / Promotion Target
      - [ ] Promote to \`10-Projects/\`, distill into \`20-Learnings/\`, or move to \`40-Archive/\`
      EOF
        elif [[ -n "$quick_body" ]]; then
          printf '\n- %s\n' "$quick_body" >> "$file"
        fi

        if [[ "$quick" -eq 1 ]]; then
          echo "Saved idea: $file"
        else
          exec "$EDITOR_BIN" "$file"
        fi
      }

      cmd_project() {
        local area=""
        local title_parts=()

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --area=*) area="''${1#*=}"; shift ;;
            --area) area="''${2:?--area requires a value}"; shift 2 ;;
            -h|--help)
              echo "Usage: note project <title...> [--area <area>]"
              return 0
              ;;
            *)
              title_parts+=("$1")
              shift
              ;;
          esac
        done

        if [[ ''${#title_parts[@]} -eq 0 ]]; then
          echo "Usage: note project <title...> [--area <area>]" >&2
          return 1
        fi

        ensure_vault
        local title="''${title_parts[*]}"
        local today slug file
        today="$(date +%Y-%m-%d)"
        slug="$(slugify "$title")"
        [[ -n "$slug" ]] || slug="project-$(date +%H%M%S)"
        file="$VAULT_DIR/10-Projects/''${slug}.md"

        if [[ ! -f "$file" ]]; then
          cat > "$file" <<EOF
      ---
      type: project
      status: active
      area: $(yaml_quote "$area")
      created: "$today"
      tags:
        - project
      ---

      # $title

      ## Goal / Done Criteria

      ## Next Actions
      - [ ]

      ## Log & Decisions
      - $today: Project created.

      ## Related Learnings & Links
      EOF
        fi

        exec "$EDITOR_BIN" "$file"
      }

      cmd_learn() {
        local topic=""
        local source=""
        local title_parts=()

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --topic=*) topic="''${1#*=}"; shift ;;
            --topic) topic="''${2:?--topic requires a value}"; shift 2 ;;
            --source=*) source="''${1#*=}"; shift ;;
            --source) source="''${2:?--source requires a value}"; shift 2 ;;
            -h|--help)
              echo "Usage: note learn <title...> [--topic <topic>] [--source <url>]"
              return 0
              ;;
            *)
              title_parts+=("$1")
              shift
              ;;
          esac
        done

        if [[ ''${#title_parts[@]} -eq 0 ]]; then
          echo "Usage: note learn <title...> [--topic <topic>] [--source <url>]" >&2
          return 1
        fi

        ensure_vault
        local title="''${title_parts[*]}"
        local today slug file
        today="$(date +%Y-%m-%d)"
        slug="$(slugify "$title")"
        [[ -n "$slug" ]] || slug="learning-$(date +%H%M%S)"
        file="$VAULT_DIR/20-Learnings/''${slug}.md"

        if [[ ! -f "$file" ]]; then
          cat > "$file" <<EOF
      ---
      type: learning
      status: budding
      topic: $(yaml_quote "$topic")
      source: $(yaml_quote "$source")
      created: "$today"
      tags:
        - learning
      ---

      # $title

      ## Key Takeaways

      ## Mental Model / Explanation

      ## Examples / Snippets

      ## Open Questions & Links
      EOF
        fi

        exec "$EDITOR_BIN" "$file"
      }

      cmd_daily() {
        if [[ "''${1:-}" == "-h" || "''${1:-}" == "--help" ]]; then
          echo "Usage: note daily [quick capture text...]"
          return 0
        fi

        ensure_vault
        local today week file
        today="$(date +%Y-%m-%d)"
        week="$(date +%G-W%V)"
        file="$VAULT_DIR/Daily/''${today}.md"

        if [[ ! -f "$file" ]]; then
          cat > "$file" <<EOF
      ---
      type: daily
      created: "$today"
      tags:
        - daily
      ---

      # $today

      Week: [[Weekly/$week]]

      ## Focus
      - [ ]

      ## Daily Chores
      - [ ] Kitchen reset & dishes
      - [ ] Quick 5-minute tidy
      - [ ] Check trash / recycling

      ## Quick Capture

      ## Links Today
      EOF
        fi

        if [[ $# -gt 0 ]]; then
          local now entry
          now="$(date +%H:%M)"
          entry="- $now $*"
          if grep -q '^## Quick Capture$' "$file"; then
            local tmp
            tmp="$(mktemp)"
            awk -v entry="$entry" '
              /^## Quick Capture$/ { print; print entry; inserted=1; next }
              { print }
              END { if (!inserted) print entry }
            ' "$file" > "$tmp"
            mv "$tmp" "$file"
          else
            printf '\n%s\n' "$entry" >> "$file"
          fi
          echo "Appended to $file: $entry"
        else
          exec "$EDITOR_BIN" "$file"
        fi
      }

      cmd_weekly() {
        if [[ "''${1:-}" == "-h" || "''${1:-}" == "--help" ]]; then
          echo "Usage: note weekly [task...]"
          return 0
        fi

        ensure_vault
        local today week file tpl
        today="$(date +%Y-%m-%d)"
        week="$(date +%G-W%V)"
        file="$VAULT_DIR/Weekly/''${week}.md"
        tpl="$VAULT_DIR/Templates/Weekly.md"

        if [[ ! -f "$file" ]]; then
          if [[ -f "$tpl" ]]; then
            sed -e "s/{{week}}/$week/g" -e "s/{{date}}/$today/g" "$tpl" > "$file"
          else
            sed -e "s/{{week}}/$week/g" -e "s/{{date}}/$today/g" "${templateWeeklySeed}" > "$file"
          fi
        fi

        if [[ $# -gt 0 ]]; then
          local entry="- [ ] $*"
          if grep -q '^## Weekly Focus$' "$file"; then
            local tmp
            tmp="$(mktemp)"
            awk -v entry="$entry" '
              /^## Weekly Focus$/ { print; print entry; inserted=1; next }
              { print }
              END { if (!inserted) print entry }
            ' "$file" > "$tmp"
            mv "$tmp" "$file"
          else
            printf '\n%s\n' "$entry" >> "$file"
          fi
          echo "Added to $file: $entry"
        else
          exec "$EDITOR_BIN" "$file"
        fi
      }

      cmd_chores() {
        ensure_vault
        local week day file
        week="$(date +%G-W%V)"
        day="$(LC_ALL=C date +%A)"
        file="$VAULT_DIR/Weekly/''${week}.md"
        if [[ ! -f "$file" ]]; then
          file="$VAULT_DIR/30-Areas/House.md"
        fi
        if [[ ! -f "$file" ]]; then
          echo "No weekly note or 30-Areas/House.md found. Run 'note weekly' to start."
          return 0
        fi

        echo "Chores for $day ($week) — ''${file#"$VAULT_DIR/"}:"
        local tasks
        tasks="$(awk -v day="$day" '
          $0 == "### " day { in_day=1; next }
          in_day && /^##/ { in_day=0 }
          in_day && /^- \[ \]/ { print }
        ' "$file")"

        if [[ -z "$tasks" ]]; then
          echo "  All done for $day!"
        else
          printf '%s\n' "$tasks" | sed 's/^/  /'
        fi
      }

      cmd_inbox() {
        ensure_vault
        local files=()
        mapfile -t files < <(find "$VAULT_DIR/00-Inbox" -maxdepth 2 -type f -name '*.md' | sort)
        if [[ ''${#files[@]} -eq 0 ]]; then
          echo "Inbox is empty ($VAULT_DIR/00-Inbox)."
          return 0
        fi
        printf 'Inbox (%d):\n' "''${#files[@]}"
        local f
        for f in "''${files[@]}"; do
          printf '  - %s\n' "''${f#"$VAULT_DIR/"}"
        done
      }

      cmd_search() {
        ensure_vault
        local query="''${*:-}"
        local match file line
        match="$(
          cd "$VAULT_DIR"
          rg --line-number --no-heading --color=always --glob '*.md' --glob '!.obsidian/**' --glob '!.trash/**' "''${query:-.}" . \
            | fzf --ansi --delimiter ':' \
                --preview 'bat --style=numbers --color=always --highlight-line {2} {1}' \
                --preview-window '+{2}/2' \
            || true
        )"
        if [[ -z "$match" ]]; then
          return 0
        fi
        file="$(printf '%s\n' "$match" | cut -d: -f1)"
        line="$(printf '%s\n' "$match" | cut -d: -f2)"
        exec "$EDITOR_BIN" "+$line" "$VAULT_DIR/$file"
      }

      cmd_open() {
        ensure_vault
        if command -v obsidian >/dev/null 2>&1; then
          nohup obsidian "obsidian://open?vault=notes" >/dev/null 2>&1 &
        else
          xdg-open "obsidian://open?vault=notes" >/dev/null 2>&1 &
        fi
      }

      ensure_local_notes_folder() {
        local folder_id
        folder_id="$(syncthing cli config dump-json | jq -r --arg p "$VAULT_DIR" \
          '.folders[] | select(.path == "~/Sync/notes" or .path == $p or .id == "notes") | .id' | head -n 1 || true)"
        if [[ -z "$folder_id" ]]; then
          folder_id="notes"
          syncthing cli config folders add \
            --id "$folder_id" \
            --label "Notes" \
            --path "$VAULT_DIR" >/dev/null
        fi
        printf '%s\n' "$folder_id"
      }

      enforce_local_tailscale_only() {
        syncthing cli config options global-ann-enabled set false >/dev/null
        syncthing cli config options relays-enabled set false >/dev/null
        syncthing cli config options natenabled set false >/dev/null
      }

      add_local_device() {
        local dev_id="$1"
        local dev_name="$2"
        local dev_addr="$3"
        if syncthing cli config devices list | grep -Fqx "$dev_id"; then
          if ! syncthing cli config devices "$dev_id" addresses list | grep -Fqx "$dev_addr"; then
            syncthing cli config devices "$dev_id" addresses add "$dev_addr" >/dev/null
          fi
          syncthing cli config devices "$dev_id" compression set metadata >/dev/null
        else
          syncthing cli config devices add \
            --device-id "$dev_id" \
            --name "$dev_name" \
            --addresses "$dev_addr" \
            --compression metadata >/dev/null
        fi
      }

      configure_vault_peer() {
        local peer_id="$1"
        local peer_name="$2"
        local peer_addr="$3"
        local folder_id="$4"
        # shellcheck disable=SC2029
        ssh "$VAULT_SSH_HOST" "sudo -u syncthing bash -s -- '$peer_id' '$peer_name' '$peer_addr' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      PEER_ID="$1"
      PEER_NAME="$2"
      PEER_ADDR="$3"
      FOLDER_ID="$4"
      ST_ARGS=(--home /var/lib/syncthing/.config/syncthing)

      syncthing "''${ST_ARGS[@]}" cli config options global-ann-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options relays-enabled set false >/dev/null
      syncthing "''${ST_ARGS[@]}" cli config options natenabled set false >/dev/null

      if syncthing "''${ST_ARGS[@]}" cli config devices list | grep -Fqx "$PEER_ID"; then
        if ! syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" addresses list | grep -Fqx "$PEER_ADDR"; then
          syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" addresses add "$PEER_ADDR" >/dev/null
        fi
        syncthing "''${ST_ARGS[@]}" cli config devices "$PEER_ID" compression set metadata >/dev/null
      else
        syncthing "''${ST_ARGS[@]}" cli config devices add \
          --device-id "$PEER_ID" \
          --name "$PEER_NAME" \
          --addresses "$PEER_ADDR" \
          --compression metadata >/dev/null
      fi

      if ! syncthing "''${ST_ARGS[@]}" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders add \
          --id "$FOLDER_ID" \
          --label "Notes" \
          --path "/var/lib/syncthing/notes" >/dev/null
      fi

      if ! syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$PEER_ID"; then
        syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices add --device-id "$PEER_ID" >/dev/null
      fi
      REMOTE_EOF
      }

      pair_mobile_peer() {
        local peer_label="$1"
        local peer_ts_host="$2"
        local peer_id="$3"
        local local_id="$4"
        local folder_id="$5"

        echo "==> Pairing $peer_ts_host on $LOCAL_HOST (folder '$folder_id')..."
        add_local_device "$peer_id" "$peer_ts_host" "tcp://''${peer_ts_host}:22000"
        if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$peer_id"; then
          syncthing cli config folders "$folder_id" devices add --device-id "$peer_id" >/dev/null
        fi

        local vault_id=""
        if ssh -o BatchMode=yes -o ConnectTimeout=3 "$VAULT_SSH_HOST" true 2>/dev/null; then
          vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' 2>/dev/null | jq -r '.myID' || true)"
          if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
            echo "==> $VAULT_SSH_HOST is reachable; also pairing $peer_ts_host on $VAULT_SSH_HOST..."
            configure_vault_peer "$peer_id" "$peer_ts_host" "tcp://''${peer_ts_host}:22000" "$folder_id"
          fi
        fi

        echo ""
        echo "==> On your $peer_label (Syncthing-Fork), add these Tailscale-only peers and accept folder '$folder_id':"
        echo "  1. $LOCAL_HOST"
        echo "     Device ID: $local_id"
        echo "     Address:   tcp://''${LOCAL_HOST}:22000"
        if [[ -n "$vault_id" && "$vault_id" != "null" ]]; then
          echo "  2. $VAULT_SSH_HOST"
          echo "     Device ID: $vault_id"
          echo "     Address:   tcp://''${VAULT_SSH_HOST}:22000"
        else
          echo "  (Note: $VAULT_SSH_HOST was unreachable; re-run when $VAULT_SSH_HOST is online to pair it too.)"
        fi
      }

      cmd_sync_pair() {
        local target="''${1:-}"
        if [[ -z "$target" || "$target" == "-h" || "$target" == "--help" ]]; then
          echo "Usage: note sync-pair <vault | pixel <device-id> | tablet <device-id>>"
          return 0
        fi
        shift

        ensure_vault
        local local_id folder_id
        local_id="$(syncthing cli show system | jq -r '.myID')"
        if [[ -z "$local_id" || "$local_id" == "null" ]]; then
          echo "Error: failed to read local Syncthing Device ID (is syncthing.service running?)." >&2
          return 1
        fi
        enforce_local_tailscale_only
        folder_id="$(ensure_local_notes_folder)"

        case "$target" in
          vault)
            echo "==> Reading Syncthing Device ID from $VAULT_SSH_HOST..."
            local vault_id
            vault_id="$(ssh "$VAULT_SSH_HOST" 'sudo -u syncthing syncthing --home /var/lib/syncthing/.config/syncthing cli show system' | jq -r '.myID')"
            if [[ -z "$vault_id" || "$vault_id" == "null" ]]; then
              echo "Error: failed to read Syncthing Device ID on $VAULT_SSH_HOST (ensure deploy-vault has been applied and syncthing.service is running)." >&2
              return 1
            fi

            echo "  $LOCAL_HOST ID: $local_id"
            echo "  $VAULT_SSH_HOST ID: $vault_id"

            echo "==> Pairing $VAULT_SSH_HOST on $LOCAL_HOST (folder '$folder_id')..."
            add_local_device "$vault_id" "$VAULT_SSH_HOST" "tcp://''${VAULT_SSH_HOST}:22000"
            if ! syncthing cli config folders "$folder_id" devices list | grep -Fqx "$vault_id"; then
              syncthing cli config folders "$folder_id" devices add --device-id "$vault_id" >/dev/null
            fi

            echo "==> Pairing $LOCAL_HOST on $VAULT_SSH_HOST (folder '$folder_id')..."
            configure_vault_peer "$local_id" "$LOCAL_HOST" "tcp://''${LOCAL_HOST}:22000" "$folder_id"
            echo "==> Paired! $LOCAL_HOST <-> $VAULT_SSH_HOST now sync ~/Sync/notes (folder '$folder_id') over Tailscale-only TCP :22000."
            ;;
          pixel)
            local pixel_id="''${1:-}"
            if [[ -z "$pixel_id" ]]; then
              echo "Usage: note sync-pair pixel <PIXEL-DEVICE-ID>" >&2
              echo "Find your Pixel Device ID in Syncthing-Fork -> Show Device ID." >&2
              return 1
            fi
            pair_mobile_peer "Pixel 9 Pro XL" "$PIXEL_TS_HOST" "$pixel_id" "$local_id" "$folder_id"
            ;;
          tablet)
            local tablet_id="''${1:-}"
            if [[ -z "$tablet_id" ]]; then
              echo "Usage: note sync-pair tablet <TABLET-DEVICE-ID>" >&2
              echo "Find your Galaxy Tab S7+ Device ID in Syncthing-Fork -> Show Device ID." >&2
              return 1
            fi
            pair_mobile_peer "Galaxy Tab S7+" "$TABLET_TS_HOST" "$tablet_id" "$local_id" "$folder_id"
            ;;
          *)
            echo "Unknown sync-pair target: $target (expected 'vault', 'pixel <device-id>', or 'tablet <device-id>')" >&2
            return 1
            ;;
        esac
      }

      cmd_sync_unpair() {
        local peer=""
        local delete_remote=0
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --delete-remote-folder) delete_remote=1; shift ;;
            -h|--help)
              echo "Usage: note sync-unpair <peer-name | device-id> [--delete-remote-folder]"
              echo "Removes a peer from the Syncthing 'notes' folder on hsiq and vault (and on steamdeck when reachable)."
              return 0
              ;;
            -*)
              echo "Unknown option for sync-unpair: $1" >&2
              return 1
              ;;
            *)
              peer="$1"
              shift
              ;;
          esac
        done

        if [[ -z "$peer" ]]; then
          echo "Usage: note sync-unpair <peer-name | device-id> [--delete-remote-folder]" >&2
          return 1
        fi

        local cfg folder_id peer_id peer_name
        cfg="$(syncthing cli config dump-json)"
        folder_id="$(printf '%s\n' "$cfg" | jq -r --arg p "$VAULT_DIR" \
          '.folders[] | select(.path == "~/Sync/notes" or .path == $p or .id == "notes") | .id' | head -n 1 || true)"
        if [[ -z "$folder_id" ]]; then
          echo "Error: could not find local Syncthing notes folder." >&2
          return 1
        fi

        peer_id="$(printf '%s\n' "$cfg" | jq -r --arg q "$peer" \
          '.devices[] | select(.name == $q or .deviceID == $q) | .deviceID' | head -n 1 || true)"
        peer_name="$(printf '%s\n' "$cfg" | jq -r --arg q "$peer" \
          '.devices[] | select(.name == $q or .deviceID == $q) | .name' | head -n 1 || true)"
        if [[ -z "$peer_id" ]]; then
          echo "Error: peer '$peer' not found in local Syncthing devices." >&2
          return 1
        fi

        echo "==> Revoking '$peer_name' ($peer_id) from folder '$folder_id' on $LOCAL_HOST..."
        if syncthing cli config folders "$folder_id" devices list | grep -Fqx "$peer_id"; then
          syncthing cli config folders "$folder_id" devices "$peer_id" delete >/dev/null
          echo "  Removed from $LOCAL_HOST."
        else
          echo "  Already absent from '$folder_id' on $LOCAL_HOST."
        fi

        if ssh -o BatchMode=yes -o ConnectTimeout=5 "$VAULT_SSH_HOST" true 2>/dev/null; then
          echo "==> Revoking '$peer_name' ($peer_id) from notes folder on $VAULT_SSH_HOST..."
          # shellcheck disable=SC2029
          ssh "$VAULT_SSH_HOST" "sudo -u syncthing bash -s -- '$peer_id' '$folder_id'" <<'REMOTE_EOF'
      set -euo pipefail
      PEER_ID="$1"
      FOLDER_ID="$2"
      ST_ARGS=(--home /var/lib/syncthing/.config/syncthing)
      if syncthing "''${ST_ARGS[@]}" cli config folders list | grep -Fqx "$FOLDER_ID"; then
        if syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices list | grep -Fqx "$PEER_ID"; then
          syncthing "''${ST_ARGS[@]}" cli config folders "$FOLDER_ID" devices "$PEER_ID" delete >/dev/null
          echo "  Removed from vault."
        else
          echo "  Already absent from '$FOLDER_ID' on vault."
        fi
      fi
      REMOTE_EOF
        else
          echo "Warning: $VAULT_SSH_HOST unreachable; re-run 'note sync-unpair $peer' when online to update vault." >&2
        fi

        if [[ "$peer_name" == "$DECK_SSH_HOST" || "$peer" == "$DECK_SSH_HOST" ]]; then
          if ssh -o BatchMode=yes -o ConnectTimeout=5 "$DECK_SSH_HOST" true 2>/dev/null; then
            echo "==> Removing notes folder share on $DECK_SSH_HOST (preserving ~/Sync/steamdeck)..."
            # shellcheck disable=SC2029
            ssh "$DECK_SSH_HOST" "bash -s -- '$folder_id' '$delete_remote'" <<'REMOTE_EOF'
      set -euo pipefail
      FOLDER_ID="$1"
      DELETE_REMOTE="$2"
      ST="$HOME/.local/bin/syncthing"
      if [[ -x "$ST" ]]; then
        if "$ST" cli config folders list | grep -Fqx "$FOLDER_ID"; then
          "$ST" cli config folders "$FOLDER_ID" delete >/dev/null
          echo "  Removed folder '$FOLDER_ID' from Steam Deck Syncthing config."
        else
          echo "  Folder '$FOLDER_ID' already absent from Steam Deck Syncthing config."
        fi
        # Double-check Syncthing no longer tracks ~/Sync/notes before deleting local copy.
        if [[ "$DELETE_REMOTE" -eq 1 ]]; then
          if "$ST" cli config folders list | grep -Fqx "$FOLDER_ID"; then
            echo "Error: refusing to delete ~/Sync/notes because Syncthing still lists '$FOLDER_ID'." >&2
            exit 1
          fi
          if [[ -d "$HOME/Sync/notes" ]]; then
            rm -rf "$HOME/Sync/notes"
            echo "  Deleted local ~/Sync/notes on Steam Deck."
          else
            echo "  ~/Sync/notes already absent on Steam Deck."
          fi
        fi
      fi
      REMOTE_EOF
          else
            echo "Note: $DECK_SSH_HOST is currently offline. Access is already revoked on $LOCAL_HOST/vault;"
            if [[ "$delete_remote" -eq 1 ]]; then
              echo "      re-run 'note sync-unpair $DECK_SSH_HOST --delete-remote-folder' once $DECK_SSH_HOST is awake to clean up its local ~/Sync/notes copy."
            fi
          fi
        fi
      }

      cmd_sync_status() {
        local cfg conns
        cfg="$(syncthing cli config dump-json)"
        conns="$(syncthing cli show connections)"
        printf '%s\n' "$cfg" | jq -r --arg p "$VAULT_DIR" --argjson conns "$conns" '
          (.devices | map({ (.deviceID): .name }) | add) as $names
          | (.folders[] | select(.path == "~/Sync/notes" or .path == $p or .id == "notes")) as $f
          | "Folder: \($f.id) (\($f.path))",
            "Peers:",
            ($f.devices[] | .deviceID as $id |
              "  - \($names[$id] // $id) [\($id[0:12])...]: \(if ($conns.connections[$id].connected // false) then "connected (\($conns.connections[$id].address))" else "disconnected" end)")
        '
      }

      cmd="''${1:-}"
      if [[ -z "$cmd" || "$cmd" == "-h" || "$cmd" == "--help" ]]; then
        usage
        exit 0
      fi
      shift

      case "$cmd" in
        idea)        cmd_idea "$@" ;;
        project)     cmd_project "$@" ;;
        learn)       cmd_learn "$@" ;;
        daily)       cmd_daily "$@" ;;
        weekly)      cmd_weekly "$@" ;;
        chores)      cmd_chores ;;
        inbox)       cmd_inbox ;;
        search)      cmd_search "$@" ;;
        open)        cmd_open ;;
        sync-pair)   cmd_sync_pair "$@" ;;
        sync-unpair) cmd_sync_unpair "$@" ;;
        sync-status) cmd_sync_status ;;
        *)
          echo "Unknown command: $cmd (use 'note --help')" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  programs.obsidian = {
    enable = true;
    cli.enable = true;

    vaults.notes = {
      enable = true;
      target = vaultRelPath;
      settings = {
        app = {
          vimMode = true;
          livePreview = true;
          defaultViewMode = "source";
          strictLineBreaks = false;
          showLineNumber = true;
          readableLineLength = true;
          newFileLocation = "folder";
          newFileFolderPath = "00-Inbox";
          attachmentFolderPath = "attachments";
          useMarkdownLinks = false;
          alwaysUpdateLinks = true;
          promptDelete = false;
        };

        appearance = {
          theme = "obsidian";
          accentColor = "#89b4fa";
          interfaceFontFamily = "Inter";
          textFontFamily = "Inter";
          monospaceFontFamily = "JetBrainsMono Nerd Font";
          baseFontSize = 16;
          showViewHeader = true;
        };

        cssSnippets = [
          {
            name = "catppuccin-mocha";
            enable = true;
            text = catppuccinMochaCss;
          }
        ];

        corePlugins = [
          "file-explorer"
          "global-search"
          "switcher"
          "graph"
          "backlink"
          "outgoing-link"
          "tag-pane"
          "properties"
          "page-preview"
          "note-composer"
          "command-palette"
          "slash-command"
          "outline"
          "word-count"
          "file-recovery"
          "bookmarks"
          "canvas"
          "bases"
          "footnotes"
          "editor-status"
          {
            name = "daily-notes";
            settings = {
              folder = "Daily";
              format = "YYYY-MM-DD";
              template = "Templates/Daily";
              autorun = false;
            };
          }
          {
            name = "templates";
            settings = {
              folder = "Templates";
              dateFormat = "YYYY-MM-DD";
              timeFormat = "HH:mm";
            };
          }
        ];

        hotkeys = {
          "daily-notes" = [
            {
              modifiers = [
                "Mod"
                "Shift"
              ];
              key = "D";
            }
          ];
          "templates:insert-template" = [
            {
              modifiers = [ "Alt" ];
              key = "T";
            }
          ];
          "global-search:open" = [
            {
              modifiers = [
                "Mod"
                "Shift"
              ];
              key = "F";
            }
          ];
        };
      };
    };
  };

  home = {
    packages = [ noteCli ];

    # Non-destructive vault initialization: seed folder structure, .stignore,
    # Home dashboard, Bases views, and templates as regular files so Syncthing
    # syncs them cleanly to vault & Pixel without overwriting user edits.
    activation.initObsidianVault = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      vault="${vaultDir}"
      run mkdir -p \
        "$vault/00-Inbox" \
        "$vault/10-Projects" \
        "$vault/20-Learnings" \
        "$vault/30-Areas" \
        "$vault/40-Archive" \
        "$vault/Daily" \
        "$vault/Weekly" \
        "$vault/Templates" \
        "$vault/attachments"

      seed_file() {
        local src="$1"
        local dst="$2"
        if [ ! -e "$dst" ]; then
          run install -m 644 "$src" "$dst"
        fi
      }

      seed_file "${stignoreSeed}" "$vault/.stignore"
      seed_file "${homeMdSeed}" "$vault/Home.md"
      seed_file "${dashboardsBaseSeed}" "$vault/Dashboards.base"
      seed_file "${houseAreaSeed}" "$vault/30-Areas/House.md"
      seed_file "${templateIdeaSeed}" "$vault/Templates/Idea.md"
      seed_file "${templateProjectSeed}" "$vault/Templates/Project.md"
      seed_file "${templateLearningSeed}" "$vault/Templates/Learning.md"
      seed_file "${templateAreaSeed}" "$vault/Templates/Area.md"
      seed_file "${templateDailySeed}" "$vault/Templates/Daily.md"
      seed_file "${templateWeeklySeed}" "$vault/Templates/Weekly.md"
    '';
  };

  xdg.dataFile."zsh/site-functions/_note".text = ''
    #compdef note

    local -a commands
    commands=(
      'idea:Create an idea note in 00-Inbox/ (or --quick save)'
      'project:Create a project note in 10-Projects/'
      'learn:Create a learning note in 20-Learnings/'
      "daily:Open today's daily note or append a quick capture bullet"
      "weekly:Open this week's weekly note or append a weekly task"
      "chores:Show today's unchecked house chores"
      'inbox:List untriaged notes in 00-Inbox/'
      'search:Fuzzy-search vault contents with ripgrep + fzf + bat'
      'open:Launch Obsidian directly to the notes vault'
      'sync-pair:Pair ~/Sync/notes over Tailscale-only Syncthing with vault, pixel, or tablet'
      'sync-unpair:Revoke a peer from ~/Sync/notes on hsiq and vault'
      'sync-status:Show Syncthing folder and peer connection status for ~/Sync/notes'
    )

    if (( CURRENT == 2 )); then
      _describe 'note command' commands
      return
    fi

    case "$words[2]" in
      idea)
        _arguments '--quick[Save idea without opening editor]'
        ;;
      project)
        _arguments '--area=[Area name]:area:'
        ;;
      learn)
        _arguments \
          '--topic=[Topic or domain]:topic:' \
          '--source=[Source URL or reference]:source:'
        ;;
      sync-pair)
        local -a targets
        targets=(
          'vault:Pair ~/Sync/notes with always-on vault server over SSH'
          'pixel:Pair ~/Sync/notes with Pixel 9 Pro XL (pass Device ID)'
          'tablet:Pair ~/Sync/notes with Galaxy Tab S7+ (pass Device ID)'
        )
        if (( CURRENT == 3 )); then
          _describe 'sync-pair target' targets
        fi
        ;;
      sync-unpair)
        _arguments \
          '--delete-remote-folder[Also delete ~/Sync/notes on remote Steam Deck after unsharing]' \
          '1:peer:(steamdeck pixel-9-pro-xl tab-s7-de-hitalo)'
        ;;
    esac
  '';
}
