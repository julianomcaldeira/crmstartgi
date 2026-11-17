#!/usr/bin/env bash
# Backup do banco NOVO (formato custom, comprimido) + checksum.
# Uso: DESTINO_URL=... ./backup.sh [pasta]
source "$(dirname "$0")/_comum.sh"; exigir DESTINO_URL
PASTA="${1:-./backups}"; mkdir -p "$PASTA"
ARQ="$PASTA/evolua-$(date +%Y%m%d-%H%M%S).dump"
pg_dump "$DESTINO_URL" --format=custom --no-owner --no-privileges --schema=public --file="$ARQ"
sha256sum "$ARQ" > "$ARQ.sha256"
echo "$ARQ"
