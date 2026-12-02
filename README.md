# Lakebase + Databricks Apps with Declarative Automation Bundles (CI/CD reference)

A working reference for deploying **Lakebase (Autoscaling)** with a **Databricks App** through
**Declarative Automation Bundles** (DABs, formerly Databricks Asset Bundles), including the Postgres-side
steps (schema migration, grants, roles) and the permissions a CI/CD service principal needs.

## Disclaimer

This accelerator is provided as-is as community content and is not an officially supported Databricks product.

> [!IMPORTANT]
> **This is an illustrative example, not a production-ready solution.** It was tested end to end only on
> a `dev` target in a sandbox workspace (see [TESTING.md](TESTING.md)). Before deploying to PROD, test
> it yourself in your own environment: validate it against your workspace, security and network policies,
> naming, sizing, HA and backup requirements, identities and permissions, and your CI/CD setup.

> Lakebase support in bundles is **Beta**. Tested with Databricks CLI **v1.21.0**, Lakebase Postgres 17, AWS.

It answers four common questions:

| # | Question | Where |
|---|----------|-------|
| 1 | Can Lakebase be deployed as part of a bundle? | `databricks.yml`, `resources/lakebase.yml` |
| 2 | How do we automate tables and permissions inside Postgres? | `migrations/`, `grants/app_grants.sql`, `scripts/migrate.sh` |
| 3 | Can we automate Postgres roles for the app's service principal? | `resources/app.yml`, `roles/create_sp_role.sql` |
| 4 | What permissions does the deploying service principal need? | `databricks.yml` (prod target), [Admin checklist](#4-permissions-for-the-deploying-service-principal) |

## Layout

```
databricks.yml               bundle, variables, dev/prod targets (prod: protected branch, HA, CAN_MANAGE)
resources/lakebase.yml       project, production branch + primary endpoint (adopted), owner role, database
resources/app.yml            Databricks App with Lakebase as a resource
app/                         minimal app; startup self-check runs AS THE APP SP
migrations/V001__*.sql       schema DDL (run by the CI identity, which owns the objects)
grants/app_grants.sql        table + sequence + default-privilege grants for the app SP
roles/create_sp_role.sql     idempotent OAuth role creation for non-App service principals
scripts/migrate.sh           post-deploy: DB credential -> migrations -> grants
scripts/smoke_test.sh        waits for the app, checks its self-check result
.github/workflows/deploy.yml validate --strict -> deploy -> migrate -> bundle run -> smoke test
```

## Run it

```bash
databricks bundle validate -t dev --strict
databricks bundle deploy   -t dev          # project, branch, endpoint, roles, database, app
./scripts/migrate.sh dev                   # schema + grants, as the deploying identity
databricks bundle run agent_app -t dev     # deploy does not restart the app
./scripts/smoke_test.sh dev                # passes only if the app SP can read/write
databricks bundle destroy -t dev           # clean up (Lakebase computes cost money while running)
```

Prereqs: Databricks CLI >= 1.4.0 (roles/databases), `psql`, `python3`.

`scripts/migrate.sh` is an illustrative runner: it re-applies every file in `migrations/`, so each
file must be idempotent (`IF NOT EXISTS`). For real projects use a migration tool with version
tracking (Flyway, Alembic, Liquibase, sqitch).

CI (`.github/workflows/deploy.yml`): manual runs only (Actions → deploy → Run workflow, choose `dev` or `prod`); add a `push` trigger once it's configured. It needs GitHub variables `DATABRICKS_HOST` and `DATABRICKS_CLIENT_ID` (the deploying service principal's application ID). Gate it with
required reviewers on the GitHub `prod` environment. Because the job uses GitHub environments, create
the service principal's OIDC federation policy with entity type **Environment** (one per environment).

---

## 1. Lakebase in a bundle

Yes. Projects, branches, endpoints (autoscaling limits, HA with readable secondaries), Postgres roles,
databases, project permissions, UC catalogs and synced tables are all bundle resources.

**Gotcha:** creating a project auto-creates the `production` branch and its `primary` read-write endpoint.
To manage them from the bundle, adopt them with `replace_existing: true`. Without it, deploy fails with
`400 read_write endpoint already exists`.

