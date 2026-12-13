# Encrypted Backups & Pull-Based Local Sync

Backups are created hot, encrypted with **`age` (X25519 + ChaCha20-Poly1305 AEAD)** using an asymmetric public key (`BACKUP_AGE_PUBLIC_KEY=age1...`), and packaged into two compact archives plus a checksum manifest:

- `latest-critical.tar.gz.age` — Vaultwarden (`sqlite3 .backup` + RSA keys + attachments), PostgreSQL (`pg_dumpall` + per-DB `.dump` files for `n8n`, `evolution`, `docmost`, plus `immich.sql` from `immich-postgres`), `.env`, `mailserver.env`, `garage.toml`, `backup-auth.yml`, `data/mailserver/config/` (accounts + DKIM), `stirling_configs`, `opencloud_config` and `data/traefik/acme/acme.json`.
- `latest-blobs.tar.gz.age` — `mail_data`, `mail_state`, `docmost_data`, `garage_meta` (after `/garage meta snapshot`), `garage_data`, `opencloud_data`, `immich_data` (`library`, `upload`, `profile`; regenerable `thumbs`, `encoded-video` and redundant `backups` excluded), `evolution_data`, `n8n_data` and `data/n8n/files`.
- `latest.sha256` — SHA-256 integrity manifest.

## 1. Generate `age` Key Pair (Keep Private Key Off the VPS)

Run on your **local server / workstation** (never store the private key on the VPS):

```bash
age-keygen -o vps-backup-age.key
chmod 600 vps-backup-age.key
```

Copy only the printed public key (`age1...`) into `BACKUP_AGE_PUBLIC_KEY` in the VPS `.env`. Store `vps-backup-age.key` in Vaultwarden and your local backup server.

## 2. Enable Daily Automated Backups on the VPS

```bash
make backup
make backup-verify
sudo make backup-install-timer
```

Runs daily at `03:30 AM` as the repository owner via `vps-backup.timer` (`journalctl -u vps-backup`) with automatic local retention (`BACKUP_RETENTION_DAYS`, default `7`).

## 3. Pull Automatically from Your Local Server (Anti-Ransomware)

### Option A: HTTPS Pull via `https://backups.<BASE_DOMAIN>` (Tailscale + BasicAuth)

Store credentials in `/etc/vps-backup.netrc` (`chmod 600`) so they never appear in `ps aux`:

```text
machine backups.<BASE_DOMAIN>
login backup
password <BACKUP_HTTP_PASS>
```

Schedule this pull script on your local server (e.g. `04:15 AM` daily):

```bash
#!/usr/bin/env bash
set -euo pipefail
DEST="/mnt/backups/vps/$(date +%Y-%m-%d)"
BASE_URL="https://backups.<BASE_DOMAIN>"

mkdir -p "$DEST"
cd "$DEST"
curl -fsS --netrc-file /etc/vps-backup.netrc "$BASE_URL/latest.sha256" -o latest.sha256
curl -fsS --netrc-file /etc/vps-backup.netrc "$BASE_URL/latest-critical.tar.gz.age" -o latest-critical.tar.gz.age
curl -fsS --netrc-file /etc/vps-backup.netrc "$BASE_URL/latest-blobs.tar.gz.age" -o latest-blobs.tar.gz.age
sha256sum -c latest.sha256
```

### Option B: Read-Only `rsync` over SSH (`tailscale0`)

Create a restricted `backup-pull` user on the VPS with `rrsync -ro <repo>/backups` in `authorized_keys`, then run from your local server:

```bash
rsync -azL --delete backup-pull@<vps-tailscale-ip>:/ /mnt/backups/vps/
```

## 4. Decrypt & Disaster Recovery

Decrypt outside the webroot into `restore-tmp/` (`0700`):

```bash
make backup-decrypt FILE=backups/latest-critical.tar.gz.age KEY=/path/to/vps-backup-age.key
tar -xzf restore-tmp/latest-critical.tar.gz -C restore-tmp/
```

Restore PostgreSQL (stop dependent services first to release active connections):

```bash
docker compose stop n8n evolution docmost
make restore-db FILE=restore-tmp/db/all.sql
make restore-db FILE=restore-tmp/db/docmost.dump DB=docmost
docker compose start n8n evolution docmost
```

Restore Vaultwarden:

```bash
make down
docker run --rm -v <project>_vault_data:/data -v "$(pwd)/restore-tmp/vault:/in:ro" alpine:3.21 \
  sh -c 'rm -rf /data/* && cp -a /in/. /data/'
make up
```

Restore Immich PostgreSQL (see [docs/IMMICH_PHOTOS.md](IMMICH_PHOTOS.md) for full media restore and `.immich` marker recreation):

```bash
docker compose stop immich-server immich-machine-learning
make restore-immich-db FILE=restore-tmp/db/immich.sql
docker compose start immich-machine-learning immich-server
```
