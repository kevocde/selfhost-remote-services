# Static Websites & S3 with Garage

Garage (`dxflrs/garage:v2.6.0`) replaces AWS S3 and static website hosting using ~50 MB RAM.

## 1. Configure `garage.toml` & Initialize Cluster

After running `make init`, replace `example.com` in `stacks/garage/garage.toml` (`[s3_api].root_domain` and `[s3_web].root_domain`) with your `BASE_DOMAIN`, start the stack (`make up`), and initialize the single-node layout:

```bash
make garage-init CAPACITY=20G
```

## 2. Create a Static Site Bucket & Key

```bash
make garage-site-create SITE=my-site
```

This creates the bucket, enables `s3_web` (`index.html`), creates a dedicated key `my-site-deploy`, and prints `Key ID` and `Secret key`.

## 3. Routing the Site Domain in Traefik

Set `GARAGE_STATIC_HOST_RULE` in `.env` with the domains served by Garage's `s3_web` gateway (port `3902`), then run `make up-svc SVC=garage`:

```env
GARAGE_STATIC_HOST_RULE=Host(`my-site.sites.example.com`) || Host(`landing.example.com`)
```

For custom domains (`landing.example.com`), bind a bucket alias inside Garage:

```bash
docker exec garage /garage bucket alias my-site landing.example.com
```

> Tip: For automatic wildcard certificates (`*.sites.<BASE_DOMAIN>`), switch Traefik's `mytlschallenge` resolver to Cloudflare DNS-01 (`--certificatesresolvers.mytlschallenge.acme.dnschallenge.provider=cloudflare` + `CF_DNS_API_TOKEN`).

## 4. Deploy with AWS CLI

```bash
export AWS_ACCESS_KEY_ID="<KEY_ID>"
export AWS_SECRET_ACCESS_KEY="<SECRET_KEY>"
export AWS_DEFAULT_REGION="garage"

aws --endpoint-url https://s3.<BASE_DOMAIN> s3 sync ./dist s3://my-site/ --delete
```

## 5. Automated Deploys via GitHub Actions (Cloudflare Pages Alternative)

```yaml
name: Deploy Static Site to Garage
on:
  push:
    branches: [main]
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: npm ci && npm run build
      - name: Sync to Garage S3
        env:
          AWS_ACCESS_KEY_ID: ${{ secrets.GARAGE_KEY_ID }}
          AWS_SECRET_ACCESS_KEY: ${{ secrets.GARAGE_SECRET_KEY }}
          AWS_DEFAULT_REGION: garage
        run: aws --endpoint-url https://s3.${{ secrets.BASE_DOMAIN }} s3 sync ./dist s3://my-site/ --delete
```

Optional CDN: place Cloudflare Proxy (orange cloud) in front of your static domain for free global edge caching and DDoS absorption.
