# ⚡ Programação avançada com o Claude

Pra quem já programa e quer extrair o máximo. Isto é a "camada de cima" do guia
básico — assume que você já entende git, testes e linha de comando.

A ideia central: **o Claude rende muito mais quando você lhe dá método e estrutura**,
não só pedidos soltos. Abaixo, os mecanismos que mais elevam o nível.

---

## 1. Skills: deixe o Claude seguir métodos, não improvisar

Skills são "manuais" que o Claude carrega sozinho quando a tarefa casa. O kit já traz
skills de processo que trocam "improviso" por método:

- **`grilling`** — interroga um plano grande até fechar antes de codar.
- **`verificacao`** — como testar de verdade antes de dizer "pronto" (ramos, UI, runners, erro de prod).
- **`orquestracao`** — divide trabalho independente entre vários subagentes em paralelo.
- **`worktrees`** — isola trabalho em git worktrees quando há vários terminais no mesmo projeto.
- **`find-docs`** / **`ship`** / **`secscan`** — busca doc oficial, release com gates, scan de segurança.

Você pode invocar de propósito: *"usa a skill verificacao antes de fechar"*.

> **Crie as suas.** Quando você se pega repetindo a mesma instrução em toda sessão,
> isso é uma skill esperando pra nascer. Peça: *"cria uma skill que faça X"*. Skills
> ficam em `~/.claude/skills/<nome>/SKILL.md` (global) ou `.claude/skills/` (do projeto).
> E teste a skill como testaria código: [`docs/testar-skills-sob-pressao.md`](testar-skills-sob-pressao.md)
> mostra como montar um cenário em que furar a regra é a escolha confortável e
> ver se a skill segura — sem ela (RED) e com ela (GREEN).

---

## 2. Sub-agentes e paralelismo

Pra tarefas independentes (ex.: revisar 8 arquivos, renomear em vários módulos), o Claude
pode disparar **sub-agentes em paralelo**. Eles trabalham isolados e reportam de volta.

Regras (estão no seu `~/.claude/subagentes.md`):
- Sub-agentes são **read-only por padrão** (exploração). Edit/Write fica na conversa principal.
- Para writes paralelos, cada agente recebe um **contrato de escopo** (arquivos que pode tocar).
- Eles não podem dizer "passou" sem rodar e colar o output.

Quando usar: *"investiga esses 5 módulos em paralelo e me traz um resumo de cada"*.
Quando NÃO usar: tarefa pequena ou com dependência sequencial — o overhead não compensa.

