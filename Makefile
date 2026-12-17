.PHONY: init up migrate down monitor monitor-test test e2e upgrade-test journey journey-ios benchmark stats
LINT_VERSION := v2.16.0
init:
	@sh scripts/init-env.sh
migrate: init
	docker compose up --build --wait -d postgres
	@sh scripts/migrate.sh
up: migrate
	docker compose up --build --wait -d
monitor: up
	@sh scripts/init-monitor.sh
	docker compose --profile monitoring up -d --wait prometheus grafana
monitor-test:
	python3 tests/monitoring/check.py
down:
	@if [ -f "$${SHELFFLOW_MONITOR_ENV:-.local/monitoring.env}" ]; then \
		docker compose --profile monitoring down; else docker compose down; fi
test:
	cd services/core && go test -race ./... && go vet ./... && go build ./...
	cd services/core && go run github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(LINT_VERSION) run ./...
	cd services/authoring && uv run --locked ruff check && uv run --locked ruff format --check && uv run --locked pytest
	cd apps/admin && npm ci && npm run lint && npm test && npm run build
	cd apps/mobile && flutter pub get --enforce-lockfile && flutter analyze && flutter test
e2e:
	sh tests/e2e/run.sh
upgrade-test:
	sh tests/e2e/run.sh --upgrade
journey:
	sh tests/e2e/run.sh --clients
journey-ios:
	@test -n "$(SIMULATOR_ID)" || { echo "Set SIMULATOR_ID to a running iOS simulator"; exit 1; }
	sh tests/e2e/run.sh --ios
benchmark:
	sh tests/performance/run.sh
stats:
	@python3 scripts/api_stats.py
