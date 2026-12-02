-- Q3 (SQL path): create an OAuth Postgres role for a service principal that is NOT a Databricks App
-- (external app, job, CI identity). Apps get their role automatically from the resource binding.
-- Run from an OAuth session (not a native password session) as a role with CREATE and
-- CREATE ROLE on the database. Pass the APPLICATION ID; display names fail with
-- "[Databricks Auth] Identity not found".
-- databricks_create_role() errors if the role exists, so this guards it to be idempotent.
-- Usage: psql ... -v sp=<sp-application-id> -f roles/create_sp_role.sql
\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS databricks_auth;   -- per database; not installed by default

SELECT set_config('lbcicd.sp', :'sp', false) AS sp;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_setting('lbcicd.sp')) THEN
    RAISE NOTICE 'role % already exists, skipping', current_setting('lbcicd.sp');
  ELSE
    PERFORM databricks_create_role(current_setting('lbcicd.sp'), 'SERVICE_PRINCIPAL');
    RAISE NOTICE 'role % created', current_setting('lbcicd.sp');
  END IF;
END $$;

-- Alternative without SQL: declare it in the bundle
--   postgres_roles:
--     my_sp:
--       parent: ${resources.postgres_branches.production.name}
--       role_id: my-sp
--       identity_type: SERVICE_PRINCIPAL
--       postgres_role: <sp-application-id>
