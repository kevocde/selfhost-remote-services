SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

COMPOSE := docker compose
BACKUP_COMPOSE := docker compose -f stacks/backup/compose.yml --env-file stacks/backup/.env
DEFAULT_PROJECT := $(shell basename "$(CURDIR)" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_-')
ENV_GET = awk -F= -v k='$(1)' '$$1==k {sub(/^[^=]*=/,""); gsub(/^["'\'']|["'\'']$$/,""); print; exit}' .env
BACKUP_ENV_GET = awk -F= -v k='$(1)' '$$1==k {sub(/^[^=]*=/,""); gsub(/^["'\'']|["'\'']$$/,""); print; exit}' stacks/backup/.env

define RESTIC_SETUP
RESTIC_VER="$$($(call ENV_GET,RESTIC_VERSION))"; RESTIC_VER="$${RESTIC_VER:-0.20.0}"; \
RESTIC_REPOSITORY="$$($(call ENV_GET,BACKUP_RESTIC_REPO))"; \
RESTIC_PASSWORD="$$($(call ENV_GET,BACKUP_RESTIC_PASSWORD))"; \
AWS_ACCESS_KEY_ID="$$($(call ENV_GET,BACKUP_S3_ACCESS_KEY))"; \
AWS_SECRET_ACCESS_KEY="$$($(call ENV_GET,BACKUP_S3_SECRET_KEY))"; \
SFTP_KEY="$$($(call ENV_GET,BACKUP_SFTP_KEY_FILE))"; \
ENV_PROJ="$$($(call ENV_GET,COMPOSE_PROJECT_NAME))"; \
PROJ="$${COMPOSE_PROJECT_NAME:-$${ENV_PROJ:-$(DEFAULT_PROJECT)}}"; \
test -n "$$RESTIC_REPOSITORY" && [ "$$RESTIC_REPOSITORY" != "FILL_ME" ] || { echo "ERROR: Set BACKUP_RESTIC_REPO in .env"; exit 1; }; \
test -n "$$RESTIC_PASSWORD" && [ "$$RESTIC_PASSWORD" != "CHANGE_ME" ] || { echo "ERROR: Set BACKUP_RESTIC_PASSWORD in .env"; exit 1; }; \
export RESTIC_REPOSITORY RESTIC_PASSWORD; \
RESTIC_DOCKER_ARGS=(--rm --network host -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -v "$${PROJ}_restic_cache:/root/.cache/restic"); \
if [ -t 1 ]; then RESTIC_DOCKER_ARGS+=(-t -e RESTIC_PROGRESS_FPS=1); fi; \
if [ -n "$$AWS_ACCESS_KEY_ID" ]; then export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; RESTIC_DOCKER_ARGS+=(-e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY); fi; \
RESTIC_EXTRA_OPTS=(); \
if [ ! -t 1 ]; then RESTIC_EXTRA_OPTS+=(--verbose=1); fi; \
if [ -n "$$SFTP_KEY" ]; then test -f "$$SFTP_KEY" || { echo "ERROR: BACKUP_SFTP_KEY_FILE not found: $$SFTP_KEY"; exit 1; }; RESTIC_DOCKER_ARGS+=(-v "$$SFTP_KEY:/root/.ssh/id_backup:ro"); RESTIC_EXTRA_OPTS+=(-o 'sftp.args=-i /root/.ssh/id_backup -o StrictHostKeyChecking=accept-new'); fi
endef

.PHONY: help init init-force validate gen-secret \
        up up-svc down restart restart-svc pull update ps health logs logs-svc stats prune \
        backup-init backup backup-list backup-verify backup-stats backup-restore backup-install-timer restore-db restore-immich-db \
        backup-server-init up-backup-server down-backup-server backup-server-logs backup-server-prune \
        db-shell db-list valkey-cli valkey-info \
        mail-add mail-del mail-list mail-alias mail-dkim mail-logs \
        garage-init garage-status garage-site-create garage-buckets garage-keys \
        cloud-status cloud-logs cloud-reset-pass cloud-test \
        immich-status immich-logs immich-users immich-reset-pass immich-bulk-on immich-bulk-off immich-test \
        audit vault-unlock vault-lock

help: ## Show available targets grouped by category
	@awk 'BEGIN {FS = ":.*## "} \
	  /^### / {printf "\n\033[1m%s\033[0m\n", substr($$0, 5)} \
	  /^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

### Bootstrap & Validation

init: ## Generate .env with random secrets, mailserver.env, garage.toml and data dirs
	@mkdir -p data/mailserver/config data/n8n/files
	@(umask 077; mkdir -p data/traefik/acme && touch data/traefik/acme/acme.json)
	@if [ ! -f .env ]; then \
	  HOST_UID="$$(id -u)"; HOST_GID="$$(id -g)"; \
	  (umask 077; awk -v u="$$HOST_UID" -v g="$$HOST_GID" 'BEGIN{srand()} { \
	    line=$$0; \
	    if (line ~ /^PUID=/) { line="PUID=" u; } \
	    else if (line ~ /^PGID=/) { line="PGID=" g; } \
	    else if (line ~ /^GARAGE_RPC_SECRET=CHANGE_ME$$/) { \
	      "openssl rand -hex 32" | getline s; close("openssl rand -hex 32"); \
	      sub(/CHANGE_ME/, s, line); \
	    } else if (line ~ /=CHANGE_ME$$/) { \
	      "openssl rand -hex 24" | getline s; close("openssl rand -hex 24"); \
	      sub(/CHANGE_ME/, s, line); \
	    } \
	    print line; \
	  }' .env-example > .env); \
	  echo "Created .env (0600, PUID=$$HOST_UID PGID=$$HOST_GID). Edit BASE_DOMAIN, SSL_EMAIL, CF_DNS_API_TOKEN, TIMEZONE, SMTP_PASS and BACKUP_RESTIC_REPO."; \
	else \
	  echo ".env already exists (use 'make init-force' to regenerate)."; \
	fi
	@if [ ! -f stacks/mailserver/mailserver.env ]; then \
	  (umask 077; cp stacks/mailserver/mailserver.env-example stacks/mailserver/mailserver.env); \
	  echo "Created stacks/mailserver/mailserver.env (0600). Set SSL_DOMAIN and POSTMASTER_ADDRESS."; \
	fi
	@if [ ! -f stacks/garage/garage.toml ]; then \
	  cp stacks/garage/garage.toml-example stacks/garage/garage.toml; \
	  echo "Created stacks/garage/garage.toml. Set root_domain values to your BASE_DOMAIN."; \
	fi

init-force: ## Regenerate .env after confirmation
	@read -r -p "Overwrite .env with new secrets? [y/N] " ans; \
	[ "$$ans" = "y" ] || [ "$$ans" = "Y" ] || exit 1; \
	rm -f .env
	@$(MAKE) init

validate: ## Validate Compose config, Garage TOML, init-db.sh, permissions and placeholders
	@for f in .env stacks/mailserver/mailserver.env data/traefik/acme/acme.json; do \
	  test -f "$$f" || { echo "ERROR: $$f missing. Run 'make init'."; exit 1; }; \
	  PERM="$$(stat -c '%a' "$$f")"; [ "$$PERM" = "600" ] || { echo "ERROR: $$f mode is $$PERM (expected 600)."; exit 1; }; \
	done
	@test -f stacks/garage/garage.toml || { echo "ERROR: stacks/garage/garage.toml missing."; exit 1; }
	@test -f stacks/opencloud/csp.yaml || { echo "ERROR: stacks/opencloud/csp.yaml missing."; exit 1; }
	@! grep -Eq '^[[:space:]]*[^#]*(CHANGE_ME|FILL_ME|example\.com)' .env || { echo "ERROR: Unresolved placeholders in .env."; exit 1; }
	@! grep -Eq '^[[:space:]]*[^#]*example\.com' stacks/mailserver/mailserver.env || { echo "ERROR: Replace example.com in stacks/mailserver/mailserver.env."; exit 1; }
	@! grep -Eq '^[[:space:]]*[^#]*example\.com' stacks/garage/garage.toml || { echo "ERROR: Replace example.com in stacks/garage/garage.toml."; exit 1; }
	@$(COMPOSE) config --quiet
	@python3 -c 'import tomllib; tomllib.load(open("stacks/garage/garage.toml", "rb"))'
	@sh -n stacks/database/init-db.sh
	@echo "All validations passed."

gen-secret: ## Generate a 32-byte random hex secret
	@openssl rand -hex 32

### Lifecycle

up: ## Start all stacks in detached mode
	@$(COMPOSE) up -d --remove-orphans

up-svc: ## Start or recreate a single service (SVC=name)
	@test -n "$(SVC)" || { echo "Usage: make up-svc SVC=<service>"; exit 1; }
	@$(COMPOSE) up -d --no-deps "$(SVC)"

down: ## Stop all containers while preserving volumes
	@$(COMPOSE) down

restart: ## Restart all services
	@$(COMPOSE) restart

restart-svc: ## Restart a single service (SVC=name)
	@test -n "$(SVC)" || { echo "Usage: make restart-svc SVC=<service>"; exit 1; }
	@$(COMPOSE) restart "$(SVC)"

pull: ## Pull latest pinned images
	@$(COMPOSE) pull

update: ## Safe update: backup -> pull -> up -> health
	@$(MAKE) backup
	@$(MAKE) pull
	@$(MAKE) up
	@$(MAKE) health

ps: ## List container status
	@$(COMPOSE) ps

health: ## Show healthcheck status for all containers
	@ENV_PROJ="$$( [ -f .env ] && $(call ENV_GET,COMPOSE_PROJECT_NAME) || true )"; \
	PROJ="$${COMPOSE_PROJECT_NAME:-$${ENV_PROJ:-$(DEFAULT_PROJECT)}}"; \
	docker ps --filter "label=com.docker.compose.project=$$PROJ" \
	  --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"

logs: ## Follow logs for all services
	@$(COMPOSE) logs -f --tail=100

logs-svc: ## Follow logs for a single service (SVC=name)
	@test -n "$(SVC)" || { echo "Usage: make logs-svc SVC=<service>"; exit 1; }
	@$(COMPOSE) logs -f --tail=100 "$(SVC)"

stats: ## Show CPU, memory and network usage snapshot
	@docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}"

