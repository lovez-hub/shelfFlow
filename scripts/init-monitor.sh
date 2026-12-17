#!/bin/sh
# Keep the optional dashboard credentials separate from existing store accounts.
set -eu
umask 077
file=${SHELFFLOW_MONITOR_ENV:-.local/monitoring.env}
if [ -f "$file" ]; then
    grep -Eq '^GF_SECURITY_ADMIN_PASSWORD=.+$' "$file" || {
        echo "Set GF_SECURITY_ADMIN_PASSWORD in the local monitoring environment" >&2
        exit 1
    }
    exit 0
fi
mkdir -p "$(dirname "$file")"
set -C
password=$(openssl rand -hex 18)
key=$(openssl rand -hex 32)
printf 'GF_SECURITY_ADMIN_PASSWORD=%s\nGF_SECURITY_SECRET_KEY=%s\n' "$password" "$key" > "$file"
echo "Created local Grafana credentials in $file"