Docs: [Manage Lakebase with Declarative Automation Bundles](https://docs.databricks.com/aws/en/oltp/projects/manage-with-bundles) ·
[Typical Lakebase project setup](https://docs.databricks.com/aws/en/oltp/projects/dabs-typical-project) ·
[Bundle resources](https://docs.databricks.com/aws/en/dev-tools/bundles/resources)

## 2. Tables and permissions inside Postgres

Objects inside the database are plain Postgres DDL, applied after `bundle deploy` (`scripts/migrate.sh`).
Rules this repo follows, each confirmed against Lakebase:

- **Run grants as the identity that ran the migrations.** `ALTER DEFAULT PRIVILEGES` without `FOR ROLE`
  only covers objects created by the role that runs it.
- **Grant sequences, not just tables.** INSERTs into `SERIAL`/`BIGSERIAL` tables fail with
  `permission denied for sequence` otherwise. `GENERATED ... AS IDENTITY` columns don't need it.
- **Grant after migrating.** `ON ALL TABLES` / `ON ALL SEQUENCES` only cover existing objects.
- New databases already grant `CONNECT` and `USAGE` on `public` to `PUBLIC`. Custom schemas
  (like `agent_memory`) need an explicit `GRANT USAGE`.
- Lakebase-specific: every new table is auto-granted to `databricks_superuser` *with grant option*
  (sequences are not). So a superuser-member identity can grant on another role's tables, but not on its sequences.

Docs: [Manage database permissions](https://docs.databricks.com/aws/en/oltp/projects/manage-roles-permissions)

## 3. Postgres roles for service principals

- **Databricks App (this repo):** adding Lakebase as an app resource creates a Postgres role named after
  the app SP's client ID and grants **CONNECT + CREATE on the database**. It does not grant access to tables
  created by other roles; `grants/app_grants.sql` does that.
- **Bundle:** `postgres_roles` with `identity_type: SERVICE_PRINCIPAL` and `postgres_role: <application-id>`.
- **SQL:** `roles/create_sp_role.sql` (`databricks_auth` extension). Pass the application ID (display names
  fail). The raw function errors if the role exists, so the script guards it.

Docs: [Databricks Apps + Lakebase](https://docs.databricks.com/aws/en/dev-tools/databricks-apps/lakebase) ·
[Create Postgres roles](https://docs.databricks.com/aws/en/oltp/projects/postgres-roles) ·
[Connect an external app](https://docs.databricks.com/aws/en/oltp/projects/external-apps-connect)

## 4. Permissions for the deploying service principal

Admin checklist:

1. **CAN MANAGE on the Lakebase project.** Required to add Lakebase as an app resource. A service principal
   that *creates* the project gets it automatically (all users have CAN CREATE by default). For an existing
   project, grant it (the `prod` target does this; only `CAN_USE`/`CAN_MANAGE` are grantable).
2. **Ability to create/manage the app** (CAN MANAGE on the app).
3. **A Postgres role for the deploying SP**, so `scripts/migrate.sh` can connect. The project creator gets one
   automatically; otherwise declare it with `postgres_roles`. Project ACLs alone don't grant database access.
4. **"Workspace access" entitlement** on the SP, needed to generate database credentials.
5. Only if used: `CREATE CATALOG` on the metastore (UC catalog for the database) and UC privileges on source
   tables (synced tables).
6. CI auth: GitHub OIDC [workload identity federation](https://docs.databricks.com/aws/en/dev-tools/auth/provider-github).
   Creating the federation policy requires an **account admin**.
7. **Network access from the CI runner.** If the workspace uses [IP access lists](https://docs.databricks.com/aws/en/security/network/front-end/ip-access-list),
   GitHub-hosted runners are blocked (`403 Source IP address ... is blocked by Databricks IP ACL`). Use a
   self-hosted runner inside an allowed network, or allow the runner egress IPs.

Docs: [CI/CD on Databricks](https://docs.databricks.com/aws/en/dev-tools/ci-cd/flows) ·
[Databricks Apps CI/CD](https://docs.databricks.com/aws/en/dev-tools/databricks-apps/cicd-github-actions)

## Test status

See [TESTING.md](TESTING.md).
