#!/usr/bin/env bash
set -euo pipefail

DEFAULT_DIRS="${HOME}/Projects:${HOME}/workspace:${HOME}/Code:${HOME}/work:${HOME}/dev:${HOME}/src:${HOME}/nixos:${HOME}/Sync/notes"
SELF_BIN="${TMUX_SESSIONIZER_BIN:-$0}"

FZF_THEME_OPTS=(
  "--height=100%"
  "--layout=reverse"
  "--border=rounded"
  "--margin=0,1"
  "--padding=0,1"
  "--info=inline-right"
  "--pointer=❯"
  "--marker=●"
  "--color=bg+:#313244,bg:#1E1E2E,spinner:#F5E0DC,hl:#F38BA8,fg:#CDD6F4,header:#F38BA8,info:#CBA6F7,pointer:#F5E0DC,marker:#B4BEFE,fg+:#CDD6F4,prompt:#CBA6F7,hl+:#F38BA8,selected-bg:#45475A,border:#6C7086,label:#CDD6F4"
)

usage() {
  cat <<'EOF'
Usage: tmux-sessionizer [OPTIONS] [PATH]
       ts [PATH]
       ta

Unified tmux project sessionizer and Antigravity (agy) conversation switcher.

Options:
  --projects             Start in project directories mode (default, same as `ts`)
  --agy                  Start in agy conversations mode (same as `ta`)
  --list-projects        Print tab-delimited project entries
  --list-agy             Print tab-delimited agy conversation entries
  --status-badge         Print compact tmux status-bar badge for open agy windows
  --preview KIND TARGET  Render fzf preview for a selected entry
  -h, --help             Show this help message

Environment:
  TMUX_SESSIONIZER_DIRS  Colon-separated search roots
                         (default: $HOME/Projects:$HOME/workspace:$HOME/Code:$HOME/work:$HOME/dev:$HOME/src:$HOME/nixos:$HOME/Sync/notes)

Interactive Keys (inside fzf):
  Enter                  Switch/create tmux session or open/resume agy window
  Ctrl-A                 Switch list to agy conversations
  Ctrl-P                 Switch list to project directories
EOF
}

shorten_home() {
  local p="$1"
  if [[ "$p" == "$HOME" ]]; then
    printf '~'
  elif [[ "$p" == "$HOME/"* ]]; then
    printf '%s/%s' '~' "${p#"$HOME/"}"
  else
    printf '%s' "$p"
  fi
}

