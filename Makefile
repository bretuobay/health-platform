# Nkwa Health dev tasks. Reads DATABASE_URL / DATABASE_LISTEN_URL from .env (gitignored).
SHELL := /bin/bash
export PATH := $(HOME)/sdk/go/bin:$(HOME)/sdk/flutter/bin:$(HOME)/sdk/shim:$(PATH)
ENV := set -a; [ -f .env ] && . ./.env; set +a;

.PHONY: help db-migrate db-seed db-reset-check api web web-demo icons icons-check test

help: ## List tasks
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-14s %s\n", $$1, $$2}'

db-migrate: ## Apply pending migrations to dev and test branches (safe to re-run)
	@$(ENV) db/migrate.sh "$$DATABASE_LISTEN_URL" && { [ -z "$$TEST_DATABASE_URL" ] || db/migrate.sh "$$TEST_DATABASE_URL"; } && echo "migrations up to date"

db-seed: ## Load dev tenants, facilities and staff
	@$(ENV) psql "$$DATABASE_LISTEN_URL" -v ON_ERROR_STOP=1 -q -f db/seed.sql -f db/seed_reference.sql -f db/seed_phase2.sql -f db/seed_phase3.sql -f db/seed_phase4.sql && echo "seeded"

api: ## Run the Go API on :8081 (AUTH_MODE=dev)
	@$(ENV) cd apps/api && go run ./cmd/api

web: ## Run the clinic app on :8080 against the local API (sign in as any seeded user)
	cd apps/clinic && flutter run -d web-server --web-port 8080 --web-hostname 0.0.0.0 \
	  --dart-define=API_URL=http://localhost:8081/

web-demo: ## Run the clinic app on :8080 with in-memory demo data
	cd apps/clinic && flutter run -d web-server --web-port 8080 --web-hostname 0.0.0.0

patient: ## Run the patient app on :8082 against the local API (PHONE=0244123456)
	cd apps/patient && flutter run -d web-server --web-port 8082 --web-hostname 0.0.0.0 \
	  --dart-define=API_URL=http://localhost:8081/

patient-demo: ## Run the patient app on :8082 with demo data
	cd apps/patient && flutter run -d web-server --web-port 8082 --web-hostname 0.0.0.0

icons: ## Regenerate both apps' Baobab-style favicons and install icons
	cd packages/nkwa_ui && flutter test tool/generate_web_icons.dart

icons-check: ## Verify committed icons match their source definition
	cd packages/nkwa_ui && NKWA_ICONS_CHECK=1 flutter test tool/generate_web_icons.dart

test: ## All tests + analysis (DB tests use TEST_DATABASE_URL from .env)
	@$(ENV) cd apps/api && go vet ./... && go test ./...
	flutter analyze
	cd packages/nkwa_core && dart test
	cd packages/nkwa_ui && flutter test
	cd apps/clinic && flutter test
	cd apps/patient && flutter test
