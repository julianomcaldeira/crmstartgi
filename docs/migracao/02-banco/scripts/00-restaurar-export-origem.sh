#!/usr/bin/env bash
# Restaura o export oficial (Lovable: Mais → Database → Manage → Settings → Export data)
# num Postgres LOCAL de staging. Nunca aponte ORIGEM_URL para produção.
# Uso: ORIGEM_URL=postgres://postgres@localhost:5432/evolua_origem ./00-restaurar-export-origem.sh arquivo_export
source "$(dirname "$0")/_comum.sh"; exigir ORIGEM_URL
ARQ="${1:?informe o arquivo do export}"
# Papéis que o dump referencia (GRANT/OWNER). Criados vazios só para o restore não falhar.
for r in anon authenticated service_role supabase_admin supabase_auth_admin supabase_storage_admin authenticator dashboard_user; do
  psql "$ORIGEM_URL" -X -q -c "DO \$\$BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='$r') THEN CREATE ROLE $r NOLOGIN; END IF; END\$\$;"
done
case "$ARQ" in
  *.gz) gunzip -c "$ARQ" | psql "$ORIGEM_URL" -X -q -o /dev/null 2> restore-origem.err || true ;;
  *.sql) psql "$ORIGEM_URL" -X -q -o /dev/null -f "$ARQ" 2> restore-origem.err || true ;;
  *) pg_restore --no-owner --no-privileges -d "$ORIGEM_URL" "$ARQ" 2> restore-origem.err || true ;;
esac
echo "Erros de extensões/papéis exclusivos do Supabase (pgmq, pg_net, vault...) são esperados: ver restore-origem.err"
echo "Conferência mínima:"
psql_o -c "select 'auth.users', count(*) from auth.users union all select 'public.tables', count(*) from pg_tables where schemaname='public'"
