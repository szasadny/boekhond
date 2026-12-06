---
name: maintaining-docs
description: Keep Boekhond's docs and agent setup accurate, lean and inside their line budgets - AGENTS.md, README.md, docs/ARCHITECTURE.md, docs/DATA-MODEL.md, docs/PRODUCTION.md, the tool-neutral agent roles with their per-tool adapters, the skill inventory with its .claude/skills symlinks, and the CLAUDE.md/GEMINI.md import files. Use after adding, removing, renaming or repurposing a folder, skill or agent role; when a doc claim no longer matches the code; or when a doc is near its budget.
---

# Maintaining the docs

Every line of `AGENTS.md` loads into every agent turn, and the other docs load on demand. Each line must be true, in the doc that owns it, and worth its place.

## What belongs where

| File | Holds | Never | Budget |
| --- | --- | --- | --- |
| `AGENTS.md` | Rules, routing, priorities, conventions, Project map, key entities, agent roles | Feature behaviour, where individual functions live | ≤ 180 lines |
| `README.md` | What it is, quick start, development commands, links | Runbook details, rules | ≤ 60 lines |
| `docs/ARCHITECTURE.md` | §0 lookup (one home per concern), layer table with Must NOT, modularity contract | How a feature works | ≤ 280 lines |
| `docs/DATA-MODEL.md` | Each entity, field, btw-code, rubriek and invariant; the export bundle | Process, timing, flow order | ≤ 260 lines |
| `docs/PRODUCTION.md` | Runbook: invariants, install, update, config, secrets, rollback, incidents, backup, overdracht | Code layout | ≤ 160 lines |
| `.agents/roles/*.md` | Executor and explorer roles, tool-neutral | Project rules (they point at `AGENTS.md`); a tool or model name | |
| `.claude/agents/*.md`, `.gemini/agents/*.md` | Frontmatter (model, tools) and a pointer to the matching `.agents/roles/*.md` | A copy of the role text | |
| `.codex/agents/*.toml` | Model, sandbox, and a pointer to the matching `.agents/roles/*.md` | A copy of the role text | |
| `CLAUDE.md`, `GEMINI.md` | Only `@AGENTS.md` | Any instruction | |

## Rules

- Docs say **what lives where** and the rules. Behaviour belongs in code and tests.
- No behaviour-as-story, no history ("voorheen", "fase N", "besloten op", "verified in"), no changelogs or task notes, no version numbers of Doge or Dogescript; link to a project's main branch, not a release.
- No company name, person name, e-mail address or upstream issue number.
- One short sentence per fact, in the doc that owns it; never state the same fact in two docs.
- Describe the current repository, never a target layout that does not exist yet.
- Never weaken or reinterpret a Hard Rule to match the code; report the conflict instead.
- Technical terms stay English; Dutch domain terms where the wet uses them; no em-dashes in user-facing copy.

## Workflow

### 1. Find the stale claim

Read `AGENTS.md`, then only the doc section the change touches. Grep before scanning; use `git status` and `git diff` to separate the current change from committed state.

### 2. Compare with the repository

- **Project map:** list the top level and the children of `web/`, `app/`, `lib/`, `static/`, `tests/`, `scripts/`, `docs/`, `.github/`, `.agents/`, `.claude/`, `.codex/` and `.gemini/`. Find folders that are new, gone, renamed or repurposed. A new file inside an existing folder needs no map line unless the map names files of that folder.
- **ARCHITECTURE §0 and the layer table:** every new shared function, module or concern has exactly one row.
- **DATA-MODEL:** every entity, field and btw-code in `app/` is described.
- **Skills:** canonical skills live in `.agents/skills/<name>/`; each has a name-matching relative symlink `.claude/skills/<name>` → `../../.agents/skills/<name>`; the skill list in the Project map matches.
- **Agent roles:** every `.agents/roles/<role>.md` has an adapter in `.claude/agents/`, `.codex/agents/` and `.gemini/agents/` that points at it; `AGENTS.md` **Agents** names the same roles; `.codex/config.toml` keeps `max_depth = 1`.
- **Import files:** `CLAUDE.md` and `GEMINI.md` hold only `@AGENTS.md`.
- **Links and paths:** every relative link and backticked repo path in the docs exists.

### 3. Update only what is stale

Add, correct or remove specific lines; never restructure a doc, because section numbers are referenced from code, tests and other docs. Keep the style of the surrounding lines.

### 4. Trim when a doc nears its budget

1. Remove how-it-works text; the code and tests already say it.
2. Remove a fact another doc owns.
3. Remove history and plans; an open plan is a GitHub issue.
4. Shorten what is left to where it lives and what it is for.

Raising a budget needs the user's approval.

### 5. Verify and report

- `wc -l AGENTS.md README.md docs/*.md` against the budgets.
- `ls -L .claude/skills/*/SKILL.md` resolves every skill symlink.
- Parse changed TOML with Python `tomllib`.
- `git diff --check`.
- Grep the changed docs for version numbers, e-mail addresses and history words.
- If `.doge` files changed: `scripts/test.sh --doge`.

Report compactly: claims and inventories updated, lines trimmed, budget status, and anything that needs the user's decision. Do not print a full diff.
