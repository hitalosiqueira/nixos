# NixOS Configuration

Multi-host declarative NixOS (`26.11`, `x86_64-linux`) configuration managed with Nix Flakes, Home Manager, NixVim, and Plasma Manager.

> For a concise single-page reference of daily commands, shortcuts, and security/backup ops, see [CHEATSHEET.md](./CHEATSHEET.md).

## Hosts

- **`hsiq`** — Workstation running KDE Plasma 6, Home Manager, NixVim, YubiKey PAM U2F/udev security, Avahi mDNS client, and Tailscale.
- **`vault`** — Headless server running Vaultwarden, Glance homelab portal (`vault.home` / `home.home` & `:8442`), Beszel live metrics hub & agent (`:8456`), self-hosted `ntfy`, Atuin sync, Miniflux RSS, Linkding bookmarks, AdGuard Home DNS adblocker (with LAN `.home` DNS rewrites), the home media stack (Jellyfin w/ AMD Vega VA-API transcoding, Seerr requests, and Tailscale-only Sonarr/Radarr/Bazarr/Prowlarr + opt-in WireGuard-netns-isolated qBittorrent), and the **Retro Game NAS + RomM** (`games.home` / `:8457`, `nofail` Extreme Pro SSD, read-only Samba SMB3 share) behind Caddy over Tailscale HTTPS (`https://vault.tail04b7a1.ts.net`) & LAN HTTP (`vault.home`, `media.home`, `requests.home`, `games.home`), with automated Let's Encrypt certificates via `tailscaled`, daily SQLite + PostgreSQL + app-state Restic backups (excluding `/srv/media`), an always-on Tailscale-only Syncthing peer, scheduled house chore reminders, Tailscale exit-node routing, and Tailscale-only key-only SSH.

## Features

- **Desktop Environment (`hsiq`)**: KDE Plasma 6 (`SDDM` on Wayland with `kwin_wayland` + automatic `kwinoutputconfig.json` sync via `sddm-sync-kwin-outputs`) declaratively configured with `plasma-manager` — Breeze Dark theme, animations disabled, Vicinae launcher (`Meta+D` / `Meta+V`, single-tap `Meta` Kickoff disabled), 10 virtual desktops, conflict-checked vim-style window/screen navigation & built-in KWin quick-tiling + 50/50 tile layouts (`Meta+Shift+H/J/K/L`, `Meta+T`), declarative workspace rules (Wayland/X11 regex matching + KWin 6 `Order`) & autostart (`kitty`, Brave, Spotify), hardened `kscreenlocker` (5-minute idle lock, lock on resume, 0s grace), declarative system fonts (`Inter`, `Noto`, `Noto Color Emoji`, `JetBrainsMono`/`MesloLG` Nerd Fonts), Night Light (`20:00`–`07:00`, `4000K`), and randomized 30-minute desktop + lockscreen wallpaper slideshow (`plasma-workspace-wallpapers`, `cosmic-wallpapers`, `pop-wallpapers`, `gnome-backgrounds`, plus `~/Pictures/wallpapers`). Caps Lock is remapped to Ctrl.
- **Multi-Monitor Workflow (`hsiq`)**: Designed for switching desks/monitors automatically — per-monitor bottom panels with screen-filtered taskbars, minimal current-workspace-number plasmoid (`local.workspace.indicator`), declarative `sticky-laptop-screen` KWin 6 script (external monitor switches Workspaces `1–9` while `eDP-*` stays static on Space `0` when docked with the lid open; collapses cleanly back to Space `0` on lid close/undock), `displays` CLI helper (`status | extend | external | laptop`), docked clamshell lid-close support (`logind` + PowerDevil), DDC/CI external monitor brightness (`hardware.i2c`), and XWayland client-side scaling (`XwaylandClientsScale=true`).
- **Security & Hardware Keys**:
  - YubiKey authentication via PAM U2F (`sudo`, `kde` lock screen, and `polkit-1`) with touch cue; password at initial login/SDDM so `pam_kwallet5` unlocks automatically.
  - YubiKey FIDO2 SSH (`ed25519-sk`) and hardware Git commit signing (preferring `~/.ssh/id_ed25519_sk` with software `id_ed25519` fallback), OpenSSH `ssh-agent` (`addKeysToAgent = "4h"`), and GnuPG agent (`pcscd`).
  - Physical port & kernel hardening: automatic session lock via `udev` on YubiKey removal, Thunderbolt device authorization (`boltd`), opt-in `USBGuard` (enabled on `hsiq`: allows boot-time devices, single-interface & multi-TT USB hubs, and YubiKey while blocking newly inserted unknown USB devices, with `usbguard-notifier` desktop popups and the `usb` CLI helper), `security.protectKernelImage`, and `kernel.sysrq = 0`.
  - UEFI Secure Boot (`lanzaboote`, capped at 10 generations, `systemd-boot` editor disabled) with `security.tpm2` userspace support and `nftables` firewall across all hosts.
  - **Ephemeral Anonymous VMs (`anon-vm`)**: Opt-in RAM-only (`tmpfs` root) NixOS QEMU/KVM VM (`workstation.anonVm.enable`, enabled on `hsiq`) mounting an isolated, read-only zstd SquashFS store image (never exposing the host `/nix/store`), enforcing Tor on all guest TCP/DNS via fail-closed `nftables` (blocking clearnet, UDP, IPv6, RFC1918, and Tailscale), with an unprivileged `anon` user, minimal `labwc` + Tor Browser GUI, `--headless` serial CLI mode, `--offline` hardware airgap (`-nic none`), and opt-in `--share`/`--share-rw` directory mounting.
- **Self-Hosted Tailscale Services (`vault`)**:
  - **Vaultwarden** (`127.0.0.1:8222`, signups/invitations/hints/favicon downloads disabled, WebSockets enabled, loopback-only network egress, private `0700` backups in `/var/backup/vaultwarden`) served at `https://vault.tail04b7a1.ts.net` (`:443`) via Caddy with security headers.
  - **Self-hosted `ntfy`** (`modules/ntfy-server.nix`, `https://vault.tail04b7a1.ts.net:8443` → `127.0.0.1:2586`, 72h cache), **Atuin shell history sync** (`modules/atuin-server.nix`, `https://vault.tail04b7a1.ts.net:8444` → `127.0.0.1:8888`, PostgreSQL), **Miniflux RSS reader** (`modules/miniflux.nix`, `https://vault.tail04b7a1.ts.net:8445` → `127.0.0.1:8080`, PostgreSQL), **Linkding bookmarks** (`modules/linkding.nix`, `https://vault.tail04b7a1.ts.net:8446` → `127.0.0.1:9090`, PostgreSQL), **AdGuard Home DNS adblocker** (`modules/adguardhome.nix`, strictly declarative `mutableSettings = false`, Cloudflare + Quad9 DoT upstreams, AdGuard DNS + HaGeZi Multi PRO blocklists, declarative LAN `rewrites`, LAN + Tailscale DNS on `:53`, Tailscale-only Web UI `https://vault.tail04b7a1.ts.net:8447` → `127.0.0.1:3000`), **Glance homelab portal** (`modules/vault-portal.nix`, Catppuccin Mocha startpage with dynamic service links, local health monitors & `server-stats` on Tailscale `:8442` and LAN `http://vault.home` / `http://home.home`), **Beszel live fleet metrics** (`modules/vault-metrics.nix`, Tailscale-only Hub on `:8456` → `127.0.0.1:8092` + S.M.A.R.T.-enabled `beszel-agent` on `vault` `127.0.0.1:45876` and `hsiq` `tailscale0:45876`), opt-in **Bitron gate intercom gateway** (`modules/bitron-gate.nix`, `https://vault.tail04b7a1.ts.net:8448` → `127.0.0.1:8090`, Noise-encrypted ESPHome Native API bridge with Bearer auth, cooldown, Ring-to-Open arming, and `ntfy` ring alerts), and **Home Media Stack** (`modules/media-server.nix` + `modules/vpn-netns.nix`: **Jellyfin** with AMD Radeon Vega VA-API hardware transcoding on `/dev/dri/renderD128` + `/srv/media/iptv` symlink to synced IPTV playlists on Tailscale `:8449` and LAN `http://media.home`/`:8096`/`7359/udp`, **Seerr** request portal on `:8450` and LAN `http://requests.home`, Tailscale-only **Sonarr** `:8451`, **Radarr** `:8452`, **Bazarr** `:8453`, **Prowlarr** `:8454`, and opt-in **qBittorrent** `:8455` isolated inside a fail-closed WireGuard Linux network namespace `wg-torrent` with `nftables` kill-switch, VPN-only DNS, and zero-`veth` `systemd-socket-proxyd` WebUI bridge, all sharing TRaSH Guides SGID `2775` `/srv/media` for atomic hardlinks), and **Retro Game NAS + RomM** (`modules/retro-nas.nix`: `nofail` Extreme Pro SSD automount at `/mnt/extreme-pro`, read-only Samba SMB3 `//192.168.1.141/retro` auto-mounted on `hsiq` at `/mnt/retro` and `steamdeck` at `~/Mounts/retro`, native NixOS **RomM** + EmulatorJS on Tailscale `:8457` and LAN `http://games.home` with declarative `config.yml` platform mappings and 9 metadata/artwork providers via SOPS `romm/env`).
  - Automated Let's Encrypt TLS certificates fetched directly from `tailscaled` (`services.tailscale.permitCertUid = "caddy"`).
  - Firewall allows HTTPS (`443`, `8442–8457` when enabled), key-only SSH (`22`), and Syncthing (`22000`) on `tailscale0` only, plus DNS (`53/tcp+udp`), LAN HTTP (`80/tcp` for `vault.home` / `home.home` / `media.home` / `requests.home` / `games.home`), Jellyfin LAN streaming/discovery (`8096/tcp`, `7359/udp`), and retro NAS shares (`445/tcp` Samba SMB3, optional `2049/tcp` NFSv4) for home Wi-Fi clients.
  - Always-on Tailscale-only Syncthing peer (`modules/syncthing-vault.nix`, localhost-only GUI `127.0.0.1:8384`, declaratively locked down with relays/global & local discovery/NAT/usage reporting disabled, systemd-hardened) so `hsiq`, Steam Deck, and Pixel can sync asynchronously.
  - Sandboxed off-site encrypted Restic backups to Google Drive (`rclone` with `drive.file` scope) covering `/var/backup/vaultwarden`, daily `zstd`-compressed PostgreSQL dumps (`/var/backup/postgresql` for Atuin, Miniflux, and Linkding), `/var/lib/linkding`, `/var/lib/ntfy-sh`, and lightweight media metadata/DBs (Jellyfin `config`/`data`, Seerr, Sonarr, Radarr, Bazarr, Prowlarr — strictly excluding `/srv/media`, caches, and transcodes), with automated integrity checks (`--read-data-subset=10%`) and monthly automated `restic-vaultwarden-verify` restore-drill timer (with SQLite `PRAGMA integrity_check` and push failure alerts) managed via `sops-nix` (`modules/vault-backup.nix`).
  - Push failure alerts when `vaultwarden`, `caddy`, `postgresql`, `postgresqlBackup`, `ntfy-sh`, `atuin`, `miniflux`, `linkding`, `adguardhome`, `jellyfin`, `seerr`, `sonarr`, `radarr`, `bazarr`, `prowlarr`, `qbittorrent`, `syncthing`, `chore-reminders-*`, `smartd`, or backup services fail, `smartd` NVMe disk health alerts, and a weekly health heartbeat checking service status, live Restic snapshot age, root disk threshold, and escalating pending kernel reboots (`modules/vault-alerts.nix`).
