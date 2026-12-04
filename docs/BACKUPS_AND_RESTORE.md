# Encrypted Backups & Pull-Based Local Sync

Backups are created hot, encrypted with AES-256-CBC + PBKDF2 (`600,000` iterations) using `BACKUP_ENCRYPTION_KEY`, and packaged into two compact archives plus a checksum manifest:

- `latest-critical.tar.gz.enc` — Vaultwarden (`sqlite3 .backup` + RSA keys + attachments), PostgreSQL (`pg_dumpall` + per-DB `.dump` files for `n8n`, `evolution`, `docmost`), `.env`, `mailserver.env`, `backup-auth.yml`, `data/mailserver/config/` (accounts + DKIM), `stirling_configs` and `traefik_acme`.
- `latest-blobs.tar.gz.enc` — `mail_data`, `mail_state`, `docmost_data`, `garage_meta`, `garage_data`, `evolution_data`, `n8n_data` and `data/n8n/files`.
- `latest.sha256` — SHA-256 integrity manifest.

> Store `BACKUP_ENCRYPTION_KEY` offline / in Vaultwarden. Without it, archives cannot be decrypted.

## 1. Enable Daily Automated Backups on the VPS

```bash
make backup
make backup-verify
sudo make backup-install-timer
```

Runs daily at `03:30 AM` via `vps-backup.timer` (`journalctl -u vps-backup`) with automatic local retention (`BACKUP_RETENTION_DAYS`, default `7`).

## 2. Pull Automatically from Your Local Server (Anti-Ransomware)

The local server pulls over **Tailscale** so a compromised VPS can never delete or encrypt your local backup history.

### Option A: HTTPS Pull via `https://backups.<BASE_DOMAIN>` (Tailscale + BasicAuth)

Run this cron job on your local server (e.g. `04:15 AM` daily):

```bash
#!/usr/bin/env bash
set -euo pipefail
DEST="/mnt/backups/vps/$(date +%Y-%m-%d)"
BASE_URL="https://backups.<BASE_DOMAIN>"
AUTH="${BACKUP_HTTP_USER}:${BACKUP_HTTP_PASS}"

mkdir -p "$DEST"
cd "$DEST"
curl -fsS -u "$AUTH" "$BASE_URL/latest.sha256" -o latest.sha256
curl -fsS -u "$AUTH" "$BASE_URL/latest-critical.tar.gz.enc" -o latest-critical.tar.gz.enc
curl -fsS -u "$AUTH" "$BASE_URL/latest-blobs.tar.gz.enc" -o latest-blobs.tar.gz.enc
sha256sum -c latest.sha256
```

You can also open `https://backups.<BASE_DOMAIN>` from any Tailscale-connected browser for 1-click downloads.

### Option B: Read-Only `rsync` over SSH (`tailscale0`)

Create a restricted `backup-pull` user on the VPS with `rrsync -ro <repo>/backups` in `authorized_keys`, then run from your local server:

```bash
rsync -azL --delete backup-pull@<vps-tailscale-ip>:/ /mnt/backups/vps/
```

## 3. Decrypt & Disaster Recovery

Decrypt an archive:

```bash
make backup-decrypt FILE=backups/latest-critical.tar.gz.enc
tar -xzf backups/latest-critical.tar.gz -C /tmp/restore-critical
```

Restore PostgreSQL (full or single DB):

```bash
make restore-db FILE=/tmp/restore-critical/db/all.sql
make restore-db FILE=/tmp/restore-critical/db/docmost.dump DB=docmost
```

Restore Vaultwarden:

```bash
make down
docker run --rm -v <project>_vault_data:/data -v /tmp/restore-critical/vault:/in alpine:3.21 \
  sh -c 'rm -rf /data/* && cp -a /in/. /data/'
make up
```
