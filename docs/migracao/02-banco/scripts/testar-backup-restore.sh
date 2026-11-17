#!/usr/bin/env bash
# Teste ponta a ponta: backup do banco novo → restore num banco descartável → paridade.
# Uso: DESTINO_URL=postgres://postgres@localhost:5432/evolua ADMIN_URL=postgres://postgres@localhost:5432/postgres ./testar-backup-restore.sh
source "$(dirname "$0")/_comum.sh"; exigir DESTINO_URL ADMIN_URL
TESTE_DB="evolua_restore_teste"
psql "$ADMIN_URL" -X -q -c "DROP DATABASE IF EXISTS $TESTE_DB" -c "CREATE DATABASE $TESTE_DB"
RESTORE_URL=$(echo "$ADMIN_URL" | sed -E "s#^(postgres(ql)?://[^/]*/)[^?]*#\1$TESTE_DB#")
ARQ=$("$DIR/backup.sh" "${TMPDIR:-/tmp}/evolua-backups" | tail -1)
RESTORE_URL="$RESTORE_URL" "$DIR/restore.sh" "$ARQ"
ORIGEM_URL="$DESTINO_URL" DESTINO_URL="$RESTORE_URL" MODO=backup "$DIR/03-validar-paridade.sh"