prune: ## Remove unused images and build cache (preserves all volumes)
	@docker image prune -f
	@docker builder prune -f

### Backups & Restore (Zero Local Retention via Restic)

backup-init: ## Initialize the remote restic backup repository once
	@$(RESTIC_SETUP); \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" init

backup: ## Stream hot DB/config dumps + data volumes directly to remote restic repo (0 B retained on VPS)
	@$(RESTIC_SETUP); \
	DOM="$$($(call ENV_GET,BASE_DOMAIN))"; DOM="$${DOM:-vps}"; \
	PG_USER="$$($(call ENV_GET,POSTGRES_USER))"; \
	N8N_DB="$$($(call ENV_GET,N8N_DB))"; \
	EVO_DB="$$($(call ENV_GET,EVOLUTION_DB))"; \
	DOC_DB="$$($(call ENV_GET,DOCMOST_DB))"; \
	IMMICH_DB_USER="$$($(call ENV_GET,IMMICH_DB_USER))"; IMMICH_DB_USER="$${IMMICH_DB_USER:-postgres}"; \
	IMMICH_DB="$$($(call ENV_GET,IMMICH_DB_NAME))"; IMMICH_DB="$${IMMICH_DB:-immich}"; \
	UID_G="$$(id -u):$$(id -g)"; \
	TMP="$$(mktemp -d)"; chmod 700 "$$TMP"; trap 'rm -rf "$$TMP"' EXIT; \
	mkdir -p "$$TMP/critical/db" "$$TMP/critical/vault" "$$TMP/critical/config"; \
	$(COMPOSE) exec -T db pg_dumpall -U "$$PG_USER" --clean --if-exists > "$$TMP/critical/db/all.sql"; \
	for d in "$$N8N_DB" "$$EVO_DB" "$$DOC_DB"; do \
	  $(COMPOSE) exec -T db pg_dump -U "$$PG_USER" -Fc "$$d" > "$$TMP/critical/db/$${d}.dump"; \
	done; \
	$(COMPOSE) exec -T immich-postgres pg_dump --clean --if-exists --dbname="$$IMMICH_DB" --username="$$IMMICH_DB_USER" > "$$TMP/critical/db/immich.sql"; \
	test -s "$$TMP/critical/db/immich.sql" || { echo "ERROR: Immich PostgreSQL backup failed."; exit 1; }; \
	docker run --rm -v "$${PROJ}_vault_data:/data" -v "$$TMP/critical/vault:/out" alpine:3.21 \
	  sh -ec 'apk add -q sqlite && sqlite3 /data/db.sqlite3 ".backup /out/db.sqlite3" && for p in /data/rsa_key* /data/attachments /data/sends; do if [ -e "$$p" ]; then cp -a "$$p" /out/; fi; done && chown -R '"$$UID_G"' /out'; \
	test -s "$$TMP/critical/vault/db.sqlite3" || { echo "ERROR: Vaultwarden SQLite backup failed."; exit 1; }; \
	cp -a .env stacks/mailserver/mailserver.env stacks/garage/garage.toml "$$TMP/critical/config/" 2>/dev/null || true; \
	[ -f data/traefik/acme/acme.json ] && cp -a data/traefik/acme/acme.json "$$TMP/critical/config/acme.json"; \
	docker run --rm -v "$${PROJ}_stirling_configs:/s:ro" -v "$(CURDIR)/data/mailserver/config:/m:ro" -v "$${PROJ}_opencloud_config:/oc:ro" -v "$$TMP/critical:/out" alpine:3.21 \
	  sh -ec 'tar -czf /out/stirling_configs.tar.gz -C /s . && tar -czf /out/mailserver_config.tar.gz -C /m . && tar -czf /out/opencloud_config.tar.gz -C /oc . && chown '"$$UID_G"' /out/stirling_configs.tar.gz /out/mailserver_config.tar.gz /out/opencloud_config.tar.gz'; \
	docker exec garage /garage meta snapshot >/dev/null 2>&1 || true; \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" \
	  -v "$$TMP/critical:/backup/critical:ro" \
	  -v "$${PROJ}_mail_data:/backup/data/mail_data:ro" \
	  -v "$${PROJ}_mail_state:/backup/data/mail_state:ro" \
	  -v "$${PROJ}_docmost_data:/backup/data/docmost_data:ro" \
	  -v "$${PROJ}_garage_meta:/backup/data/garage_meta:ro" \
	  -v "$${PROJ}_garage_data:/backup/data/garage_data:ro" \
	  -v "$${PROJ}_opencloud_data:/backup/data/opencloud_data:ro" \
	  -v "$${PROJ}_immich_data:/backup/data/immich_data:ro" \
	  -v "$${PROJ}_evolution_data:/backup/data/evolution_data:ro" \
	  -v "$${PROJ}_n8n_data:/backup/data/n8n_data:ro" \
	  -v "$(CURDIR)/data/n8n/files:/backup/data/n8n_files:ro" \
	  "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" backup \
	    --host "$$DOM" --tag vps \
	    --exclude '/backup/data/immich_data/thumbs' \
	    --exclude '/backup/data/immich_data/encoded-video' \
	    --exclude '/backup/data/immich_data/backups' \
	    /backup/critical /backup/data; \
	echo "Off-site restic backup completed (0 B retained locally on VPS)."

