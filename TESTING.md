# Test status

Environment: Databricks CLI v1.21.0 (direct engine), AWS workspace, Lakebase Autoscaling Postgres 17.12.

## Verified live in a throwaway project (2026-12-01, since destroyed)

| Behaviour | Result |
|-----------|--------|
| Bundle creates project, branch, `postgres_roles` (incl. `identity_type: SERVICE_PRINCIPAL`), `postgres_databases` | OK |
| `postgres_endpoints` on a branch's auto-created read-write endpoint **without** `replace_existing` | `400 read_write endpoint already exists` |
| Same **with** `replace_existing: true` | OK |
| `postgres_projects.permissions` CAN_MANAGE for an SP | OK (`databricks permissions get database-projects <id>`) |
| SP role from bundle | named by application ID, `LAKEBASE_OAUTH_V1`, LOGIN, no CREATEROLE/CREATEDB |
| `PUBLIC` defaults on a new database | CONNECT on database + USAGE on `public` |
| Grant script without sequence grants | INSERT into SERIAL table: `permission denied for sequence` |
| IDENTITY column table | INSERT OK without sequence grants |
| `ALTER DEFAULT PRIVILEGES` (no `FOR ROLE`) run by a different identity than the table creator | future tables **not** covered |
| `databricks_superuser` auto-grant on new tables (with grant option) | yes; **not** on sequences |
| `databricks_create_role(app_id, 'SERVICE_PRINCIPAL')` | created; repeat call errors `already exists`; display name errors `Identity not found` |

## This repo (end-to-end on the `dev` target, 2026-12-02)

| Check | Result |
|-------|--------|
| `bundle validate -t dev --strict` | OK |
| `bundle validate -t prod --strict` | OK |
| `bundle deploy -t dev` | OK: 6 resources created (project, branch, endpoint, role, database, app), exit 0 |
| App resource binding (before any grants) | app SP role created: Postgres role name = the app SP client ID (Lakebase API role ID `dbrx-apps-<client-id>`), LOGIN, not superuser; database ACL `CONNECT` + `CREATE` only; no `CREATE` on `public` |
| `scripts/migrate.sh dev` | OK; second run also OK (idempotent) |
| `databricks bundle run agent_app -t dev` | OK: app RUNNING |
| `scripts/smoke_test.sh dev` | PASS: app SP connected, INSERT into IDENTITY + BIGSERIAL tables, SELECT back |
| `roles/create_sp_role.sql` (run twice) | 1st: role created; 2nd: `already exists, skipping`; both exit 0 |
| GitHub Actions workflow | **Not passed end to end in GitHub.** Run 1 (unconfigured): checkout, `setup-cli` 1.21.0 and `psql` install passed; stopped at auth (`missing Host`). Run 2 (temporary test branch with an OAuth M2M secret, because no account admin was available for the OIDC policy): config check and SP authentication passed, then the sandbox workspace's IP access list rejected the GitHub-hosted runner (`403 Source IP address ... is blocked by Databricks IP ACL`). Every workflow command passed when run locally from an allowed network (rows above). The OIDC handshake itself is untested. |
| `prod` target | Validated only (`--strict`); not deployed. HA endpoint group, `is_protected`, and CAN_MANAGE-for-SP from the prod target were not exercised here (CAN_MANAGE via bundle was verified in the earlier throwaway test). |
