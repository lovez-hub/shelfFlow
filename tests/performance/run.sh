#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export COMPOSE_PROJECT_NAME="shelfflow-perf-$(openssl rand -hex 6)"
export API_PORT=0
export POSTGRES_PASSWORD="$(openssl rand -hex 24)"
export DEMO_PASSWORD="$(openssl rand -hex 10)"
export SERVICE_TOKEN="$(openssl rand -hex 32)"
trap 'docker compose down --volumes' EXIT
docker compose up -d --build --wait core
export API_ADDR="$(docker compose port core 8080)"
python3 -u tests/performance/journal.py
