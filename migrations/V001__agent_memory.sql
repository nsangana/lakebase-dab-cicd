-- Q2: schema migration (plain Postgres DDL). Idempotent; run by the MIGRATION identity
-- (the CI/CD service principal), which therefore OWNS these objects.
CREATE SCHEMA IF NOT EXISTS agent_memory;

-- IDENTITY column: app INSERTs need no sequence grant.
CREATE TABLE IF NOT EXISTS agent_memory.conversations (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  thread_id   text        NOT NULL UNIQUE,
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- BIGSERIAL column: app INSERTs FAIL with "permission denied for sequence" unless the
-- sequence is granted too (see grants/app_grants.sql).
CREATE TABLE IF NOT EXISTS agent_memory.messages (
  id               bigserial   PRIMARY KEY,
  conversation_id  bigint      NOT NULL REFERENCES agent_memory.conversations(id) ON DELETE CASCADE,
  role             text        NOT NULL CHECK (role IN ('user', 'assistant', 'tool', 'system')),
  content          text        NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS messages_conversation_idx
  ON agent_memory.messages (conversation_id, created_at);
