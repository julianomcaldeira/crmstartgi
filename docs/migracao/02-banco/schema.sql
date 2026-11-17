-- ============================================================================
-- Evolua CRM — schema consolidado (Entregável 2 da migração)
-- Gerado por docs/migracao/02-banco/ferramentas/gerar_schema.py a partir do
-- catálogo do banco de produção. NÃO editar à mão: regenere.
-- Alvo: PostgreSQL 15+ puro. Idempotente: pode ser executado várias vezes.
-- Sem RLS, sem policies, sem grants de Supabase, sem auth.*, storage.*, realtime.
-- Autorização passa a ser responsabilidade do backend Node (matriz no Entregável 3).
-- ============================================================================

SET client_min_messages = warning;
CREATE SCHEMA IF NOT EXISTS public;
SET search_path = public;

-- gen_random_uuid() é nativo a partir do PG13; pgcrypto só para digest() em scripts.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------- 1. Tipos (enums)
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'app_role' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.app_role AS ENUM ('admin', 'vendedor', 'gestor', 'pre_vendas');
  END IF;
END $$;
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'admin';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'vendedor';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'gestor';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'pre_vendas';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'business_type' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.business_type AS ENUM ('cliente_novo', 'venda_na_base');
  END IF;
END $$;
ALTER TYPE public.business_type ADD VALUE IF NOT EXISTS 'cliente_novo';
ALTER TYPE public.business_type ADD VALUE IF NOT EXISTS 'venda_na_base';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'goal_type' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.goal_type AS ENUM ('revenue', 'annualized_sales', 'tasks', 'activities');
  END IF;
END $$;
ALTER TYPE public.goal_type ADD VALUE IF NOT EXISTS 'revenue';
ALTER TYPE public.goal_type ADD VALUE IF NOT EXISTS 'annualized_sales';
ALTER TYPE public.goal_type ADD VALUE IF NOT EXISTS 'tasks';
ALTER TYPE public.goal_type ADD VALUE IF NOT EXISTS 'activities';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'opportunity_status' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.opportunity_status AS ENUM ('lead', 'contacted', 'qualified', 'apresentacao', 'proposal', 'negotiation', 'won', 'lost');
  END IF;
END $$;
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'lead';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'contacted';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'qualified';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'apresentacao';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'proposal';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'negotiation';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'won';
ALTER TYPE public.opportunity_status ADD VALUE IF NOT EXISTS 'lost';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'priority_level' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.priority_level AS ENUM ('low', 'medium', 'high');
  END IF;
END $$;
ALTER TYPE public.priority_level ADD VALUE IF NOT EXISTS 'low';
ALTER TYPE public.priority_level ADD VALUE IF NOT EXISTS 'medium';
ALTER TYPE public.priority_level ADD VALUE IF NOT EXISTS 'high';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'task_status' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.task_status AS ENUM ('pending', 'in_progress', 'completed', 'cancelled');
  END IF;
END $$;
ALTER TYPE public.task_status ADD VALUE IF NOT EXISTS 'pending';
ALTER TYPE public.task_status ADD VALUE IF NOT EXISTS 'in_progress';
ALTER TYPE public.task_status ADD VALUE IF NOT EXISTS 'completed';
ALTER TYPE public.task_status ADD VALUE IF NOT EXISTS 'cancelled';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'task_type' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.task_type AS ENUM ('ligacao', 'email', 'whatsapp', 'visita_presencial', 'reuniao_online', 'visita_feira', 'visita_evento', 'linkedin', 'proposta', 'apresentacao', 'pesquisa_inicial');
  END IF;
END $$;
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'ligacao';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'email';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'whatsapp';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'visita_presencial';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'reuniao_online';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'visita_feira';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'visita_evento';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'linkedin';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'proposta';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'apresentacao';
ALTER TYPE public.task_type ADD VALUE IF NOT EXISTS 'pesquisa_inicial';

-- ---------------------------------------------------------------- 2. Usuário da sessão
-- Substitui auth.uid(). O backend Node executa, dentro de cada transação autenticada:
--   SELECT set_config('app.user_id', '<uuid do usuário>', true);
CREATE OR REPLACE FUNCTION public.app_current_user_id() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('app.user_id', true), '')::uuid
$$;

-- ---------------------------------------------------------------- 3. users (substitui auth.users)
-- Mesmo id do auth.users de origem: dezenas de colunas apontam para profiles.id/users.id.
-- password_hash: bcrypt ($2a$, 60 caracteres) copiado de auth.users.encrypted_password.
-- NULL = usuário sem senha local (OAuth/SSO) — só entra por redefinição de senha.
CREATE TABLE IF NOT EXISTS public.users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  password_hash text,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz,
  disabled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS users_email_lower_key ON public.users (lower(email));
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_password_hash_bcrypt' AND conrelid = 'public.users'::regclass) THEN
    ALTER TABLE public.users ADD CONSTRAINT users_password_hash_bcrypt
      CHECK (password_hash IS NULL OR password_hash ~ '^\$2[aby]\$[0-9]{2}\$.{53}$');
  END IF;
END $$;
-- Tokens de redefinição de senha (fluxo novo, implementado do zero no Node).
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
CREATE INDEX IF NOT EXISTS auth_refresh_tokens_user_idx ON public.auth_refresh_tokens (user_id);

-- ---------------------------------------------------------------- 4. Funções de trigger mantidas
CREATE OR REPLACE FUNCTION public.update_updated_at_column()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.calculate_close_cycle()
 RETURNS trigger
 LANGUAGE plpgsql

 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'won' AND OLD.status != 'won' THEN
    NEW.close_cycle_days = EXTRACT(DAY FROM (NOW() - NEW.created_at))::integer;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.log_opportunity_changes()
 RETURNS trigger
 LANGUAGE plpgsql

 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    -- Only log if there are actual changes to important fields
    IF (OLD.title IS DISTINCT FROM NEW.title OR
        OLD.description IS DISTINCT FROM NEW.description OR
        OLD.value IS DISTINCT FROM NEW.value OR
        OLD.monthly_value IS DISTINCT FROM NEW.monthly_value OR
        OLD.implementation_value IS DISTINCT FROM NEW.implementation_value OR
        OLD.status IS DISTINCT FROM NEW.status OR
        OLD.probability IS DISTINCT FROM NEW.probability OR
        OLD.expected_close_date IS DISTINCT FROM NEW.expected_close_date OR
        OLD.assigned_to IS DISTINCT FROM NEW.assigned_to OR
        OLD.product_id IS DISTINCT FROM NEW.product_id OR
        OLD.business_type IS DISTINCT FROM NEW.business_type OR
        OLD.loss_reason_id IS DISTINCT FROM NEW.loss_reason_id) THEN
      
      INSERT INTO public.opportunity_history (
        opportunity_id,
        changed_by,
        change_type,
        old_data,
        new_data
      ) VALUES (
        NEW.id,
        COALESCE(public.app_current_user_id(), NEW.created_by),
        'UPDATE',
        jsonb_build_object(
          'title', OLD.title,
          'description', OLD.description,
          'value', OLD.value,
          'monthly_value', OLD.monthly_value,
          'implementation_value', OLD.implementation_value,
          'status', OLD.status,
          'probability', OLD.probability,
          'expected_close_date', OLD.expected_close_date,
          'assigned_to', OLD.assigned_to,
          'product_id', OLD.product_id,
          'business_type', OLD.business_type,
          'loss_reason_id', OLD.loss_reason_id
        ),
        jsonb_build_object(
          'title', NEW.title,
          'description', NEW.description,
          'value', NEW.value,
          'monthly_value', NEW.monthly_value,
          'implementation_value', NEW.implementation_value,
          'status', NEW.status,
          'probability', NEW.probability,
          'expected_close_date', NEW.expected_close_date,
          'assigned_to', NEW.assigned_to,
          'product_id', NEW.product_id,
          'business_type', NEW.business_type,
          'loss_reason_id', NEW.loss_reason_id
        )
      );
    END IF;
    RETURN NEW;
  END IF;
  
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.log_task_changes()
 RETURNS trigger
 LANGUAGE plpgsql

 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    -- Only log if there are actual changes to important fields
    IF (OLD.title IS DISTINCT FROM NEW.title OR
        OLD.description IS DISTINCT FROM NEW.description OR
        OLD.task_type IS DISTINCT FROM NEW.task_type OR
        OLD.due_date IS DISTINCT FROM NEW.due_date OR
        OLD.priority IS DISTINCT FROM NEW.priority OR
        OLD.status IS DISTINCT FROM NEW.status OR
        OLD.assigned_to IS DISTINCT FROM NEW.assigned_to) THEN
      
      INSERT INTO public.task_history (
        task_id,
        changed_by,
        change_type,
        old_data,
        new_data
      ) VALUES (
        NEW.id,
        COALESCE(public.app_current_user_id(), NEW.created_by),
        'UPDATE',
        jsonb_build_object(
          'title', OLD.title,
          'description', OLD.description,
          'task_type', OLD.task_type,
          'due_date', OLD.due_date,
          'priority', OLD.priority,
          'status', OLD.status,
          'assigned_to', OLD.assigned_to
        ),
        jsonb_build_object(
          'title', NEW.title,
          'description', NEW.description,
          'task_type', NEW.task_type,
          'due_date', NEW.due_date,
          'priority', NEW.priority,
          'status', NEW.status,
          'assigned_to', NEW.assigned_to
        )
      );
    END IF;
    RETURN NEW;
  END IF;
  
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.log_knowledge_base_changes()
 RETURNS trigger
 LANGUAGE plpgsql

 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.knowledge_base_history (
      knowledge_base_id,
      title,
      content,
      category,
      type,
      url,
      changed_by,
      change_type,
      new_data
    ) VALUES (
      NEW.id,
      NEW.title,
      NEW.content,
      NEW.category,
      NEW.type,
      NEW.url,
      NEW.created_by,  -- Use NEW.created_by instead of public.app_current_user_id()
      'created',
      to_jsonb(NEW)
    );
    RETURN NEW;
    
  ELSIF TG_OP = 'UPDATE' THEN
    -- Update updated_by field
    NEW.updated_by = COALESCE(NEW.updated_by, public.app_current_user_id(), NEW.created_by);
    
    INSERT INTO public.knowledge_base_history (
      knowledge_base_id,
      title,
      content,
      category,
      type,
      url,
      changed_by,
      change_type,
      old_data,
      new_data
    ) VALUES (
      NEW.id,
      NEW.title,
      NEW.content,
      NEW.category,
      NEW.type,
      NEW.url,
      COALESCE(NEW.updated_by, public.app_current_user_id(), NEW.created_by),  -- Use NEW.updated_by with fallbacks
      'updated',
      to_jsonb(OLD),
      to_jsonb(NEW)
    );
    RETURN NEW;
  END IF;
  
  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.snapshot_proposal_on_value_change()
 RETURNS trigger
 LANGUAGE plpgsql

 SET search_path TO 'public'
AS $function$
BEGIN
  IF (COALESCE(OLD.total_value,0) IS DISTINCT FROM COALESCE(NEW.total_value,0))
     OR (COALESCE(OLD.monthly_value,0) IS DISTINCT FROM COALESCE(NEW.monthly_value,0))
     OR (COALESCE(OLD.implementation_value,0) IS DISTINCT FROM COALESCE(NEW.implementation_value,0)) THEN
    INSERT INTO public.proposal_versions (
      proposal_id, version, title, blocks, variables,
      total_value, monthly_value, implementation_value, validity_days,
      snapshot_reason, created_by
    ) VALUES (
      OLD.id, OLD.version, OLD.title, OLD.blocks, OLD.variables,
      OLD.total_value, OLD.monthly_value, OLD.implementation_value, OLD.validity_days,
      'value_change', COALESCE(public.app_current_user_id(), OLD.created_by)
    )
    ON CONFLICT (proposal_id, version) DO NOTHING;
    NEW.version := OLD.version + 1;
  END IF;
  RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------- 5. Tabelas (ordem de dependência)
-- api_keys
CREATE TABLE IF NOT EXISTS public.api_keys (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  key_prefix text NOT NULL,
  key_hash text NOT NULL,
  last_used_at timestamp with time zone,
  revoked_at timestamp with time zone,
  created_by uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS key_prefix text NOT NULL;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS key_hash text NOT NULL;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS last_used_at timestamp with time zone;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS revoked_at timestamp with time zone;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS created_by uuid;
ALTER TABLE public.api_keys ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'api_keys_key_hash_key' AND conrelid = 'public.api_keys'::regclass) THEN
    ALTER TABLE public.api_keys ADD CONSTRAINT api_keys_key_hash_key UNIQUE (key_hash);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'api_keys_pkey' AND conrelid = 'public.api_keys'::regclass) THEN
    ALTER TABLE public.api_keys ADD CONSTRAINT api_keys_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- campaigns
CREATE TABLE IF NOT EXISTS public.campaigns (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  description text,
  start_date date NOT NULL,
  end_date date NOT NULL,
  status text DEFAULT 'draft'::text NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS start_date date NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS end_date date NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS status text DEFAULT 'draft'::text NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.campaigns ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'campaigns_pkey' AND conrelid = 'public.campaigns'::regclass) THEN
    ALTER TABLE public.campaigns ADD CONSTRAINT campaigns_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- cnpj_cache
CREATE TABLE IF NOT EXISTS public.cnpj_cache (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  cnpj text NOT NULL,
  company_name text,
  trade_name text,
  email text,
  phone text,
  address text,
  city text,
  state text,
  zip_code text,
  segment text,
  share_capital numeric,
  legal_nature text,
  registration_status text,
  foundation_date text,
  cached_at timestamp with time zone DEFAULT now(),
  created_at timestamp with time zone DEFAULT now(),
  cnae_principal text,
  cnae_description text
);
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS cnpj text NOT NULL;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS company_name text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS trade_name text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS address text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS zip_code text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS segment text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS share_capital numeric;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS legal_nature text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS registration_status text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS foundation_date text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS cached_at timestamp with time zone DEFAULT now();
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS cnae_principal text;
ALTER TABLE public.cnpj_cache ADD COLUMN IF NOT EXISTS cnae_description text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'cnpj_cache_cnpj_key' AND conrelid = 'public.cnpj_cache'::regclass) THEN
    ALTER TABLE public.cnpj_cache ADD CONSTRAINT cnpj_cache_cnpj_key UNIQUE (cnpj);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'cnpj_cache_pkey' AND conrelid = 'public.cnpj_cache'::regclass) THEN
    ALTER TABLE public.cnpj_cache ADD CONSTRAINT cnpj_cache_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- commercial_proposal_templates
