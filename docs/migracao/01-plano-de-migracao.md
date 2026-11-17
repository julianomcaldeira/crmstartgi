# Entregável 1 — Plano de Migração (Supabase → Node.js + PostgreSQL próprio)

> Evolua CRM (StartGI). Inventário levantado diretamente do código em 17/11/2026.
> Escopo desta etapa: **somente diagnóstico e plano**. Nenhum código, regra de negócio ou layout foi alterado.

## 0. Números reais do acoplamento (medidos no código)

> Revisado após a aprovação do entregável 1 (ver nota sobre a contagem de chamadas abaixo).

| Item | Briefing | Medido | Observação |
|---|---|---|---|
| Arquivos do frontend que importam o cliente | 98 (94 sem `src/integrations/`) | **94** sem `src/integrations/` (95 com) | 91 deles fazem ao menos uma chamada; 3 só importam tipos |
| Chamadas `supabase.*` no frontend (`src/`) | 331 | **331 em linha única · 715 no total** | ver nota |
| Tabelas/views acessadas pelo frontend | — | **58** | inclui a view `cnpj_cache_public` |
| RPCs chamadas pelo frontend | 9 | **9** | 11 chamadas |
| Buckets de Storage | 2 (proposals, contracts) | **9** | `email-attachments` (vazio, sem uso) faltou na 1ª versão; inventário no entregável 2 |
| Canais Realtime | 6 domínios | **8 canais** | ver seção 5 |
| Edge Functions (pastas) | 52 | **47** + `_shared` | `sync-radar-*` (3) constam no `config.toml` mas **não existem** no repositório |
| Migrations | 181 | **181** | bate |

**Nota sobre 331 × 715.** As duas contagens são só do frontend (`src/`, excluindo `src/integrations/`); o código das funções servidor (`supabase/functions/`) **não** está incluído em nenhuma delas. A diferença é de forma de escrita: 331 chamadas têm `supabase.` e o método na mesma linha; outras 384 estão quebradas em linhas, como

```ts
const { data } = await supabase
  .from("opportunities")
```

que uma busca linha a linha não pega. Medição multilinha: `from` 503 · `auth` 113 · `functions` 41 · `storage` 32 · `rpc` 11 · `channel` 8 · `removeChannel` 7 = **715**. É o volume real a substituir na fase 5. Para referência, o código servidor tem outras 270 referências a `supabase`, que serão reescritas (não migradas).

Concentração (chamadas por arquivo): Admin 39 · Oportunidades 33 · FeiraVisitsDialog 24 · ProspectDetalhes 22 · Tarefas 21 · PropostaInsights 21 · Metas 20 · Contratos 20 · Prospects 19 · GenerateProposalDialog 17. Os 10 maiores arquivos somam ~32% do acoplamento — são os candidatos naturais para começar a fase 5 depois dos domínios simples.

---

## 1. Auth

| Uso atual | Onde | Endpoint Node equivalente | Risco |
|---|---|---|---|
| `signInWithPassword` | `pages/Auth.tsx` | `POST /auth/login` → access JWT (15 min) + refresh (cookie httpOnly) | Médio |
| `signUp` | `pages/Auth.tsx` | `POST /auth/register` (ou desativar; hoje usuários são criados pelo Admin) | Baixo |
| `signOut` | `AuthContext` | `POST /auth/logout` (revoga refresh/sessão) | Baixo |
| `updateUser` (troca de senha) | `Configuracoes` | `POST /auth/password` + `POST /auth/reset/request` + `POST /auth/reset/confirm` | Médio |
| `onAuthStateChange` / `getSession` (7x) | `AuthContext`, hooks | `GET /auth/me` + estado local do `useAuth` + refresh automático no interceptor | Médio |
| `auth.getUser()` (**101x**) | espalhado em ~60 arquivos para obter `user.id` | **Eliminar**: o backend identifica o usuário pelo JWT. No front, usar `useAuth().user` | Alto (volume) |
| Criação de usuário pelo admin | edge `admin-create-user` | `POST /admin/users` (RBAC admin) | Médio |
| Trigger `handle_new_user` (perfil + papel `vendedor`) | banco, em `auth.users` | `users.service.create()` cria `users` + `profiles` + `user_roles` na mesma transação | Médio |
| Papéis (`user_roles`, `has_role`) | 36 leituras no front + RLS | middleware `requireRole(...)` + `GET /auth/me` devolvendo papéis | Alto (segurança) |
| Soft delete (`profiles.is_deleted`) | `is_active_profile`, `is_crm_member` | checado no login e no middleware de auth | Médio |
| Rastreamento de sessão (`user_sessions`) | `useSessionTracker` (heartbeat 3 min) | `POST /sessions/heartbeat` ou derivar do refresh token | Baixo |

