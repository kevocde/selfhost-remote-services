# VPS Host Hardening

Apply these host-level controls on the fresh VPS alongside the Docker stack.

## 1. Host Prerequisites & Tailscale Split DNS

Install host tools required by the `Makefile`:

```bash
sudo apt update && sudo apt install -y age apache2-utils unattended-upgrades
```

Point private admin DNS records to your VPS **Tailscale IP (`100.x.y.z`)** (via Tailscale Split DNS or direct A records):

- `traefik.<BASE_DOMAIN>` -> `100.x.y.z`
- `garage-admin.<BASE_DOMAIN>` -> `100.x.y.z`
- `backups.<BASE_DOMAIN>` -> `100.x.y.z`

> Note: Let's Encrypt `tlschallenge` (ALPN-01) cannot reach RFC 6598 Tailscale IPs (`100.64.0.0/10`) from the public Internet. For trusted HTTPS certificates on Split-DNS hostnames, configure a DNS-01 challenge in Traefik (e.g. Cloudflare `dnschallenge.provider=cloudflare`), and narrow `tailscale-only` `sourceRange` in `stacks/traefik/dynamic/middlewares.yml` to your explicit Tailscale admin IPs.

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
  "userland-proxy": false,
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

Setting `"userland-proxy": false` preserves real client Tailscale source IPs inside Traefik instead of masking them with the Docker bridge gateway IP.

## 4. Automatic OS Security Patches

Enable automatic security updates (`unattended-upgrades` was installed in step 1):

```bash
sudo dpkg-reconfigure -plow unattended-upgrades
```

Optional perimeter defense: deploy **CrowdSec** on the host with the Traefik bouncer to automatically block brute-force and scanner IPs.