CREATE TABLE IF NOT EXISTS public.commercial_proposal_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  key text NOT NULL,
  name text NOT NULL,
  product text NOT NULL,
  sections jsonb DEFAULT '[]'::jsonb NOT NULL,
  theme jsonb DEFAULT '{}'::jsonb NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_by uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS key text NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS product text NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS sections jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS theme jsonb DEFAULT '{}'::jsonb NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS is_active boolean DEFAULT true NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS created_by uuid;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.commercial_proposal_templates ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commercial_proposal_templates_key_key' AND conrelid = 'public.commercial_proposal_templates'::regclass) THEN
    ALTER TABLE public.commercial_proposal_templates ADD CONSTRAINT commercial_proposal_templates_key_key UNIQUE (key);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commercial_proposal_templates_pkey' AND conrelid = 'public.commercial_proposal_templates'::regclass) THEN
    ALTER TABLE public.commercial_proposal_templates ADD CONSTRAINT commercial_proposal_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- contract_templates
CREATE TABLE IF NOT EXISTS public.contract_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  description text,
  blocks jsonb DEFAULT '[]'::jsonb NOT NULL,
  variables jsonb DEFAULT '{}'::jsonb NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS blocks jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS variables jsonb DEFAULT '{}'::jsonb NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS is_active boolean DEFAULT true NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.contract_templates ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_templates_pkey' AND conrelid = 'public.contract_templates'::regclass) THEN
    ALTER TABLE public.contract_templates ADD CONSTRAINT contract_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- email_invitation_log
CREATE TABLE IF NOT EXISTS public.email_invitation_log (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  agenda_event_id uuid,
  opportunity_id uuid,
  sent_by uuid NOT NULL,
  recipients text[] DEFAULT '{}'::text[] NOT NULL,
  subject text NOT NULL,
  body text,
  status text DEFAULT 'pending'::text NOT NULL,
  zoho_message_id text,
  error_message text,
  sent_at timestamp with time zone DEFAULT now() NOT NULL,
  client_id uuid,
  direction text DEFAULT 'outbound'::text NOT NULL,
  reply_token uuid,
  from_email text,
  in_reply_to text,
  thread_id text,
  parent_log_id uuid,
  received_at timestamp with time zone
);
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS agenda_event_id uuid;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS opportunity_id uuid;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS sent_by uuid NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS recipients text[] DEFAULT '{}'::text[] NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS subject text NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS body text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS status text DEFAULT 'pending'::text NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS zoho_message_id text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS error_message text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS sent_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS client_id uuid;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS direction text DEFAULT 'outbound'::text NOT NULL;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS reply_token uuid;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS from_email text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS in_reply_to text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS thread_id text;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS parent_log_id uuid;
ALTER TABLE public.email_invitation_log ADD COLUMN IF NOT EXISTS received_at timestamp with time zone;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_invitation_log_pkey' AND conrelid = 'public.email_invitation_log'::regclass) THEN
    ALTER TABLE public.email_invitation_log ADD CONSTRAINT email_invitation_log_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_invitation_log_direction_check' AND conrelid = 'public.email_invitation_log'::regclass) THEN
    ALTER TABLE public.email_invitation_log ADD CONSTRAINT email_invitation_log_direction_check CHECK ((direction = ANY (ARRAY['outbound'::text, 'inbound'::text])));
  END IF;
END $$;

-- email_send_log
CREATE TABLE IF NOT EXISTS public.email_send_log (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  message_id text,
  template_name text NOT NULL,
  recipient_email text NOT NULL,
  status text NOT NULL,
  error_message text,
  metadata jsonb,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS message_id text;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS template_name text NOT NULL;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS recipient_email text NOT NULL;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS status text NOT NULL;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS error_message text;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS metadata jsonb;
ALTER TABLE public.email_send_log ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_send_log_pkey' AND conrelid = 'public.email_send_log'::regclass) THEN
    ALTER TABLE public.email_send_log ADD CONSTRAINT email_send_log_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_send_log_status_check' AND conrelid = 'public.email_send_log'::regclass) THEN
    ALTER TABLE public.email_send_log ADD CONSTRAINT email_send_log_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'sent'::text, 'suppressed'::text, 'failed'::text, 'bounced'::text, 'complained'::text, 'dlq'::text])));
  END IF;
END $$;

-- email_send_state
CREATE TABLE IF NOT EXISTS public.email_send_state (
  id integer DEFAULT 1 NOT NULL,
  retry_after_until timestamp with time zone,
  batch_size integer DEFAULT 10 NOT NULL,
  send_delay_ms integer DEFAULT 200 NOT NULL,
  auth_email_ttl_minutes integer DEFAULT 15 NOT NULL,
  transactional_email_ttl_minutes integer DEFAULT 60 NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS id integer DEFAULT 1 NOT NULL;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS retry_after_until timestamp with time zone;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS batch_size integer DEFAULT 10 NOT NULL;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS send_delay_ms integer DEFAULT 200 NOT NULL;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS auth_email_ttl_minutes integer DEFAULT 15 NOT NULL;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS transactional_email_ttl_minutes integer DEFAULT 60 NOT NULL;
ALTER TABLE public.email_send_state ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_send_state_pkey' AND conrelid = 'public.email_send_state'::regclass) THEN
    ALTER TABLE public.email_send_state ADD CONSTRAINT email_send_state_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_send_state_id_check' AND conrelid = 'public.email_send_state'::regclass) THEN
    ALTER TABLE public.email_send_state ADD CONSTRAINT email_send_state_id_check CHECK ((id = 1));
  END IF;
END $$;

-- email_signatures
CREATE TABLE IF NOT EXISTS public.email_signatures (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  signature_html text DEFAULT ''::text NOT NULL,
  enabled boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS signature_html text DEFAULT ''::text NOT NULL;
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS enabled boolean DEFAULT true NOT NULL;
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.email_signatures ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_signatures_user_id_key' AND conrelid = 'public.email_signatures'::regclass) THEN
    ALTER TABLE public.email_signatures ADD CONSTRAINT email_signatures_user_id_key UNIQUE (user_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_signatures_pkey' AND conrelid = 'public.email_signatures'::regclass) THEN
    ALTER TABLE public.email_signatures ADD CONSTRAINT email_signatures_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- email_unsubscribe_tokens
CREATE TABLE IF NOT EXISTS public.email_unsubscribe_tokens (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  token text NOT NULL,
  email text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  used_at timestamp with time zone
);
ALTER TABLE public.email_unsubscribe_tokens ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.email_unsubscribe_tokens ADD COLUMN IF NOT EXISTS token text NOT NULL;
ALTER TABLE public.email_unsubscribe_tokens ADD COLUMN IF NOT EXISTS email text NOT NULL;
ALTER TABLE public.email_unsubscribe_tokens ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.email_unsubscribe_tokens ADD COLUMN IF NOT EXISTS used_at timestamp with time zone;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_unsubscribe_tokens_email_key' AND conrelid = 'public.email_unsubscribe_tokens'::regclass) THEN
    ALTER TABLE public.email_unsubscribe_tokens ADD CONSTRAINT email_unsubscribe_tokens_email_key UNIQUE (email);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_unsubscribe_tokens_token_key' AND conrelid = 'public.email_unsubscribe_tokens'::regclass) THEN
    ALTER TABLE public.email_unsubscribe_tokens ADD CONSTRAINT email_unsubscribe_tokens_token_key UNIQUE (token);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_unsubscribe_tokens_pkey' AND conrelid = 'public.email_unsubscribe_tokens'::regclass) THEN
    ALTER TABLE public.email_unsubscribe_tokens ADD CONSTRAINT email_unsubscribe_tokens_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- feira_audit_log
CREATE TABLE IF NOT EXISTS public.feira_audit_log (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  feira_id uuid NOT NULL,
  changed_by uuid NOT NULL,
  change_type text NOT NULL,
  old_data jsonb,
  new_data jsonb,
  changed_at timestamp with time zone DEFAULT now(),
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS feira_id uuid NOT NULL;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS changed_by uuid NOT NULL;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS change_type text NOT NULL;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS old_data jsonb;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS new_data jsonb;
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS changed_at timestamp with time zone DEFAULT now();
ALTER TABLE public.feira_audit_log ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feira_audit_log_pkey' AND conrelid = 'public.feira_audit_log'::regclass) THEN
    ALTER TABLE public.feira_audit_log ADD CONSTRAINT feira_audit_log_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- feiras
CREATE TABLE IF NOT EXISTS public.feiras (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  location text,
  city text,
  state text,
  start_date date,
  end_date date,
  description text,
  website text,
  status text DEFAULT 'planejada'::text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_by uuid,
  segmento text
);
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS location text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS start_date date;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS end_date date;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS website text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS status text DEFAULT 'planejada'::text;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS updated_by uuid;
ALTER TABLE public.feiras ADD COLUMN IF NOT EXISTS segmento text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feiras_name_unique' AND conrelid = 'public.feiras'::regclass) THEN
    ALTER TABLE public.feiras ADD CONSTRAINT feiras_name_unique UNIQUE (name);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feiras_pkey' AND conrelid = 'public.feiras'::regclass) THEN
    ALTER TABLE public.feiras ADD CONSTRAINT feiras_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feiras_status_check' AND conrelid = 'public.feiras'::regclass) THEN
    ALTER TABLE public.feiras ADD CONSTRAINT feiras_status_check CHECK ((status = ANY (ARRAY['planejada'::text, 'confirmada'::text, 'em_andamento'::text, 'concluida'::text, 'cancelada'::text])));
  END IF;
END $$;

-- import_history
CREATE TABLE IF NOT EXISTS public.import_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  import_type text NOT NULL,
  file_name text NOT NULL,
  file_size integer,
  total_rows integer DEFAULT 0 NOT NULL,
  success_count integer DEFAULT 0 NOT NULL,
  error_count integer DEFAULT 0 NOT NULL,
  duplicate_count integer DEFAULT 0 NOT NULL,
  error_details jsonb,
  started_at timestamp with time zone DEFAULT now() NOT NULL,
  completed_at timestamp with time zone,
  status text DEFAULT 'processing'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS import_type text NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS file_name text NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS file_size integer;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS total_rows integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS success_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS error_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS duplicate_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS error_details jsonb;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS started_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS status text DEFAULT 'processing'::text NOT NULL;
ALTER TABLE public.import_history ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'import_history_pkey' AND conrelid = 'public.import_history'::regclass) THEN
    ALTER TABLE public.import_history ADD CONSTRAINT import_history_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- import_progress
CREATE TABLE IF NOT EXISTS public.import_progress (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  session_id text NOT NULL,
  total_rows integer DEFAULT 0 NOT NULL,
  processed_rows integer DEFAULT 0 NOT NULL,
  success_count integer DEFAULT 0 NOT NULL,
  error_count integer DEFAULT 0 NOT NULL,
  duplicate_count integer DEFAULT 0 NOT NULL,
  status text DEFAULT 'processing'::text NOT NULL,
  error_message text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS session_id text NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS total_rows integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS processed_rows integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS success_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS error_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS duplicate_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS status text DEFAULT 'processing'::text NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS error_message text;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.import_progress ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'import_progress_pkey' AND conrelid = 'public.import_progress'::regclass) THEN
    ALTER TABLE public.import_progress ADD CONSTRAINT import_progress_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- loss_reasons
CREATE TABLE IF NOT EXISTS public.loss_reasons (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  reason text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  created_by uuid NOT NULL
);
ALTER TABLE public.loss_reasons ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.loss_reasons ADD COLUMN IF NOT EXISTS reason text NOT NULL;
ALTER TABLE public.loss_reasons ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.loss_reasons ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'loss_reasons_pkey' AND conrelid = 'public.loss_reasons'::regclass) THEN
    ALTER TABLE public.loss_reasons ADD CONSTRAINT loss_reasons_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- products
CREATE TABLE IF NOT EXISTS public.products (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  description text,
  implementation_fee numeric DEFAULT 0 NOT NULL,
  monthly_fee numeric DEFAULT 0 NOT NULL,
  active boolean DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  logo_url text
);
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS implementation_fee numeric DEFAULT 0 NOT NULL;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS monthly_fee numeric DEFAULT 0 NOT NULL;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS active boolean DEFAULT true;
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS logo_url text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'products_pkey' AND conrelid = 'public.products'::regclass) THEN
    ALTER TABLE public.products ADD CONSTRAINT products_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- profiles
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid NOT NULL,
  full_name text NOT NULL,
  email text NOT NULL,
  avatar_url text,
  phone text,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  is_deleted boolean DEFAULT false
);
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS id uuid NOT NULL;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS full_name text NOT NULL;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS email text NOT NULL;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS avatar_url text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS is_deleted boolean DEFAULT false;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_pkey' AND conrelid = 'public.profiles'::regclass) THEN
    ALTER TABLE public.profiles ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- proposal_templates
CREATE TABLE IF NOT EXISTS public.proposal_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  description text,
  category text DEFAULT 'geral'::text,
  thumbnail_color text DEFAULT '#22c55e'::text,
  blocks jsonb DEFAULT '[]'::jsonb NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  is_default boolean DEFAULT false NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS category text DEFAULT 'geral'::text;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS thumbnail_color text DEFAULT '#22c55e'::text;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS blocks jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS is_active boolean DEFAULT true NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS is_default boolean DEFAULT false NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposal_templates ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_templates_pkey' AND conrelid = 'public.proposal_templates'::regclass) THEN
    ALTER TABLE public.proposal_templates ADD CONSTRAINT proposal_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- prospect_transfer_requests
