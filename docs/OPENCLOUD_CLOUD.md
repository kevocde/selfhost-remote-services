# Private File Cloud with OpenCloud

OpenCloud (`opencloudeu/opencloud:9.1.1`) provides a modern, Go-based private file cloud (Web UI, Spaces, Desktop/Mobile sync, TUS resumable uploads, and WebDAV) using ~200–350 MB RAM with zero PHP or SQL database attack surface.

## 1. Architecture & Security Model

- **Sandboxed image decoding:** `thumbnails` is excluded from the main `opencloud` process (`OC_EXCLUDE_RUN_SERVICES=thumbnails`) and isolated inside `opencloud-thumbnails` on the internal-only `opencloud_thumbnails_net` network without access to `/etc/opencloud` secrets or `/var/lib/opencloud` storage.
- **Hardened containers:** Both containers run non-root (`1000:1000`, matching OpenCloud's internal volume owner), `read_only: true` with `noexec,nosuid,nodev` `/tmp` tmpfs, `cap_drop: [ALL]`, `no-new-privileges:true`, strict memory/PID limits, and native Go health probes (`opencloud proxy health` and `opencloud thumbnails health`).
- **Hardened defaults:** Basic Auth is disabled (`PROXY_ENABLE_BASIC_AUTH=false`), demo users are disabled, public share links require passwords (`OC_SHARING_PUBLIC_SHARE_MUST_HAVE_PASSWORD=true`), passwords enforce 12+ characters with mixed character classes, update checks are disabled, and `stacks/opencloud/csp.yaml` strips third-party CSP origins.
- **Verified TLS & SMTP:** Traefik terminates TLS on `https://${OPENCLOUD_SUBDOMAIN:-drive}.${BASE_DOMAIN}` via `opencloud_net`, while `opencloud` sends share notifications over `mail_net` using verified STARTTLS (`NOTIFICATIONS_SMTP_INSECURE=false`, `OC_INSECURE=false`).
- **8 GB / 4-core VPS sizing:** Collabora Online (`CODE`) is intentionally omitted by default because it adds ~1.2–1.5 GB RAM under load and requires `SYS_ADMIN` plus unconfined seccomp/AppArmor. OpenCloud previews PDFs, images, media, Markdown, and text natively alongside existing Docmost and Stirling PDF.

## 2. Fresh Setup vs Existing VPS Upgrade

- **Fresh VPS:** `make init` automatically populates `OPENCLOUD_VERSION=9.1.1`, `OPENCLOUD_SUBDOMAIN=drive`, and a random `OPENCLOUD_ADMIN_PASS` in `.env` (`0600`).
- **Upgrading an existing `.env`:** Append the variables while preserving `0600` permissions:

```bash
(
  umask 077
  cat <<EOF >> .env

OPENCLOUD_VERSION=9.1.1
OPENCLOUD_SUBDOMAIN=drive
OPENCLOUD_ADMIN_PASS=$(make gen-secret)
EOF
  chmod 600 .env
)
```

Ensure `drive.<BASE_DOMAIN>` resolves to your VPS public IP (covered automatically if using a wildcard `*.<BASE_DOMAIN>` DNS record), then validate and start:

```bash
make validate
make up
make cloud-status
make cloud-test
```

## 3. First Login & Password Rotation

1. Sign in at `https://drive.<BASE_DOMAIN>` with username `admin` and `OPENCLOUD_ADMIN_PASS` from `.env`.
2. Store the credentials in Vaultwarden, then rotate the password interactively if desired (never exposed in `ps`):

```bash
make cloud-reset-pass USER=admin
```

## 4. Desktop, Mobile & WebDAV Clients

- **Desktop & Mobile Apps:** Install the official **OpenCloud** (or ownCloud Infinite Scale / OIDC-compatible) client for Windows, macOS, Linux, iOS, or Android and enter `https://drive.<BASE_DOMAIN>`. Authentication completes via browser OIDC login.
- **WebDAV (rclone / OS file managers):** Because Basic Auth is disabled for security, generate a scoped **App Token / App Password** inside the OpenCloud Web UI (*User menu → Settings → Tokens / App Passwords*) when connecting non-OIDC WebDAV clients to `https://drive.<BASE_DOMAIN>/remote.php/dav/files/<username>/`.

## 5. Operations, Testing & Disaster Recovery

```bash
make cloud-status                # Version, supervised services, and container health probes
make cloud-test                  # Automated health, sandbox, HTTPS headers, CSP, OIDC & WebDAV auth checks
make cloud-logs                  # Recent logs for opencloud and opencloud-thumbnails
make cloud-reset-pass USER=admin # Interactive password reset
```

### Backup & Restore

`make backup` archives `opencloud_config` (`opencloud.yaml` JWT/transfer secrets) inside `latest-critical.tar.gz.age` and `opencloud_data` (IDM user directory + DecomposedFS blobs) inside `latest-blobs.tar.gz.age`.

To restore both volumes consistently, stop OpenCloud first:

```bash
docker compose stop opencloud opencloud-thumbnails
make backup-decrypt FILE=backups/latest-critical.tar.gz.age KEY=/path/to/vps-backup-age.key
make backup-decrypt FILE=backups/latest-blobs.tar.gz.age KEY=/path/to/vps-backup-age.key
mkdir -p restore-tmp/critical restore-tmp/blobs
tar -xzf restore-tmp/latest-critical.tar.gz -C restore-tmp/critical
tar -xzf restore-tmp/latest-blobs.tar.gz -C restore-tmp/blobs
docker run --rm -v <project>_opencloud_config:/cfg -v "$(pwd)/restore-tmp/critical:/in:ro" alpine:3.21 \
  sh -ec 'rm -rf /cfg/* && tar -xzf /in/opencloud_config.tar.gz -C /cfg && chown -R 1000:1000 /cfg'
docker run --rm -v <project>_opencloud_data:/data -v "$(pwd)/restore-tmp/blobs/opencloud_data:/in:ro" alpine:3.21 \
  sh -ec 'rm -rf /data/* && cp -a /in/. /data/ && chown -R 1000:1000 /data'
docker compose start opencloud-thumbnails opencloud
```
