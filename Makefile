SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

-include .env
export

COMPOSE := docker compose
PROJECT_NAME := $(shell basename "$(CURDIR)" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_-')

.PHONY: help init init-force validate gen-secret \
        up up-svc down restart restart-svc pull update ps health logs logs-svc stats prune

help: ## Show available targets grouped by category
	@awk 'BEGIN {FS = ":.*## "} \
	  /^### / {printf "\n\033[1m%s\033[0m\n", substr($$0, 5)} \
	  /^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

### Bootstrap & Validation

init: ## Generate .env with strong random secrets, mailserver.env, backup-auth and data dirs
	@mkdir -p data/mailserver/config data/n8n/files backups
	@chmod 755 backups
	@if [ ! -f .env ]; then \
	  awk 'BEGIN{srand()} { \
	    line=$$0; \
	    if (line ~ /^GARAGE_RPC_SECRET=CHANGE_ME$$/) { \
	      "openssl rand -hex 32" | getline s; close("openssl rand -hex 32"); \
	      sub(/CHANGE_ME/, s, line); \
	    } else if (line ~ /=CHANGE_ME$$/) { \
	      "openssl rand -hex 24" | getline s; close("openssl rand -hex 24"); \
	      sub(/CHANGE_ME/, s, line); \
	    } \
	    print line; \
	  }' .env-example > .env; \
	  chmod 600 .env; \
	  echo "Created .env with random secrets (chmod 600). Edit BASE_DOMAIN, SSL_EMAIL, TIMEZONE and SMTP_PASS."; \
	else \
	  echo ".env already exists (use 'make init-force' to regenerate)."; \
	fi
	@if [ ! -f stacks/mailserver/mailserver.env ]; then \
	  cp stacks/mailserver/mailserver.env-example stacks/mailserver/mailserver.env; \
	  chmod 600 stacks/mailserver/mailserver.env; \
	  echo "Created stacks/mailserver/mailserver.env. Set SSL_DOMAIN and POSTMASTER_ADDRESS."; \
	fi
	@if [ ! -f stacks/traefik/dynamic/backup-auth.yml ]; then \
	  set -a && source .env && set +a; \
	  if command -v htpasswd >/dev/null 2>&1; then \
	    ENTRY="$$(htpasswd -nbB "$$BACKUP_HTTP_USER" "$$BACKUP_HTTP_PASS")"; \
	  else \
	    HASH="$$(openssl passwd -apr1 "$$BACKUP_HTTP_PASS")"; \
	    ENTRY="$${BACKUP_HTTP_USER}:$${HASH}"; \
	  fi; \
	  printf 'http:\n  middlewares:\n    backup-auth:\n      basicAuth:\n        users:\n          - "%s"\n' "$$ENTRY" > stacks/traefik/dynamic/backup-auth.yml; \
	  chmod 600 stacks/traefik/dynamic/backup-auth.yml; \
	  echo "Created stacks/traefik/dynamic/backup-auth.yml (chmod 600)."; \
	fi

init-force: ## Regenerate .env and backup-auth.yml after confirmation
	@read -r -p "Overwrite .env and backup-auth.yml with new secrets? [y/N] " ans; \
	[ "$$ans" = "y" ] || [ "$$ans" = "Y" ] || exit 1; \
	rm -f .env stacks/traefik/dynamic/backup-auth.yml
	@$(MAKE) init

validate: ## Validate Compose config, Garage TOML, init-db.sh, permissions and placeholders
	@test -f .env || { echo "ERROR: .env missing. Run 'make init'."; exit 1; }
	@test -f stacks/mailserver/mailserver.env || { echo "ERROR: stacks/mailserver/mailserver.env missing."; exit 1; }
	@test -f stacks/traefik/dynamic/backup-auth.yml || { echo "ERROR: stacks/traefik/dynamic/backup-auth.yml missing."; exit 1; }
	@PERM="$$(stat -c '%a' .env)"; [ "$$PERM" = "600" ] || { echo "ERROR: .env mode is $$PERM (expected 600)."; exit 1; }
	@! grep -Eq 'CHANGE_ME|FILL_ME|example\.com' .env || { echo "ERROR: Unresolved placeholders in .env."; exit 1; }
	@! grep -Eq 'example\.com' stacks/mailserver/mailserver.env || { echo "ERROR: Replace example.com in stacks/mailserver/mailserver.env."; exit 1; }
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
	@$(COMPOSE) up -d --no-deps $(SVC)

down: ## Stop all containers while preserving volumes
	@$(COMPOSE) down

restart: ## Restart all services
	@$(COMPOSE) restart

restart-svc: ## Restart a single service (SVC=name)
	@test -n "$(SVC)" || { echo "Usage: make restart-svc SVC=<service>"; exit 1; }
	@$(COMPOSE) restart $(SVC)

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
	@docker ps --filter "label=com.docker.compose.project=$(PROJECT_NAME)" \
	  --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"

logs: ## Follow logs for all services
	@$(COMPOSE) logs -f --tail=100

logs-svc: ## Follow logs for a single service (SVC=name)
	@test -n "$(SVC)" || { echo "Usage: make logs-svc SVC=<service>"; exit 1; }
	@$(COMPOSE) logs -f --tail=100 $(SVC)

stats: ## Show CPU, memory and network usage snapshot
	@docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}"

prune: ## Remove unused images and build cache (preserves all volumes)
	@docker image prune -f
	@docker builder prune -f
