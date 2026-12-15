# selfhost-remote-services

Modular, hardened Docker Compose infrastructure for a self-hosted VPS (8+ GB RAM), managed via a single `Makefile`.

## Stack Overview

| Module | Services | Access |
| :--- | :--- | :--- |
| `stacks/traefik` | Traefik v3.8 (non-root) + `docker-socket-proxy` | `:80/:443`, `traefik.<domain>` (Tailscale only) |
| `stacks/database` | PostgreSQL 17 Alpine (isolated roles) + Valkey 8 Alpine | Internal only (`core_backend`) |
| `stacks/mailserver` | `docker-mailserver` v17 (IMAPS `993`, Rspamd) + `mailcert` | `:25/:465/:587/:993` |
| `stacks/vaultwarden` | Vaultwarden 1.37.5 (single-user locked signups) | `vault.<domain>` |
| `stacks/n8n` | n8n 3.4.4 (7d execution pruning) | `n8n.<domain>` |
| `stacks/evolution` | Evolution API v2.3.7 | `evolution.<domain>` |
| `stacks/docmost` | Docmost 0.98.1 (wiki, diagrams, docs) | `docs.<domain>` |
| `stacks/stirling-pdf` | Stirling PDF (mandatory login) | `pdf.<domain>` |
| `stacks/garage` | Garage v2.6.0 (S3 API + static sites `s3_web`) | `s3.<domain>`, `sites.*`, `garage-admin.<domain>` (Tailscale only) |
| `stacks/opencloud` | OpenCloud 9.1.1 + isolated `thumbnails` sandbox | `drive.<domain>` |
| `stacks/immich` | Immich v3.4.2 + Machine Learning + VectorChord PostgreSQL | `photos.<domain>` |
| `stacks/backup` | Optional standalone `restic/rest-server` v0.15.0 (`--append-only`) | Run on separate PC/NAS via `make up-backup-server` |

## Quick Start (Fresh VPS)

1. **Install host prerequisites** and harden the host following [docs/VPS_HARDENING.md](docs/VPS_HARDENING.md):

   ```bash
   sudo apt update && sudo apt install -y unattended-upgrades
   ```

2. **Start the optional backup server on a separate PC / NAS** (or prepare an SFTP/S3/B2/R2 target; see [docs/BACKUPS_AND_RESTORE.md](docs/BACKUPS_AND_RESTORE.md)):

   ```bash
   # On your backup PC / NAS (over Tailscale):
   make up-backup-server
   ```

3. **Bootstrap secrets and config files** on the VPS:

   ```bash
   make init
   ```

   Edit the generated gitignored files:
   - `.env` — set `BASE_DOMAIN`, `SSL_EMAIL`, `CF_DNS_API_TOKEN` (Cloudflare API token with `Zone → DNS → Edit` for your domain), `TIMEZONE`, `SMTP_PASS`, `GARAGE_STATIC_HOST_RULE`, and `BACKUP_RESTIC_REPO` (printed by `make up-backup-server`).
   - `stacks/mailserver/mailserver.env` — set `SSL_DOMAIN=<BASE_DOMAIN>` and `POSTMASTER_ADDRESS`.
   - `stacks/garage/garage.toml` — replace `example.com` in both `root_domain` entries.

   *(If your host user UID is not `1000`, run `sudo chown -R 1000:1000 data/n8n/files` so `n8n` can write to `/files`.)*

4. **Validate and start**:

   ```bash
   make validate
   make up
   make health
   ```

5. **Register your personal Vaultwarden account**:

   ```bash
   make vault-unlock
   # Register at https://vault.<BASE_DOMAIN>, enable 2FA, save BACKUP_RESTIC_PASSWORD
   make vault-lock
   ```

6. **Create mailboxes, DKIM, and Garage layout**:

   ```bash
   make mail-add EMAIL=no-reply@<BASE_DOMAIN>
   make mail-add EMAIL=you@<BASE_DOMAIN>
   make mail-dkim
   make garage-init CAPACITY=20G
   ```

7. **Initialize and schedule zero-retention off-site backups**:

   ```bash
   make backup-init
   make backup && make backup-verify
   sudo make backup-install-timer
   make audit
   ```

Run `make help` to see all operational commands.

## Guides

- [VPS Host Hardening & Tailscale Split DNS](docs/VPS_HARDENING.md)
- [Private File Cloud with OpenCloud](docs/OPENCLOUD_CLOUD.md)
- [Private Photos & Videos with Immich](docs/IMMICH_PHOTOS.md)
- [Static Websites & S3 with Garage](docs/STATIC_SITES_GARAGE.md)
- [Off-Site Incremental Backups with Restic](docs/BACKUPS_AND_RESTORE.md)
- [Mailserver DNS & Setup](stacks/mailserver/README.md)
