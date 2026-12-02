#!/usr/bin/env bash
# Smoke test: wait for the app to run, then check its startup self-check, which runs AS THE APP SP
# (not the deployer, which owns the tables and would pass trivially).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_resolve.sh "${1:-dev}"

state=""
for _ in $(seq 1 30); do
  state="$(databricks apps get "$APP_NAME" -o json | python3 -c 'import json,sys; print(json.load(sys.stdin).get("app_status",{}).get("state",""))')"
  [[ "$state" == "RUNNING" ]] && break
  sleep 10
done
[[ "$state" == "RUNNING" ]] || { echo "App ${APP_NAME} not RUNNING (state=${state})"; exit 1; }

# `apps logs` keeps streaming even without --follow, so bound it with --timeout.
# --tail-lines 0 returns ALL history, so judge only the LATEST self-check line (this deployment).
logs="$(databricks apps logs "$APP_NAME" --tail-lines 0 --search "SELF-CHECK" --follow --timeout 45s 2>&1 || true)"
latest="$(grep "SELF-CHECK" <<<"$logs" | tail -1 || true)"
[[ -n "$latest" ]] || { echo "Smoke test FAILED: no SELF-CHECK line in app logs"; exit 1; }
echo "$latest"
[[ "$latest" == *"SELF-CHECK PASS"* ]] || { echo "Smoke test FAILED"; exit 1; }
echo "Smoke test passed."
