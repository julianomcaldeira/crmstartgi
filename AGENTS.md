# AGENTS.md

## Fluxo de trabalho obrigatório

Este projeto é o **Evolua CRM (StartGI)** e está conectado ao repositório GitHub:

- Repo: `https://github.com/julianomcaldeira/crmstartgi.git`
- Branch: `main` (tracking `origin/main`)

Após **qualquer** alteração no código, o fluxo obrigatório é:

1. `npm run build` (verificar que compila sem erros)
2. `npm run lint` (se houver erros de lint, corrigir)
3. `git add <arquivos alterados>`
4. `git commit -m "<mensagem descritiva da alteração>"`
5. `git push origin main`

O deploy é feito a partir do próprio repositório (build independente — ver `Dockerfile` e `README.md`). Nunca finalizar uma tarefa sem commit + push.

## Comandos

- Instalar deps: `npm install`
- Rodar dev: `npm run dev`
- Build: `npm run build`
- Lint: `npm run lint`
- Build da imagem: `docker build -t evoluacrm-web .`

## Migração

- Documentos da migração para backend próprio ficam em `docs/migracao/`, um arquivo por entregável numerado — mantém o histórico revisável no GitHub.
- `docs/migracao/02-banco/schema.sql` é gerado por `ferramentas/gerar_schema.py` a partir do catálogo do banco; regenere em vez de editar à mão — garante paridade com o banco real.
- Na fase 5, o frontend escolhe o backend (Supabase ou HTTP) num único ponto, `src/api/index.ts`, atrás da interface `ApiClient` — evita checagens de variável de ambiente espalhadas.
