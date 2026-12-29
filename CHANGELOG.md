# Changelog

Mudanças notáveis do kit. Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/).
Mentorado: **desde a 0.31.0 o `/kit-vamoo:setup` liga o auto-update para você** — ele
declara `extraKnownMarketplaces.vamoo-ai.autoUpdate: true` no seu `settings.json`, o que
funciona também no aplicativo de desktop (onde o painel `/plugin` não existe). Instalou
antes disso? Rode o setup uma vez. Para aplicar uma atualização na sessão aberta:
`/reload-plugins`. Veja **Atualizar depois** no README — inclusive o que o auto-update
NÃO cobre.

Mantém o kit? O passo a passo de versão está no [CONTRIBUTING.md](CONTRIBUTING.md).

## [0.126.0] — 2026-12-29

### Adicionado

- **`ship`**: antes do merge, ler comentários e reviews do PR. Comentário pode segurar o merge, nunca liberar.
- **`revisor`**: confere os dois lados de cada limite e aponta mock que diverge do comportamento real da dependência.

### Corrigido

- **`git-sync`**: mural da equipe que só diz `(nenhum)` sob `## Ativos` conta como vazio e não gera mais aviso. Recado que contém a palavra "nenhum" continua avisando.

## [0.125.0] — 2026-12-28

### Adicionado

- **`permission-request.sh`** (PermissionRequest) e **`pergunta-em-auto.sh`** (PreToolUse de `AskUserQuestion`): respondem no modo sem pergunta.
- **`kit-setup.sh`**: aviso para Claude Code anterior à 2.1.354.
- **`merge-settings.js`**: `--sem-ask-de-comando=fora-do-manual` e aviso de `ANTHROPIC_BASE_URL` (no settings ou no shell, sem imprimir o valor).
- **`scripts/espera-ci.sh`**: espera o CI do PR ou do commit, sai no primeiro vermelho e refaz só o job que o GitHub cancelou sem máquina.
- **`ship`**: o corpo do PR leva a seção "Em aberto".

### Mudado

- **`check-careful`**: em `auto`, `bypassPermissions`, `dontAsk` e com `sem-perguntas`, nada pergunta; só `.env` para a conversa e credencial para fora são negados. O que passa fica no `decisoes.tsv` como `passou`.
- **Regra `ask` sua ou de conector**: em Auto é recusada e em Ignorar permissões é aprovada, sem parar a sessão. `rm` recursivo que o Claude Code ainda fosse perguntar é recusado, com o jeito de refazer. `--com-perguntas` devolve as perguntas.
- **Aviso do modo sem perguntas**: uma linha no primeiro prompt da sessão.
- **`session-start`**: o fetch do aviso de branch roda em segundo plano (o aviso pode chegar uma sessão depois).
- **`session-size-guard`**: avisos em 300K e 500K.
- **Setup**: zero pergunta é o padrão em Auto e bypass; as `ask` de comando do kit saem do `settings.json` (ficam em Manual, Accept edits e Plan; `--com-perguntas` devolve). `--sem-perguntas` passa a ser só o bypass como padrão e o zero pergunta também em Manual.
- **`CLAUDE-global.md` e `subagentes.md`**: zero pergunta em Auto, Ignorar permissões e no modo sem perguntas; em Manual e Accept edits, confirmação só da lista nomeada.
- **`grilling`**: no modo sem perguntas, decide e declara.
- **`ship`**: os passos que esperavam resposta vão para `Pendente`.
- **`test-lint-instrucoes`**: regra R5 para o zero pergunta nos templates.
- **Skills**: onde havia parada para pergunta e existe caminho seguro, a skill segue e deixa o resto em `PENDENTE:`.
- **`limpeza-mac`**: um OK só para o plano; no modo sem perguntas, só o que se refaz ou tem ledger.
- **`orquestracao`**: quando usar `haiku`, `sonnet` e `opus`, e o brief leva objetivo e restrições globais.
- **`n8n-workflow-agent`**: simulador de conversa no Opus 5.6. Organização com zero data retention usa `modelo: "claude-opus-5-5"`.

### Corrigido

- `curl.exe` com `.env` no modo sem pergunta.
- `test-pre-bash` não grava mais no `decisoes.tsv` de quem roda.
- Aviso de `DISABLE_TELEMETRY`/`DO_NOT_TRACK` não diz mais que desliga o Remote Control; seção citada pelo setup com o nome certo.
- **`ship`**: a espera do CI não usa mais `gh pr checks --watch`, que sai 0 com job cancelado.
- **`audit-multidim`**: subagente que morre não sai mais como área limpa, finding rejeitado ou cobertura completa.
- **`n8n-workflow-agent`**: resposta fora do schema é reenviada uma vez e depois vira erro de infra.

### Removido

- **`block-cd-leitura-relativa`**: o Claude Code 2.1.354 corrigiu o pedido de aprovação que ele evitava.

## [0.124.2] — 2026-12-25

### Mudado

- **`worktrees`**: no Mac, o `node_modules` de um worktree novo vem por clone de outro worktree (`cp -cRp` + `npm install --no-save`): 5 MB no lugar de 430 num projeto de teste, com a mesma árvore. `npm ci` depois do clone desfaz a economia.
- **`limpeza-mac`**: com o OrbStack em uso, mede imagem sem container e volume anônimo solto e apaga pela lista conferida. Volume com nome fica.

### Corrigido

- **`limpeza-mac`**: a referência dizia que o espaço do Docker só voltava com `orb stop`. Ele volta na hora.

## [0.124.1] — 2026-12-25

### Corrigido

- `check-careful` e `block-delete-branch-with-children`: com o disco cheio no macOS, decidem igual. O bash 3.2 grava `<<<` e heredoc em arquivo temporário; sem espaço, o laço não rodava e `rm -rf` fora do projeto, leitura de `.env`, push na main e merge que apaga branch com PR filho passavam sem pergunta.
- `check-careful` e `path-rules`: gravação de log que falha não quebra mais o JSON da resposta.
- `path-rules` e `pre-prompt`: a regra do arquivo e o aviso do prompt chegam também com o disco cheio.

## [0.124.0] — 2026-12-25

### Corrigido

