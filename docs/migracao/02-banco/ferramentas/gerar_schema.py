#!/usr/bin/env python3
"""
Gera docs/migracao/02-banco/schema.sql a partir do catálogo de um Postgres com o
schema atual do Evolua (o banco de origem ou uma cópia restaurada do export oficial).

Uso:  PGHOST=... PGUSER=... PGDATABASE=... python3 gerar_schema.py > ../schema.sql

Regras aplicadas (Entregável 2):
  - nada específico do Supabase: sem RLS/policies, sem GRANT para anon/authenticated/
    service_role, sem auth.uid(), sem auth.users, sem storage/realtime/pgmq/pg_cron/pg_net;
  - FKs para auth.users passam a apontar para public.users (mesmo id);
  - auth.uid() nos triggers de auditoria vira public.app_current_user_id(), que lê
    a variável de sessão app.user_id (o backend Node faz SET LOCAL app.user_id = '<uuid>');
  - extensions.uuid_generate_v4() vira gen_random_uuid() (nativo do PG13+);
  - tudo idempotente: pode rodar N vezes no mesmo banco.
"""
import json, subprocess, sys, re
from collections import defaultdict

def q(sql):
    out = subprocess.run(["psql", "-X", "-At", "-c", f"select coalesce(json_agg(_r),'[]') from ({sql}) _r"],
                         capture_output=True, text=True, check=True).stdout.strip()
    return json.loads(out)

# Funções que permanecem no banco (integridade/auditoria, sem regra de permissão).
KEEP_FUNCS = ["update_updated_at_column", "calculate_close_cycle", "log_opportunity_changes",
              "log_task_changes", "log_knowledge_base_changes", "snapshot_proposal_on_value_change"]
# Triggers que saem do banco e viram serviço Node (ver 02-banco-consolidado.md, seção 2.4).
DROP_TRIGGERS = {"trg_process_prospect_transfer_approval"}

def fix(s):
    s = s.replace("extensions.uuid_generate_v4()", "gen_random_uuid()")
    s = s.replace("uuid_generate_v4()", "gen_random_uuid()")
    s = s.replace("auth.uid()", "public.app_current_user_id()")
    s = s.replace("REFERENCES auth.users(id)", "REFERENCES public.users(id)")
    return s

def lit(s):
    return "'" + s.replace("'", "''") + "'"

tables = [r["t"] for r in q("select c.relname t from pg_class c where c.relnamespace='public'::regnamespace and c.relkind='r' order by 1")]
fks = q("""select conrelid::regclass::text src, confrelid::regclass::text dst from pg_constraint
           where contype='f' and connamespace='public'::regnamespace""")
deps = defaultdict(set)
for f in fks:
    s, d = f["src"].replace("public.", ""), f["dst"].replace("public.", "")
    if d.startswith("auth."): d = "users"
    if s != d: deps[s].add(d)

# Ordenação topológica (estável, alfabética dentro do mesmo nível)
order, done = [], {"users"}
remaining = sorted(tables)
while remaining:
    ready = [t for t in remaining if deps[t] <= done | {t}]
    if not ready:
        raise SystemExit(f"ciclo de FKs: {remaining}")
    for t in ready:
        order.append(t); done.add(t); remaining.remove(t)

out = []
w = out.append
w("-- ============================================================================")
w("-- Evolua CRM — schema consolidado (Entregável 2 da migração)")
w("-- Gerado por docs/migracao/02-banco/ferramentas/gerar_schema.py a partir do")
w("-- catálogo do banco de produção. NÃO editar à mão: regenere.")
w("-- Alvo: PostgreSQL 15+ puro. Idempotente: pode ser executado várias vezes.")
w("-- Sem RLS, sem policies, sem grants de Supabase, sem auth.*, storage.*, realtime.")
w("-- Autorização passa a ser responsabilidade do backend Node (matriz no Entregável 3).")
w("-- ============================================================================")
w("")
w("SET client_min_messages = warning;")
w("CREATE SCHEMA IF NOT EXISTS public;")
w("SET search_path = public;")
w("")
w("-- gen_random_uuid() é nativo a partir do PG13; pgcrypto só para digest() em scripts.")
w("CREATE EXTENSION IF NOT EXISTS pgcrypto;")
w("")