backup-list: ## List snapshots stored in the remote restic repository
	@$(RESTIC_SETUP); \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" snapshots

backup-verify: ## Verify integrity of the remote restic repository
	@$(RESTIC_SETUP); \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" check

backup-stats: ## Show deduplicated storage size of the remote restic repository
	@$(RESTIC_SETUP); \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" stats --mode raw-data

backup-restore: ## Restore a snapshot or directory subpath into private restore-tmp/ ([SNAP=latest] [SUBPATH=/backup/critical])
	@$(RESTIC_SETUP); \
	SNAP_ID="$(or $(SNAP),latest)"; \
	TARGET_SPEC="$${SNAP_ID}"; \
	if [ -n "$(SUBPATH)" ]; then TARGET_SPEC="$${SNAP_ID}:$(SUBPATH)"; fi; \
	(umask 077; mkdir -p restore-tmp && chmod 700 restore-tmp); \
	docker run "$${RESTIC_DOCKER_ARGS[@]}" -v "$(CURDIR)/restore-tmp:/restore" \
	  "restic/restic:$${RESTIC_VER}" "$${RESTIC_EXTRA_OPTS[@]}" restore "$$TARGET_SPEC" --target /restore; \
	docker run --rm -v "$(CURDIR)/restore-tmp:/restore" alpine:3.21 chown -R "$$(id -u):$$(id -g)" /restore; \
	echo "Restored $$TARGET_SPEC into restore-tmp/ (0700)."

