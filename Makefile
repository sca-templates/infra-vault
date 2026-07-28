SHELL := $(shell command -v bash)
.ONESHELL:
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

PROJECT_DIR := $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))
COMPOSE_FILE := vault-deploy/vault.compose.yml
COMPOSE_PROJECT_NAME := prod
VAULT_ADDR ?= https://127.0.0.1:8201
VAULT_SKIP_VERIFY ?= true
DOCKER_COMPOSE := docker compose -f "$(COMPOSE_FILE)"

export VAULT_ADDR VAULT_SKIP_VERIFY

.PHONY: help
help:
	@echo 'Vault Cluster — Makefile'
	@echo ''
	@echo '  make certs         Generate TLS certificates (openssl)'
	@echo '  make up            Start the 3-node Vault cluster'
	@echo '  make down          Stop the cluster'
	@echo '  make init          Initialize Vault + save keys encrypted with GPG'
	@echo '  make unseal        Unseal all 3 nodes'
	@echo '  make dev           certs + up + init + unseal (all-in-one)'
	@echo '  make validate      Health check the cluster'
	@echo '  make approles      Configure AppRole roles for services'
	@echo '  make add-service   Register a new service in Vault via AppRole'
	@echo '  make write-secrets Populate secrets for a service in KV'
	@echo '  make snapshot      Take a Raft snapshot'
	@echo '  make logs          Tail logs from all nodes'
	@echo '  make shell         Open a shell in vault-1'
	@echo '  make clean         down + remove data/ and logs/'
	@echo ''
	@echo 'Variables:'
	@echo '  GPG_RECIPIENT=you@example.com  (for encrypting secrets)'
	@echo '  UNSEAL_THRESHOLD=3             (default: 3 of 5)'
	@echo ''
	@echo 'Service variables (add-service / write-secrets):'
	@echo '  NAME=redis          Service name'
	@echo '  POLICIES=kv-reader  Comma-separated policy list'
	@echo '  CREATE_POLICY=1     Create a service-specific policy'
	@echo '  FORCE=1             Overwrite existing role/secrets'
	@echo '  SECRETS="k=v k=v"   Key=value pairs for write-secrets'

.PHONY: certs
certs:
	@echo '=== Generating certificates ==='
	FORCE=$(FORCE) scripts/generate-certs.sh

.PHONY: up
up:
	@echo '=== Starting Vault cluster ==='
	$(DOCKER_COMPOSE) up -d --build vault-1 vault-2 vault-3
	@echo 'Waiting for cluster to be ready ...'
	@for port in 8201 8202 8203; do
		for j in $$(seq 1 15); do
			if curl -sSk "https://127.0.0.1:$$port/v1/sys/health" > /dev/null 2>&1; then
				echo "  node on :$$port ready"
				break
			fi
			sleep 2
		done
	done
	@echo 'Cluster is up.'

.PHONY: down
down:
	@echo '=== Stopping cluster ==='
	$(DOCKER_COMPOSE) down

.PHONY: init
init:
	@echo '=== Initializing Vault ==='
	scripts/init-unseal.sh

.PHONY: unseal
unseal:
	@echo '=== Unsealing Vault ==='
	scripts/init-unseal.sh

.PHONY: dev
dev: FORCE=1
dev: certs up init unseal approles
	@echo ''
	@echo '============================================'
	@echo '  Vault cluster ready!'
	@echo '  VAULT_ADDR=$(VAULT_ADDR)'
	@echo '  Run: make validate'
	@echo '============================================'

.PHONY: validate
validate:
	scripts/validate.sh

.PHONY: approles
approles:
	@echo '=== Configuring AppRole ==='
	scripts/setup-approles.sh

.PHONY: add-service
add-service:
	@echo '=== Adding service ==='
	scripts/add-service.sh "$(NAME)" "$(POLICIES)" \
		$(if $(CREATE_POLICY),--create-policy,) \
		$(if $(FORCE),--force,)

.PHONY: write-secrets
write-secrets:
	@echo '=== Writing secrets ==='
	scripts/write-secrets.sh "$(NAME)" $(SECRETS)

.PHONY: snapshot
snapshot:
	scripts/snapshot.sh

.PHONY: logs
logs:
	$(DOCKER_COMPOSE) logs -f

.PHONY: shell
shell:
	docker exec -it prod-vault-1 /bin/sh

.PHONY: clean
clean:
	@echo '=== Cleaning up ==='
	-$(DOCKER_COMPOSE) down -v 2>/dev/null || true
	rm -rf data/ logs/
	@echo 'Done.'
