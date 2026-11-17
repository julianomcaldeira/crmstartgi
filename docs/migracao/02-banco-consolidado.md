# Entregável 2 — Banco consolidado (PostgreSQL puro)

> Evolua CRM (StartGI). Levantado do banco de produção em 17/11/2026 (somente leitura).
> Nenhuma tela, regra ou dado de produção foi alterado nesta etapa.

Arquivos deste entregável (pasta `docs/migracao/02-banco/`):

| Arquivo | Para quê |
|---|---|
| `schema.sql` | Estrutura completa do banco novo. Idempotente, PostgreSQL 15+ puro |
| `ordem-de-carga.txt` | Ordem das tabelas respeitando as FKs (usada pelos scripts) |
| `ferramentas/gerar_schema.py` | Regenera `schema.sql` a partir do catálogo de qualquer Postgres com o schema atual |
| `scripts/00-restaurar-export-origem.sh` | Restaura o export oficial num Postgres local de staging |
| `scripts/01-criar-schema.sh` | Aplica `schema.sql` no banco novo |
| `scripts/02-carregar-dados.sh` | Copia `auth.users` → `users` e as 67 tabelas, na ordem de carga |
| `scripts/03-validar-paridade.sh` | Critério de aceite: contagem por tabela igual e zero órfãos de FK |
| `scripts/04-ajustar-sequences.sql` | `setval` genérico (hoje não há sequences — ver 2.3) |
| `scripts/05-reescrever-urls-storage.sql` | Troca a base das URLs de arquivo gravadas nos registros |
| `scripts/backup.sh` · `restore.sh` · `testar-backup-restore.sh` | Backup `pg_dump`, restore e teste ponta a ponta com paridade |

## 0. O que foi verificado (e como)

Tudo abaixo rodou num PostgreSQL 17 local, isolado da produção:

| Verificação | Resultado |
|---|---|
| `schema.sql` aplicado **2 vezes** seguidas no mesmo banco | as duas com código 0 (idempotente) |
| Colunas (nome, tipo, NOT NULL) comparadas com produção | **763/763 idênticas** |
| PK/UNIQUE/CHECK/FK comparadas (`pg_get_constraintdef`) | **188/188 idênticas** (81 FKs; as 12 para `auth.users` agora apontam para `users`) |
| Índices | **188/188** |
| Triggers mantidos (auditoria, `updated_at`, ciclo de fechamento, versão de proposta) | disparam; `opportunity_history.changed_by` preenchido via `app.user_id` |
| Busca por `auth.`, `storage.`, `realtime`, `anon`, `authenticated`, `service_role`, `POLICY`, `ROW LEVEL`, `SECURITY DEFINER`, `extensions.` no `schema.sql` | **zero** ocorrências fora de comentários |
| Carga `02-carregar-dados.sh` numa origem simulada (3 usuários, 500 empresas, 120 oportunidades, 300 tarefas, coluna gerada, trigger de INSERT) | paridade OK, 0 órfãos, histórico **não** duplicado |
| Teste negativo (1 empresa apagada no destino) | validador acusou `DIVERGENTE` + 2 órfãos e saiu com código 1 |
| `testar-backup-restore.sh` (pg_dump → banco descartável → pg_restore → paridade) | PARIDADE OK |
| Hash `$2a$` gerado no Postgres, copiado pela carga, verificado com `bcryptjs` no Node | senha correta `true`, errada `false`; usuário sem hash → "sem senha local" |

O que **não** foi possível testar daqui: a carga com o arquivo real do export (ele é baixado por você no painel e não está acessível a mim). O primeiro passo do runbook (seção 4) faz exatamente esse teste.

---

## 1. `schema.sql`

Gerado do catálogo do banco de produção (não das 181 migrations), para refletir o estado real. Ordem: enums → função de usuário da sessão → `users` e tabelas de autenticação novas → funções de trigger → 67 tabelas (ordem de dependência) → FKs → índices → views → triggers → comentários. Cada passo usa `IF NOT EXISTS` / `CREATE OR REPLACE` / checagem em `pg_constraint`, por isso pode rodar várias vezes e também completa um banco parcialmente criado.