CREATE TABLE IF NOT EXISTS public.prospect_transfer_requests (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  requester_id uuid NOT NULL,
  owner_id uuid NOT NULL,
  status text DEFAULT 'pending'::text NOT NULL,
  request_message text,
  response_message text,
  responded_by uuid,
  responded_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS requester_id uuid NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS owner_id uuid NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS status text DEFAULT 'pending'::text NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS request_message text;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS response_message text;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS responded_by uuid;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS responded_at timestamp with time zone;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.prospect_transfer_requests ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_transfer_requests_pkey' AND conrelid = 'public.prospect_transfer_requests'::regclass) THEN
    ALTER TABLE public.prospect_transfer_requests ADD CONSTRAINT prospect_transfer_requests_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_transfer_requests_status_check' AND conrelid = 'public.prospect_transfer_requests'::regclass) THEN
    ALTER TABLE public.prospect_transfer_requests ADD CONSTRAINT prospect_transfer_requests_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text])));
  END IF;
END $$;

-- radar_sync_history
CREATE TABLE IF NOT EXISTS public.radar_sync_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  source text NOT NULL,
  sync_started_at timestamp with time zone NOT NULL,
  sync_completed_at timestamp with time zone,
  status text NOT NULL,
  leads_found integer DEFAULT 0,
  leads_new integer DEFAULT 0,
  leads_updated integer DEFAULT 0,
  error_message text,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS source text NOT NULL;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS sync_started_at timestamp with time zone NOT NULL;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS sync_completed_at timestamp with time zone;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS status text NOT NULL;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS leads_found integer DEFAULT 0;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS leads_new integer DEFAULT 0;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS leads_updated integer DEFAULT 0;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS error_message text;
ALTER TABLE public.radar_sync_history ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'radar_sync_history_pkey' AND conrelid = 'public.radar_sync_history'::regclass) THEN
    ALTER TABLE public.radar_sync_history ADD CONSTRAINT radar_sync_history_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- suppressed_emails
CREATE TABLE IF NOT EXISTS public.suppressed_emails (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  email text NOT NULL,
  reason text NOT NULL,
  metadata jsonb,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.suppressed_emails ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.suppressed_emails ADD COLUMN IF NOT EXISTS email text NOT NULL;
ALTER TABLE public.suppressed_emails ADD COLUMN IF NOT EXISTS reason text NOT NULL;
ALTER TABLE public.suppressed_emails ADD COLUMN IF NOT EXISTS metadata jsonb;
ALTER TABLE public.suppressed_emails ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'suppressed_emails_email_key' AND conrelid = 'public.suppressed_emails'::regclass) THEN
    ALTER TABLE public.suppressed_emails ADD CONSTRAINT suppressed_emails_email_key UNIQUE (email);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'suppressed_emails_pkey' AND conrelid = 'public.suppressed_emails'::regclass) THEN
    ALTER TABLE public.suppressed_emails ADD CONSTRAINT suppressed_emails_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'suppressed_emails_reason_check' AND conrelid = 'public.suppressed_emails'::regclass) THEN
    ALTER TABLE public.suppressed_emails ADD CONSTRAINT suppressed_emails_reason_check CHECK ((reason = ANY (ARRAY['unsubscribe'::text, 'bounce'::text, 'complaint'::text])));
  END IF;
END $$;

-- task_message_templates
CREATE TABLE IF NOT EXISTS public.task_message_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  task_type text NOT NULL,
  message text NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  usage_count integer DEFAULT 0 NOT NULL,
  is_personal boolean DEFAULT false NOT NULL
);
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS task_type text NOT NULL;
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS message text NOT NULL;
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS usage_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.task_message_templates ADD COLUMN IF NOT EXISTS is_personal boolean DEFAULT false NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_message_templates_pkey' AND conrelid = 'public.task_message_templates'::regclass) THEN
    ALTER TABLE public.task_message_templates ADD CONSTRAINT task_message_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- task_templates
CREATE TABLE IF NOT EXISTS public.task_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  task_type text NOT NULL,
  priority text DEFAULT 'medium'::text NOT NULL,
  description text,
  is_global boolean DEFAULT false NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  category text DEFAULT 'geral'::text
);
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS task_type text NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS priority text DEFAULT 'medium'::text NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS is_global boolean DEFAULT false NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_templates ADD COLUMN IF NOT EXISTS category text DEFAULT 'geral'::text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_templates_pkey' AND conrelid = 'public.task_templates'::regclass) THEN
    ALTER TABLE public.task_templates ADD CONSTRAINT task_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- user_sessions
CREATE TABLE IF NOT EXISTS public.user_sessions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  started_at timestamp with time zone DEFAULT now() NOT NULL,
  last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
  ended_at timestamp with time zone,
  duration_seconds integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS started_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS last_seen_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS ended_at timestamp with time zone;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS duration_seconds integer DEFAULT 0 NOT NULL;
ALTER TABLE public.user_sessions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_sessions_pkey' AND conrelid = 'public.user_sessions'::regclass) THEN
    ALTER TABLE public.user_sessions ADD CONSTRAINT user_sessions_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- zoho_user_tokens
CREATE TABLE IF NOT EXISTS public.zoho_user_tokens (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  data_center text DEFAULT 'com'::text NOT NULL,
  access_token text NOT NULL,
  refresh_token text NOT NULL,
  expires_at timestamp with time zone NOT NULL,
  zoho_account_id text,
  zoho_email text,
  primary_calendar_id text,
  scopes text,
  last_sync_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  last_inbox_check_at timestamp with time zone
);
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS data_center text DEFAULT 'com'::text NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS access_token text NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS refresh_token text NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS expires_at timestamp with time zone NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS zoho_account_id text;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS zoho_email text;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS primary_calendar_id text;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS scopes text;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS last_sync_at timestamp with time zone;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.zoho_user_tokens ADD COLUMN IF NOT EXISTS last_inbox_check_at timestamp with time zone;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'zoho_user_tokens_user_id_key' AND conrelid = 'public.zoho_user_tokens'::regclass) THEN
    ALTER TABLE public.zoho_user_tokens ADD CONSTRAINT zoho_user_tokens_user_id_key UNIQUE (user_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'zoho_user_tokens_pkey' AND conrelid = 'public.zoho_user_tokens'::regclass) THEN
    ALTER TABLE public.zoho_user_tokens ADD CONSTRAINT zoho_user_tokens_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- campaign_task_templates
CREATE TABLE IF NOT EXISTS public.campaign_task_templates (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  campaign_id uuid NOT NULL,
  title text NOT NULL,
  description text,
  task_type text DEFAULT 'Ligação'::text NOT NULL,
  priority text DEFAULT 'media'::text NOT NULL,
  display_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  instructions text,
  start_date date,
  end_date date
);
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS campaign_id uuid NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS task_type text DEFAULT 'Ligação'::text NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS priority text DEFAULT 'media'::text NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS display_order integer DEFAULT 0 NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS instructions text;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS start_date date;
ALTER TABLE public.campaign_task_templates ADD COLUMN IF NOT EXISTS end_date date;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'campaign_task_templates_pkey' AND conrelid = 'public.campaign_task_templates'::regclass) THEN
    ALTER TABLE public.campaign_task_templates ADD CONSTRAINT campaign_task_templates_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- clients
CREATE TABLE IF NOT EXISTS public.clients (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  cnpj text NOT NULL,
  company_name text NOT NULL,
  trade_name text,
  email text,
  phone text,
  address text,
  city text,
  state text,
  zip_code text,
  created_by uuid,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  segment text,
  share_capital numeric(15,2),
  legal_nature text,
  registration_status text,
  foundation_date date,
  company_size text,
  region text,
  competitors text,
  distributor text,
  services text,
  rating integer,
  cnae_principal text,
  cnae_description text,
  website text
);
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS cnpj text NOT NULL;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS company_name text NOT NULL;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS trade_name text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS address text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS zip_code text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS created_by uuid;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS segment text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS share_capital numeric(15,2);
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS legal_nature text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS registration_status text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS foundation_date date;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS company_size text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS region text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS competitors text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS distributor text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS services text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS rating integer;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS cnae_principal text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS cnae_description text;
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS website text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clients_cnpj_key' AND conrelid = 'public.clients'::regclass) THEN
    ALTER TABLE public.clients ADD CONSTRAINT clients_cnpj_key UNIQUE (cnpj);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clients_pkey' AND conrelid = 'public.clients'::regclass) THEN
    ALTER TABLE public.clients ADD CONSTRAINT clients_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clients_rating_check' AND conrelid = 'public.clients'::regclass) THEN
    ALTER TABLE public.clients ADD CONSTRAINT clients_rating_check CHECK (((rating >= 1) AND (rating <= 5)));
  END IF;
END $$;

-- contracts
CREATE TABLE IF NOT EXISTS public.contracts (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  template_id uuid,
  opportunity_id uuid NOT NULL,
  client_id uuid NOT NULL,
  created_by uuid NOT NULL,
  title text NOT NULL,
  blocks jsonb DEFAULT '[]'::jsonb NOT NULL,
  variables jsonb DEFAULT '{}'::jsonb NOT NULL,
  status text DEFAULT 'draft'::text NOT NULL,
  version integer DEFAULT 1 NOT NULL,
  parent_contract_id uuid,
  share_token uuid DEFAULT gen_random_uuid() NOT NULL,
  pdf_url text,
  sent_at timestamp with time zone,
  finalized_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS template_id uuid;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS blocks jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS variables jsonb DEFAULT '{}'::jsonb NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS status text DEFAULT 'draft'::text NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS version integer DEFAULT 1 NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS parent_contract_id uuid;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS share_token uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS pdf_url text;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS sent_at timestamp with time zone;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS finalized_at timestamp with time zone;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.contracts ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contracts_share_token_key' AND conrelid = 'public.contracts'::regclass) THEN
    ALTER TABLE public.contracts ADD CONSTRAINT contracts_share_token_key UNIQUE (share_token);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contracts_pkey' AND conrelid = 'public.contracts'::regclass) THEN
    ALTER TABLE public.contracts ADD CONSTRAINT contracts_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contracts_status_check' AND conrelid = 'public.contracts'::regclass) THEN
    ALTER TABLE public.contracts ADD CONSTRAINT contracts_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'sent'::text, 'under_negotiation'::text, 'approved'::text, 'final'::text, 'cancelled'::text])));
  END IF;
END $$;

-- diagnostic_roles
CREATE TABLE IF NOT EXISTS public.diagnostic_roles (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  role_key text NOT NULL,
  label text NOT NULL,
  description text,
  icon text DEFAULT 'FileSearch'::text,
  display_order integer DEFAULT 0,
  is_active boolean DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  created_by uuid
);
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS role_key text NOT NULL;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS label text NOT NULL;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS icon text DEFAULT 'FileSearch'::text;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS display_order integer DEFAULT 0;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS is_active boolean DEFAULT true;
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.diagnostic_roles ADD COLUMN IF NOT EXISTS created_by uuid;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_roles_role_key_key' AND conrelid = 'public.diagnostic_roles'::regclass) THEN
    ALTER TABLE public.diagnostic_roles ADD CONSTRAINT diagnostic_roles_role_key_key UNIQUE (role_key);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_roles_pkey' AND conrelid = 'public.diagnostic_roles'::regclass) THEN
    ALTER TABLE public.diagnostic_roles ADD CONSTRAINT diagnostic_roles_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- goals
CREATE TABLE IF NOT EXISTS public.goals (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text,
  goal_type goal_type NOT NULL,
  target_value numeric(15,2) NOT NULL,
  start_date date NOT NULL,
  end_date date NOT NULL,
  assigned_to uuid,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  period text DEFAULT 'mensal'::text NOT NULL,
  task_type_filter text,
  activity_type_filter text
);
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS goal_type goal_type NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS target_value numeric(15,2) NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS start_date date NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS end_date date NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS assigned_to uuid;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS period text DEFAULT 'mensal'::text NOT NULL;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS task_type_filter text;
ALTER TABLE public.goals ADD COLUMN IF NOT EXISTS activity_type_filter text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'goals_pkey' AND conrelid = 'public.goals'::regclass) THEN
    ALTER TABLE public.goals ADD CONSTRAINT goals_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'goals_period_check' AND conrelid = 'public.goals'::regclass) THEN
    ALTER TABLE public.goals ADD CONSTRAINT goals_period_check CHECK ((period = ANY (ARRAY['mensal'::text, 'semestral'::text, 'anual'::text])));
  END IF;
END $$;

-- indicadores_fundo
CREATE TABLE IF NOT EXISTS public.indicadores_fundo (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  mes_referencia date NOT NULL,
  vendas numeric DEFAULT 0,
  leads_novos_qualificados integer DEFAULT 0,
  propostas_enviadas integer DEFAULT 0,
  leads_negociacao integer DEFAULT 0,
  contratos_assinados integer DEFAULT 0,
  venda_na_base numeric DEFAULT 0,
  gasto_midia numeric DEFAULT 0,
  custo_comercial numeric DEFAULT 0,
  cac numeric GENERATED ALWAYS AS (
CASE
    WHEN (contratos_assinados > 0) THEN ((gasto_midia + custo_comercial) / (contratos_assinados)::numeric)
    ELSE (0)::numeric
END) STORED,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  created_by uuid
);
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS mes_referencia date NOT NULL;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS vendas numeric DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS leads_novos_qualificados integer DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS propostas_enviadas integer DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS leads_negociacao integer DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS contratos_assinados integer DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS venda_na_base numeric DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS gasto_midia numeric DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS custo_comercial numeric DEFAULT 0;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS cac numeric GENERATED ALWAYS AS (
CASE
    WHEN (contratos_assinados > 0) THEN ((gasto_midia + custo_comercial) / (contratos_assinados)::numeric)
    ELSE (0)::numeric
END) STORED;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.indicadores_fundo ADD COLUMN IF NOT EXISTS created_by uuid;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'indicadores_fundo_mes_referencia_key' AND conrelid = 'public.indicadores_fundo'::regclass) THEN
    ALTER TABLE public.indicadores_fundo ADD CONSTRAINT indicadores_fundo_mes_referencia_key UNIQUE (mes_referencia);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'indicadores_fundo_pkey' AND conrelid = 'public.indicadores_fundo'::regclass) THEN
    ALTER TABLE public.indicadores_fundo ADD CONSTRAINT indicadores_fundo_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- knowledge_base
