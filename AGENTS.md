# Repository Context — `~/nixos`

Multi-host declarative NixOS (`26.11`, `x86_64-linux`) flake managing workstations, a headless Vaultwarden server, a custom installer ISO, Home Manager, NixVim, and Plasma Manager.

## Hosts

- **`hsiq`** (`hosts/hsiq/default.nix`) — Primary workstation: KDE Plasma 6 (Wayland + `plasma-manager`), Home Manager, NixVim, AMD GPU, UEFI Secure Boot (`lanzaboote`), YubiKey PAM U2F/udev, USBGuard, Lenovo battery conservation, PipeWire RNNoise mic, Tailscale-locked Syncthing/Deskflow/KDE Connect, `v4l2loopback` Pixel webcam, SMB3 retro NAS automount (`/mnt/retro`), ephemeral Tor `anon-vm`, Beszel metrics agent, and daily Restic backups.
- **`vault`** (`hosts/vault/default.nix`) — Headless server over Tailscale + LAN `.home`: Vaultwarden (`:443`), Glance portal (`:8442` / `vault.home`), `ntfy` (`:8443`), Atuin (`:8444`), Miniflux (`:8445`), Linkding (`:8446`), AdGuard Home (`:8447` / `:53`), opt-in Bitron Gate (`:8448`), Jellyfin (`:8449` / `media.home`), Seerr (`:8450` / `requests.home`), `*arr` (`:8451–8454`) + opt-in WireGuard-netns qBittorrent (`:8455`), Beszel metrics (`:8456`), RomM retro game NAS (`:8457` / `games.home`, SMB3 `//192.168.1.141/retro`), and Tailscale-only Restic REST server (`:8458`) behind Caddy HTTPS (`https://vault.tail04b7a1.ts.net`), plus daily dual-target Restic backups (Google Drive + Extreme Pro SSD `/mnt/extreme-pro/backups`), always-on Syncthing peer, house chore reminders, push failure/heartbeat alerts, and Tailscale exit-node routing.
- **`installer`** (`hosts/installer/default.nix`) — Custom minimal live ISO with pre-authorized SSH key, Avahi, `disko`, `sops`/`age`, and `nixos-bootstrap`.

## Repository Map

| Path | Responsibility |
| :--- | :--- |
| `flake.nix` | Flake inputs, hosts, `deploy-rs`, apps (`bootstrap-remote`, `test-vm`, `steamdeck-setup`), devShells, templates, and checks |
| `lib/` | Shared `identity.nix` (`username`, `fullName`, `email`, `sshKeys`) and `systemd.nix` (`hardenedServiceConfig`) |
| `modules/common.nix` | Cross-host Nix settings, GC, `zramSwap`, `nftables`, sysctl hardening, DoT, Avahi, Tailscale |
| `modules/workstation.nix` + `modules/workstation/` | Reusable workstation subsystems (`anon-vm`, `desktop`, `devices`, `hardware`, `security`, `syshealth`) |
| `modules/*.nix` | Server & backup modules (`adguardhome`, `atuin-server`, `bitron-gate`, `chore-reminders`, `linkding`, `media-server`, `miniflux`, `ntfy-alerts`, `ntfy-server`, `projector-game-trigger`, `remote-access`, `retro-nas`, `syncthing-vault`, `vault-alerts`, `vault-backup`, `vault-metrics`, `vault-moonlight`, `vault-portal`, `vaultwarden`, `vpn-netns`, `workstation-backup`) |
| `home-manager/` | User modules (`antigravity`, `brave`, `dev-env/`, `electronics`, `git/`, `iptv`, `kdeconnect`, `kitty/`, `lib/`, `media`, `mpv`, `nixvim/`, `obsidian`, `phone`, `plasma`, `projector`, `shell/`, `skills/`, `ssh`, `steamdeck`, `tablet`, `tmux/`, `vicinae`) |
| `secrets/` | SOPS-encrypted host secrets (`hsiq.yaml`, `vault.yaml`; recipients in `.sops.yaml`) |
| `scripts/` | Bootstrap, Steam Deck provisioning, and local QEMU VM test harness (linted by `shellcheck`) |
| `templates/` | Standalone project templates (`go`, `node`, `python`, `rust`) |
| `tests/` | NixOS VM integration tests (`anon-vm.nix`, `vault.nix`, `vault-media.nix`, `workstation.nix`, `workstation-backup.nix`) |
| `.agents/skills/` | Workspace Antigravity skills (`declarative-nixos`) |

## Core Invariants

1. **Declarative-first**: Express all system state in `modules/` and user state in `home-manager/`. Never rely on manual `/etc` or `~/.config` edits or `nix-env -i`.
2. **Opt-in modules**: Expose reusable features with `lib.mkEnableOption` / `lib.mkOption` and toggle them per host in `hosts/<host>/default.nix`.
3. **Writable parent dirs**: Use per-file `home.file."path/to/file".source = ...` inside app-managed directories (e.g., `~/.gemini/config/`) so apps can still write sibling files.
4. **Identity & secrets**: Reuse `lib/identity.nix`; store secrets exclusively SOPS-encrypted in `secrets/<host>.yaml`. Never commit plaintext secrets.
5. **Flake visibility**: Nix Flakes only evaluate git-tracked files—run `git add -N <new-file>` (or `git add`) before `nix flake check` or builds.
6. **Documentation sync**: Keep `README.md` (Features, Repository Structure, Usage) and `CHEATSHEET.md` in sync whenever capabilities, files, commands, or shortcuts change.

## Available Skills

- **`declarative-nixos`** (`.agents/skills/declarative-nixos/SKILL.md`): Activate for any NixOS/Home Manager/host/flake/script/template change in this repo.
- **`commit-message`** (`~/.gemini/config/skills/commit-message/SKILL.md`): Auto-detects this repo's imperative lowercase git history (`add ...`, `fix ...`, `update ...`, `document ...`).
- **`learn-anything`** (`~/.gemini/config/skills/learn-anything/SKILL.md`): Adaptive interactive tutor.
- **`vault-projects`** (`~/.gemini/config/skills/vault-projects/SKILL.md`): Read, triage, scope, and track desired projects stored in `~/Sync/notes`.

## Verification & Deploy Commands

```bash
nix fmt
nix flake check # formatting, statix, deadnix, shellcheck, actionlint, sops, skills, bitron-gate-tests, plasma-shortcuts, nixvim-smoke, tmux-kitty-smoke, dev-env-smoke, cli-scripts, templates, deploy-rs
nix build .#nixosConfigurations.hsiq.config.system.build.toplevel --dry-run
nix build .#nixosConfigurations.vault.config.system.build.toplevel --dry-run
nix build --no-link .#workstation-test   # or .#vault-test, .#vault-media-test, .#workstation-backup-test, .#anon-vm-test
update        # nh os switch ~/nixos (local workstation)
deploy-vault  # deploy ~/nixos#vault (rollback-safe over Tailscale)
```
