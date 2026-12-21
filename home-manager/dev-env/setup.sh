#!/usr/bin/env bash
set -euo pipefail

SHELL_SHARE="${HSIQ_SHELL_SHARE:?HSIQ_SHELL_SHARE must be set}"
GITCONFIG_SHARED="${HSIQ_GITCONFIG_SHARED:?HSIQ_GITCONFIG_SHARED must be set}"
GITIGNORE_GLOBAL="${HSIQ_GITIGNORE_GLOBAL:?HSIQ_GITIGNORE_GLOBAL must be set}"
LAZYGIT_CONFIG="${HSIQ_LAZYGIT_CONFIG:?HSIQ_LAZYGIT_CONFIG must be set}"
KITTY_SYNC="${HSIQ_KITTY_SYNC:?HSIQ_KITTY_SYNC must be set}"
FONTS_DIR="${HSIQ_FONTS_DIR:?HSIQ_FONTS_DIR must be set}"

XDG_CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
MARKER_START="# >>> hsiq-dev-env >>>"
MARKER_END="# <<< hsiq-dev-env <<<"
CAPS_PLIST="$HOME/Library/LaunchAgents/com.hsiq.caps-to-ctrl.plist"

DRY_RUN=0
FORCE=0
INSTALL_ZSHRC=1
ZSHRC_TARGET=""
INSTALL_KITTY=1
INSTALL_GIT=1
INSTALL_FONTS="auto"
DO_STATUS=0
DO_CAPS=""

usage() {
  cat <<'EOF'
Usage: dev-env-setup [OPTIONS]

Bootstrap or sync the portable hsiq terminal/shell experience (Zsh + Powerlevel10k,
Catppuccin Mocha configs for kitty/bat/btop/yazi/lazygit, local-only atuin, shared
identity-free Git UX, and JetBrainsMono Nerd Font on macOS).

Options:
  --dry-run             Show planned actions without modifying files
  --status              Inspect current installation status
  --force               Overwrite existing user configs (still backs up first)
  --zshrc PATH          Write the shell hook into PATH instead of ~/.zshrc
  --no-zshrc            Skip modifying any Zsh rc file
  --no-kitty            Skip installing ~/.config/kitty/kitty.conf
  --no-git              Skip adding shared Git UX include to ~/.gitconfig
  --no-fonts            Skip installing JetBrainsMono Nerd Font
  --install-fonts       Install JetBrainsMono Nerd Font (default on macOS; opt-in on Linux)
  --caps-to-ctrl        (macOS) Install user LaunchAgent mapping Caps Lock -> Ctrl via hidutil
  --undo-caps-to-ctrl   (macOS) Remove Caps Lock -> Ctrl LaunchAgent and reset mapping
  -h, --help            Show this help message
EOF
}

log() {
  printf '%s\n' "$*"
}

install_file() {
  local src="$1"
  local dst="$2"
  local preserve_existing="${3:-0}"

  if [[ -L "$dst" && "$FORCE" -eq 0 ]]; then
    log "  [skip]    $dst (symlinked, likely managed by Home Manager; pass --force to replace)"
    return 0
  fi

  if [[ "$preserve_existing" -eq 1 && -e "$dst" && "$FORCE" -eq 0 ]]; then
    log "  [keep]    $dst (already exists; pass --force to overwrite)"
    return 0
  fi

  if [[ -f "$dst" && ! -L "$dst" ]] && cmp -s "$src" "$dst"; then
    log "  [ok]      $dst (up to date)"
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] install $dst"
    return 0
  fi

  mkdir -p "$(dirname "$dst")"
  if [[ -e "$dst" && ! -L "$dst" ]]; then
    local backup
    backup="$dst.bak.$(date +%Y%m%d%H%M%S)"
    cp "$dst" "$backup"
    log "  [backup]  $backup"
  fi
  rm -f "$dst"
  install -m 0644 "$src" "$dst"
  log "  [write]   $dst"
}

is_readonly_or_symlink() {
  local p="$1"
  [[ -L "$p" ]] || { [[ -e "$p" ]] && [[ ! -w "$p" ]]; }
}