### 1.1 Removido (específico do Supabase)

- Todas as policies de RLS e `ENABLE ROW LEVEL SECURITY`.
- Todos os `GRANT` para `anon`, `authenticated`, `service_role`.
- `auth.users`, `auth.uid()`, `storage.objects`, publicação `supabase_realtime`.
- Extensões `pgmq`, `pg_cron`, `pg_net`, `supabase_vault`; `extensions.uuid_generate_v4()` virou `gen_random_uuid()` (nativo do PG13+).
- `SECURITY DEFINER` (sem RLS não há o que contornar).

### 1.2 Adicionado

| Objeto | Motivo |
|---|---|
| `users` (id, email, password_hash, email_confirmed_at, last_sign_in_at, disabled_at, created_at, updated_at) | substitui `auth.users` **com o mesmo id**; e-mail único sem diferenciar maiúsculas; CHECK de formato bcrypt |
| `password_reset_tokens` | fluxo de redefinição de senha, implementado do zero (seção 3) |
| `auth_refresh_tokens` | sessões do backend Node (refresh token com hash, revogável) |
| `app_current_user_id()` | substitui `auth.uid()` nos triggers de auditoria; lê `app.user_id`, que o Node define com `SELECT set_config('app.user_id', '<uuid>', true)` no início de cada transação autenticada |

### 1.3 Lógica que fica no banco × sai para o Node

| Fica no banco (integridade, sem regra de permissão) | Sai para serviço Node (Entregável 3/4) |
|---|---|
| `update_updated_at_column` (33 triggers) | `transfer_client_owner`, `process_prospect_transfer_approval` (trigger **removido**: aprovar uma transferência passa a ser `transfers.service.approve()`) |
| `calculate_close_cycle` | `has_role`, `is_crm_member`, `owns_client`, `is_active_profile` → middleware de autorização |
| `log_opportunity_changes`, `log_task_changes`, `log_knowledge_base_changes` (usam `app_current_user_id()`) | `get_active_transfer_users`, `get_client_owner_by_cnpj`, `get_company_goals`, `admin_rename_profile` |
| `snapshot_proposal_on_value_change` | `get_proposal_by_token`, `record_proposal_event`, `register_proposal_view` |
| views `profiles_public`, `cnpj_cache_public` | `create/list/revoke_api_key`, `api_schema`, `handle_new_user` |
| | fila de e-mail (`enqueue_email`, `read_email_batch`, `move_to_dlq`, `delete_email`, `email_queue_*`) → worker Node |

`log_feira_changes` existe em produção mas **não está ligado a nenhum trigger** (a tabela `feira_audit_log` tem 0 linhas). Não foi incluído; se quiserem auditoria de feiras, ela entra no serviço Node.

---

## 2. Mapeamento de dados

### 2.1 `auth.users` → `users` (mesmo id)

| `users` | origem | regra |
|---|---|---|
| `id` | `auth.users.id` | **idêntico** — `profiles.id` e 12 FKs diretas dependem dele |
| `email` | `lower(email)` | vazio → `<id>@sem-email.invalid` (hoje: nenhum caso) |
| `password_hash` | `encrypted_password` | copiado só se começar com `$2a$/$2b$/$2y$`; senão `NULL` |
| `email_confirmed_at`, `last_sign_in_at`, `created_at`, `updated_at` | mesmas colunas | |
| `disabled_at` | `deleted_at` ou `banned_until > now()` | hoje: nenhum caso |

Fatos medidos em produção (consulta agregada, sem expor hash nem e-mail): **11 usuários**, todos com provedor `email`, **todos com hash `$2a$` de 60 caracteres**, 1 com e-mail não confirmado, 0 banidos. Há **1 usuário sem perfil** em `profiles` (entra em `users`, sem acesso ao CRM até ter perfil) e 0 perfis sem usuário. 2 perfis estão com soft delete (`is_deleted`), preservados como estão.

