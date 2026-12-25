---
name: n8n-workflow-agent
description: >-
  Construir, editar, depurar ou publicar workflow n8n, com ou sem agente de WhatsApp:
  layout sem cruzamento, baseline + diff antes de PUT, Code Node, e referências de
  UAZAPI, NotificaMe, Chatwoot, Pipedrive, Postgres, disparo, pausa Redis e QA simulada
  de agente. A ponta do inbox no app é da whatsapp-inbox-stack.
---

# n8n Workflow Agent

Skill de referência pra construir e manter workflows n8n — agentes de IA no WhatsApp incluídos.
Nasceu de produção — cada regra preveniu ou corrigiu um bug real.

Este arquivo é o **roteador**: traz a regra dura de layout, a arquitetura típica
e a ordem de decisão. O conhecimento por domínio está em `references/` — **leia
só a referência do tema da tarefa**, não todas.

Se o projeto tem `.context/docs/n8n.md` (host, versão, modo de deploy, nomes das
credenciais e o que já foi medido naquela instância), leia antes de tocar o workflow: o
comportamento de PUT, ativação e webhook varia por versão e deploy, e o que vale para a
instância do projeto está lá.

## Qual referência ler (ordem de decisão)

| Tarefa envolve... | Leia |
|---|---|
| Criar/editar workflow via API, PUT, ativação, build a partir de source files | [references/n8n-api.md](references/n8n-api.md) |
| Code Node (JS), HTTP node com `jsonBody` | [references/code-node.md](references/code-node.md) |
| Query Postgres/Supabase, `queryReplacement`, schema `dispatch_tracking` | [references/postgres.md](references/postgres.md) |
| Enviar N mensagens/balões, fan-out, debounce, pausa Redis, anti-loop, dedup, keep-alive 24h | [references/messaging-patterns.md](references/messaging-patterns.md) |
| UAZAPI (alertas internos, mídia, uptime watcher) | [references/uazapi.md](references/uazapi.md) |
| NotificaMe (templates client-facing, status callbacks) | [references/notificame.md](references/notificame.md) |
| Chatwoot (espelho, labels, transferência, webhooks) | [references/chatwoot.md](references/chatwoot.md) |
| Pipedrive (deals, stages via n8n) | [references/pipedrive.md](references/pipedrive.md) |
| Pipeline de dispatch, estágios do cliente, resumo diário, follow-up | [references/pipelines.md](references/pipelines.md) |
| ElevenLabs TTS, transcrição Whisper, auth de webhook (inclui token no corpo via `.hash`), Supabase Storage | [references/integrations-misc.md](references/integrations-misc.md) |
| IA que fala com cliente: onde cada guard-rail entra no workflow (allowlist, opt-out, escalar pra humano, pausa) | [references/guardrails-ia.md](references/guardrails-ia.md) — o porquê está em `guardrails-ia/SKILL.md` (leia o arquivo; a pessoa chama por `/kit-vamoo:guardrails-ia`) |
| **Qualquer bug, erro estranho, teste de agente** | [references/troubleshooting.md](references/troubleshooting.md) — comece pela tabela Common Mistakes |
| Regressão de agente em conversa longa ou com lead imprevisível (lead simulado + juiz + checagens) | [references/qa-simulada.md](references/qa-simulada.md) — `scripts/simular-conversa.mjs` |
| Inbox próprio (React+Storage), mídia inbound NULL, áudio >1min, CSP, transcode edge | **`/kit-vamoo:whatsapp-inbox-stack`** (gotcha #9 OOM + fast path) — complementa esta skill na ponta UI/storage |

## Layout visual — linhas retas

Workflows são lidos no canvas por humanos, e conexão que cruza outra deixa o fluxo
ilegível — em produção, canvas cruzado é rejeitado. Ao posicionar nodes via API
(`node.position = [x, y]`), calcule as coordenadas dos nodes que você cria ou move para
que nenhuma conexão cruze outra. Workflow linear, sem branches: todos na mesma Y, X
crescente.

- **Cadeia linear:** mesma Y, X de 220 em 220 px no mínimo.
- **Branches de Switch/IF:** uma Y por branch, de 200 em 200 px. Caminho feliz na Y menor; erro, skip e alerta nas maiores. Com 4 ou mais branches, empilhe em colunas alinhadas.
- **Convergência:** o node comum fica na Y do branch principal.
- **Sentido:** a conexão segue para a direita; para trás, só o retorno de um Loop ou Wait.
- **Set/Code auxiliar:** ao lado do node que o consome.
- **Node inserido entre A e B:** posição `[A.x + 220, A.y]`, e B com tudo que vem depois anda +220 em X. O editor preserva essas coordenadas, não refaz o layout.

## Antes de aplicar JSON preparado: puxe o baseline e olhe o diff

PUT de workflow **substitui `nodes` e `connections` inteiros** (e `settings`, até o n8n
1.122; depois mescla). Não avisa que o live mudou nem o que apagou. Um JSON gerado ontem sobrescreve, em
silêncio, quem editou hoje pelo editor.

**A regra:** logo antes de qualquer PUT em lote, puxe o estado ao vivo para o
mesmo diretório versionado que gerou o JSON e confira o diff.

- diff vazio → pode aplicar;
- diff → **alguém mexeu**: regenere a partir do baseline novo e revise o que
  mudou antes de seguir. Nunca aplique por cima.

Vale o mesmo para o rollback: o snapshot só serve se for do estado imediatamente
anterior. Baseline velho é rollback que restaura um passado errado.

## Workflow Architecture (Fluxo Típico N8N)

```
Webhook UAZAPI
  → Normalizar Entrada (Code Node)
  → IF skip? (grupo, fromMe)
  → IF audio? (sim → transcrever → set texto)
  → Dedup (Redis ou tabela com message_id único; lock file só com um processo do n8n)
  → Log Entrada (grava o inbound)
  → IF dono ≠ ia ou pausa Redis (anti-loop)? (sim → para; já gravou — `/kit-vamoo:whatsapp-inbox-stack` #13)
  → Debounce Save → Wait 3s → Debounce Verify
  → AI Agent (LangChain + o LLM que o projeto usa + Postgres Memory)
  → Validar JSON resposta
  → IF transferir? (sim → notificar admin + dono do canal = humano + Chatwoot labels)
  → IF audio response? (TTS ElevenLabs)
  → Split Out Mensagens → Loop → Enviar UAZAPI/NotificaMe
  → Registrar Chatwoot (ver chatwoot.md § Mirror de OUTGOING)
```
