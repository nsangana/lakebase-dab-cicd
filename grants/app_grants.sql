-- Q2: object-level grants for the app's service principal.
-- Run AFTER migrations, as the SAME identity that ran them (the table owner):
--   * ON ALL TABLES / ON ALL SEQUENCES only cover objects that exist right now.
--   * ALTER DEFAULT PRIVILEGES (without FOR ROLE) only covers objects later created by the role
--     running it, so it has to be the migration identity.
-- Usage: psql ... -v app_sp=<app-sp-client-id> -f grants/app_grants.sql
\set ON_ERROR_STOP on

-- The role is created by the Databricks App resource binding (Q3); fail fast if it's missing.
SELECT set_config('lbcicd.app_sp', :'app_sp', false) AS app_sp;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_setting('lbcicd.app_sp')) THEN
    RAISE EXCEPTION 'Postgres role % not found: add Lakebase as a resource of the app first',
      current_setting('lbcicd.app_sp');
  END IF;
END $$;

GRANT USAGE ON SCHEMA agent_memory TO :"app_sp";
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES    IN SCHEMA agent_memory TO :"app_sp";
GRANT USAGE, SELECT                  ON ALL SEQUENCES IN SCHEMA agent_memory TO :"app_sp";

ALTER DEFAULT PRIVILEGES IN SCHEMA agent_memory
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES    TO :"app_sp";
ALTER DEFAULT PRIVILEGES IN SCHEMA agent_memory
  GRANT USAGE, SELECT                  ON SEQUENCES TO :"app_sp";