backup-install-timer: ## Install daily 03:30 AM systemd timer running as repo owner (run with sudo)
	@OWNER="$$(stat -c '%U' "$(CURDIR)")"; GROUP="$$(stat -c '%G' "$(CURDIR)")"; \
	printf '[Unit]\nDescription=VPS Encrypted Backup\nAfter=docker.service\n\n[Service]\nType=oneshot\nUser=%s\nGroup=%s\nWorkingDirectory=%s\nExecStart=/usr/bin/make backup\n' "$$OWNER" "$$GROUP" "$(CURDIR)" > /etc/systemd/system/vps-backup.service; \
	printf '[Unit]\nDescription=Run VPS Encrypted Backup Daily\n\n[Timer]\nOnCalendar=*-*-* 03:30:00\nRandomizedDelaySec=15m\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/vps-backup.timer; \
	systemctl daemon-reload && systemctl enable --now vps-backup.timer; \
	systemctl list-timers vps-backup.timer --no-pager

restore-db: ## Restore a PostgreSQL SQL or custom dump (FILE=path, optional DB=name)
	@test -n "$(FILE)" && test -f "$(FILE)" || { echo "Usage: make restore-db FILE=<all.sql|db.dump> [DB=name]"; exit 1; }
	@PG_USER="$$($(call ENV_GET,POSTGRES_USER))"; \
	read -r -p "Restore $(FILE) into Postgres? Stop n8n/evolution/docmost first. [y/N] " ans; \
	[ "$$ans" = "y" ] || [ "$$ans" = "Y" ] || exit 1; \
	if [[ "$(FILE)" == *.dump ]]; then \
	  test -n "$(DB)" || { echo "Specify DB=<dbname> for .dump files"; exit 1; }; \
	  $(COMPOSE) exec -T db pg_restore -U "$$PG_USER" -d "$(DB)" --clean --if-exists --exit-on-error < "$(FILE)"; \
	else \
	  $(COMPOSE) exec -T db psql -v ON_ERROR_STOP=1 -U "$$PG_USER" -d postgres < "$(FILE)"; \
	fi

restore-immich-db: ## Restore an Immich PostgreSQL dump into immich-postgres (FILE=path.sql[.gz])
	@test -n "$(FILE)" && test -f "$(FILE)" || { echo "Usage: make restore-immich-db FILE=<immich.sql|immich.sql.gz>"; exit 1; }
	@IMMICH_DB_USER="$$($(call ENV_GET,IMMICH_DB_USER))"; IMMICH_DB_USER="$${IMMICH_DB_USER:-postgres}"; \
	IMMICH_DB="$$($(call ENV_GET,IMMICH_DB_NAME))"; IMMICH_DB="$${IMMICH_DB:-immich}"; \
	read -r -p "Restore $(FILE) into immich-postgres ($$IMMICH_DB)? Stop immich-server first. [y/N] " ans; \
	[ "$$ans" = "y" ] || [ "$$ans" = "Y" ] || exit 1; \
	if [[ "$(FILE)" == *.gz ]]; then \
	  gunzip --stdout "$(FILE)" \
	    | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
	    | $(COMPOSE) exec -T immich-postgres psql --dbname="$$IMMICH_DB" --username="$$IMMICH_DB_USER" --single-transaction --set ON_ERROR_STOP=on; \
	else \
	  sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" "$(FILE)" \
	    | $(COMPOSE) exec -T immich-postgres psql --dbname="$$IMMICH_DB" --username="$$IMMICH_DB_USER" --single-transaction --set ON_ERROR_STOP=on; \
	fi

### Optional Backup Server (PC / NAS)