### 2.2 `user_roles` → enum `app_role`

A tabela continua, já tipada com o enum `app_role` (`admin`, `vendedor`, `gestor`, `pre_vendas`), chave única `(user_id, role)`. Cópia direta, mesmo `id`.

Distribuição hoje: vendedor 4 · pre_vendas 1 · admin 1 · gestor 0. Nenhum usuário com mais de um papel, mas o modelo permite vários e o `/auth/me` deve devolver uma lista.

**Ponto de atenção:** **2 perfis ativos não têm papel**. Hoje eles não enxergam dados do CRM (`is_crm_member` exige papel). A migração mantém isso: sem papel = sem acesso. Se forem pessoas que deveriam trabalhar no sistema, o admin atribui o papel antes do corte.

### 2.3 Sequences

**Não há nenhuma sequence no schema `public`.** Todas as PKs são `uuid` e não existe coluna `serial`/`identity` (conferido em `information_schema.sequences` e nos defaults `nextval`). Portanto não há `setval` a fazer. O `04-ajustar-sequences.sql` percorre qualquer sequence que venha a existir e ajusta para `max(coluna)`; a carga já o executa no final.

### 2.4 Storage — inventário (são **9** buckets, não 8)

O plano do entregável 1 deixou de fora `email-attachments` (vazio e sem uso no código). Contagem real dos objetos:

| Bucket | Público hoje | Objetos | Tamanho | Padrão de caminho | Destino no storage novo |
|---|---|---|---|---|---|
| `task-attachments` | sim | 541 | 1,19 GB | `{userId}/{arquivo}` | privado, URL assinada |
| `opportunity-attachments` | não | 366 | 643 MB | `{userId}/{arquivo}` | privado, URL assinada |
| `proposals` | sim | 44 | 50 MB | `{userId}/{arquivo}`, `{userId}/assets/{arquivo}`, `templates/{arquivo}` | público (link de proposta) |
| `feira-visit-photos` | sim | 4 | 7 MB | `{userId}/{visitaId}/{arquivo}` | privado, URL assinada |
| `avatars` | sim | 6 | 5,7 MB | `{userId}/{arquivo}` | público |
| `email-signatures` | sim | 3 | 0,7 MB | `{userId}/{arquivo}`, `shared/{arquivo}` | público (imagens em e-mails) |
| `contracts` | não | 0 | — | — | privado |
| `product-logos` | sim | 0 | — | — | público |
| `email-attachments` | não | 0 | — | — | descartar ou privado |
| **Total** | | **964** | **≈1,9 GB** | | |

Destino: storage compatível com S3 (S3, R2, MinIO), **um bucket por bucket atual e o mesmo caminho do objeto**. Assim `task_attachments.file_path` (196) e `opportunity_attachments.file_path` (364), que guardam só o caminho, continuam válidos sem alteração.

URLs completas gravadas em registros (trocadas por `05-reescrever-urls-storage.sql` depois da cópia): `profiles.avatar_url` 5, `client_feira_photos.photo_url` 3, `email_signatures.signature_html` 7, `proposals.blocks`/`variables` 2+2, `proposal_templates.blocks` 2, `email_invitation_log.body` 299 (histórico de e-mails, opcional).

Arquivos sem registro apontando para eles: **345** em `task-attachments` e 2 em `opportunity-attachments`. Recomendo copiar tudo mesmo assim e decidir a limpeza depois do corte.

Como obter os arquivos: o export do banco **não inclui** os arquivos. Eles são baixados no painel em **Mais → Storage**, bucket a bucket, e enviados ao storage novo mantendo os caminhos.

### 2.5 Inventário das 67 tabelas e ordem de carga

Contagem exata (`count(*)`) em 17/11/2026. Nível = profundidade na cadeia de FKs; uma tabela só é carregada depois de todas de que depende. A mesma ordem está em `ordem-de-carga.txt`.

