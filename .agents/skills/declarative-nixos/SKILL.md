---
name: declarative-nixos
description: >-
  Guides declarative, reproducible NixOS and Home Manager changes in this
  repository and keeps README.md and CHEATSHEET.md in sync. Use whenever
  adding, modifying, or removing NixOS modules, Home Manager configs, hosts,
  scripts, templates, or flake checks in this repository.
---

# Documenting & Declarative NixOS

Follow these rules whenever modifying this NixOS flake repository so system
state stays 100% declarative, reproducible, and accurately documented.

## 1. Declarative-First Rules

1. **No imperative drift**: Never instruct or rely on manual `/etc` edits,
   `nix-env -i`, or ad-hoc `~/.config` mutations. Express system state in
   `modules/` and user state in `home-manager/`.
2. **Opt-in module options**: Define reusable features with
   `lib.mkEnableOption` / `lib.mkOption` under `modules/` or
   `modules/workstation/`, and enable them per host in `hosts/<host>/default.nix`.
3. **Writable parent directories**: When managing files inside directories that
   applications also write to (e.g., `~/.gemini/config/skills/`), link
   individual files with `home.file."path/to/file".source = ...` instead of
   symlinking the whole directory.
4. **Shared identity & secrets**:
   - Pull `username`, `fullName`, `email`, and `sshKeys` from `lib/identity.nix`.
   - Keep all secrets SOPS-encrypted in `secrets/<host>.yaml` (`sops-nix`).
     Never commit plaintext credentials.
5. **Flake visibility**: Nix Flakes only see git-tracked files. Run
   `git add <new-files>` (or `git add -N` for intent-to-add) before running
   `nix flake check` or `nh os switch ~/nixos`.

## 2. Where Changes Belong

| Change Type | Target Location |
| :--- | :--- |
| Cross-host system defaults | `modules/common.nix` |
| Reusable workstation subsystem | `modules/workstation/*.nix` (imported by `modules/workstation.nix`) |
| Server / service module | `modules/<service>.nix` |
| Host-specific toggles & hardware | `hosts/<host>/default.nix` |
| User packages, dotfiles, CLIs, skills | `home-manager/<topic>.nix` (imported by `home-manager/default.nix`) |
| Neovim configuration | `home-manager/nixvim/*.nix` |
| Provisioning / helper scripts | `scripts/*.sh` (linted by `shellcheck`) |
| Project dev-shell templates | `templates/<lang>/` |
| NixOS VM integration tests | `tests/*.nix` |
| Flake inputs, apps, shells, checks | `flake.nix` |

## 3. Documentation Sync Checklist

Before finishing any change, check whether documentation needs an update:

- **`README.md`**:
  - Update **Features** if a user-visible capability, tool, service, or workflow
    was added, changed, or removed.
  - Update **Repository Structure** if files or directories were added,
    renamed, or deleted.
  - Update setup, backup, or disaster-recovery sections if operational steps
    changed.
- **`CHEATSHEET.md`**:
  - Update daily commands, aliases, shortcuts, or ops tables whenever a CLI
    command, flag, keybinding, or routine workflow changes.
- Keep docs concise and truthful to what is actually declared—no aspirational
  or unimplemented items.

## 4. Verification Gate

Run these checks before considering a change complete:

1. **Format**:
   ```bash
   nix fmt
   ```
2. **Flake checks** (`formatting`, `statix`, `deadnix`, `shellcheck`,
   `actionlint`, `nixvim-smoke`, `cli-scripts`, `sops`, `skills`, `deploy-rs`):
   ```bash
   nix flake check
   ```
3. **Evaluate / dry-build affected host(s)**:
   ```bash
   nix build .#nixosConfigurations.hsiq.config.system.build.toplevel --dry-run
   # and for vault when touched:
   nix build .#nixosConfigurations.vault.config.system.build.toplevel --dry-run
   ```
4. **VM integration tests** (when touching core system, security, networking, or
   backup modules):
   ```bash
   nix build .#workstation-test
   nix build .#vault-test
   nix build .#workstation-backup-test
   ```
5. **Apply locally** (only when appropriate or requested):
   `nh os switch ~/nixos` (alias `update`) or `deploy ~/nixos#vault`
   (alias `deploy-vault`).