- `n8n-workflow-agent`: o exemplo de PUT preserva `timezone`, `errorWorkflow` e as outras chaves de `settings`, e explica o que muda entre o n8n 1.122 e o 1.123.
- `n8n-workflow-agent`: o monitor de exemplo só avisa na segunda leitura ruim seguida, como manda a `monitoramento-infra`.
- `n8n-workflow-agent`: as referências concordam sobre o `staticData`: sobrevive a restart, não grava em execução manual e perde escrita em execuções simultâneas.
- `n8n-workflow-agent`: o exemplo de debounce guarda as mensagens no Redis. No `staticData`, duas mensagens seguidas não se viam e o agente respondia duas vezes.
- `check-careful`: `.env.*`, `.env.$X` e `.env.{a,b}` contam como arquivo `.env`. O ponto antes do curinga escondia o arquivo.
- `check-careful`: `find` com raiz fora do projeto que apaga o que acha (`-exec rm -r` ou `| xargs rm -r`) pergunta antes.

## [0.123.0] — 2026-12-24

### Adicionado

- `/kit-vamoo:setup` oferece o modo sem perguntas uma vez e grava a resposta. Quem disse não fica com `~/.claude/kit-vamoo/com-perguntas` e não é perguntado de novo.

### Mudado

- `CLAUDE.md` de exemplo: uma lista só do que pede confirmação. Código e migration ainda não aplicados não esperam "go".
- `CLAUDE.md` de exemplo: commit, push, PR e merge do próprio PR verde, e a limpeza de worktree com prova de merge, saem sem perguntar.
- Correção mecânica apontada em review entra direto e aparece no relatório.
- `monitoramento-infra`: um OK para o plano inteiro, em vez de um por comando.

### Corrigido

- `baseline`: o modo AUDITAR pode gravar em `secscan-reports/`, que a própria auditoria manda gerar.
- `check-careful`: comando que só cita o `.env` deixa de ser barrado nas formas medidas: `env-tem-chave.sh` depois de `do`, em variável ou dentro de `$( )`; `for f in .env*` e `F=.env` que só testam, listam ou carregam; `;` e `|` dentro das aspas de grep, jq, `git commit` e `gh pr`; `open` e `cmp -s`. Fora dessas formas, a decisão é a de antes.
- `check-careful`: deixa de perguntar em `TRUNCATE` como nome de privilégio, em `scp -F ~/.ssh/config` e em `find -name __pycache__ -exec rm`.
- `check-careful`: comando longo que cita `.env` ou `rm` não prende mais o hook. Um de 40 KB levava 14 s ou mais e agora leva 0,2 s.
- `check-careful`: o log de decisões registra a negação como `deny`, e não como `ask`.

## [0.122.0] — 2026-12-24

### Mudado

- Skills mais curtas: a história de medições e incidentes saiu do corpo, e os comandos, limites e armadilhas ficaram. A lista de skills que entra em toda sessão ficou menor.
- `secscan`: o relatório sai direto por padrão. Peça "modo pedagógico" para ter o conceito explicado em cada achado.
- `find-docs`: vale em dúvida de API, migração, breaking change e lib nova, e não antes de todo código com lib externa.
- `otimizar-app`: receitas novas para lentidão que só aparece no pico, tabela com arquivo morto e componente global que carrega a lista inteira.
- O `CLAUDE.md` de exemplo ficou mais curto e fala com quem já usa o Claude Code todo dia. Quem já tem o seu não perde nada: o modelo novo fica em `~/.claude/CLAUDE.kit.md`.

### Corrigido

- A barra de status não mostra mais `sem-thinking` no Opus 5.6 e no Sonnet 5.6.
- A documentação mostra `/kit-vamoo:secscan` e `/kit-vamoo:baseline`, em vez de frases que não abriam as skills.

## [0.121.0] — 2026-12-14

### Adicionado

- **`auditoria-seguranca`**: memória entre auditorias. `gerar-relatorio.py --verificar --anterior <findings antigo>` reprova achado antigo que some sem destino, id reaproveitado, aberto que persiste sem `desde` e aceite sem `revisto_em`; `findings.json` que já existia no commit auditado passa a exigir `--anterior`. O PDF ganha o quadro "Desde a auditoria anterior" com a idade do que continua aberto, e o gerador ganha `--listar`.
- **`auditoria-seguranca`**: campos `commit_auditado`, `versao_kit`, `fonte_tipo` e `revisto_em` no `findings.json`, cobrados pelo `--verificar`.
- **`auditoria-seguranca`**: inventário de rotas do App Router, `pages/api`, Server Actions e Edge Functions com contagem por tipo, e levantamento de SSRF em dois passos. Teste novo `tests/test-auditoria-sondas.sh`, com passo no CI.
- **`auditoria-seguranca`**: `sonda-idor.py` mede o IDOR diferencial só com leitura e grava um recibo com metadados; `matriz-supabase.sh --recibo` faz o mesmo para a matriz. O `--verificar` passa a cobrar esse recibo em todo achado `corroborado` por requisição.
- **`auditoria-seguranca`**: `denominador.py` conta os arquivos por categoria e inventaria rota, Server Action, Edge Function e webhook de n8n; o `--verificar` reprova categoria dada como medida sem nada contado.

### Mudado

- **`auditoria-seguranca`**: `findings.json` de auditoria antiga reprova no `--verificar` (faltam `commit_auditado`, `versao_kit` e `fonte_tipo`; `data` em dd/mm/aaaa). A geração do PDF sem `--verificar` continua funcionando.
- **`auditoria-seguranca`**: requisição avulsa sem recibo fica `lido`; `corroborado` por requisição só sai pela sonda ou pela matriz.

### Corrigido

- **`auditoria-seguranca`**: o IDOR diferencial dava prova falsa quando a negativa ecoava o id e perdia IDOR real quando o 404 ecoava o id. A regra passa a comparar a forma da resposta (`forma`, `nulos`, `sha_norm`).
- **`auditoria-seguranca`**: `matriz-supabase.sh` chamava de `negado`, com exit 0, o papel cujo JWT tinha expirado. Agora sai `nao_medido motivo=jwt_recusado` e exit 3.
- **`auditoria-seguranca`**: o trecho do código auditado conseguia fechar a cerca de código da issue e virar markdown vivo; caractere invisível e bidi chegavam ao PDF e à issue.
- **`auditoria-seguranca`**: o `--verificar` aceitava arquivo fora do repo, `corrigido` sem dizer onde está o fix e qualquer texto como fonte de `corroborado`.
- **`auditoria-seguranca`**: o grep de XSS só olhava `src/`, e os de handlers e SSRF não casavam Next + Supabase, devolvendo zero calado.
- **`auditoria-seguranca`**: os blocos `python3 -c` dos references e o gerador copiado para o repo importavam módulo plantado pelo alvo (`json.py`, `re.py`). Os blocos rodam com `-I` e o gerador tira o próprio diretório do `sys.path`.
- **`baseline`**: o finding de Edge Function orientava a descartar por `verify_jwt` ligado, e qualquer `headers.get(` contava como guard. Só leitura de header de credencial conta, e o texto diz que a anon legada passa no gateway.

