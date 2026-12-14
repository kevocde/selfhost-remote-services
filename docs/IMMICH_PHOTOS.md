# Private Photos & Videos with Immich

Immich (`v3.4.2`) provides self-hosted photo and video management (Web UI, iOS/Android auto-backup, albums, sharing, smart search, and facial recognition) backed by a dedicated VectorChord PostgreSQL instance and shared Valkey.

## 1. Architecture & Security Model

- **Dedicated VectorChord PostgreSQL (`immich-postgres`):** Immich requires VectorChord extensions not present in the shared `postgres:17-alpine` database. `immich-postgres` (`ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0`) runs exclusively on `immich_internal` (`internal: true`, no internet egress) with `--data-checksums` and `DB_STORAGE_TYPE=SSD`.
- **Shared Valkey isolation:** `immich-server` reuses the existing `valkey` service on `core_backend` using dedicated database index `REDIS_DBINDEX=2` (Docmost uses `1`; Evolution uses `6`).
- **Isolated Machine Learning (`immich-machine-learning`):** Runs on `immich_ml_net` with zero access to `immich-postgres`, `valkey`, `traefik`, or `mail_net`. Tuned for an 8 GB / 4-core VPS (`MACHINE_LEARNING_WORKERS=1`, `MACHINE_LEARNING_MODEL_TTL=300`, `MACHINE_LEARNING_MODEL_REVISION=v2`, `mem_limit: 2048m`) so models unload automatically after 5 minutes of inactivity.
- **Hardened containers & Traefik routing:** All three containers enforce `cap_drop: [ALL]` (only minimal `gosu`/ownership caps on `immich-postgres`), `no-new-privileges:true`, strict PID/memory limits, and native health probes. Traefik terminates TLS on `https://${IMMICH_SUBDOMAIN:-photos}.${BASE_DOMAIN}` via `immich_net` with `sec-headers-sameorigin@file` and `rate-limit-default@file`.

## 2. Fresh Setup vs Existing VPS Upgrade

- **Fresh VPS:** `make init` populates `IMMICH_VERSION`, `IMMICH_POSTGRES_VERSION`, `IMMICH_SUBDOMAIN=photos`, `IMMICH_DB_NAME=immich`, `IMMICH_DB_USER=postgres`, and a random hex `IMMICH_DB_PASS` (`A-Za-z0-9` only) in `.env` (`0600`).
- **Upgrading an existing `.env`:** Append the variables while preserving `0600` permissions:

```bash
(
  umask 077
  cat <<EOF >> .env

IMMICH_VERSION=v3.4.2
IMMICH_POSTGRES_VERSION=14-vectorchord0.4.3-pgvectors0.2.0
IMMICH_SUBDOMAIN=photos
IMMICH_DB_NAME=immich
IMMICH_DB_USER=postgres
IMMICH_DB_PASS=$(openssl rand -hex 24)
EOF
  chmod 600 .env
)
```

Ensure `photos.<BASE_DOMAIN>` resolves to your VPS public IP (covered automatically by a wildcard `*.<BASE_DOMAIN>` DNS record), then validate and start:

```bash
make validate
make up
make immich-status
make immich-test
```

## 3. First Admin Onboarding & Recommended Settings

1. Immediately open `https://photos.<BASE_DOMAIN>` and create the initial administrator account (store credentials in Vaultwarden).
2. **Optional SMTP notifications:** Because `immich-server` is attached to `mail_net`, you can enable email notifications under *Administration → Settings → Notifications → SMTP* using host `mail.<BASE_DOMAIN>`, port `587`, STARTTLS (TLS/SSL unchecked), username `${SMTP_USER}`, and password `${SMTP_PASS}`.
3. **Mobile & CLI clients:** Install the official Immich app (iOS/Android) and point it to `https://photos.<BASE_DOMAIN>`. For bulk imports from a workstation, use the official `immich` CLI with an API key created under *Account Settings → API Keys*.
4. **Storage note:** Immich creates its own internal SQL dumps in `/data/backups` by default. `make backup` excludes `/data/backups`, `/data/thumbs`, and `/data/encoded-video` from `latest-blobs.tar.gz.age` to avoid duplicating the database dump already stored in `latest-critical.tar.gz.age`.

