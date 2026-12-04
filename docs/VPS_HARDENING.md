# VPS Host Hardening

Apply these host-level controls on the fresh VPS alongside the Docker stack.

## 1. Tailscale Split DNS (Admin Endpoints)

Point the following DNS records to your VPS **Tailscale IP (`100.x.y.z`)** (either via Tailscale Split DNS or direct A records):

- `traefik.<BASE_DOMAIN>` -> `100.x.y.z`
- `garage-admin.<BASE_DOMAIN>` -> `100.x.y.z`
- `backups.<BASE_DOMAIN>` -> `100.x.y.z`

Requests from the public Internet receive `403 Forbidden` via `tailscale-only@file`.

## 2. SSH & Firewall (UFW + Docker Bypass Protection)

Lock SSH to Ed25519 keys and allow SSH **only** over `tailscale0`:

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0 to any port 22 proto tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 25/tcp
sudo ufw allow 465/tcp
sudo ufw allow 587/tcp
sudo ufw allow 993/tcp
sudo ufw enable
```

In `/etc/ssh/sshd_config`:

```text
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
```

Because Docker writes directly to `iptables`, install [`ufw-docker`](https://github.com/chaifeng/ufw-docker) or bind internal ports strictly to `127.0.0.1`/Tailscale so published ports never bypass UFW.

## 3. Docker Daemon Defaults (`/etc/docker/daemon.json`)

```json
{
  "live-restore": true,
  "no-new-privileges": true,
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

## 4. Automatic OS Security Patches

```bash
sudo apt update && sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure -plow unattended-upgrades
```

Optional perimeter defense: deploy **CrowdSec** on the host with the Traefik bouncer to automatically block brute-force and scanner IPs.