**Risco crítico — senhas:** as senhas estão em `auth.users` (bcrypt). Hashes bcrypt são compatíveis com `bcrypt` no Node, **mas é preciso confirmar se é possível exportá-los** deste backend. Se não for, todos os usuários terão de redefinir a senha no primeiro acesso (fluxo `reset/request`). Decisão necessária antes do corte.

---

## 2. Tabelas e queries (acesso direto via `supabase.from`)

Agrupadas por domínio, com o endpoint REST proposto. Números = quantidade de `.from('<tabela>')` no frontend.

| Domínio | Tabelas (uso no front) | Endpoints Node propostos | Risco |
|---|---|---|---|
| Usuários/perfis | `profiles` 38, `user_roles` 36, `user_sessions` 4, `avatars`* 2 | `/users`, `/users/:id`, `/users/:id/roles`, `/users/me/avatar` | Médio |
| Clientes/Prospects | `clients` 40, `contacts` 19, `client_notes`, `cnpj_cache_public` 1, `prospect_transfer_requests` 6 | `/clients`, `/clients/:id/contacts`, `/clients/:id/notes`, `/clients/:id/transfer`, `/transfer-requests` | **Alto** (carteira, pool, permissões) |
| Oportunidades | `opportunities` 46, `opportunity_activities` 20, `opportunity_attachments` 8, `opportunity_alerts` 4, `opportunity_history` 2, `loss_reasons` 5, `products` 15 | `/opportunities`, `/opportunities/:id/activities`, `/attachments`, `/alerts`, `/history`, `/loss-reasons`, `/products` | **Alto** (funil, ganho/perda, histórico) |
| Tarefas/Agenda | `tasks` 40, `task_notes` 6, `task_attachments` 5, `task_history` 2, `task_templates` 5, `task_message_templates` 5, `pre_vendas_agenda` 8, `pre_vendas_requests` 4 | `/tasks`, `/tasks/:id/notes`, `/attachments`, `/history`, `/task-templates`, `/message-templates`, `/pre-vendas/agenda`, `/pre-vendas/requests` | Alto |
| Campanhas | `campaigns` 7, `campaign_task_templates` 5, `client_campaigns` 5 | `/campaigns`, `/campaigns/:id/task-templates`, `/clients/:id/campaigns` | Médio |
| Propostas | `proposals` 23, `proposal_templates` 6, `proposal_versions` 4, `proposal_recipients` 4, `proposal_views` 1, `proposal_events` 1, `commercial_proposal_templates` 1 | `/proposals`, `/proposals/:id/versions`, `/recipients`, `/insights`, `/proposal-templates`; público: `/public/proposals/:token` | Alto (versionamento, tracking público) |
| Contratos | `contracts` 15, `contract_templates` 5, `contract_clause_revisions` 6, `contract_clause_decisions` 4, `contract_files` 3 | `/contracts`, `/contracts/:id/clauses/revisions`, `/decisions`, `/files`, `/contract-templates` | Alto |
| Feiras | `feiras` 12, `client_feiras` 13, `client_feira_photos` 4 (+ `feira_audit_log` via trigger) | `/feiras`, `/feiras/:id/visits`, `/visits/:id/photos` | Médio |
| Metas/Relatórios | `goals` 9, `indicadores_fundo` 6 (+ agregações em Dashboard, Relatorios, MetricasEquipe, ProductivityTab) | `/goals`, `/goals/progress`, `/reports/*`, `/metrics/team`, `/dashboard/summary`, `/indicadores-fundo` | **Alto** (cálculos hoje no front) |
| Diagnóstico | `diagnostic_roles` 6, `diagnostic_questions` 8, `diagnostic_question_options` 3, `prospect_diagnostics` 3, `prospect_diagnostic_answers` 2 | `/diagnostics/config/*`, `/clients/:id/diagnostics` | Médio |
| IA (histórico) | `prospect_ai_analyses` 5, `market_intelligence_searches` 3 | `/clients/:id/ai-analyses`, `/market-intelligence/searches` | Baixo |
| Radar de Leads | `radar_leads` 15 (+ `radar_sync_history`) | `/radar-leads`, `/radar-leads/sync` | Médio |
| Base de conhecimento | `knowledge_base` 4, `knowledge_base_comments` 4, `knowledge_base_favorites` 3, `knowledge_base_history` 1 | `/knowledge-base`, `/:id/comments`, `/:id/favorite`, `/:id/history` | Baixo |
| E-mail/Integrações | `email_signatures` 3, `email_invitation_log` 3, `zoho_user_tokens` 2 | `/email/signature`, `/email/invitations`, `/integrations/zoho/status` | Médio (tokens OAuth) |
| Importações | `import_history` 1 (+ `import_progress` via realtime) | `/imports`, `/imports/:id/progress` | Médio |

