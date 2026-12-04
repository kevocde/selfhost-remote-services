# docker-mailserver

Full self-hosted mail server (SMTP + IMAPS 993 + Rspamd) managed through the root `Makefile` using the built-in `setup` binary inside the container.

## Setup

1. Run `make init` from the repository root (copies `mailserver.env-example` to gitignored `stacks/mailserver/mailserver.env`).
2. Set `SSL_DOMAIN=mail.<your-domain>` and `POSTMASTER_ADDRESS=postmaster@<your-domain>` in `stacks/mailserver/mailserver.env`.
3. Start the stack (`make up`), create mailboxes and generate DKIM:

```bash
make mail-add EMAIL=no-reply@<domain> PASS=<strong-password>
make mail-add EMAIL=you@<domain> PASS=<strong-password>
make mail-dkim
```

## Required DNS Records

- `A      mail.<domain>   <vps-public-ip>`
- `MX     <domain>        mail.<domain>`
- `TXT    <domain>        "v=spf1 mx -all"`
- `TXT    dkim._domainkey.<domain>` (printed by `make mail-dkim`)
- `TXT    _dmarc.<domain> "v=DMARC1; p=quarantine; rua=mailto:postmaster@<domain>"`
- `PTR/rDNS` on your VPS provider: `<vps-public-ip>` -> `mail.<domain>`