- **Workstation Backups & Health (`hsiq`)**:
  - Sandboxed daily off-site encrypted Restic backups (idle CPU/IO priority) of essential keys/configs (`~/.ssh`, `~/.gnupg`, `~/.yubico`, `~/.config/sops`, `~/.local/share/atuin`, `/var/lib/sbctl`) and user directories (`~/Documents`, `~/Pictures`, `~/Projects`, `~/workspace`, `~/Sync/steamdeck`, `~/Sync/pixel`, `~/Sync/tablet`, `~/Sync/iptv`, `~/Sync/notes`) to Google Drive (`rclone:gdrive:hsiq-restic`) with `--read-data-subset=5%` integrity checks, monthly automated `restic-workstation-verify` canary restore-drill timer, `smartd` NVMe health alerts, a weekly backup freshness check, and `ntfy.sh` failure alerts (`modules/workstation-backup.nix`, `secrets/hsiq.yaml`).
  - Unified `syshealth` fleet dashboard (`--full`, `--vault`, `--deck`, `--phone`, `--tablet`, `--all`) checking local kernel/Secure Boot/swap/battery/services/Syncthing harvest freshness/Obsidian vault & IPTV counts alongside `vault` (including PostgreSQL, `ntfy-sh`, Atuin, Miniflux, Linkding, AdGuard Home), Steam Deck, Pixel, and Galaxy Tab S7+ status.
  - Hardware battery conservation (`workstation.laptop.batteryConservation.enable`, ~80% `Long_Life` cap via `udev` on Lenovo `BAT0`, with `battery-mode [status|conservation|full]` toggle) and zero-idle-CPU PipeWire `rnnoise` virtual microphone (`"Noise Canceling Microphone"`).
  - `earlyoom` enabled alongside `zramSwap` (with unencrypted disk swap disabled on `hsiq`) to keep the desktop responsive under heavy memory pressure without spilling RAM to unencrypted disk.
- **Steam Deck (SteamOS) Integration (`hsiq` & `vault`)**:
  - Update-proof SteamOS provisioning via `nix run ~/nixos#steamdeck-setup` (never disables `steamos-readonly`): installs `lib/identity.nix` SSH keys, static Tailscale in `/var/opt/tailscale` (with MagicDNS + `PATH`), lingered Syncthing user service in `~/.local/bin/syncthing` (runs in Game Mode too), declarative Flatpaks (`Sunshine`, `Bitwarden`, `Deskflow`, `VLC`, `ProtonUp-Qt`, `Flatseal`), standalone Sunshine toggle (`deck-stream-toggle` + `.desktop`), extended tablet second-monitor manager (`deck-second-screen` + `.desktop` + Sunshine `apps.json` profiles for `Desktop`, `Tablet Extended Monitor`, and `Cemu Dual Screen (Wii U)`), daily Ludusavi + EmuDeck saves/BIOS + Steam screenshot harvesting (`deck-harvest.timer` → `~/Sync/steamdeck`, with `.last-harvest` freshness monitored by `hsiq`), `deck-emu-check`, and portable `$HOME` CLI/tmux dotfiles (`rg`, `fd`, `fzf`, `zoxide`, `btop`, Catppuccin Mocha `~/.tmux.conf`).
  - Unified `deck` CLI (`home-manager/steamdeck.nix`) + Vicinae entry (`Stream Steam Deck`): `deck stream` (auto LAN `steamdeck.local` vs Tailscale + Sunshine auto-teardown), `deck sunshine on|off|enable|disable|status`, `deck second-screen start|stop|toggle|status` (for Galaxy Tab S7+ extended 2nd screen), `deck emu status|mode|pin|unpin|list|sync|port|push|push-bios|dualscreen` (EmuDeck hybrid NVMe/SD/Vault NAS library, per-game pinning, travel offline mode & native ports workflow), `deck status` (also `syshealth --deck`), `deck sync-pair` (Tailscale-only Syncthing auto-pairing with relays disabled), `deck harvest`, `deck mount`/`umount` (`sshfs`), `deck push`/`pull` (`rsync`), `deck mode desktop|gaming`, `deck sleep`/`reboot`/`poweroff`/`wake`, and `deck vpn on|off|status` (routes Deck through `vault` as a Tailscale exit node).
  - Tailscale-only `Deskflow` KVM & clipboard sharing (`tailscale0:24800`), declarative `steamdeck` SSH host config, and off-site encrypted Restic backups of `~/Sync/steamdeck` via `hsiq` with zero credentials on the Deck.
- **Android Fleet Integration (`Pixel 9 Pro XL` & `Galaxy Tab S7+`)**:
  - KDE Connect (`workstation.kdeconnect.enable`, scoped to `tailscale0` on `hsiq` via `tailscaleOnly = true`, with declarative `kdeconnect-sync-peers` in `home-manager/kdeconnect.nix` resolving Tailscale peer IPs for `pixel-9-pro-xl`, `tab-s7-de-hitalo`, and `steamdeck` into `customDevices` on login & rebuild) for Plasma 6 notifications, clipboard sync, battery indicator, and file drops over Tailscale.
  - Shared multi-device ADB-isolated Android CLI builder (`home-manager/lib/mk-android-cli.nix`, serial-pinned `-s` so Pixel and Galaxy Tab S7+ never collide) providing `phone` (`home-manager/phone.nix`) and `tablet` (`home-manager/tablet.nix`) CLIs + Vicinae entries (`Mirror Pixel 9 Pro XL`, `Mirror Galaxy Tab S7+`) for USB & wireless `scrcpy` mirroring (Avahi mDNS + `--tailscale`), `phone webcam` (`v4l2loopback` `/dev/video10`), ADB `pair`/`connect`/`disconnect`, `push`/`pull`, `screenshot`, `status`, and `sync-pair` (`~/Sync/pixel` & `~/Sync/tablet`, both backed up via Restic).
- **Cross-Device IPTV (`VLC` + Tailscale Syncthing)**:
  - Declarative `vlc` on `hsiq` (`home-manager/iptv.nix`, preserving `mpv` for local video MIME defaults) and `org.videolan.VLC` Flatpak on Steam Deck, paired with the `iptv` CLI (`list`, `play`, `channel` fuzzy picker, `fetch`, `refresh`, `sync-pair`, `sync-status`) syncing `.m3u`/`.m3u8` playlists in `~/Sync/iptv` across `hsiq`, `vault`, Galaxy Tab S7+, Pixel 9 Pro XL, and Steam Deck (and exposed directly to Jellyfin at `/srv/media/iptv`).
- **Home Cinema, Media Ingestion & Android TV Projector (`hsiq` & `vault`)**:
  - Native `jellyfin-desktop` (`jf` alias) + `yt-dlp` and the Zsh-completed `media` CLI (`home-manager/media.nix`: `status`, `push`, `yt`, `playlist add|list|remove|sync|stop`, `iptv`, `open`, `scan`) for uploading local files, tracking auto-synced YouTube audio/video playlists (`vault-yt-sync.timer` every 2h into `/srv/media/library/{music,clips}` with `--max` sliding window and automatic Jellyfin watched-file pruning), and triggering Jellyfin library refreshes.
  - Android TV / Google TV wireless ADB `projector` CLI (`home-manager/projector.nix`: `setup`, `pair`, `connect`/`disconnect`, `on`/`off`/`power`, `movie` one-command Movie Night scene + Vicinae `Projector Movie Night` launcher, `game` Game Night scene waking docked Steam Deck via WoL + launching Moonlight, `launch`, `input`, `key`, `vol`, `text`, `install`, `status`; aliases `proj`, `movie-night`, `game-night`), paired with `vault`'s always-on `projector-game-trigger` daemon (`modules/projector-game-trigger.nix`) that automatically wakes the docked Steam Deck and launches Moonlight on the projector when the Nintendo Switch Pro Controller connects over Bluetooth.
- **Knowledge Base & Obsidian Vault (`hsiq` & `vault`)**:
  - Declarative Obsidian (`programs.obsidian` + CLI) managing a **Hybrid PARA + Learnings** vault at `~/Sync/notes` (`00-Inbox`, `10-Projects`, `20-Learnings`, `30-Areas` including `House.md`, `40-Archive`, `Daily`, `Weekly`, `Templates`) with Catppuccin Mocha styling, Vim mode, native Obsidian Bases dashboards (`Home.md` + `Dashboards.base`), non-destructive template seeding, `.stignore` isolating Nix-managed `.obsidian/` symlinks for clean Syncthing sync to `vault`, Pixel & Galaxy Tab S7+ (and isolated from Steam Deck via `note sync-unpair`), daily Restic backups, Plasma workspace 4 placement, and always-on `ntfy.sh` daily/weekly house chore reminders on `vault` (`modules/chore-reminders.nix`).
  - Quick-capture `note` CLI (`home-manager/obsidian.nix`, Zsh tab-completed, aliases `ni`/`np`/`nl`/`nd`/`nw`/`nc`/`ns`/`notes`) for capturing ideas, projects, learnings, daily bullets, weekly schedules/chores, listing inbox items, `rg`+`fzf`+`bat` vault search, and Tailscale-only Syncthing pairing/unpairing/status (`note sync-pair vault|pixel|tablet`, `note sync-unpair <peer>`, `note sync-status`), paired with NixVim `obsidian.nvim` (`<leader>o*` keymaps, Telescope search, and built-in `obsidian-ls` wikilink completion).