\* `avatars` aparece como `.from('avatars')`, mas é bucket de Storage.

**Tabelas sem uso direto no front** (só backend/trigger): `api_keys`, `cnpj_cache`, `email_send_log`, `email_send_state`, `email_unsubscribe_tokens`, `suppressed_emails`, `feira_audit_log`, `import_progress`, `radar_sync_history`. Migram para o schema, sem endpoint CRUD genérico.

### Regras de negócio hoje no banco (viram serviços Node — Adendo A)

| Trigger/função atual | Serviço Node | Observação |
|---|---|---|
| `update_updated_at_column` (≈40 tabelas) | pode continuar como trigger SQL puro | não depende de Supabase |
| `calculate_close_cycle` (dias até ganho) | `opportunities.service.markWon()` | |
| `log_opportunity_changes`, `log_task_changes`, `log_feira_changes`, `log_knowledge_base_changes` | `audit.service` chamado nos updates (ou trigger com `app.user_id` via `SET LOCAL`) | hoje usam `auth.uid()` |
| `snapshot_proposal_on_value_change` (versão de proposta) | `proposals.service.update()` | |
| `process_prospect_transfer_approval` | `transfers.service.approve/reject/cancel()` | aprovação, cancelamento dos concorrentes |
| `transfer_client_owner` (pool `carteira@pool.evolua`, propaga oportunidades abertas) | `portfolio.service.transfer()` | **regra mais sensível do sistema** |
| `owns_client`, `is_crm_member`, `has_role`, `is_active_profile` | middleware RBAC + `permissions.service` | substituem todas as RLS |
| `get_company_goals` | `goals.service.companyGoals(year)` | |
| `record_proposal_event`, `register_proposal_view` (score de engajamento) | `proposalTracking.service` | endpoint público |
| `create/list/revoke_api_key`, `api_schema` | `apiKeys.service` | |
| `handle_new_user` | `users.service.create()` | |
| Fila de e-mail (`enqueue_email`, `read_email_batch`, `move_to_dlq`, `email_queue_wake/dispatch`, pgmq + pg_cron + pg_net) | `email.queue` (BullMQ/Redis ou tabela + worker Node) | **Alto**: pgmq/pg_net são extensões Supabase |

