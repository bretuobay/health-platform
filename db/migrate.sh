#!/usr/bin/env bash
# Applies db/migrations/*.up.sql in order, once each. Tracks applied files in
# schema_migrations so `make db-migrate` is safe to re-run.
set -euo pipefail
url="${1:?usage: migrate.sh <database-url>}"
psql "$url" -v ON_ERROR_STOP=1 -q -c "create table if not exists schema_migrations (file text primary key, applied_at timestamptz not null default now())"
for f in "$(dirname "$0")"/migrations/*.up.sql; do
  name=$(basename "$f")
  if [ "$(psql "$url" -Atc "select 1 from schema_migrations where file = '$name'")" = "1" ]; then continue; fi
  echo "→ $name"
  psql "$url" -v ON_ERROR_STOP=1 -q -1 -f "$f" -c "insert into schema_migrations (file) values ('$name')"
done
