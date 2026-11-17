#!/usr/bin/env bash
# Critério de paridade: para CADA tabela, contagem de linhas idêntica entre A e B,
# e zero registros órfãos nas FKs do destino. Sai com código 1 se algo divergir.
# Uso:
#   ORIGEM_URL=... DESTINO_URL=... ./03-validar-paridade.sh           (export → banco novo)
#   ORIGEM_URL=<banco novo> DESTINO_URL=<restore> MODO=backup ./03-validar-paridade.sh
source "$(dirname "$0")/_comum.sh"; exigir ORIGEM_URL DESTINO_URL
MODO="${MODO:-migracao}"
falhas=0; relatorio="paridade-$(date +%Y%m%d-%H%M%S).csv"; echo "tabela,origem,destino,status" > "$relatorio"
conta() { "$1" -c "SELECT count(*) FROM $2"; }
if [ "$MODO" = migracao ]; then pares="auth.users:public.users"; else pares="public.users:public.users public.password_reset_tokens:public.password_reset_tokens public.auth_refresh_tokens:public.auth_refresh_tokens"; fi
for t in $(tail -n +4 "$ORDEM"); do pares="$pares public.$t:public.$t"; done
for p in $pares; do
  a=$(conta psql_o "${p%%:*}"); b=$(conta psql_d "${p##*:}")
  st=OK; [ "$a" = "$b" ] || { st=DIVERGENTE; falhas=$((falhas+1)); }
  echo "${p##*:},$a,$b,$st" >> "$relatorio"; printf '%-40s %8s %8s  %s\n' "${p##*:}" "$a" "$b" "$st"
done
echo "--- órfãos de FK no destino"
orf=$(psql_d 2>&1 <<'SQL'
DO $$
DECLARE r record; n bigint; total bigint := 0; cond text;
BEGIN
  FOR r IN
    SELECT c.conrelid::regclass AS src, c.confrelid::regclass AS dst, c.conname,
           array_agg(a.attname ORDER BY k.i) AS scols, array_agg(b.attname ORDER BY k.i) AS dcols
    FROM pg_constraint c
    CROSS JOIN LATERAL unnest(c.conkey, c.confkey) WITH ORDINALITY AS k(sk, dk, i)
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.sk
    JOIN pg_attribute b ON b.attrelid = c.confrelid AND b.attnum = k.dk
    WHERE c.contype = 'f' AND c.connamespace = 'public'::regnamespace
    GROUP BY 1,2,3
  LOOP
    SELECT string_agg(format('s.%I IS NOT NULL', x), ' AND ') INTO cond FROM unnest(r.scols) x;
    EXECUTE format('SELECT count(*) FROM %s s WHERE %s AND NOT EXISTS (SELECT 1 FROM %s d WHERE (%s) = (%s))',
      r.src, cond, r.dst,
      (SELECT string_agg(format('d.%I', x), ',') FROM unnest(r.dcols) x),
      (SELECT string_agg(format('s.%I', x), ',') FROM unnest(r.scols) x)) INTO n;
    IF n > 0 THEN RAISE WARNING 'órfãos %.% → %: %', r.src, r.conname, r.dst, n; total := total + n; END IF;
  END LOOP;
  RAISE NOTICE 'ORFAOS=%', total;
END $$;
SQL
) || true
echo "$orf" | sed 's/^psql:[^:]*:[0-9]*: //'
echo "$orf" | grep -q 'ORFAOS=0' || falhas=$((falhas+1))
echo "relatório: $relatorio"
[ "$falhas" = 0 ] && echo "PARIDADE OK" || { echo "PARIDADE FALHOU ($falhas problema(s))"; exit 1; }
