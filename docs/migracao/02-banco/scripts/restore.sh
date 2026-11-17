#!/usr/bin/env bash
# Restaura um backup gerado por backup.sh num banco VAZIO (recusa banco com tabelas).
# Uso: RESTORE_URL=postgres://.../evolua_restore ./restore.sh arquivo.dump
source "$(dirname "$0")/_comum.sh"; exigir RESTORE_URL
ARQ="${1:?informe o arquivo .dump}"
[ -f "$ARQ.sha256" ] && (cd "$(dirname "$ARQ")" && sha256sum -c "$(basename "$ARQ").sha256")
n=$(psql "$RESTORE_URL" -X -At -c "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")
[ "$n" = 0 ] || { echo "Banco de destino não está vazio ($n tabelas). Abortado." >&2; exit 1; }
# o dump recria o schema public; removemos o vazio padrão
psql "$RESTORE_URL" -X -q -v ON_ERROR_STOP=1 -c "DROP SCHEMA IF EXISTS public CASCADE"
pg_restore --exit-on-error --no-owner --no-privileges --single-transaction -d "$RESTORE_URL" "$ARQ"
psql "$RESTORE_URL" -X -q -c "CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public"
echo "restore concluído em $RESTORE_URL"