# ---------- enums
w("-- ---------------------------------------------------------------- 1. Tipos (enums)")
for e in q("""select t.typname n, json_agg(e.enumlabel order by e.enumsortorder) v from pg_type t
              join pg_enum e on e.enumtypid=t.oid where t.typnamespace='public'::regnamespace group by 1 order by 1"""):
    labels = ", ".join(lit(x) for x in e["v"])
    w(f"DO $$ BEGIN\n  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = {lit(e['n'])} AND typnamespace = 'public'::regnamespace) THEN\n    CREATE TYPE public.{e['n']} AS ENUM ({labels});\n  END IF;\nEND $$;")
    for x in e["v"]:
        w(f"ALTER TYPE public.{e['n']} ADD VALUE IF NOT EXISTS {lit(x)};")
w("")

# ---------- helper
w("-- ---------------------------------------------------------------- 2. Usuário da sessão")
w("-- Substitui auth.uid(). O backend Node executa, dentro de cada transação autenticada:")
w("--   SELECT set_config('app.user_id', '<uuid do usuário>', true);")
w("CREATE OR REPLACE FUNCTION public.app_current_user_id() RETURNS uuid")
w("LANGUAGE sql STABLE AS $$")
w("  SELECT NULLIF(current_setting('app.user_id', true), '')::uuid")
w("$$;")
w("")

# ---------- users
w("-- ---------------------------------------------------------------- 3. users (substitui auth.users)")
w("-- Mesmo id do auth.users de origem: dezenas de colunas apontam para profiles.id/users.id.")
w("-- password_hash: bcrypt ($2a$, 60 caracteres) copiado de auth.users.encrypted_password.")
w("-- NULL = usuário sem senha local (OAuth/SSO) — só entra por redefinição de senha.")
w("""CREATE TABLE IF NOT EXISTS public.users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  password_hash text,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz,
  disabled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS users_email_lower_key ON public.users (lower(email));""")
w("""DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_password_hash_bcrypt' AND conrelid = 'public.users'::regclass) THEN
    ALTER TABLE public.users ADD CONSTRAINT users_password_hash_bcrypt
      CHECK (password_hash IS NULL OR password_hash ~ '^\\$2[aby]\\$[0-9]{2}\\$.{53}$');
  END IF;
END $$;""")
w("""-- Tokens de redefinição de senha (fluxo novo, implementado do zero no Node).
CREATE TABLE IF NOT EXISTS public.password_reset_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS password_reset_tokens_user_idx ON public.password_reset_tokens (user_id);
-- Refresh tokens / sessões do backend Node.
CREATE TABLE IF NOT EXISTS public.auth_refresh_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  user_agent text,
  ip inet,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS auth_refresh_tokens_user_idx ON public.auth_refresh_tokens (user_id);""")
w("")

# ---------- functions
w("-- ---------------------------------------------------------------- 4. Funções de trigger mantidas")
for fn in KEEP_FUNCS:
    d = q(f"select pg_get_functiondef('public.{fn}'::regproc) d")[0]["d"]
    d = fix(d).replace(" SECURITY DEFINER", "")
    w(d.rstrip() + ";")
    w("")

# ---------- tables
cols = q("""select c.relname t, a.attname n, format_type(a.atttypid,a.atttypmod) ty, a.attnotnull nn,
            pg_get_expr(ad.adbin, ad.adrelid) def, a.attgenerated gen, a.attnum
            from pg_attribute a join pg_class c on c.oid=a.attrelid
            left join pg_attrdef ad on ad.adrelid=a.attrelid and ad.adnum=a.attnum
            where c.relnamespace='public'::regnamespace and c.relkind='r' and a.attnum>0 and not a.attisdropped
            order by c.relname, a.attnum""")
bycol = defaultdict(list)
for c in cols: bycol[c["t"]].append(c)
cons = q("""select conrelid::regclass::text t, conname n, contype ct, pg_get_constraintdef(oid) d
            from pg_constraint where connamespace='public'::regnamespace and contype in ('p','u','c','x','f')
            and conrelid <> 0 order by conrelid::regclass::text, contype desc, conname""")
bycon = defaultdict(list)
for c in cons: bycon[c["t"].replace("public.", "")].append(c)