## [0.120.1] — 2026-12-14

### Corrigido

- check-careful: no modo sem perguntas, filtro de `jq`/`yq`/`gh --jq` com a chave `env` e texto entre aspas que cita `.env` (padrão de grep, mensagem de commit) deixaram de ser negados; o arquivo de segredo passado como argumento continua barrado.

## [0.120.0] — 2026-12-14

### Adicionado

- **`memoria-link.sh`**: em repositório público não adota, não liga nem publica a memória sem `--repo-publico-ok`; sem `gh` ou rede avisa e segue.

### Mudado

- **`git-sync`, `worktrees`, `ship`**: a limpeza com prova aceita a instrução permanente no `CLAUDE.md` da pessoa, além do pedido na conversa; o `--cleanup-dry-run` roda sem perguntar.

### Corrigido

- **`memoria-link.sh`**: o gate de credencial reconhece token genérico (palavra de credencial + valor de 32+ caracteres), `ghp_`, `github_pat_`, `sk_live_`, `sbp_` e `sb_secret_`, e `--checar` roda antes de todo commit de memória (skill `memoria-projeto` §4).
- Setup sem Node.js não fecha mais em "Pronto.": marca a instalação pela metade, não grava o modo sem-perguntas e a abertura de sessão lembra de rodar `/kit-vamoo:setup` de novo depois de instalar o Node.
- `block-main-commit` pega o commit em main por outras formas do comando (`env`, `sudo`, `VAR=`, `git -C`, caminho do binário, subshell) e recusa `update-ref`/`branch -f` em main.
- `check-careful`: leitura de `.env` por `/usr/bin/grep`, `/bin/cat`, `/bin/ls` e `test` é recusada nos dois modos; `env-tem-chave.sh` segue liberado.
- As recusas dos dois hooks pedem para não refazer o efeito por outra via.

## [0.119.0] — 2026-12-11

### Skills

- `verificacao`: referência nova `agent-browser.md` para QA de URL pelo shell, com dogfood em subagente só leitura.

## [0.118.0] — 2026-12-10

### Corrigido

- **`baseline`**: o `quem-entra.py` lê o `maxAge` de cookie como produto de inteiros, sem `eval`. Antes, um `maxAge: 9**9**9` no repo analisado travava a varredura.

## [0.117.0] — 2026-12-10

### Corrigido

- **`limpeza-mac`**: a regra sobre `~/.claude/projects` não diz mais que o `cleanupPeriodDays` poda tudo. As sessões do app desktop só caem com `desktopSessionCleanupPeriodDays` e, sem essa chave, nunca são apagadas.

## [0.116.0] — 2026-12-10

### Adicionado

- **`agents/auditor.md`**: subagente read-only enxuto para juiz e critic de workflow, que nasce com ~17k de contexto em vez de ~79k. A `orquestracao` traz a regra de quando usar `agentType: 'kit-vamoo:auditor'`, e o `audit-multidim` já usa.
- **`scripts/skill-terceiro-check.sh`**: varredura de skill de terceiro antes de instalar. Acha `!`+crase e unicode invisível, sem acusar emoji legítimo, e lista os executáveis anexos.

### Mudado

- **`warn-branch-worktree`**: o teto do fetch na abertura da sessão cai de 5 para 2 s.
- **`secscan`** Fase 0.2: interroga as chaves de settings que rodam shell, o `env` versionado e o hook de plugin.
- **`revisor`**, `verificacao`, `worktrees` e `skills-projeto`: regras curtas sobre diff vazio, variação entre rodadas, `.env` em worktree e executáveis anexos de skill de terceiro.

### Corrigido

- **`verificacao`**: o `find-polluter.sh` lista todos os níveis de `**` no bash 3.2 do Mac (antes, 1 de 3 arquivos).
- **`lint-modificados`**: em worktree de `.claude/worktrees/`, o lint do Stop também pega o arquivo editado pelo Bash.
- **`pre-bash`**: a palavra-gatilho no UUID da sessão ou no cwd não abre mais o guard; o gatilho é reconfirmado no comando.
- **`ship`** e template `AGENTS-projeto`: `supabase db push` deixa de ser passo do agente (o deny nega). O gatilho da barra é `/kit-vamoo:ship`.
- **`auditoria-seguranca`**, `revisor`, `docs/seguranca.md` e `paridade.test.sql`: saem os ponteiros para seções do secscan cortadas na 0.115.0, e o grep de `.rpc` pega template literal.
- **`otimizar-app`**: a receita de TTFB filtra o que não é 200 antes do percentil.

## [0.115.0] — 2026-12-02

### secscan

