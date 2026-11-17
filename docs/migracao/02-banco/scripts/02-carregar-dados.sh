#!/usr/bin/env bash
# Copia os dados da ORIGEM (export restaurado) para o DESTINO (schema.sql já aplicado),
# respeitando ordem-de-carga.txt. Triggers e checagens de FK ficam desligados durante a
# carga (session_replication_role = replica) para não duplicar histórico/auditoria nem
# reescrever updated_at; a integridade é conferida depois em 03-validar-paridade.sh.
# Requer superusuário no DESTINO. Rode com o DESTINO vazio.
source "$(dirname "$0")/_comum.sh"; exigir ORIGEM_URL DESTINO_URL

echo "1/3 users  (auth.users → public.users, MESMO id, hash bcrypt preservado)"
psql "$ORIGEM_URL" -X -v ON_ERROR_STOP=1 -c "\copy (
  SELECT id,
         COALESCE(NULLIF(lower(email), ''), id::text || '@sem-email.invalid') AS email,
         CASE WHEN encrypted_password ~ '^\\\$2[aby]\\\$' THEN encrypted_password END AS password_hash,
         email_confirmed_at,
         last_sign_in_at,
         CASE WHEN deleted_at IS NOT NULL OR banned_until > now() THEN COALESCE(deleted_at, now()) END AS disabled_at,
         COALESCE(created_at, now()),
         COALESCE(updated_at, created_at, now())
  FROM auth.users ORDER BY created_at, id) TO STDOUT WITH (FORMAT csv)" \
| psql "$DESTINO_URL" -X -v ON_ERROR_STOP=1 -c "SET session_replication_role = replica" \
    -c "\copy public.users (id,email,password_hash,email_confirmed_at,last_sign_in_at,disabled_at,created_at,updated_at) FROM STDIN WITH (FORMAT csv)"

echo "2/3 tabelas de negócio"
for t in $(tail -n +4 "$ORDEM"); do
  # colunas comuns às duas pontas, sem colunas geradas (ex.: indicadores_fundo.cac)
  cols=$(psql_d -c "SELECT string_agg(quote_ident(attname), ',' ORDER BY attnum) FROM pg_attribute
                    WHERE attrelid = 'public.$t'::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = ''")
  src=$(psql_o -c "SELECT string_agg(quote_ident(attname), ',' ORDER BY attnum) FROM pg_attribute
                   WHERE attrelid = 'public.$t'::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = ''")
  if [ "$cols" != "$src" ]; then echo "  ERRO: colunas divergentes em $t"; echo "   origem:  $src"; echo "   destino: $cols"; exit 1; fi
  n=$(psql "$ORIGEM_URL" -X -v ON_ERROR_STOP=1 -c "\copy (SELECT $cols FROM public.$t) TO STDOUT WITH (FORMAT binary)" \
      | psql "$DESTINO_URL" -X -v ON_ERROR_STOP=1 -c "SET session_replication_role = replica" \
          -c "\copy public.$t ($cols) FROM STDIN WITH (FORMAT binary)" | tail -1)
  printf '  %-32s %s\n' "$t" "$n"
done

echo "3/3 sequences"
psql "$DESTINO_URL" -X -q -v ON_ERROR_STOP=1 -f "$DIR/04-ajustar-sequences.sql"
echo "Carga concluída. Rode ./03-validar-paridade.sh"