CREATE TABLE IF NOT EXISTS public.knowledge_base (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  content text NOT NULL,
  category text NOT NULL,
  type text NOT NULL,
  url text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  updated_by uuid,
  tags text[] DEFAULT '{}'::text[]
);
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS content text NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS category text NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS type text NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS url text;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS updated_by uuid;
ALTER TABLE public.knowledge_base ADD COLUMN IF NOT EXISTS tags text[] DEFAULT '{}'::text[];
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_pkey' AND conrelid = 'public.knowledge_base'::regclass) THEN
    ALTER TABLE public.knowledge_base ADD CONSTRAINT knowledge_base_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_type_check' AND conrelid = 'public.knowledge_base'::regclass) THEN
    ALTER TABLE public.knowledge_base ADD CONSTRAINT knowledge_base_type_check CHECK ((type = ANY (ARRAY['article'::text, 'video'::text, 'link'::text])));
  END IF;
END $$;

-- market_intelligence_searches
CREATE TABLE IF NOT EXISTS public.market_intelligence_searches (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  search_terms text[] NOT NULL,
  total_value_12m numeric,
  total_value_24m numeric,
  total_quantity_12m integer,
  total_quantity_24m integer,
  competitors jsonb,
  sample_contracts jsonb,
  ai_analysis text,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS search_terms text[] NOT NULL;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS total_value_12m numeric;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS total_value_24m numeric;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS total_quantity_12m integer;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS total_quantity_24m integer;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS competitors jsonb;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS sample_contracts jsonb;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS ai_analysis text;
ALTER TABLE public.market_intelligence_searches ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'market_intelligence_searches_pkey' AND conrelid = 'public.market_intelligence_searches'::regclass) THEN
    ALTER TABLE public.market_intelligence_searches ADD CONSTRAINT market_intelligence_searches_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- proposals
CREATE TABLE IF NOT EXISTS public.proposals (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  opportunity_id uuid NOT NULL,
  client_id uuid NOT NULL,
  template_id uuid,
  title text NOT NULL,
  blocks jsonb DEFAULT '[]'::jsonb NOT NULL,
  variables jsonb DEFAULT '{}'::jsonb NOT NULL,
  share_token uuid DEFAULT gen_random_uuid() NOT NULL,
  status text DEFAULT 'draft'::text NOT NULL,
  total_value numeric DEFAULT 0,
  monthly_value numeric DEFAULT 0,
  implementation_value numeric DEFAULT 0,
  validity_days integer DEFAULT 30,
  pdf_url text,
  sent_at timestamp with time zone,
  viewed_at timestamp with time zone,
  view_count integer DEFAULT 0 NOT NULL,
  accepted_at timestamp with time zone,
  rejected_at timestamp with time zone,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  expires_at timestamp with time zone,
  is_locked boolean DEFAULT false NOT NULL,
  version integer DEFAULT 1 NOT NULL,
  engagement_score integer DEFAULT 0 NOT NULL,
  unique_visitors integer DEFAULT 0 NOT NULL,
  total_time_ms bigint DEFAULT 0 NOT NULL,
  template_key text,
  sections jsonb DEFAULT '[]'::jsonb,
  theme jsonb DEFAULT '{}'::jsonb,
  tracking jsonb DEFAULT '{}'::jsonb
);
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS template_id uuid;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS blocks jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS variables jsonb DEFAULT '{}'::jsonb NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS share_token uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS status text DEFAULT 'draft'::text NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS total_value numeric DEFAULT 0;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS monthly_value numeric DEFAULT 0;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS implementation_value numeric DEFAULT 0;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS validity_days integer DEFAULT 30;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS pdf_url text;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS sent_at timestamp with time zone;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS viewed_at timestamp with time zone;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS view_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS accepted_at timestamp with time zone;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS rejected_at timestamp with time zone;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS expires_at timestamp with time zone;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS is_locked boolean DEFAULT false NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS version integer DEFAULT 1 NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS engagement_score integer DEFAULT 0 NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS unique_visitors integer DEFAULT 0 NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS total_time_ms bigint DEFAULT 0 NOT NULL;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS template_key text;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS sections jsonb DEFAULT '[]'::jsonb;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS theme jsonb DEFAULT '{}'::jsonb;
ALTER TABLE public.proposals ADD COLUMN IF NOT EXISTS tracking jsonb DEFAULT '{}'::jsonb;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposals_share_token_key' AND conrelid = 'public.proposals'::regclass) THEN
    ALTER TABLE public.proposals ADD CONSTRAINT proposals_share_token_key UNIQUE (share_token);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposals_pkey' AND conrelid = 'public.proposals'::regclass) THEN
    ALTER TABLE public.proposals ADD CONSTRAINT proposals_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- radar_leads
CREATE TABLE IF NOT EXISTS public.radar_leads (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  cnpj text NOT NULL,
  company_name text NOT NULL,
  trade_name text,
  source text NOT NULL,
  source_data jsonb,
  email text,
  phone text,
  city text,
  state text,
  segment text,
  contract_value numeric,
  contract_date date,
  status text DEFAULT 'novo'::text,
  assigned_to uuid,
  notes text,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  last_sync_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS cnpj text NOT NULL;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS company_name text NOT NULL;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS trade_name text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS source text NOT NULL;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS source_data jsonb;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS segment text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS contract_value numeric;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS contract_date date;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS status text DEFAULT 'novo'::text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS assigned_to uuid;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS notes text;
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.radar_leads ADD COLUMN IF NOT EXISTS last_sync_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'radar_leads_pkey' AND conrelid = 'public.radar_leads'::regclass) THEN
    ALTER TABLE public.radar_leads ADD CONSTRAINT radar_leads_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- user_roles