**Leitura avançada:** o repo [aipromptguide-workflows](https://github.com/Blakeem/aipromptguide-workflows)
(MIT) traz workflows multi-agente prontos (debug, migração, decisão) e o melhor texto que conhecemos
sobre **design de sistemas multi-agente**: [Workflow Principles](https://github.com/Blakeem/aipromptguide-workflows/blob/main/principles/WORKFLOW-PRINCIPLES.md)
— por que conteúdo viaja por arquivo (não por paráfrase), como um revisor "cego" evita viés, e como
loops de review convergem em vez de girar pra sempre. Pesado pra quem está começando; ouro quando
você já orquestra sub-agentes.

---

## 3. Git worktrees: trabalho isolado sem trocar de branch

Worktree = uma cópia do repo em outra pasta, numa branch separada, sem mexer no seu
diretório atual. Ótimo pra tocar uma feature arriscada sem poluir o working tree.

Peça: *"cria um worktree pra essa feature"* (a skill `worktrees` cuida).
Ao terminar: faça merge/PR e limpe a worktree e a branch.

---

## 4. Hooks: automação que dispara sozinha

Hooks rodam comandos automaticamente em eventos do Claude Code. O plugin do kit já traz
alguns: anota cada arquivo editado e, no fim do turno, roda o `eslint` nos JS/TS da sessão e devolve os erros ao Claude para ele corrigir (sem `--fix`); antes de
todo comando, barra commit na `main` e pede confirmação no destrutivo.

Hook é código que roda a **cada** ação — vale medir. O dispatch do dotcontext é o exemplo
do kit. Até a 0.18.0 ele rodava depois de todo `Write`/`Edit`/`Bash`: 1,27 s por chamada
para devolver `{"continue":true}` sem tocar arquivo nenhum. Ficou só na abertura da sessão
e, na 0.39.0, saiu de lá também: o dotcontext 1.1.1 recalcula a impressão digital do repo
a cada sessão lendo todo arquivo, inclusive `node_modules` aninhado e worktrees, e com o
teto de 10 s a maioria das execuções era cortada no meio. Na 0.56.0 o MCP saiu também: quase
ninguém usava, o projeto parou de ser atualizado e a leitura de arquivo dele não respeitava o
bloqueio de `.env` do `settings.json`.

Outros úteis pra você adicionar:
- Rodar testes do módulo afetado depois de salvar.
- `gitleaks` antes de commitar (pega secret vazando).
- Notificação custom quando o Claude termina.

Configure via a skill `update-config` ou editando `~/.claude/settings.json` (chave `hooks`).

---

## 5. /ship: release com portões de verificação

O kit traz a skill **`ship`**. Diga *"/kit-vamoo:ship"* (o `/ship` sozinho é o comando nativo, sem estes gates) ou *"manda pra prod"* e o Claude roda:
pré-voo (`pwd`/branch) → typecheck/lint/test (gates duros, output colado) → conventional
commit → push → PR via `gh`. Deploy é passo adaptável ao seu stack.

O ponto: ele **não deixa você dizer "passou" sem provar**. Edite o passo de deploy da
skill com o comando do seu projeto.

---

## 6. Projetos sérios: plano, memória e documentação

Além do `/kit-vamoo:memoria-projeto` na primeira sessão, em projetos grandes:
- Implementação grande (vários sistemas, banco, login, infra, algo sem volta): skill `grilling` + plan mode pra fechar o plano antes de codar → execução → skill `verificacao` antes de dizer "pronto" → `/kit-vamoo:ship` pra commit, PR e deploy.
- Documente decisões de arquitetura em `.context/docs/` — vira contexto permanente.
- Regras do projeto no `AGENTS.md` da raiz (Claude/Codex/Cursor leem o mesmo arquivo); o `CLAUDE.md` do projeto só importa, com a linha `@AGENTS.md`.
- Cada coisa num lugar só: regra no `AGENTS.md`, conhecimento em `.context/` — sem cópia espalhada pelo repo.

---

## 7. CI: trave a qualidade no PR

Use o template em [`plugin/templates/ci.yml`](../plugin/templates/ci.yml): roda typecheck + lint + test
em todo PR. Branch só entra na `main` com o verde. É a versão "time" do verify-don't-claim.

> **Cuidado ao testar comando de CI no terminal do Claude.** O `grep` que roda direto no
> terminal do Claude Code não é o do sistema: é um atalho para outro programa (ugrep), e
> ele devolve o **exit code** ao contrário em `-v` quando nada é impresso:
>
> ```
> $ printf 'docs/a.md\nsrc/x.ts\n' > /tmp/t
> $ grep          -qvE '^docs/' /tmp/t ; echo $?   # terminal do Claude → 1
> $ /usr/bin/grep -qvE '^docs/' /tmp/t ; echo $?   # grep do sistema    → 0
> ```
>
> Isso importa quando o CI decide algo pelo exit, como "este PR mexe em código fora de
> `docs/`?". Testado no terminal do Claude, um filtro correto diz que um PR com
> `src/lib/drive.ts` não toca código — e você perde tempo "consertando" um regex que não
> tinha defeito. O mesmo vale para `grep -v ... > /dev/null`. Sem `-q` e imprimindo na
> tela, os dois concordam. Dentro de `bash -c '...'` ou de um script `.sh` o atalho não
> vale e o grep já é o do sistema. Para testar comando de CI, container ou servidor que
> depende do exit do `grep`, use `/usr/bin/grep`.

---

## 8. MCPs: dê novas mãos ao Claude

MCPs conectam o Claude a serviços (banco, browser, GitHub). O kit não instala nenhum: veja
[`docs/mcps-recomendados.md`](mcps-recomendados.md) pra adicionar
Playwright (testar UI de verdade), GitHub (PRs/issues) e outros — **sob demanda**, não
todos de uma vez.

---

## 9. Quebrar um arquivo gigante sem quebrar o app

Arquivo com mais de 300 linhas é um **aviso**: diz onde olhar, não trava nada. Quando for
mexer, peça ao Claude para quebrar **por responsabilidade**, nunca por número de linha:

| Corte | Como você reconhece |
|---|---|
| Tipos | `type`/`interface` que outros arquivos também usam |
| Conta × acesso | função que só calcula ao lado de função que chama o banco ou uma API |
| Estado × tela | componente com `useEffect`/fetch e uma tela enorme embaixo |
| Pedaço que outro quer | alguém já copiou aquele trecho em outro lugar |

O que sobra e não se encaixa em nenhum vira `utils.ts`? Isso não é corte, é bagunça com
outro nome. Se não há corte natural, o certo é parar: um arquivo grande e coerente é
melhor que três pequenos amarrados.

Três cuidados que o Claude esquece:

1. **O arquivo antigo vira um "re-export"** (`export { calcularTotal } from './precos-calculo'`):
   ninguém que importava dele precisa mudar.
2. **Type-check do projeto inteiro depois**, não só do arquivo. Ao mover uma função, o tipo
   que o TypeScript adivinhava pode ficar mais frouxo e quebrar quem usa, em arquivos que
   ninguém abriu.
3. **Lint de novo depois**: mover 120 linhas para um arquivo que já tinha 220 só troca um
   aviso por outro. E nada de "compactar" o código para caber no limite.

Um arquivo por commit, numa branch, e pare a cada três para revisar o diff. Ideia de
soumatheusgomes/vibe-coding-toolkit (MIT).

---

## Mentalidade do usuário avançado

- **Estrutura > pedido solto.** Skill, worktree, contrato de escopo — o método multiplica.
- **Gates não-negociáveis.** Nada de "passou" sem output. Nada de deploy sem `pwd` certo.
- **Automatize o repetitivo.** Repetiu a instrução 3x? Vira hook ou skill.
- **Causa raiz, sempre.** 2 fixes de superfície falharam? Pare e vá vertical.
- **O Claude é alavanca, não piloto automático.** Você ainda revisa o diff.
