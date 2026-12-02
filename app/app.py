"""Minimal agent-memory backend on Lakebase.

Runs a self-check as the app's service principal at STARTUP (writes are rolled back):
  - what the platform granted the app SP (Q3: CONNECT + CREATE on the database)
  - INSERT into an IDENTITY table and a BIGSERIAL table owned by the migration identity
    (Q2: proves the table, sequence and schema grants from grants/app_grants.sql)
The CI smoke test looks for "SELF-CHECK PASS" in the app logs. GET /health is read-only.
"""
import json
import os
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import psycopg
from databricks.sdk import WorkspaceClient

w = WorkspaceClient()
PGUSER = os.getenv("PGUSER") or w.current_user.me().user_name


def connect() -> psycopg.Connection:
    # The app SP's OAuth token is the Postgres password. The SDK caches and refreshes it.
    return psycopg.connect(
        host=os.environ["PGHOST"],
        port=os.getenv("PGPORT", "5432"),
        dbname=os.environ["PGDATABASE"],
        user=PGUSER,
        password=w.config.oauth_token().access_token,
        sslmode=os.getenv("PGSSLMODE", "require"),
        connect_timeout=30,
    )


def self_check() -> dict:
    result = {"pg_user": PGUSER, "checks": {}}
    checks = result["checks"]
    try:
        with connect() as conn, conn.cursor() as cur:
            cur.execute(
                "SELECT current_user,"
                " has_database_privilege(current_user, current_database(), 'CONNECT'),"
                " has_database_privilege(current_user, current_database(), 'CREATE')"
            )
            user, can_connect, can_create = cur.fetchone()
            checks["current_user"] = user
            checks["db_connect"] = can_connect
            checks["db_create"] = can_create

            thread_id = f"selfcheck-{uuid.uuid4()}"
            cur.execute(
                "INSERT INTO agent_memory.conversations (thread_id) VALUES (%s) RETURNING id",
                (thread_id,),
            )
            conv_id = cur.fetchone()[0]
            checks["insert_identity_table"] = True

            cur.execute(
                "INSERT INTO agent_memory.messages (conversation_id, role, content)"
                " VALUES (%s, %s, %s) RETURNING id",
                (conv_id, "user", "hello from the self-check"),
            )
            cur.fetchone()
            checks["insert_serial_table"] = True

            cur.execute("SELECT count(*) FROM agent_memory.messages WHERE conversation_id = %s", (conv_id,))
            checks["read_back"] = cur.fetchone()[0] == 1
            conn.rollback()  # leave no self-check rows behind
    except Exception as exc:  # report the failure instead of crashing the app
        checks["error"] = f"{type(exc).__name__}: {exc}".strip()

    expected = ["db_connect", "db_create", "insert_identity_table", "insert_serial_table", "read_back"]
    result["status"] = "PASS" if all(checks.get(k) is True for k in expected) else "FAIL"
    return result


STARTUP_RESULT: dict = {}


def health() -> dict:
    """Read-only liveness check plus the startup self-check result."""
    try:
        with connect() as conn, conn.cursor() as cur:
            cur.execute("SELECT count(*) FROM agent_memory.conversations")
            db = {"ok": True, "conversations": cur.fetchone()[0]}
    except Exception as exc:
        db = {"ok": False, "error": f"{type(exc).__name__}: {exc}".strip()}
    status = "PASS" if db["ok"] and STARTUP_RESULT.get("status") == "PASS" else "FAIL"
    return {"status": status, "db": db, "startup_self_check": STARTUP_RESULT}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.rstrip("/") in ("", "/health"):
            body = health()
            code = 200 if body["status"] == "PASS" else 500
        else:
            body, code = {"error": "not found"}, 404
        payload = json.dumps(body, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    STARTUP_RESULT.update(self_check())
    print(f"SELF-CHECK {STARTUP_RESULT['status']} {json.dumps(STARTUP_RESULT, default=str)}", flush=True)
    port = int(os.getenv("DATABRICKS_APP_PORT", "8000"))
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
