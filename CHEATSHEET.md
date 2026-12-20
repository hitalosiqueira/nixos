# Quick-Reference Cheatsheet

Concise day-to-day reference for the `hsiq` workstation and `vault` server configured in this repository. For full setup, provisioning, and disaster-recovery instructions, see [README.md](./README.md).

## Daily Commands & Shell Aliases

| Command | Action |
| :--- | :--- |
| `update` | Rebuild and switch local NixOS (`nh os switch ~/nixos`) with `nvd` package diff |
| `deploy-vault` | Rollback-safe deploy to `vault` over Tailscale (`deploy ~/nixos#vault`) |
| `deck <cmd>` (`deck-stream`, `deck-status`, `deck-mount`, `deck-umount`) | Manage Steam Deck (`stream`, `status`, `sync-pair`, `harvest`, `mount`/`umount`, `push`/`pull`, `mode`, `sleep`/`reboot`/`wake`, `vpn`; Zsh tab-completed) |
| `phone <cmd>` (`phone-mirror`, `phone-status`) | Manage Pixel 9 Pro XL (`mirror`, `pair`, `connect`/`disconnect`, `status`, `push`/`pull`, `screenshot`; Zsh tab-completed) |
| `stream-on` / `stream-off` / `stream-status` | Manually start, stop, or inspect Sunshine on the Steam Deck over SSH |
| `syshealth` / `syshealth --full` / `--deck` | Read-only workstation health dashboard (`--full` adds `fwupdmgr` & Restic; `--deck` adds Steam Deck status) |
| `displays [status\|extend\|external\|laptop]` | Inspect or switch multi-monitor layouts (`extend [below\|above\|left\|right]`, persisted per desk via KWin & synced to SDDM) |
| `ngo` / `npy` / `nnode` / `nrust` | Enter Go / Python / Node / Rust `nix develop` shell |
| `, <cmd>` | Run any nixpkgs binary one-off without installing (`comma` + `nix-index-database`) |
| `y` | Launch Yazi TUI file manager (changes shell directory on exit) |
| `z <dir>` | Jump to a frecent directory (`zoxide`) |
| `Ctrl + R` / `Up` | Search local-only Atuin shell history (space-prefixed & secret commands are omitted) |
| `nix fmt` / `nix flake check` | Format Nix files / run all lints, SOPS check, NixVim smoke test, and `deploy-rs` checks |

## KDE Plasma 6 (`hsiq`)

- **Auto-placed workspaces**: `kitty` (`tmux`) on **1**, `Brave` on **2**, `Kate` on **3** (on demand), `Spotify` on **10 (`0`)**.
- **Multi-monitor & wallpapers**: Per-monitor bottom panels (screen-filtered taskbars + minimal `local.workspace.indicator` number badge on primary), docked clamshell lid-close support, automatic SDDM KWin output sync, DDC/CI external monitor brightness, static laptop screen (`eDP-*` stays pinned on Space `0` when an external monitor is active; workspaces `1–9` switch on the external monitor), Night Light (`20:00`–`07:00`, `4000K`), and randomized 30m desktop + lockscreen wallpaper rotation (`plasma-workspace-wallpapers`, `cosmic-wallpapers`, `pop-wallpapers`, `gnome-backgrounds`, plus `~/Pictures/wallpapers`).
- **Modifier**: `Caps Lock` is remapped to `Ctrl`.

| Shortcut | Action |
| :--- | :--- |
| `Meta + Return` | Open terminal (`kitty`) |
| `Meta + B` | Open browser (`brave`) |
| `Meta + D` | Open launcher (`vicinae` — Vim navigation; apps, calculator, clipboard, files, emoji, extensions) |
| `Meta + V` | Open clipboard history (`vicinae`) |
| `Meta + Space` | Desktop Overview |
| `Meta + Q` | Close window |
| `Meta + H / J / K / L` | Focus window left / down / up / right |
| `Meta + Shift + H / J / K / L` | Quick-tile window left / down / up / right |
| `Meta + Shift + F` / `Meta + F` | Maximize / Fullscreen window |
| `Meta + 1..0` | Switch to virtual desktop 1–10 (dual-monitor: `1–9` on external monitor; `0` focuses static `eDP-*`) |
| `Meta + Shift + 1..0` | Move window to virtual desktop 1–10 (dual-monitor: `0` sends window to static `eDP-*`) |
| `Meta + Ctrl + H / L` | Switch to previous / next desktop |
| `Meta + Ctrl + Shift + H / L` | Move window to previous / next desktop |
| `Meta + Alt + H / J / K / L` | Focus screen left / below / above / right |
| `Meta + Alt + Shift + H / J / K / L` | Move window one screen left / down / up / right |
| `Meta + O` / `Meta + Shift + O` | Focus next screen / move window to next screen |
| `Meta + P` | Display mode OSD (Extend / External Only / Laptop Only / Mirror) |
| `Meta + Esc` | Lock session immediately (also auto-locks on YubiKey unplug or 5m idle) |

## Tmux & NixVim (`Leader = Space`)

- Opening `kitty` auto-attaches to tmux session `main` (vi copy mode, 50k scrollback).
- **LSPs enabled**: `gopls`, `nixd` (`nixfmt`), `basedpyright`, `ruff`, `ts_ls`, `rust_analyzer`, `dockerls`, `bashls`, `jsonls`, `lua_ls`, `marksman`, `yamlls`.

