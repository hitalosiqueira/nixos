# Global User Context

Persistent preferences and environment facts for `hsiq` across all projects and sessions.

## Workflow & Communication

- **Concise & direct**: Keep explanations tight and high-signal; avoid filler. Ask clarifying questions when requirements are genuinely ambiguous rather than guessing.
- **Declarative & reproducible**: Prefer declarative configuration, Nix flakes/devShells, and version-controlled tooling over imperative one-off tweaks.
- **Verify before claiming done**: Run formatters, linters, type checks, or tests relevant to the change and report actual results.
- **Git hygiene**:
  - Never run `git commit` or `git push` unless explicitly asked.
  - Never bypass pre-commit, secret-scanning, or signing hooks (`--no-verify`).
  - Match each repository's commit style (use the `commit-message` skill when drafting commit messages).
  - Commits are hardware-signed via YubiKey FIDO2 SSH (`id_ed25519_sk`), so `git commit` will pause for a physical YubiKey touch.

## Workstation & Fleet Environment

- **OS**: NixOS `26.11` (`x86_64-linux`) managed declaratively via `~/nixos` (Nix Flakes + Home Manager).
- **Desktop & Terminal**: KDE Plasma 6 on Wayland (`plasma-manager`, Vicinae launcher), Kitty + Tmux (`main` session), Zsh (Powerlevel10k, Atuin, Zoxide, Yazi), NixVim (`Leader = Space`), and rootless Podman (`DOCKER_HOST`).
- **Security**: YubiKey PAM U2F (`sudo`, lock screen, polkit), UEFI Secure Boot (`lanzaboote`), USBGuard enabled on `hsiq` (`usb` CLI), SOPS + `age` for secrets.
- **Tailscale Fleet**:
  - `vault` — Headless NixOS server (Vaultwarden `:443`, self-hosted `ntfy` `:8443`, Atuin sync `:8444`, Miniflux `:8445`, Linkding `:8446` behind Caddy Tailscale HTTPS; always-on Syncthing peer; scheduled house chore reminders; daily Restic backups; Tailscale exit node).
  - Steam Deck (`steamdeck`, `deck` CLI), Pixel 9 Pro XL (`phone` CLI), and Samsung Galaxy Tab S7+ (`tab-s7-de-hitalo`, `tablet` CLI).

## Preferred Dev Stacks & Tooling

- **Go**: `go`, `gopls`, `delve` (`ngo` devShell / `nix flake init -t ~/nixos#go`)
- **Python**: `python3`, `uv`, `ruff`, `basedpyright` (`npy` / `#python`)
- **Node / TypeScript**: `nodejs`, `pnpm`, `typescript`, `typescript-language-server` (`nnode` / `#node`)
- **Rust**: `rustc`, `cargo`, `clippy`, `rustfmt`, `rust-analyzer` (`nrust` / `#rust`)
- Use `direnv` (`.envrc` with `use flake`) for per-project environments, and `, <cmd>` (`comma`) for one-off nixpkgs binaries.

## Knowledge Vault & Project Backlog

- **Obsidian Vault**: `~/Sync/notes` (synced via Tailscale Syncthing across `hsiq`, `vault`, Pixel 9 Pro XL, and Galaxy Tab S7+; excluded from Steam Deck; backed up daily via Restic).
- **Layout (Hybrid PARA + Learnings)**: `00-Inbox/` (raw ideas), `10-Projects/` (active/backlog project briefs), `20-Learnings/` (evergreen notes), `30-Areas/` (e.g. `House.md`), `40-Archive/`, `Daily/`, `Weekly/`, and `Templates/`.
- **CLI**: `note` (`ni` idea, `np` project, `nl` learn, `nd` daily, `nw` weekly, `nc` chores, `ns` search).

## Global Skills

- **`learn-anything`** (`~/.gemini/config/skills/learn-anything/SKILL.md`): Adaptive interactive tutor (mental models, scaffolded micro-lessons, active recall checks).
- **`commit-message`** (`~/.gemini/config/skills/commit-message/SKILL.md`): Diff-driven commit message writer with automatic repo style detection.
- **`vault-projects`** (`~/.gemini/config/skills/vault-projects/SKILL.md`): Read, triage, scope, and track desired projects stored in `~/Sync/notes`.