resolve_zshrc_target() {
  if [[ -n "$ZSHRC_TARGET" ]]; then
    printf '%s' "$ZSHRC_TARGET"
    return 0
  fi

  local default_rc="$HOME/.zshrc"
  if ! is_readonly_or_symlink "$default_rc"; then
    printf '%s' "$default_rc"
    return 0
  fi

  # If ~/.zshrc is managed (symlinked/read-only), detect a sourced user file like ~/.zshrc.mine
  if [[ -r "$default_rc" ]]; then
    local candidate
    for candidate in ".zshrc.mine" ".zshrc.user" ".zshrc.custom"; do
      if grep -Fq "$candidate" "$default_rc" 2>/dev/null; then
        printf '%s/%s' "$HOME" "$candidate"
        return 0
      fi
    done
  fi

  printf ''
}

sync_zshrc_hook() {
  if [[ "$INSTALL_ZSHRC" -eq 0 ]]; then
    return 0
  fi

  local zshrc
  zshrc="$(resolve_zshrc_target)"
  if [[ -z "$zshrc" ]] || is_readonly_or_symlink "$zshrc"; then
    log "  [skip]    ~/.zshrc is symlinked or read-only (likely managed by Home Manager/nix-darwin)"
    log "            Pass --zshrc <writable-file> or add this line to your managed Zsh config:"
    log "            [[ -r \"\$HOME/.nix-profile/share/hsiq-shell/init.zsh\" ]] && source \"\$HOME/.nix-profile/share/hsiq-shell/init.zsh\""
    return 0
  fi

  if [[ "$zshrc" != "$HOME/.zshrc" && -z "$ZSHRC_TARGET" ]]; then
    log "  [auto]    ~/.zshrc is symlinked/read-only; targeting $zshrc"
  fi

  local block
  block="$(cat <<'EOF'
# >>> hsiq-dev-env >>>
for _hsiq_init in \
  "$HOME/.nix-profile/share/hsiq-shell/init.zsh" \
  "$HOME/.local/state/nix/profiles/profile/share/hsiq-shell/init.zsh" \
  "/etc/profiles/per-user/$USER/share/hsiq-shell/init.zsh" \
  "/nix/var/nix/profiles/default/share/hsiq-shell/init.zsh"; do
  if [[ -r "$_hsiq_init" ]]; then
    source "$_hsiq_init"
    break
  fi
done
unset _hsiq_init
# <<< hsiq-dev-env <<<
EOF
)"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] ensure hsiq-dev-env hook in $zshrc"
    return 0
  fi

  mkdir -p "$(dirname "$zshrc")"
  touch "$zshrc"
  local tmp
  tmp="$(mktemp)"
  awk -v start="$MARKER_START" -v end="$MARKER_END" '
    $0 == start { skip = 1; next }
    $0 == end { skip = 0; next }
    !skip { print }
  ' "$zshrc" >"$tmp"

  if [[ -s "$tmp" ]]; then
    printf '\n' >>"$tmp"
  fi
  printf '%s\n' "$block" >>"$tmp"

  if cmp -s "$tmp" "$zshrc"; then
    rm -f "$tmp"
    log "  [ok]      $zshrc hook (up to date)"
  else
    mv "$tmp" "$zshrc"
    log "  [write]   $zshrc hook"
  fi
}

seed_zshrc_local() {
  local local_rc="$HOME/.zshrc.local"
  if [[ -e "$local_rc" ]]; then
    log "  [ok]      $local_rc (preserved)"
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] seed $local_rc"
    return 0
  fi

  cat <<'EOF' >"$local_rc"
# Machine-local Zsh overrides (sourced before tmux auto-attach; never overwritten by dev-env-setup)
# Examples:
#   export TMUX_SESSIONIZER_DIRS="$HOME/Code:$HOME/work:$HOME/Projects"
#   export NO_TMUX=1
EOF
  log "  [seed]    $local_rc"
}

