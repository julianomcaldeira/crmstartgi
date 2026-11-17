#!/usr/bin/env bash
# Funções comuns. ORIGEM_URL = Postgres local onde o export oficial foi restaurado.
#                 DESTINO_URL = Postgres do backend novo.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="$(cd "$DIR/.." && pwd)"
ORDEM="$BASE/ordem-de-carga.txt"
psql_o() { psql "$ORIGEM_URL"  -X -v ON_ERROR_STOP=1 -At "$@"; }
psql_d() { psql "$DESTINO_URL" -X -v ON_ERROR_STOP=1 -At "$@"; }
exigir() { for v in "$@"; do [ -n "${!v:-}" ] || { echo "Defina $v" >&2; exit 2; }; done; }
