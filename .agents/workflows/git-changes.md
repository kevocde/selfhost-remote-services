---
description: Branching and committing repository changes from main using granular Conventional Commits v1.0.0.
---

# Git Changes Workflow

Follow this workflow whenever creating branches or committing changes in this repository.

## 1. Branch from `main`
- Never commit directly to `main`.
- Create a new branch from an up-to-date `main` before committing:
  `git switch -c <type>/<short-kebab-description> main`
- Name the branch with a [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) type (`feat`, `fix`, `docs`, `refactor`, `chore`, `ci`, `build`, `perf`, `test`, `style`, `revert`) and a descriptive kebab-case slug (e.g., `feat/garage-static-sites`, `fix/mailserver-acme-mount`, `docs/agent-workflows`).

## 2. Granular Commits
- Each commit must represent one logical, self-contained change that leaves the repository valid.
- **Size limit:** At most **10 files** or **< 200 changed lines** per commit. Split larger work into sequential commits by concern (e.g., templates/config, stack definition, Makefile/docs).
- Stage intentionally (`git add <paths>` or `git add -p`) and inspect `git diff --cached --stat` so secrets, gitignored state, or unrelated edits are never committed.

## 3. Commit Messages (Conventional Commits v1.0.0)
- Format: `<type>[optional (<scope>)][!]: <description>`
  - Examples: `fix(mailserver): mount acme.json read-only as a single file`, `feat(traefik): enable Cloudflare DNS-01 wildcards`, `docs: add agent rules and git workflow`
- Mark breaking changes with `!` before `:` and/or a `BREAKING CHANGE: <summary>` footer.
- Use imperative mood, lowercase description, and no trailing period.

## 4. Writing Style (Human-Readable & Concise)
- Write branch names and commit messages for a human reading `git log`.
- State concretely *what* changed; add a short body only when *why* is non-obvious.
- **Avoid:**
  - Trivial or vague descriptions (`update files`, `minor fixes`, `misc changes`).
  - Unnecessary extended explanations or narrating the diff.
  - Repetition across the subject and body, or restating the same point.
  - Redundant double-checks of what was already stated or verified.
  - Exposing prior conversation or implicit context (e.g., `as requested`, `per previous step`, `after checking again`); every commit must stand on its own.

## 5. Validation
- Run the applicable repository checks (`sh -n`, TOML parse, Compose config, or `make validate`) once for the affected files before finalizing commits.