CREATE TABLE IF NOT EXISTS public.user_roles (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  role app_role DEFAULT 'vendedor'::app_role NOT NULL,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.user_roles ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.user_roles ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.user_roles ADD COLUMN IF NOT EXISTS role app_role DEFAULT 'vendedor'::app_role NOT NULL;
ALTER TABLE public.user_roles ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_roles_user_id_role_key' AND conrelid = 'public.user_roles'::regclass) THEN
    ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_id_role_key UNIQUE (user_id, role);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_roles_pkey' AND conrelid = 'public.user_roles'::regclass) THEN
    ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- client_campaigns
CREATE TABLE IF NOT EXISTS public.client_campaigns (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  linked_by uuid NOT NULL,
  started_at timestamp with time zone DEFAULT now() NOT NULL,
  status text DEFAULT 'active'::text NOT NULL,
  completed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS campaign_id uuid NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS linked_by uuid NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS started_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS status text DEFAULT 'active'::text NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.client_campaigns ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_campaigns_client_id_campaign_id_key' AND conrelid = 'public.client_campaigns'::regclass) THEN
    ALTER TABLE public.client_campaigns ADD CONSTRAINT client_campaigns_client_id_campaign_id_key UNIQUE (client_id, campaign_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_campaigns_pkey' AND conrelid = 'public.client_campaigns'::regclass) THEN
    ALTER TABLE public.client_campaigns ADD CONSTRAINT client_campaigns_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- client_feiras
CREATE TABLE IF NOT EXISTS public.client_feiras (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  feira_id uuid NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  notes text,
  visited boolean DEFAULT false,
  visited_at timestamp with time zone,
  visited_by uuid
);
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS feira_id uuid NOT NULL;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS notes text;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS visited boolean DEFAULT false;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS visited_at timestamp with time zone;
ALTER TABLE public.client_feiras ADD COLUMN IF NOT EXISTS visited_by uuid;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_client_id_feira_id_key' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_client_id_feira_id_key UNIQUE (client_id, feira_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_pkey' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- client_notes
CREATE TABLE IF NOT EXISTS public.client_notes (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  user_id uuid NOT NULL,
  note text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS note text NOT NULL;
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.client_notes ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_notes_pkey' AND conrelid = 'public.client_notes'::regclass) THEN
    ALTER TABLE public.client_notes ADD CONSTRAINT client_notes_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- contacts
CREATE TABLE IF NOT EXISTS public.contacts (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  name text NOT NULL,
  role text,
  email text,
  phone text,
  mobile text,
  is_primary boolean DEFAULT false,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  rating integer,
  linkedin text
);
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS role text;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS mobile text;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS is_primary boolean DEFAULT false;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS rating integer;
ALTER TABLE public.contacts ADD COLUMN IF NOT EXISTS linkedin text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contacts_pkey' AND conrelid = 'public.contacts'::regclass) THEN
    ALTER TABLE public.contacts ADD CONSTRAINT contacts_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contacts_rating_check' AND conrelid = 'public.contacts'::regclass) THEN
    ALTER TABLE public.contacts ADD CONSTRAINT contacts_rating_check CHECK (((rating >= 1) AND (rating <= 5)));
  END IF;
END $$;

-- contract_clause_revisions
CREATE TABLE IF NOT EXISTS public.contract_clause_revisions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  contract_id uuid NOT NULL,
  requested_by uuid NOT NULL,
  prospect_input text,
  attachment_url text,
  attachment_name text,
  extracted_changes jsonb DEFAULT '[]'::jsonb,
  status text DEFAULT 'pending_extraction'::text NOT NULL,
  notes text,
  submitted_at timestamp with time zone DEFAULT now() NOT NULL,
  reviewed_at timestamp with time zone,
  reviewed_by uuid,
  admin_summary text,
  negotiation_docx_url text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS contract_id uuid NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS requested_by uuid NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS prospect_input text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS attachment_url text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS attachment_name text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS extracted_changes jsonb DEFAULT '[]'::jsonb;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS status text DEFAULT 'pending_extraction'::text NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS notes text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS submitted_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS reviewed_at timestamp with time zone;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS reviewed_by uuid;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS admin_summary text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS negotiation_docx_url text;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.contract_clause_revisions ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_clause_revisions_pkey' AND conrelid = 'public.contract_clause_revisions'::regclass) THEN
    ALTER TABLE public.contract_clause_revisions ADD CONSTRAINT contract_clause_revisions_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clause_revisions_status_check' AND conrelid = 'public.contract_clause_revisions'::regclass) THEN
    ALTER TABLE public.contract_clause_revisions ADD CONSTRAINT clause_revisions_status_check CHECK ((status = ANY (ARRAY['pending_extraction'::text, 'pending_admin_review'::text, 'reviewed'::text, 'final_consolidated'::text, 'cancelled'::text])));
  END IF;
END $$;

-- diagnostic_questions
CREATE TABLE IF NOT EXISTS public.diagnostic_questions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  role_id uuid NOT NULL,
  question_text text NOT NULL,
  multi_select boolean DEFAULT false,
  display_order integer DEFAULT 0,
  is_active boolean DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  created_by uuid
);
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS role_id uuid NOT NULL;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS question_text text NOT NULL;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS multi_select boolean DEFAULT false;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS display_order integer DEFAULT 0;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS is_active boolean DEFAULT true;
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.diagnostic_questions ADD COLUMN IF NOT EXISTS created_by uuid;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_questions_pkey' AND conrelid = 'public.diagnostic_questions'::regclass) THEN
    ALTER TABLE public.diagnostic_questions ADD CONSTRAINT diagnostic_questions_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- knowledge_base_comments
CREATE TABLE IF NOT EXISTS public.knowledge_base_comments (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  knowledge_base_id uuid NOT NULL,
  user_id uuid NOT NULL,
  comment text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS knowledge_base_id uuid NOT NULL;
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS comment text NOT NULL;
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.knowledge_base_comments ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_comments_pkey' AND conrelid = 'public.knowledge_base_comments'::regclass) THEN
    ALTER TABLE public.knowledge_base_comments ADD CONSTRAINT knowledge_base_comments_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- knowledge_base_favorites
CREATE TABLE IF NOT EXISTS public.knowledge_base_favorites (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  knowledge_base_id uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.knowledge_base_favorites ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.knowledge_base_favorites ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.knowledge_base_favorites ADD COLUMN IF NOT EXISTS knowledge_base_id uuid NOT NULL;
ALTER TABLE public.knowledge_base_favorites ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_favorites_user_id_knowledge_base_id_key' AND conrelid = 'public.knowledge_base_favorites'::regclass) THEN
    ALTER TABLE public.knowledge_base_favorites ADD CONSTRAINT knowledge_base_favorites_user_id_knowledge_base_id_key UNIQUE (user_id, knowledge_base_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_favorites_pkey' AND conrelid = 'public.knowledge_base_favorites'::regclass) THEN
    ALTER TABLE public.knowledge_base_favorites ADD CONSTRAINT knowledge_base_favorites_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- knowledge_base_history
CREATE TABLE IF NOT EXISTS public.knowledge_base_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  knowledge_base_id uuid NOT NULL,
  title text NOT NULL,
  content text NOT NULL,
  category text NOT NULL,
  type text NOT NULL,
  url text,
  changed_by uuid NOT NULL,
  changed_at timestamp with time zone DEFAULT now() NOT NULL,
  change_type text NOT NULL,
  old_data jsonb,
  new_data jsonb
);
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS knowledge_base_id uuid NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS content text NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS category text NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS type text NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS url text;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS changed_by uuid NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS changed_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS change_type text NOT NULL;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS old_data jsonb;
ALTER TABLE public.knowledge_base_history ADD COLUMN IF NOT EXISTS new_data jsonb;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_history_pkey' AND conrelid = 'public.knowledge_base_history'::regclass) THEN
    ALTER TABLE public.knowledge_base_history ADD CONSTRAINT knowledge_base_history_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_history_change_type_check' AND conrelid = 'public.knowledge_base_history'::regclass) THEN
    ALTER TABLE public.knowledge_base_history ADD CONSTRAINT knowledge_base_history_change_type_check CHECK ((change_type = ANY (ARRAY['created'::text, 'updated'::text])));
  END IF;
END $$;

-- opportunities
CREATE TABLE IF NOT EXISTS public.opportunities (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  title text NOT NULL,
  description text,
  value numeric(15,2),
  status opportunity_status DEFAULT 'lead'::opportunity_status,
  probability integer DEFAULT 0,
  expected_close_date date,
  assigned_to uuid,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  product_id uuid,
  implementation_value numeric,
  monthly_value numeric,
  business_type business_type DEFAULT 'cliente_novo'::business_type,
  loss_reason_id uuid,
  close_cycle_days integer,
  charge_commission boolean DEFAULT false,
  billing_type text DEFAULT 'recorrente'::text,
  commission_percentage numeric DEFAULT 0,
  has_negotiated_fees boolean DEFAULT false,
  negotiated_fee_values jsonb DEFAULT '[]'::jsonb,
  negotiated_fee_average numeric
);
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS value numeric(15,2);
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS status opportunity_status DEFAULT 'lead'::opportunity_status;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS probability integer DEFAULT 0;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS expected_close_date date;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS assigned_to uuid;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS product_id uuid;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS implementation_value numeric;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS monthly_value numeric;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS business_type business_type DEFAULT 'cliente_novo'::business_type;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS loss_reason_id uuid;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS close_cycle_days integer;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS charge_commission boolean DEFAULT false;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS billing_type text DEFAULT 'recorrente'::text;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS commission_percentage numeric DEFAULT 0;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS has_negotiated_fees boolean DEFAULT false;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS negotiated_fee_values jsonb DEFAULT '[]'::jsonb;
ALTER TABLE public.opportunities ADD COLUMN IF NOT EXISTS negotiated_fee_average numeric;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_pkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_billing_type_check' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_billing_type_check CHECK ((billing_type = ANY (ARRAY['pontual'::text, 'recorrente'::text])));
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_probability_check' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_probability_check CHECK (((probability >= 0) AND (probability <= 100)));
  END IF;
END $$;

-- proposal_events
CREATE TABLE IF NOT EXISTS public.proposal_events (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  proposal_id uuid NOT NULL,
  visitor_id uuid NOT NULL,
  event_type text NOT NULL,
  section_id text,
  duration_ms integer DEFAULT 0,
  metadata jsonb DEFAULT '{}'::jsonb,
  ip inet,
  user_agent text,
  country text,
  city text,
  device text,
  browser text,
  recipient_id uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS proposal_id uuid NOT NULL;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS visitor_id uuid NOT NULL;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS event_type text NOT NULL;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS section_id text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS duration_ms integer DEFAULT 0;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS metadata jsonb DEFAULT '{}'::jsonb;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS ip inet;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS user_agent text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS country text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS device text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS browser text;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS recipient_id uuid;
ALTER TABLE public.proposal_events ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_events_pkey' AND conrelid = 'public.proposal_events'::regclass) THEN
    ALTER TABLE public.proposal_events ADD CONSTRAINT proposal_events_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_events_event_type_check' AND conrelid = 'public.proposal_events'::regclass) THEN
    ALTER TABLE public.proposal_events ADD CONSTRAINT proposal_events_event_type_check CHECK ((event_type = ANY (ARRAY['open'::text, 'section_view'::text, 'cta_click'::text, 'download'::text, 'share'::text, 'pricing_view'::text, 'heartbeat'::text, 'invite_sent'::text])));
  END IF;
END $$;

-- proposal_recipients
CREATE TABLE IF NOT EXISTS public.proposal_recipients (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  proposal_id uuid NOT NULL,
  name text NOT NULL,
  email text,
  role text,
  status text DEFAULT 'pending'::text NOT NULL,
  last_viewed_at timestamp with time zone,
  view_count integer DEFAULT 0 NOT NULL,
  total_time_ms bigint DEFAULT 0 NOT NULL,
  engagement_score integer DEFAULT 0 NOT NULL,
  notes text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  invited_at timestamp with time zone,
  invite_count integer DEFAULT 0 NOT NULL
);
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS proposal_id uuid NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS name text NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS role text;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS status text DEFAULT 'pending'::text NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS last_viewed_at timestamp with time zone;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS view_count integer DEFAULT 0 NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS total_time_ms bigint DEFAULT 0 NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS engagement_score integer DEFAULT 0 NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS notes text;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS invited_at timestamp with time zone;
ALTER TABLE public.proposal_recipients ADD COLUMN IF NOT EXISTS invite_count integer DEFAULT 0 NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_recipients_pkey' AND conrelid = 'public.proposal_recipients'::regclass) THEN
    ALTER TABLE public.proposal_recipients ADD CONSTRAINT proposal_recipients_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- proposal_versions
CREATE TABLE IF NOT EXISTS public.proposal_versions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  proposal_id uuid NOT NULL,
  version integer NOT NULL,
  title text NOT NULL,
  blocks jsonb DEFAULT '[]'::jsonb NOT NULL,
  variables jsonb DEFAULT '{}'::jsonb NOT NULL,
  total_value numeric DEFAULT 0,
  monthly_value numeric DEFAULT 0,
  implementation_value numeric DEFAULT 0,
  validity_days integer DEFAULT 30,
  snapshot_reason text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS proposal_id uuid NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS version integer NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS blocks jsonb DEFAULT '[]'::jsonb NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS variables jsonb DEFAULT '{}'::jsonb NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS total_value numeric DEFAULT 0;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS monthly_value numeric DEFAULT 0;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS implementation_value numeric DEFAULT 0;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS validity_days integer DEFAULT 30;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS snapshot_reason text;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.proposal_versions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_versions_proposal_id_version_key' AND conrelid = 'public.proposal_versions'::regclass) THEN
    ALTER TABLE public.proposal_versions ADD CONSTRAINT proposal_versions_proposal_id_version_key UNIQUE (proposal_id, version);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_versions_pkey' AND conrelid = 'public.proposal_versions'::regclass) THEN
    ALTER TABLE public.proposal_versions ADD CONSTRAINT proposal_versions_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- proposal_views
CREATE TABLE IF NOT EXISTS public.proposal_views (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  proposal_id uuid NOT NULL,
  visitor_id uuid NOT NULL,
  first_view_at timestamp with time zone DEFAULT now() NOT NULL,
  last_view_at timestamp with time zone DEFAULT now() NOT NULL,
  view_count integer DEFAULT 1 NOT NULL,
  total_time_ms bigint DEFAULT 0 NOT NULL,
  country text,
  city text,
  device text,
  browser text
);
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS proposal_id uuid NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS visitor_id uuid NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS first_view_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS last_view_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS view_count integer DEFAULT 1 NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS total_time_ms bigint DEFAULT 0 NOT NULL;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS country text;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS device text;
ALTER TABLE public.proposal_views ADD COLUMN IF NOT EXISTS browser text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_views_proposal_id_visitor_id_key' AND conrelid = 'public.proposal_views'::regclass) THEN
    ALTER TABLE public.proposal_views ADD CONSTRAINT proposal_views_proposal_id_visitor_id_key UNIQUE (proposal_id, visitor_id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_views_pkey' AND conrelid = 'public.proposal_views'::regclass) THEN
    ALTER TABLE public.proposal_views ADD CONSTRAINT proposal_views_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- prospect_ai_analyses
CREATE TABLE IF NOT EXISTS public.prospect_ai_analyses (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  analysis text NOT NULL,
  opportunities_count integer DEFAULT 0,
  tasks_count integer DEFAULT 0,
  contacts_count integer DEFAULT 0,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS analysis text NOT NULL;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS opportunities_count integer DEFAULT 0;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS tasks_count integer DEFAULT 0;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS contacts_count integer DEFAULT 0;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.prospect_ai_analyses ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_ai_analyses_pkey' AND conrelid = 'public.prospect_ai_analyses'::regclass) THEN
    ALTER TABLE public.prospect_ai_analyses ADD CONSTRAINT prospect_ai_analyses_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- prospect_diagnostics
CREATE TABLE IF NOT EXISTS public.prospect_diagnostics (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_id uuid NOT NULL,
  created_by uuid NOT NULL,
  contact_role text NOT NULL,
  status text DEFAULT 'in_progress'::text NOT NULL,
  ai_analysis text,
  pdf_url text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  completed_at timestamp with time zone
);
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS client_id uuid NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS contact_role text NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS status text DEFAULT 'in_progress'::text NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS ai_analysis text;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS pdf_url text;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.prospect_diagnostics ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_diagnostics_pkey' AND conrelid = 'public.prospect_diagnostics'::regclass) THEN
    ALTER TABLE public.prospect_diagnostics ADD CONSTRAINT prospect_diagnostics_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- client_feira_photos
CREATE TABLE IF NOT EXISTS public.client_feira_photos (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  client_feira_id uuid NOT NULL,
  photo_url text NOT NULL,
  uploaded_by uuid NOT NULL,
  uploaded_at timestamp with time zone DEFAULT now(),
  notes text
);
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS client_feira_id uuid NOT NULL;
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS photo_url text NOT NULL;
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS uploaded_by uuid NOT NULL;
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS uploaded_at timestamp with time zone DEFAULT now();
ALTER TABLE public.client_feira_photos ADD COLUMN IF NOT EXISTS notes text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feira_photos_pkey' AND conrelid = 'public.client_feira_photos'::regclass) THEN
    ALTER TABLE public.client_feira_photos ADD CONSTRAINT client_feira_photos_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- contract_clause_decisions
CREATE TABLE IF NOT EXISTS public.contract_clause_decisions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  revision_id uuid NOT NULL,
  clause_reference text NOT NULL,
  original_text text,
  proposed_change text NOT NULL,
  decision text,
  admin_comment text,
  counter_text text,
  decided_at timestamp with time zone,
  decided_by uuid,
  position integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS revision_id uuid NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS clause_reference text NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS original_text text;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS proposed_change text NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS decision text;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS admin_comment text;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS counter_text text;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS decided_at timestamp with time zone;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS decided_by uuid;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS position integer DEFAULT 0 NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.contract_clause_decisions ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_clause_decisions_pkey' AND conrelid = 'public.contract_clause_decisions'::regclass) THEN
    ALTER TABLE public.contract_clause_decisions ADD CONSTRAINT contract_clause_decisions_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clause_decisions_decision_check' AND conrelid = 'public.contract_clause_decisions'::regclass) THEN
    ALTER TABLE public.contract_clause_decisions ADD CONSTRAINT clause_decisions_decision_check CHECK (((decision IS NULL) OR (decision = ANY (ARRAY['accepted'::text, 'rejected'::text, 'counter_proposal'::text]))));
  END IF;
END $$;

-- contract_files
CREATE TABLE IF NOT EXISTS public.contract_files (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  contract_id uuid NOT NULL,
  revision_id uuid,
  kind text NOT NULL,
  file_url text NOT NULL,
  file_name text NOT NULL,
  file_size integer,
  mime_type text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS contract_id uuid NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS revision_id uuid;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS kind text NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS file_url text NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS file_name text NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS file_size integer;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS mime_type text;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.contract_files ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_files_pkey' AND conrelid = 'public.contract_files'::regclass) THEN
    ALTER TABLE public.contract_files ADD CONSTRAINT contract_files_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_files_kind_check' AND conrelid = 'public.contract_files'::regclass) THEN
    ALTER TABLE public.contract_files ADD CONSTRAINT contract_files_kind_check CHECK ((kind = ANY (ARRAY['generated_pdf'::text, 'negotiation_docx'::text, 'final_pdf'::text, 'prospect_attachment'::text, 'other'::text])));
  END IF;
END $$;

-- diagnostic_question_options
CREATE TABLE IF NOT EXISTS public.diagnostic_question_options (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  question_id uuid NOT NULL,
  option_text text NOT NULL,
  display_order integer DEFAULT 0,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.diagnostic_question_options ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.diagnostic_question_options ADD COLUMN IF NOT EXISTS question_id uuid NOT NULL;
ALTER TABLE public.diagnostic_question_options ADD COLUMN IF NOT EXISTS option_text text NOT NULL;
ALTER TABLE public.diagnostic_question_options ADD COLUMN IF NOT EXISTS display_order integer DEFAULT 0;
ALTER TABLE public.diagnostic_question_options ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_question_options_pkey' AND conrelid = 'public.diagnostic_question_options'::regclass) THEN
    ALTER TABLE public.diagnostic_question_options ADD CONSTRAINT diagnostic_question_options_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- opportunity_activities
CREATE TABLE IF NOT EXISTS public.opportunity_activities (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  opportunity_id uuid NOT NULL,
  activity_type text NOT NULL,
  description text NOT NULL,
  old_value text,
  new_value text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS activity_type text NOT NULL;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS description text NOT NULL;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS old_value text;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS new_value text;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.opportunity_activities ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_activities_pkey' AND conrelid = 'public.opportunity_activities'::regclass) THEN
    ALTER TABLE public.opportunity_activities ADD CONSTRAINT opportunity_activities_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- opportunity_alerts
CREATE TABLE IF NOT EXISTS public.opportunity_alerts (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  opportunity_id uuid NOT NULL,
  assigned_to uuid NOT NULL,
  alert_type text NOT NULL,
  severity text DEFAULT 'medium'::text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  is_read boolean DEFAULT false NOT NULL,
  metadata jsonb,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  expires_at timestamp with time zone,
  dismissed_at timestamp with time zone
);
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS assigned_to uuid NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS alert_type text NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS severity text DEFAULT 'medium'::text NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS message text NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS is_read boolean DEFAULT false NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS metadata jsonb;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS expires_at timestamp with time zone;
ALTER TABLE public.opportunity_alerts ADD COLUMN IF NOT EXISTS dismissed_at timestamp with time zone;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_alerts_pkey' AND conrelid = 'public.opportunity_alerts'::regclass) THEN
    ALTER TABLE public.opportunity_alerts ADD CONSTRAINT opportunity_alerts_pkey PRIMARY KEY (id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_alerts_alert_type_check' AND conrelid = 'public.opportunity_alerts'::regclass) THEN
    ALTER TABLE public.opportunity_alerts ADD CONSTRAINT opportunity_alerts_alert_type_check CHECK ((alert_type = ANY (ARRAY['close_date_approaching'::text, 'no_recent_activity'::text, 'probability_drop'::text, 'stagnant_stage'::text])));
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_alerts_severity_check' AND conrelid = 'public.opportunity_alerts'::regclass) THEN
    ALTER TABLE public.opportunity_alerts ADD CONSTRAINT opportunity_alerts_severity_check CHECK ((severity = ANY (ARRAY['low'::text, 'medium'::text, 'high'::text, 'critical'::text])));
  END IF;
END $$;

-- opportunity_attachments
CREATE TABLE IF NOT EXISTS public.opportunity_attachments (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  opportunity_id uuid NOT NULL,
  file_name text NOT NULL,
  file_path text NOT NULL,
  file_size integer,
  file_type text,
  uploaded_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS file_name text NOT NULL;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS file_path text NOT NULL;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS file_size integer;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS file_type text;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS uploaded_by uuid NOT NULL;
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.opportunity_attachments ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_attachments_pkey' AND conrelid = 'public.opportunity_attachments'::regclass) THEN
    ALTER TABLE public.opportunity_attachments ADD CONSTRAINT opportunity_attachments_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- opportunity_history
CREATE TABLE IF NOT EXISTS public.opportunity_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  opportunity_id uuid NOT NULL,
  changed_by uuid NOT NULL,
  change_type text NOT NULL,
  changed_at timestamp with time zone DEFAULT now(),
  old_data jsonb,
  new_data jsonb,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS opportunity_id uuid NOT NULL;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS changed_by uuid NOT NULL;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS change_type text NOT NULL;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS changed_at timestamp with time zone DEFAULT now();
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS old_data jsonb;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS new_data jsonb;
ALTER TABLE public.opportunity_history ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_history_pkey' AND conrelid = 'public.opportunity_history'::regclass) THEN
    ALTER TABLE public.opportunity_history ADD CONSTRAINT opportunity_history_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- pre_vendas_requests
CREATE TABLE IF NOT EXISTS public.pre_vendas_requests (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text,
  opportunity_id uuid,
  client_id uuid,
  requested_by uuid NOT NULL,
  assigned_pre_vendas uuid,
  desired_datetime timestamp with time zone,
  scheduled_datetime timestamp with time zone,
  meeting_link text,
  status text DEFAULT 'solicitada'::text NOT NULL,
  feedback text,
  quality_rating integer,
  completed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  product_id uuid,
  attendees_roles text,
  expectations text
);
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS opportunity_id uuid;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS client_id uuid;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS requested_by uuid NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS assigned_pre_vendas uuid;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS desired_datetime timestamp with time zone;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS scheduled_datetime timestamp with time zone;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS meeting_link text;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS status text DEFAULT 'solicitada'::text NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS feedback text;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS quality_rating integer;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS product_id uuid;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS attendees_roles text;
ALTER TABLE public.pre_vendas_requests ADD COLUMN IF NOT EXISTS expectations text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_requests_pkey' AND conrelid = 'public.pre_vendas_requests'::regclass) THEN
    ALTER TABLE public.pre_vendas_requests ADD CONSTRAINT pre_vendas_requests_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- prospect_diagnostic_answers
CREATE TABLE IF NOT EXISTS public.prospect_diagnostic_answers (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  diagnostic_id uuid NOT NULL,
  question_id text NOT NULL,
  question_text text NOT NULL,
  selected_options text[] DEFAULT '{}'::text[] NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS diagnostic_id uuid NOT NULL;
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS question_id text NOT NULL;
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS question_text text NOT NULL;
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS selected_options text[] DEFAULT '{}'::text[] NOT NULL;
ALTER TABLE public.prospect_diagnostic_answers ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_diagnostic_answers_pkey' AND conrelid = 'public.prospect_diagnostic_answers'::regclass) THEN
    ALTER TABLE public.prospect_diagnostic_answers ADD CONSTRAINT prospect_diagnostic_answers_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- tasks
CREATE TABLE IF NOT EXISTS public.tasks (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text,
  due_date timestamp with time zone,
  priority priority_level DEFAULT 'medium'::priority_level,
  status task_status DEFAULT 'pending'::task_status,
  assigned_to uuid NOT NULL,
  client_id uuid,
  opportunity_id uuid,
  email_sent boolean DEFAULT false,
  email_subject text,
  email_body text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  completed_at timestamp with time zone,
  task_type task_type DEFAULT 'ligacao'::task_type,
  contact_id uuid,
  linkedin_connection_accepted boolean
);
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS due_date timestamp with time zone;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS priority priority_level DEFAULT 'medium'::priority_level;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS status task_status DEFAULT 'pending'::task_status;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS assigned_to uuid NOT NULL;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS client_id uuid;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS opportunity_id uuid;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS email_sent boolean DEFAULT false;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS email_subject text;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS email_body text;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS completed_at timestamp with time zone;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS task_type task_type DEFAULT 'ligacao'::task_type;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS contact_id uuid;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS linkedin_connection_accepted boolean;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_pkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- pre_vendas_agenda
CREATE TABLE IF NOT EXISTS public.pre_vendas_agenda (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  pre_vendas_user_id uuid NOT NULL,
  title text NOT NULL,
  description text,
  location text,
  start_datetime timestamp with time zone NOT NULL,
  end_datetime timestamp with time zone NOT NULL,
  is_private boolean DEFAULT false NOT NULL,
  related_request_id uuid,
  color text DEFAULT '#22c55e'::text,
  created_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  attendees text[] DEFAULT '{}'::text[] NOT NULL,
  opportunity_id uuid,
  zoho_event_id text,
  zoho_etag text,
  last_synced_at timestamp with time zone,
  sync_status text DEFAULT 'not_synced'::text,
  sync_error text
);
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS pre_vendas_user_id uuid NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS title text NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS description text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS location text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS start_datetime timestamp with time zone NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS end_datetime timestamp with time zone NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS is_private boolean DEFAULT false NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS related_request_id uuid;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS color text DEFAULT '#22c55e'::text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS created_by uuid NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now() NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS attendees text[] DEFAULT '{}'::text[] NOT NULL;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS opportunity_id uuid;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS zoho_event_id text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS zoho_etag text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS last_synced_at timestamp with time zone;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS sync_status text DEFAULT 'not_synced'::text;
ALTER TABLE public.pre_vendas_agenda ADD COLUMN IF NOT EXISTS sync_error text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_agenda_pkey' AND conrelid = 'public.pre_vendas_agenda'::regclass) THEN
    ALTER TABLE public.pre_vendas_agenda ADD CONSTRAINT pre_vendas_agenda_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- task_attachments
CREATE TABLE IF NOT EXISTS public.task_attachments (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  task_id uuid NOT NULL,
  file_name text NOT NULL,
  file_path text NOT NULL,
  file_size integer,
  file_type text,
  uploaded_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS task_id uuid NOT NULL;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS file_name text NOT NULL;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS file_path text NOT NULL;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS file_size integer;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS file_type text;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS uploaded_by uuid NOT NULL;
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_attachments ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_attachments_pkey' AND conrelid = 'public.task_attachments'::regclass) THEN
    ALTER TABLE public.task_attachments ADD CONSTRAINT task_attachments_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- task_history
CREATE TABLE IF NOT EXISTS public.task_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  task_id uuid NOT NULL,
  changed_by uuid NOT NULL,
  changed_at timestamp with time zone DEFAULT now(),
  change_type text NOT NULL,
  old_data jsonb,
  new_data jsonb,
  created_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS task_id uuid NOT NULL;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS changed_by uuid NOT NULL;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS changed_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS change_type text NOT NULL;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS old_data jsonb;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS new_data jsonb;
ALTER TABLE public.task_history ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_history_pkey' AND conrelid = 'public.task_history'::regclass) THEN
    ALTER TABLE public.task_history ADD CONSTRAINT task_history_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- task_notes
CREATE TABLE IF NOT EXISTS public.task_notes (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  task_id uuid NOT NULL,
  user_id uuid NOT NULL,
  note text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now()
);
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL;
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS task_id uuid NOT NULL;
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS user_id uuid NOT NULL;
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS note text NOT NULL;
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS created_at timestamp with time zone DEFAULT now();
ALTER TABLE public.task_notes ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_notes_pkey' AND conrelid = 'public.task_notes'::regclass) THEN
    ALTER TABLE public.task_notes ADD CONSTRAINT task_notes_pkey PRIMARY KEY (id);
  END IF;
END $$;

-- ---------------------------------------------------------------- 6. Chaves estrangeiras
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'api_keys_created_by_fkey' AND conrelid = 'public.api_keys'::regclass) THEN
    ALTER TABLE public.api_keys ADD CONSTRAINT api_keys_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_invitation_log_parent_log_id_fkey' AND conrelid = 'public.email_invitation_log'::regclass) THEN
    ALTER TABLE public.email_invitation_log ADD CONSTRAINT email_invitation_log_parent_log_id_fkey FOREIGN KEY (parent_log_id) REFERENCES email_invitation_log(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feiras_created_by_fkey' AND conrelid = 'public.feiras'::regclass) THEN
    ALTER TABLE public.feiras ADD CONSTRAINT feiras_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'feiras_updated_by_fkey' AND conrelid = 'public.feiras'::regclass) THEN
    ALTER TABLE public.feiras ADD CONSTRAINT feiras_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'import_history_user_id_fkey' AND conrelid = 'public.import_history'::regclass) THEN
    ALTER TABLE public.import_history ADD CONSTRAINT import_history_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'import_progress_user_id_fkey' AND conrelid = 'public.import_progress'::regclass) THEN
    ALTER TABLE public.import_progress ADD CONSTRAINT import_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'loss_reasons_created_by_fkey' AND conrelid = 'public.loss_reasons'::regclass) THEN
    ALTER TABLE public.loss_reasons ADD CONSTRAINT loss_reasons_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_id_fkey' AND conrelid = 'public.profiles'::regclass) THEN
    ALTER TABLE public.profiles ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES public.users(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'campaign_task_templates_campaign_id_fkey' AND conrelid = 'public.campaign_task_templates'::regclass) THEN
    ALTER TABLE public.campaign_task_templates ADD CONSTRAINT campaign_task_templates_campaign_id_fkey FOREIGN KEY (campaign_id) REFERENCES campaigns(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'clients_created_by_fkey' AND conrelid = 'public.clients'::regclass) THEN
    ALTER TABLE public.clients ADD CONSTRAINT clients_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contracts_parent_contract_id_fkey' AND conrelid = 'public.contracts'::regclass) THEN
    ALTER TABLE public.contracts ADD CONSTRAINT contracts_parent_contract_id_fkey FOREIGN KEY (parent_contract_id) REFERENCES contracts(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contracts_template_id_fkey' AND conrelid = 'public.contracts'::regclass) THEN
    ALTER TABLE public.contracts ADD CONSTRAINT contracts_template_id_fkey FOREIGN KEY (template_id) REFERENCES contract_templates(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_roles_created_by_fkey' AND conrelid = 'public.diagnostic_roles'::regclass) THEN
    ALTER TABLE public.diagnostic_roles ADD CONSTRAINT diagnostic_roles_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'goals_assigned_to_fkey' AND conrelid = 'public.goals'::regclass) THEN
    ALTER TABLE public.goals ADD CONSTRAINT goals_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'goals_created_by_fkey' AND conrelid = 'public.goals'::regclass) THEN
    ALTER TABLE public.goals ADD CONSTRAINT goals_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'indicadores_fundo_created_by_fkey' AND conrelid = 'public.indicadores_fundo'::regclass) THEN
    ALTER TABLE public.indicadores_fundo ADD CONSTRAINT indicadores_fundo_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_created_by_fkey' AND conrelid = 'public.knowledge_base'::regclass) THEN
    ALTER TABLE public.knowledge_base ADD CONSTRAINT knowledge_base_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_updated_by_fkey' AND conrelid = 'public.knowledge_base'::regclass) THEN
    ALTER TABLE public.knowledge_base ADD CONSTRAINT knowledge_base_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'market_intelligence_searches_user_id_fkey' AND conrelid = 'public.market_intelligence_searches'::regclass) THEN
    ALTER TABLE public.market_intelligence_searches ADD CONSTRAINT market_intelligence_searches_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposals_template_id_fkey' AND conrelid = 'public.proposals'::regclass) THEN
    ALTER TABLE public.proposals ADD CONSTRAINT proposals_template_id_fkey FOREIGN KEY (template_id) REFERENCES proposal_templates(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'radar_leads_assigned_to_fkey' AND conrelid = 'public.radar_leads'::regclass) THEN
    ALTER TABLE public.radar_leads ADD CONSTRAINT radar_leads_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_roles_user_id_fkey' AND conrelid = 'public.user_roles'::regclass) THEN
    ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_campaigns_campaign_id_fkey' AND conrelid = 'public.client_campaigns'::regclass) THEN
    ALTER TABLE public.client_campaigns ADD CONSTRAINT client_campaigns_campaign_id_fkey FOREIGN KEY (campaign_id) REFERENCES campaigns(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_campaigns_client_id_fkey' AND conrelid = 'public.client_campaigns'::regclass) THEN
    ALTER TABLE public.client_campaigns ADD CONSTRAINT client_campaigns_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_client_id_fkey' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_created_by_fkey' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_feira_id_fkey' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_feira_id_fkey FOREIGN KEY (feira_id) REFERENCES feiras(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feiras_visited_by_fkey' AND conrelid = 'public.client_feiras'::regclass) THEN
    ALTER TABLE public.client_feiras ADD CONSTRAINT client_feiras_visited_by_fkey FOREIGN KEY (visited_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_notes_client_id_fkey' AND conrelid = 'public.client_notes'::regclass) THEN
    ALTER TABLE public.client_notes ADD CONSTRAINT client_notes_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_notes_user_id_fkey' AND conrelid = 'public.client_notes'::regclass) THEN
    ALTER TABLE public.client_notes ADD CONSTRAINT client_notes_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contacts_client_id_fkey' AND conrelid = 'public.contacts'::regclass) THEN
    ALTER TABLE public.contacts ADD CONSTRAINT contacts_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contacts_created_by_fkey' AND conrelid = 'public.contacts'::regclass) THEN
    ALTER TABLE public.contacts ADD CONSTRAINT contacts_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_clause_revisions_contract_id_fkey' AND conrelid = 'public.contract_clause_revisions'::regclass) THEN
    ALTER TABLE public.contract_clause_revisions ADD CONSTRAINT contract_clause_revisions_contract_id_fkey FOREIGN KEY (contract_id) REFERENCES contracts(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_questions_created_by_fkey' AND conrelid = 'public.diagnostic_questions'::regclass) THEN
    ALTER TABLE public.diagnostic_questions ADD CONSTRAINT diagnostic_questions_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_questions_role_id_fkey' AND conrelid = 'public.diagnostic_questions'::regclass) THEN
    ALTER TABLE public.diagnostic_questions ADD CONSTRAINT diagnostic_questions_role_id_fkey FOREIGN KEY (role_id) REFERENCES diagnostic_roles(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_comments_knowledge_base_id_fkey' AND conrelid = 'public.knowledge_base_comments'::regclass) THEN
    ALTER TABLE public.knowledge_base_comments ADD CONSTRAINT knowledge_base_comments_knowledge_base_id_fkey FOREIGN KEY (knowledge_base_id) REFERENCES knowledge_base(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_comments_user_id_fkey' AND conrelid = 'public.knowledge_base_comments'::regclass) THEN
    ALTER TABLE public.knowledge_base_comments ADD CONSTRAINT knowledge_base_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_favorites_knowledge_base_id_fkey' AND conrelid = 'public.knowledge_base_favorites'::regclass) THEN
    ALTER TABLE public.knowledge_base_favorites ADD CONSTRAINT knowledge_base_favorites_knowledge_base_id_fkey FOREIGN KEY (knowledge_base_id) REFERENCES knowledge_base(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_favorites_user_id_fkey' AND conrelid = 'public.knowledge_base_favorites'::regclass) THEN
    ALTER TABLE public.knowledge_base_favorites ADD CONSTRAINT knowledge_base_favorites_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_history_changed_by_fkey' AND conrelid = 'public.knowledge_base_history'::regclass) THEN
    ALTER TABLE public.knowledge_base_history ADD CONSTRAINT knowledge_base_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'knowledge_base_history_knowledge_base_id_fkey' AND conrelid = 'public.knowledge_base_history'::regclass) THEN
    ALTER TABLE public.knowledge_base_history ADD CONSTRAINT knowledge_base_history_knowledge_base_id_fkey FOREIGN KEY (knowledge_base_id) REFERENCES knowledge_base(id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_assigned_to_fkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_client_id_fkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_created_by_fkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_loss_reason_id_fkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_loss_reason_id_fkey FOREIGN KEY (loss_reason_id) REFERENCES loss_reasons(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunities_product_id_fkey' AND conrelid = 'public.opportunities'::regclass) THEN
    ALTER TABLE public.opportunities ADD CONSTRAINT opportunities_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_events_proposal_id_fkey' AND conrelid = 'public.proposal_events'::regclass) THEN
    ALTER TABLE public.proposal_events ADD CONSTRAINT proposal_events_proposal_id_fkey FOREIGN KEY (proposal_id) REFERENCES proposals(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_recipients_proposal_id_fkey' AND conrelid = 'public.proposal_recipients'::regclass) THEN
    ALTER TABLE public.proposal_recipients ADD CONSTRAINT proposal_recipients_proposal_id_fkey FOREIGN KEY (proposal_id) REFERENCES proposals(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_versions_proposal_id_fkey' AND conrelid = 'public.proposal_versions'::regclass) THEN
    ALTER TABLE public.proposal_versions ADD CONSTRAINT proposal_versions_proposal_id_fkey FOREIGN KEY (proposal_id) REFERENCES proposals(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'proposal_views_proposal_id_fkey' AND conrelid = 'public.proposal_views'::regclass) THEN
    ALTER TABLE public.proposal_views ADD CONSTRAINT proposal_views_proposal_id_fkey FOREIGN KEY (proposal_id) REFERENCES proposals(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_ai_analyses_client_id_fkey' AND conrelid = 'public.prospect_ai_analyses'::regclass) THEN
    ALTER TABLE public.prospect_ai_analyses ADD CONSTRAINT prospect_ai_analyses_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_ai_analyses_created_by_fkey' AND conrelid = 'public.prospect_ai_analyses'::regclass) THEN
    ALTER TABLE public.prospect_ai_analyses ADD CONSTRAINT prospect_ai_analyses_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_diagnostics_client_id_fkey' AND conrelid = 'public.prospect_diagnostics'::regclass) THEN
    ALTER TABLE public.prospect_diagnostics ADD CONSTRAINT prospect_diagnostics_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_diagnostics_created_by_fkey' AND conrelid = 'public.prospect_diagnostics'::regclass) THEN
    ALTER TABLE public.prospect_diagnostics ADD CONSTRAINT prospect_diagnostics_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_feira_photos_client_feira_id_fkey' AND conrelid = 'public.client_feira_photos'::regclass) THEN
    ALTER TABLE public.client_feira_photos ADD CONSTRAINT client_feira_photos_client_feira_id_fkey FOREIGN KEY (client_feira_id) REFERENCES client_feiras(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_clause_decisions_revision_id_fkey' AND conrelid = 'public.contract_clause_decisions'::regclass) THEN
    ALTER TABLE public.contract_clause_decisions ADD CONSTRAINT contract_clause_decisions_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES contract_clause_revisions(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_files_contract_id_fkey' AND conrelid = 'public.contract_files'::regclass) THEN
    ALTER TABLE public.contract_files ADD CONSTRAINT contract_files_contract_id_fkey FOREIGN KEY (contract_id) REFERENCES contracts(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contract_files_revision_id_fkey' AND conrelid = 'public.contract_files'::regclass) THEN
    ALTER TABLE public.contract_files ADD CONSTRAINT contract_files_revision_id_fkey FOREIGN KEY (revision_id) REFERENCES contract_clause_revisions(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'diagnostic_question_options_question_id_fkey' AND conrelid = 'public.diagnostic_question_options'::regclass) THEN
    ALTER TABLE public.diagnostic_question_options ADD CONSTRAINT diagnostic_question_options_question_id_fkey FOREIGN KEY (question_id) REFERENCES diagnostic_questions(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_activities_created_by_fkey' AND conrelid = 'public.opportunity_activities'::regclass) THEN
    ALTER TABLE public.opportunity_activities ADD CONSTRAINT opportunity_activities_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_activities_opportunity_id_fkey' AND conrelid = 'public.opportunity_activities'::regclass) THEN
    ALTER TABLE public.opportunity_activities ADD CONSTRAINT opportunity_activities_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_alerts_assigned_to_fkey' AND conrelid = 'public.opportunity_alerts'::regclass) THEN
    ALTER TABLE public.opportunity_alerts ADD CONSTRAINT opportunity_alerts_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_alerts_opportunity_id_fkey' AND conrelid = 'public.opportunity_alerts'::regclass) THEN
    ALTER TABLE public.opportunity_alerts ADD CONSTRAINT opportunity_alerts_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_attachments_opportunity_id_fkey' AND conrelid = 'public.opportunity_attachments'::regclass) THEN
    ALTER TABLE public.opportunity_attachments ADD CONSTRAINT opportunity_attachments_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_attachments_uploaded_by_fkey' AND conrelid = 'public.opportunity_attachments'::regclass) THEN
    ALTER TABLE public.opportunity_attachments ADD CONSTRAINT opportunity_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.users(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'opportunity_history_opportunity_id_fkey' AND conrelid = 'public.opportunity_history'::regclass) THEN
    ALTER TABLE public.opportunity_history ADD CONSTRAINT opportunity_history_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_requests_client_id_fkey' AND conrelid = 'public.pre_vendas_requests'::regclass) THEN
    ALTER TABLE public.pre_vendas_requests ADD CONSTRAINT pre_vendas_requests_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_requests_opportunity_id_fkey' AND conrelid = 'public.pre_vendas_requests'::regclass) THEN
    ALTER TABLE public.pre_vendas_requests ADD CONSTRAINT pre_vendas_requests_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_requests_product_id_fkey' AND conrelid = 'public.pre_vendas_requests'::regclass) THEN
    ALTER TABLE public.pre_vendas_requests ADD CONSTRAINT pre_vendas_requests_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'prospect_diagnostic_answers_diagnostic_id_fkey' AND conrelid = 'public.prospect_diagnostic_answers'::regclass) THEN
    ALTER TABLE public.prospect_diagnostic_answers ADD CONSTRAINT prospect_diagnostic_answers_diagnostic_id_fkey FOREIGN KEY (diagnostic_id) REFERENCES prospect_diagnostics(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_assigned_to_fkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_client_id_fkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_contact_id_fkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_contact_id_fkey FOREIGN KEY (contact_id) REFERENCES contacts(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_created_by_fkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tasks_opportunity_id_fkey' AND conrelid = 'public.tasks'::regclass) THEN
    ALTER TABLE public.tasks ADD CONSTRAINT tasks_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES opportunities(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pre_vendas_agenda_related_request_id_fkey' AND conrelid = 'public.pre_vendas_agenda'::regclass) THEN
    ALTER TABLE public.pre_vendas_agenda ADD CONSTRAINT pre_vendas_agenda_related_request_id_fkey FOREIGN KEY (related_request_id) REFERENCES pre_vendas_requests(id) ON DELETE SET NULL;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_attachments_task_id_fkey' AND conrelid = 'public.task_attachments'::regclass) THEN
    ALTER TABLE public.task_attachments ADD CONSTRAINT task_attachments_task_id_fkey FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_history_changed_by_fkey' AND conrelid = 'public.task_history'::regclass) THEN
    ALTER TABLE public.task_history ADD CONSTRAINT task_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES profiles(id);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_history_task_id_fkey' AND conrelid = 'public.task_history'::regclass) THEN
    ALTER TABLE public.task_history ADD CONSTRAINT task_history_task_id_fkey FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_notes_task_id_fkey' AND conrelid = 'public.task_notes'::regclass) THEN
    ALTER TABLE public.task_notes ADD CONSTRAINT task_notes_task_id_fkey FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_notes_user_id_fkey' AND conrelid = 'public.task_notes'::regclass) THEN
    ALTER TABLE public.task_notes ADD CONSTRAINT task_notes_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id);
  END IF;
END $$;

-- ---------------------------------------------------------------- 7. Índices
CREATE INDEX IF NOT EXISTS api_keys_key_hash_idx ON public.api_keys USING btree (key_hash);
CREATE INDEX IF NOT EXISTS idx_client_feira_photos_client_feira_id ON public.client_feira_photos USING btree (client_feira_id);
CREATE INDEX IF NOT EXISTS idx_client_feiras_client_id ON public.client_feiras USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_client_feiras_feira_id ON public.client_feiras USING btree (feira_id);
CREATE INDEX IF NOT EXISTS idx_client_feiras_visited ON public.client_feiras USING btree (visited);
CREATE INDEX IF NOT EXISTS idx_clients_cnpj ON public.clients USING btree (cnpj);
CREATE INDEX IF NOT EXISTS idx_clients_created_by ON public.clients USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_cnpj_cache_cached_at ON public.cnpj_cache USING btree (cached_at);
CREATE INDEX IF NOT EXISTS idx_cnpj_cache_cnpj ON public.cnpj_cache USING btree (cnpj);
CREATE INDEX IF NOT EXISTS idx_contacts_client ON public.contacts USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_contacts_primary ON public.contacts USING btree (is_primary);
CREATE INDEX IF NOT EXISTS idx_clause_decisions_revision ON public.contract_clause_decisions USING btree (revision_id);
CREATE INDEX IF NOT EXISTS idx_clause_revisions_contract ON public.contract_clause_revisions USING btree (contract_id);
CREATE INDEX IF NOT EXISTS idx_contract_files_contract ON public.contract_files USING btree (contract_id);
CREATE INDEX IF NOT EXISTS idx_contracts_client ON public.contracts USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_contracts_created_by ON public.contracts USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_contracts_opportunity ON public.contracts USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_contracts_parent ON public.contracts USING btree (parent_contract_id);
CREATE INDEX IF NOT EXISTS idx_email_inv_direction ON public.email_invitation_log USING btree (direction);
CREATE INDEX IF NOT EXISTS idx_email_inv_event ON public.email_invitation_log USING btree (agenda_event_id);
CREATE INDEX IF NOT EXISTS idx_email_inv_opp ON public.email_invitation_log USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_email_inv_parent ON public.email_invitation_log USING btree (parent_log_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_email_inv_reply_token ON public.email_invitation_log USING btree (reply_token) WHERE (reply_token IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_email_inv_thread ON public.email_invitation_log USING btree (thread_id);
CREATE INDEX IF NOT EXISTS idx_email_invitation_log_client ON public.email_invitation_log USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_email_invitation_log_opportunity ON public.email_invitation_log USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_email_send_log_created ON public.email_send_log USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_email_send_log_message ON public.email_send_log USING btree (message_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_email_send_log_message_sent_unique ON public.email_send_log USING btree (message_id) WHERE (status = 'sent'::text);
CREATE INDEX IF NOT EXISTS idx_email_send_log_recipient ON public.email_send_log USING btree (recipient_email);
CREATE INDEX IF NOT EXISTS idx_unsubscribe_tokens_token ON public.email_unsubscribe_tokens USING btree (token);
CREATE INDEX IF NOT EXISTS idx_feira_audit_log_changed_at ON public.feira_audit_log USING btree (changed_at DESC);
CREATE INDEX IF NOT EXISTS idx_feira_audit_log_feira_id ON public.feira_audit_log USING btree (feira_id);
CREATE INDEX IF NOT EXISTS idx_goals_assigned ON public.goals USING btree (assigned_to);
CREATE INDEX IF NOT EXISTS idx_import_history_created_at ON public.import_history USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_import_history_user_id ON public.import_history USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_knowledge_base_tags ON public.knowledge_base USING gin (tags);
CREATE INDEX IF NOT EXISTS idx_knowledge_base_comments_created_at ON public.knowledge_base_comments USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_knowledge_base_comments_kb_id ON public.knowledge_base_comments USING btree (knowledge_base_id);
CREATE INDEX IF NOT EXISTS idx_favorites_knowledge_base_id ON public.knowledge_base_favorites USING btree (knowledge_base_id);
CREATE INDEX IF NOT EXISTS idx_favorites_user_id ON public.knowledge_base_favorites USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_market_intelligence_created_at ON public.market_intelligence_searches USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_market_intelligence_user_id ON public.market_intelligence_searches USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_opportunities_assigned ON public.opportunities USING btree (assigned_to);
CREATE INDEX IF NOT EXISTS idx_opportunities_client ON public.opportunities USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_opportunities_loss_reason ON public.opportunities USING btree (loss_reason_id);
CREATE INDEX IF NOT EXISTS idx_opportunities_status ON public.opportunities USING btree (status);
CREATE INDEX IF NOT EXISTS idx_opportunity_activities_created_at ON public.opportunity_activities USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_opportunity_activities_opportunity_id ON public.opportunity_activities USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_opportunity_alerts_assigned_to ON public.opportunity_alerts USING btree (assigned_to);
CREATE INDEX IF NOT EXISTS idx_opportunity_alerts_created_at ON public.opportunity_alerts USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_opportunity_alerts_is_read ON public.opportunity_alerts USING btree (is_read);
CREATE INDEX IF NOT EXISTS idx_opportunity_alerts_opportunity_id ON public.opportunity_alerts USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_pv_agenda_opp ON public.pre_vendas_agenda USING btree (opportunity_id) WHERE (opportunity_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_pv_agenda_start ON public.pre_vendas_agenda USING btree (start_datetime);
CREATE INDEX IF NOT EXISTS idx_pv_agenda_user ON public.pre_vendas_agenda USING btree (pre_vendas_user_id);
CREATE INDEX IF NOT EXISTS idx_pv_agenda_zoho ON public.pre_vendas_agenda USING btree (zoho_event_id) WHERE (zoho_event_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_pvr_assigned ON public.pre_vendas_requests USING btree (assigned_pre_vendas);
CREATE INDEX IF NOT EXISTS idx_pvr_requested_by ON public.pre_vendas_requests USING btree (requested_by);
CREATE INDEX IF NOT EXISTS idx_pvr_status ON public.pre_vendas_requests USING btree (status);
CREATE INDEX IF NOT EXISTS idx_profiles_is_deleted ON public.profiles USING btree (is_deleted);
CREATE INDEX IF NOT EXISTS idx_proposal_events_proposal ON public.proposal_events USING btree (proposal_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_proposal_events_visitor ON public.proposal_events USING btree (proposal_id, visitor_id);
CREATE INDEX IF NOT EXISTS idx_proposal_recipients_proposal ON public.proposal_recipients USING btree (proposal_id);
CREATE INDEX IF NOT EXISTS idx_proposal_versions_proposal ON public.proposal_versions USING btree (proposal_id, version DESC);
CREATE INDEX IF NOT EXISTS idx_proposals_client ON public.proposals USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_proposals_opportunity ON public.proposals USING btree (opportunity_id);
CREATE INDEX IF NOT EXISTS idx_proposals_share_token ON public.proposals USING btree (share_token);
CREATE INDEX IF NOT EXISTS idx_proposals_template_key ON public.proposals USING btree (template_key);
CREATE INDEX IF NOT EXISTS idx_prospect_ai_analyses_client_id ON public.prospect_ai_analyses USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_prospect_ai_analyses_created_at ON public.prospect_ai_analyses USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_prospect_diagnostic_answers_diagnostic_id ON public.prospect_diagnostic_answers USING btree (diagnostic_id);
CREATE INDEX IF NOT EXISTS idx_prospect_diagnostics_client_id ON public.prospect_diagnostics USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_prospect_diagnostics_created_by ON public.prospect_diagnostics USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_ptr_client ON public.prospect_transfer_requests USING btree (client_id);
CREATE INDEX IF NOT EXISTS idx_ptr_owner ON public.prospect_transfer_requests USING btree (owner_id);
CREATE INDEX IF NOT EXISTS idx_ptr_requester ON public.prospect_transfer_requests USING btree (requester_id);
CREATE INDEX IF NOT EXISTS idx_ptr_status ON public.prospect_transfer_requests USING btree (status);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ptr_unique_pending ON public.prospect_transfer_requests USING btree (client_id, requester_id) WHERE (status = 'pending'::text);
CREATE INDEX IF NOT EXISTS idx_radar_leads_assigned_to ON public.radar_leads USING btree (assigned_to);
CREATE INDEX IF NOT EXISTS idx_radar_leads_cnpj ON public.radar_leads USING btree (cnpj);
CREATE INDEX IF NOT EXISTS idx_radar_leads_created_at ON public.radar_leads USING btree (created_at);
CREATE INDEX IF NOT EXISTS idx_radar_leads_source ON public.radar_leads USING btree (source);
CREATE INDEX IF NOT EXISTS idx_radar_leads_status ON public.radar_leads USING btree (status);
CREATE INDEX IF NOT EXISTS idx_suppressed_emails_email ON public.suppressed_emails USING btree (email);
CREATE INDEX IF NOT EXISTS idx_task_history_changed_at ON public.task_history USING btree (changed_at DESC);
CREATE INDEX IF NOT EXISTS idx_task_history_task_id ON public.task_history USING btree (task_id);
CREATE INDEX IF NOT EXISTS idx_task_message_templates_task_type ON public.task_message_templates USING btree (task_type);
CREATE INDEX IF NOT EXISTS idx_task_message_templates_usage ON public.task_message_templates USING btree (usage_count DESC);
CREATE INDEX IF NOT EXISTS idx_task_notes_created_at ON public.task_notes USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_task_notes_task_id ON public.task_notes USING btree (task_id);
CREATE INDEX IF NOT EXISTS idx_task_templates_category ON public.task_templates USING btree (category);
CREATE INDEX IF NOT EXISTS idx_task_templates_is_global ON public.task_templates USING btree (is_global);
CREATE INDEX IF NOT EXISTS idx_task_templates_task_type ON public.task_templates USING btree (task_type);
CREATE INDEX IF NOT EXISTS idx_tasks_assigned ON public.tasks USING btree (assigned_to);
CREATE INDEX IF NOT EXISTS idx_tasks_contact_id ON public.tasks USING btree (contact_id);
CREATE INDEX IF NOT EXISTS idx_tasks_due_date ON public.tasks USING btree (due_date);
CREATE INDEX IF NOT EXISTS idx_tasks_status ON public.tasks USING btree (status);
CREATE INDEX IF NOT EXISTS idx_user_sessions_last_seen ON public.user_sessions USING btree (last_seen_at);
CREATE INDEX IF NOT EXISTS idx_user_sessions_started ON public.user_sessions USING btree (started_at);
CREATE INDEX IF NOT EXISTS idx_user_sessions_user ON public.user_sessions USING btree (user_id);

-- ---------------------------------------------------------------- 8. Views
CREATE OR REPLACE VIEW public.cnpj_cache_public AS
SELECT cnpj,
    share_capital,
    city,
    state,
    created_at
   FROM cnpj_cache;
CREATE OR REPLACE VIEW public.profiles_public AS
SELECT id,
    full_name,
    avatar_url
   FROM profiles
  WHERE (COALESCE(is_deleted, false) = false);

-- ---------------------------------------------------------------- 9. Triggers
CREATE OR REPLACE FUNCTION public.users_touch_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS users_touch_updated_at ON public.users;
CREATE TRIGGER users_touch_updated_at BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.users_touch_updated_at();
DROP TRIGGER IF EXISTS update_campaigns_updated_at ON public.campaigns;
CREATE TRIGGER update_campaigns_updated_at BEFORE UPDATE ON public.campaigns FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_client_campaigns_updated_at ON public.client_campaigns;
CREATE TRIGGER update_client_campaigns_updated_at BEFORE UPDATE ON public.client_campaigns FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_client_notes_updated_at ON public.client_notes;
CREATE TRIGGER update_client_notes_updated_at BEFORE UPDATE ON public.client_notes FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_clients_updated_at ON public.clients;
CREATE TRIGGER update_clients_updated_at BEFORE UPDATE ON public.clients FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_cpt_updated_at ON public.commercial_proposal_templates;
CREATE TRIGGER trg_cpt_updated_at BEFORE UPDATE ON public.commercial_proposal_templates FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_contacts_updated_at ON public.contacts;
CREATE TRIGGER update_contacts_updated_at BEFORE UPDATE ON public.contacts FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_clause_decisions_updated_at ON public.contract_clause_decisions;
CREATE TRIGGER update_clause_decisions_updated_at BEFORE UPDATE ON public.contract_clause_decisions FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_clause_revisions_updated_at ON public.contract_clause_revisions;
CREATE TRIGGER update_clause_revisions_updated_at BEFORE UPDATE ON public.contract_clause_revisions FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_contract_templates_updated_at ON public.contract_templates;
CREATE TRIGGER update_contract_templates_updated_at BEFORE UPDATE ON public.contract_templates FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_contracts_updated_at ON public.contracts;
CREATE TRIGGER update_contracts_updated_at BEFORE UPDATE ON public.contracts FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_email_signatures_updated_at ON public.email_signatures;
CREATE TRIGGER trg_email_signatures_updated_at BEFORE UPDATE ON public.email_signatures FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_feiras_updated_at ON public.feiras;
CREATE TRIGGER update_feiras_updated_at BEFORE UPDATE ON public.feiras FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_goals_updated_at ON public.goals;
CREATE TRIGGER update_goals_updated_at BEFORE UPDATE ON public.goals FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_import_progress_updated_at ON public.import_progress;
CREATE TRIGGER update_import_progress_updated_at BEFORE UPDATE ON public.import_progress FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_indicadores_fundo_updated_at ON public.indicadores_fundo;
CREATE TRIGGER update_indicadores_fundo_updated_at BEFORE UPDATE ON public.indicadores_fundo FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS knowledge_base_changes_trigger ON public.knowledge_base;
CREATE TRIGGER knowledge_base_changes_trigger BEFORE INSERT OR UPDATE ON public.knowledge_base FOR EACH ROW EXECUTE FUNCTION log_knowledge_base_changes();
DROP TRIGGER IF EXISTS update_knowledge_base_updated_at ON public.knowledge_base;
CREATE TRIGGER update_knowledge_base_updated_at BEFORE UPDATE ON public.knowledge_base FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_knowledge_base_comments_updated_at ON public.knowledge_base_comments;
CREATE TRIGGER update_knowledge_base_comments_updated_at BEFORE UPDATE ON public.knowledge_base_comments FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS calculate_close_cycle_trigger ON public.opportunities;
CREATE TRIGGER calculate_close_cycle_trigger BEFORE UPDATE ON public.opportunities FOR EACH ROW EXECUTE FUNCTION calculate_close_cycle();
DROP TRIGGER IF EXISTS log_opportunity_changes_trigger ON public.opportunities;
CREATE TRIGGER log_opportunity_changes_trigger AFTER UPDATE ON public.opportunities FOR EACH ROW EXECUTE FUNCTION log_opportunity_changes();
DROP TRIGGER IF EXISTS update_opportunities_updated_at ON public.opportunities;
CREATE TRIGGER update_opportunities_updated_at BEFORE UPDATE ON public.opportunities FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_opportunity_attachments_updated_at ON public.opportunity_attachments;
CREATE TRIGGER update_opportunity_attachments_updated_at BEFORE UPDATE ON public.opportunity_attachments FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_pv_agenda_updated_at ON public.pre_vendas_agenda;
CREATE TRIGGER update_pv_agenda_updated_at BEFORE UPDATE ON public.pre_vendas_agenda FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_pvr_updated_at ON public.pre_vendas_requests;
CREATE TRIGGER trg_pvr_updated_at BEFORE UPDATE ON public.pre_vendas_requests FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_products_updated_at ON public.products;
CREATE TRIGGER update_products_updated_at BEFORE UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_profiles_updated_at ON public.profiles;
CREATE TRIGGER update_profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS tr_proposal_recipients_updated_at ON public.proposal_recipients;
CREATE TRIGGER tr_proposal_recipients_updated_at BEFORE UPDATE ON public.proposal_recipients FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_proposal_templates_updated_at ON public.proposal_templates;
CREATE TRIGGER update_proposal_templates_updated_at BEFORE UPDATE ON public.proposal_templates FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_snapshot_proposal_on_value_change ON public.proposals;
CREATE TRIGGER trg_snapshot_proposal_on_value_change BEFORE UPDATE ON public.proposals FOR EACH ROW EXECUTE FUNCTION snapshot_proposal_on_value_change();
DROP TRIGGER IF EXISTS update_proposals_updated_at ON public.proposals;
CREATE TRIGGER update_proposals_updated_at BEFORE UPDATE ON public.proposals FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_prospect_diagnostics_updated_at ON public.prospect_diagnostics;
CREATE TRIGGER update_prospect_diagnostics_updated_at BEFORE UPDATE ON public.prospect_diagnostics FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_ptr_updated_at ON public.prospect_transfer_requests;
CREATE TRIGGER trg_ptr_updated_at BEFORE UPDATE ON public.prospect_transfer_requests FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_radar_leads_updated_at ON public.radar_leads;
CREATE TRIGGER update_radar_leads_updated_at BEFORE UPDATE ON public.radar_leads FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_task_attachments_updated_at ON public.task_attachments;
CREATE TRIGGER update_task_attachments_updated_at BEFORE UPDATE ON public.task_attachments FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS update_task_notes_updated_at ON public.task_notes;
CREATE TRIGGER update_task_notes_updated_at BEFORE UPDATE ON public.task_notes FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS task_changes_trigger ON public.tasks;
CREATE TRIGGER task_changes_trigger AFTER UPDATE ON public.tasks FOR EACH ROW EXECUTE FUNCTION log_task_changes();
DROP TRIGGER IF EXISTS update_tasks_updated_at ON public.tasks;
CREATE TRIGGER update_tasks_updated_at BEFORE UPDATE ON public.tasks FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
DROP TRIGGER IF EXISTS trg_zoho_tokens_updated ON public.zoho_user_tokens;
CREATE TRIGGER trg_zoho_tokens_updated BEFORE UPDATE ON public.zoho_user_tokens FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ---------------------------------------------------------------- 10. Comentários
COMMENT ON COLUMN public.clients.rating IS 'Prospect rating from 1 to 5 stars';
COMMENT ON COLUMN public.contacts.rating IS 'Contact rating from 1 to 5 stars';
COMMENT ON COLUMN public.opportunities.close_cycle_days IS 'Number of days from opportunity creation to close (won)';

-- fim