def coldef(c):
    s = f"{c['n']} {c['ty']}"
    if c["gen"] == "s":
        s += f" GENERATED ALWAYS AS ({c['def']}) STORED"
    elif c["def"] is not None:
        s += f" DEFAULT {fix(c['def'])}"
    if c["nn"]: s += " NOT NULL"
    return s

w("-- ---------------------------------------------------------------- 5. Tabelas (ordem de dependência)")
for t in order:
    w(f"-- {t}")
    body = ",\n".join("  " + coldef(c) for c in bycol[t])
    w(f"CREATE TABLE IF NOT EXISTS public.{t} (\n{body}\n);")
    for c in bycol[t]:
        w(f"ALTER TABLE public.{t} ADD COLUMN IF NOT EXISTS {coldef(c)};")
    for c in bycon[t]:
        if c["ct"] == "f": continue
        w(f"DO $$ BEGIN\n  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = {lit(c['n'])} AND conrelid = 'public.{t}'::regclass) THEN\n    ALTER TABLE public.{t} ADD CONSTRAINT {c['n']} {fix(c['d'])};\n  END IF;\nEND $$;")
    w("")

w("-- ---------------------------------------------------------------- 6. Chaves estrangeiras")
for t in order:
    for c in bycon[t]:
        if c["ct"] != "f": continue
        w(f"DO $$ BEGIN\n  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = {lit(c['n'])} AND conrelid = 'public.{t}'::regclass) THEN\n    ALTER TABLE public.{t} ADD CONSTRAINT {c['n']} {fix(c['d'])};\n  END IF;\nEND $$;")
w("")

w("-- ---------------------------------------------------------------- 7. Índices")
for i in q("""select i.indexdef d from pg_indexes i
              where i.schemaname='public' and not exists (
                select 1 from pg_constraint c where c.conindid = (quote_ident(i.schemaname)||'.'||quote_ident(i.indexname))::regclass)
              order by i.tablename, i.indexname"""):
    d = re.sub(r"^CREATE (UNIQUE )?INDEX ", lambda m: f"CREATE {m.group(1) or ''}INDEX IF NOT EXISTS ", i["d"])
    w(fix(d) + ";")
w("")

w("-- ---------------------------------------------------------------- 8. Views")
for v in q("select viewname n, definition d from pg_views where schemaname='public' order by 1"):
    w(f"CREATE OR REPLACE VIEW public.{v['n']} AS\n{v['d'].strip().rstrip(';')};")
w("")

w("-- ---------------------------------------------------------------- 9. Triggers")
w("CREATE OR REPLACE FUNCTION public.users_touch_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END $$;")
w("DROP TRIGGER IF EXISTS users_touch_updated_at ON public.users;")
w("CREATE TRIGGER users_touch_updated_at BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.users_touch_updated_at();")
for tg in q("""select tgrelid::regclass::text t, tgname n, pg_get_triggerdef(oid) d from pg_trigger
               where not tgisinternal and tgrelid::regclass::text in (select 'public.'||relname from pg_class where relnamespace='public'::regnamespace) or
                     (not tgisinternal and (select relnamespace from pg_class where oid=tgrelid)='public'::regnamespace)
               order by 1,2"""):
    if tg["n"] in DROP_TRIGGERS: continue
    t = tg["t"] if tg["t"].startswith("public.") else "public." + tg["t"]
    w(f"DROP TRIGGER IF EXISTS {tg['n']} ON {t};")
    w(fix(tg["d"]) + ";")
w("")

w("-- ---------------------------------------------------------------- 10. Comentários")
for c in q("""select c.relname t, a.attname col, d.description txt from pg_description d
              join pg_class c on c.oid=d.objoid left join pg_attribute a on a.attrelid=c.oid and a.attnum=d.objsubid
              where c.relnamespace='public'::regnamespace and c.relkind in ('r','v') order by 1,2"""):
    if c["col"]: w(f"COMMENT ON COLUMN public.{c['t']}.{c['col']} IS {lit(c['txt'])};")
    else: w(f"COMMENT ON TABLE public.{c['t']} IS {lit(c['txt'])};")
w("")
w("-- fim")
sys.stdout.write("\n".join(out) + "\n")

with open(sys.argv[1] if len(sys.argv) > 1 else "/dev/null", "w") as f:
    f.write("\n".join(["users", "password_reset_tokens", "auth_refresh_tokens"] + order) + "\n")