| # | Nível | Tabela | Linhas | Tamanho | Depende de |
|---|---|---|---|---|---|
| 0 | 0 | `users` (de `auth.users`) | 11 | — | — |
| 1 | 1 | `api_keys` | 2 | 64 kB | users |
| 2 | 1 | `campaigns` | 2 | 32 kB | — |
| 3 | 1 | `cnpj_cache` | 1.685 | 1128 kB | — |
| 4 | 1 | `commercial_proposal_templates` | 1 | 64 kB | — |
| 5 | 1 | `contract_templates` | 1 | 48 kB | — |
| 6 | 1 | `email_invitation_log` | 444 | 1400 kB | — |
| 7 | 1 | `email_send_log` | 18 | 96 kB | — |
| 8 | 1 | `email_send_state` | 1 | 24 kB | — |
| 9 | 1 | `email_signatures` | 7 | 104 kB | — |
| 10 | 1 | `email_unsubscribe_tokens` | 5 | 80 kB | — |
| 11 | 1 | `feira_audit_log` | 0 | 64 kB | — |
| 12 | 1 | `feiras` | 104 | 88 kB | users |
| 13 | 1 | `import_history` | 5 | 144 kB | users |
| 14 | 1 | `import_progress` | 26 | 136 kB | users |
| 15 | 1 | `loss_reasons` | 14 | 32 kB | users |
| 16 | 1 | `products` | 6 | 32 kB | — |
| 17 | 1 | `profiles` | 10 | 48 kB | users |
| 18 | 1 | `proposal_templates` | 4 | 208 kB | — |
| 19 | 1 | `prospect_transfer_requests` | 16 | 112 kB | — |
| 20 | 1 | `radar_sync_history` | 33 | 32 kB | — |
| 21 | 1 | `suppressed_emails` | 0 | 32 kB | — |
| 22 | 1 | `task_message_templates` | 14 | 64 kB | — |
| 23 | 1 | `task_templates` | 4 | 80 kB | — |
| 24 | 1 | `user_sessions` | 5.683 | 1872 kB | — |
| 25 | 1 | `zoho_user_tokens` | 6 | 48 kB | — |
| 26 | 2 | `campaign_task_templates` | 10 | 80 kB | campaigns |
| 27 | 2 | `clients` | 5.161 | 3536 kB | profiles |
| 28 | 2 | `contracts` | 0 | 184 kB | contract_templates |
| 29 | 2 | `diagnostic_roles` | 3 | 48 kB | profiles |
| 30 | 2 | `goals` | 20 | 48 kB | profiles |
| 31 | 2 | `indicadores_fundo` | 1 | 48 kB | profiles |
| 32 | 2 | `knowledge_base` | 4 | 112 kB | profiles |
| 33 | 2 | `market_intelligence_searches` | 0 | 32 kB | profiles |
| 34 | 2 | `proposals` | 2 | 312 kB | proposal_templates |
| 35 | 2 | `radar_leads` | 40.461 | 12 MB | profiles |
| 36 | 2 | `user_roles` | 6 | 40 kB | profiles |
| 37 | 3 | `client_campaigns` | 213 | 128 kB | campaigns, clients |
| 38 | 3 | `client_feiras` | 2.287 | 800 kB | clients, feiras, users |
| 39 | 3 | `client_notes` | 0 | 16 kB | clients, profiles |
| 40 | 3 | `contacts` | 1.627 | 544 kB | clients, profiles |
| 41 | 3 | `contract_clause_revisions` | 0 | 24 kB | contracts |
| 42 | 3 | `diagnostic_questions` | 25 | 32 kB | diagnostic_roles, profiles |
| 43 | 3 | `knowledge_base_comments` | 0 | 32 kB | knowledge_base, profiles |
| 44 | 3 | `knowledge_base_favorites` | 0 | 32 kB | knowledge_base, users |
| 45 | 3 | `knowledge_base_history` | 4 | 112 kB | knowledge_base, profiles |
| 46 | 3 | `opportunities` | 440 | 296 kB | clients, loss_reasons, products, profiles |
| 47 | 3 | `proposal_events` | 33 | 112 kB | proposals |
| 48 | 3 | `proposal_recipients` | 0 | 24 kB | proposals |
| 49 | 3 | `proposal_versions` | 0 | 32 kB | proposals |
| 50 | 3 | `proposal_views` | 3 | 80 kB | proposals |
| 51 | 3 | `prospect_ai_analyses` | 28 | 224 kB | clients, profiles |
| 52 | 3 | `prospect_diagnostics` | 63 | 168 kB | clients, profiles |
| 53 | 4 | `client_feira_photos` | 3 | 48 kB | client_feiras |
| 54 | 4 | `contract_clause_decisions` | 0 | 24 kB | contract_clause_revisions |
| 55 | 4 | `contract_files` | 0 | 24 kB | contract_clause_revisions, contracts |
| 56 | 4 | `diagnostic_question_options` | 83 | 32 kB | diagnostic_questions |
| 57 | 4 | `opportunity_activities` | 1.296 | 504 kB | opportunities, users |
| 58 | 4 | `opportunity_alerts` | 611 | 496 kB | opportunities, profiles |
| 59 | 4 | `opportunity_attachments` | 364 | 208 kB | opportunities, users |
| 60 | 4 | `opportunity_history` | 996 | 1120 kB | opportunities |
| 61 | 4 | `pre_vendas_requests` | 8 | 96 kB | clients, opportunities, products |
| 62 | 4 | `prospect_diagnostic_answers` | 187 | 104 kB | prospect_diagnostics |
| 63 | 4 | `tasks` | 9.305 | 6904 kB | clients, contacts, opportunities, profiles |
| 64 | 5 | `pre_vendas_agenda` | 22 | 120 kB | pre_vendas_requests |
| 65 | 5 | `task_attachments` | 196 | 120 kB | tasks |
| 66 | 5 | `task_history` | 11.734 | 14 MB | profiles, tasks |
| 67 | 5 | `task_notes` | 73 | 200 kB | profiles, tasks |

