#!/bin/sh
# A private Compose project is essential. The test stops services and injects
# a database constraint to exercise transaction rollback.
set -eu
cd "$(dirname "$0")/../.."
export COMPOSE_PROJECT_NAME="shelfflow-e2e-$(openssl rand -hex 6)"
export API_PORT=0 ADMIN_PORT=0
export POSTGRES_PASSWORD="$(openssl rand -hex 24)"
export DEMO_PASSWORD="$(openssl rand -hex 10)"
export SERVICE_TOKEN="$(openssl rand -hex 32)"
trap 'docker compose down --volumes' EXIT
if [ "${1:-}" = --upgrade ]; then
    # Initialize the volume with only the original schema. The subsequent
    # Compose build must reuse the volume, just as on an existing installation.
    docker compose -f compose.yaml -f - up -d --no-build --wait postgres <<'YAML'
services:
  postgres:
    image: postgres:17-alpine
YAML
    docker compose exec -T postgres psql -Xq -v ON_ERROR_STOP=1 -U shelfflow -d shelfflow < services/core/migrations/001_initial.sql
    docker compose up -d --build --wait core
    export API_BASE_URL="http://$(docker compose port core 8080)/api/v1"
    python3 tests/e2e/upgrade.py
    exit 0
fi
if [ "${1:-}" = --clients ] || [ "${1:-}" = --ios ]; then
    (cd apps/mobile && flutter pub get --enforce-lockfile && flutter gen-l10n)
    docker compose up -d --wait --build
else
    docker compose up -d --wait --build core authoring
fi
export API_BASE_URL="http://$(docker compose port core 8080)/api/v1"
uv run --script tests/e2e/acceptance.py
if [ "${1:-}" = --clients ] || [ "${1:-}" = --ios ]; then
    export ADMIN_URL="http://$(docker compose port admin 80)"
    export SHELFFLOW_EMPLOYEE_LOGIN=employee
    export SHELFFLOW_EMPLOYEE_PASSWORD="$DEMO_PASSWORD"
    node tests/e2e/manager.mjs first
    if [ "$1" = --ios ]; then
        node tests/e2e/ios.mjs
    else
        (cd apps/mobile && flutter test --no-pub --concurrency=1 --reporter expanded test_live)
    fi
    node tests/e2e/manager.mjs verify-offline
fi