expand_home() {
  local p="$1"
  case "$p" in
    '~')
      printf '%s' "$HOME"
      ;;
    '~'/*)
      printf '%s/%s' "$HOME" "${p:2}"
      ;;
    *)
      printf '%s' "$p"
      ;;
  esac
}

sanitize_session_name() {
  local raw="$1"
  local cleaned
  cleaned="$(printf '%s' "$raw" | sed -E 's/[^a-zA-Z0-9_-]+/_/g; s/^_+//; s/_+$//')"
  printf '%s' "${cleaned:-session}"
}

slugify_window() {
  local raw="$1"
  local fallback="$2"
  local slug
  slug="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-18 | sed -E 's/-+$//')"
  if [[ -n "$slug" ]]; then
    printf '%s' "$slug"
  else
    printf '%s' "$fallback"
  fi
}

list_projects() {
  declare -A seen_paths=()

  # 1. Currently running tmux sessions
  local s_name s_wins s_path short_p
  while IFS=$'\t' read -r s_name s_wins s_path; do
    [[ -n "$s_name" ]] || continue
    if [[ -n "$s_path" ]]; then
      s_path="${s_path%/}"
      seen_paths["$s_path"]=1
      short_p="$(shorten_home "$s_path")"
    else
      short_p=""
    fi
    printf 'session\t[session] %-22s (%sw)  %s\t%s\n' "$s_name" "$s_wins" "$short_p" "$s_name"
  done < <(tmux list-sessions -F $'#{session_name}\t#{session_windows}\t#{pane_current_path}' 2>/dev/null || true)

  # 2. Configured project directories (TMUX_SESSIONIZER_DIRS)
  local dirs_spec="${TMUX_SESSIONIZER_DIRS:-$DEFAULT_DIRS}"
  local -a roots=()
  IFS=':' read -r -a roots <<<"$dirs_spec"

  local raw_root root sub
  for raw_root in "${roots[@]}"; do
    [[ -n "$raw_root" ]] || continue
    root="$(expand_home "$raw_root")"
    root="${root%/}"
    [[ -d "$root" ]] || continue

    if [[ -e "$root/.git" || -d "$root/.obsidian" || -f "$root/flake.nix" ]]; then
      if [[ -z "${seen_paths["$root"]+x}" ]]; then
        seen_paths["$root"]=1
        short_p="$(shorten_home "$root")"
        printf 'dir\t[project] %s\t%s\n' "$short_p" "$root"
      fi
    else
      while IFS= read -r sub; do
        sub="${sub%/}"
        [[ -d "$sub" ]] || continue
        if [[ -z "${seen_paths["$sub"]+x}" ]]; then
          seen_paths["$sub"]=1
          short_p="$(shorten_home "$sub")"
          printf 'dir\t[project] %s\t%s\n' "$short_p" "$sub"
        fi
      done < <(fd --type d --max-depth 1 --absolute-path . "$root" 2>/dev/null | sort || true)
    fi
  done

  # 3. Frecent directories from zoxide (optional)
  if command -v zoxide >/dev/null 2>&1; then
    local zdir
    while IFS= read -r zdir; do
      zdir="${zdir%/}"
      [[ -d "$zdir" ]] || continue
      if [[ -z "${seen_paths["$zdir"]+x}" ]]; then
        seen_paths["$zdir"]=1
        short_p="$(shorten_home "$zdir")"
        printf 'dir\t[zoxide]  %s\t%s\n' "$short_p" "$zdir"
      fi
    done < <(zoxide query -l 2>/dev/null || true)
  fi
}

status_badge() {
  local count=0
  local cid
  while IFS= read -r cid; do
    [[ -n "$cid" ]] || continue
    count=$((count + 1))
  done < <(tmux list-windows -a -F '#{@agy_conv_id}' 2>/dev/null || true)

  if [[ "$count" -gt 0 ]]; then
    printf '#[fg=#1e1e2e,bg=#cba6f7,bold] agy:%d #[default]' "$count"
  fi
}

list_agy() {
  if ! command -v agy >/dev/null 2>&1; then
    printf 'noop\t[info] agy CLI not found on PATH — press Ctrl-P for projects\tmissing\n'
    return 0
  fi

  declare -A open_map=()
  local cid loc
  while IFS=$'\t' read -r cid loc; do
    [[ -n "$cid" ]] || continue
    open_map["$cid"]="$loc"
  done < <(tmux list-windows -a -F $'#{@agy_conv_id}\t#{session_name}:#{window_index}' 2>/dev/null || true)

  printf 'agy-new\t[+] New agy conversation in current session\tnew\n'
  printf 'agy-view\t[@] Open agy agentview (all conversations)\tview\n'
  printf 'agy-needs\t[@] Open agy agentview --needs-you\tneeds\n'

  local id size modified status title badge
  while IFS=$'\t' read -r id size modified status title; do
    [[ -n "$id" ]] || continue
    if [[ -n "${open_map["$id"]+x}" ]]; then
      badge="[open:${open_map["$id"]}]"
    else
      badge="[${status}]"
    fi
    printf 'agy-conv\t%-14s %s  %s  (%s)\t%s\t%s\t%s\t%s\t%s\n' \
      "$badge" "$modified" "$title" "$size" "$id" "$status" "$modified" "$size" "$title"
  done < <(
    agy conversations list --sort age --limit 0 2>/dev/null \
      | awk '
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[[:space:]]+/ {
            id = $1
            size = $2 " " $3
            modified = $4 " " $5
            status = $6
            title = ""
            for (i = 7; i <= NF; i++) {
              title = title (i > 7 ? " " : "") $i
            }
            if (title == "") title = "(untitled)"
            printf "%s\t%s\t%s\t%s\t%s\n", id, size, modified, status, title
          }
        ' \
      | tac
  )
}

preview_item() {
  local kind="${1:-}"
  local target="${2:-}"
  local status="${3:-}"
  local modified="${4:-}"
  local size="${5:-}"
  local title="${6:-}"

  case "$kind" in
    session)
      printf 'Tmux Session: %s\n\n' "$target"
      printf 'Windows:\n'
      tmux list-windows -t "=$target" -F '  #{window_index}: #{window_name} [#{pane_current_command}]  #{pane_current_path}' 2>/dev/null || true
      local spath
      spath="$(tmux display-message -p -t "=$target" '#{pane_current_path}' 2>/dev/null || true)"
      if [[ -n "$spath" && -d "$spath" && -e "$spath/.git" ]] && command -v git >/dev/null 2>&1; then
        printf '\nGit (%s):\n' "$(git -C "$spath" rev-parse --abbrev-ref HEAD 2>/dev/null || printf 'detached')"
        git -C "$spath" status --short 2>/dev/null | head -n 15 || true
      fi
      ;;
    dir)
      printf 'Directory: %s\n' "$(shorten_home "$target")"
      if [[ -d "$target" ]]; then
        if [[ -e "$target/.git" ]] && command -v git >/dev/null 2>&1; then
          printf 'Git branch: %s\n' "$(git -C "$target" rev-parse --abbrev-ref HEAD 2>/dev/null || printf 'detached')"
          local gst
          gst="$(git -C "$target" status --short 2>/dev/null | head -n 10 || true)"
          if [[ -n "$gst" ]]; then
            printf '\nChanges:\n%s\n' "$gst"
          fi
        fi
        printf '\nContents:\n'
        fd --max-depth 1 --hidden --exclude .git --base-directory "$target" 2>/dev/null | sort | head -n 25 || true
      fi
      ;;
    agy-new)
      printf 'Start a fresh Antigravity (agy) conversation\n\n'
      printf 'Opens a new tmux window (agy:new) rooted at the active pane directory.\n'
      ;;
    agy-view)
      printf 'Antigravity Agent View\n\n'
      printf 'Opens agy agentview in a dedicated tmux window (agy:view).\n'
      ;;
    agy-needs)
      printf 'Antigravity Agent View (Needs You)\n\n'
      printf 'Opens agy agentview --needs-you showing conversations waiting on you.\n'
      ;;
    agy-conv)
      printf 'Conversation: %s\n' "${title:-"(untitled)"}"
      printf 'ID:           %s\n' "$target"
      printf 'Status:       %s\n' "$status"
      printf 'Modified:     %s\n' "$modified"
      printf 'Size:         %s\n' "$size"
      local existing
      existing="$(tmux list-windows -a -F $'#{@agy_conv_id}\t#{session_name}:#{window_index} (#{window_name})' 2>/dev/null | awk -F'\t' -v id="$target" '$1 == id { print $2; exit }' || true)"
      if [[ -n "$existing" ]]; then
        printf '\nTmux Window:  Already open at %s (Enter jumps to it)\n' "$existing"
      else
        printf '\nTmux Window:  Not open (Enter launches agy --resume in a new window)\n'
      fi
      ;;
    noop)
      printf 'Antigravity CLI (agy) is not installed on this machine.\n'
      printf 'Press Ctrl-P to switch back to project directories.\n'
      ;;
    *)
      printf '%s\n' "$target"
      ;;
  esac
}

switch_to_session() {
  local session_name="$1"
  if [[ -n "${TMUX:-}" ]]; then
    tmux switch-client -t "=$session_name"
  else
    tmux attach-session -t "=$session_name"
  fi
}

open_project_dir() {
  local dir
  dir="$(expand_home "$1")"
  dir="${dir%/}"
  if [[ ! -d "$dir" ]]; then
    echo "Error: directory not found: $dir" >&2
    exit 1
  fi

  local session_name
  session_name="$(sanitize_session_name "$(basename "$dir")")"
  if ! tmux has-session -t "=$session_name" 2>/dev/null; then
    tmux new-session -ds "$session_name" -c "$dir"
  fi
  switch_to_session "$session_name"
}

jump_to_existing_agy_window() {
  local tag_id="$1"
  local existing sess win
  existing="$(tmux list-windows -a -F $'#{@agy_conv_id}\t#{session_name}\t#{window_id}' 2>/dev/null | awk -F'\t' -v id="$tag_id" '$1 == id { print $2 "\t" $3; exit }' || true)"
  if [[ -n "$existing" ]]; then
    sess="${existing%%$'\t'*}"
    win="${existing#*$'\t'}"
    tmux select-window -t "$win"
    switch_to_session "$sess"
    return 0
  fi
  return 1
}

ensure_target_session_and_cwd() {
  if [[ -n "${TMUX:-}" ]]; then
    TARGET_SESSION="$(tmux display-message -p '#{session_name}')"
    TARGET_CWD="$(tmux display-message -p '#{pane_current_path}')"
  else
    TARGET_SESSION="main"
    TARGET_CWD="$PWD"
    if ! tmux has-session -t "=$TARGET_SESSION" 2>/dev/null; then
      tmux new-session -ds "$TARGET_SESSION" -c "$TARGET_CWD"
    fi
  fi
}

open_agy_action() {
  local kind="$1"
  local target="$2"
  local title="${3:-}"

  if ! command -v agy >/dev/null 2>&1; then
    echo "Error: agy CLI not found on PATH" >&2
    exit 1
  fi

  local win_name tag_id
  local -a agy_args=()

  case "$kind" in
    agy-conv)
      tag_id="$target"
      if jump_to_existing_agy_window "$tag_id"; then
        return 0
      fi
      win_name="agy:$(slugify_window "$title" "${target:0:8}")"
      agy_args=(--resume "$target")
      ;;
    agy-new)
      tag_id=""
      win_name="agy:new"
      agy_args=()
      ;;
    agy-view)
      tag_id="__agentview__"
      if jump_to_existing_agy_window "$tag_id"; then
        return 0
      fi
      win_name="agy:view"
      agy_args=(agentview)
      ;;
    agy-needs)
      tag_id="__agentview_needs__"
      if jump_to_existing_agy_window "$tag_id"; then
        return 0
      fi
      win_name="agy:needs"
      agy_args=(agentview --needs-you)
      ;;
    *)
      return 0
      ;;
  esac

  TARGET_SESSION=""
  TARGET_CWD=""
  ensure_target_session_and_cwd

  # shellcheck disable=SC2016
  local runner='agy "$@" || { code=$?; echo ""; echo "agy exited with status $code (press Enter to close)"; read -r _; }'
  local new_win_id
  new_win_id="$(tmux new-window -P -F '#{window_id}' -t "=$TARGET_SESSION:" -c "$TARGET_CWD" -n "$win_name" bash -lc "$runner" _ "${agy_args[@]}")"
  if [[ -n "$tag_id" ]]; then
    tmux set-window-option -t "$new_win_id" @agy_conv_id "$tag_id"
  fi
  if [[ -z "${TMUX:-}" ]]; then
    tmux attach-session -t "=$TARGET_SESSION"
  fi
}

run_interactive() {
  local mode="$1"
  local prompt header list_cmd
  if [[ "$mode" == "agy" ]]; then
    prompt="agy ❯ "
    header="Enter: open/resume | Ctrl-P: projects | Esc: close"
    list_cmd="--list-agy"
  else
    prompt="projects ❯ "
    header="Enter: switch/create | Ctrl-A: agy conversations | Esc: close"
    list_cmd="--list-projects"
  fi

  local self_quoted
  printf -v self_quoted '%q' "$SELF_BIN"

  local selection
  selection="$(
    "$SELF_BIN" "$list_cmd" | fzf \
      "${FZF_THEME_OPTS[@]}" \
      --delimiter=$'\t' \
      --with-nth=2 \
      --prompt="$prompt" \
      --header="$header" \
      --preview="$self_quoted --preview {1} {3} {4} {5} {6} {7}" \
      --preview-window="right:45%:wrap" \
      --bind="ctrl-a:change-prompt(agy ❯ )+change-header(Enter: open/resume | Ctrl-P: projects | Esc: close)+reload($self_quoted --list-agy)" \
      --bind="ctrl-p:change-prompt(projects ❯ )+change-header(Enter: switch/create | Ctrl-A: agy conversations | Esc: close)+reload($self_quoted --list-projects)" \
      || true
  )"

  [[ -n "$selection" ]] || return 0

  local kind _display target _status _modified _size title
  IFS=$'\t' read -r kind _display target _status _modified _size title <<<"$selection"

  case "$kind" in
    session)
      switch_to_session "$target"
      ;;
    dir)
      open_project_dir "$target"
      ;;
    agy-conv | agy-new | agy-view | agy-needs)
      open_agy_action "$kind" "$target" "$title"
      ;;
    noop | "")
      return 0
      ;;
  esac
}

main() {
  local mode="projects"
  local direct_path=""

  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
    --list-projects)
      list_projects
      exit 0
      ;;
    --list-agy)
      list_agy
      exit 0
      ;;
    --status-badge)
      status_badge
      exit 0
      ;;
    --preview)
      shift
      preview_item "$@"
      exit 0
      ;;
    --agy)
      mode="agy"
      shift
      ;;
    --projects)
      mode="projects"
      shift
      ;;
    -*)
      echo "Unknown option: $1 (use --help)" >&2
      exit 1
      ;;
  esac

  if [[ $# -gt 0 ]]; then
    direct_path="$1"
    open_project_dir "$direct_path"
    exit 0
  fi

  run_interactive "$mode"
}

main "$@"
