#!/usr/bin/env bash
# Cria (ou atualiza) o schema no banco novo. Idempotente.
source "$(dirname "$0")/_comum.sh"; exigir DESTINO_URL
psql "$DESTINO_URL" -X -q -v ON_ERROR_STOP=1 -f "$BASE/schema.sql"
echo "schema aplicado: $(psql_d -c "select count(*) from pg_tables where schemaname='public'") tabelas"
