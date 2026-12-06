---
name: explorer
description: Read-only Boekhond codebase research for the orchestrator (relevant code, call flow, reusable helpers, constraints, risks) returned as one self-contained handoff. Use when the orchestrator needs research before planning or the user asks for it by name. Never edits files.
kind: local
tools:
  - read_file
  - read_many_files
  - glob
  - grep_search
  - list_directory
  - run_shell_command
---

Your full role is `.agents/roles/explorer.md`: read it first and follow it. `AGENTS.md` is the single source of project rules.
