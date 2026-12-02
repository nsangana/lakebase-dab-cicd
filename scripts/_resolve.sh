#!/usr/bin/env bash
# Shared helper: resolve deployed names from the bundle (no hard-coded IDs).
# Auth: standard Databricks env/config (CI: DATABRICKS_HOST + workload identity federation).
set -euo pipefail
TARGET="${1:?usage: $0 <target>}"
SUMMARY="$(databricks bundle summary -t "$TARGET" -o json)"
eval "$(python3 -c '
import json, shlex, sys
r = json.load(sys.stdin)["resources"]
vals = {
  "PROJECT_ID": r["postgres_projects"]["lakebase"]["project_id"],
  "BRANCH_ID":  r["postgres_branches"]["production"]["branch_id"],
  "ENDPOINT_ID": r["postgres_endpoints"]["primary"]["endpoint_id"],
  "PGDATABASE": r["postgres_databases"]["app_db"]["postgres_database"],
  "APP_NAME":   r["apps"]["agent_app"]["name"],
}
for k, v in vals.items():
    print(f"{k}={shlex.quote(str(v))}")
' <<<"$SUMMARY")"
ENDPOINT_PATH="projects/${PROJECT_ID}/branches/${BRANCH_ID}/endpoints/${ENDPOINT_ID}"
export PROJECT_ID BRANCH_ID ENDPOINT_ID ENDPOINT_PATH PGDATABASE APP_NAME