- **Terminal, Shell & CLI Tooling (`hsiq`)**:
  - **Zsh** (default shell) with Nix-pinned Powerlevel10k (tracked in `home-manager/p10k.zsh`), `zsh-autosuggestions`, secret-filtered history (`ignoreSpace`), custom tab-completions (`_battery-mode`, `_deck`, `_displays`, `_iptv`, `_media`, `_note`, `_phone`, `_projector`, `_syshealth`, `_tablet`, `_tmux-sessionizer`, `_usb`), and automatic attachment to the `main` tmux session.
  - **Developer UX**: `direnv` + `nix-direnv`, `nh` (`update` alias), `nix-index-database` + `comma` (`, <cmd>` one-off runs), `delta` for Git diffs, global `.gitignore`, declarative `gh` (SSH protocol), declarative `lazygit` (Catppuccin Mocha + `delta` pager), `lazydocker` (wired to rootless Podman's user socket via `DOCKER_HOST`), `atuin` (encrypted `Ctrl-R` shell history syncing to `https://vault.tail04b7a1.ts.net:8444`), `yazi` (`y` TUI file manager, with Kitty image passthrough inside tmux), `fzf`, `zoxide`, `eza`, `bat`, `ripgrep`, `fd`, `jq`, `xh`, `doggo`, `mtr`, `duf`, `dust`, `shfmt`, `ffmpeg`, and `btop`.
  - **Unified Catppuccin Mocha & Portable Dev Env**: Single-source-of-truth `shell` (Zsh + Powerlevel10k + `zsh-autosuggestions` + `zsh-syntax-highlighting` + 19 Catppuccin-themed CLIs + local-only Atuin on work machines + `~/.zshrc.local` override hook + IDE/NO_TMUX-safe tmux auto-attach), identity-free `git` UX (`delta`, `lazygit`, `zdiff3`, `histogram`, `rerere`, aliases, global ignores via `include.path` without touching work identity/signing), `kitty` (`JetBrainsMono Nerd Font`, bell disabled, padding, 10k scrollback, macOS Option-as-Alt + `kitty-sync-config`), `tmux` (`focus-events`, `allow-passthrough`, `renumber-windows`, cwd-preserving splits `|`/`-`, vi copy mode + `vim-tmux-navigator`, `tmux-resurrect` + `tmux-continuum` 15m auto-save & restore, and `tmux-sessionizer` `ts`/`ta`/`<prefix> f`/`a`/`A` integrating project directories, `zoxide`, and `agy` conversations with `@agy_conv_id` window deduplication), `nixvim` (with `obsidian.nvim` cleanly guarded when `~/Sync/notes` is absent), and `dev-env-setup` (idempotent one-command bootstrap with macOS `JetBrainsMono Nerd Font` install & optional `--caps-to-ctrl` LaunchAgent) — all exported as standalone packages (`#nixvim`, `#tmux`, `#kitty`, `#shell`, `#dev-env`) and `homeModules` for Linux & Apple Silicon macOS.
- **Editor (NixVim)**:
  - Neovim configured declaratively as the default editor with Catppuccin (transparent background), `lualine`, `nvim-autopairs`, `conform-nvim` (format-on-save with `nixfmt`, `ruff_format`, `gofmt`, `rustfmt`, `shfmt`, `prettierd`/`prettier`, and LSP fallback), `oil.nvim` (buffer-style file explorer), `trouble.nvim` (diagnostics & TODO panel), `todo-comments.nvim` (highlighted `TODO`/`FIXME` with Telescope & Trouble search), `flash.nvim` (fast jump & Treesitter selection via `<leader>j`/`<leader>J`), `indent-blankline.nvim`, `diffview.nvim` (Git diffs & file history), `nvim-cmp` + LuaSnip, Treesitter (+ context), Telescope, Fugitive, Gitsigns, Undotree, `vim-test`, and DAP (`nvim-dap` + `dap-go`).
  - Preconfigured LSP servers: `gopls`, `basedpyright`, `ruff`, `ts_ls`, `rust_analyzer`, `dockerls`, `bashls`, `jsonls`, `lua_ls`, `marksman`, `yamlls`, and `nixd` (`nixfmt`).
- **Applications, Media & Hardware QoL**: Brave (with managed policies disabling Rewards/Wallet/VPN/Leo AI/News/telemetry/built-in password & autofill/DoH bypass and restricting WebRTC IP leaks, declarative Bitwarden & KDE Plasma Integration extensions, and XDG MIME defaults), Wayland hardware-accelerated `mpv` (`uosc`, `thumbfast`, `mpris` Plasma media controls, default video MIME handler), `programs.gamemode`, CUPS (`gutenprint`) + driverless `sane-airscan` scanning, Kate, Spotify, LibrePods, Yubico Authenticator, Google Antigravity CLI (`agy`) with persistent session context (`AGENTS.md` + global `~/.gemini/config/GEMINI.md`), declarative global skills (`learn-anything`, `commit-message`, `vault-projects` in `~/.gemini/config/skills/`), and workspace `declarative-nixos` skill (`.agents/skills/`), `scrcpy`, `android-tools`, and an opt-in electronics & simulation suite (`home-manager/electronics.nix`: `simulide`, `kicad-small`, `ngspice`, `fritzing`, `arduino-cli`).

## Repository Structure

```text
.
├── .agents/
│   └── skills/
│       └── declarative-nixos/      # Workspace Antigravity skill (declarative NixOS rules & README/CHEATSHEET sync)
├── .envrc                          # Automatic direnv activation for the default NixOS dev shell
├── .githooks/
│   └── pre-commit                  # Local staged-file lint, formatting & SOPS encryption check (auto-enabled by devShell)
├── .github/
│   ├── dependabot.yml              # Weekly automated GitHub Actions version updates
│   └── workflows/
│       ├── ci.yml                  # GitHub Actions CI (gitleaks + flake checks + host/package/devShell/app eval + parallel VM test matrix)
│       └── flake-update.yml        # Weekly scheduled flake.lock update PR workflow (with VM tests)
├── .sops.yaml                      # sops-nix age key recipients for encrypted host secrets
├── AGENTS.md                       # Persistent workspace context automatically loaded by new agent sessions in `~/nixos`
├── flake.nix                       # Flake inputs, NixOS hosts, deploy-rs, apps (bootstrap-remote, test-vm, steamdeck-setup), checks, dev shells & templates (go, python, node, rust)
├── lib/
│   ├── identity.nix                # Shared username, full name, email, and SSH public keys
│   └── systemd.nix                 # Shared strict systemd service sandboxing baseline (`hardenedServiceConfig`)
├── modules/
│   ├── adguardhome.nix             # Opt-in declarative AdGuard Home DNS adblocker (LAN + Tailscale :53, Tailscale-only Caddy UI :8447)
│   ├── atuin-server.nix            # Opt-in Tailscale-only Atuin shell history sync server behind Caddy (`:8444`, PostgreSQL)
│   ├── bitron-gate.nix             # Opt-in Tailscale-only Bitron intercom ESPHome gateway behind Caddy (`:8448`, Noise API + Bearer auth + Ring-to-Open)
│   ├── bitron-gate/                # Async Python gateway daemon (`server.py`) and `pytest` suite (`test_server.py`)
│   ├── chore-reminders.nix         # Opt-in sandboxed daily & weekly ntfy.sh house chore reminders read from synced Obsidian vault (`vault`)
│   ├── common.nix                  # Shared Nix settings, weekly GC (idle I/O), /tmp cleanOnBoot, fstrim, journald & coredump caps, zramSwap, nftables, sysctl hardening, DNS-over-TLS, nvd diff, Avahi, Tailscale
│   ├── linkding.nix                # Opt-in Tailscale-only Linkding bookmark manager behind Caddy (`:8446`, PostgreSQL)
│   ├── media-server.nix            # Opt-in home media stack: Jellyfin (AMD Vega VA-API + LAN media.home/:8096 + :8449), Seerr (:8450 + requests.home), Sonarr/Radarr/Bazarr/Prowlarr (:8451-8454), opt-in qBittorrent (:8455) & `/srv/media`
│   ├── miniflux.nix                # Opt-in Tailscale-only Miniflux RSS reader behind Caddy (`:8445`, PostgreSQL)
│   ├── ntfy-alerts.nix             # Shared sandboxed systemd OnFailure & smartd -> ntfy alert module (`vault`, `hsiq`)
│   ├── ntfy-server.nix             # Opt-in Tailscale-only self-hosted ntfy push notification server behind Caddy (`:8443`)
│   ├── projector-game-trigger.nix  # Opt-in `vault` daemon: watches projector ADB for Switch Pro Controller connect -> WoL docked Steam Deck + launch Moonlight
│   ├── vault-moonlight.nix         # Opt-in `vault` on-demand Wayland Moonlight kiosk (`cage` + `moonlight-qt` + Vega 8 VA-API + PipeWire + Bluetooth Switch Pro Controller)
│   ├── remote-access.nix           # Shared Avahi mDNS publishing and hardened key-only OpenSSH config (`vault`, `installer`)
│   ├── syncthing-vault.nix         # Always-on Tailscale-only Syncthing peer for `vault` (localhost GUI, systemd-hardened)
│   ├── vault-alerts.nix            # Vault service OnFailure, smartd & weekly sandboxed heartbeat push alerts via ntfy + sops-nix
│   ├── vault-backup.nix            # Sandboxed sops-nix + PostgreSQL + Restic/Rclone off-site backups, integrity checks & `restic-vaultwarden-verify`
│   ├── retro-nas.nix               # Opt-in retro game NAS: `nofail` Extreme Pro SSD automount, read-only Samba SMB3 (optional NFSv4) & RomM (`games.home` / `:8457`)
│   ├── vault-metrics.nix           # Opt-in Beszel live metrics hub (Tailscale-only Caddy HTTPS :8456) & local vault agent (S.M.A.R.T.)
│   ├── vault-portal.nix            # Opt-in Glance Catppuccin Mocha homelab portal (Tailscale :8442 + LAN vault.home / home.home)
│   ├── vaultwarden.nix             # Vaultwarden, sandboxed backup-vaultwarden & Caddy Tailscale HTTPS, security headers, Tailscale-only firewall
│   ├── vpn-netns.nix               # Reusable isolated WireGuard Linux network namespace with fail-closed nftables kill-switch & systemd-socket-proxyd bridge
│   ├── workstation.nix             # Reusable workstation aggregator importing `common.nix`, Home Manager, `lanzaboote`, and `modules/workstation/*`
│   ├── workstation/
│   │   ├── anon-vm.nix             # Opt-in ephemeral RAM-only Tor-enforced anonymous NixOS VM (`anon-vm` CLI + isolated SquashFS store image)
│   │   ├── desktop.nix             # KDE Plasma 6 (SDDM Wayland + sandboxed KWin output sync), `nh` weekly clean, fonts, locales, xkb, Home Manager & Brave managed policies
│   │   ├── devices.nix             # Opt-in Tailscale-locked Syncthing, Deskflow, Tailscale-scoped KDE Connect, `v4l2loopback` Pixel webcam & SMB3 `retroMount` (`/mnt/retro`)
│   │   ├── hardware.nix            # Bluetooth, DDC/CI I2C, CUPS/SANE (`gutenprint` + `sane-airscan`), `gamemode`, PipeWire `rnnoise` mic, GPU profiles, laptop power/`battery-mode`, fwupd, earlyoom & rootless Podman
│   │   ├── security.nix            # YubiKey PAM U2F/udev/pcscd, `boltd`, `protectKernelImage`/`sysrq`, `lanzaboote`/TPM2, USBGuard + `usbguard-notifier` + `usb` CLI
│   │   └── syshealth.nix           # Fleet `syshealth` dashboard (`--full`, `--vault`, `--deck`, `--phone`, `--tablet`, `--all`)
│   └── workstation-backup.nix      # Opt-in sandboxed sops-nix + Restic/Rclone workstation backups, `restic-workstation-verify`, smartd & freshness alerts
├── scripts/
│   ├── lib/
│   │   └── scaffold.sh             # Shared workstation host & disko.nix scaffolding helpers
│   ├── bootstrap.sh                # On-machine workstation bootstrap (disko, ext4/btrfs, LUKS2, profiles, Restic restore)
│   ├── bootstrap-remote.sh         # Remote workstation provisioning over SSH via nixos-anywhere + disko
│   ├── steamdeck-setup.sh          # Update-proof SteamOS provisioning (SSH keys, Tailscale, Syncthing, Flatpaks, Sunshine display prep, Ludusavi harvest, portable CLI/tmux)
│   └── test-vm.sh                  # Local QEMU/KVM VM harness to test bootstrap.sh end-to-end (BIOS & OVMF UEFI)
├── templates/                      # Flake project templates (`nix flake init -t ~/nixos#<lang>`) with multi-system flake.nix, .envrc & .gitignore
│   ├── go/
│   ├── node/
│   ├── python/
│   └── rust/
├── tests/
│   ├── anon-vm.nix                 # NixOS VM integration test for ephemeral tmpfs root, unprivileged anon user, IPv6 disable, Tor listeners & fail-closed nftables
│   ├── vault.nix                   # NixOS VM integration test for Vaultwarden, ntfy, Atuin, Miniflux, Linkding, AdGuard Home, chore-reminders, Caddy, SSH, firewall, sysctl/exit-node, heartbeat & PostgreSQL/Restic backup/restore
│   ├── vault-media.nix             # NixOS VM integration test for Jellyfin, Seerr, *arr, LAN HTTP/AdGuard rewrites, firewall isolation, /srv/media hardlinks/IPTV symlink & Restic exclusion
│   ├── workstation.nix             # NixOS VM integration test for workstation Brave policies, USBGuard, PAM U2F, sysctl, sudo, resolved, syshealth & Syncthing/Deskflow (tailscale0 firewall)
│   └── workstation-backup.nix      # NixOS VM integration test for workstation Restic backup/restore, exclusions & freshness alerts
├── hosts/
│   ├── anon-vm/
│   │   └── default.nix             # Ephemeral RAM-only anonymous NixOS guest profile (labwc + Tor Browser, Tor transparent proxy, fail-closed nftables)
│   ├── hsiq/
│   │   ├── default.nix             # Workstation host config (workstation + workstation-backup, AMD GPU, Secure Boot, USBGuard, battery conservation, Syncthing, Deskflow, KDE Connect, Pixel webcam, retroMount, anonVm, Beszel metricsAgent)
│   │   └── hardware-configuration.nix
│   ├── installer/
│   │   └── default.nix             # Custom minimal installer ISO with SSH key, Avahi, disko & nixos-bootstrap
│   └── vault/
│       ├── default.nix             # Headless server (Tailscale-only SSH, Vaultwarden, Glance, Beszel, ntfy, Atuin, Miniflux, Linkding, AdGuard Home, opt-in Bitron Gate, Jellyfin/*arr media stack, RomM retro NAS, Syncthing, chore reminders & Tailscale exit node)
│       ├── disko.nix               # Declarative GPT/ext4 layout on /dev/nvme0n1 (BIOS + UEFI)
│       └── hardware-configuration.nix
└── home-manager/                   # User-level Home Manager configuration (`hsiq`)
    ├── GEMINI.md                   # Persistent global Antigravity context linked into `~/.gemini/config/GEMINI.md`
    ├── antigravity.nix             # Google Antigravity CLI (`agy`), global `GEMINI.md`, & declarative global skills (`~/.gemini/config/skills/`)
    ├── brave.nix                   # Declarative Brave extensions, Plasma browser integration & XDG MIME defaults
    ├── default.nix                 # User packages, nh, NixVim, Tmux, Kitty, Shell, Git, electronics & Plasma options
    ├── dev-env/                    # Unified portable bootstrap CLI (`dev-env-setup` for macOS/Linux)
    │   ├── default.nix             # Packages `dev-env-setup` with Catppuccin templates, Git UX & JetBrainsMono Nerd Font
    │   └── setup.sh                # Idempotent ~/.zshrc hook, Catppuccin configs, local-only Atuin, Git include & optional macOS Caps->Ctrl
    ├── electronics.nix             # Opt-in electronics learning & simulation suite (`simulide`, `kicad-small`, `ngspice`, `fritzing`, `arduino-cli`)
    ├── git/                        # Portable Git UX (exported as homeModules.git; identity/signing opt-in for `hsiq`)
    │   ├── default.nix             # Opt-in Home Manager module (myGit.enable, myGit.enablePersonalIdentity)
    │   └── config.nix              # Shared identity-free Git defaults, ignores, delta & lazygit (Catppuccin Mocha)
    ├── iptv.nix                    # Cross-device VLC + `iptv` CLI (list/play/channel/fetch/refresh/sync-pair) & ~/Sync/iptv playlists
    ├── kdeconnect.nix              # Declarative Tailscale peer IP sync (`kdeconnect-sync-peers`) for tailscaleOnly KDE Connect
    ├── kitty/                      # Portable Kitty setup (exported as homeModules.kitty & packages.<system>.kitty)
    │   ├── default.nix             # Opt-in Home Manager module (myKitty.enable)
    │   └── config.nix              # Shared Catppuccin Mocha Kitty config, wrapped binary & `kitty-sync-config` helper
    ├── lib/
    │   └── mk-android-cli.nix      # Shared serial-isolated Android CLI builder (scrcpy, ADB, Syncthing) for `phone` & `tablet`
    ├── media.nix                   # `jellyfin-desktop`, `yt-dlp`, and `media` CLI (`status`, `push`, `yt`, `playlist`, `iptv`, `open`, `scan`) + Zsh completion
    ├── mpv.nix                     # Wayland hardware-accelerated mpv (uosc, thumbfast, mpris) & video XDG MIME defaults
    ├── obsidian.nix                # Declarative Obsidian vault (`~/Sync/notes`), Catppuccin Mocha CSS, PARA+Learnings templates/Bases, `note` CLI & Zsh completion
    ├── p10k.zsh                    # Declarative Powerlevel10k prompt configuration
    ├── phone.nix                   # Pixel 9 Pro XL `phone` CLI (USB/wireless scrcpy mirror, webcam, ADB, sync-pair), Vicinae entry & Zsh completion
    ├── plasma.nix                  # KDE Plasma 6 multi-monitor workflow, panels, workspace indicator plasmoid, sticky-laptop-screen KWin script, displays CLI, Night Light, rotating wallpapers & kscreenlocker
    ├── projector.nix               # Android TV / Google TV wireless ADB `projector` CLI (`setup`, `movie`, `launch`, `input`, `key`, `vol`, `text`, `status`), Vicinae Movie Night entry & Zsh completion
    ├── shell/                      # Portable Zsh + Catppuccin CLI layer (exported as homeModules.shell & packages.<system>.shell)
    │   ├── default.nix             # Opt-in Home Manager module (myShell.enable, Atuin sync, personal aliases, Podman socket)
    │   └── config.nix              # Shared Catppuccin Mocha themes, Zsh history, hardened tmux auto-attach, 19 CLIs & portable `init.zsh`
    ├── skills/                     # Global Antigravity skills (`learn-anything`, `commit-message`, `vault-projects`) linked into `~/.gemini/config/skills/`
    ├── ssh.nix                     # SSH agent and GitHub/vault/steamdeck host config (YubiKey ed25519-sk + fallback)
    ├── steamdeck.nix               # Unified `deck` CLI (stream/sunshine/second-screen/emu/status/sync-pair/harvest/mount/mode/vpn), Deskflow, Moonlight & Vicinae entry
    ├── tablet.nix                  # Galaxy Tab S7+ `tablet` CLI (serial-isolated scrcpy mirror, ADB, sync-pair), Vicinae entry & Zsh completion
    ├── tmux/                       # Portable Tmux + agy sessionizer (exported as homeModules.tmux & packages.<system>.tmux)
    │   ├── default.nix             # Opt-in Home Manager module (myTmux.enable) & Zsh completion
    │   ├── config.nix              # Shared Catppuccin Mocha Tmux config, plugins, wrapped binary & sessionizer bundle (`ts`/`ta`)
    │   └── sessionizer.sh          # Unified fzf project & Antigravity (`agy`) conversation sessionizer
    ├── vicinae.nix                 # Vicinae Qt6/Wayland launcher daemon (Catppuccin Mocha, layer-shell)
    └── nixvim/                     # Modular NixVim setup (exported as homeModules.nixvim & packages.<system>.nixvim)
        ├── default.nix             # Opt-in Home Manager module (myNixvim.enable)
        ├── config.nix              # Shared NixVim config (options, theme, conform/oil/trouble/diffview plugins, extraPackages)
        ├── autocmds.nix            # Secret-file buffer hardening (disables undo/swap/shada for sops/age/gpg)
        ├── completions.nix         # nvim-cmp & LuaSnip mappings
        ├── keymaps.nix             # Leader, LSP, Telescope, tmux & test keymaps
        ├── lsp.nix                 # Language servers
        ├── obsidian.nix            # obsidian.nvim vault integration (`~/Sync/notes`, Telescope, obsidian-ls)
        ├── treesitter.nix          # Treesitter & context
        └── vim-test.nix            # vim-test & Go DAP setup
```

## Usage

### Rebuild & Switch (`hsiq` or any workstation)

```bash
nh os switch
# or via Zsh alias:
update
```

### Workstation Health, Power & Displays (`hsiq`)

```bash
# Fleet & workstation health dashboard (supports --full, --vault, --deck, --phone, --tablet, --all):
syshealth
syshealth --all

# Toggle Lenovo laptop battery charge cap (~80% Long_Life vs 100% Standard):
battery-mode status
sudo battery-mode conservation
sudo battery-mode full

# Inspect or switch multi-monitor layouts (persisted per desk via KWin & synced to SDDM):
displays status
displays extend above   # or below | left | right | external | laptop

# Launch an ephemeral, RAM-only, Tor-enforced anonymous NixOS VM:
anon-vm                             # GUI (labwc + Tor Browser, Super+B / Super+Shift+E to wipe)
anon-vm --headless                  # Serial console CLI (poweroff or Ctrl-a x to wipe)
anon-vm --offline --headless        # Airgapped mode (no virtual NIC, Tor disabled)
anon-vm --share ~/Downloads         # Mount a single host directory read-only at ~/shared (--share-rw for RW)
```

### Deploy `vault` Over SSH (Tailscale, Rollback-Safe via `deploy-rs`)

```bash
deploy ~/nixos#vault
# or via Zsh alias:
deploy-vault

# Fallback using plain nixos-rebuild:
nixos-rebuild switch --sudo --flake ~/nixos#vault --target-host hsiq@vault
```

#### First-Time Bootstrap for `vault` Services

All `vault` services are served over Tailscale HTTPS via Caddy (`tailscale0` only):

| Service | URL | One-Time Bootstrap |
| --- | --- | --- |
| Vaultwarden | `https://vault.tail04b7a1.ts.net` | Signups disabled after initial account creation |
| Glance (Homelab Portal) | `https://vault.tail04b7a1.ts.net:8442` / `http://vault.home` | Zero-config declarative Catppuccin Mocha portal with live local service monitors |
| ntfy (self-hosted) | `https://vault.tail04b7a1.ts.net:8443` | Test with `curl -d "hello" https://vault.tail04b7a1.ts.net:8443/test`; optionally point `alerts/ntfy_url` in SOPS here |
| Atuin sync | `https://vault.tail04b7a1.ts.net:8444` | Temporarily set `services.vaultAtuin.openRegistration = true`, run `atuin register` + `atuin sync` on `hsiq`, then set back to `false` |
| Miniflux (RSS) | `https://vault.tail04b7a1.ts.net:8445` | `ssh -t vault 'sudo miniflux-manage -create-admin'` |
| Linkding (bookmarks) | `https://vault.tail04b7a1.ts.net:8446` | `ssh -t vault 'sudo linkding-manage createsuperuser'` |
| AdGuard Home (DNS UI) | `https://vault.tail04b7a1.ts.net:8447` | Declarative (`mutableSettings = false`); point router DHCP DNS & Tailscale Global Nameserver to `vault` |
| Bitron Gate API (opt-in) | `https://vault.tail04b7a1.ts.net:8448` | Flash `~/Projects/bitron-gate`, add `bitron/api_token` & `bitron/esphome_psk` to `secrets/vault.yaml`, set `services.vaultBitronGate.enable = true`, and `deploy-vault` |
| Jellyfin (Media Server) | `https://vault.tail04b7a1.ts.net:8449` / `http://media.home` | Complete first-run wizard, add `/srv/media/library/{movies,tv,clips,home-videos}`, add Live TV M3U Tuner from `/srv/media/iptv/`, verify Vega VA-API with `ssh vault 'vainfo --display drm --device /dev/dri/renderD128'` |
| Seerr (Media Requests) | `https://vault.tail04b7a1.ts.net:8450` / `http://requests.home` | Sign in with Jellyfin (`http://127.0.0.1:8096`) and connect Sonarr (`127.0.0.1:8989`) + Radarr (`127.0.0.1:7878`) |
| Sonarr / Radarr / Bazarr / Prowlarr | `https://vault.tail04b7a1.ts.net:8451–8454` | Tailscale-only admin UIs; set root folders to `/srv/media/library/tv` & `/srv/media/library/movies` (qBittorrent on `:8455` uses `vpn-netns` kill-switch; enable after adding `vpn/wg_private_key` to `secrets/vault.yaml` + `vpn.addresses`/`vpn.peer`, then verify with `ssh vault 'sudo vpn-netns-check wg-torrent --ip'`) |
| Beszel (Live Metrics) | `https://vault.tail04b7a1.ts.net:8456` | Complete first-run admin setup, then copy the Hub's public SSH key into `services.vaultMetrics.agent.publicKey` (`hosts/vault/default.nix`) and `workstation.metricsAgent.publicKey` (`hosts/hsiq/default.nix`) |
| RomM (Retro Games NAS) | `https://vault.tail04b7a1.ts.net:8457` / `http://games.home` | Plug Extreme Pro SSD into `vault` (`/mnt/extreme-pro/retro` auto-mounts `nofail`); add `IGDB`/`SteamGridDB`/`RetroAchievements` keys to `romm.env` in `secrets/vault.yaml`; use HTTPS (`:8457`) for EmulatorJS browser audio (`AudioWorklet`/`SharedArrayBuffer`); auto-mounted read-only via SMB3 at `/mnt/retro` (`hsiq`) and `~/Mounts/retro` (`steamdeck`) |

### Format & Run Checks

```bash
nix fmt
nix flake check # formatting, statix, deadnix, shellcheck, actionlint, sops, skills, bitron-gate-tests, plasma-shortcuts, nixvim-smoke, tmux-kitty-smoke, dev-env-smoke, cli-scripts, templates, deploy-rs
# Run the NixOS VM integration tests:
nix build --no-link ~/nixos#vault-test
nix build --no-link ~/nixos#vault-media-test
nix build --no-link ~/nixos#workstation-test
nix build --no-link ~/nixos#workstation-backup-test
nix build --no-link ~/nixos#anon-vm-test
```

### Enable UEFI Secure Boot (`lanzaboote`) on a Workstation

Workstations install `sbctl` and support opt-in Secure Boot signing via `workstation.secureBoot.enable` (which disables the `systemd-boot` kernel command-line editor, enables `security.tpm2`, and includes `/var/lib/sbctl` in encrypted workstation Restic backups).

- **Existing workstation** (with UEFI Secure Boot in Setup Mode):
  ```bash
  sudo sbctl create-keys
  # Set `workstation.secureBoot.enable = true;` in hosts/<host>/default.nix, then:
  nh os switch ~/nixos
  sudo sbctl verify
  sudo sbctl enroll-keys --microsoft
  ```
- **Fresh workstation install**: pass `--secure-boot` to `nixos-bootstrap` or `bootstrap-remote` (which scaffolds `workstation.secureBoot = { enable = true; autoProvision = true; };` to auto-generate keys and prepare `systemd-boot` auto-enrollment on first boot; remove `autoProvision = true;` after enrollment for strict `allowUnsigned = false`).

### Off-Site `hsiq` Workstation Restic Backups (`sops-nix`)

`hsiq` runs daily encrypted Restic backups of essential keys/configs, user directories, and synced device data (`~/Sync/steamdeck`, `~/Sync/pixel`, `~/Sync/tablet`, `~/Sync/iptv`, and `~/Sync/notes` via `extraPaths`) to both **Google Drive** (`rclone:gdrive:hsiq-restic`) and **`vault`'s Extreme Pro SSD** (`rest:https://vault.tail04b7a1.ts.net:8458/hsiq-restic` via Tailscale-only `restic-rest-server`, skipped cleanly when offline/unplugged), with `ntfy.sh` failure alerts. Secrets live encrypted in `secrets/hsiq.yaml` and are decrypted via `/home/hsiq/.config/sops/age/keys.txt`.

To trigger, inspect, verify, or restore workstation backups manually:

```bash
sudo systemctl start restic-backups-workstation.service
sudo restic-workstation snapshots
sudo restic-workstation-verify
sudo restic-workstation restore latest --target /tmp/hsiq-restore
```

### Off-Site `vault` Restic Backups to Google Drive (`sops-nix`)

`vault` runs daily encrypted Restic backups of `/var/backup/vaultwarden`, daily `zstd`-compressed PostgreSQL dumps (`/var/backup/postgresql/all.sql.zstd` for Atuin, Miniflux, Linkding, and RomM), `/var/lib/linkding`, `/var/lib/ntfy-sh`, `/var/lib/syncthing/steamdeck`, and media metadata DBs to both **Google Drive** (`rclone:gdrive:vaultwarden-restic`, using least-privilege `drive.file` scope) and the attached **Extreme Pro SSD** (`/mnt/extreme-pro/backups/vault-restic`, skipped cleanly when unplugged; CLI: `restic-vaultwarden-extreme-pro`), alongside a Tailscale-only `restic-rest-server` (`:8458` → `/mnt/extreme-pro/backups/restic`) for `hsiq` and a browsable exFAT mirror of Steam Deck saves (`/mnt/extreme-pro/backups/steamdeck`). Secrets live encrypted in `secrets/vault.yaml` for both your admin age key and `vault`'s SSH host key.

To trigger or inspect backups manually on `vault`:

```bash
ssh hsiq@vault 'sudo systemctl start backup-vaultwarden.service postgresqlBackup.service restic-backups-vaultwarden.service'
ssh hsiq@vault 'sudo restic-vaultwarden snapshots'
ssh hsiq@vault 'sudo restic-vaultwarden-verify'
```

#### Restore `vault` from Off-Site Restic Backup (Disaster Recovery)

If `vault`'s NVMe fails or you rebuild `vault` on new hardware:

1. Provision the new host with `nixos-anywhere` (see [Bootstrap a New `vault` Server](#bootstrap-a-new-vault-server-nixos-anywhere--disko)) and authenticate it on Tailscale (`sudo tailscale up`).
2. Update the `vault` age recipient in `.sops.yaml` with the new host's SSH key, re-encrypt `secrets/vault.yaml`, commit, and redeploy so `sops-nix` decrypts the Restic & `ntfy.sh` secrets:
   ```bash
   ssh-keyscan -t ed25519 vault | ssh-to-age
   # Replace the `&vault` key in .sops.yaml with the output above, then:
   sops updatekeys secrets/vault.yaml
   git add .sops.yaml secrets/vault.yaml && git commit -m "rotate vault sops host key"
   deploy-vault
   ```
3. Restore the latest Restic snapshot into `/var/lib/vaultwarden` on `vault`:
   ```bash
   ssh hsiq@vault '
     set -euo pipefail
     sudo systemctl stop vaultwarden.service
     sudo rm -rf /tmp/vw-restore
     sudo restic-vaultwarden restore latest --target /tmp/vw-restore
     sudo rm -f /var/lib/vaultwarden/db.sqlite3 /var/lib/vaultwarden/db.sqlite3-wal /var/lib/vaultwarden/db.sqlite3-shm
     sudo cp -a /tmp/vw-restore/var/backup/vaultwarden/. /var/lib/vaultwarden/
     sudo chown -R vaultwarden:vaultwarden /var/lib/vaultwarden
     sudo rm -rf /tmp/vw-restore
     sudo systemctl start vaultwarden.service
     sudo systemctl status vaultwarden.service --no-pager
   '
   ```
4. Optionally restore PostgreSQL databases (`atuin`, `miniflux`, `linkding`) and Linkding assets from the same snapshot:
   ```bash
   ssh hsiq@vault '
     set -euo pipefail
     sudo systemctl stop atuin.service miniflux.service linkding.service linkding-background-tasks.service
     sudo rm -rf /tmp/vault-restore
     sudo restic-vaultwarden restore latest --target /tmp/vault-restore
     zstdcat /tmp/vault-restore/var/backup/postgresql/all.sql.zstd | sudo -u postgres psql -v ON_ERROR_STOP=1
     sudo cp -a /tmp/vault-restore/var/lib/linkding/. /var/lib/linkding/
     sudo chown -R linkding:linkding /var/lib/linkding
     sudo rm -rf /tmp/vault-restore
     sudo systemctl start atuin.service miniflux.service linkding.service linkding-background-tasks.service
   '
   ```

### Bootstrap a New Workstation

#### Option 1: On-Machine Installer ISO (`nixos-bootstrap`)

1. Build and flash the custom installer ISO (includes `git`, `disko`, `restic`, `rclone`, `sops`, `age`, flakes, SSH key, and `nixos-bootstrap`):
   ```bash
   nix build ~/nixos#installer-iso
   sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```
2. Boot the target machine from the USB drive and run:
   ```bash
   sudo nixos-bootstrap
   ```
   Interactive mode prompts for hostname, disk, filesystem (`ext4` or `btrfs`), bootloader (`grub` or `systemd-boot`), swap size, LUKS2 encryption, hardware profile (laptop, GPU, YubiKey), backups, and user password — or pass flags directly:

| Flag | Default | Description |
| --- | --- | --- |
| `--host <name>` | *(prompt)* | Hostname to configure (scaffolds `hosts/<name>/` if new) |
| `--disk <device>` | *(prompt)* | Target block device to wipe and partition (e.g. `/dev/nvme0n1`) |
| `--fs <ext4\|btrfs>` | `ext4` | Root filesystem (`btrfs` creates `@`, `@home`, `@nix`, `@log` subvolumes with `compress=zstd` + `autoScrub`) |
| `--bootloader <grub\|systemd-boot>` | `grub` | Hybrid BIOS/UEFI `grub`, or pure-UEFI `systemd-boot` |
| `--swap-size <size\|none>` | `4G` | Swap partition size (`none` disables swap) |
| `--encrypt` / `--luks-password <pass>` | off | LUKS2 full-disk encryption for root + random-key swap |
| `--laptop` | off | Enables `workstation.laptop.enable` (`power-profiles-daemon`, `upower`, Intel-only `thermald`, `libinput`, lid suspend) |
| `--gpu <none\|intel\|amd\|nvidia\|nvidia-open>` | `none` | Configures `workstation.gpu` driver & hardware acceleration profile |
| `--no-yubikey` | off | Disables `workstation.yubikey.enable` (PAM U2F, `pcscd`, udev auto-lock) |
| `--secure-boot` | off | Enables `workstation.secureBoot` (`lanzaboote` auto-provisioning, TPM2; requires `systemd-boot`) |
| `--enable-backup` / `--backup-repo <url>` | off | Enables `services.workstationBackup` (default repo: `rclone:gdrive:<host>-restic`) |
| `--age-key-file <path>` | — | Installs your `sops` age private key to `~/.config/sops/age/keys.txt` (`0600`) |
| `--restore-from <repo>` | — | Restores user data & keys from a Restic snapshot (`--restore-snapshot`, default `latest`) |
| `--tailscale-authkey-file <path>` | — | Installs a one-time Tailscale auth key for automatic first-boot join |
| `--git-commit` | off | Commits scaffolded `hosts/<host>/` files inside `/home/hsiq/nixos` |

#### Option 2: Remote Provisioning (`nixos-anywhere`)

Boot the target machine from the custom installer ISO (reachable at `root@nixos-installer.local` with your SSH key pre-authorized), then provision it from your existing workstation:

```bash
nix run ~/nixos#bootstrap-remote -- \
  --host thinkpad \
  --target root@nixos-installer.local \
  --disk /dev/nvme0n1 \
  --fs btrfs \
  --bootloader systemd-boot \
  --encrypt \
  --laptop \
  --gpu intel \
  --enable-backup \
  --age-key-file ~/.config/sops/age/keys.txt \
  --git-commit
```

This scaffolds `hosts/<name>/` locally, transfers LUKS keys (`--disk-encryption-keys`) and optional secrets (`--extra-files`) over SSH, runs `nixos-anywhere` + `disko`, generates `hardware-configuration.nix`, and replaces the temporary LUKS keyfile with `askPassword = true`.

#### Disaster-Recovery Workstation Restore (Bootstrap + Restic)

To rebuild a workstation from scratch and restore `~/.ssh`, `~/.gnupg`, `~/.yubico`, `~/.config/sops`, and user directories in a single pass, mount a USB containing your `age` private key (`keys.txt`) on the live installer and run:

```bash
sudo nixos-bootstrap \
  --host hsiq-new \
  --disk /dev/nvme0n1 \
  --fs btrfs \
  --bootloader systemd-boot \
  --encrypt \
  --enable-backup \
  --backup-repo rclone:gdrive:hsiq-restic \
  --age-key-file /mnt/usb/keys.txt \
  --restore-from rclone:gdrive:hsiq-restic \
  --git-commit
```

`nixos-bootstrap` automatically decrypts `restic/password` and `restic/rclone_conf` from `secrets/hsiq.yaml` using your age key, restores the latest snapshot into `/mnt`, and fixes ownership on `/home/hsiq`.

### Test Workstation Bootstrap in a Local QEMU/KVM VM

Test your local working tree end-to-end inside a QEMU/KVM virtual machine (no push required):

```bash
# Automated install + boot into a graphical KDE Plasma 6 QEMU window (user: hsiq / pass: nixos):
./scripts/test-vm.sh
# or via flake app:
nix run ~/nixos#test-vm

# Test Btrfs + LUKS2 encryption + OVMF UEFI (systemd-boot) + laptop profile:
./scripts/test-vm.sh --fs btrfs --bootloader systemd-boot --encrypt --luks-password nixos --laptop --no-yubikey --git-commit

# Boot installer ISO and drop into SSH to test interactive prompts manually:
./scripts/test-vm.sh --interactive

# Re-boot an already-installed VM disk without reinstalling:
./scripts/test-vm.sh --boot-only

# Clean up temporary VM disks and logs (.vm-test/):
./scripts/test-vm.sh --clean
```

### Bootstrap a New `vault` Server (`nixos-anywhere` + `disko`)

1. Build and flash the custom installer ISO (SSH key pre-authorized, reachable at `root@nixos-installer.local`), then boot the target machine from it:
   ```bash
   nix build ~/nixos#installer-iso
   sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```
2. Run `nixos-anywhere` (partitions `/dev/nvme0n1` with `disko`, installs NixOS, and updates `hosts/vault/hardware-configuration.nix`):
   ```bash
   nix run github:nix-community/nixos-anywhere -- \
     --flake ~/nixos#vault \
     --generate-hardware-config nixos-generate-config ./hosts/vault/hardware-configuration.nix \
     --target-host root@<vault-live-ip>
   ```
3. Authenticate the new server on Tailscale (`sudo tailscale up`) with MagicDNS and HTTPS Certificates enabled in the Tailscale Admin Console.

### Portable Dev Environment: Shell, Git UX, NixVim, Tmux & Kitty (Linux & Apple Silicon macOS)

Install your complete unified terminal & shell environment (`shell` Zsh/Powerlevel10k/19 Catppuccin CLIs + `nixvim` + `tmux` with `ts`/`ta` sessionizer + `kitty` + `dev-env-setup`) per-user on any Linux (`x86_64-linux`, `aarch64-linux`) or Apple Silicon macOS (`aarch64-darwin`) machine without Home Manager or colliding with corporate work configs:

```bash
# 1. Install the complete portable bundle:
nix profile add github:hitalosiqueira/nixos#dev-env
# (On Nix < 2.29 or Lix, use: nix profile install --no-write-lock-file --priority 4 github:hitalosiqueira/nixos#dev-env)

# 2. One-time idempotent setup (appends 1 hook to ~/.zshrc — or auto-detects
#    ~/.zshrc.mine when ~/.zshrc is symlinked by Home Manager/nix-darwin —
#    installs self-contained Catppuccin configs for kitty/bat/btop/yazi/lazygit,
#    configures local-only Atuin, adds identity-free Git UX include, and installs
#    JetBrainsMono Nerd Font on macOS):
dev-env-setup

# 3. (Optional on macOS) Map Caps Lock -> Ctrl via user LaunchAgent (reversible):
dev-env-setup --caps-to-ctrl
# Revert anytime with: dev-env-setup --undo-caps-to-ctrl

# Inspect setup & macOS diagnostics:
dev-env-setup --status

# Upgrade everything atomically later:
nix profile upgrade dev-env
# (On Nix < 2.29 or Lix: nix profile upgrade --no-write-lock-file --all)
```

Machine-local overrides (work `PATH`s, corporate proxies, custom `TMUX_SESSIONIZER_DIRS`, or `NO_TMUX=1`) live in `~/.zshrc.local` (seeded on first run, never overwritten). Personal Atuin sync (`vault`), personal Git email, and YubiKey signing are strictly excluded from portable installs.

Individual packages can also be tried or installed standalone:

```bash
nix run github:hitalosiqueira/nixos#nixvim
nix run github:hitalosiqueira/nixos#tmux
nix run github:hitalosiqueira/nixos#kitty
nix profile add github:hitalosiqueira/nixos#shell
```

Alternatively, import the opt-in Home Manager modules in a personal flake:

```nix
inputs.hsiq-nixos.url = "github:hitalosiqueira/nixos";

# In your Home Manager configuration:
imports = [
  inputs.hsiq-nixos.homeModules.nixvim
  inputs.hsiq-nixos.homeModules.tmux
  inputs.hsiq-nixos.homeModules.kitty
  inputs.hsiq-nixos.homeModules.shell
  inputs.hsiq-nixos.homeModules.git
];
myNixvim.enable = true;
myTmux.enable = true;
myKitty.enable = true;
myShell.enable = true;
myGit.enable = true;
```

### Steam Deck (SteamOS) Integration

1. **One-time prerequisites on the Steam Deck** (Desktop Mode → Konsole):
   ```bash
   passwd
   sudo systemctl start sshd
   ```
2. **Provision or upgrade the Steam Deck from `hsiq`** (update-proof without disabling `steamos-readonly`; supports `--hostname <name>`, `--upgrade`, `--skip-flatpaks`, `--skip-harvest`, `--skip-cli`):
   ```bash
   nix run ~/nixos#steamdeck-setup -- deck@steamdeck.local
   ```
3. **Verify key-based SSH & health over Tailscale, then disable SSH password auth**:
   ```bash
   deck status
   nix run ~/nixos#steamdeck-setup -- --harden-ssh steamdeck
   ```
4. **Auto-pair Syncthing & trigger first save/screenshot harvest** (Tailscale-only `tcp://:22000`, global discovery & relays disabled; pairs `steamdeck`, `hsiq`, and always-on `vault` so `~/Sync/steamdeck` is backed up daily via Restic on `hsiq`/`vault` and mirrored daily via exFAT-safe `rsync` to `/mnt/extreme-pro/backups/steamdeck` whenever the SanDisk Extreme Pro SSD is attached to `vault`):
   ```bash
   deck sync-pair          # supports --no-vault or --vault-only
   deck harvest
   ```
5. **Stream Steam Deck → `hsiq` (one command or Vicinae `Stream Steam Deck`)**:
   - First time only: run `stream-on`, tunnel Sunshine UI (`ssh -L 47990:127.0.0.1:47990 steamdeck` → `https://127.0.0.1:47990`), and pair Moonlight on `hsiq` with `steamdeck.local` (and `steamdeck` for remote streaming).
   - Daily use: run `deck stream` (or launch **Stream Steam Deck** in Vicinae). It starts Sunshine, auto-selects `steamdeck.local` on LAN (native 1500 MTU) or `steamdeck` over Tailscale, launches Moonlight under `gamemoderun` (pass `--no-gamemode` to disable), and stops Sunshine automatically on exit.
   - Tip: disable **Enable Wifi Power Management** in Steam Deck **Settings → System → Developer Mode → Developer** to prevent Wi-Fi stutter spikes.
6. **Deskflow KVM, File Access & Exit Node**:
   - **Keyboard/Mouse/Clipboard**: Launch **Deskflow** on `hsiq` (server, allowed on `tailscale0:24800` only) and on the Deck in Desktop Mode (client → `hsiq:24800`).
   - **Files**: `deck mount` / `deck umount` (`~/Mounts/steamdeck` via `sshfs`) or `deck push <files> [dst]` / `deck pull <src> [dst]`.
   - **Exit Node (`vault`)**: Once `vault` is deployed, run `ssh hsiq@vault 'sudo tailscale set --advertise-exit-node'` and approve it in the Tailscale Admin Console. Then toggle `deck vpn on` / `deck vpn off` on hotel/public Wi-Fi.
   - **Vaultwarden**: Open `https://vault.tail04b7a1.ts.net` in the Deck browser or point the Bitwarden Flatpak at your self-hosted server URL.
7. **Retro Game NAS, Travel Mode, On-Demand Native Ports & Maintenance**:
   - **Hybrid NVMe / SD / Vault NAS library**: `steamdeck-setup` configures a read-only SMB3 automount with `cache=loose,actimeo=60,rsize=4194304` at `~/Mounts/retro`, grants Flatpak emulators access to `~/Mounts/retro:ro`, `~/Emulation`, and `/run/media/deck`, sets RetroArch `cache_directory`, and installs `deck-emu-sync` (auto-refreshed hourly by `deck-emu-sync.timer` while respecting `travel` mode) + the on-Deck `Retro ROM Storage Manager` GUI (`deck-emu-pin-gui`, including Native Linux Ports install/remove). In `hybrid` mode (`deck emu mode hybrid`), ES-DE reads `~/Emulation/roms-library` where symlinks resolve with **NVMe > SD Card > Vault NAS** precedence so pinned games load locally while unpinned games stream on demand; `deck emu mode travel` hides NAS symlinks offline without breaking favorites or artwork.
   - **Per-game pinning**: `deck emu pin [sys] [--nvme|--sd]` (or `Retro ROM Storage Manager` on the Deck) copies selected games directly from `vault` SMB3 to NVMe or SD card (auto-including `.m3u` discs and moving across tiers cleanly); `deck emu unpin [sys]` deletes local copies and flips symlinks back to `vault`; `deck emu list [sys]` shows pinned games and free space.
   - **Native ports**: `deck emu port list` / `install` / `remove` (or `Retro ROM Storage Manager` → `Native Linux Ports` on the Deck) manages the `.tar` native port archives in `/home/deck/Mounts/retro/roms/linux/` directly onto Deck NVMe over SMB3.
   - **Upgrades, Flatpaks, telemetry & storage cleanup**: `deck update` upgrades binaries/Flatpaks (Bitwarden, Deskflow, VLC, ProtonUp-Qt, Flatseal, Heroic, Jellyfin Media Player, Moonlight), installs a Tailscale-only Beszel metrics agent (`steamdeck:45876`) and Atuin shell history sync (`https://vault.tail04b7a1.ts.net:8444`; one-time login via `ssh -t steamdeck '~/.local/bin/atuin login -u hsiq && ~/.local/bin/atuin sync'`), and runs `deck status` drift checks (`sunshine-deck.service`, KMS `setcap`, passwordless sudoers, MagicDNS); `deck clean [--dry-run]` safely finds and removes orphaned Steam `compatdata`/`shadercache` folders while preserving installed games and non-Steam shortcuts.

### Home Cinema, Media & Android TV Projector (`hsiq` & `vault`)

```bash
# Track & sync YouTube playlists into Jellyfin (pass --max 0 for full playlist, --keep-watched to disable auto-prune):
media playlist add "Series Name" "<youtube-playlist-url>" --video --max 0 --keep-watched
media playlist sync            # trigger immediate sync + Jellyfin refresh
media scan                     # manually refresh Jellyfin libraries
jf                             # launch native jellyfin-desktop

# Android TV / Google TV projector wireless ADB control:
projector setup                # first-time wireless ADB pairing
movie-night                    # or `projector movie` / Vicinae "Projector Movie Night"
game-night                     # or `projector game` (WoL docked Steam Deck + launch Moonlight; also auto-triggered by Switch Pro Controller via vault)
ssh -t vault vault-moonlight bt-pair  # pair Switch Pro Controller to vault's USB BT dongle (wired HDMI Moonlight kiosk)
ssh -t vault vault-moonlight pair     # pair vault Moonlight kiosk with Steam Deck Sunshine (1080p60 @ 30 Mbps over wired Gigabit)
ssh vault vault-moonlight start       # start / stop / ui / status for vault's on-demand HDMI Moonlight kiosk (also auto-starts on controller connect)
```

### Android Fleet Integration (`Pixel 9 Pro XL` & `Galaxy Tab S7+`)

1. **KDE Connect (Tailscale-only notifications, clipboard, battery, file drops)**:
   - On `hsiq`, `workstation.kdeconnect.tailscaleOnly = true` restricts ports `1714–1764` to `tailscale0` so they are never exposed on untrusted Wi-Fi, and `kdeconnect-sync-peers` registers `pixel-9-pro-xl`, `tab-s7-de-hitalo`, and `steamdeck`.
   - Install **KDE Connect** on your Android device, open **⋮ → Add devices by IP**, add `hsiq`'s Tailscale IP (`100.69.146.0`), pull down to refresh, and accept the pairing prompt in Plasma.
2. **Wireless ADB, `phone` & `tablet` CLIs (`scrcpy` + `v4l2loopback`, multi-device serial-isolated)**:
   - Enable **Settings → Developer options → Wireless debugging**, tap **Pair device with pairing code**, and run once on `hsiq`:
     ```bash
     phone pair <host:port> <6-digit-code>    # Pixel 9 Pro XL
     tablet pair <host:port> <6-digit-code>   # Galaxy Tab S7+
     ```
   - Connect, mirror, or stream the Pixel camera (`/dev/video10`, `"Pixel Webcam"`):
     ```bash
     phone connect && phone mirror            # or Vicinae -> "Mirror Pixel 9 Pro XL"
     phone webcam                             # streams Pixel camera to /dev/video10
     tablet connect && tablet mirror          # or Vicinae -> "Mirror Galaxy Tab S7+"
     tablet status                            # also included in syshealth --tablet / --all
     ```
3. **Syncthing Sync (`~/Sync/pixel`, `~/Sync/tablet`, `~/Sync/notes`, `~/Sync/iptv` + `vault` always-on peer)**:
   - Pair device folders, Obsidian notes, and cross-device VLC IPTV playlists over Tailscale-only Syncthing:
     ```bash
     tablet sync-pair <TABLET-DEVICE-ID>
     note sync-pair tablet <TABLET-DEVICE-ID>
     note sync-unpair steamdeck --delete-remote-folder  # isolate notes from Steam Deck
     iptv sync-pair vault && iptv sync-pair tablet <TABLET-DEVICE-ID>
     ```
4. **Steam Deck ↔ Galaxy Tab S7+ Display & Second Monitor (Standalone, 16:10 Native Match)**:
   - **Mirror / Larger Screen** (Game Mode or Desktop Mode): enable boot-time Sunshine (`deck sunshine enable`) or toggle on-demand via **Toggle Sunshine Stream** on the Deck, then connect **Moonlight** on the Galaxy Tab S7+ to `steamdeck.local` (LAN), `steamdeck` (Tailscale), or over USB-C tethering.
   - **Extended 2nd Monitor** (Desktop Mode — multitasking or Cemu Wii U / DS / 3DS dual-screen with S Pen touch): launch **Tablet Extended Monitor** or **Cemu Dual Screen (Wii U)** in Moonlight (or run `deck second-screen start --res 1920x1200` / **Tablet Second Monitor** on Deck). Supports hardware/HDMI-dummy secondary outputs and Plasma 6 Wayland `krfb-virtualmonitor` while keeping `eDP-1` enabled.
5. **Cross-Device IPTV (`VLC` + `iptv` CLI)**:
   - Manage playlists in `~/Sync/iptv`: `iptv fetch <name> <url>`, `iptv refresh`, `iptv play`, `iptv channel` (fuzzy search in VLC or `--mpv`). Open `Sync/iptv` in VLC on Galaxy Tab S7+, Pixel, and Steam Deck.

### Antigravity CLI (`agy`), Persistent Context & Declarative Skills

Google Antigravity CLI (`agy`) is installed via `home-manager/antigravity.nix` alongside declarative cross-session context and skills:

- **Persistent session context**:
  - **Workspace** (`AGENTS.md` at repo root): automatically loaded in every new session inside `~/nixos` (hosts, architecture, invariants, skills, and verification commands).
  - **Global** (`home-manager/GEMINI.md` → `~/.gemini/config/GEMINI.md`): automatically loaded in every new `agy` session across all directories (workflow preferences, workstation/fleet environment, and dev stacks).
- **Global skills** (`~/.gemini/config/skills/`, active in any directory): stored under `home-manager/skills/<name>/SKILL.md` (`learn-anything`, `commit-message`, `vault-projects`) and linked per-file via `home.file` so `~/.gemini/config/skills/` remains writable for ad-hoc skills.
- **Workspace skills** (active only inside `~/nixos`): stored under `.agents/skills/<name>/SKILL.md` (`declarative-nixos`).
- **Validation**: `nix flake check` (`checks.x86_64-linux.skills`) validates YAML frontmatter, directory/name matching, the 24 KB per-file rule cap on `AGENTS.md` / `GEMINI.md`, and Home Manager wiring.

### Update Flake Inputs

```bash
nix flake update
```

### Development Shells

Enter the default NixOS repo dev shell (`nixfmt`, `statix`, `deadnix`, `shellcheck`, `actionlint`, `gitleaks`, `sops`, `age`, `ssh-to-age`, `deploy-rs` — also auto-loaded via `.envrc` + `direnv`, which configures `.githooks` automatically):

```bash
nix develop ~/nixos
```

Enter language development shells:

```bash
nix develop ~/nixos#go      # or Zsh alias: ngo   (go, gopls, delve)
nix develop ~/nixos#python  # or Zsh alias: npy   (python3, uv, ruff, basedpyright)
nix develop ~/nixos#node    # or Zsh alias: nnode (nodejs, pnpm, typescript, typescript-language-server)
nix develop ~/nixos#rust    # or Zsh alias: nrust (rustc, cargo, clippy, rustfmt, rust-analyzer)
```

Scaffold a new project repository with a standalone `flake.nix`, `.envrc` (`use flake`), and `.gitignore`:

```bash
nix flake init -t ~/nixos#go      # or #python, #node, #rust
direnv allow
```

## Keybindings Reference

### KDE Plasma 6

| Shortcut | Action |
| --- | --- |
| `Meta + Return` | Open terminal (`kitty`) |
| `Meta + B` | Open browser (`brave`) |
| `Meta + D` | Open launcher (`vicinae`) |
| `Meta + V` | Open clipboard history (`vicinae`) |
| `Meta + Space` | Overview |
| `Meta + Q` | Close window |
| `Meta + H/J/K/L` | Focus window left / down / up / right |
| `Meta + Shift + H/J/K/L` | Quick-tile window left / down / up / right |
| `Meta + T` | Open KWin custom tile editor (50/50 layout, `Shift + Drag` to tile) |
| `Meta + Shift + F` / `Meta + F` | Maximize / Fullscreen window |
| `Meta + 1..0` | Switch to desktop 1–10 (in dual-monitor mode, `1–9` switch external monitor; `0` focuses static `eDP-*`) |
| `Meta + Shift + 1..0` | Move window to desktop 1–10 (in dual-monitor mode, `0` sends window to static `eDP-*`) |
| `Meta + Ctrl + H/L` | Switch to previous / next desktop |
| `Meta + Ctrl + Shift + H/L` | Move window to previous / next desktop |
| `Meta + Alt + H/J/K/L` | Focus screen left / below / above / right |
| `Meta + Alt + Shift + H/J/K/L` | Move window one screen left / down / up / right |
| `Meta + O` / `Meta + Shift + O` | Focus next screen / move window to next screen |
| `Meta + P` | Display mode OSD (Extend / External Only / Laptop Only / Mirror) |
| `Meta + Esc` | Lock session |

### Tmux

| Shortcut | Action |
| --- | --- |
| `Ctrl + H/J/K/L` | Navigate seamlessly across Neovim splits & tmux panes |
| `<prefix> h/j/k/l` | Resize pane by 5 cells |
| `<prefix> \|` / `<prefix> -` | Split pane horizontally / vertically in current working directory |
| `<prefix> Ctrl-s` / `<prefix> Ctrl-r` | Manually save / restore tmux session (`tmux-resurrect`; also auto-saves every 15m via `tmux-continuum`) |
| `<prefix> f` / `<prefix> a` | Open `tmux-sessionizer` popup (projects / `agy` conversations; `Ctrl-A` / `Ctrl-P` toggles modes) |
| `<prefix> A` | Open floating `agy agentview` popup |
| `<prefix> r` | Reload tmux configuration |

### NixVim (`Leader = Space`)

| Shortcut | Action |
| --- | --- |
| `<leader>sf` / `<leader>sw` | Telescope find files / live grep |
| `<leader>sb` / `<leader>so` | Telescope buffers / recent files |
| `<leader>sh` / `<leader>sc` / `<leader>a` / `<leader>st` | Telescope help / commands / grep word under cursor / TODO comments |
| `<leader>oo` / `<leader>os` / `<leader>on` | Obsidian quick switch / search vault / new note (`~/Sync/notes`) |
| `<leader>od` / `<leader>ob` / `<leader>ot` | Obsidian today's daily note / backlinks / insert template |
| `gd` / `gD` / `gi` / `gr` | LSP definition / declaration / implementation / references |
| `K` / `<leader>k` | LSP hover / signature help |
| `<leader>ca` / `<leader>rn` | LSP code action / rename |
| `[d` / `]d` | Previous / next diagnostic |
| `-` | Open parent directory file explorer (`oil.nvim`) |
| `<leader>xx` / `<leader>xd` / `<leader>xt` | Toggle workspace / buffer diagnostics / TODOs (`trouble.nvim`) |
| `<leader>j` / `<leader>J` | Flash jump / Flash Treesitter selection (`flash.nvim`) |
| `<leader>gd` / `<leader>gh` | Open Git diffview / file Git history (`diffview.nvim`) |
| `<leader>f` | Format buffer (`conform.nvim` with LSP fallback; also runs on save) |
| `<leader>tt` / `<leader>tf` / `<leader>ts` / `<leader>tr` | Run nearest / file / suite / last test |
| `Ctrl + H/J/K/L` | Navigate splits & tmux panes |
| `<leader>y` / `<leader>Y` | Yank to system clipboard |
| `<leader>p` (visual) | Paste without overwriting yank register |