| Shortcut | Context | Action |
| :--- | :--- | :--- |
| `Ctrl + H / J / K / L` | Tmux + Neovim | Navigate seamlessly across Neovim splits & tmux panes |
| `<prefix> h / j / k / l` | Tmux | Resize pane by 5 cells |
| `<leader>sf` / `<leader>sw` | NixVim | Telescope find files / live grep |
| `<leader>sb` / `<leader>so` | NixVim | Telescope open buffers / recent files |
| `<leader>a` | NixVim | Grep word under cursor |
| `<leader>sh` / `<leader>sc` | NixVim | Telescope help tags / commands |
| `gd` / `gD` / `gi` / `gr` | NixVim | LSP definition / declaration / implementation / references |
| `K` / `<leader>k` | NixVim | LSP hover / signature help |
| `<leader>ca` / `<leader>rn` | NixVim | LSP code action / symbol rename |
| `[d` / `]d` | NixVim | Previous / next diagnostic |
| `<leader>tt` / `<leader>tf` | NixVim | Run nearest test / current test file |
| `<leader>ts` / `<leader>tr` | NixVim | Run test suite / repeat last test |
| `<leader>y` / `<leader>Y` | NixVim | Yank to system clipboard |
| `<leader>p` (visual) | NixVim | Paste without overwriting yank register |

## Security & Hardware Operations

| Task | Command |
| :--- | :--- |
| List USB devices & IDs (USBGuard) | `usbguard list-devices` |
| Temporarily allow a blocked USB device | `usbguard allow-device <id>` |
| Check UEFI Secure Boot status | `sudo sbctl status` / `sudo sbctl verify` |
| Check & apply firmware updates (LVFS) | `fwupdmgr get-updates` / `fwupdmgr update` |
| Access self-hosted Vaultwarden | `https://vault.tail04b7a1.ts.net` (Tailscale only) |
| Mirror / manage Android (`pixel-9-pro-xl`) | `phone mirror` (`--tailscale`, or Vicinae → `Mirror Pixel 9 Pro XL`), `phone pair <ip:port> <code>`, `phone connect` (Avahi mDNS or `--tailscale [port]`), `phone status`, `phone push`/`pull`, `phone screenshot`, plus KDE Connect (`100.69.146.0`) |

## Steam Deck (SteamOS)

| Task | Command / URL |
| :--- | :--- |
| SSH into Steam Deck (Tailscale, key-only) | `ssh steamdeck` |
| Provision or upgrade Steam Deck | `nix run ~/nixos#steamdeck-setup -- steamdeck` (`--harden-ssh`, `--upgrade`, `--skip-flatpaks`, `--skip-harvest`, `--skip-cli`) |
| One-command game stream (auto LAN/Tailscale + auto-stop) | `deck stream` (or Vicinae → `Stream Steam Deck`; flags: `--lan`, `--tailscale`, `--gui`, `--no-stop`) |
| Manual Sunshine control on Deck | `stream-on` / `stream-off` / `stream-status` |
| Steam Deck health & SteamOS drift check | `deck status` (or `syshealth --deck`) |
| Auto-pair Syncthing (Tailscale-only, no relays) | `deck sync-pair` |
| Run Ludusavi + EmuDeck + screenshot harvest now | `deck harvest` (runs daily via `deck-harvest.timer` → `~/Sync/steamdeck`, monitored via `.last-harvest`) |
| Mount / unmount Deck storage (`sshfs`) | `deck mount [path]` / `deck umount` (`~/Mounts/steamdeck`) |
| Fast file transfer (`rsync`) | `deck push <src...> [dst]` / `deck pull <src> [dst]` |
| Switch Game Mode / Desktop Mode | `deck mode gaming` / `deck mode desktop` |
| Remote power & Wake-on-LAN | `deck sleep` / `deck reboot` / `deck poweroff` / `deck wake [MAC]` |
| Toggle `vault` Tailscale exit node on Deck | `deck vpn on` / `deck vpn off` / `deck vpn status` |
| Deskflow KVM & clipboard sharing (Tailscale) | Launch `deskflow` on `hsiq` (server, `tailscale0:24800`) and Deck Desktop Mode (client → `hsiq:24800`) |
| Access Vaultwarden on Steam Deck | `https://vault.tail04b7a1.ts.net` (Desktop Mode browser or Bitwarden Flatpak) |

## Backups, Testing & Portability

| Task | Command |
| :--- | :--- |
| Trigger workstation backup now | `sudo systemctl start restic-backups-workstation.service` |
| List workstation backup snapshots | `sudo restic-workstation snapshots` |
| Restore workstation backup to `/tmp` | `sudo restic-workstation restore latest --target /tmp/hsiq-restore` |
| List `vault` backup snapshots | `ssh hsiq@vault 'sudo restic-vaultwarden snapshots'` |
| Test installer & config in local QEMU VM | `nix run ~/nixos#test-vm` (clean up with `./scripts/test-vm.sh --clean`) |
| Run NixOS VM integration tests | `nix build --no-link ~/nixos#workstation-test` (or `#vault-test`, `#workstation-backup-test`) |
| Run portable NixVim on any Linux/macOS | `nix run github:hitalosiqueira/nixos#nixvim` |