backup-server-init: ## Initialize standalone restic-server config, htpasswd and data dir on backup host
	@if [ ! -f stacks/backup/.env ]; then \
	  HOST_UID="$$(id -u)"; HOST_GID="$$(id -g)"; \
	  TS_IP="$$(command -v tailscale >/dev/null 2>&1 && tailscale ip -4 2>/dev/null | head -n1 || true)"; \
	  BIND_IP="$${TS_IP:-0.0.0.0}"; \
	  (umask 077; awk -v u="$$HOST_UID" -v g="$$HOST_GID" -v b="$$BIND_IP" 'BEGIN{srand()} { \
	    line=$$0; \
	    if (line ~ /^PUID=/) { line="PUID=" u; } \
	    else if (line ~ /^PGID=/) { line="PGID=" g; } \
	    else if (line ~ /^BACKUP_SERVER_BIND=/) { line="BACKUP_SERVER_BIND=" b; } \
	    else if (line ~ /=CHANGE_ME$$/) { \
	      "openssl rand -hex 24" | getline s; close("openssl rand -hex 24"); \
	      sub(/CHANGE_ME/, s, line); \
	    } \
	    print line; \
	  }' stacks/backup/.env-example > stacks/backup/.env); \
	  echo "Created stacks/backup/.env (0600, PUID=$$HOST_UID PGID=$$HOST_GID, BIND=$$BIND_IP)."; \
	  [ "$$BIND_IP" != "0.0.0.0" ] || echo "WARN: Tailscale IP not auto-detected; restrict BACKUP_SERVER_BIND in stacks/backup/.env to your Tailscale/LAN IP."; \
	else \
	  echo "stacks/backup/.env already exists."; \
	fi
	@USER_VAL="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_USER))"; USER_VAL="$${USER_VAL:-vps}"; \
	PASS_VAL="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_PASS))"; \
	BIND_VAL="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_BIND))"; \
	PORT_VAL="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_PORT))"; PORT_VAL="$${PORT_VAL:-8000}"; \
	RS_VER="$$($(call BACKUP_ENV_GET,REST_SERVER_VERSION))"; RS_VER="$${RS_VER:-0.15.0}"; \
	DATA_DIR="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_DATA_DIR))"; DATA_DIR="$${DATA_DIR:-../../backups-repo}"; \
	DATA_PATH="$$(cd stacks/backup && realpath -m "$$DATA_DIR")"; \
	mkdir -p "$$DATA_PATH"; \
	if [ ! -f stacks/backup/htpasswd ]; then \
	  if command -v htpasswd >/dev/null 2>&1; then \
	    ENTRY="$$(printf '%s\n' "$$PASS_VAL" | htpasswd -niB "$$USER_VAL")"; \
	  else \
	    ENTRY="$$(printf '%s\n' "$$PASS_VAL" | docker run --rm -i "restic/rest-server:$${RS_VER}" htpasswd -niB "$$USER_VAL")"; \
	  fi; \
	  (umask 077; printf '%s\n' "$$ENTRY" > stacks/backup/htpasswd); \
	  echo "Created stacks/backup/htpasswd (0600, bcrypt)."; \
	fi; \
	HOST_HINT="$$BIND_VAL"; [ "$$HOST_HINT" != "0.0.0.0" ] || HOST_HINT="<BACKUP_SERVER_TAILSCALE_OR_LAN_IP>"; \
	echo "Data directory: $$DATA_PATH"; \
	echo "Set this on your VPS .env: BACKUP_RESTIC_REPO=rest:http://$${USER_VAL}:$${PASS_VAL}@$${HOST_HINT}:$${PORT_VAL}/$${USER_VAL}"

up-backup-server: ## Start standalone append-only restic backup server on this PC/NAS (auto-initializes)
	@if [ ! -f stacks/backup/.env ] || [ ! -f stacks/backup/htpasswd ]; then $(MAKE) backup-server-init; fi
	@DATA_DIR="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_DATA_DIR))"; DATA_DIR="$${DATA_DIR:-../../backups-repo}"; \
	mkdir -p "$$(cd stacks/backup && realpath -m "$$DATA_DIR")"
	@$(BACKUP_COMPOSE) up -d --remove-orphans
	@$(BACKUP_COMPOSE) ps

down-backup-server: ## Stop standalone restic backup server while preserving stored repositories
	@$(BACKUP_COMPOSE) down

backup-server-logs: ## Show recent standalone restic backup server logs
	@$(BACKUP_COMPOSE) logs --tail=100 restic-server

backup-server-prune: ## Apply retention policy and prune old snapshots locally on the backup server
	@test -f stacks/backup/.env || { echo "ERROR: stacks/backup/.env missing. Run 'make backup-server-init'."; exit 1; }
	@USER_VAL="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_USER))"; USER_VAL="$${USER_VAL:-vps}"; \
	RESTIC_VER="$$($(call BACKUP_ENV_GET,RESTIC_VERSION))"; RESTIC_VER="$${RESTIC_VER:-0.20.0}"; \
	DATA_DIR="$$($(call BACKUP_ENV_GET,BACKUP_SERVER_DATA_DIR))"; DATA_DIR="$${DATA_DIR:-../../backups-repo}"; \
	DATA_PATH="$$(cd stacks/backup && realpath -m "$$DATA_DIR")"; \
	D="$$($(call BACKUP_ENV_GET,BACKUP_RETENTION_DAILY))"; D="$${D:-7}"; \
	W="$$($(call BACKUP_ENV_GET,BACKUP_RETENTION_WEEKLY))"; W="$${W:-4}"; \
	M="$$($(call BACKUP_ENV_GET,BACKUP_RETENTION_MONTHLY))"; M="$${M:-6}"; \
	test -d "$$DATA_PATH/$$USER_VAL" || { echo "ERROR: Repo directory not found: $$DATA_PATH/$$USER_VAL"; exit 1; }; \
	read -r -s -p "Enter VPS BACKUP_RESTIC_PASSWORD to prune $$DATA_PATH/$$USER_VAL: " RESTIC_PASSWORD; echo ""; \
	export RESTIC_PASSWORD; \
	PRUNE_TTY=(); if [ -t 1 ]; then PRUNE_TTY=(-t -e RESTIC_PROGRESS_FPS=1); fi; \
	docker run --rm "$${PRUNE_TTY[@]}" -u "$$(id -u):$$(id -g)" -e RESTIC_PASSWORD -e RESTIC_CACHE_DIR=/tmp/restic-cache -v "$$DATA_PATH/$$USER_VAL:/repo" \
	  "restic/restic:$${RESTIC_VER}" -r /repo forget --keep-daily "$$D" --keep-weekly "$$W" --keep-monthly "$$M" --prune

