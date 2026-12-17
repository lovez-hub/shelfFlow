#!/bin/sh
set -eu
if [ -e .env ]; then
  echo 'Keeping existing .env'
  exit 0
fi
umask 077
set -C
db=$(openssl rand -hex 24)
service=$(openssl rand -hex 32)
password=$(openssl rand -hex 10)
printf 'POSTGRES_PASSWORD=%s\nSERVICE_TOKEN=%s\nDEMO_PASSWORD=%s\n' "$db" "$service" "$password" > .env
echo 'Created local .env. Use DEMO_PASSWORD for the demo accounts.'
