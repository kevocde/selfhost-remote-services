#!/bin/sh
(
set -eu

create_isolated_db() {
  db_name="$1"
  db_user="$2"
  db_pass="$3"

  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
    -v db_name="$db_name" \
    -v db_user="$db_user" \
    -v db_pass="$db_pass" <<-'EOSQL'
      SELECT format('CREATE ROLE %I LOGIN PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE', :'db_user', :'db_pass')
      WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'db_user')\gexec

      SELECT format('CREATE DATABASE %I OWNER %I', :'db_name', :'db_user')
      WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'db_name')\gexec

      SELECT format('REVOKE ALL ON DATABASE %I FROM PUBLIC', :'db_name')\gexec
      SELECT format('GRANT CONNECT, TEMP, CREATE ON DATABASE %I TO %I', :'db_name', :'db_user')\gexec
EOSQL
}

create_isolated_db "$N8N_DB" "$N8N_DB_USER" "$N8N_DB_PASS"
create_isolated_db "$EVOLUTION_DB" "$EVOLUTION_DB_USER" "$EVOLUTION_DB_PASS"
create_isolated_db "$DOCMOST_DB" "$DOCMOST_DB_USER" "$DOCMOST_DB_PASS"
)