### Database & Valkey

db-shell: ## Open psql shell inside PostgreSQL
	@PG_USER="$$($(call ENV_GET,POSTGRES_USER))"; $(COMPOSE) exec db psql -U "$$PG_USER" -d postgres

db-list: ## List PostgreSQL databases, owners and disk sizes
	@PG_USER="$$($(call ENV_GET,POSTGRES_USER))"; \
	$(COMPOSE) exec -T db psql -U "$$PG_USER" -d postgres -c \
	  "SELECT d.datname AS database, pg_get_userbyid(d.datdba) AS owner, pg_size_pretty(pg_database_size(d.datname)) AS size FROM pg_database d WHERE NOT d.datistemplate ORDER BY d.datname;"

valkey-cli: ## Open authenticated Valkey CLI
	@$(COMPOSE) exec valkey valkey-cli

valkey-info: ## Show Valkey memory, persistence and keyspace stats
	@$(COMPOSE) exec -T valkey valkey-cli info memory persistence keyspace

### Mailserver

mail-add: ## Add mailbox interactively without exposing password in ps (EMAIL=user@domain)
	@test -n "$(EMAIL)" || { echo "Usage: make mail-add EMAIL=<email>"; exit 1; }
	@docker exec -it mailserver setup email add "$(EMAIL)"

mail-del: ## Delete mailbox (EMAIL=user@domain)
	@test -n "$(EMAIL)" || { echo "Usage: make mail-del EMAIL=<email>"; exit 1; }
	@read -r -p "Delete mailbox $(EMAIL)? [y/N] " ans; \
	[ "$$ans" = "y" ] || [ "$$ans" = "Y" ] || exit 1; \
	docker exec mailserver setup email del "$(EMAIL)"

mail-list: ## List mail accounts and aliases
	@docker exec mailserver setup email list
	@docker exec mailserver setup alias list

mail-alias: ## Add mail alias (FROM=alias@domain TO=target@domain)
	@test -n "$(FROM)" && test -n "$(TO)" || { echo "Usage: make mail-alias FROM=<alias> TO=<target>"; exit 1; }
	@docker exec mailserver setup alias add "$(FROM)" "$(TO)"

mail-dkim: ## Generate DKIM keys (Rspamd) and print DNS TXT record
	@docker exec mailserver setup config dkim
	@find data/mailserver/config -name '*.txt' -exec sh -c 'echo "=== $$1 ==="; cat "$$1"' _ {} \;

mail-logs: ## Show recent mailserver logs
	@$(COMPOSE) logs --tail=100 mailserver

### Garage S3 & Static Sites

garage-init: ## Initialize single-node Garage layout (CAPACITY=20G)
	@CAP="$(or $(CAPACITY),20G)"; \
	NODE_ID="$$(docker exec garage /garage status | awk '/^[0-9a-f]{16}/{print $$1; exit}')"; \
	test -n "$$NODE_ID" || { echo "ERROR: Could not read Garage Node ID"; exit 1; }; \
	docker exec garage /garage layout assign -z dc1 -c "$$CAP" "$$NODE_ID"; \
	docker exec garage /garage layout apply --version 1; \
	docker exec garage /garage status

garage-status: ## Show Garage cluster status
	@docker exec garage /garage status

garage-site-create: ## Create static website bucket and R/W access key (SITE=name)
	@test -n "$(SITE)" || { echo "Usage: make garage-site-create SITE=<name>"; exit 1; }
	@DOM="$$($(call ENV_GET,BASE_DOMAIN))"; \
	docker exec garage /garage bucket create "$(SITE)"; \
	docker exec garage /garage bucket website --allow "$(SITE)"; \
	docker exec garage /garage key create "$(SITE)-deploy"; \
	docker exec garage /garage bucket allow --read --write --owner "$(SITE)" --key "$(SITE)-deploy"; \
	echo "Deploy with: aws --endpoint-url https://s3.$${DOM} s3 sync ./dist s3://$(SITE)/"

garage-buckets: ## List Garage S3 buckets
	@docker exec garage /garage bucket list

garage-keys: ## List Garage access keys
	@docker exec garage /garage key list

### OpenCloud

cloud-status: ## Show OpenCloud version, running microservices and health probes
	@$(COMPOSE) exec -T opencloud opencloud version
	@$(COMPOSE) exec -T opencloud opencloud list
	@$(COMPOSE) exec -T opencloud opencloud proxy health && echo "opencloud proxy: OK"
	@$(COMPOSE) exec -T opencloud-thumbnails opencloud thumbnails health && echo "opencloud-thumbnails: OK"

cloud-logs: ## Show recent OpenCloud and thumbnails sandbox logs
	@$(COMPOSE) logs --tail=100 opencloud opencloud-thumbnails

cloud-reset-pass: ## Reset an OpenCloud user password interactively (USER=admin)
	@U="$(or $(USER),admin)"; \
	$(COMPOSE) exec -it opencloud opencloud idm resetpassword --user-name "$$U"

