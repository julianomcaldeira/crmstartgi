-- Ajusta TODAS as sequences do schema public para max(coluna)+1.
-- Hoje o Evolua não tem nenhuma (todas as PKs são uuid; nenhuma coluna serial/identity),
-- então este bloco não altera nada — fica pronto caso alguma seja criada no backend novo.
DO $$
DECLARE r record; v bigint;
BEGIN
  FOR r IN
    SELECT s.oid::regclass AS seq, d.refobjid::regclass AS tbl, a.attname AS col
    FROM pg_class s
    JOIN pg_depend d ON d.objid = s.oid AND d.deptype IN ('a','i')
    JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
    WHERE s.relkind = 'S' AND s.relnamespace = 'public'::regnamespace
  LOOP
    EXECUTE format('SELECT max(%I) FROM %s', r.col, r.tbl) INTO v;
    PERFORM setval(r.seq, COALESCE(v, 1), v IS NOT NULL);
    RAISE NOTICE 'setval(%) = %', r.seq, COALESCE(v, 1);
  END LOOP;
END $$;