**Total: 83.360 linhas** nas 67 tabelas (+ 11 usuários). Maiores: `radar_leads` 40.461, `task_history` 11.734, `tasks` 9.305, `user_sessions` 5.683, `clients` 5.161.

Tabelas vazias hoje (migram só com estrutura): `client_notes`, `contracts`, `contract_clause_revisions`, `contract_clause_decisions`, `contract_files`, `feira_audit_log`, `knowledge_base_comments`, `knowledge_base_favorites`, `market_intelligence_searches`, `proposal_recipients`, `proposal_versions`, `suppressed_emails`.

---

## 3. Senhas: mesmo hash, sem redefinição forçada

**Confirmado:** os 11 usuários têm hash bcrypt `$2a$` (60 caracteres) em `auth.users.encrypted_password`, e o export oficial do banco inclui `auth.users` com esses hashes.

**Por que pelo export e não por uma conexão direta:** neste backend não existe credencial de banco que dê acesso ao schema `auth` de fora. O caminho suportado é o export (**Mais → Database → Manage → Settings → Export data**). Depois de restaurado num Postgres local, a extração é SQL direto (`02-carregar-dados.sh`, passo 1):

```sql
SELECT id, lower(email),
       CASE WHEN encrypted_password ~ '^\$2[aby]\$' THEN encrypted_password END,
       email_confirmed_at, last_sign_in_at, ...
FROM auth.users
```

Nenhum hash é gravado em arquivo intermediário: o resultado vai por pipe direto do staging para o banco novo.

**No backend Node:**

```ts
import bcrypt from "bcryptjs";            // aceita $2a$, $2b$, $2y$
const user = await users.findByEmail(email.toLowerCase());
if (!user || user.disabled_at) throw unauthorized();
if (!user.password_hash) throw unauthorized("SEM_SENHA_LOCAL");   // usuário OAuth/SSO
if (!(await bcrypt.compare(password, user.password_hash))) throw unauthorized();
// opcional: se o custo do hash for menor que o padrão novo, regravar com bcrypt.hash() após login OK
```