- Saem as references de checklist por categoria que o A/B (16 runs, #399) não viu ganhar do pedido simples: injeção, validação de entrada, cripto, servidor OAuth, CI do Actions e o checklist de incidentes. A skill fica 45% menor.
- Ficam as travas e o que só a skill entrega: read-only, scanners com versão fixa, segredo mascarado, `quem-entra.py`, regras de falso positivo, checklist de 7 linhas com `não medido`, config de agente, concorrência e upload.
- C1 e C7 só saem "nenhum problema identificado" com a Base listando o que foi lido.

### baseline

- A marca `baseline: sem-aal2 <motivo>` deixa de contar como prova de que o projeto exige aal2: projeto em que só ela cita aal2 não recebe mais o achado de edge sem aal2.

## [0.114.0] — 2026-12-02

### limpeza-mac

- Novo `lixo-apps.sh`: relatórios de crash, cache interno de app Electron e pacotes de `~/.npm/_npx` saem só sem processo usando (`ps` + `lsof`), com o app aberto segurando todos os caches dele.
- Inventário mede `_npx`, caches do Go (`go-build`, `pkg/mod`) e do Deno; passo 3 limpa os dois.
- Atualização de app já baixada (ShipIt) e log com mais de 30 dias também saem pelo `lixo-apps.sh`.
- O inventário lista os snapshots locais do Time Machine e os instaladores velhos de Downloads, sem apagar.
- Aviso: o `cleanmymac clean dev --force` também apaga o `_npx` de MCP em uso.
- Worktree com pasta ignorada deixa de ficar preso como "sujo" quando a pasta não tem nada que falte no clone; `next-env.d.ts` e `*.tsbuildinfo` contam como build.

## [0.113.0] — 2026-12-02

### limpeza-mac

- Mede e limpa caches pelo CLI do CleanMyMac quando ele está instalado: primeiro uma medição read-only, depois `--force` só em `clean dev` e `clean junk`, com OK e com os caminhos protegidos no ignore list.

## [0.112.0] — 2026-11-30

### Adicionado

- **`baseline`**: allowlist versionada de privilégios e de SECURITY DEFINER comparada com o banco vivo (`allowlist-banco.py`, motivo e `revisar_em` obrigatórios), teste de RLS por papel com denominador e prova de mordida (`testes-rls.sh`, `templates/teste-rls`), diff das edge functions no ar × repo × `verify_jwt` (`deploy-diff.sh`) e modelo de medição viva semanal (`templates/medicao-viva`).
- **`baseline`**: sonda do Auth lê o captcha e mede a paridade do `/auth/v1/recover` (opt-in).
- **`baseline`**: pilar 04 cobra aal2 por edge sensível e rate limit por RPC que anon executa; pilar 01 cobra `report-to` na CSP aplicada; `quem-entra.py` acusa posse em `storage.objects`, `service_role` chamando RPC invoker e lista vazia tratada como "sem filtro".
- **`gate-migration`**: regra 6 (tabela nova sem revoke de anon) e `--allowlist` na regra 5.

### Mudado

- **`secscan`**: C2.5 reescrito (escopo por parâmetro com `service_role`, paridade) e regras de posse no `c4-upload`.
- **`templates`**: checklist de revisão de segurança do diff no modelo de AGENTS.md.

## [0.111.0] — 2026-11-29

### Mudado

- baseline: referências cobrem vencimento e trava do domínio, DNSSEC e o header `X-XSS-Protection` obsoleto.

## [0.110.0] — 2026-11-29

### Corrigido

- **`lint-modificados.sh`** (Stop): com `FORCE_COLOR` no ambiente, o motivo do bloqueio e o aviso saíam com pedaços de cor ANSI (`[31merror[39m`). A sequência agora sai inteira.

## [0.109.0] — 2026-11-28

### Corrigido

- **`lint-modificados.sh`** (Stop): passa ao eslint o `--config`/`-c` do `scripts.lint` do `package.json`, resolvido a partir do diretório do eslint. Projeto sem config de lint (ESLint 9+ "couldn't find an eslint.config") não segura mais o turno.

## [0.108.0] — 2026-11-27

### Adicionado

- **`templates`**: o gate de migration reprova view do dono em `public` sem revoke de `anon`, `GRANT` de escrita para `anon` e, com `--gates`, `SECURITY DEFINER` executável pelo navegador sem gate de papel.
- **`baseline`**: `scripts/drift-policies.py` compara o `pg_policies` vivo com a última definição de cada policy nas migrations.
- **`secscan`**: `c8-oauth-servidor.md` cobre implicit, `grant_type=password`, redirect de loopback e esquema próprio (RFC 9700 e 8252).

## [0.107.0] — 2026-11-27

### Adicionado

- **`baseline`**: `scripts/estado-do-banco.sql`, dez consultas só de leitura sobre o banco vivo (função `SECURITY DEFINER` executável pelo navegador, privilégios fora da RLS, papel global em `OR`, `SELECT` efetivo, comando sem policy, view definer sem porta, posse no storage, auto-inscrição em membros, inquilino nulo).
- **`baseline`**: `scripts/matriz-rls.sql`, o que um papel real lê por tabela, com o total ao lado, por personificação em transação `read only`.
- **`auditoria-seguranca`**: check `definer_le_segredo_sem_chamador` no `familias-rpc.py`.
- **`baseline`**: `rotas-next.py` ganha `autherror_engolido`, `job_sem_claim` e `rate_limit_em_memoria`.
- **`baseline`**: `collect.sh` acusa headers de segurança não declarados e separa CSP `Report-Only` de CSP aplicada.
- **`baseline`**: contagem de contas privilegiadas sem MFA no pilar 03.
- **`secscan`**: C1.8 (fórmula em CSV exportado), token de uso único e job disparado por rota em C4, parâmetro de retorno e contador em memória em C2.
- **`baseline`**: `references/08-dominio-email.md` (SPF, DKIM, DMARC, CAA, wildcard, TLS antes de `includeSubDomains`, painel de hospedagem com dono e 2FA), ligada no pilar 08, na fronteira e no contrato.
- **`baseline`**: drift entre `schema_migrations` e os arquivos de migration no `02-banco.md`, com o aviso do SQL Editor.
- **`templates`**: `gate-migration/check-migration.py`, gate de CI que reprova tabela em `public` sem RLS e `SECURITY DEFINER` sem `search_path`, lendo o arquivo inteiro.
- **`secscan`**: `references/c8-oauth-servidor.md`, checklist para app que é servidor OAuth, conferido nas RFC 6749, 7636, 7591 e 9700.

### Mudado

- **`baseline`**: exceção aceita leva `revisar_em` obrigatório e a prova; vencida volta a ser achado até o dono revalidar.

### Corrigido

- **`auditoria-seguranca`**: `familias-rpc.py` tratava `revoke ... from public` como "função fechada". No Supabase o grant direto de `anon` e `authenticated` continua, e a função segue exposta.
- **`secscan`**: a Fase 2 e o C2.10 apontam para as consultas da baseline em vez de procurar um `GRANT ... TO anon` que não existe.
- **`baseline`**: `collect.sh` dava CSP `Report-Only` como CSP declarada e acusava o `'unsafe-inline'` dela como política aplicada.
- **`secscan`**: a Fase 4 reporta primeiro o `npm audit --omit=dev`; o C6.5 confere a branch padrão de verdade em vez de `main` fixo.

## [0.106.0] — 2026-11-27

### Adicionado

- **`baseline`**: `raizes.sh`, e no `rotas-next.py` os checks `rate_limit_action_auth` e `rate_limit_action_publica` para Server Actions.
- **`baseline`**: lints 0028 e 0029 (função `SECURITY DEFINER` executável pelo navegador) na tabela do pilar 02.
- **`baseline`**: `references/veredito.md`, as regras de prova que as três skills de segurança usam antes de escrever confirmado ou refutado, e `references/pentest-externo.md`, triagem e reteste de relatório de pentest de fora.

### Mudado

- **`secscan`** e **`baseline`**: passam a ter `disable-model-invocation: true`, como a `auditoria-seguranca`. Só rodam quando a pessoa chama `/kit-vamoo:secscan` ou `/kit-vamoo:baseline`. O gate do `/ship` não muda: ele roda o `collect.sh --diff` direto.

### Corrigido

- **`baseline`**: o snippet `rate_limit_take` do pilar 04 criava função `SECURITY DEFINER` executável por `anon` e tabela sem RLS, e ignorava o `p_window`. Quem colou a versão antiga deve reaplicar o bloco.
- **`baseline`**: `splinter.sh` fixa o commit do upstream, roda cada lint em transação read only e mostra o stderr do banco.
- **`baseline`**: `collect.sh` descobre as pastas de migration em vez de fixar `supabase/migrations`, e ausência de pasta sai `nao_medido` em vez de achado ou de "medido: 0".
- **`baseline`**: o pilar 06 não manda mais provocar erro em produção; `sonda-auth-viva.sh` tira o PAT do argv.
- **`secscan`**: o recon lista as raízes de app e de migrations e reconhece `@supabase/ssr`.
- **`auditoria-seguranca`**: `familias-rpc.py` lê migrations fora das quatro pastas fixas; credencial do auditor em prosa é mascarada no relatório.
- **`secscan`, `baseline`, `auditoria-seguranca`**: textos que receitavam conserto que quebra produção ganham a variante segura (view para invoker, allowlist de host no SSRF, `allowed_mime_types`, `includeSubDomains`, CSP em Next App Router, `HttpOnly` com `@supabase/ssr`, `Origin` atrás de proxy) e a regra de medir antes de restringir.
- **`baseline`**: a prova de limite do login não conclui mais pelo status; Server Action responde 200 sempre.

## [0.105.0] — 2026-11-26

### ship

- Antes do push, um grep procura marcador de conflito nas linhas adicionadas, que o tsc não vê em `.md`, `.sql`, `.json` nem dentro de template literal. A regra de merge ganha "nunca `gh pr merge --auto`".

### verificacao

- Runner que rodou 0 testes, arquivo mudado sem teste ou run interrompido por timeout passam a valer "não medido", não verde.

### grilling

- O porquê que falta vira a primeira pergunta, aberta e sozinha. É a única exceção ao default proposto.

## [0.104.0] — 2026-11-26

### auditoria-seguranca

- A3 mede o eixo horizontal: função SQL exposta e ação de gateway contam como handler, e o novo `familias-rpc.py` acusa a função de escrita que não confere o dono quando uma irmã da mesma tabela confere.
- A1 ganha o oráculo por ordem de checagem; A2 ganha duas fontes de identidade, escopo do papel leitor e sessão entre apps irmãos.
- Corroboração com o ator de papel amplo e escopo vazio, só local; 11 armadilhas novas.

### baseline

- Pilar 03 cobre fonte única de papel, cookie de sessão com `__Host-`, sessão que não vale em app irmão e CSRF com `Origin` estrito e `application/json`.

## [0.103.6] — 2026-11-25

### Corrigido

- **`git-sync`**: num clone com refspec estreito (`clone --single-branch`, ou fetch só da `main`), a cópia local de uma branch que o GitHub já apagou deixou de ser tratada como viva. Antes, o relatório mandava `git push origin --delete` numa ref que não existe e a listava como ativa no modo time. Agora a lista viva vem do `git ls-remote`, e a cópia velha sai com `git branch -rd origin/<b>`.

## [0.103.5] — 2026-11-25

### Corrigido

- **`ship`**: os diffs que decidem o deploy do Supabase (`TOCA_EDGE_FUNCTIONS`, `TEM_MIGRATION_NOVA` e a lista de functions da §3c) medem contra a `main` quando o `origin/HEAD` é um canal atrás dela (no kit, o `stable`). Antes, pegavam tudo o que a `main` andou desde o canal, e a ship mandava deployar function que o PR não tocou. O novo `plugin/scripts/base-de-trabalho.sh` resolve a base com a mesma regra do git-sync, e o deploy da Vercel continua na branch padrão do GitHub.

## [0.103.4] — 2026-11-25

### Corrigido

- **`baseline`** e **`limpeza-mac`**: quando o `origin/HEAD` é um canal atrás da `main` (no kit, o `stable`), os dois passam a medir contra a `main`. O gate do ship (`collect.sh --diff origin/HEAD`) deixou de bloquear o PR por arquivo que já estava na `main`. A limpeza-mac reconhece como mergeado o que entrou na `main` e não apaga mais a branch nem o worktree do canal: antes, o `aplicar.sh` dava `branch -D stable`. `git config git-sync.defaultBranch <b>` fixa outra base.

## [0.103.3] — 2026-11-25

### Corrigido

- **`worktree-gc`**: quando o `origin/HEAD` é um canal atrás da `main` (no kit, o `stable`), a base passa a ser a `main`. Antes, toda branch já entregue saía "NÃO mergeada" e o `--verificar` da skill `worktrees` dizia keep para tudo. O canal nunca é removido, e `git config git-sync.defaultBranch <b>` fixa outra base.

## [0.103.2] — 2026-11-25

### Corrigido

- **`git-sync`**: quando o `origin/HEAD` é um canal atrás da `main` (no kit, o `stable`), a base passa a ser a `main`. Isso vale para ahead/behind, o aviso "atrás de", o modo time, o cleanup e o `--voltar-main`. O canal fica protegido como a base: nunca é candidato a cleanup nem a `--delete`. Para fixar outra base, use `git config git-sync.defaultBranch <b>`.

## [0.103.1] — 2026-11-25

### Corrigido

- **`git-sync`**: o aviso "NUNCA foi ao GitHub" e o cleanup reconhecem a branch entregue pelo trem de release: PR fechado cujo head está num PR de release mergeado na mesma base, confirmado no git. O apply passa a apagar essa sobra com `-D`. O aviso conta os commits que nenhuma ref do origin tem, e não os à frente de `origin/HEAD`, que pode ser um canal atrasado como o `stable`.

## [0.103.0] — 2026-11-24

### Adicionado

- **`baseline`**: `scripts/rotas-next.py` mede rota por rota: rate limit em route handler do Next (público com token, busca, escrita ou chamada paga; com sessão, busca e lote), lendo o middleware/proxy para saber o que é público; segredo de máquina de entrada que autentica rotas de duas ou mais famílias; COOP/CORP e HSTS sem preload; `robots.txt` e `security.txt` ausentes.
- **`baseline`**: `sonda-auth-viva.sh` lê COOP, CORP e HSTS na borda e confere se `robots.txt` e `security.txt` são servidos ou caem no redirect do login.

### Corrigido

- **`baseline`**: o check de rate limit do pilar 04 saía "medido" com um único 429 em qualquer lugar do projeto; agora cada route handler é medido.

## [0.102.0] — 2026-11-24

### Adicionado

- **`whatsapp-inbox-stack`**: gotchas #21 a #29 da UAZAPI em produção: ACK real (`messages_update` com `MessageIDs`, prefixo `numero:`, mapa de estados), `GroupReceipts` em grupo, `token` dentro do webhook, não lidas que acompanham o celular, corridas do eco `fromMe`, `@lid` não é telefone, webhook sem reenvio (200 antes, retentativa própria), importação de histórico sem acionar nada e remetente de alerta que não cai para outro número. Três references novas (`contagem-e-eco`, `inbound-uazapi`, `historico`) e `preflight-audio` (movido do SKILL.md).
- **`whatsapp-inbox-stack`**: coluna C (API própria como cérebro) na tabela de arquiteturas; edição de mensagem, participantes de grupo e provisionamento de número no `providers.md`.
- **`baseline`**: `scripts/quem-entra.py` no pilar 03 pergunta quem vira membro antes do RLS de cada tabela: cadastro, confirmação e senha do `[auth]` do `config.toml` (sem o arquivo, `não medido`), papel lido de `user_metadata` em trigger, função, policy e app, policy `autenticado = membro`, trigger que cria a linha de acesso com papel padrão, helper sem `ativo`, identidade pelo e-mail do JWT, HMAC sem janela, segredo em query string, cota contada em tabela da sessão, guard abaixo de `loading.tsx`, escrita que não confere a linha e cookie longo. Lê o estado efetivo das migrations.
- **`baseline`**: `scripts/sonda-auth-viva.sh`, só GET/HEAD: cadastro e auto-confirmação pelo `/auth/v1/settings`, senha mínima pela Management API, CSP na borda e status real das rotas protegidas.
- **`secscan`** e **`auditoria-seguranca`**: rodam o `quem-entra.py`; o cadastro do painel vai para o relatório como `não medido` com o comando do dono, nunca "fechado".

### Corrigido

- **`whatsapp-inbox-stack`**: #5 dizia que a URL de mídia da UAZAPI vem "utilizável por mais tempo"; ela é `.enc` (criptografada), resolve-se por `/message/download` com `return_link:true`. O pipeline de mídia passa a bifurcar por provider (UAZAPI não transcoda; #2, #8 e #9 não se aplicam).
- **`whatsapp-inbox-stack`**: o runbook do #11c não manda mais `isGroupYes` (derruba grupo sem erro), e o "aberto, não resolvido" do `wasSentByApi` virou "contornado" com o desenho de dois webhooks.
- **`n8n-workflow-agent`**: `uazapi.md` dizia que `isGroupYes` era "quase sempre desejável"; agora diz que é só para agente 1:1 e nunca para inbox que atende grupo (a mensagem some sem erro).
- **`auditoria-seguranca`**: o grep de metadata não casava `raw_user_meta_data` e só lia `*.ts`; o trigger de cadastro em `.sql` passava em branco sem acesso ao banco.
- **`baseline`**: a CSP declarada em `middleware`/`proxy` (nonce do Next) era dada como ausente.

## [0.101.0] — 2026-11-24

### Adicionado

- **`whatsapp-inbox-stack`**: `references/tela-viva.md` e o passo 7 ("Tela que se move sem refazer a página"), com os gotchas #15 a #19: broadcast é canal aberto (payload só com ids), aviso incremental no lugar de `router.refresh()` (0 RSC por aviso), toda mutação tem que avisar, URL assinada estável (11 MB a menos por refresh) e nada lento na abertura. Fecha com o roteiro de medição A/B entre deploys.
- **`whatsapp-inbox-stack`**: gotcha #20 em `providers.md`: Chatwoot até a v4.14 manda áudio opus como `audio/opus`, a Meta recusa com `131053`, e a saída é mp3.

### Mudado

- **`whatsapp-inbox-stack`**: o gotcha #6 faz o self-heal de mídia por broadcast publicado pelo servidor, só com ids, e a tela relê. `postgres_changes` custa polling do WAL mesmo sem ninguém olhando (medido: 33% do tempo do banco; −97% ao trocar), e a tabela sai da publicação `supabase_realtime`.

## [0.100.0] — 2026-11-23

### Corrigido

- **`check-careful`**: no modo sem perguntas, apagar o cache do yarn berry e o conteúdo de `~/Library/Caches` não pergunta mais (medição: o que sobrou do replay dos 10 comandos reais). A pasta `~/Library/Caches` inteira continua perguntando.
- **CI**: `tests/test-pre-bash.sh` não depende mais do marcador `sem-perguntas` da máquina; teto do job `windows` sobe para 20 min.

## [0.99.0] — 2026-11-22

### Adicionado

- **`worktrees`**: seção "Quando o `EnterWorktree` ou o `ExitWorktree` recusa", com a causa e o procedimento de cada recusa (19 em 7 dias de transcript, todas de procedimento).

### Mudado

- **`executor`**: roda em `model: sonnet` (antes herdava o modelo da sessão). O `revisor` não muda.
- **`orquestracao`**: subagent de busca, leitura ou lote mecânico vai com `model` menor no dispatch; revisão adversarial fica no modelo da sessão.

### Corrigido

- **`check-careful` no modo sem perguntas**: `rm -r` em `~/.cache`, no cache do bun e em pasta temporária deixa de perguntar; em pasta sem git o projeto passa a ser a pasta em que a sessão abriu; e a regra de rede + credencial só vale para comando de rede em posição de comando, não para `curl` citado em teste, corpo de PR ou mensagem. Medido: 10 de 11 perguntas em bypass eram falso positivo.

## [0.98.1] — 2026-11-20

### Corrigido

- **`baseline`**: fase dinâmica com nota do mount do ZAP em Docker no Linux (`chmod a+w "$OUT"`); o leitor do `zap.json` sai `não medido` quando o relatório não foi gravado.

## [0.98.0] — 2026-11-20

### Adicionado

- **`baseline`**: fase dinâmica opcional do pilar 08 (`08-perimetro-dinamico.md`). ZAP baseline passivo com imagem fixada por digest, mais seis sondas com requisição (bypass de middleware, source map, CORS, GraphQL, CSRF, URL interna). Só contra preview/staging do próprio projeto listado no contrato, ou contra cliente com autorização escrita no `.context` (só leitura, ZAP sem envio de formulário). Produção fica fora. O contrato ganha `## Alvos dinâmicos`; o strix fica documentado como passo posterior.

## [0.97.0] — 2026-11-20

### Adicionado

- **`secscan`**: Fase 0.2 (config de agente versionada no repo auditado), Fase 4.5 (GitHub Actions), referências de concorrência e de upload na C4 e de Next.js com Supabase Auth na Fase 3; merge profundo (prototype pollution) na C4. A prova mínima do relatório passa a exigir essas checagens.

## [0.96.0] — 2026-11-20

### Adicionado

- **`verificacao`**: seção "Bug difícil" e `references/diagnostico-de-bug.md` (loop vermelho já rodado antes da hipótese, redução, 3 a 5 hipóteses com previsão, log com tag, regressão na costura certa, limpeza). Adaptado da `diagnosing-bugs` do mattpocock/skills (MIT).

### Mudado

- **`revisor`** (item 12) e **`executor`**: teste tautológico, preso à implementação e mock dentro do sistema viram finding; RLS e migration são a exceção.
- **`skills-projeto`**: `references/rotear.md` com as regras do corpo da skill (no-op, alvo no lugar da proibição, palavra-âncora, o ambiente é a fonte, critério checável) e a linha do no-op no checklist.

## [0.95.3] — 2026-11-18

### Corrigido

- **`check-careful`**: `rsync`/`scp` sem destino remoto e o alvo de `--exclude` deixam de disparar "rede + credencial". Cópia local de template com `--exclude .env.local` perguntava até em bypass no modo sem perguntas.

## [0.95.2] — 2026-11-17

### Corrigido

- `secscan`: o aviso de sincronia do `falso-positivo.md` passa a citar também a `orquestracao/references/memoria-de-veredito.md`, que segue a mesma regra de reabrir veredito.

## [0.95.1] — 2026-11-16

### Mudado

- `baseline`: o juiz da fase 2 herda o contrato da `auditoria-seguranca`.
  - `refutado` só com prova, e descartar pede a mesma força que confirmar.
  - O juiz devolve `contraevidencia` e rebaixa em vez de apagar.
  - Um veredito por controle reabre quando o controle muda.
  - O formato de finding ganha a linha `Contra`.
- `secscan`: um falso-positivo em `vereditos.md` que se apoia num controle (middleware, guard, policy, trigger) cita o `arquivo:linha` desse controle e volta a ser julgado quando o controle some ou deixa de cobrir o caminho. Antes, só reabria quando mudava o código do achado. Mesma regra da `baseline`.
- `orquestracao`: na memória de veredito, o veredito de falso-positivo também expira quando cai o controle em que se apoia (middleware, guard, policy, trigger). Quem consulta confere o controle citado em `arquivo:linha` antes de aceitar.

### Corrigido

- **`auditoria-seguranca`**: o bloco que varre `.map` não imprime mais o valor de segredo sem aspas e deixou de acusar comparação e texto de formulário; passa a pegar fallback chumbado com `||`/`??`. O bloco do n8n pega destinatários `cc`/`bcc`/`toRecipients`/`replyTo` e não para num JSON inválido ou num arquivo que não abre. A2 cobre view gravável e leitura de `user_metadata` por alias.

## [0.95.0] — 2026-11-16

### Adicionado

- **`auditoria-seguranca`**: juiz da Fase 5 só refuta com prova verificável (controle em todos os caminhos, caminho que não fecha ou objeto vivo), rebaixa em vez de apagar e preenche `contraevidencia`; A2 cobre papel lido de `user_metadata` além do lint 0015 e mass assignment pelo PostgREST; A4 cobre source map publicado, chave e segredo JWT legados e trata 401 como `a_validar`; A6 cobre hints MCP, aprovação presa à chamada e egress escolhido pelo modelo.
- **`revisor`**: no modo juiz, devolve os campos extras que o prompt pedir pelo nome.
- **`auditoria-seguranca`**: novos campos `contraevidencia`, `muda_severidade_se` e `cwe` em cada achado do `findings.json`. O `--verificar` cobra `contraevidencia` em alta/crítica acionável lida ou corroborada, e `cwe` fora do formato `CWE-<número>` aborta o gerador. O PDF e a issue mostram os três campos, e os dois de texto passam pela redação de segredo. Severidade fora do enum exato agora aborta o gerador, e a issue montada achata as quebras de linha dos campos de texto.
- **`auditoria-seguranca`**: reference `corroborar-dinamico.md` com o roteiro para chegar a `corroborado` só com leitura. Cobre o IDOR diferencial (próprio, vítima, inexistente; o corpo decide) e a matriz de RLS do Supabase por papel, além de um `scripts/matriz-supabase.sh` que conta linhas com `count=exact`, nunca imprime token e recusa escrita fora de host local.

## [0.94.0] — 2026-11-11

### Mudado

- **`/kit-vamoo:setup --sem-perguntas`**: põe `permissions.defaultMode` em `bypassPermissions` e grava `skipDangerousModePermissionPrompt`; o marcador `~/.claude/kit-vamoo/sem-perguntas` passa a guardar `modo=bypass`, `modo_anterior` e `skip_do_kit`, e o `--com-perguntas` desfaz só o que o setup fez. Marcador da 0.93.0 migra uma vez.
- **`check-careful.sh`**: com o marcador do modo sem perguntas, pergunta só `rm -r` fora do projeto, `DROP`/`TRUNCATE` executado, `supabase db reset` remoto, `gh repo delete` e rede + credencial, em qualquer modo. `CHECK_CAREFUL_SEM_PERGUNTAS=1/0` liga e desliga para teste. Sem o marcador o comportamento é o de antes.
- **`merge-settings.js`**: flags `--modo-bypass[=forcar]`, `--sai-do-bypass=<modo>` e `--tira-skip`.

### Corrigido

- O modo sem perguntas deixava o modo de permissão no Auto ou no Manual, e o app seguia pedindo "Permitir" em `gh pr merge`.

## [0.93.0] — 2026-11-10

### Adicionado

- **Modo sem perguntas**: `/kit-vamoo:setup --sem-perguntas` tira as regras `ask` de comando (`Bash(...)` e `PowerShell(...)`) que o kit põe no `settings.json` e não as devolve nas atualizações; `--com-perguntas` desliga. A escolha fica em `~/.claude/kit-vamoo/sem-perguntas`. As regras `deny`, as `ask` de conector e as `ask` que a pessoa escreveu não mudam.
- **`merge-settings.js`**: regra `$merge.semAskDeComando` no overlay e flag `--sem-ask-de-comando`, com o mesmo efeito. `tests/test-kit-setup-sem-perguntas.sh` (novo, no CI).

### Corrigido

- **`merge-settings.js`**: `permissions` num overlay soma ao do kit em vez de trocá-lo. Um overlay que só acrescentava regras `ask` apagava `allow`, `deny` e `ask` do kit para quem o usava.

## [0.92.0] — 2026-11-10

### Corrigido

- **`worktree-gc`**: o `--verificar` deixa passar o rastro do e2e local, `supabase/.temp/` só com o `cli-latest` e `test-results/` só com o `.last-run.json`. Trace de teste que falhou e `project-ref` continuam segurando.

## [0.91.0] — 2026-11-09

### Adicionado

- **`templates/settings.json`**: `ask` para `supabase secrets set`, `secrets unset` e `migration repair` em todas as formas; `ask` para `git -C <dir>` e `sudo git` em push, checkout, switch, restore e stash; `*.pem*` e `*id_ecdsa*`.

- **Canal estável**: o branch padrão do repo passa a ser o `stable`, que é o que o marketplace de quem instalou segue; a `main` recebe os releases. `scripts/promover-stable.sh <versão> [--push]` avança o canal até a tag (só avança). Fluxo no `CONTRIBUTING.md`; o `release-trem.sh` imprime o `gh pr create` com `--base main`.

### Mudado

- **`check-careful`**: fica só com o que depende de contexto (`rm -rf` por alvo, SQL com executor, `db reset` remoto, push sem destino na main, push que apaga por refspec, `git add` amplo em clone, `.env` citado, exfiltração). O resto pergunta pelas regras `ask`/`deny` do template.
- **`lint-modificados`**: o Stop roda o `eslint` sem `--fix` e devolve o erro ao modelo (`decision: block`); com `stop_hook_active` só avisa.
- **`hooks.json`**: `timeout` em todas as entradas; SessionStart com um dispatcher (`hooks/session-start.sh`) e o `compact-estado`; `path-rules` só em `Edit|Write|NotebookEdit`.
- **`warn-branch-worktree`**: teto de 5 s no `git fetch`, feito em bash.
- **Só-slash**: `handoff`, `auditoria-seguranca`, `geo-ia`, `bot-discord`, `harness-check`, `mcp-sistema` e `guardrails-ia` ganham `disable-model-invocation: true`. A lista do modelo cai de 7.962 para 4.974 chars, e o `test-skill-descriptions` trava a relação e a meta de 5.000.
- **Texto num lugar só**: publicar memória (`memoria-projeto` §4), dono do canal (`guardrails-ia`, com `ia · humano · api_oficial · aguardando_inbound · nao_contatar`), prova de limpeza de worktree (`worktrees`), fronteira de segurança (`baseline/references/fronteira.md`) e modelo do `vereditos.md` (`secscan/references/falso-positivo.md`).
- **`CLAUDE-global.md`**: reescrito, de 14,1 KB para 6,4 KB. Sai a tabela de roteamento, o detalhe de harness que o hook já explica e as citações a docs que não vão no pacote; o Target Lock passa a valer só para banco, login, infra ou mudança sem volta.
- **`bot-discord`**: o que o bot precisa da VPS passa a estar em `references/03-deploy-vps.md`.
- **`mcp-sistema`**: a spec vai para `.context/docs/`.

### Corrigido

- **`/kit-vamoo:setup`**: o workflow `audit-multidim` aparecia duas vezes na lista, porque o plugin já o entrega e o setup o copiava para `~/.claude/workflows/`. O setup para de copiar e tira a cópia igual à do plugin, com backup. As skills `orquestracao` e `baseline` apontam para `/kit-vamoo:audit-multidim`.
- **`block-main-commit`**: deixa passar o primeiro commit de um repo ainda sem commit nenhum.
- **`guardrails-ia`**: `aguardando_resposta` deixa de existir; a lista de donos do canal divergia da `whatsapp-inbox-stack`.
- **README e `skills.sh.json`**: diziam que `n8n-workflow-agent` e `whatsapp-inbox-stack` eram só-slash.

### Removido

- **RTK e Codex**: `rtk-claude`, `rtk-codex`, `rtk-holdout`, `codex-espelho` e `codex-optimize` saem do plugin público e vão para o kit do time. O `pre-bash` não reescreve mais comando.
- **`block-parallel-clone-switch` e `repo-session`**: o bloqueio de troca de branch no clone e o marker de sessão que só ele lia. O `hooks.json` não registra mais nada em SessionEnd.
- **`warn-cli-outdated`**.
- **`warn-branch-worktree`**: os avisos de worktree já mergeado e de clone principal fora da main, com as chamadas ao `gh` na abertura. Fica o de branch atrás do upstream.
- **`motion-reel`, `diretor-imagem`, `gerar-imagem`**: passam ao plugin `marca`, com os testes da `motion-reel` e os passos deles no CI.
- **`/kit-vamoo:explicar` e `/kit-vamoo:revisar`**: o review fica com o subagente `revisor`.
- **`monitoramento-infra`**: sai a parte de VPS e Swarm (`references/vps.md`, `fix-vps-hardening.sh`, `boot-guard`); fica sonda e ntfy.
- **`harness-check`**: saem "Quem era cada sessão", o passo do kit de time e a auditoria de defasagem contra um modelo específico.

## [0.90.0] — 2026-11-09

### Adicionado

- **`mapa-de-app`**: mapeia um app existente (telas, fluxos, componentes, dados inferidos e matriz de funcionalidades) antes de orçar a versão própria, só com fonte pública e a conta do cliente.

## [0.89.0] — 2026-11-08

### Skills

- `video-watch`: tabela de roteamento com o conector Watch Any Video (YouTube público e uso fora do Claude Code vão pelo conector; gravação privada, CleanShot/Loom e dado de cliente ficam na skill, offline).

## [0.88.0] — 2026-11-03

### Adicionado

- **`geo-ia`**: o site aparecer no ChatGPT e no Perplexity, com indexação conferida no Google e no Bing antes de qualquer conteúdo novo, e medição semanal pronta (Action + Canonry) que avisa quando uma IA falta na rodada.

Versões 0.87.0 e anteriores: [docs/historico/CHANGELOG-ate-2026-10.md](docs/historico/CHANGELOG-ate-2026-10.md).
