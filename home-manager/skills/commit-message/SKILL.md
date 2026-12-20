---
name: commit-message
description: >-
  Drafts clear, accurate git commit messages by inspecting staged or unstaged
  diffs and auto-detecting the repository's commit style from git history,
  falling back to Conventional Commits. Use when the user asks to write a
  commit message, summarize changes for a commit, or commit staged work.
---

# Commit Message Writer

Draft concise, truthful git commit messages that match the repository's
conventions.

## Steps

### 1. Inspect Repository State & History
Run these commands to gather ground truth:
```bash
git status --short
git diff --cached --stat
git diff --cached
git log -n 15 --oneline
```
- If nothing is staged (`git diff --cached` is empty), inspect `git diff`
  instead and note to the user that the message is based on unstaged changes.
- For large diffs, use `git diff --cached --stat` first and inspect the key
  changed files selectively so nothing important is missed.

### 2. Auto-Detect Commit Convention
Examine the recent commits from `git log -n 15 --oneline`:
- **Conventional Commits** (`feat:`, `fix(scope):`, `docs:`, `refactor:`,
  `chore:`, `test:`, `ci:`, `perf:`, `build:`): match the repo's exact types,
  scope style, and casing.
- **Imperative lowercase** (e.g., `add ...`, `fix ...`, `update ...`,
  `document ...`): match that verb-first lowercase style.
- **Other clear convention** (e.g., ticket prefixes like `PROJ-123:`): follow
  it consistently.
- **Fallback** (empty repo or inconsistent history): use Conventional Commits
  (`<type>(<optional-scope>): <imperative summary>`).

### 3. Draft the Commit Message
- **Subject line**:
  - Imperative mood ("add", "fix", "remove" — not "added" or "adds").
  - Target ≤ 65 characters (hard cap 72), no trailing period.
  - Summarize the logical change at the right level of abstraction instead of
    listing every modified filename.
- **Body** (include only when the change is non-trivial):
  - Separate from the subject with a blank line; wrap lines at 72 characters.
  - Explain *why* the change was made and any notable behavioral, security, or
    architectural details rather than repeating the diff line by line.
- **Footers**: Include `BREAKING CHANGE:` or issue references only when
  applicable.
- **Split check**: If staged changes mix unrelated concerns, briefly mention
  that they could be split into separate commits.

### 4. Present & Commit Safely
- Present the proposed commit message inside a fenced text block so it is easy
  to review or copy.
- **Do not run `git commit`** unless the user explicitly asked you to commit.
- Never pass `--no-verify` or bypass pre-commit / signing hooks.
