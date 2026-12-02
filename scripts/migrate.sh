#!/usr/bin/env bash
# Q2: post-deploy step. Runs schema migrations, then the app grants, as the CURRENT identity
# (the CI/CD service principal). That identity owns the objects it creates, which is what makes
# the grants and ALTER DEFAULT PRIVILEGES in grants/app_grants.sql work.
# Prereq: `databricks bundle deploy -t <target>` has run (it creates the app, which creates the
# app SP's Postgres role).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_resolve.sh "${1:-dev}"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

PGHOST="$(databricks postgres get-endpoint "$ENDPOINT_PATH" -o json | json 'd["status"]["hosts"]["host"]')"
PGUSER="$(databricks current-user me -o json | json 'd["userName"]')"      # SP: its application ID
APP_SP="$(databricks apps get "$APP_NAME" -o json | json 'd["service_principal_client_id"]')"
# Short-lived (1 hour) database credential for the current identity.
PGPASSWORD="$(databricks postgres generate-database-credential "$ENDPOINT_PATH" -o json | json 'd["token"]')"
export PGHOST PGUSER PGPASSWORD PGSSLMODE=require

echo "Migrating ${PGDATABASE} on ${PGHOST} as ${PGUSER}; app SP = ${APP_SP}"
# Illustrative runner: applies idempotent files in order. Use Flyway/Alembic in real projects.
for f in migrations/*.sql; do
  echo "-- applying $f"
  psql -X -q -v ON_ERROR_STOP=1 -f "$f"
done
echo "-- applying grants/app_grants.sql"
psql -X -q -v ON_ERROR_STOP=1 -v app_sp="$APP_SP" -f grants/app_grants.sql
echo "Migrations and grants applied."
