# 🚀 Claude Starter Kit

[![CI](https://github.com/VAMOO-AI/claude-kit-mentorados/actions/workflows/ci.yml/badge.svg)](https://github.com/VAMOO-AI/claude-kit-mentorados/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/VAMOO-AI/claude-kit-mentorados)](https://github.com/VAMOO-AI/claude-kit-mentorados/releases)
[![skills.sh](https://www.skills.sh/b/VAMOO-AI/claude-kit-mentorados)](https://www.skills.sh/VAMOO-AI/claude-kit-mentorados)

Cada merge que sobe a `version` do `plugin/.claude-plugin/plugin.json` vira tag e release
no GitHub automaticamente — o badge acima mostra a versão publicada.

A configuração de Claude Code que eu uso em projetos reais — regras, skills,
automações e método — empacotada pra você instalar em **~2 minutos**.

Sem o kit, o Claude "puro" tende a três vícios que queimam iniciante: diz que
terminou **sem testar**, mexe em arquivo que **você não pediu** e **inventa API**
que não existe. O kit instala as regras e skills que corrigem esses
comportamentos — as mesmas que eu uso com clientes em produção, sanitizadas.
E cada regra aqui existe porque preveniu ou corrigiu um bug real.

**É o método da VAMOO AI.** O kit é mantido por Ruan Miranda, fundador da
[VAMOO AI](https://vamooai.com.br), e é a mesma configuração com que a VAMOO AI trabalha na
[mentoria de IA para empresários](https://vamooai.com.br/mentoria) e no
[treinamento de IA in company](https://vamooai.com.br/treinamento). Ele é aberto (MIT): o que
se paga na VAMOO AI é a curadoria e o construir junto, não o acesso ao kit.

> **Pré-requisitos:** o [Claude Code](https://claude.com/claude-code) instalado e logado, o
> [Node.js LTS](https://nodejs.org) e o git (no Windows, o [Git para Windows](https://git-scm.com/download/win)).
> Teste no terminal: `claude --version`, `node --version` e `git --version`. Se os três
> mostrarem um número, você está pronto. Sem o Node, o setup fica pela metade e avisa.

---

## O que vem no kit

O kit é um **plugin do Claude Code** (`plugin/`) mais um pequeno setup que roda
depois. A divisão não é estética: o `settings.json` de um plugin só aceita as
chaves `agent` e `subagentStatusLine`, então CLAUDE.md global, barra de status,
idioma e permissões **não cabem num plugin** — quem instala isso é o
`/kit-vamoo:setup`.

| O que | Vai pra onde | Pra que serve |
|---|---|---|
| `plugin/skills/` | plugin | **26 skills** (busca de doc, revisão de segurança, deploy, sincronia com o GitHub, memória de projeto, custo das skills do projeto, mais as de processo). Ver [Skills incluídas](#skills-incluídas). |
| `plugin/commands/` | plugin | `/kit-vamoo:atalhos` (lista as simplificações marcadas com `// atalho:` e aponta as que não têm gatilho de revisão). |
| `plugin/hooks/` | plugin | **Guard-rails de git e de sessão**: bloqueia commit na `main`; segura o `gh pr merge --delete-branch` que fecharia um PR encadeado; em Manual e Accept edits pede confirmação no que depende de contexto (`rm -rf` fora de pasta descartável, `DROP`/DDL executado, `git push` sem destino com a branch na `main`, `git add -A` em clone), e em Auto e bypass não pergunta nada ([o que é negado](#modo-de-permissão-auto-sem-perguntas)); no fim de cada turno, roda o `eslint` (sem `--fix`) nos arquivos JS/TS que a sessão editou e, havendo erro, devolve ao Claude para ele corrigir antes de encerrar; devolve o estado do repo (branch, modificados, memória pendente) logo depois de um compact; avisa quando a branch está atrás do remoto, quando o contexto da sessão passou de 150 mil tokens (e de novo em 300 mil e a cada +100 mil), quando o próprio kit foi atualizado (o que entrou desde a sua última sessão) e quando as skills deste projeto passaram do teto de contexto. Leem tudo via **node** (não precisam de `jq`). |
| `plugin/templates/CLAUDE-global.md` | `~/.claude/CLAUDE.md` | Suas **regras globais** — valem em todo projeto. Como o Claude deve agir, verificar, commitar, proteger escopo. |
| `plugin/templates/subagentes.md` | `~/.claude/subagentes.md` | Regras dos **sub-agentes** (quando o Claude dispara ajudantes em paralelo). |
| `plugin/templates/settings.json` | `~/.claude/settings.json` | **Preferências**: idioma PT, tema, barra de status e uma lista de comandos liberados sem perguntar (git local, `npm test`, `npx tsc`, leitura de arquivo). É **mesclado** com o que você já tem — nada seu é perdido. |
| `plugin/scripts/statusline.js` | `~/.claude/scripts/` | **Barra de status** (sempre visível), em dois modos. O **painel** (padrão da instalação nova) mostra até 7 linhas: modelo, branch e PR, tokens, custo da sessão, contexto e os limites de 5h e 7 dias. O **curto** é uma linha: diretório, branch, alterações não salvas (`✗`), à frente/atrás do remoto (`↑`/`↓`), **GitHub conectado** (`gh✓`/`gh✗`), **PR aberto** (`PR#`) e o contexto **em número absoluto**. Troca com `kit-setup.sh --statusline curto\|painel`. Resolve a cegueira do Desktop, que não mostra nada disso. |
| `plugin/skills/setup/` | — | O `/kit-vamoo:setup`, que instala as quatro linhas acima. |
| `plugin/agents/revisor.md` | plugin | **Revisor read-only**: subagente que o Claude chama para revisar trabalho já feito — bate com a spec?, roda os checks de novo por conta própria e devolve veredito, findings com `arquivo:linha` e o output real, sem editar nada. |
| `plugin/agents/executor.md` | plugin | **Executor**: subagente que implementa um lote que a conversa principal despacha, com escopo fechado (arquivos permitidos, teste falhando antes do fix, report com o output real). Roda em `effort: medium`, como o revisor. |
| `plugin/agents/auditor.md` | plugin | **Auditor enxuto**: subagente read-only (Read, Grep, Glob, Bash) para papel de workflow cuja evidência é só arquivo, transcript ou binário: juiz adversarial, critic de cobertura. Nasce com ~17k de contexto em vez de ~79k. O `audit-multidim` usa ele no juiz e no critic. |
| `docs/como-trabalhar-com-claude.md` | — | **Guia de leitura** — como pedir bem, verificar e não se queimar. Comece por aqui. |
| `plugin/scripts/skill-pressure-test.sh` + `tests/skills/` | — | **Teste de skill sob pressão**: prova se uma skill de disciplina segura o Claude quando ele tem motivo pra furar a regra. Cenários prontos pra `verificacao`, `worktrees`, `ship`, `grilling`, `memoria-projeto`, `orquestracao` e `otimizar-app`; método em [`docs/testar-skills-sob-pressao.md`](docs/testar-skills-sob-pressao.md). |
| `plugin/scripts/instrucoes-projeto.sh` | — | **Migra um projeto que já existia** para o `AGENTS.md` como fonte e o `CLAUDE.md` como a ponte `@AGENTS.md`. Peça ao Claude: "roda o instrucoes-projeto do kit com `--check` neste repo". Ele mostra a classe do par (só import, cópia duplicada, symlink, divergentes…), o tamanho frente ao limite de 32 KiB do Codex e a proposta, sem gravar; depois, com `--apply`, grava só nas classes que não pedem julgamento e mostra o diff antes. |
| `plugin/templates/` | — | Modelos pra copiar em projetos novos: `AGENTS.md` de projeto (com o `CLAUDE.md` de uma linha que o importa), `.env.example`, `.gitignore`, `.worktreeinclude` (o Claude Code copia o `.env` ignorado para cada worktree novo), CI e **`playwright/`** (testes e2e). |
| `install.sh` | — | Instalação pelo terminal, pra quem prefere — ou pra instalar de um clone local, sem rede. |

> **Custo de contexto:** o plugin adiciona poucos milhares de tokens a cada sessão
> (as descrições das skills, que é como o Claude sabe quando usar cada uma). Skill
> que você não usa pode ser desligada em `/plugin`. Skill só-slash (como a
> `limpeza-mac`) só existe quando você a chama e não entra nessa conta — é a mesma
> regra que a skill `skills-projeto` ensina a aplicar nas skills do seu projeto.

> 📖 **Antes de tudo, leia [`docs/como-trabalhar-com-claude.md`](docs/como-trabalhar-com-claude.md).** É o que mais vai te ajudar — config sem método não adianta.

---

## Skills incluídas

São 26. Algumas funcionam de cara; outras só fazem efeito depois que você liga
um pré-requisito (uma API, um MCP, uma conta) — sem ele a skill simplesmente
**não dispara**, não quebra nada.

A maior parte o Claude aciona sozinho, pela situação. As que você chama na mão
levam o prefixo do plugin: `/kit-vamoo:setup`, `/kit-vamoo:handoff`.

### ✅ Prontas pra usar (sem setup extra)

| Skill | Pra que serve | Pré-requisito |
|---|---|---|
| **find-docs** | Busca documentação oficial e atualizada quando a resposta depende da versão ou há dúvida de API. Mata API inventada. | nenhum (a skill instala o `ctx7` na primeira vez, se faltar) |
| **auditoria-seguranca** | `/kit-vamoo:auditoria-seguranca` (você chama) — auditoria em 6 categorias (isolamento de inquilino, permissão decidida no navegador, IDOR, chaves expostas, XSS, agente de IA com ferramentas) que sai em **PDF pt-BR + issues prontas**. Detecta a stack antes de auditar, então serve projeto que não é Supabase. | nenhum |
| **secscan** | `/kit-vamoo:secscan` (você chama) — varredura de segurança read-only do repositório inteiro: RLS, secrets, deps vulneráveis. Revisão só do que mudou no diff é o `/security-review` do Claude Code. Ver `docs/seguranca.md`. | nenhum |
| **baseline** | `/kit-vamoo:baseline` (você chama) — *"Este app está pronto pra produção?"* — 8 pilares: bundle, RLS, login e permissão, limites de uso, carga e cache, observabilidade, segredos e perímetro (o que fica exposto na internet). Inclui a checklist de migration que não derruba um banco com dado. Dois modos: **construir** (app novo nasce certo) e **auditar** (app no ar). Mede com script, não com achismo. Ver `docs/observabilidade.md`. | `jq`, `node` |
| **otimizar-app** | *"Está pesado, lento, travando."* — triagem do que não é o app (`next dev`, região da função longe do banco, dado velho, a própria máquina), número antes de mexer, o fix mais barato na camada certa (front, bytes ou dados), a mesma medição depois e a prova de que chegou ao ar, **sem mudar o visual**. Traz dois scripts sem `npm install`: CPU da página por fase (parada, rolando, celular com CPU 4× mais lenta) e uma foto da estrutura da página para comparar antes e depois. "Sem ganho medido" é resultado, não vira commit de `perf:`. | Node 22+ e Chrome (para os scripts) |
| **geo-ia** | `/kit-vamoo:geo-ia` (você chama) — *"Meu site não aparece quando perguntam pro ChatGPT."* Ordem fixa: linha de base com 9 perguntas, base técnica (robots, sitemap, `llms.txt`, JSON-LD, 404 real, IndexNow), indexação conferida página por página no Google **e** no Bing, remedição e só então conteúdo, com matriz por pergunta. Traz a medição semanal pronta (Action do GitHub + Canonry) que comenta numa issue e avisa quando uma IA falta na rodada. | chaves da OpenAI e da Perplexity (crédito comprado) |
| **handoff** | `/kit-vamoo:handoff` (você chama) — monta o documento de passagem pra outra sessão, outro dev, ou você daqui a três semanas. Marca o que foi **verificado** e o que é só **crença**, que é o que evita o próximo trabalhar em cima de premissa falsa. | nenhum |
| **ship** | Pipeline de release com gates (typecheck/lint/test → commit → push → PR). | editar o passo de deploy pro seu stack |
| **memoria-projeto** | Tira a memória do projeto da sua máquina e põe no repositório (`.context/memoria/`). É o que faz o contexto sobreviver a trocar de computador — e o que deixa outra pessoa (ou o Codex) enxergar o que vocês decidiram. Recusa a adoção se achar credencial escrita ali dentro. Quando o índice passa de 8 KB, `memoria-indice.sh` o divide em dois níveis para não pesar toda request. | projeto em git |
| **setup** | `/kit-vamoo:setup` — instala o que o plugin não consegue (CLAUDE.md global, barra de status, preferências) e te ajuda a preencher o CLAUDE.md. Rode uma vez, depois de instalar. | nenhum |
| **git-sync** | Deixa seu clone em dia com o GitHub (fetch + fast-forward, nunca force). Em repo com mais gente, mostra o que o outro mudou, PRs abertos e **risco de conflito** antes de você codar. `/kit-vamoo:git-sync`. | `gh` instalado e autenticado (opcional — sem ele, PRs abertos e prova de merge vêm pela API com o token que `git config git-sync.tokenVar` nomeia; sem token, só perde a visão de PR) |
| **bot-discord** | `/kit-vamoo:bot-discord` (você chama) — bot de Discord em Node/TypeScript hospedado em VPS própria, do Developer Portal ao container rodando: intents, convite, código, idempotência, cron, Docker e a verificação de que subiu de verdade. Também serve pra debugar bot que "conecta mas não responde". | conta Discord; VPS com Docker (só na hora do deploy) |
| **mcp-sistema** | `/kit-vamoo:mcp-sistema` (você chama) — cria o **MCP do seu sistema** (Supabase, com Next.js ou SPA) pra você e seu time perguntarem ao Claude ou ao ChatGPT com a própria conta: login OAuth pelo navegador sem token, cada pessoa vê só o que o nível de acesso dela permite, alteração só com prévia + confirmação + registro, e uma página de instalação no app (num SPA, a receita de edge function liga um dono, só leitura). Conduz entrevista → spec → 4 PRs → produção, com o código de referência de um MCP que está no ar. | projeto Supabase: Next.js com Supabase Auth, ou SPA (Vite) com domínio próprio na Vercel via edge function |
| **mapa-de-app** | *"Quero um sistema igual ao X."* — mapeia o app antes de orçar: telas com estados, fluxos com cliques, componentes, modelo de dados inferido com evidência e a matriz de funcionalidades (deve, deveria, poderia, fora), com o tamanho. Só fonte pública e a conta do próprio cliente: sem código, sem API privada, sem levar logo, texto ou fonte do app. O mapa vira o escopo da proposta ou entra no `grilling`. | nenhum |
| **skills-projeto** | *"Por que este projeto ficou caro?"* — skill de projeto (`.claude/skills`) cobra contexto em **toda request**, dispare ou não. Mede o que as suas custam, reprova a que cobra sem servir (`name` diferente da pasta não roteia; SKILL.md de corpo vazio não ensina nada) segura o `npx skills add` de um pacote com dezenas e procura skill pronta no skills.sh, instalando só quando você pede. Traz um teto (8 skills / 2.000 chars) e **não** manda gerar skill: faça na mão três vezes primeiro. | nenhum |
| **harness-check** | `/kit-vamoo:harness-check` (você chama) — *"Por que gastei tanto token?"* — mede **para onde** ele foi: o que a sessão carrega antes do seu primeiro prompt (`/context`), o gasto real por dia e por sessão (`ccusage`), e o MCP que você não usa mas paga em toda request. Manda medir antes de cortar: o CLAUDE.md costuma ser uma fatia pequena do contexto inicial, e cortar ele é faxina, não economia. | `npx` disponível (pro `ccusage`) |
| **limpeza-mac** | `/kit-vamoo:limpeza-mac` — limpeza profunda de um Mac de dev: worktrees e branches já mergeadas, node_modules e .next de repo parado, caches (pelo CLI do CleanMyMac quando instalado, com medição read-only antes do `--force`) e versões velhas de CLI. Faz um inventário read-only primeiro e guarda o SHA de cada branch num ledger antes de apagar; worktree só sai com o `worktree-gc.sh --verificar` liberando: ignorado só passa se for env igual ao do clone principal, symlink ou cache que o build recria (`node_modules`, `.next`, `dist`, `build`, `target`, `.cache`…); qualquer outro, `outputs/` e `out/` inclusive, segura o worktree com o motivo. Você chama; o Claude não aciona sozinho. | macOS; `gh` (opcional — sem ele, branch mergeada por squash fica); `cleanmymac` (opcional) |

### 🧭 Processo (como o Claude trabalha — sem setup)

Estas são as skills que o Claude aciona sozinho quando a situação aparece (quem roteia é a
descrição de cada uma, não uma tabela no CLAUDE.md); a `guardrails-ia` é a exceção, você
chama. Guardam o passo-a-passo que sairia do CLAUDE.md pra não pesar o contexto toda sessão.

| Skill | Pra que serve | Pré-requisito |
|---|---|---|
| **grilling** | Interroga um plano grande até fechar antes de codar. O Claude aciona ao detectar uma implementação grande; você chama com `/kit-vamoo:grilling`. Em projeto com `.context/`, lê a doc antes e grava as decisões no fim. | nenhum |
| **guardrails-ia** | `/kit-vamoo:guardrails-ia` (você chama) — agente de IA que fala com cliente: o que ele pode afirmar, pedido de parar, escalar pra humano, e quem responde o fio quando IA e humano disputam. | nenhum |
| **verificacao** | Casos de "como testar de verdade antes de dizer pronto" (ramos, UI, runners, erro de prod), o formato do veredito de QA e o método pra teste instável (esperar condição, achar o teste que suja o estado). | nenhum |
| **orquestracao** | Como disparar vários subagentes em paralelo sem estourar rate-limit. | nenhum |
| **worktrees** | Trabalhar com vários terminais no mesmo projeto sem um atrapalhar o outro. | nenhum |

### 💬 WhatsApp e n8n

Para quem monta agente ou inbox de WhatsApp sobre n8n. O Claude aciona as duas pela
situação; você também chama pelo nome.

| Skill | Pra que serve | Pré-requisito |
|---|---|---|
| **n8n-workflow-agent** | `/kit-vamoo:n8n-workflow-agent` — construir, editar, depurar e publicar workflow n8n, com ou sem agente de WhatsApp: layout sem cruzamento, baseline + diff antes de mexer pela API, Code Node, e referências de UAZAPI (motivo real de queda, escada de reconexão, nono dígito), NotificaMe, Chatwoot, Pipedrive, Postgres, disparo, pausa no Redis e QA simulada do agente (lead falso + juiz). | n8n com API key; o provedor de WhatsApp que você usa |
| **whatsapp-inbox-stack** | `/kit-vamoo:whatsapp-inbox-stack` — a ponta do inbox no seu app (página própria ou Chatwoot): mídia que não chega ou não toca, áudio longo sem estourar a edge, IA e humano no mesmo fio, status da conexão que mente, entrega confirmada e relatório de quem falou com o lead. | n8n + Supabase; NotificaMe ou UAZAPI |

### 🛰️ Monitoramento (você chama)

Para quem tem sistema no ar — app, n8n, WhatsApp, VPS — e quer saber que caiu antes do
cliente. Slash-only: o Claude não aciona sozinho.

| Skill | Pra que serve | Pré-requisito |
|---|---|---|
| **monitoramento-infra** | `/kit-vamoo:monitoramento-infra` — monitorar o que está no ar e ser avisado no celular: sondas com pg_cron, antiflap, confirmação de queda, recovery que não mente, lembrete enquanto continua fora e quem vigia o vigia; ntfy como canal de push (tópico é credencial, Title só ASCII, prioridade por severidade). Traz uma sonda HTTP pronta em shell, para começar sem Supabase. | Supabase (para as sondas) ou uma máquina que não seja a vigiada; app ntfy no celular |

### 🎨 Bônus

| Skill | Pra que serve | Pré-requisito |
|---|---|---|
| **video-watch** | `/kit-vamoo:video-watch`, só manual: "assiste" uma gravação de tela (arquivo local, CleanShot, Loom ou `.mp4` direto). Extrai os frames que importam como imagem e transcreve o áudio offline com whisper.cpp; o vídeo não sai da sua máquina. Serve para bug demonstrado em vídeo e para resumir uma gravação. | macOS com `ffmpeg` 5.1+ e `whisper-cpp` (`brew`), `python3`; modelo do whisper (~1,5 GB, uma vez) |

---

## Instalação (sem terminal)

Três coisas digitadas **dentro do Claude Code**. Não precisa clonar nada, nem
abrir terminal, nem instalar MCP à mão.

```
/plugin marketplace add VAMOO-AI/claude-kit-mentorados
/plugin install kit-vamoo@vamoo-ai
/kit-vamoo:setup
```

O que cada uma faz:

1. **`marketplace add`** — diz ao Claude Code onde este kit mora.
2. **`install`** — instala skills, comandos e guard-rails de git. Se ele pedir,
   rode `/reload-plugins`.
3. **`/kit-vamoo:setup`** — instala o que um plugin não consegue declarar
   (CLAUDE.md global, barra de status, preferências) e te ajuda a preencher o
   CLAUDE.md com os seus dados, ali na conversa mesmo.

Depois **reinicie o Claude Code**. Não é só pela barra: a sessão aberta começou
com as configurações antigas, então idioma, permissões e barra de status só
valem no próximo start.

### Modo de permissão: Auto, sem perguntas

O setup deixa você no **Auto** (`auto`), o padrão do próprio Claude Code desde a v2.1.283,
inclusive se você estava no Manual ou no Accept edits. No Auto, um segundo modelo (o
classificador) revisa cada comando antes de rodar.

**Em Auto e em Ignorar permissões (bypass), o kit não pergunta nada.** `DROP` e `TRUNCATE`,
`rm -r` fora do projeto, `gh repo delete`, `supabase db reset`, force push em branch que não é a
main, push direto na main, DDL, `git reset --hard`, `git clean`, `git add -A`, `gh pr merge` e
`find` que apaga **rodam sem aviso**. No Auto, o classificador do próprio Claude Code ainda pode
recusar um comando.

- **Quem já tinha o kit** perde, ao rodar o setup de novo, as regras `ask` de comando que ele
  tinha posto (Bash e PowerShell). As `ask` de conector e as que você escreveu ficam. Quem
  termina o setup em **Manual**, **Accept edits** ou Plan mantém as regras, e ali o kit continua
  perguntando. Se você trocar para Manual só no seletor do app, rode o setup com
  `--com-perguntas`.
- **O que é negado, sem perguntar:** force push na main, `supabase db push`, login do Supabase e
  da Vercel, `supabase link`, leitura de `.env`, de chave SSH, `.pem` e arquivos de credencial,
  as ferramentas do desktop-commander e `rm -rf` em `/` e na pasta de usuário (regras `deny`); ler ou
  imprimir `.env` e mandar credencial para fora pela rede (hook, com a saída `CAREFUL_OFF=1`
  quando você pediu exatamente aquilo); commit direto na main. No Auto, o que o Claude Code
  fosse perguntar é recusado, e o Claude segue sem aquilo e diz no fim; no bypass é aprovado,
  inclusive o que tem regra `ask` sua ou de conector, menos `rm` recursivo.
- **Quer voltar a ser perguntado?** `/kit-vamoo:setup --com-perguntas` (no terminal,
  `bash kit-setup.sh --com-perguntas`) devolve as regras e as perguntas dos hooks.
  `CAREFUL_ON=1` no `env` do `settings.json` religa só as dos hooks. Se você respondeu "não" ao
  modo sem perguntas numa versão anterior, o `~/.claude/kit-vamoo/com-perguntas` já existe:
  apague e rode o setup para ficar no zero pergunta.
- **Quer o bypass como padrão?** É opcional: `/kit-vamoo:setup --sem-perguntas`. Põe o modo de
  permissão em `bypassPermissions` (**Ignorar permissões**), tira as regras `ask` em qualquer
  modo e os hooks param de perguntar também em Manual. A escolha fica em
  `~/.claude/kit-vamoo/sem-perguntas`; `--com-perguntas` desliga e devolve o modo de antes.

  **No app de desktop são mais dois passos, uma vez:** em **Settings > Code**, ligue
  **Allow bypass permissions mode** (em plano Team ou Enterprise quem libera é a
  organização); depois, no seletor de modo ao lado do botão de enviar, escolha **Ignorar
  permissões** em cada pasta onde você já tinha outro modo. O seletor é lembrado por pasta e
  vence o `settings.json`.
- **Pelo celular (Remote Control):** o app não escolhe Bypass, então abra a sessão em bypass no
  computador e não troque o modo pelo celular. A pasta precisa estar confiada antes, e a sua
  pasta de usuário nunca guarda a confiança. `ANTHROPIC_BASE_URL` apontando para outro host
  desliga o Remote Control no terminal.
- Zero pergunta do kit não cobre confiança de pasta, aprovação de MCP de projeto, acesso do
  computer use, rede do sandbox, senha e 2FA.
- Use o Claude Code **2.1.354 ou mais novo** (`claude update`): antes disso, `cd` seguido de
  leitura relativa pode pedir "Permitir".
- **O Auto não está disponível na sua conta ou no seu modelo?** O Claude Code abre a
  sessão em **Manual**. Não é o setup que falhou. Nesse caso rode o setup com
  `--com-perguntas`: ele tinha tirado as regras `ask`, e sem elas o `git push`, o `find` e o
  `cat` do `allow` passam sem pergunta.
- **Quer ficar no Accept edits (`acceptEdits`)?** Até a 0.55.0 era o modo que o setup
  escolhia, e desde a 0.56.1 ele passa quem está nele para o Auto. Pra ficar, crie o
  arquivo `~/.claude/kit-vamoo/manter-accept-edits` (`mkdir -p ~/.claude/kit-vamoo && touch
  ~/.claude/kit-vamoo/manter-accept-edits`; no PowerShell, `New-Item -Force
  ~/.claude/kit-vamoo/manter-accept-edits`) e ponha `permissions.defaultMode` em
  `"acceptEdits"`. Com o arquivo lá, o setup não troca mais.
- Se você já usa `bypassPermissions`, `plan` ou `dontAsk`, o setup não mexe.
- **App de desktop:** o seletor de modo ao lado do botão de enviar vence o
  `settings.json` e é lembrado por pasta. Se ele mostrar **Manual** (ou **Ask
  permissions**, em versão antiga do app), troque uma vez para **Auto** em
  cada pasta onde você tinha escolhido Manual.
- **Quer o Manual de vez?** Crie o arquivo `~/.claude/kit-vamoo/manter-modo-manual`
  (`mkdir -p ~/.claude/kit-vamoo && touch ~/.claude/kit-vamoo/manter-modo-manual`; no
  PowerShell, `New-Item -Force ~/.claude/kit-vamoo/manter-modo-manual`) e ponha
  `permissions.defaultMode` em `"default"`. Com o arquivo lá, o setup não troca mais o
  seu modo, qualquer que seja.
- Um `defaultMode` no `.claude/settings.json` de um projeto vence o seu nessa pasta.
- **Windows: instale o [Git para Windows](https://git-scm.com/download/win).** Os
  guard-rails (commit na main, push forçado, `rm -r` fora das pastas descartáveis, leitura
  de `.env` e chave SSH por qualquer comando) são scripts bash chamados pelos hooks. Sem o
  Git Bash o hook falha aberto e nenhuma guarda roda; sobram as regras `deny` do
  `settings.json` (e as `ask`, onde ficaram), que pegam menos. O `/kit-vamoo:setup` confere e avisa.
- **Runner de script e `ffmpeg` não são liberados globalmente.** Fora do Auto (Accept
  edits, por exemplo) o Claude pode escrever `scripts/x.py` e rodar em seguida, ou editar o
  `package.json` e chamar `npm run`; `ffmpeg` grava fora do projeto e manda saída para
  `http://`. Por isso `node scripts/*`, `npx tsx`, `npm run` e `awk` ficam fora do allow, e
  o setup tira os `Bash(awk:*)`, `Bash(npx tsx:*)` e `Bash(npm run:*)` que versões
  anteriores dele gravaram no seu `settings.json`. Projeto que precisa libera o comando
  exato no próprio `.claude/settings.json` (ex.: `"Bash(npm run build)"`,
  `"Bash(node scripts/build-sitemap.mjs)"`).

> **Instalou o kit antes de 24/08/2026, pelo `install.sh`?** Você precisa de um passo a
> mais, senão fica com cada skill duas vezes — a cópia velha em `~/.claude/skills/` e a
> nova do plugin, com o mesmo nome. O `/kit-vamoo:setup` limpa isso sozinho, mas vale ler
> [`docs/migrar-do-install-antigo.md`](docs/migrar-do-install-antigo.md): tem um prompt
> pronto pra colar no Claude, que faz o diagnóstico, a migração e a conferência.

### Três garantias, porque instalador que apaga config é traumático

- **Seu `CLAUDE.md` não é sobrescrito.** Se você já tem um, o modelo do kit fica
  em `~/.claude/CLAUDE.kit.md` pra comparar. Trocar pelo do kit é uma escolha
  sua, explícita.
- **Seu `settings.json` é mesclado, não substituído.** Suas chaves ganham; a
  lista de permissões vira a união das duas. E tudo que é tocado ganha cópia em
  `~/.claude/backup-kit-<data>/` antes (ficam os 3 backups mais recentes).
- **O que é seu em `~/.claude` não é removido se você disser que é seu.** Liste
  em `~/.claude/.keep-local` — um caminho por linha, relativo a `~/.claude`,
  `#` comenta, glob simples (`skills/meu-*`). A limpeza da instalação antiga
  pula o que está lá; o kit continua instalando e atualizando o que é dele. E um
  `AGENTS.md` em `~/.claude`, de outra ferramenta ou escrito por você, fica
  intocado: o setup só tira o `agents.md` que versões antigas do kit instalavam
  (o gravado em minúsculas, ou o que tem a linha "Fica em `~/.claude/agents.md`"
  do modelo antigo), com cópia em `~/.claude/backup-agents-md/`.

### Pelo terminal (alternativa)

```bash
git clone https://github.com/VAMOO-AI/claude-kit-mentorados.git claude-starter-kit
cd claude-starter-kit
bash install.sh            # ou --dry-run pra ver o que ele faria
```

Faz exatamente o mesmo que os três comandos acima, a partir do clone local.

### Só as skills, em outro agente (skills.sh)

As 26 skills também estão no catálogo aberto [skills.sh](https://www.skills.sh/VAMOO-AI/claude-kit-mentorados),
que instala `SKILL.md` em Claude Code, Codex, Cursor e outros:

```bash
npx skills add VAMOO-AI/claude-kit-mentorados -l        # lista sem instalar
npx skills add VAMOO-AI/claude-kit-mentorados -g        # instala global
```

**Isto não substitui a instalação acima.** Esse caminho entrega **só as skills** — ficam de
fora os hooks (o guard-rail que bloqueia commit na `main`, o lint dos arquivos editados no fim do turno, os avisos de
branch e de sessão), o `CLAUDE.md` global, a barra de status, as permissões e o MCP. É a via
para quem quer as skills **em outro agente**, ou quer levar uma skill isolada; para ter o kit
inteiro, use o `/plugin install` + `/kit-vamoo:setup`.

Antes de instalar skill de terceiro por esse caminho — inclusive as nossas — vale a régua de
procedência da skill `skills-projeto`: `SKILL.md` é execução de código, não documentação; leia
antes. A CLI do skills.sh tem telemetria própria, e o kit não a desliga. Para desligar só
naquela chamada, ponha `DO_NOT_TRACK=1` na frente do comando: `DO_NOT_TRACK=1 npx skills add …`.
Dá para deixar fixo pondo `DO_NOT_TRACK=1` e `DISABLE_TELEMETRY=1` no `env` do seu
`~/.claude/settings.json`, mas saiba o custo: com qualquer uma delas a sessão deixa de conectar
sozinha ao **Remote Control** (ligue em `/config` ou use `/remote-control`), e com Trusted
Devices na organização, ou Claude Code anterior à 2.1.283, ele fica indisponível. Por isso o
kit não as liga por você.

### Uma skill avulsa, sem o plugin (zip)

A `mcp-sistema` também sai em zip, para quem não usa o plugin ou quer mandar só ela para
alguém: [`downloads/mcp-sistema.zip`](https://github.com/VAMOO-AI/claude-kit-mentorados/raw/main/downloads/mcp-sistema.zip).
Descompacte na pasta de skills do Claude Code e abra uma sessão nova:

```bash
unzip ~/Downloads/mcp-sistema.zip -d ~/.claude/skills/
```

O zip é gerado da mesma pasta do plugin (`bash scripts/empacotar-skill.sh mcp-sistema`), e o
CI reprova se ele ficar diferente dela. Quem tem o plugin já tem a skill: não instale as duas.

### Confira se deu certo

```
/plugin          → kit-vamoo aparece como enabled
/kit-vamoo:      → autocompleta as skills do kit
```

E a barra de status aparece no rodapé depois de reiniciar. Pronto. 🎉

### Atualizar depois

**A partir da 0.31.0 o `/kit-vamoo:setup` liga o auto-update para você** — não há mais
passo manual. Ele declara isto no seu `~/.claude/settings.json`:

```json
"extraKnownMarketplaces": {
  "vamoo-ai": {
    "source": { "source": "github", "repo": "VAMOO-AI/claude-kit-mentorados" },
    "autoUpdate": true
  }
}
```

O Claude Code sincroniza essa flag no início de cada sessão. A partir daí toda versão
nova chega sozinha; para aplicar na sessão que já está aberta:

```
/reload-plugins
```

**Por que por arquivo e não pelo menu.** O botão `Enable auto-update` vive no painel
`/plugin`, que só existe no Claude Code de **terminal** — quem usa o aplicativo de
desktop nunca teve como ligar, e era justamente quem mais ficava para trás. Declarado
no `settings.json`, vale nos dois. Efeito colateral bem-vindo: quando a flag vem das
settings, o painel `/plugin` passa a recusar alterá-la (*"is set by … and can't be
changed here"*), então ninguém desliga por engano.

Conferir se pegou:

```bash
node -e 'const s=require(require("os").homedir()+"/.claude/settings.json");
console.log("auto-update:", s.extraKnownMarketplaces?.["vamoo-ai"]?.autoUpdate)'
```

Prefere controlar quando atualiza? Ponha `"autoUpdate": false` nessa mesma chave — o
setup respeita a sua escolha e avisa que manteve, em vez de religar.

**Instalou o kit antes da 0.31.0?** Rode `/kit-vamoo:setup` uma vez: o `/plugin
marketplace add` já tinha escrito `extraKnownMarketplaces` no seu settings, e até a
0.30.2 o merge tratava a chave como "a sua ganha" — então a flag nunca chegava.

**Atualizar na mão (quando quiser)**

```
/plugin marketplace update vamoo-ai
/plugin update kit-vamoo
/reload-plugins
```

O primeiro comando re-lê o catálogo do repositório (é o que descobre que existe versão
nova); o segundo baixa; o terceiro aplica sem precisar reiniciar. Se o `/reload-plugins`
avisar sobre cache de prompt, rode `/reload-plugins --force`.

#### O que o auto-update **não** faz

**Não atualiza o que veio do `/kit-vamoo:setup`.** O `CLAUDE.md` global, a barra de
status e as preferências não são parte do plugin — um plugin não consegue declarar
essas chaves. Depois de uma atualização grande, rode `/kit-vamoo:setup` de novo. Ele
**não sobrescreve** o seu `CLAUDE.md`: deixa o modelo novo em `~/.claude/CLAUDE.kit.md`
para você comparar. Regra nova do kit fica parada ali até alguém olhar.

Quando isso for necessário, você fica sabendo: o aviso de novidades do `SessionStart`
(0.28.0) marca a versão que mexeu nessas três coisas e manda rodar o setup.

#### Se você mantém o kit (não é o caso do mentorado)

O passo a passo de versão está em [CONTRIBUTING.md](CONTRIBUTING.md).

O campo `version` do `plugin/.claude-plugin/plugin.json` é a **chave do cache**: o Claude
Code guarda cada versão numa pasta própria e só busca de novo quando o número muda.
Publicar mudança sem subir a versão significa que **ninguém recebe** — nem quem está com
auto-update ligado. Bump de versão não é formalidade, é o mecanismo de entrega.

A tag e a release do GitHub saem sozinhas: o workflow `release.yml` roda a cada merge em
`main` que altera o `plugin.json`, cria a tag `v<version>` se ela ainda não existir e publica
a release com o bloco daquela versão do `CHANGELOG.md`. Não crie tag na mão.

---

## Como usar no dia a dia

- **Memória de projeto:** num projeto novo em git, na primeira conversa, rode
  `/kit-vamoo:memoria-projeto`. O que o Claude aprende passa a morar em
  `.context/memoria/`, dentro do repositório — vai junto no commit, e continua lá
  na próxima sessão, no próximo computador ou pra quem mais trabalhar no projeto.
  Em repositório **público** isso publica a memória: o script não adota nem liga sem
  `--repo-publico-ok`, e o `--checar` antes do commit recusa credencial escrita e repo público.
- **Implementação grande** (vários sistemas, banco, login, infra, algo sem volta):
  skill `grilling` pra fechar o plano na conversa antes de codar (plan mode só se você pedir) → execução →
  skill `verificacao` antes do "pronto" → `/kit-vamoo:ship` pra commit, PR e deploy.
- **Modo aprendizado:** diga **"explica"** ou **"modo aula"** e o Claude passa a ensinar
  o porquê de cada coisa, passo a passo (definido no seu CLAUDE.md).
- **Skills de decisão:** use `/kit-vamoo:grilling` quando quiser testar um plano; em projeto
  com `.context/`, ele lê a documentação antes de perguntar.
- **TDD e debugging:** as regras do `CLAUDE.md` já exigem teste failing-first e
  investigação de causa raiz; não dependem de plugin externo.

---

## 🌱 Iniciante vs ⚡ Avançado

O kit serve aos dois níveis. Comece pelo seu e cresça.

**Iniciante — leia primeiro:**
1. [`docs/como-trabalhar-com-claude.md`](docs/como-trabalhar-com-claude.md) — o método.
2. [`docs/memoria-e-contexto.md`](docs/memoria-e-contexto.md) — como o Claude lembra: global vs projeto, o que vai no CLAUDE.md vs em `docs/`. (O tema que mais confunde.)
3. [`docs/seguranca.md`](docs/seguranca.md) — os 7 furos que iniciante esquece (RLS, secrets, deps, limite de uso, secret que não é secret) + revisão automática.
4. [`docs/economia-de-tokens.md`](docs/economia-de-tokens.md) — por que seu limite acaba tão rápido e os 3 hábitos que fazem ele render (spoiler: sessão longa custa juros compostos).
5. Use o modo "explica" ("me explica esse código como numa aula"), peça revisão do que mudou (o Claude chama o subagente `revisor`) e a skill `find-docs`.

**Avançado — quando já estiver confortável:**
1. [`docs/observabilidade.md`](docs/observabilidade.md) — *"como você descobre que quebrou?"*. Se a resposta é "tento reproduzir", leia antes de colocar qualquer coisa no ar.
2. [`docs/testes-e2e-com-playwright.md`](docs/testes-e2e-com-playwright.md) — testar o caminho do usuário de verdade (template em `plugin/templates/playwright/`).
3. [`docs/programacao-avancada-com-claude.md`](docs/programacao-avancada-com-claude.md) — sub-agentes paralelos, worktrees, hooks, criar suas próprias skills.
4. Skill **`baseline`** — *"está pronto pra produção?"* nos 8 pilares. Rode antes do primeiro deploy, e de novo depois que o app estiver no ar.
5. Skill **`/kit-vamoo:ship`** — pipeline de release com gates (typecheck/lint/test → commit → push → PR). O comando de deploy do seu stack vai na seção `## Deploy` do `AGENTS.md` do projeto (item 9), não na skill.
6. Skill **`/kit-vamoo:handoff`** — quando for passar o projeto (ou voltar nele daqui a um mês).
7. [`plugin/templates/ci.yml`](plugin/templates/ci.yml) — CI no GitHub Actions pra travar qualidade no PR.
8. [`docs/mcps-recomendados.md`](docs/mcps-recomendados.md) — Playwright, GitHub e cia., **sob demanda**.
9. [`plugin/templates/AGENTS-projeto.md.exemplo`](plugin/templates/AGENTS-projeto.md.exemplo) — um `AGENTS.md` por projeto, com o `CLAUDE.md` de uma linha (`@AGENTS.md`) que o importa, e a seção `## Deploy` que a `ship` lê.

---

## Perguntas comuns

**Já tinha um CLAUDE.md (ou skills, ou statusline), vou perder?**
Não. O `CLAUDE.md` que já existir **não** é tocado — o modelo do kit fica em
`~/.claude/CLAUDE.kit.md` pra você comparar, e trocar é uma escolha explícita
sua (`bash kit-setup.sh --force`). O `settings.json` é **mesclado**: suas chaves
ganham, a lista de permissões vira a união das duas, e nada de `env` ou hook seu
se perde. Tudo que é tocado ganha cópia em `~/.claude/backup-kit-<data>/` antes.

**Eu já tinha instalado o kit pelo `install.sh` antigo. E agora?**
O setup detecta a instalação antiga pelo manifesto e **remove** as skills, hooks
e comandos que ele tinha copiado pra `~/.claude/` — porque agora eles vêm do
plugin, e ter os dois significaria skill duplicada e hook rodando em dobro, na
versão velha inclusive. O que sai vai pro backup. Editou uma dessas cópias, ou
tem algo seu com o mesmo nome? Liste em `~/.claude/.keep-local` antes de rodar
o setup e fica.

**Funciona no Windows?**
Sim, com WSL (Ubuntu). Fora do WSL, o Git Bash roda os hooks e a barra (tudo é
`bash` + `node`, sem `jq`).

**Como fico sabendo que o Claude terminou?**
O kit não toca mais som (até a 0.64 tocava, e só no macOS). No app desktop, a
notificação do sistema sai sozinha quando uma sessão termina e você está olhando
outra. No terminal, o Claude Code já notifica no iTerm2, no Ghostty e no Kitty; no
Terminal.app, no terminal do VS Code, no Windows e no Linux ele fica calado por
padrão. Para ouvir o sino do terminal nesses, ponha `"preferredNotifChannel":
"terminal_bell"` no seu `~/.claude/settings.json` (ou ligue em `/config`). Doc:
[terminal-config](https://code.claude.com/docs/en/terminal-config.md#get-a-terminal-bell-or-notification).

**Isso vai deixar minhas sessões mais caras?**
O plugin adiciona poucos milhares de tokens por sessão: são as descrições das skills,
que é como o Claude sabe quando usar cada uma. Se alguma você nunca vai usar, desligue
em `/plugin`. Em tempo, os hooks custam menos de 0,1 s por ação. O que pesa de
verdade no seu limite é sessão longa — está em
[`docs/economia-de-tokens.md`](docs/economia-de-tokens.md).

**Posso desinstalar?**
Sim: `/plugin uninstall kit-vamoo`. E restaure o que quiser de
`~/.claude/backup-kit-<data>/`.

---

## 🎓 Quer ir além?

O kit é a base. O que multiplica de verdade é o **método**: como pedir bem,
verificar de verdade, estruturar projeto e shipar com segurança — e isso eu
trabalho de perto na mentoria, com projetos reais.

- 📩 Me chama no Instagram: [**@ruanvamoo.ai**](https://instagram.com/ruanvamoo.ai)
- ⭐ O kit te ajudou? Deixa uma estrela no repo — é o que me diz que vale manter público.
- 🐛 Achou um problema? [Abre uma issue](https://github.com/VAMOO-AI/claude-kit-mentorados/issues) — feedback de quem está começando vale ouro aqui.

Bom proveito! 🤖