cloud-test: ## Run live health, sandbox isolation, OIDC and HTTPS security tests for OpenCloud
	@test -f .env || { echo "ERROR: .env missing. Run 'make init'."; exit 1; }
	@DOM="$$($(call ENV_GET,BASE_DOMAIN))"; \
	SUB="$$($(call ENV_GET,OPENCLOUD_SUBDOMAIN))"; SUB="$${SUB:-drive}"; \
	URL="https://$${SUB}.$${DOM}"; \
	echo "=== 1. Container Health Probes ==="; \
	$(COMPOSE) exec -T opencloud opencloud proxy health && echo "PASS: opencloud proxy health"; \
	$(COMPOSE) exec -T opencloud-thumbnails opencloud thumbnails health && echo "PASS: opencloud-thumbnails health"; \
	echo "=== 2. Microservice & Sandbox Isolation ==="; \
	SVCS="$$($(COMPOSE) exec -T opencloud opencloud list)"; \
	grep -Eq '(^|[[:space:]|])notifications([[:space:]|]|$$)' <<<"$$SVCS" && echo "PASS: notifications enabled" || { echo "FAIL: notifications not running"; exit 1; }; \
	! grep -Eq '(^|[[:space:]|])thumbnails([[:space:]|]|$$)' <<<"$$SVCS" && echo "PASS: thumbnails excluded from main process" || { echo "FAIL: thumbnails running inside main process"; exit 1; }; \
	$(COMPOSE) exec -T opencloud-thumbnails sh -ec '[ ! -e /etc/opencloud/opencloud.yaml ] && [ ! -d /var/lib/opencloud/storage ]' && echo "PASS: thumbnails sandbox has no access to secrets/data"; \
	echo "=== 3. HTTPS, Security Headers & OIDC Discovery ($${URL}) ==="; \
	HDRS="$$(curl -fsSI --max-time 10 "$${URL}/")"; \
	grep -iq '^strict-transport-security:' <<<"$$HDRS" && echo "PASS: HSTS header present" || { echo "FAIL: missing HSTS"; exit 1; }; \
	grep -iq '^x-content-type-options:.*nosniff' <<<"$$HDRS" && echo "PASS: X-Content-Type-Options nosniff" || { echo "FAIL: missing nosniff"; exit 1; }; \
	grep -iq '^content-security-policy:' <<<"$$HDRS" && echo "PASS: CSP header present" || { echo "FAIL: missing CSP"; exit 1; }; \
	OIDC="$$(curl -fsS --max-time 10 "$${URL}/.well-known/openid-configuration")"; \
	grep -q '"issuer"' <<<"$$OIDC" && echo "PASS: OIDC discovery endpoint valid" || { echo "FAIL: OIDC discovery failed"; exit 1; }; \
	echo "=== 4. Basic Auth Disabled Check ==="; \
	CODE="$$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -u 'invalid:invalid' "$${URL}/remote.php/dav/files/")"; \
	[ "$$CODE" = "401" ] && echo "PASS: unauthenticated/basic WebDAV rejected (HTTP 401)" || { echo "FAIL: unexpected WebDAV status $$CODE"; exit 1; }; \
	echo "All OpenCloud checks passed."

### Immich

immich-status: ## Show Immich version, mode, health probes and database size
	@IMMICH_DB_USER="$$($(call ENV_GET,IMMICH_DB_USER))"; IMMICH_DB_USER="$${IMMICH_DB_USER:-postgres}"; \
	IMMICH_DB="$$($(call ENV_GET,IMMICH_DB_NAME))"; IMMICH_DB="$${IMMICH_DB:-immich}"; \
	WORKERS="$$($(COMPOSE) exec -T immich-server sh -c 'printf "%s" "$${IMMICH_WORKERS_INCLUDE:-all}"')"; \
	echo "immich-workers: $$WORKERS"; \
	$(COMPOSE) exec -T immich-server curl -fsS http://127.0.0.1:2283/api/server/version && echo ""; \
	$(COMPOSE) exec -T immich-server immich-healthcheck && echo "immich-server: OK"; \
	if $(COMPOSE) ps --status running --services | grep -qx 'immich-machine-learning'; then \
	  $(COMPOSE) exec -T immich-machine-learning python3 healthcheck.py && echo "immich-machine-learning: OK"; \
	else \
	  echo "immich-machine-learning: STOPPED (bulk mode)"; \
	fi; \
	$(COMPOSE) exec -T immich-postgres pg_isready --dbname="$$IMMICH_DB" --username="$$IMMICH_DB_USER"; \
	$(COMPOSE) exec -T immich-postgres psql -U "$$IMMICH_DB_USER" -d "$$IMMICH_DB" -c \
	  "SELECT current_database() AS database, pg_size_pretty(pg_database_size(current_database())) AS size;"

immich-logs: ## Show recent Immich server, ML and PostgreSQL logs
	@$(COMPOSE) logs --tail=100 immich-server immich-machine-learning immich-postgres

immich-users: ## List registered Immich users
	@$(COMPOSE) exec -T immich-server immich-admin list-users

immich-reset-pass: ## Reset the Immich admin password interactively
	@$(COMPOSE) exec -it immich-server immich-admin reset-admin-password