sync_git_include() {
  local target_cfg="$XDG_CFG/hsiq-dev/gitconfig"
  local target_ign="$XDG_CFG/hsiq-dev/gitignore"
  install_file "$GITCONFIG_SHARED" "$target_cfg"
  install_file "$GITIGNORE_GLOBAL" "$target_ign"

  local existing
  existing="$(git config --global --get-all include.path 2>/dev/null || true)"
  if printf '%s\n' "$existing" | grep -Fxq "$target_cfg"; then
    log "  [ok]      ~/.gitconfig include.path -> $target_cfg"
    return 0
  fi

  local git_global="$HOME/.gitconfig"
  if is_readonly_or_symlink "$git_global"; then
    log "  [skip]    $git_global is symlinked/read-only (add manually: [include] path = $target_cfg)"
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] git config --global --add include.path $target_cfg"
    return 0
  fi

  git config --global --add include.path "$target_cfg"
  log "  [write]   ~/.gitconfig include.path -> $target_cfg (identity/signing untouched)"
}

install_fonts() {
  local os
  os="$(uname -s)"
  local should_install=0
  case "$INSTALL_FONTS" in
    yes) should_install=1 ;;
    no) should_install=0 ;;
    auto)
      if [[ "$os" == "Darwin" ]]; then
        should_install=1
      fi
      ;;
  esac

  if [[ "$should_install" -eq 0 ]]; then
    return 0
  fi

  local dst_dir
  if [[ "$os" == "Darwin" ]]; then
    dst_dir="$HOME/Library/Fonts"
  else
    dst_dir="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/JetBrainsMonoNerdFont"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] copy JetBrainsMonoNerdFontMono-*.ttf -> $dst_dir"
    return 0
  fi

  mkdir -p "$dst_dir"
  local copied=0
  local f base
  for f in "$FONTS_DIR"/JetBrainsMonoNerdFontMono-*.ttf; do
    [[ -f "$f" ]] || continue
    base="$(basename "$f")"
    if [[ ! -f "$dst_dir/$base" ]] || ! cmp -s "$f" "$dst_dir/$base"; then
      install -m 0644 "$f" "$dst_dir/$base"
      copied=$((copied + 1))
    fi
  done

  if [[ "$copied" -gt 0 ]]; then
    log "  [write]   installed $copied JetBrainsMono Nerd Font Mono files into $dst_dir"
    if [[ "$os" != "Darwin" ]] && command -v fc-cache >/dev/null 2>&1; then
      fc-cache -f "$dst_dir" >/dev/null 2>&1 || true
    fi
  else
    log "  [ok]      JetBrainsMono Nerd Font Mono already up to date in $dst_dir"
  fi
}

setup_caps_to_ctrl() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    log "Note: --caps-to-ctrl is macOS-only (NixOS/Plasma configures Caps Lock -> Ctrl via xkb)."
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] write $CAPS_PLIST and apply hidutil Caps Lock -> Ctrl mapping"
    return 0
  fi

  mkdir -p "$(dirname "$CAPS_PLIST")"
  cat <<'EOF' >"$CAPS_PLIST"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.hsiq.caps-to-ctrl</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/hidutil</string>
    <string>property</string>
    <string>--set</string>
    <string>{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x7000000E0}]}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
EOF
  launchctl unload "$CAPS_PLIST" >/dev/null 2>&1 || true
  launchctl load "$CAPS_PLIST" >/dev/null 2>&1 || true
  /usr/bin/hidutil property --set '{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x7000000E0}]}' >/dev/null
  log "  [write]   enabled Caps Lock -> Ctrl via $CAPS_PLIST"
}

undo_caps_to_ctrl() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    log "Note: --undo-caps-to-ctrl is macOS-only."
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "  [dry-run] remove $CAPS_PLIST and reset hidutil UserKeyMapping"
    return 0
  fi

  if [[ -f "$CAPS_PLIST" ]]; then
    launchctl unload "$CAPS_PLIST" >/dev/null 2>&1 || true
    rm -f "$CAPS_PLIST"
  fi
  /usr/bin/hidutil property --set '{"UserKeyMapping":[]}' >/dev/null
  log "  [write]   removed Caps Lock -> Ctrl mapping"
}