- Ninguém é obrigado a trocar a senha. Testado aqui com `bcryptjs` 2.4.3 sobre hash `$2a$10$`.
- Usuários sem hash (OAuth/SSO, hoje **nenhum**) ficam como "sem senha local" e só entram depois de definir uma senha pelo fluxo de redefinição.
- **Redefinição de senha é implementada do zero** (o atual era do provedor de autenticação): `POST /auth/reset/request` grava `sha256(token)` em `password_reset_tokens` com validade curta e envia o link via Resend; `POST /auth/reset/confirm` valida, grava novo bcrypt, marca `used_at` e revoga os `auth_refresh_tokens` do usuário. Detalhe no contrato da API (Entregável 3).

---

## 4. Backup, restore e paridade

### Runbook da carga (ensaio e dia do corte)

```bash
# 0) baixar o export: Mais → Database → Manage → Settings → Export data
export ORIGEM_URL=postgres://postgres@localhost:5432/evolua_origem   # staging LOCAL
export DESTINO_URL=postgres://postgres@localhost:5432/evolua         # banco novo
createdb evolua_origem && createdb evolua
./00-restaurar-export-origem.sh ~/Downloads/<arquivo-do-export>
./01-criar-schema.sh
./02-carregar-dados.sh
./03-validar-paridade.sh        # código 0 = aceito; gera paridade-<data>.csv
# arquivos: copiar os buckets mantendo caminhos e depois
psql "$DESTINO_URL" -v antiga='https://<projeto>.supabase.co/storage/v1/object/public' \
                    -v nova='https://<storage-novo>' -f 05-reescrever-urls-storage.sql
```

A carga desliga triggers e checagens de FK durante a cópia (`session_replication_role = replica`, exige superusuário no destino). Assim o histórico não é duplicado e `updated_at` não é reescrito. A integridade é conferida em seguida pelo validador.

### Critério de paridade (aceite)

1. Para **cada uma das 67 tabelas**, `count(*)` na origem = `count(*)` no destino.
2. `count(auth.users)` na origem = `count(users)` no destino.
3. **Zero** linhas órfãs em todas as 81 FKs do destino.
4. Contagem de objetos por bucket no storage novo = tabela da seção 2.4 (conferência manual após a cópia dos arquivos).

O script grava um CSV `tabela,origem,destino,status` como evidência e sai com código 1 em qualquer divergência.

### Backup e restore do banco novo

```bash
DESTINO_URL=... ./backup.sh ./backups                # pg_dump -Fc + .sha256
RESTORE_URL=... ./restore.sh ./backups/evolua-<data>.dump   # recusa banco não vazio
DESTINO_URL=... ADMIN_URL=postgres://postgres@localhost:5432/postgres ./testar-backup-restore.sh
```

`testar-backup-restore.sh` cria um banco descartável, faz backup, restaura e roda a paridade entre os dois. Recomendo agendá-lo semanalmente no servidor novo.

---

## 5. Radar de Leads — ingestão fora do escopo

As funções `sync-radar-leads`, `sync-radar-bndes` e `sync-radar-portal-compras` constam no `supabase/config.toml` e no agendamento diário, mas **o código delas não existe no repositório** e nenhuma tela as chama.

- **Não serão recriadas.**
- Migram as tabelas `radar_leads` (40.461 linhas) e `radar_sync_history` (33), com endpoints **somente de leitura** (e as ações de tela já existentes sobre os leads).
- A ingestão fica registrada como **"inexistente no código de origem" e fora do escopo da migração**. O agendamento diário correspondente não será recriado.

---

## 6. Decisões pendentes antes do corte

1. **2 perfis ativos sem papel**: atribuir papel ou manter sem acesso (seção 2.2).
2. **1 usuário sem perfil** em `profiles`: criar perfil ou desativar.
3. **345 arquivos sem registro** em `task-attachments`: copiar e limpar depois (recomendado) ou descartar.
4. **`email-attachments`** (vazio, sem uso): descartar ou criar vazio no storage novo.
