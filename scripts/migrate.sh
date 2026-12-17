#!/bin/sh
# The official Postgres entrypoint only runs init scripts on an empty volume.
# Re-apply additive, repeatable upgrades on existing volumes before updating Go.
set -eu
cd "$(dirname "$0")/.."
for file in services/core/migrations/[0-9][0-9][0-9]_*.sql; do
    case "$file" in */001_initial.sql) continue ;; esac
    docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U shelfflow -d shelfflow < "$file"
done