**Regras hoje no frontend** (a mover — detalhamento no Entregável 7/Adendo): progresso de metas (`useGoalProgress`, `Metas.tsx`), indicadores do Dashboard e Relatórios (`Dashboard.tsx`, `Relatorios.tsx`, `ProductivityTab.tsx`, `MetricasEquipe.tsx`), filtro "minha carteira" e `useCanEdit` (hoje decide edição na UI), deduplicação de CNPJ em Prospects/Radar.

---

## 3. RPCs

| RPC | Chamado em | Endpoint Node | Risco |
|---|---|---|---|
| `transfer_client_owner` (4x) | Prospects, BulkTransferProspects, ProspectDetalhes | `POST /clients/:id/transfer` `{newOwnerId|null}` | Alto |
| `get_active_transfer_users` (2x) | Prospects, BulkTransfer | `GET /users/transfer-targets` | Baixo |
| `get_client_owner_by_cnpj` | Prospects | `GET /clients/owner-by-cnpj/:cnpj` | Baixo |
| `admin_rename_profile` | Admin | `PATCH /admin/users/:id/name` | Baixo |
| `get_company_goals` | Metas | `GET /goals/company?year=` | Médio |
| `get_proposal_by_token` | PropostaPublica | `GET /public/proposals/:token` (sem auth) | Médio |
| `list_api_keys` / `create_api_key` / `revoke_api_key` (2x) | ApiKeysManager | `GET/POST /admin/api-keys`, `DELETE /admin/api-keys/:id` | Médio |

---

## 4. Storage (9 buckets, não 2)

| Bucket | Público hoje | Operações no front | Proposta |
|---|---|---|---|
| `opportunity-attachments` | não | upload, download, remove, signed URL (9 usos) | privado + URL assinada |
| `task-attachments` | **sim** | upload, getPublicUrl, remove (6) | **tornar privado** + URL assinada |
| `contracts` | não | upload, download (4) | privado + URL assinada |
| `proposals` | sim | upload PDF, getPublicUrl (4) | público controlado (link de proposta) |
| `feira-visit-photos` | sim | upload, getPublicUrl (3) | privado + URL assinada |
| `avatars` | sim | upload, getPublicUrl (2) | público |
| `email-signatures` | sim | upload (2) + edge `import-signature-image` | público (imagens em e-mails) |
| `product-logos` | sim | upload, getPublicUrl (2) | público |
| `email-attachments` | não | nenhum uso no código, 0 objetos | descartar (decisão pendente) |

Endpoints: `POST /files/:bucket` (multipart), `GET /files/:bucket/:path/signed-url`, `DELETE /files/:bucket/:path`. Autorização por dono do registro pai (oportunidade/tarefa/contrato), substituindo a regra atual de caminho `{userId}/...`.
**Risco:** migrar os arquivos existentes (copiar objetos e manter caminhos para não quebrar URLs gravadas nas tabelas).

---

## 5. Realtime (8 canais)

| Canal | Arquivo | Evento | Substituto |
|---|---|---|---|
| `dashboard-opportunities-realtime` | Dashboard | mudanças em `opportunities` | SSE `/events/dashboard` |
| `opportunity-alerts-changes:{userId}` | AlertsPanel | novos alertas do usuário | SSE `/events/me` (canal por usuário) |
| `opportunity_activities:{id}` | OpportunityActivityLog | novas atividades | SSE `/events/opportunities/:id` |
| `prop-events-{id}` | PropostaInsights | eventos de visualização da proposta | SSE `/events/proposals/:id` |
| `comments-{id}` | KnowledgeBaseComments | comentários | SSE `/events/knowledge-base/:id` |
| `import-{session}`, `import_progress_{session}`, `import-progress-{session}` | AdminImport, QuickImportDialog, ImportWizard | progresso de importação | SSE `/events/imports/:sessionId` |

