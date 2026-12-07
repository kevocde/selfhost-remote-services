---
trigger: model_decision
description: Guidelines on when to update AGENTS.md and what content should or should not be added to it.
---

# `AGENTS.md` Maintenance Guidelines

Follow these rules whenever considering additions, edits, or removals in the root `AGENTS.md` file (aligned with the [agents.md](https://agents.md/) standard).

## When to Update `AGENTS.md`

Update `AGENTS.md` **only** when a change affects how AI agents operate across the repository:
- **New or changed workflows:** A core `Makefile` target, setup step, or validation/test command is added, renamed, or removed.
- **Architectural invariants or cross-file coupling:** Adding or modifying a stack now requires touching new shared files, networks, backup targets, or hardening fields.
- **Security boundaries:** A new secret file, permission constraint, restricted path, or dangerous command must be avoided.
- **Recurring non-obvious gotchas:** A subtle repository quirk caused repeated mistakes and is not automatically caught by `make validate` or linters (e.g., `mailserver` requiring `no-new-privileges:false`).
- **Stale information:** An existing entry in `AGENTS.md` becomes outdated after a refactor—update or remove it in the same commit/PR.

Do **not** update `AGENTS.md` for:
- Routine version bumps, minor config tweaks, or single-stack bug fixes that follow existing patterns.
- One-off debugging notes, temporary workarounds, or task-specific instructions.
- Information easily inferred from reading a single file or already enforced automatically.

## What to Add

Keep additions high-signal, concrete, and directly actionable:
- Exact terminal commands for setup, validation, testing, and auditing.
- Repository-specific conventions and intentional exceptions to those conventions.
- Cross-cutting dependencies (e.g., which files must stay in sync when adding a service or database).
- Hard boundaries ("never do X" / "do not modify Y without confirmation").
- Concise pointers to specialized rules in `.agents/rules/`, procedures in `.agents/workflows/`, or detailed guides in `docs/`.

## What NOT to Add

Never place the following in `AGENTS.md`:
- Real secrets, API tokens, passwords, private domains, IP addresses, or host-specific paths.
- Long tutorials, marketing/product descriptions, or duplicated content from `README.md` or `docs/` (link to them instead).
- Generic best practices every coding agent already knows (e.g., "write valid YAML", "test your changes").
- Changelogs, historical incident logs, or exhaustive per-service documentation.

## Formatting & Size Discipline

- **Stay concise:** Keep `AGENTS.md` under **150 lines** (ideally 60–110 lines) so it preserves context window budget.
- **Prefer scannable bullets:** Use short imperative bullet points with inline code for paths, commands, and flags.
- **Avoid bloat via delegation:** Place detailed or conditional guidelines in `.agents/rules/<topic>.md` and step-by-step procedures in `.agents/workflows/<topic>.md` rather than expanding `AGENTS.md`.
- **Keep it accurate:** Never append contradictory guidance—replace or prune obsolete bullets when rules evolve.
- **No frontmatter in `AGENTS.md`:** Keep `AGENTS.md` as plain Markdown starting with `# AGENTS.md` for maximum cross-agent compatibility.
