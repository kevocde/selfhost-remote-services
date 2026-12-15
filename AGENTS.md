# AGENTS.md

Modular, hardened Docker Compose infrastructure for a self-hosted VPS, orchestrated from a single root `compose.yml` and `Makefile`.

## Workspace Rules & Workflows
- Before planning, modifying files, or running repo procedures, inspect `.agents/rules/` and `.agents/workflows/` and follow every rule or workflow relevant to the task (e.g., updating `AGENTS.md`, branching/committing changes, adding stacks, or running operational tasks).
- Keep this file concise and focused on repository-wide commands, invariants, and boundaries; put conditional guidelines in `.agents/rules/` and step-by-step procedures in `.agents/workflows/`.

## Commands
- List all operational targets: `make help`
- Bootstrap local gitignored configs and secrets (host/VPS): `make init`
- Run full pre-flight validation (permissions, placeholders, Compose config, Garage TOML, `init-db.sh` syntax): `make validate`
- Validate Compose syntax without host secrets: `docker compose --env-file .env-example config --quiet` (requires `stacks/mailserver/mailserver.env` to exist when validating mailserver)
- Validate shell and TOML templates standalone:
  - `sh -n stacks/database/init-db.sh`
  - `python3 -c 'import tomllib; tomllib.load(open("stacks/garage/garage.toml-example", "rb"))'`
- Lifecycle & diagnostics: `make up`, `make up-svc SVC=<name>`, `make restart-svc SVC=<name>`, `make ps`, `make health`, `make logs-svc SVC=<name>`, `make audit`
- Encrypted off-site backups (zero local retention): `make backup-init`, `make backup`, `make backup-verify`, `make backup-list`, `make backup-stats`
- Optional standalone backup server (separate PC/NAS): `make up-backup-server`, `make down-backup-server`, `make backup-server-prune`

## Repository Layout
- `compose.yml` — Root entry point using Compose `include:` to load `stacks/*/compose.yml` and declaring all shared `networks:` and `volumes:`.
- `stacks/<service>/` — Self-contained service definitions (`traefik`, `database`, `mailserver`, `vaultwarden`, `n8n`, `evolution`, `docmost`, `stirling-pdf`, `garage`, `opencloud`, `immich`, plus standalone optional `backup`).
- `stacks/traefik/dynamic/` — Traefik file-provider TLS and middleware configs (`sec-headers`, `sec-headers-sameorigin`, `rate-limit-default`, `rate-limit-strict`, `tailscale-only`).
- `Makefile` — Single operational interface for bootstrap, validation, lifecycle, DB/Valkey, mailserver, Garage, OpenCloud, Immich, Vaultwarden lock/unlock, off-site `restic` backups, and optional standalone `restic/rest-server`.
- `docs/` — Deep-dive guides (`VPS_HARDENING.md`, `OPENCLOUD_CLOUD.md`, `IMMICH_PHOTOS.md`, `BACKUPS_AND_RESTORE.md`, `STATIC_SITES_GARAGE.md`, plus `stacks/mailserver/README.md`).

## Architecture & Hardening Conventions
- **Compose structure:** Declare new networks and named volumes in root `compose.yml`, not inside individual stack files, and include new stacks via `compose.yml`'s `include:` list.
- **Container hardening baseline:** Every service must include `x-logging: &default-logging` (`json-file`, `max-size: "10m"`, `max-file: "3"`), `restart: unless-stopped`, `cap_drop: [ALL]` (add only minimal `cap_add` when required), `security_opt: [no-new-privileges:true]`, `pids_limit`, `mem_limit`, and a `healthcheck`.
  - Known exception: `stacks/mailserver/compose.yml` intentionally sets `no-new-privileges:false` because Postfix `postdrop` requires SGID elevation.
- **Traefik & routing:** Traefik runs non-root (`${PUID}:${PGID}`) on internal ports `8000`/`8443` via `socket-proxy` (`exposedbydefault=false`) with Cloudflare DNS-01 wildcard certs (`*.${BASE_DOMAIN}`, `*.sites.${BASE_DOMAIN}`).
  - Services routed over dedicated Traefik networks (`garage_net`, `opencloud_net`, `immich_net`, `vault_net`, `stirling_net`) must specify `traefik.docker.network=<network>`.
  - Admin or sensitive endpoints (`traefik`, `garage-admin`) must include `tailscale-only@file` in their middlewares.
  - `mailserver` mounts `../../data/traefik/acme/acme.json:/etc/letsencrypt/acme.json:ro` as a single file (do not mount the parent directory).
- **Database & cache isolation:** PostgreSQL (`db`) and Valkey (`valkey`, aliased as `redis`) live exclusively on internal `core_backend`. Each Postgres-backed service must get an isolated role/database in `stacks/database/init-db.sh` and matching variables in `.env-example`.
  - Known exception: `stacks/immich/compose.yml` runs a dedicated VectorChord `immich-postgres` on internal `immich_internal` instead of shared `db`, while sharing `valkey` (`REDIS_DBINDEX=2`) on `core_backend`.
- **Version pinning:** Pin image versions via `*_VERSION` variables in `.env-example` with matching defaults in `stacks/*/compose.yml`.
- **Cross-file coupling when adding a stateful stack:** Update `compose.yml` (`include`, `networks`, `volumes`), `.env-example`, `stacks/database/init-db.sh` (if using Postgres), `Makefile` (`backup` target and `validate`/`init` if new config files are added), and `README.md`.

## Boundaries & Security
- **Never commit secrets or runtime state:** `.env`, `stacks/backup/.env`, `stacks/backup/htpasswd`, `stacks/mailserver/mailserver.env`, `stacks/garage/garage.toml`, `data/`, `backups/`, `backups-repo/`, `restore-tmp/`, `acme.json`, `*.key`, `*.age`, `*.dump`, `*.sql`, `*.sqlite3` are gitignored. Edit only `*-example` / `*.example` templates.
- **Permissions:** Secret files checked by `make validate` must keep `0600` permissions; never weaken `umask 077` in `Makefile`.
- **Docker socket:** Never mount `/var/run/docker.sock` directly into application containers; only `socket-proxy` mounts it `:ro`.
- **Vaultwarden:** Keep `VAULT_SIGNUPS_ALLOWED=false` in `.env-example`.
- **Destructive ops:** Do not execute `make init-force`, `make restore-db`, `make restore-immich-db`, `make mail-del`, or `make down` against a live environment without explicit user confirmation.

## PR & Commit Guidelines
- **Trigger:** Before creating branches or commits, read and follow `.agents/workflows/git-changes.md` (branch from `main`, Conventional Commits v1.0.0 for branches and commits, granular commits of ≤ 10 files or < 200 lines, concise human-readable messages without filler or implicit context).
- Keep changes tightly scoped to the requested task and run applicable validation checks (`sh -n`, TOML parse, Compose config / `make validate`) before finishing.
