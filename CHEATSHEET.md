# Quick-Reference Cheatsheet

Concise day-to-day reference for the `hsiq` workstation and `vault` server configured in this repository. For full setup, provisioning, and disaster-recovery instructions, see [README.md](./README.md).

## Daily Commands & Shell Aliases

| Command | Action |
| :--- | :--- |
| `update` | Rebuild and switch local NixOS (`nh os switch ~/nixos`) with `nvd` package diff |
| `clean` | Prune old NixOS & user generations and run GC (`nh clean all --keep 10`) |
| `deploy-vault` | Rollback-safe deploy to `vault` over Tailscale (`deploy ~/nixos#vault`) |
| `deck <cmd>` (`deck-stream`, `deck-status`, `deck-mount`, `deck-umount`) | Manage Steam Deck (`stream`, `sunshine`, `second-screen`, `emu`, `status`, `sync-pair`, `harvest`, `clean`, `update`, `mount`/`umount`, `push`/`pull`, `mode`, `sleep`/`reboot`/`wake`, `vpn`; Zsh tab-completed) |
| `phone <cmd>` (`phone-mirror`, `phone-webcam`, `phone-status`) | Manage Pixel 9 Pro XL (`mirror`, `webcam`, `pair`, `connect`/`disconnect`, `status`, `push`/`pull`, `screenshot`, `sync-pair`; serial-isolated, Zsh tab-completed) |
| `tablet <cmd>` (`tablet-mirror`, `tablet-status`) | Manage Galaxy Tab S7+ (`mirror`, `pair`, `connect`/`disconnect`, `status`, `push`/`pull`, `screenshot`, `sync-pair`; serial-isolated, Zsh tab-completed) |
| `iptv <cmd>` | Cross-device VLC IPTV playlists (`list`, `play`, `channel`, `fetch`, `refresh`, `sync-pair`, `sync-status`; synced via `~/Sync/iptv` and exposed to Jellyfin at `/srv/media/iptv`, Zsh tab-completed) |
| `media <cmd>` (`jf`) | Manage `vault` Jellyfin & `*arr` library (`status`, `push`, `yt`, `playlist add [--video] [--max 0] [--keep-watched]\|list\|remove\|sync\|stop`, `iptv`, `open`, `scan`; `jf` launches native `jellyfin-desktop`, Zsh tab-completed) |
| `projector <cmd>` (`proj`, `movie-night`, `game-night`) | Control Android TV / Google TV projector over wireless ADB (`setup`, `pair`, `connect`/`disconnect`, `on`/`off`/`power`, `movie`, `game`, `launch`, `input`, `key`, `vol`, `text`, `install`, `status`; `vault`'s `projector-game-trigger` also auto-wakes Steam Deck + launches Moonlight when Switch Pro Controller connects, Zsh tab-completed) |
| `ssh vault vault-moonlight <cmd>` | Manage `vault`'s on-demand wired HDMI Moonlight kiosk (`start`, `stop`, `ui`, `status`, `pair`, `bt-pair`; 1080p60 @ 30 Mbps Vega 8 VA-API, auto-starts when Switch Pro Controller connects to `vault`) |
| `note <cmd>` (`ni`, `np`, `nl`, `nd`, `nw`, `nc`, `ns`, `notes`) | Obsidian vault (`~/Sync/notes`) quick-capture, chores & Syncthing sync (`idea [--quick]`, `project`, `learn`, `daily [text]`, `weekly [task]`, `chores`, `inbox`, `search`, `open`, `sync-pair vault\|pixel\|tablet`, `sync-unpair <peer>`, `sync-status`; Zsh tab-completed) |
| `stream-on` / `stream-off` / `stream-status` | Manually start, stop, or inspect Sunshine on the Steam Deck over SSH (or `deck sunshine enable` for standalone tablet use) |
| `syshealth` (`--full`, `--vault`, `--deck`, `--phone`, `--tablet`, `--all`) | Read-only fleet & workstation health dashboard (Zsh tab-completed; checks Obsidian vault & IPTV counts, `vault` services, Steam Deck, Pixel, and Galaxy Tab S7+) |
| `battery-mode [status\|conservation\|full]` | Inspect or toggle laptop battery conservation mode (~80% `Long_Life` vs 100% `Standard`; `sudo` to change, Zsh tab-completed) |
| `displays [status\|extend\|external\|laptop]` | Inspect or switch multi-monitor layouts (`extend [below\|above\|left\|right]`, persisted per desk via KWin & synced to SDDM) |
| `anon-vm [--headless] [--offline] [--share <dir>]` | Launch an ephemeral RAM-only Tor-enforced anonymous NixOS VM (GUI `labwc` + Tor Browser or serial CLI; `--share-rw`, `--ram`, `--cpus`) |
| `ngo` / `npy` / `nnode` / `nrust` | Enter Go / Python / Node / Rust `nix develop` shell |
| `nix flake init -t ~/nixos#<lang>` | Scaffold a new `go`/`python`/`node`/`rust` project (`flake.nix`, `.envrc`, `.gitignore`) |
| `, <cmd>` | Run any nixpkgs binary one-off without installing (`comma` + `nix-index-database`) |
| `y` | Launch Yazi TUI file manager (changes shell directory on exit) |
| `lazygit` / `lazydocker` | Launch Catppuccin Mocha Git TUI (`delta` pager) / container TUI (rootless Podman via `DOCKER_HOST`) |
| `xh` / `doggo` / `mtr` / `ffmpeg` | Modern HTTP client, DNS lookup, network traceroute, and media CLI tools |
| `mpv` / `gamemoderun <cmd>` | Wayland hardware-accelerated video player (`uosc`, `thumbfast`, `mpris`) / GameMode performance wrapper |
| `simulide` / `kicad` / `fritzing` / `arduino-cli` | Electronics & microcontroller simulation (`simulide`), schematic/SPICE (`kicad-small` + `ngspice`), breadboard layout (`fritzing`), and Arduino CLI compiler |
| `z <dir>` | Jump to a frecent directory (`zoxide`) |
| `Ctrl + R` / `Up` | Search Atuin shell history (encrypted sync to `https://vault.tail04b7a1.ts.net:8444`; space-prefixed & secret commands are omitted) |
| `agy` | Google Antigravity CLI (context: `AGENTS.md` + `~/.gemini/config/GEMINI.md`; global skills: `learn-anything`, `commit-message`, `vault-projects`; workspace: `declarative-nixos`) |
| `ts [path]` / `ta` (`tmux-sessionizer`) | Unified `fzf` tmux project sessionizer (`TMUX_SESSIONIZER_DIRS` + `zoxide`) & `agy` conversation switcher (`Ctrl-A` / `Ctrl-P` live toggle, `@agy_conv_id` window dedup; Zsh tab-completed) |
| `kitty-sync-config [--print\|--install]` | Export or install a self-contained Catppuccin Mocha `kitty.conf` (ideal for macOS Homebrew `Kitty.app`) |
| `dev-env-setup [--status\|--dry-run\|--zshrc <path>\|--caps-to-ctrl]` | Bootstrap/sync unified Zsh/Powerlevel10k hook (auto-detects `~/.zshrc.mine` if `~/.zshrc` is symlinked), Catppuccin configs, local-only Atuin, identity-free Git UX, JetBrainsMono Nerd Font & optional macOS Caps→Ctrl (`--undo-caps-to-ctrl`) |
| `nix fmt` / `nix flake check` | Format Nix files / run all lints, SOPS, skills, `bitron-gate-tests` & `plasma-shortcuts` checks, `nixvim-smoke`, `tmux-kitty-smoke` & `dev-env-smoke` tests, CLI script checks, template checks & `deploy-rs` checks |

## KDE Plasma 6 (`hsiq`)

- **Auto-placed workspaces**: `kitty` (`tmux`) on **1**, `Brave` on **2**, `Kate` on **3** (on demand), `Obsidian` on **4** (on demand), `Spotify` on **10 (`0`)**.
- **Multi-monitor & wallpapers**: Per-monitor bottom panels (screen-filtered taskbars + minimal `local.workspace.indicator` number badge on primary), docked clamshell lid-close support, automatic SDDM KWin output sync, DDC/CI external monitor brightness, static laptop screen (`eDP-*` stays pinned on Space `0` when an external monitor is active; workspaces `1–9` switch on the external monitor), Night Light (`20:00`–`07:00`, `4000K`), and randomized 30m desktop + lockscreen wallpaper rotation (`plasma-workspace-wallpapers`, `cosmic-wallpapers`, `pop-wallpapers`, `gnome-backgrounds`, plus `~/Pictures/wallpapers`).
- **Modifier**: `Caps Lock` is remapped to `Ctrl`; single-tap `Meta` (Kickoff) is disabled in favor of `Meta + D` (Vicinae).

| Shortcut | Action |
| :--- | :--- |
| `Meta + Return` | Open terminal (`kitty`) |
| `Meta + B` | Open browser (`brave`) |
| `Meta + D` | Open launcher (`vicinae` — Vim navigation; apps, calculator, clipboard, files, emoji, extensions) |
| `Meta + V` | Open clipboard history (`vicinae`) |
| `Meta + Space` | Desktop Overview |
| `Meta + Q` | Close window |
| `Meta + H / J / K / L` | Focus window left / down / up / right |
| `Meta + Shift + H / J / K / L` | Quick-tile window left / bottom / top / right (repeat perpendicular for quarters) |
| `Meta + T` | Open KWin custom tile editor (default clean 50/50 layout, 4px padding; `Shift + Drag` to tile) |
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

- Opening `kitty` auto-attaches to tmux session `main` (vi copy mode, 50k scrollback, `focus-events`, Kitty/Yazi image passthrough, cwd-preserving windows/splits, `renumber-windows`, `tmux-resurrect` + `tmux-continuum` 15m auto-save & restore).
- **LSPs enabled**: `gopls`, `nixd` (`nixfmt`), `basedpyright`, `ruff`, `ts_ls`, `rust_analyzer`, `dockerls`, `bashls`, `jsonls`, `lua_ls`, `marksman`, `yamlls`.

| Shortcut | Context | Action |
| :--- | :--- | :--- |
| `Ctrl + H / J / K / L` | Tmux + Neovim | Navigate seamlessly across Neovim splits & tmux panes |
| `<prefix> h / j / k / l` | Tmux | Resize pane by 5 cells |
| `<prefix> \|` / `<prefix> -` | Tmux | Split pane horizontally / vertically in current working directory |
| `<prefix> f` / `<prefix> a` | Tmux | Open `tmux-sessionizer` popup (projects / `agy` conversations; press `Ctrl-A` / `Ctrl-P` inside popup to switch modes) |
| `<prefix> A` | Tmux | Open floating `agy agentview` popup |
| `<prefix> r` | Tmux | Reload tmux configuration |
| `<prefix> Ctrl-s` / `<prefix> Ctrl-r` | Tmux | Manually save / restore tmux session (`tmux-resurrect`; also auto-saves every 15m) |
| `<leader>sf` / `<leader>sw` | NixVim | Telescope find files / live grep |
| `<leader>sb` / `<leader>so` | NixVim | Telescope open buffers / recent files |
| `<leader>a` | NixVim | Grep word under cursor |
| `<leader>sh` / `<leader>sc` / `<leader>st` | NixVim | Telescope help tags / commands / TODO comments |
| `<leader>oo` / `<leader>os` / `<leader>on` | NixVim | Obsidian quick switch / search vault / new note (`~/Sync/notes`) |
| `<leader>od` / `<leader>ob` / `<leader>ot` | NixVim | Obsidian today's daily note / backlinks / insert template |
| `gd` / `gD` / `gi` / `gr` | NixVim | LSP definition / declaration / implementation / references |
| `K` / `<leader>k` | NixVim | LSP hover / signature help |
| `<leader>ca` / `<leader>rn` | NixVim | LSP code action / symbol rename |
| `[d` / `]d` | NixVim | Previous / next diagnostic |
| `-` | NixVim | Open parent directory file explorer (`oil.nvim`) |
| `<leader>xx` / `<leader>xd` / `<leader>xt` | NixVim | Toggle workspace / buffer diagnostics / TODOs (`trouble.nvim`) |
| `<leader>j` / `<leader>J` | NixVim | Flash jump / Flash Treesitter selection (`flash.nvim`) |
| `<leader>gd` / `<leader>gh` | NixVim | Open Git diffview / file Git history (`diffview.nvim`) |
| `<leader>f` | NixVim | Format buffer (`conform.nvim` with LSP fallback; also runs on save) |
| `<leader>tt` / `<leader>tf` | NixVim | Run nearest test / current test file |
| `<leader>ts` / `<leader>tr` | NixVim | Run test suite / repeat last test |
| `<leader>y` / `<leader>Y` | NixVim | Yank to system clipboard |
| `<leader>p` (visual) | NixVim | Paste without overwriting yank register |

## Security & Hardware Operations

| Task | Command |
| :--- | :--- |
| Manage USBGuard devices (`usbguard-notifier` pops up on block) | `usb status` / `usb blocked` / `usb allow <id>` / `usb block <id>` / `usb rule <id>` (prints Nix rule; Zsh tab-completed) |
| Check UEFI Secure Boot status | `sudo sbctl status` / `sudo sbctl verify` |
| Check & apply firmware updates (LVFS) | `fwupdmgr get-updates` / `fwupdmgr update` |
| Toggle laptop battery charge cap (~80% vs 100%) | `battery-mode status` / `sudo battery-mode conservation` / `sudo battery-mode full` |
| Noise-canceling microphone (PipeWire RNNoise) | Select **Noise Canceling Microphone** in KDE Plasma Audio Settings or browser/call apps (0% idle CPU) |
| Access self-hosted `vault` services | Tailscale HTTPS (`https://vault.tail04b7a1.ts.net`): Vaultwarden `:443`, Glance Portal `:8442`, ntfy `:8443`, Atuin `:8444`, Miniflux `:8445`, Linkding `:8446`, AdGuard Home `:8447`, Bitron Gate `:8448` (opt-in), Jellyfin `:8449`, Seerr `:8450`, Sonarr `:8451`, Radarr `:8452`, Bazarr `:8453`, Prowlarr `:8454`, qBittorrent `:8455` (opt-in WireGuard netns), Beszel Metrics `:8456`, RomM Retro Games `:8457` *(use HTTPS `:8457` for EmulatorJS audio)*. Home LAN Wi-Fi: `http://vault.home` (`home.home`), `http://media.home` (`:8096` / `7359/udp`), `http://requests.home`, `http://games.home`, & retro library auto-mounted at `/mnt/retro` (`hsiq`) / `~/Mounts/retro` (`steamdeck`) or `//192.168.1.141/retro` (SMB3) |
| Verify WireGuard netns kill-switch on `vault` | `ssh vault 'sudo vpn-netns-check wg-torrent --ip'` (checks interfaces, routes, WireGuard handshake, DNS, `nftables`, and external VPN IP) |
| Trigger Bitron Gate API (`:8448`, Bearer auth) | `curl -H "Authorization: Bearer $TOKEN" https://vault.tail04b7a1.ts.net:8448/api/v1/status` / `POST /api/v1/unlock` / `POST /api/v1/arm` / `POST /api/v1/disarm` |
| Bootstrap `vault` Miniflux / Linkding / Atuin accounts | `ssh -t vault 'sudo miniflux-manage -create-admin'` / `ssh -t vault 'sudo linkding-manage createsuperuser'` / `atuin register && atuin sync` |
| Mirror / webcam / manage Android (`pixel-9-pro-xl`, `tab-s7-de-hitalo`) | `phone mirror`/`webcam`/`sync-pair`, `tablet mirror`/`sync-pair` (`--tailscale`, Vicinae entries, multi-device ADB serial-isolated), plus Tailscale-only KDE Connect (`kdeconnect-sync-peers` registers both + Steam Deck; add `100.69.146.0` on Android) |
| Pair always-on Syncthing peer on `vault` | `ssh -L 8385:127.0.0.1:8384 vault` → open `http://127.0.0.1:8385` (Tailscale-only port `22000`) |
| Travel router (`Cudy TR1200`, stock firmware) | `http://192.168.10.1` (`http://cudy.net`): flip physical VPN switch **OFF** → **WISP** to join hotel Wi-Fi & clear captive portal → flip VPN **ON**; private `192.168.10.0/24` LAN keeps `deck stream --lan`, `deck second-screen`, and wireless `scrcpy` working behind hotel isolation |

## Steam Deck (SteamOS)

| Task | Command / URL |
| :--- | :--- |
| SSH into Steam Deck (Tailscale, key-only) | `ssh steamdeck` |
| Provision or upgrade Steam Deck | `deck update` (or `nix run ~/nixos#steamdeck-setup -- steamdeck` with `--harden-ssh`, `--upgrade`, `--skip-flatpaks`, `--skip-harvest`, `--skip-cli`) |
| One-command game stream (auto LAN/Tailscale + GameMode + auto-stop) | `deck stream` (or Vicinae → `Stream Steam Deck`; flags: `--lan`, `--tailscale`, `--gui`, `--no-stop`, `--no-gamemode`) |
| Standalone Sunshine & Tablet 2nd Monitor (`tab-s7-de-hitalo`) | `deck sunshine on\|off\|enable\|disable\|status`, `deck second-screen start\|stop\|toggle\|status [--res 1920x1200]`, or on-Deck launchers (`Toggle Sunshine Stream`, `Tablet Second Monitor`) + Moonlight apps (`Desktop`, `Tablet Extended Monitor`, `Cemu Dual Screen (Wii U)`) |
| Retro / EmuDeck hybrid library, pinning & native ports | `deck emu status` / `deck emu mode <hybrid\|nas\|travel\|status>` / `deck emu pin [sys] [--nvme\|--sd]` / `deck emu unpin [sys]` / `deck emu list [sys]` / `deck emu sync [--offline]` / `deck emu port <list\|install\|remove>` / `deck emu push <sys> <files>` / `deck emu push-bios <files>` / `deck emu dualscreen` |
| Manual Sunshine control on Deck | `stream-on` / `stream-off` / `stream-status` |
| Steam Deck health & SteamOS drift check | `deck status` (or `syshealth --deck`; checks `sunshine-deck.service`, KMS `setcap`, sudoers, `beszel-agent.service`, `deck-emu-sync.timer`, MagicDNS) |
| Auto-pair Syncthing (Tailscale-only, no relays) | `deck sync-pair [--no-vault\|--vault-only]` (pairs `steamdeck`, `hsiq`, and always-on `vault` → Restic + Extreme Pro mirror) |
| Run Ludusavi + EmuDeck + screenshot harvest now | `deck harvest` (runs daily via `deck-harvest.timer` → `~/Sync/steamdeck` → `vault` Restic + `/mnt/extreme-pro/backups/steamdeck`) |
| Clean orphaned Steam `compatdata`/`shadercache` | `deck clean [--dry-run]` (skips installed games, redistributables, and non-Steam shortcuts) |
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
| Trigger workstation backup now (Google Drive / Extreme Pro) | `sudo systemctl start restic-backups-workstation.service` / `sudo systemctl start restic-backups-workstation-extreme-pro.service` |
| List workstation backup snapshots | `sudo restic-workstation snapshots` / `sudo restic-workstation-extreme-pro snapshots` |
| Run workstation restore-drill check (also runs monthly via timer) | `sudo restic-workstation-verify` (1% check + canary restore to temp dir) |
| Restore workstation backup to `/tmp` | `sudo restic-workstation restore latest --target /tmp/hsiq-restore` (or `restic-workstation-extreme-pro`) |
| List `vault` backup snapshots (Google Drive / Extreme Pro) | `ssh hsiq@vault 'sudo restic-vaultwarden snapshots'` / `ssh hsiq@vault 'sudo restic-vaultwarden-extreme-pro snapshots'` (covers Vaultwarden SQLite, PostgreSQL `all.sql.zstd`, `/var/lib/linkding`, `/var/lib/ntfy-sh`, `/var/lib/vault-yt-sync`, `/var/lib/syncthing/steamdeck`, and Jellyfin/Seerr/`*arr` metadata DBs) |
| Run `vault` restore-drill & SQLite check (also runs monthly via timer) | `ssh hsiq@vault 'sudo restic-vaultwarden-verify'` (5% check + SQLite `PRAGMA integrity_check`) |
| Test installer & config in local QEMU VM | `nix run ~/nixos#test-vm` (clean up with `./scripts/test-vm.sh --clean`) |
| Run NixOS VM integration tests | `nix build --no-link ~/nixos#workstation-test` (or `#vault-test`, `#vault-media-test`, `#workstation-backup-test`, `#anon-vm-test`) |
| Run portable dev env (Shell, Git UX, NixVim, Tmux, Kitty) on Linux & Apple Silicon macOS | `nix profile add github:hitalosiqueira/nixos#dev-env && dev-env-setup` (optional macOS Caps→Ctrl: `dev-env-setup --caps-to-ctrl`; upgrade: `nix profile upgrade dev-env`) |
