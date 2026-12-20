---
name: vault-projects
description: >-
  Reads, triages, scopes, and tracks desired projects and ideas stored in the
  user's Obsidian vault (~/Sync/notes). Use whenever the user asks to review
  their project ideas, triage their inbox, pick a project from their vault, or
  capture/promote a desired project.
---

# Vault Projects Workflow (`~/Sync/notes`)

Collaborate with `hsiq` on personal, homelab, and smart-home projects tracked in
the synced Obsidian vault at `~/Sync/notes` (Hybrid PARA + Learnings).

## Vault Conventions

- **`~/Sync/notes/00-Inbox/`**: Raw 1-line project sparks (`type: idea`, `status: inbox`).
- **`~/Sync/notes/10-Projects/`**: Scoped projects (`type: project`, `status: backlog | active | paused | done`).
- **`~/Sync/notes/20-Learnings/`**: Reference notes and technical deep-dives (`type: learning`).
- **`~/Sync/notes/30-Areas/`**: Ongoing domains (e.g., `House.md`).
- **`~/Sync/notes/40-Archive/`**: Completed or retired projects and promoted ideas.

## Workflow

### 1. Inspect the Backlog
When asked to review or triage ideas:
- Read notes in `~/Sync/notes/00-Inbox/` and `~/Sync/notes/10-Projects/`.
- Present a concise table: **Note**, **Folder**, **Status**, and **Summary / Next Step**.
- Ask which item(s) to scope, promote, or archive.

### 2. Scope Before Designing
When the user picks a desired project (especially a short spark like *"dreame robot integration"* or *"news feed"*):
- Ask 2–4 targeted, high-signal questions before proposing an architecture:
  - **Hardware / Device model** (for smart-home / appliance integrations, e.g. local API vs cloud, Home Assistant vs standalone).
  - **Build vs Self-Host**: Self-hosted NixOS service on `vault` (behind Caddy Tailscale HTTPS + Restic backup) vs custom app in `~/Projects/<slug>` (`nix flake init -t ~/nixos#<lang>`).
  - **Access & UX**: Mobile/Pixel access over Tailscale, notifications via `ntfy.sh`, multi-user/family access.
  - **Constraints**: Privacy/local-only preference, simplicity, or budget.

### 3. Promote to a Project Brief
Once aligned on scope, create or update `~/Sync/notes/10-Projects/<slug>.md` using the vault's YAML frontmatter (`type: project`, `status: active`, `area`, `created`, `tags: [project]`):
- Fill in **Goal / Done Criteria**, **Next Actions** (`- [ ]`), **Log & Decisions**, and **Related Learnings & Links**.
- Update the originating `00-Inbox/` note to `status: promoted` (linking to `[[10-Projects/<slug>]]`) or move it to `40-Archive/` if the user prefers an empty inbox.

### 4. Track Milestones
As work ships (e.g. a new NixOS module on `vault` or a repo in `~/Projects/`):
- Append dated entries to `## Log & Decisions` and check off completed `- [x]` actions in `10-Projects/<slug>.md`.
- Mark `status: done` (and move to `40-Archive/` when complete).