Recomendação: **SSE** (fluxo é só servidor→cliente; mais simples que WebSocket, funciona atrás de proxy HTTP). Emissão via `EventEmitter` em instância única, ou Redis pub/sub/`LISTEN/NOTIFY` do Postgres se houver mais de uma instância.

---

## 6. Edge Functions (47) — resumo por grupo

Mapa completo função→endpoint fica no **Entregável 4**. Visão de risco:

| Grupo | Funções | Dependências | Risco |
|---|---|---|---|
| IA | analyze-prospect, analyze-diagnostic, analyze-market-intelligence, analyze-contract-changes, prospect-chat, brain-chat, gov-sales-chat, search-tasks-ai, ocr-business-card, transcribe-audio, extract-contract-attachment, analyze-import-headers | Lovable AI Gateway / OpenRouter / OpenAI / OpenCode (`_shared/llm.ts`) | Médio — **a chave `LOVABLE_API_KEY` só funciona dentro do Lovable**; fora dele é preciso conta própria (OpenRouter/OpenAI) |
| Importação | universal-import (800 linhas), import-prospects(-mapped/-complete), batch-import-cnpj, import-feiras, import-knowledge-base, export-knowledge-base | ReceitaWS, cnpj.biz, Receita | Alto (volume, progresso realtime) |
| CNPJ/mercado público | buscar-cnpj, pncp-market-intelligence | BrasilAPI, publica.cnpj.ws, PNCP | Médio (rate limit, cache — Adendo B) |
| Propostas/contratos | generate-proposal, proposal-track (público, ipapi.co), send-proposal-invite, generate-negotiation-docx, send-contract-email, notify-contract-revision | Resend | Médio |
| E-mail transacional | send-transactional-email, process-email-queue (cron 5 s), preview-transactional-email, handle-email-unsubscribe (público), handle-email-suppression (webhook assinado), send-won-notification | Resend + pgmq/pg_cron/pg_net | **Alto** (fila e cron são do Supabase) |
| Zoho | zoho-oauth-init, zoho-oauth-callback, zoho-disconnect, zoho-sync-event, zoho-pull-events (cron 10 min), zoho-pull-inbox (cron 5 min), zoho-send-email, zoho-email-webhook, zoho-dedupe-events | Zoho OAuth/Calendar/Mail | Alto (tokens OAuth, redirect URI muda de domínio) |
| Plataforma | api (agentes externos, API key), admin-create-user, check-opportunity-alerts, import-signature-image | — | Médio |

**Funções sem chamador no frontend:** `api`, `batch-import-cnpj`, `import-feiras`, `zoho-dedupe-events`, `preview-transactional-email`, webhooks e crons — precisam de rota mesmo assim (externas/agendadas) ou podem ser descontinuadas após confirmação.

---

## 7. Integrações externas e agendamentos

| Integração | Uso | Migração |
|---|---|---|
| Resend | e-mails de proposta, contrato, ganho, transacionais; webhook de bounce/supressão | mesma API; novo endpoint de webhook + `RESEND_WEBHOOK_SECRET` |
| Zoho (OAuth, Calendar, Mail) | agenda, envio e leitura de e-mail | atualizar **Redirect URI** no console Zoho para o novo domínio do backend |
| Provedores de IA | todas as análises | trocar `LOVABLE_API_KEY` por chave própria (`AI_API_KEY`/`AI_BASE_URL`) |
| BrasilAPI, publica.cnpj.ws, ReceitaWS, cnpj.biz | consulta CNPJ | mesma lógica + cache (`cnpj_cache`) |
| PNCP, Portal da Transparência, TCU, DOU | inteligência de mercado | mesma lógica |
| ipapi.co | geolocalização no tracking de propostas | mesma lógica |
| Cron jobs | process-email-queue (5 s), zoho-pull-inbox (5 min), zoho-pull-events (10 min), sync-radar-leads (diário, **função inexistente**) | `node-cron`/BullMQ repeatable jobs no backend |

---

## 8. Riscos principais e decisões necessárias