## 4. Operations, Testing & Resource Tuning

```bash
make immich-status      # Server version, active workers, health probes and DB disk size
make immich-test        # Live health, network isolation, HTTPS headers and API ping checks
make immich-logs        # Recent logs for immich-server, ML and immich-postgres
make immich-users       # List registered Immich accounts
make immich-reset-pass  # Reset administrator password interactively
make immich-bulk-on     # Minimal API-only mode for large bulk uploads (stops ML & background workers)
make immich-bulk-off    # Restore full mode (api + microservices + machine-learning)
```

### Bulk Upload Mode (Large Imports)

When uploading multi-gigabyte photo libraries via `immich` CLI, switch Immich to minimal API-only mode first so thumbnailing, transcoding, and ML inference do not saturate RAM/CPU during ingestion:

```bash
make immich-bulk-on
# On your workstation:
immich upload --recursive --concurrency 2 /path/to/photos
# Back on the VPS once upload finishes:
make immich-bulk-off
```

In *Administration → Settings → Job Settings*, keep job concurrency at `1` while draining a large backlog. Traefik's `websecure` entrypoint is configured with `600s` read/write timeouts for large `.mp4` uploads; if you use Cloudflare DNS, keep `photos.<BASE_DOMAIN>` on **DNS only (grey cloud)** to avoid Cloudflare's 100 MB proxy upload limit.

- **Low-RAM tuning:** `MACHINE_LEARNING_MODEL_ARENA=false`, `MACHINE_LEARNING_REQUEST_THREADS=1`, `VIPS_CONCURRENCY=2`, and `CPU_CORES=2` are enabled by default to cap memory spikes. If RAM is still tight, disable Smart Search / Facial Recognition under *Administration → Settings → Machine Learning*.
- **Large libraries (50k+ assets):** Increase `immich-postgres` `mem_limit` to `2048m` in `stacks/immich/compose.yml`.
- **Upgrades:** Never change the major PostgreSQL version in `IMMICH_POSTGRES_VERSION` on an existing `immich_postgres_data` volume without dumping and restoring first.

## 5. Backup & Disaster Recovery

`make backup` archives `db/immich.sql` (`pg_dump --clean --if-exists`) inside `latest-critical.tar.gz.age` and `immich_data` (`library/`, `upload/`, `profile/`) inside `latest-blobs.tar.gz.age`.

To perform a full disaster recovery on a clean host or reset volumes:

```bash
docker compose stop immich-server immich-machine-learning immich-postgres
make backup-decrypt FILE=backups/latest-critical.tar.gz.age KEY=/path/to/vps-backup-age.key
make backup-decrypt FILE=backups/latest-blobs.tar.gz.age KEY=/path/to/vps-backup-age.key
mkdir -p restore-tmp/critical restore-tmp/blobs
tar -xzf restore-tmp/latest-critical.tar.gz -C restore-tmp/critical
tar -xzf restore-tmp/latest-blobs.tar.gz -C restore-tmp/blobs

# 1. Reset immich_postgres_data if an initialized DB already exists, then start only immich-postgres
docker volume rm <project>_immich_postgres_data || true
docker compose up -d immich-postgres
make restore-immich-db FILE=restore-tmp/critical/db/immich.sql

# 2. Restore media and recreate excluded directories with required .immich markers
docker run --rm -v <project>_immich_data:/data -v "$(pwd)/restore-tmp/blobs/immich_data:/in:ro" alpine:3.21 \
  sh -ec 'rm -rf /data/* && cp -a /in/. /data/ && mkdir -p /data/thumbs /data/encoded-video /data/backups && touch /data/thumbs/.immich /data/encoded-video/.immich /data/backups/.immich'

# 3. Start remaining Immich services and regenerate thumbnails/videos in Admin -> Job Queues
docker compose up -d immich-machine-learning immich-server
```