immich-bulk-on: ## Minimal API-only mode for large bulk uploads (stops ML and microservices)
	@$(COMPOSE) stop immich-machine-learning
	@IMMICH_WORKERS_INCLUDE=api $(COMPOSE) up -d immich-postgres valkey immich-server
	@echo "Immich BULK UPLOAD mode ENABLED (api worker only, ML stopped)."
	@echo "Upload with: immich upload --recursive --concurrency 2 <path>"
	@echo "When finished, run 'make immich-bulk-off' to restore full processing."

immich-bulk-off: ## Restore full Immich mode (api + microservices + machine-learning)
	@IMMICH_WORKERS_INCLUDE= $(COMPOSE) up -d immich-postgres valkey immich-machine-learning immich-server
	@echo "Immich FULL mode RESTORED (api + microservices + machine-learning)."

immich-test: ## Run live health, isolation and HTTPS security tests for Immich
	@test -f .env || { echo "ERROR: .env missing. Run 'make init'."; exit 1; }
	@DOM="$$($(call ENV_GET,BASE_DOMAIN))"; \
	SUB="$$($(call ENV_GET,IMMICH_SUBDOMAIN))"; SUB="$${SUB:-photos}"; \
	IMMICH_DB_USER="$$($(call ENV_GET,IMMICH_DB_USER))"; IMMICH_DB_USER="$${IMMICH_DB_USER:-postgres}"; \
	IMMICH_DB="$$($(call ENV_GET,IMMICH_DB_NAME))"; IMMICH_DB="$${IMMICH_DB:-immich}"; \
	URL="https://$${SUB}.$${DOM}"; \
	echo "=== 1. Container Health Probes ==="; \
	$(COMPOSE) exec -T immich-server immich-healthcheck && echo "PASS: immich-server health"; \
	$(COMPOSE) exec -T immich-machine-learning python3 healthcheck.py && echo "PASS: immich-machine-learning health"; \
	$(COMPOSE) exec -T immich-postgres pg_isready --dbname="$$IMMICH_DB" --username="$$IMMICH_DB_USER" && echo "PASS: immich-postgres health"; \
	echo "=== 2. Network Isolation ==="; \
	$(COMPOSE) exec -T immich-postgres awk '$$2=="00000000" {exit 1}' /proc/net/route && echo "PASS: immich-postgres has no external default route"; \
	printf '%s\n' \
	  'import socket, sys' \
	  'for h, p in [("immich-postgres", 5432), ("valkey", 6379)]:' \
	  '  try:' \
	  '    s = socket.create_connection((h, p), timeout=2); s.close(); sys.exit(1)' \
	  '  except OSError:' \
	  '    pass' \
	  | $(COMPOSE) exec -T immich-machine-learning python3 - && echo "PASS: immich-machine-learning isolated from DB and Valkey"; \
	echo "=== 3. HTTPS, Security Headers & API Ping ($${URL}) ==="; \
	HDRS="$$(curl -fsSI --max-time 10 "$${URL}/")"; \
	grep -iq '^strict-transport-security:' <<<"$$HDRS" && echo "PASS: HSTS header present" || { echo "FAIL: missing HSTS"; exit 1; }; \
	grep -iq '^x-content-type-options:.*nosniff' <<<"$$HDRS" && echo "PASS: X-Content-Type-Options nosniff" || { echo "FAIL: missing nosniff"; exit 1; }; \
	grep -iq '^x-frame-options:.*SAMEORIGIN' <<<"$$HDRS" && echo "PASS: X-Frame-Options SAMEORIGIN" || { echo "FAIL: missing X-Frame-Options"; exit 1; }; \
	PING="$$(curl -fsS --max-time 10 "$${URL}/api/server/ping")"; \
	grep -q '"pong"' <<<"$$PING" && echo "PASS: /api/server/ping responded pong" || { echo "FAIL: unexpected ping response $$PING"; exit 1; }; \
	echo "All Immich checks passed."

### Security & Audit

vault-unlock: ## Temporarily enable Vaultwarden signups to register your account
	@grep -q '^VAULT_SIGNUPS_ALLOWED=' .env || { echo "ERROR: VAULT_SIGNUPS_ALLOWED missing in .env"; exit 1; }
	@sed -i 's/^VAULT_SIGNUPS_ALLOWED=.*/VAULT_SIGNUPS_ALLOWED=true/' .env && chmod 600 .env
	@$(COMPOSE) up -d --no-deps vault
	@echo "Vaultwarden signups ENABLED. Register your account, enable 2FA, then run 'make vault-lock'."

vault-lock: ## Disable Vaultwarden signups for normal operation
	@grep -q '^VAULT_SIGNUPS_ALLOWED=' .env || { echo "ERROR: VAULT_SIGNUPS_ALLOWED missing in .env"; exit 1; }
	@sed -i 's/^VAULT_SIGNUPS_ALLOWED=.*/VAULT_SIGNUPS_ALLOWED=false/' .env && chmod 600 .env
	@$(COMPOSE) up -d --no-deps vault
	@echo "Vaultwarden signups DISABLED."

audit: ## Quick security and health audit of the VPS deployment
	@echo "=== File Permissions ===" && stat -c '%a %n' .env stacks/mailserver/mailserver.env data/traefik/acme/acme.json 2>/dev/null || true
	@echo "=== Vaultwarden Signups ===" && grep '^VAULT_SIGNUPS_ALLOWED=' .env || true
	@echo "=== Listening Host Ports ===" && ss -tlnp 2>/dev/null | head -n 30 || true
	@echo "=== Container Health ===" && $(MAKE) --no-print-directory health
	@echo "=== Disk Usage ===" && df -h /