### 8.1 Código do frontend (`src/`) — **migrado** na fase 5

| Risco | Onde | Nível |
|---|---|---|
| Volume: 715 chamadas em 91 arquivos trocadas pela camada `ApiClient` | 10 arquivos concentram ~32% (seção 0) | Alto |
| `auth.getUser()` em ~60 arquivos para obter o usuário | trocar por `useAuth().user` | Alto (volume) |
| Regras de negócio calculadas na tela (metas, dashboard, relatórios, `useCanEdit`, "minha carteira") | `Metas`, `Dashboard`, `Relatorios`, `MetricasEquipe`, `ProductivityTab`, `useCanEdit` | Alto |
| Realtime (8 canais) → SSE | Dashboard, AlertsPanel, PropostaInsights, importações | Médio |
| Upload/URL de arquivos → endpoints `/files` | 32 usos de Storage | Médio |
| Produção quebrar durante a migração | todo o front | **Alto** → mitigado pela camada adaptadora (8.3) |

### 8.2 Código servidor (`supabase/functions/` e banco) — **reescrito** em Node

| Risco | Onde | Nível |
|---|---|---|
| Autorização hoje em RLS: sem RLS, rota sem middleware vaza tudo | todas as tabelas | **Crítico** → matriz de permissões no entregável 3 |
| Fila de e-mail e crons dependem de `pgmq`, `pg_cron`, `pg_net` | `process-email-queue`, `zoho-pull-*`, funções `email_queue_*` | Alto |
| Regras no banco (transferência de carteira, aprovação, versionamento, auditoria) | funções/triggers — ver entregável 2, seção 1.3 | Alto |
| Chave de IA do Lovable não funciona fora dele | 12 funções de IA | Médio (custo de provedor próprio) |
| Zoho: Redirect URI muda de domínio | `zoho-oauth-*` | Médio |
| API de agentes externos (`api`) tem consumidores fora do sistema | contrato PostgREST-like | Alto (8.3) |
| Exportação de dados, senhas e arquivos | — | **Resolvido no entregável 2** (export oficial, hash bcrypt preservado, 964 objetos inventariados) |
| Ingestão do Radar (`sync-radar-*`) | código inexistente na origem | fora do escopo (entregável 2, seção 5) |

### 8.3 Condições aprovadas para os próximos entregáveis

1. **Matriz de permissões no entregável 3**, junto com o contrato da API (não mais no 7): papel × recurso × ação, substituindo cada policy de RLS. Toda rota nasce com middleware de autenticação e autorização; rota sem regra explícita é recusada por padrão.
2. **API de agentes externos** (`api`, filtros `eq.`, `in.`, `lt.`, `not.`…): o contrato novo não pode quebrar os consumidores. O entregável 3 decide entre manter rota compatível ou versionar (`/v1/agent/*`) e documenta a migração dos consumidores.
3. **Camada adaptadora da fase 5**: uma única interface `ApiClient` com duas implementações (Supabase agora, HTTP depois), escolhida **em um único ponto** (`src/api/index.ts`). Nenhum outro arquivo testa variável de ambiente para decidir o backend.

## 9. Ordem sugerida de execução da fase 5 (após entregáveis 2–4)

1. `src/api/` com a interface `ApiClient`, as implementações Supabase e HTTP e a escolha única em `src/api/index.ts`; auth (login/refresh/me).
2. Domínios de baixo risco: knowledge base, produtos, motivos de perda, templates, diagnóstico (config).
3. Usuários/admin, API keys, feiras.
4. Clientes/prospects + transferência de carteira.
5. Oportunidades, tarefas, agenda, campanhas.
6. Propostas (incluindo página pública) e contratos.
7. Metas, dashboard, relatórios (com os cálculos já no backend).
8. Storage e realtime.
9. Remoção de `@supabase/supabase-js`, `src/integrations/supabase/`, `supabase/` e `VITE_SUPABASE_*`.