show_status() {
  log "hsiq dev-env status:"
  local hook_found=""
  local rc_check
  for rc_check in "$ZSHRC_TARGET" "$HOME/.zshrc" "$HOME/.zshrc.mine" "$HOME/.zshrc.user" "$HOME/.zshrc.custom"; do
    [[ -n "$rc_check" && -f "$rc_check" ]] || continue
    if grep -Fq "$MARKER_START" "$rc_check" 2>/dev/null; then
      hook_found="$rc_check"
      break
    fi
  done
  if [[ -n "$hook_found" ]]; then
    log "  zshrc hook:       installed ($hook_found)"
  else
    log "  zshrc hook:       not installed"
  fi

  local f
  for f in \
    "$XDG_CFG/kitty/kitty.conf" \
    "$XDG_CFG/bat/config" \
    "$XDG_CFG/btop/btop.conf" \
    "$XDG_CFG/yazi/theme.toml" \
    "$XDG_CFG/lazygit/config.yml" \
    "$XDG_CFG/atuin/config.toml" \
    "$XDG_CFG/hsiq-dev/gitconfig"; do
    if [[ -e "$f" ]]; then
      log "  config:           present ($f)"
    else
      log "  config:           missing ($f)"
    fi
  done

  local git_inc
  git_inc="$(git config --global --get-all include.path 2>/dev/null || true)"
  if printf '%s\n' "$git_inc" | grep -Fxq "$XDG_CFG/hsiq-dev/gitconfig"; then
    log "  git include:      active"
  else
    log "  git include:      not configured"
  fi

  local git_email
  git_email="$(git config --global user.email 2>/dev/null || true)"
  if [[ -n "$git_email" ]]; then
    log "  git user.email:   $git_email (local)"
  else
    log "  git user.email:   unset (set locally with: git config --global user.email ...)"
  fi

  local missing_tools=()
  local tool
  for tool in nvim tmux tmux-sessionizer fzf zoxide atuin delta lazygit yazi eza bat; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      missing_tools+=("$tool")
    fi
  done
  if [[ "${#missing_tools[@]}" -eq 0 ]]; then
    log "  core CLI tools:   all present on PATH"
  else
    log "  core CLI tools:   missing (${missing_tools[*]})"
  fi

  if [[ -n "${NIX_SSL_CERT_FILE:-}" && ! -r "${NIX_SSL_CERT_FILE}" ]]; then
    log "  TLS certs:        WARN NIX_SSL_CERT_FILE points to unreadable path (${NIX_SSL_CERT_FILE})"
  elif [[ -n "${SSL_CERT_FILE:-}" && ! -r "${SSL_CERT_FILE}" ]]; then
    log "  TLS certs:        WARN SSL_CERT_FILE points to unreadable path (${SSL_CERT_FILE})"
  else
    log "  TLS certs:        ok"
  fi

  if [[ "$(uname -s)" == "Darwin" ]]; then
    if compgen -G "$HOME/Library/Fonts/*JetBrainsMonoNerdFontMono*" >/dev/null 2>&1 \
      || compgen -G "/Library/Fonts/*JetBrainsMonoNerdFontMono*" >/dev/null 2>&1; then
      log "  font:             JetBrainsMono Nerd Font Mono installed"
    else
      log "  font:             missing (run: dev-env-setup --install-fonts)"
    fi

    if [[ -d "/Applications/kitty.app" || -d "/Applications/Kitty.app" \
       || -d "$HOME/Applications/kitty.app" || -d "$HOME/Applications/Kitty.app" ]]; then
      log "  kitty.app:        present"
    elif command -v kitty >/dev/null 2>&1; then
      log "  kitty.app:        not found (using Nix kitty binary; optional: brew install --cask kitty)"
    else
      log "  kitty.app:        missing (install via: brew install --cask kitty)"
    fi

    if [[ -d "/opt/homebrew/bin" && ":$PATH:" != *":/opt/homebrew/bin:"* ]]; then
      log "  homebrew PATH:    /opt/homebrew/bin exists but is not on PATH (add to ~/.zshrc.local)"
    else
      log "  homebrew PATH:    ok"
    fi

    if [[ -f "$CAPS_PLIST" ]]; then
      log "  caps-to-ctrl:     enabled ($CAPS_PLIST)"
    else
      log "  caps-to-ctrl:     disabled"
    fi
  fi
}

main() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --status)
        DO_STATUS=1
        shift
        ;;
      --force)
        FORCE=1
        shift
        ;;
      --zshrc)
        [[ $# -ge 2 ]] || {
          echo "Error: --zshrc requires a path" >&2
          exit 1
        }
        ZSHRC_TARGET="$2"
        shift 2
        ;;
      --no-zshrc)
        INSTALL_ZSHRC=0
        shift
        ;;
      --no-kitty)
        INSTALL_KITTY=0
        shift
        ;;
      --no-git)
        INSTALL_GIT=0
        shift
        ;;
      --no-fonts)
        INSTALL_FONTS="no"
        shift
        ;;
      --install-fonts)
        INSTALL_FONTS="yes"
        shift
        ;;
      --caps-to-ctrl)
        DO_CAPS="enable"
        shift
        ;;
      --undo-caps-to-ctrl)
        DO_CAPS="disable"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        echo "Unknown option: $1 (use --help)" >&2
        exit 1
        ;;
    esac
  done

  if [[ "$DO_STATUS" -eq 1 ]]; then
    show_status
    exit 0
  fi

  if [[ "$DO_CAPS" == "enable" ]]; then
    setup_caps_to_ctrl
    exit 0
  elif [[ "$DO_CAPS" == "disable" ]]; then
    undo_caps_to_ctrl
    exit 0
  fi

  log "Syncing hsiq portable dev environment..."
  sync_zshrc_hook
  seed_zshrc_local

  if [[ "$INSTALL_KITTY" -eq 1 ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log "  [dry-run] kitty-sync-config --install"
    else
      local kitty_args=(--install)
      if [[ "$FORCE" -eq 1 ]]; then
        kitty_args+=(--force)
      fi
      "$KITTY_SYNC" "${kitty_args[@]}" | sed 's/^/  /'
    fi
  fi

  install_file "$SHELL_SHARE/bat/config" "$XDG_CFG/bat/config"
  install_file "$SHELL_SHARE/bat/themes/Catppuccin Mocha.tmTheme" "$XDG_CFG/bat/themes/Catppuccin Mocha.tmTheme"
  if [[ "$DRY_RUN" -eq 0 ]] && command -v bat >/dev/null 2>&1; then
    XDG_CONFIG_HOME="$XDG_CFG" bat cache --build >/dev/null 2>&1 || true
    log "  [ok]      bat theme cache rebuilt"
  fi

  install_file "$SHELL_SHARE/btop/btop.conf" "$XDG_CFG/btop/btop.conf"
  install_file "$SHELL_SHARE/btop/themes/catppuccin_mocha.theme" "$XDG_CFG/btop/themes/catppuccin_mocha.theme"
  install_file "$SHELL_SHARE/yazi/theme.toml" "$XDG_CFG/yazi/theme.toml"
  install_file "$LAZYGIT_CONFIG" "$XDG_CFG/lazygit/config.yml"
  install_file "$SHELL_SHARE/atuin/config.toml" "$XDG_CFG/atuin/config.toml" 1

  if [[ "$INSTALL_GIT" -eq 1 ]]; then
    sync_git_include
  fi

  install_fonts

  log ""
  log "Done! Open a new terminal (or run: exec zsh) to activate the unified shell."
  if [[ "$(uname -s)" == "Darwin" && ! -f "$CAPS_PLIST" ]]; then
    log "Optional macOS tip: map Caps Lock -> Ctrl with: dev-env-setup --caps-to-ctrl"
  fi
}

main "$@"
