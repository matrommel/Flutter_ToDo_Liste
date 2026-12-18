#!/usr/bin/env bash
# Lokale RLS-Tests ohne Supabase-CLI (benötigt Postgres + pgTAP).
set -euo pipefail
cd "$(dirname "$0")/.."
DB=${DB:-matzo_test}
dropdb --if-exists "$DB"; createdb "$DB"
cat local/local_harness.sql migrations/*.sql | psql -q -v ON_ERROR_STOP=1 "$DB"
pg_prove -d "$DB" tests/rls_test.sql
