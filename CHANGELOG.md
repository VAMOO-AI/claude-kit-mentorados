# Changelog

Mudanças notáveis do kit. Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/).
Mentorado: **desde a 0.31.0 o `/kit-vamoo:setup` liga o auto-update para você** — ele
declara `extraKnownMarketplaces.vamoo-ai.autoUpdate: true` no seu `settings.json`, o que
funciona também no aplicativo de desktop (onde o painel `/plugin` não existe). Instalou
antes disso? Rode o setup uma vez. Para aplicar uma atualização na sessão aberta:
`/reload-plugins`. Veja **Atualizar depois** no README — inclusive o que o auto-update
NÃO cobre.

Mantém o kit? O passo a passo de versão está no [CONTRIBUTING.md](CONTRIBUTING.md).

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

## [0.87.0] — 2026-10-30

### Mudado

- **`otimizar-app`**: "trocar de aba trava" com servidor rápido vira triagem e medida próprias (clique → 1ª mudança × clique → pronto). Retorno visual não é carregamento: `loading.tsx` atrasa o pronto ~150 ms em navegação rápida, `useLinkStatus` não; regra dura 8 contra subir fix "honesto com os dois números" sem A/B intercalado. Referências ganham a receita de navegação percebida, A/B intercalado, Postgres sem Docker, armadilhas do instrumento (prefetch no "último request", `next-server` preso na porta) e o caso da miniatura que baixava a foto original.

## [0.86.0] — 2026-10-28

### Adicionado

- **`tests/test-skill-tamanho.sh`**: nenhum `SKILL.md` passa de 10.000 chars (~4.500 tokens), que é o que a compactação reanexa.
- **`tests/test-skill-argumentos.sh`**: nenhum `SKILL.md` nem command tem `$0`…`$9`, que o Claude Code troca pelos argumentos da skill.

### Mudado

- **11 skills cabem no reanexo da compactação**: `auditoria-seguranca`, `secscan`, `ship`, `diretor-imagem`, `whatsapp-inbox-stack`, `motion-reel`, `baseline`, `skills-projeto`, `orquestracao`, `limpeza-mac` e `setup`. As regras duras ficam no topo, o detalhe foi para `references/`, e cada passo diz qual arquivo ler.
- **`revisor`**:
  - procura o irmão de cada achado fora do diff;
  - julga o que a spec não nomeia pelo que um usuário razoável esperaria;
  - lista o que não julgou;
  - só dá "aprovado" com o diff lido e os checks rodados;
  - não reporta `// atalho:` com teto como achado.
- **`grilling`**: o plano fechado traz premissas com recibo, até 5 inputs que nenhum passo testa e decisões no lugar de código.
- **`executor`**: o verde é a suíte do projeto, com cada falha pelo nome e a separação base × nova.

## [0.85.0] — 2026-10-28

### Corrigido

- `instrucoes-projeto.sh` instalado em `~/.claude/scripts` (kit do time) acha o modelo do `.worktreeinclude` na instalação do kit-vamoo, em vez de falhar ao gravar.

## [0.84.0] — 2026-10-24

### Removido

- **Guarda de convidado** do `hooks.json`: desde a F10 o kit do time não registra hook do núcleo, então quem registra é só o plugin, em toda máquina. Sai junto a escotilha `KIT_VAMOO_HOOKS` dos hooks (o `warn-kit-updated` ainda a lê).
- **Paridade com o kit do time**: saem o `scripts/paridade.sh`, o `scripts/paridade.ignore`, o `tests/test-paridade-arquivos.sh` e o job `paridade-conteudo`. O `docs/paridade.md` foi para `docs/historico/`.

## [0.83.0] — 2026-10-23

### Mudado

- **Corte da F9: a guarda de convidado cede só sem `nucleo=plugin`** (#241). Todo hook do `hooks.json`, menos o `codex-espelho`, sai cedo quando o `~/.claude/.team-manifest` existe e não tem a linha exata `nucleo=plugin`. O `update.sh` do time grava essa linha quando tira do `settings.json` dele os hooks que o plugin registra, e a partir daí quem roda é o plugin. Na máquina do mentorado, sem manifesto, nada muda.
- **`warn-kit-updated.sh` cala com qualquer `.team-manifest`.** O setup recusa no time, e quem atualiza lá é o `update.sh`. `KIT_VAMOO_HOOKS=1` religa.

## [0.82.0] — 2026-10-24

### Adicionado

- **Hooks novos, vindos do kit do time, lidos por node:**
  - **`check-dev-server`** (PreToolUse no navigate do Chrome, do navegador do app e do
    navegador remoto): barra a navegação para um localhost fora do ar antes do screenshot de
    página de erro.
  - **`warn-doc-ancorado`** (SessionStart): avisa quando um handoff ou baseline em
    `.context/docs` está ancorado num SHA 40 ou mais commits atrás do HEAD.
  - **`warn-cli-outdated`** (SessionStart): avisa, no máximo uma vez por dia, quando o Claude
    Code está atrás da versão do seu canal (stable ou latest), com o comando de upgrade.
- **O espelho do Codex cobre skills** (`codex-espelho.sh`). Quando a versão muda:
  - o symlink de `~/.codex/skills` ou `~/.agents/skills` que apontava para uma skill que saiu
    de `~/.claude/skills` vira cópia da skill do plugin, com marcador;
  - a cópia marcada é atualizada;
  - a pasta da pessoa fica intacta, só com aviso.
  O espelho deixa de ceder ao kit do time, que não o registra.
- **Skills novas:**
  - **`otimizar-app`**: triagem do que não é o app, número antes, fix por camada, a mesma
    medição depois e prova no ar, sem mudar o visual. Traz dois scripts CDP (CPU por fase e
    estrutura da página) sem `npm install`.
  - **`video-watch`** (`/kit-vamoo:video-watch`, só manual): frames-chave e transcrição offline
    com whisper.cpp de uma gravação local, do CleanShot ou do Loom. Testada só no macOS.
- **`secscan`:**
  - Fase 2.5 (validação de entrada), injeção em sete grupos (inclusive HTML montado fora do
    framework e o `.or()` do supabase-js) e o bloco C7 (hash de senha, aleatoriedade, JWT,
    TLS, segredo em repouso).
  - Triagem do gitleaks em três baldes.
  - Trivy opcional e "ruleset fixo, nunca `--config auto`".
  - Novo `references/checklist-incidentes.md`, com 27 checks nascidos de incidente real.

### Mudado

- **`git-sync`:**
  - Conta o autor por nome: a mesma pessoa com dois e-mails não liga o modo time.
  - `--since` inválido sai com 2, e os PRs mergeados são filtrados por data no servidor.
  - Quando o `gh` não enxerga o repo, usa o PAT do `.env.tokens`, `.env.local` ou `.env`, sem
    imprimir.
  - Diz "nada a sincronizar" quando a base já é o tip da default.
- **`ship`:** adota o método do kit do time.
  - §1 em paralelo, e §1b com o `collect.sh --diff` da `baseline`.
  - Passos 2-base, 2a, 2b e 2c.
  - Deploy guiado pelo `.context/docs/deploy.md` (`references/supabase-n8n.md` e
    `references/vercel.md`).
  - Merge e limpeza do worktree só com pedido da pessoa ou com regra escrita no projeto.
- **`orquestracao`:** o schema de `agent()` sem retry, o workflow multi-round, o doctor antes
  do fan-out, o revisor e a memória de veredito.
- **`worktrees`:** o prefixo do worktree em todo write, o diagnóstico de drift no banco
  compartilhado e a exceção do symlink na limpeza.
- **`verificacao`:** ganha `references/refactor-por-costura.md` e
  `references/rsc-client-boundary.md`.
- **`baseline`:** `max_tokens` com thinking, limite no login, pilar 08 no contrato e
  middleware do Traefik.
- **Agentes:** o `executor` abre em rascunho o PR que ainda vai receber push. A
  `auditoria-seguranca` e o `subagentes.md` chamam os agentes com namespace
  (`kit-vamoo:revisor`, `kit-vamoo:executor`).
- **`skills-projeto`:** a ordem fixa para enxugar o catálogo (deletar → mover → instalar →
  gerar), a tabela de racionalizações e `references/criterios.md`.
- **`n8n-workflow-agent`:** lê o `.context/docs/n8n.md` do projeto antes de tocar o workflow.
- **`motion-reel`:** segue o guia de vídeo da casa quando ele existe.
- **Descriptions mais curtas** em 8 skills, sem perder gatilho. A lista de skills ficou em
  7.618 de 8.000 caracteres, para caber na janela de 200K.
- **`pre-prompt`:** deixa de chamar o `warn-sem-jq` do kit do time.
- Origem: lotes 3, 5 e 6 da F7 e F8a do núcleo único (#241). O kit do time deixa de ter cópia
  própria dessas skills e desses hooks.

## [0.81.0] — 2026-10-24

### Mudado

Lote 2 da F7 do núcleo único (#241): as skills levam o método do kit do time, que deixa de
ter cópia própria.

- **`limpeza-mac`:**
  - O worktree que a trava do `worktree-gc` segura fica registrado em `mantidas.tsv`, no
    ledger, com o motivo.
  - A busca padrão inclui `~/WORKSPACES`.
- **`harness-check`:** mede as skills do projeto aberto e explica o `deniedMcpServers`. Em
  máquina com identidade, diz de quem era cada sessão.
- **`memoria-projeto`:** cita de onde veio cada fato e trata a memória antiga congelada como
  histórico, sem gravar nela. Também atende "publica a memória".
- **`mcp-sistema`:** segue o `deploy.md` e o design system do projeto quando eles existem.

## [0.80.0] — 2026-10-24

### Mudado

Lote 1 da F7 do núcleo único (#241): as skills levam o método do kit do time, que deixa de
ter cópia própria.

- **`find-docs`**: diz como escolher entre os resultados do `ctx7 library` e usa o ID com
  versão quando a pessoa diz a versão.
- **`grilling`**: o check de cada passo do plano pode ser o que se observa no log ou no banco,
  não só na tela.
- **`handoff`**:
  - se a máquina tiver um script de publicação de memória, a skill publica por ele;
  - também responde a pedido em texto ("monta o handoff"), além do `/handoff`, mas nunca age
    por iniciativa própria.
- **Gate de dado de cliente**: ganha dois nomes, e um cenário de teste que trazia um deles foi
  corrigido.

## [0.79.0] — 2026-10-23

### Adicionado

- **`merge-settings.js`: overlay em camadas** (F6 do núcleo único, #241). Com isso o kit do
  time deixa o `merge-settings.py` e passa a usar este merge. Sem overlay, nada muda para quem
  instala.
  - `--overlay` agora repete e é aplicado em ordem: na mesma chave, a última camada vence. O
    `$merge` das camadas se soma (listas concatenam, mapas se juntam).
  - `$merge.modoDaPessoa`: o `defaultMode` que a pessoa já tem fica. O do kit só entra onde
    não há modo.
  - `$merge.chavesGovernadas` passa a valer também para objeto sem regra própria, como o
    `statusLine`. As chaves com regra (`env`, `hooks`, `permissions`…) seguem a delas.

## [0.78.0] — 2026-10-23

### Adicionado

- **O `merge-settings.js` absorve o merge do kit do time** (F6 do núcleo único, #241). É o
  primeiro passo para o `update.sh` do time virar uma casca do `kit-setup.sh`. Quem instala
  sem overlay recebe o mesmo `settings.json` de antes; a comparação foi feita num HOME vazio e
  num settings típico.
  - `env` e `enabledPlugins` viram união, e o valor da pessoa vence o empate. Os `hooks` do
    kit entram por evento, sem duplicar comando, e nenhum hook da pessoa sai.
  - **`--overlay <arquivo>`:** a chave de topo do overlay troca a do kit, e os `hooks` se
    somam. A meta-chave `$merge` nunca é gravada e liga o comportamento do time:
    - `chavesGovernadas`: a chave escalar volta ao valor do kit.
    - `removerHooksAlheios`: tira o hook que não é do kit e avisa qual.
    - `scriptsEntregues`, mais os allows, env e chaves revogados.
  - **`--estrito`:** com `settings.json` inválido, sai com erro. Sem a flag, sai 0 com aviso
    e não toca no arquivo, e o setup segue.
  - **Avisos novos:**
    - env que desliga o Remote Control (`DISABLE_TELEMETRY` e afins);
    - `SLASH_COMMAND_TOOL_CHAR_BUDGET`, que anula o `skillListingBudgetFraction`;
    - JSON inválido, que agora nomeia o arquivo e a linha.
- `tests/test-merge-settings.sh` passou de 90 para 178 casos: os do merge do time, com
  fixture neutra, e os das três decisões.

## [0.77.1] — 2026-10-23

### Segurança

- **`fast-uri` 3.1.9 no template da `motion-reel`.** Saíram hoje quatro alertas para o
  `fast-uri` antes da 3.1.9 (GHSA-333x-w4r6-6crp, GHSA-w74x-v6f9-j3xg, GHSA-wjr9-j795-jxcr e
  GHSA-xhq7-xmqj-769h; dois médios e dois baixos). O piso da dependência direta sobe para
  `^3.1.9`. O lock foi regenerado com `npm update fast-uri --package-lock-only
  --ignore-scripts`, e só a entrada do `fast-uri` mudou. Desde os alertas, o osv-scanner do CI
  reprovava todo PR do plugin.

## [0.77.0] — 2026-10-23

### Adicionado

- **Barra de status em modo painel** (núcleo único, #241). O `scripts/statusline.js` agora
  tem dois modos. O painel mostra até 7 linhas: modelo, branch e PR, tokens, sessão e custo,
  contexto e os limites de 5h e de 7 dias. O curto é a linha única de antes. O kit do time
  passa a usar este mesmo arquivo.
  - Quem escolhe é a configuração: `bash kit-setup.sh --statusline curto|painel` grava
    `~/.claude/statusline-modo`, e `CLAUDE_STATUSLINE_MODO` troca o modo num terminal só.
  - Instalação nova fica no painel. Quem já tinha a barra e roda o setup sem a opção ganha
    `curto` e continua vendo a barra de antes.
  - O 👤 de quem está no teclado e o registro da sessão em `session-owners.jsonl` só
    aparecem com `CLAUDE_WHO`, `~/.claude/whoami` ou o kit do time instalado.
- `tests/test-statusline-painel.sh` e `tests/test-kit-setup-statusline.sh`. O
  `test-statusline-sessao.sh` passa a ser a suíte do modo curto.

### Corrigido

- **A barra não some mais em silêncio.** O `statusline-command.sh` mostra `[statusline]`
  quando o node quebra, em vez de uma barra vazia.

## [0.76.0] — 2026-10-23

### Adicionado

O Codex vira recurso daqui (F5 do núcleo único, #241).

- **`scripts/codex-espelho.sh` no SessionStart.** Quando a versão do plugin muda, ele leva
  para o `~/.codex/hooks` a versão nova dos guards que a pessoa já pôs lá (nunca cria guard
  novo) e copia o `hookjson.js` para o `~/.codex/scripts`. Nada aponta para o cache versionado:
  o guard é cópia, e a cópia envelhecia. A versão espelhada fica em `${CLAUDE_PLUGIN_DATA}`.
- **`hooks/rtk-codex.sh`** (porte do kit do time, sem jq). Ele reescreve o comando do Codex
  para o rtk, inerte sem rtk. Nunca reescreve git push, git em worktree nem o que o
  `check-careful` vigia: no Codex, o `allow` da reescrita passaria por cima do `ask`.
  - A guarda ganhou as regras que o `check-careful` ganhou na F4: descarte local, listagem do
    ambiente, segredos além do `.env` e `Remove-Item`. Os 9 casos-espelho falham no hook do
    time.
- **`scripts/codex-optimize.sh`** (porte do kit do time). Ele cria os perfis, baixa o
  esforço, desliga plugins que não são de dev e instala e registra os guards (com o
  `hookjson.js` junto) antes do `rtk-codex`. Precisa de python3, e sem ele avisa e sai.
## [0.75.0] — 2026-10-23

### Mudado

Scripts que o kit do time passa a receber daqui (F5 do núcleo único, #241). As suítes do time
do `hitl-loop` e do `medir-sessao` já passavam inteiras contra os scripts daqui. Nos outros
três, entra o que só o time tinha:

- **`worktree-gc`:** o `next-env.d.ts` é regenerável, porque o Next o reescreve a cada build.
  O `supabase/.temp` passa só se for cópia byte a byte do do clone, porque guarda a qual
  projeto o worktree está ligado. Em 13/10/2026 os dois seguraram 5 worktrees já mergeados no
  time.
- **`memoria-link`:** com o `publicar-memoria.sh` instalado (o kit do time), a dica de
  publicação aponta para ele, que abre o PR e limpa o clone. Sem ele, continua o commit à mão.
- **`instrucoes-projeto`:** o `@AGENTS.md` no meio da frase perde só o `@`. "Veja @AGENTS.md
  para..." vira "Veja AGENTS.md para...", e a frase segue legível.

## [0.74.0] — 2026-10-23

### Mudado

- **`check-careful` com a união das duas suítes** (F4 do núcleo único, #241). O kit do time
  passa a receber este hook. A suíte tem 99 casos, verdes também no `--codex`.
  - **Do kit do time:**
    - o push na main decidido pela posição de comando e pelo branch do repo-alvo, seguindo o
      `cd` do próprio comando. Assim "git push" citado num heredoc, numa string do python ou
      num caso de teste não pergunta, e push na main depois de `cd` para um repo na main
      pergunta;
    - a escotilha `HOTFIX_MAIN=1`, que cala só a regra da main;
    - o DDL (CREATE/ALTER TABLE) com executor;
    - as regras da casa (`db-query.sh`, `.env.1password`, cofre de tokens), que só disparam
      onde essas coisas existem.
  - **Decisões do Ruan sobre os conflitos:**
    - **segredo citado, meio-termo:** pergunta quando o comando pode imprimir ou mandar o
      segredo. Passa quem só o carrega no ambiente (`source`/`.`, `--env-file`, captura numa
      variável, `env $(cat x.env)`) e operação de arquivo (`cp`, `mv`, `rm`, `ln`). Nome que
      termina em `.env` (`dev.env`) entra na regra, e `process.env`/`import.meta.env` não são
      arquivo;
    - **rm -rf de pasta relativa dentro de repo:** pergunta, porque o git não devolve pasta
      ignorada;
    - **git push apagando branch:** pergunta só quando a branch não tem PR mergeado. Com o
      `gh` ausente ou falhando, pergunta.
  - **Aviso de bypass:** fica o deste kit (um aviso por sessão, sem perguntar nada).
  - **`scripts/rtk-holdout.sh`** vem junto do `rtk-claude` (o par sorteio no hook e conta no
    relatório), com a suíte `tests/test-rtk-holdout.sh`. Desligado por padrão: só com
    `RTK_HOLDOUT_PCT`, e só para quem tem rtk.
  - **Velocidade:** campos por expansão de parâmetro, `ask` sem node e pré-filtros sem
    processo. Sozinho, o hook caiu de 102 para 55 ms. O `pre-bash` com rtk mede 82 ms, abaixo
    do teto de 120 do plano.
  - **Replay de 30 dias** (35.821 comandos reais com palavra-gatilho), hook do time contra
    este:
    - 32.788 passam e 248 perguntam nos dois;
    - **todo `ask` que só o time dava era falso positivo** (push ou rm citado em heredoc,
      string ou laço de teste), com uma exceção: leitura de `dev.env`, que entrou na regra;
    - a mais, perguntam: segredo 1.449 depois do meio-termo (1,4% do corpus de 106 mil),
      rm -rf relativo em repo 609, push apagando branch 266 (a maioria com o cwd histórico
      apagado, sem como confirmar o PR), listagem de ambiente 69 e descarte local 23.

## [0.73.0] — 2026-10-23

### Adicionado

- **`rtk-claude.sh` no fim do `pre-bash`, inerte sem rtk** (F3 do núcleo único, #241). É o
  porte do kit do time, sem jq. O payload vem do `kit_campos`, e o deny é lido por node, com o
  mesmo cache por mtime.
  - O hook nunca reescreve:
    - `git … push`, em nenhum cwd, com a regra do claude-config-team#378, que aceita prefixo
      de env e wrappers;
    - `git` dentro de worktree, porque o guard do harness só lê `git` como primeiro token;
    - comando que toca segredo do `permissions.deny`;
    - comando cuja saída vai para outro comando.
  - Ele não roda no PowerShell nem depois de um guard que falou. Com o `ask` do
    `check-careful` na mesa, a pessoa aprova o comando cru, e o dispatcher não precisa fundir
    dois JSONs.
  - A suíte veio do time (`tests/test-rtk-claude.sh`), com o deny do template daqui. Ficou de
    fora um caso com nome de cliente, que o gate de dado de cliente barra.
- **`path-rules.local.conf`.** Depois do conf do kit, o `path-rules` lê o
  `~/.claude/hooks/path-rules.local.conf` da máquina, se ele existir. Uma linha com o mesmo
  glob troca o texto da regra do kit, e o texto `-` a tira. É onde mora o que é da casa: o kit
  do time instala o dele, e quem usa o plugin pode ter o seu.

### Mudado

- **`path-rules`:** `~/` no padrão casa só o home, e não o settings de cada projeto (B1 da
  avaliação de 20/10). O JSON sai montado em bash, sem o segundo node.
- **`lint-modificados`:** o aviso do Stop sai como `systemMessage` (B5). Antes ele ia para o
  debug log e ninguém o via.
- **`hooks.json`:** o `touch` do `repo-session` no PostToolUse vai em `async` (B9). O `anota`
  do lint fica síncrono, porque o Stop lê a lista dele.
- **`session-size-guard`:** grava o marcador do primeiro aviso de 300K, que o `usage-weekly`
  do kit do time lê para medir aviso ignorado.
- **`pre-prompt`:** roda o `warn-sem-jq.sh` quando ele existe (só no kit do time). O fallback
  sem node tira o prefixo em bash puro: com `sed`, um PATH mínimo devolvia nada.
- **Paridade:** as suítes do time do `path-rules`, do `session-size-guard`, do
  `lint-modificados` e do `pre-prompt` passam inteiras contra os hooks daqui. O `pre-bash` também
  passa, menos a fusão do rtk com o `ask` (acima).

## [0.72.2] — 2026-10-23

### Segurança

- **`zod` 4.6.6 no template da `motion-reel`.** O alerta GHSA-mrhx-c7xc-m3w5 (alta, 8.2) saiu
  hoje para o `zod` antes da 4.6.6: memória esgotada ao validar coleções grandes demais. O
  `@remotion/studio` fixa o `zod` 4.3.6, e até o 4.0.538 fixa o 4.5.4, então a correção entra
  em `overrides`, como a do `nanoid`. O lock foi regenerado com `--package-lock-only
  --ignore-scripts`, e só a entrada do `zod` mudou. O osv-scanner do CI reprovava todo PR do
  plugin desde o alerta.

## [0.72.1] — 2026-10-23

### Mudado

- **`pre-bash.sh` lê o payload uma vez para todos os guards** (F3 do núcleo único, #241,
  invariante 4). Cada guard abria o próprio node, a ~40 ms cada no macOS. Um comando que casava
  os cinco gatilhos abria cinco nodes. Agora o dispatcher lê os cinco campos com um node só, na
  primeira vez que um gatilho casa, e os guards pedem os deles ao `kit_campos`, no formato do
  `hookjson.js`. Fora do dispatcher (Codex, suíte, hook chamado à mão), o guard lê sozinho,
  como antes.
  - A suíte conta as chamadas com um node de mentira no PATH. Contra a 0.72.0, o comando que
    casa os cinco gatilhos abria 5 nodes.
  - Um guard de mentira compara o `kit_campos` com o `hookjson.js` em seis payloads: heredoc,
    CRLF, array do Codex com `workdir`, campo ausente, acento e quebra de linha no cwd.
- **`block-cd-leitura-relativa`, `block-delete-branch-with-children` e
  `block-parallel-clone-switch` prontos para o kit do time.** As três suítes do time passam
  inteiras contra os hooks daqui, também no `--codex`. Entram os três casos que só o time tinha:
  o `rtk` na frente da leitura, o `--repo` entre aspas e a tag de heredoc com hífen.

## [0.72.0] — 2026-10-23

### Mudado

- **`block-main-commit` lê o payload com um node só e passa a servir ao kit do time** (F3 do
  núcleo único, #241). Até aqui o hook abria o node duas vezes, uma para o comando e outra
  para o cwd. Agora o `hookjson.js` devolve os dois numa chamada, como manda a invariante 4 do
  plano: são ~30 ms a menos em todo Bash com `commit`. A suíte conta as chamadas com um node de
  mentira no PATH, e contra a 0.71.1 os dois casos novos falham, também no modo `--codex`.
  - O texto do bloqueio sugere "uma feature branch ou um worktree". O worktree é a convenção
    do time, e assim a mesma mensagem serve aos dois kits.
  - A paridade com a suíte do time é 82 de 82 casos, sem caso sem par. O kit do time passa a
    receber este hook pela `nucleo.lista` e apaga a cópia dele.

## [0.71.2] — 2026-10-23

### Corrigido

- **`worktree-gc.sh` e o aviso de worktree mergeado buscam o head do PR que não está no
  clone.** Os dois já aceitavam o tip contido no head do PR, mas só com o objeto do head aqui.
  Com os últimos commits do PR feitos noutro clone, o head só existe em `refs/pull/<n>/head`,
  que o `fetch --prune` não traz: o `--verificar` dizia "NÃO mergeada" e o aviso do
  SessionStart nunca acendia. O mesmo defeito que o git-sync corrigiu na 0.71.1.
  - A consulta ao `gh` e à API passa a trazer o número do PR, e o head ausente é buscado
    sem gravar ref nem `FETCH_HEAD`, sem prompt de senha nem de passphrase.
  - Head que nem o origin tem fica `keep`, agora com o motivo "head do PR #n indisponível"
    em vez de um "NÃO mergeada" seco.
  - O passo à mão da skill `worktrees` ("Limpeza no fim") troca o `== headRefOid` pelo
    `merge-base --is-ancestor`, com o `fetch` do head. A ressalva da 0.71.1 no SKILL.md do
    git-sync sai: a prova dos dois agora é a mesma.
  - Prova no `tests/test-worktree-gc-head-pr.sh`, pelo `gh` e pela API: o teste falha no
    script anterior. Os gh falsos do `test-worktree-gc.sh` e do `test-warn-branch-worktree.sh`
    passam a responder também à forma `number,headRefOid`; as asserções não mudaram.

## [0.71.1] — 2026-10-23

### Corrigido

- **`git-sync`: tip atrás do head do PR não é mais "o tip avançou".** Em 23/10/2026, num
  projeto de cliente, 9 branches `[gone]` com PR mergeado saíram preservadas por "avançou". Os
  últimos commits do PR tinham sido feitos noutro clone, e o tip local estava contido no head.
  Porte do mesmo fix do kit do time (VAMOO-AI/claude-config-team#414).
  - Uma função só, `relacao_head_pr`, decide em todos os caminhos: dry-run, apply, remoto vivo,
    remota sem cópia local, worktree e o aviso de push. Ela vale para o `gh` e para a API REST.
  - Quando o objeto do head não está no clone, a função o busca em `refs/pull/<n>/head` sem
    gravar ref. Se ele não vier, o motivo é "head do PR indisponível".
  - Tip igual ao head ou contido nele vira candidata a `-D`. Head ancestral do tip (avançou) e
    divergência preservam a branch, cada um com o seu motivo.
  - Prova no `tests/test-git-sync-cleanup-head-pr.sh`: o teste falha no script anterior.

## [0.71.0] — 2026-10-22

### Mudado

- **O aviso de clone fora da main vale também na sessão do próprio clone, quando o repo tem
  worktree vivo.** Até aqui só a sessão do worktree avisava. Com worktree, o clone é a base
  deles e fica na main, só pra leitura; sem worktree nenhum, branch no clone é o jeito normal
  de trabalhar e segue sem aviso. O caso "sessão no próprio clone, numa feat/x: nada a avisar"
  da suíte se inverteu (o fixture tem worktree vivo), e entrou o caso do clone sem worktree,
  calado. Decisão de 22/10/2026 na #241: com isso o `warn-branch-worktree.sh` faz o mesmo nos
  dois kits e o kit do time passa a copiá-lo daqui (F2 do núcleo único).

## [0.70.0] — 2026-10-22

### Mudado

- **`compact-estado.sh` e `repo-session.sh` servem também ao kit do time** (F2 do núcleo
  único, #241). O time passa a copiá-los do cache do plugin (`nucleo.lista`) e apaga as
  cópias dele.
  - Casos do time portados para o `test-precompact.sh`: acento no nome e no HEAD longo, nome
    com espaço sem aspas, poda só por idade, o hook instalado em `~/.claude/hooks` com o
    `hookjson.js` em `~/.claude/scripts` e o hook não instalado.
  - O único vermelho: com o `~/.claude/scripts/publicar-memoria.sh` na máquina (o kit do
    time), a memória pendente aponta esse script; sem ele, segue a skill `memoria-projeto`.
  - O `test-block-parallel-clone-switch.sh` prova o `repo-session.sh` instalado do mesmo
    jeito.
  - Fica de fora o `warn-branch-worktree.sh`: o time avisa o clone fora da main também na
    sessão do próprio clone, e este kit não avisa de propósito. É decisão pendente na #241.

## [0.69.0] — 2026-10-22

### Adicionado

- **O `instrucoes-projeto.sh` instala o `.worktreeinclude`.** Desde a 0.66.0 quem copia o
  `.env` ignorado para o worktree novo é o próprio Claude Code, mas só com um
  `.worktreeinclude` na raiz, e nada o instalava (a 0.66.0 só mandava copiar o modelo). Num
  repositório git sem o arquivo, o `--check` acusa a falta e o `--apply` copia o
  `plugin/templates/worktreeinclude.exemplo`, em qualquer classe; nunca sobrescreve o do
  projeto e não age fora de repositório git. O `setup` e a skill `worktrees` apontam o
  passo. Na máquina do kit do time, 23 de 24 projetos com `.env*` ignorado não tinham o
  arquivo.

### Corrigido

- **O `memoria-link.sh` não liga mais o diretório de projeto do worktree.** A memória
  automática é por repositório e compartilhada entre worktrees
  ([doc](https://code.claude.com/docs/en/memory.md#auto-memory)), então esse link nunca era
  lido. O `ligar_worktrees()` saiu, e o teste agora reprova se o worktree ganhar link. Os
  links que já existem caem no `limpar_quebrados` quando o worktree é removido.
- **Comentário do `compact-estado.sh`:** o kit do time também fundiu o par antigo e não
  grava mais no `~/.claude/.cache/precompact`; a poda por idade só limpa o resto.
- Porte de VAMOO-AI/claude-config-team#406 e #408 (#280).

## [0.68.0] — 2026-10-22

### Adicionado

- **Os guards entendem o payload do Codex.** O Codex manda o comando em array
  (`["/bin/zsh","-lc","<cmd>"]`) e a pasta em `tool_input.workdir`, sem o `cwd` do Claude
  Code. O kit não registra hook no Codex, mas o kit do time registra. Quando ele passar a
  usar estes guards, o `hookjson.js` daria `/bin/zsh,-lc,<cmd>` e um `cwd` vazio, e o guard
  decidiria sobre o texto errado.
  - O `hookjson.js` devolve o script do `-lc`/`-c` em `tool_input.command`. O `cwd` cai
    para `tool_input.workdir` e depois para `tool_input.cwd`, na mesma ordem do kit do
    time. Nenhum hook mudou, e o payload continua lido uma vez só.
  - As suítes de `check-careful`, `block-main-commit`, `block-delete-branch` e
    `block-parallel-clone-switch` ganham o modo `--codex`. Contra o `hookjson.js` da
    0.67.0, falham 16, 37, 30 e 29 casos; com o fix, zero. O CI roda os dois modos no
    `validate`, no `macos` e no `windows`.
  - Porte de VAMOO-AI/claude-config-team#345. Fase F1 do núcleo único (#241), o trilho para
    o kit do time usar os hooks e scripts daqui. No Claude Code de quem usa o kit nada muda.
- **Fila de pendentes do núcleo: `tests/esperado-falhar.txt`.** Caso portado do kit do
  time que o hook daqui ainda reprova entra nessa fila, com a contagem, em vez de ser
  apagado. As suítes de guard leem a fila pela `tests/lib-esperado-falhar.sh`. Caso
  listado que falha sai como pendente e não reprova. Caso listado que passou reprova como
  órfã, para a linha sair. O `tests/test-esperado-falhar.sh` confere o formato e a lib. A
  fila nasce vazia: a F1 não porta caso.

## [0.67.0] — 2026-10-22

### Corrigido

- **O `git-sync` consulta o repo do `origin`, não o `upstream`.** Sem `gh repo set-default`, o
  `gh` prefere um remote `upstream`, e o relatório de PR e a prova de merge saíam do repo
  errado (por exemplo, num projeto clonado de template).
  - O script exporta `GH_REPO` antes do primeiro `gh`, com esta precedência: ambiente >
    `git config git-sync.repo` > slug do origin.
  - As sondagens `gh repo view` recebem o slug como argumento.
  - A API REST usa o mesmo slug.
  - Teste novo: `tests/test-git-sync-gh-repo-origin.sh`, com 17 falhas contra o script da
    0.66.1 e verde com o fix.
  - Porte de VAMOO-AI/claude-config-team#289.

### Adicionado

- **`scripts/paridade.sh --arquivos`.** Compara, pelo hash do que está no git, as skills e os
  hooks que existem neste kit e no `claude-config-team` (`vamoo-<nome>` casa com `<nome>`).
  - Diz qual lado é mais novo pela data do último commit; `--json` imprime o mesmo relatório.
  - As exceções de propósito ficam em `scripts/paridade.ignore`.
  - O job `paridade-conteudo` do CI só avisa. Se o token do Actions não ler o repo privado do
    time, ele pula com aviso.
  - Teste: `tests/test-paridade-arquivos.sh`.
  - Vale até a F10 do núcleo único (#241), quando o `paridade.sh` sai.

### Mudado

- O parágrafo de quem mantém o kit saiu do topo deste arquivo e foi para o `CONTRIBUTING.md`.
  Aqui fica a nota para quem usa.
- Esta versão resgata o conteúdo do #186, fechado sem merge em 14/10/2026.

## [0.66.1] — 2026-10-22

### Alterado

- **Skills enxutas contra o Opus 5.5** (#261): `verificacao` (167 → 129 linhas), `harness-check` (175 → 125), `find-docs` (151 → 45) e `memoria-projeto` (181 → 74).
  - Fica o que contraria a intuição do modelo: casos de produção, rótulos MEDIDO/ESTIMADO, a defasagem contra o kit, o ID pela versão instalada, o gate de credencial e a publicação.
  - O que é da casa e saiu do corpo foi para `references/`: o CI vermelho em `verificacao/references/testes-flaky.md`, e o índice e as armadilhas em `memoria-projeto/references/`.
  - A `harness-check` aponta o `/skill-doctor` e o `/doctor prompt-audit` para o custo por skill e para a auditoria do prompt.

### Corrigido

- **`find-docs`: o `ctx7` velho é atualizado.** A checagem compara a versão com o pin 0.5.13 em vez de só ver se o comando existe. Antes, uma 0.5.10 instalada ficava para sempre.

## [0.66.0] — 2026-10-22

### Hooks: 4 cortados, 1 trocado pelo nativo, 2 pares fundidos (#261)

- **Cortados:** `block-monitor-ci` (0 bloqueios; o Monitor nativo já ensina a espera),
  `branch-guard` (o `block-parallel-clone-switch` corta a troca na origem),
  `memoria-worktree-link` (a memória automática é por repositório e compartilhada entre
  worktrees) e `notify-stop` (o app desktop notifica; `afplay`/`osascript` não existem no
  Windows nem no Linux). No terminal fora do iTerm2/Ghostty/Kitty, o sino é
  `"preferredNotifChannel": "terminal_bell"` no settings.json.
- **`worktree-seed-env` vira `.worktreeinclude`:** modelo em
  `plugin/templates/worktreeinclude.exemplo` (`.env` e `.env.*`, sem `.npmrc`/`bunfig.toml`).
  Copie para a raiz do projeto: o Claude Code copia o env ignorado para cada worktree novo.
- **Fundidos:** `precompact-snapshot` + `precompact-devolve` viram `compact-estado.sh`, que
  calcula o estado no `SessionStart(compact)` (sem cache, sem PreCompact, fora do
  `pre-prompt`); `warn-branch-behind` + `warn-worktree-stale` viram `warn-branch-worktree.sh`,
  que lê o `.cwd` do payload. Numa sessão de worktree do desktop, o aviso de worktree
  mergeado agora dispara.
- **`path-rules` fica:** plugin não entrega `rules/`, e subagent em worktree não carrega
  `.claude/rules/`.
- `pre-prompt.sh` com 3 hooks; `hooks.json` de 16 para 12 entradas.

## [0.65.0] — 2026-10-22

### Alterado

- **Deny: force push em main/master, `supabase db push`/`link`/`login` e `vercel login` por caminho absoluto, `sudo` e `env`** (#270, porte de VAMOO-AI/claude-config-team#400).
  - **O que passava:** `sudo git push -f origin main`, `/usr/bin/git push --force origin main`, `/usr/bin/env FOO=1 git push …`, `/opt/homebrew/bin/supabase db push`, `sudo supabase link` e `env FOO=1 vercel login --github`. O CLI não tira esses wrappers antes de casar o deny.
  - **Bash:** entram as famílias `/*/…` (ancorada em `/`, para não pegar `grep -rn "supabase db push"`), `sudo *…`, `env *…` e `/*/env *…`, com o gêmeo, mais os curingas `*supabase* login` e `*vercel* login`. São 142 regras.
  - **PowerShell:** espelho de `sudo`, `env` e dos curingas, 54 regras. A família por caminho POSIX não tem espelho, porque no Windows o caminho começa pela letra do disco; o teste do espelho isenta só ela e reprova regra `PowerShell(/…)`.
  - **Quem já tem o kit:** o `merge-settings.js` entrega os 196 padrões novos a quem já tem o settings.
  - **Fora:** `./node_modules/.bin/supabase …`, `~/.bun/bin/bunx …` e `/usr/local/bin/npx supabase …`.

## [0.64.3] — 2026-10-22

### Mudado
- `ship`, `baseline` e `bot-discord` mais curtas (#261). A `ship` cai de 297 para 250 linhas: a Vercel bloqueada pelo author do commit vira `references/vercel-author-bloqueado.md`, e as Regras duras deixam de repetir o corpo. A `baseline` diz uma vez só o bloco de comandos e a exceção aceita, e o pilar 06 troca o init genérico do Sentry pelas pegadinhas. O `03-deploy-vps.md` da `bot-discord` (336 para 200) aponta para a `monitoramento-infra` em reboot, `boot-guard`, CPU alta, firewall, backup e hardening, e fica com o que é do bot.

## [0.64.2] — 2026-10-22

### Mudado
- `worktrees`, `orquestracao` e `git-sync` enxutas contra o Opus 5.5 (#261): de 311, 131 e 492 linhas para 95, 86 e 94. Sai o que o modelo já faz sem skill: git genérico, o catálogo do guard que a 2.1.306 já resolve, a mecânica do Workflow que a `workflow-authoring` built-in cobre e o fallback manual de escrita da git-sync. Ficam a prova de cleanup, o banco local compartilhado, o seed de env e os lotes por dependência. Flags, `--cleanup-apply`, `gh`/API REST e convivência de time foram para `git-sync/references/flags.md`. Pressure test com a skill: 6/6 antes e 6/6 depois nas duas skills com cenário.

## [0.64.1] — 2026-10-22

### Alterado

Itens da avaliação contra o Opus 5.5 (#261):

- **`n8n-workflow-agent` e `whatsapp-inbox-stack` voltam a ser acionadas pelo Claude.** Eram
  só-slash, e assim as travas mais caras (webhook derrubado, flood, teste que atinge gente real)
  só carregavam quando o mentorado lembrava de chamar. As duas descriptions somam poucas
  centenas de caracteres; a soma do catálogo segue dentro do teto do
  `test-skill-descriptions.sh`.
- **`secscan`: o gatilho deixa de disputar com o `/security-review`.** A description agora diz
  que ela varre o repositório inteiro, aponta o `/security-review` para revisão só do diff e a
  `auditoria-seguranca` para o entregável a terceiro.

## [0.64.0] — 2026-10-22

### Adicionado

- **`monitoramento-infra`: `boot-guard`** (#238). É um timer systemd para VPS com Docker Swarm +
  Traefik.
  - Roda 90 s depois de cada boot e reata o service que voltou `1/1` fora da overlay ou sem
    escutar a porta em `mode: host`.
  - A ordem dos tiers é configurável em `ORDEM_TIERS` (padrão: dado → proxy → app).
  - As labels `boot-guard=ignore` e `boot-guard.tier=` ajustam service por service.
  - Service de dado ou proxy com `start-first` não é forçado: o guard só relata.
  - Instalação e verificação em `references/vps.md`. O teste em `tests/test-boot-guard.sh`
    simula o Swarm com stubs e foi provado contra três mutantes.
  - Veio do guard que o kit do time usa na própria frota, escrito sem nenhum nome dela.
  - Ainda não rodou num Swarm de verdade: o teste exercita a lógica, não o `nsenter` nem o `ss`
    reais.

## [0.63.0] — 2026-10-22

### Segurança

Porte do P0 de segurança do kit do time (#246 e #249). Rode `/kit-vamoo:setup` para o deny
novo chegar ao seu `settings.json` (`|setup` nas novidades).

- **Gêmeo sem o ` *` final.** Pela doc, o ` *` final só casa comando sem argumento quando é o
  único curinga da regra. Por isso `npx supabase db push`, `bunx supabase link` e
  `npx vercel login`, sem nada depois, passavam pelo deny. Toda regra de deny e de ask com mais
  de um curinga que termina em ` *` ganhou o gêmeo, em Bash e em PowerShell.
  - O `negado()` do `tests/test-merge-settings.sh` dava verde falso a esses casos; foi corrigido
    e reprova o template antigo.
  - Uma invariante nova exige o gêmeo em toda regra desse tipo (#249).
- **Freio em bypass.** O deny passa a barrar force push em `main`/`master`, também atrás de `env`,
  e `rm -rf` em `/`, `~` e `$HOME`. Push normal, force push em branch de feature e limpeza de
  pasta descartável continuam livres. Cada padrão tem no teste o caso que ele pega e o vizinho
  legítimo que ele deixa passar. O allow `Bash(git push *)` continua; o deny vence (#246).
- **Deny de leitura** de:
  - cópias `.env.bak*`, `.env.*.bak*` e `.env.tokens*`;
  - `.env.prod`, `.env.dev` e `.env.preview`;
  - `~/.codex/auth.json`;
  - token da Vercel no macOS, no Linux e no Windows. O caminho do Windows não foi medido no CLI.
- **desktop-commander negado.** As tools dele leem arquivo e rodam shell fora de todo hook e do
  deny. O merge do settings é união, então quem apagar a regra a recebe de volta no próximo setup.

### Alterado

- **Agentes.** O `revisor` ganhou o alvo padrão (`git diff origin/main...HEAD`), as cinco
  categorias que revisor costuma pular e a varredura de interpolação em SKILL.md. O `executor`
  pode dar push, sem force, na branch do próprio lote, e o `subagentes.md` registra essa exceção.
- **`CLAUDE-global.md`.**
  - Arquivo de projeto se edita por Read/Edit/Write, porque o `path-rules` e o lint do Stop não
    veem `cat`/`sed`/heredoc.
  - O bloco `PENDENTE:` vem antes do `wrap_up`, com a decisão principal no `ask`.
  - A nota do `cd && grep` deixou de dizer que o modo padrão é o acceptEdits; é o Auto desde a
    0.56.0.

## [0.62.2] — 2026-10-22

### Corrigido

Bugs da avaliação contra o Opus 5.5 (#261):

- **`n8n-workflow-agent`: o dedup só descarta a mensagem em `EEXIST`.** O exemplo de
  `references/messaging-patterns.md` tratava qualquer falha ao gravar o lock em `/tmp` como
  duplicata. Com disco cheio ou sem permissão, o agente ficava mudo e não deixava log. Agora só
  `EEXIST` descarta, e qualquer outra falha segue com aviso. A seção também ganhou o caso de
  queue mode, em que cada worker tem o próprio `/tmp`, com o dedup feito no Redis (`SET … NX EX`)
  ou numa tabela com chave única. Espelho do kit do time (VAMOO-AI/claude-config-team#397).
- **`mcp-sistema`: o passo do ChatGPT deixa de se contradizer.** A página de instalação mandava
  usar o "modo desenvolvedor" na `references/pagina.md:34` e Plugins na tabela da linha 76.
  Ficou o fluxo de Plugins → Criar servidor MCP personalizado, que é o da doc atual da OpenAI.
- **`tests/test-sem-dado-de-cliente.sh` reprova URL de capacidade.** São as URLs em que a
  própria URL é a senha: tópico ntfy com 12 ou mais caracteres, webhook do Discord ou do Slack
  com token, e `?token=`/`key=`/`secret=` com valor literal. Placeholder, `{{env:…}}` e `$VAR`
  passam. O autoteste ganhou um caso de cada tipo. Esse é o gate que a F7 pedia antes de portar
  skills de segurança e de monitoramento.

## [0.62.1] — 2026-10-22

### Corrigido

- **`/kit-vamoo:setup` tira o MCP do dotcontext de quem ainda o tem (#239).** O plugin parou
  de registrar o MCP na 0.56.0. Só que o `install.sh` de antes de 24/08/2026 o gravou no
  escopo de usuário, e ele continuava abrindo um processo node a cada sessão e lendo arquivo
  sem passar pelo deny de `.env*`. O setup agora lê o `~/.claude.json` e, se o dotcontext
  estiver lá, roda `claude mcp remove dotcontext --scope user`. Sem o registro, ele nem chama
  o `claude`. Prova em `tests/test-kit-setup-dotcontext.sh`, com o `claude` substituído por um
  stub.
- **`ship`: PR em rascunho sai do rascunho antes da espera do CI (#258).** CI que pula
  rascunho deixa os jobs `SKIPPED`, e o `gh pr checks` sai 0. A §4 agora confere `isDraft`,
  roda `gh pr ready` e espera o run novo aparecer antes do watch. Espelho do kit do time
  (VAMOO-AI/claude-config-team#390).

### Alterado

- **`gerar-imagem` só manual e descriptions mais curtas (#237).** Cada geração é paga, por
  isso a `gerar-imagem` ganhou `disable-model-invocation: true`, e a `diretor-imagem` aponta
  para `/kit-vamoo:gerar-imagem`. As descriptions da `diretor-imagem` e da `guardrails-ia`
  encolheram para o texto do kit do time, sem perder gatilho.

## [0.62.0] — 2026-10-22

### Removido

- **Quatro skills saem e duas delas se fundem em outras.** Espelho da avaliação das skills
  contra o Opus 5.5 (#261, #263): sem skill nenhuma, o Opus 5.5 acerta 11 de 15 cenários de
  pressão. Ficam as skills que ainda mudam a decisão.
  - `grill-me`: era só um atalho para a `grilling`. Use `/kit-vamoo:grilling`.
  - `grill-with-docs`: a `grilling` ganhou o que ela tinha. Em projeto com `.context/`, lê o
    `AGENTS.md` e a doc antes de perguntar, respeita estado intencional (nó desabilitado,
    flag) e grava cada decisão no lugar certo ao fechar.
  - `find-skills`: virou a seção "Procurar skill pronta" da `skills-projeto`, com a CLI na
    versão fixa, a régua de procedência e uma regra dura. A skill busca e apresenta, e o `add`
    só acontece com pedido explícito, inclusive em modo `auto`. O
    `tests/test-skill-sem-injecao.sh` passa a conferir a regra na `skills-projeto`, que
    continua acionável pelo Claude: no Sonnet ela ainda faz diferença.
  - `reverse-engineer-anything`: quase tudo era texto do upstream, e o corpo mandava rodar
    `rea setup`, que registra o MCP para o usuário inteiro. O que era regra do kit virou
    `docs/engenharia-reversa-rea.md`.
  - O roteamento do `CLAUDE-global.md` aponta para `/kit-vamoo:grilling` (`|setup` nas
    novidades). README, catálogo do skills.sh, `docs/seguranca.md` e `docs/paridade.md`
    também acompanham. No `paridade.md` saiu ainda a linha defasada que dizia que
    `diretor-imagem` e `gerar-imagem` só existiam aqui.

## [0.61.1] — 2026-10-21

### Corrigido

- **audit-multidim: a existência de chave em `.env*` passa pelo `env-tem-chave.sh`.** A regra
  dura dos auditores (`plugin/workflows/audit-multidim.js:19`) mandava, "no máximo", `grep -c`
  no `.env`, e o deny do kit nega esse comando: o auditor perdia um turno na recusa ou relatava
  a chave como não conferida sem dizer por quê. Agora ele roda o `env-tem-chave.sh` do cache
  do plugin, que diz `presente`, `vazia` ou `ausente` sem imprimir o valor. Sem o script, a chave
  sai "não medido". Conferido nesta máquina: `grep -c` num `.env.local` é negado e o script
  passa. Como o `/kit-vamoo:setup` é quem copia o workflow para `~/.claude/workflows/`, a
  correção chega com o setup (`|setup` nas novidades). Espelho do kit do time
  (VAMOO-AI/claude-config-team), onde a mesma regra aponta o `~/.claude/scripts/env-tem-chave.sh`.

## [0.61.0] — 2026-10-21

### Adicionado

- **motion-reel: bancada de pior caso na galeria.** `galeria.py <projeto> --pior-caso` renderiza o
  `presets/pior-caso.json` em 9:16 e 16:9 (`out/galeria-pior-caso/`): `Grande` com 7 e 8 letras,
  `swap` com 16 e 17 caracteres, `ranking` com 6 itens e com 1, valor em real com milhar e
  centavos, nome composto com acento em caixa alta, comando longo no `desk` e pílula sem "o".
  O pior-caso fica fora da lista de presets. O `Grande` do Reel aceita a palavra por `props.word`
  no `timeline.json`.
- **motion-reel: sons declarados pela cena.** Cada cena declara os efeitos no `src/sons.mjs`, nos
  mesmos tempos da animação (que ficam no `tempos.mjs`); o `track_cinema.py` lê pelo Node e o
  espelho à mão (`SFX_BY_TYPE` e `scripts/tempos.py`) saiu. Com `impacto: true`, o pico do WAV cai
  no quadro do contato (clique, pouso, golpe). O `track_cinema.py` ganhou `--eventos`. Sem Node,
  ele para e avisa.

### Mudado

- **motion-reel: texto medido.** O `fit()` mede com `measureText` na fonte real
  (`@remotion/layout-utils` 4.0.484, MIT) em vez de estimar 0,56 em por caractere: palavra mais
  larga que a área encolhe em vez de sair cortada na borda. O Film e o Reel só montam as cenas
  depois do `useFont`, `equilibrar()` faz a quebra equilibrada (o `swap` usa `textWrap: balance`)
  e os números do `ranking` e do `versus` são medidos.
- **motion-reel: som do CTA na pílula.** O som segue a entrada da pílula, que antes podia sair até
  25 quadros fora dela.

Porte à mão de VAMOO-AI/claude-config-team#389. Medição de texto com ideia do HyperFrames (Apache-2.0)
e das skills da Remotion.

## [0.60.0] — 2026-10-21

### Adicionado

- **motion-reel: revisão de motion no QA.** O passo 7 do `SKILL.md` traz quatro perguntas para
  ler a folha de transições e o `revisar.sh faixa`: aparecem dois estados sobrepostos na troca?
  a curva para de repente? a escala cresce do ponto certo? opacidade, posição e cor andam em
  sincronia? Os achados vão numa tabela Antes | Depois | Por quê, com veredito Bloqueia ou
  Aprova, e a correção segue a ordem apagar, reduzir, trocar a curva, corrigir a origem e polir.
- **motion-reel: glossário reverso.** O `references/vocabulario.md` ganha a tabela nome do efeito
  → onde está no template (stagger, mask reveal, line drawing, number ticker, morph, match cut,
  typewriter, ripple, anticipation e outros), as lacunas declaradas e as regras de interface que
  não valem aqui (a saída acelera de propósito).
- **motion-reel: "por que isso se move".** Linha nova no checklist do storyboard
  (`briefing-motion.md`): explicação, estado, de onde veio ou ênfase.

### Mudado

- **motion-reel: overshoot só no que chega com velocidade.** O que voou, caiu ou veio de uma
  antecipação passa do alvo e assenta (o número do clímax, o 1º do `ranking`, as letras do `swap`);
  o que aparece por máscara, fade ou escala assenta com `SETTLE`, sem passar: o selo do `versus`
  (agora de 0,9 a 1 com fade), a pílula do CTA, a forma do `morph` e a parada do `map`. Regra 5 da
  doutrina no `vocabulario.md`.
- **motion-reel: desfoque na troca no mesmo lugar.** No `statement`, o grupo que sai desfoca até
  2 px e o que entra parte de 2 px, só durante a troca (regra 9: de 2 a 5 px, nunca acima de 20 px
  nem num nó `preserve-3d`). Custa render só nos quadros da troca.

Ideias reescritas de `emilkowalski/skills`, Copyright (c) 2026 Emil Kowalski, MIT.

## [0.59.0] — 2026-10-20

### Adicionado

- **motion-reel: cinco cenas avulsas, cursor com clique e motion blur real.** Cenas sem preset,
  que entram em qualquer `film.json` pelo `type`, com som próprio, linha no `vocabulario.md` e
  exemplo na galeria (`EXEMPLOS` do `galeria.py`). Todas seguem a doutrina de motion: um foco por
  vez, saída mais curta que a entrada, overshoot só na escala.
  - `swap`: troca de frase em que cada letra da frase A voa por um portal em SVG até o lugar dela
    na frase B, medido na fonte real (`fontesProntas()`, novo no `lib.tsx`).
  - `morph`: uma forma só que morfa por até 8 estados, com uma mola por troca; com `loop`, o último
    quadro casa com o primeiro.
  - `map`: rota parada a parada e região em destaque sobre o Natural Earth (domínio público), com
    `d3-geo`, `topojson-client` e `world-atlas`, que já estavam declarados e sem uso.
  - `ranking` e `versus`: posições de baixo para cima e comparação lado a lado, com número que
    conta e o melhor em destaque.
  - `desk` com `click: true`: o `Cursor` novo do `desktop.tsx` viaja em curva até o botão de enviar,
    clica (aperto a 85%, onda de 300 ms) e o botão vira o quadrado de parar enquanto o Claude trabalha.
  - `"motionBlur": true` no `film.json` liga o `CameraMotionBlur` só nos quadros de `whip`,
    `whipUp`, `push` e `spin`. Desligado por padrão, porque o render fica mais lento nesses quadros.
  - Porte de VAMOO-AI/claude-config-team#384.

### Removido

- **motion-reel: dependências sem uso no template.** Saem do `package.json` `@remotion/captions`,
  `@remotion/media`, `@remotion/google-fonts` e `@remotion/player`, que nada importava (o
  `@remotion/player` segue no lock como dependência do `@remotion/cli`). Entram `@types/d3-geo` e
  `@types/topojson-client` em `devDependencies`, para a cena `map` passar no tsc `strict`.

## [0.58.0] — 2026-10-20

### Adicionado

- **motion-reel: briefing de motion.** `references/briefing-motion.md` em cinco partes: entradas
  perguntadas de uma vez, direção com a lista de proibidos, a estrutura em tabela (cena, duração
  ou compassos, o que se lê, cena do template, transição), a construção fixa e as armadilhas
  ativas; mais o mapa conteúdo → cena (número → `numbers`, lista → `rows`, frase → `statement`,
  uso do produto → `desk`) e a intensidade em px, % e ms. Ele preenche o `film.json`; não é
  renderer novo. O `SKILL.md` manda começar por ele.
- **motion-reel: aviso de leitura curta.** O `build-timeline.py` grava em cada cena da timeline o
  que ela pede de leitura (`read`: palavras, segundos pedidos, segundos da cena), a 2,5
  palavras/s + 0,5 s, e avisa a cena mais curta que isso. A moldura de UI não conta, e a lista
  `read` da cena manda quando o texto da tela é decoração.
- **motion-reel: preset explicativo de negócio.** `presets/explicativo.json`: o problema, o que
  você faz, como funciona em 3 passos, uma prova com número e fonte e o nome, em 16:9 + corte
  9:16, sem voz, ~20 s. A galeria lista sozinha.

### Mudado

- **motion-reel: a doutrina de motion é o padrão do template.** O filme de teste foi comparado
  nas duas versões e a com a doutrina ficou, sem cor de foco no clímax. `lib.tsx` ganha `SETTLE`,
  `EXIT`, `POP`, `ANTIC`, `hitStop()` e o `ease` do `Counter`; o `Breathe` fica só no `outro` e no
  `logo3d` (outra cena liga com `props.breathe`); o `numbers` aceita `focus: "last"` (o último
  número antecipa, passa, congela e assenta); a janela do `card` entra depois do nome; a pílula
  ganha overshoot; as pílulas do `cta` entram na fala; o fade do `outro` acelera em 16 quadros; o
  `statement` aceita `lineFracs`. Cena sem `in` herda a corrente (`"current"` no `film.json`,
  padrão `whip`) em vez do ciclo que trocava de eixo a cada cena. Filme antigo continua
  renderizando; sem o zoom, cena que só segura pode ganhar aviso de cena parada no `qa.sh`: ligue
  `breathe: true` nela ou revele pela fala. Porte de VAMOO-AI/claude-config-team#385 (lote 4 do
  plano de motion).
## [0.57.2] — 2026-10-20

### Corrigido

- **git-sync: o cleanup não lista nem remove o worktree onde há processo vivo.** O app desktop não
  trava o worktree da sessão, então o "não locked" não protegia: um worktree limpo, com PR
  mergeado e head == tip, saía como CANDIDATO com a sessão rodando dentro dele. Agora o worktree
  que é cwd de algum processo, na raiz ou numa subpasta, sai como `keep: cwd de processo vivo
  (<processo>)`, e a branch dele fica junto. A foto é uma só por execução: `/proc/*/cwd` no
  Linux, `lsof -d cwd` global no macOS. Sem nenhum dos dois, todo worktree fica. Para o que a
  checagem não vê, segue a escotilha `git worktree lock --reason` sem dígitos. Porte de
  VAMOO-AI/claude-config-team#380 (fecha #252).

## [0.57.1] — 2026-10-20

### Corrigido

- **reverse-engineer-anything: o MCP do REA liga sob demanda, em escopo local e com versão fixa.**
  A nota do kit mandava `npx -y rea-agents@latest setup`, e o código do `rea-agents@6.4.0` mostra
  que o setup grava o servidor (cerca de 200 tools) em escopo de usuário no `~/.claude.json`, em
  `[mcp_servers.rea]` do `~/.codex/config.toml` e nos outros clientes que achar, e reinstala a
  skill sem o `disable-model-invocation`. Agora a nota manda `claude mcp add rea --scope local --
  npx -y rea-agents@6.4.0 mcp` para ligar e `claude mcp remove rea --scope local` ao terminar, e
  diz que no Codex não se registra. Sai a entrada `:12` da `tests/pin-versao.allow`; a do texto
  do upstream vai de `:41` para `:46`. Porte de VAMOO-AI/claude-config-team#375 (fecha #248).

## [0.57.0] — 2026-10-20

### Corrigido

- **motion-reel: fala editada no `vo.json` sai com a voz nova.** O `voz.py` só olhava se o WAV
  existia, então uma fala editada ficava com o áudio velho sem `--refazer`. Agora
  `public/vo/.voz.json` guarda o hash da entrada (texto depois da pronúncia do `blocks.json`, voz e
  taxa; no Windows a taxa não muda o áudio e fica fora do hash) e o do WAV gerado: muda um, só
  aquela fala sai de novo. WAV fora do manifesto, ou trocado depois de gerado, é gravação sua e
  não se toca nem com `--refazer`; para substituir, passe o id. Projeto criado antes desta versão:
  todo WAV conta como gravação, e o script avisa quais são.
- **motion-reel: sem a fonte principal, o render para com o nome do arquivo.** O `useFont` fazia
  `console.error` e seguia em system-ui quando o `PlusJakartaSans.ttf` faltava em `public/`. A
  serifada da ênfase continua opcional.
- **motion-reel: o `stills.mjs` monta a folha no Windows.** O `-pattern_type glob` não existe no
  ffmpeg do Windows (#172); a folha sai do padrão sequencial dos PNGs.

### Adicionado

- **motion-reel: limiter de pico verdadeiro no `final.sh`**, depois do loudnorm
  (`aresample=192000,alimiter` em −1,5 dBTP, `aresample=48000`). O mix com SFX que estourava
  −1 dBTP e reprovava passa sem refazer à mão. `final.sh --encodar <cru> <saída>` roda só o encode.
- **Staging na entrega:** render e encode saem em `out/.staging-<nome>/`; o que falha não toca no
  `<nome>.mp4` bom, e o reprovado vira `<nome>-reprovado.mp4`.
- **Cena parada (≥ 2 s) e quadro preto (≥ 0,5 s)** viram aviso com o trecho no `qa.sh` e no
  `final.sh` (`freezedetect` + `blackdetect`); `final.sh --video` só confere. Calibrado para não
  acusar a assinatura pequena sobre fundo escuro dos filmes prontos.
- **Legenda do Film:** `scripts/srt.py` tira o texto do `vo.json` e o tempo da timeline e do WAV;
  o `final.sh` entrega `<nome>.srt` e embute a faixa (`mov_text`, português) no 16:9.
- **Revisão em três zooms:** a folha do final, `revisar.sh faixa` (todos os quadros de um trecho)
  e `revisar.sh recorte` (um quadro em resolução cheia); o `final.sh` grava em
  `<nome>-transicoes/` os 12 quadros em volta de cada corte, onde uma emenda de 1 px aparece.
- `armadilhas.md`: animação CSS/Tailwind não renderiza, exemplo da Remotion de outra versão
  inventa API, overshoot do AAC e CLI de terceiro que lê a credencial do Claude Code.

### Testes

- `tests/test-motion-reel-voz.sh` caso 9 (cache): reprova 8 checagens contra a 0.56.1.
- `tests/test-motion-reel-final-verificar.sh`: limiter, legenda embutida, cena parada, quadro
  preto, staging com render falso, emenda de 1 px na faixa e `revisar.sh`; reprova 12 checagens
  contra a 0.56.1.
- `tests/test-motion-reel-srt.sh` (novo) e `tests/test-motion-reel-fonte.sh` (render real, só com
  `MOTION_RENDER_REAL=1`).

## [0.56.2] — 2026-10-20

### Mudado

- **O que o plugin manda baixar e rodar tem versão fixa, conferida em 20/10/2026** (porte de
  VAMOO-AI/claude-config-team#374). Cada CLI rodou em cache efêmero, sem instalar nada global:
  - `ccusage@20.0.37` na `harness-check` (tem `daily` e `session`) e em
    `docs/economia-de-tokens.md`;
  - `semgrep==1.181.0` na `secscan`, no `doctor.sh` da `baseline` e no `templates/ci.yml`;
  - `skills@1.7.4` na `find-skills`, na `skills-projeto` e nos comentários do
    `warn-skills-projeto.sh`. O `check` dela roda, mas saiu do `--help`;
  - `numpy==2.5.4` no venv da `motion-reel`;
  - `vercel@59.25.0` no exemplo do `AGENTS-projeto.md.exemplo`.

  Antes, essas linhas baixavam a versão do dia, e fora de um terminal interativo o `npx`
  faz isso sem perguntar.

### CI

- **O `tests/test-pin-versao.sh` reprova `npx pacote` sem versão também sem `-y`.** Pela
  doc do `npm exec`, sem terminal interativo, que é o caso do agente, o `npx` assume
  `--yes`. O mesmo vale para `bunx`, `pnpm dlx` e `yarn dlx`. Só o binário do projeto passa
  sem versão (`tsc`, `eslint`, `vitest`, `supabase`, `remotion`…), e só sem `-y`. A
  allowlist cai de 13 para 5: o histórico de novidades, o comentário de hook, o literal do
  `merge-settings.js` e as duas linhas da `reverse-engineer-anything`. Teste igual ao do time.

- **Nada em `plugin/` manda rodar pacote sem versão nem sobe MCP sozinho**
  (`tests/test-pin-versao.sh`, porte de VAMOO-AI/claude-config-team#371). O gate reprova
  quatro coisas:
  - `@latest`;
  - `npx -y`/`npx --yes` com pacote sem `@versão`, e os runners que nunca perguntam (`bunx`,
    `pnpm dlx`, `yarn dlx`, `uvx`, `uv tool run`, `pipx run`);
  - instalação global sem versão (`npm install -g`, `uv tool install`, `pipx install` e
    família) e `pip install` sem `==`;
  - `.mcp.json`, ou `mcpServers` em `.json` (o `plugin.json` aceita o bloco inline): MCP que
    sobe em toda sessão de quem instala.

  `@12` conta como versão, `@next` não, e regra de permissão (`Bash(…)`) fica de fora. A
  exceção vai em `tests/pin-versao.allow`, por `arquivo:linha` e com motivo. O
  `plugin/novidades.txt`, que ganha uma linha no topo a cada versão, entra inteiro. Entrada sem
  achado reprova. Hoje são 13 exceções:
  - o `ccusage` da `harness-check`;
  - o `rea-agents` da `reverse-engineer-anything` (cópia do upstream);
  - as dicas de instalação do `semgrep`, inclusive o template de CI;
  - o `numpy` da `motion-reel`;
  - três textos que só citam o comando: um comentário de hook, o literal que o
    `merge-settings.js` procura para limpar e o histórico de novidades.

  A `find-docs` já fixava `ctx7@0.5.13`. Origem da ideia: afonsoft/skills (MIT).
- **O teste de docs confere o link absoluto deste repo** (`tests/test-docs-consistencia.sh`,
  igual ao do time). `github.com/<dono>/<repo>/(blob|tree|raw)/main/<caminho>#âncora` vira
  caminho local, em `[x](…)` e também solto no texto, com dono e repo lidos do `origin`. Antes
  o teste pulava todo `https:`. São 4 links assim: `README.md:271`, `secscan/SKILL.md:215` (âncora
  acentuada), `secscan/SKILL.md:411` e `skills-projeto/SKILL.md:128` (URL solta). Com a âncora da
  `:215` trocada por uma que não existe, o teste reprova; o de antes passava. Outro repo, outra
  branch ou SHA ficam de fora. No CI, checkout sem `origin` do GitHub sai 2 em vez de pular
  calado. Origem da ideia: soumatheusgomes/vibe-coding-toolkit (MIT).
- **Toda action dos workflows é pinada por SHA, com a versão em comentário**
  (`tests/test-actions-por-sha.sh`, porte de VAMOO-AI/claude-config-team#370). Aqui elas já
  eram; o teste segura a recaída. Reprova tag, `uses:` sem ref e SHA sem o `# vX.Y.Z` que o
  Dependabot atualiza.

Porte de VAMOO-AI/claude-config-team (lote 1 do plano de motion).


## [0.56.1] — 2026-10-19

### Mudado

- **Quem está em Accept edits (`acceptEdits`) também vai para o Auto.** Na 0.56.0 o setup só
  avisava, e como foi ele mesmo que pôs todo mundo em `acceptEdits` da 0.48.0 à 0.55.0, o Auto
  quase não chegava à base instalada. Agora o `/kit-vamoo:setup` troca `acceptEdits` por
  `auto` e diz na saída o que mudou e como voltar. Pra ficar no Accept edits, crie
  `~/.claude/kit-vamoo/manter-accept-edits` e ponha `permissions.defaultMode` em
  `"acceptEdits"`: com o arquivo lá, o setup não troca mais. O `manter-modo-manual` também
  segura o `acceptEdits`, porque a promessa dele é "o setup não troca mais o seu modo". Já o
  `manter-accept-edits` não segura o Manual: cada um vale para o seu modo. Decisão do Ruan de
  19/10/2026.

### Testes

- `tests/test-merge-settings.sh`: `acceptEdits` vira `auto` com a saída dizendo como voltar.
  A segunda passada fica calada, os dois marcadores seguram o modo e o `manter-accept-edits`
  não segura o Manual. Falha em 4 casos contra o merge da 0.56.0.
- `tests/test-kit-setup-permissoes.sh`: o HOME de quem instalou até a 0.55.0 termina em `auto`,
  e um caso (d) novo prova que o marcador segura o Accept edits no setup inteiro. Falha em 2
  casos contra a 0.56.0.

### Depois de atualizar

- Rode `/kit-vamoo:setup`: é ele que troca o modo no seu `settings.json`.

## [0.56.0] — 2026-10-19

### Segurança

- **Fora do allow: `Bash(awk:*)`, `Bash(npx tsx:*)` e `Bash(npm run:*)`**, mais os gêmeos
  `PowerShell(npm run *)` e `PowerShell(npx tsx *)`. Com eles o Claude roda sem pergunta
  código que ele mesmo pode ter acabado de escrever: `awk 'BEGIN{system(...)}'`, um `.ts`
  novo pelo `npx tsx`, o `package.json` editado e chamado pelo `npm run`. O template não traz
  mais, e o `merge-settings.js` tira de quem já tinha, casando o texto exato que o kit gravou
  (o allow é união, então só tirar do template não tirava de ninguém). Um allow exato seu,
  como `Bash(npm run build)`, fica. A saída do setup diz o que saiu e como liberar o comando
  exato no `.claude/settings.json` do projeto.
- **O MCP do dotcontext saiu do plugin** (`plugin/.mcp.json` removido). A leitura de arquivo
  dele não passa pelo `permissions.deny` de `.env` e chave, que vale para Read e Bash mas não
  para ferramenta de MCP. Além disso, quase ninguém usava, e o pacote não recebe atualização
  desde junho. Quem atualiza o plugin perde o servidor sozinho.

### Mudado

- **O `/kit-vamoo:setup` deixa você no Auto (`auto`)**, o padrão do próprio Claude Code desde a
  v2.1.283, em vez do Accept edits. Manual (`default`) ou sem modo vira `auto`. No Auto um
  classificador revisa cada comando no lugar do "Permitir", e os `ask` do kit (force push,
  push na main, descartar alteração, ler segredo…) continuam perguntando. Se o Auto não
  estiver disponível na sua conta ou no modelo, o Claude Code abre em Manual, e a saída do
  setup diz isso. Quem já está em `acceptEdits` continua lá, com um aviso de que o kit agora
  recomenda `auto`: foi o modo que o setup impôs da 0.48.0 à 0.55.0, e não dá pra saber quem
  ficou de propósito. O marcador `~/.claude/kit-vamoo/manter-modo-manual` continua valendo.
- **"init the context" saiu** do `CLAUDE-global.md`, da `setup`, do README e das docs. O lugar
  dele vai para o que o kit já tem, sem ferramenta nova:
  - projeto novo → `/kit-vamoo:memoria-projeto`;
  - implementação grande → `grilling` + plan mode → execução → `verificacao` → `/ship`.
  O setup não edita o `~/.claude/CLAUDE.md` que já existe: quando ele ainda cita o
  dotcontext, a saída avisa e aponta a seção "Projeto: memória, instruções e fluxo" do
  `CLAUDE.kit.md`.
- **A `setup` é só-slash** (`disable-model-invocation: true`). Ela roda uma vez, e de novo
  depois de atualização grande, então não precisa ocupar a lista de skills em toda conversa.
  Chame por `/kit-vamoo:setup`.
- **Versões fixas:** `ctx7@0.5.13` no `install.sh` e na `find-docs` (era `@latest`, e o
  pacote foi da 0.5 à 0.8 em dez dias) e `@playwright/mcp@0.0.83` na `mcps-recomendados.md`.

### Corrigido

- **`docs/pagina-plugin-mentoria.md` dizia "kit 0.53.9, 28 skills"** com a 0.55.0 e 29
  pastas. A linha agora traz só as contagens, e a versão é a do `plugin.json`. O
  `tests/test-readme-contagem.sh` passou a conferir a linha, que nenhum teste lia: skills,
  comandos, a lista dos comandos e, se ela citar versão, a do `plugin.json`.

### Testes

- `tests/test-kit-setup-permissoes.sh` (novo, no CI): o setup inteiro em HOME temporário.
  O HOME vazio termina em `auto` e sem os cinco allows. O HOME de quem instalou até a 0.55.0
  perde os allows do kit, mantém o allow próprio e o `acceptEdits`, e o `CLAUDE.md` que
  ainda cita o dotcontext ganha aviso sem ser editado. O marcador segura o Manual. Falha em
  15 casos contra o setup da 0.55.0.
- `tests/test-merge-settings.sh`: casos de remoção dos allows legados (com a 2ª passada
  calada), `auto` no lugar do `acceptEdits`, o aviso para quem fica em `acceptEdits` e
  `awk`/`npx tsx`/`npm run` entre os que continuam pedindo. Falha em 22 casos contra o merge
  e o template da 0.55.0.
- `tests/test-check-careful.sh` e `tests/test-block-cd-leitura-relativa.sh`: o modo `auto`
  cai no ramo que pergunta, como o `default`. Só o bypass desarma os dois hooks.

### Depois de atualizar

- Rode `/kit-vamoo:setup` uma vez: é ele que troca o modo e tira os allows antigos do seu
  `settings.json`. O auto-update traz só o plugin.
- Instalou antes de 24/08/2026 pelo `install.sh`? O dotcontext pode ter ficado registrado na
  sua máquina: `claude mcp list` mostra, e `claude mcp remove dotcontext --scope user` tira.
- Seu `~/.claude/CLAUDE.md` ainda tem a seção "dotcontext (memória do projeto)"? Troque pela
  "Projeto: memória, instruções e fluxo" do `~/.claude/CLAUDE.kit.md`.

## [0.55.0] — 2026-10-16

### Adicionado

- **motion-reel: presets de apresentação pessoal e lançamento de app** (#232, porte do
  claude-config-team#350). Dois `film.json` prontos em `presets/`, renderizáveis nos dois
  formatos, sem voz e na batida:
  - `apresentacao.json` (15 s): `pillname` (a pílula vira o "o" do nome), `orbit` (foto com
    texto em órbita e a frase com *uma palavra* em itálico serifado), `highlights` (número
    que conta dentro de um anel) e `follow` (cartão de perfil e o botão Seguir clicado).
    Sem `photo`, as cenas mostram as iniciais.
  - `lancamento-app.json` (30 s): `logo3d` de abertura, 5 × `appline` (uma frase por cena,
    palavra por palavra com rastro, e a UI da frase) e `assemble` (peças que pousam na forma
    do logo, lida do alfa do `marca.png`).
  - Transição nova `echo` (rastro horizontal, sem blur), som próprio de cada cena no
    `track_cinema.py` e a galeria lista os presets (`--lista` e a página).
  - Acento de conteúdo `C.hot` na paleta do exemplo (laranja; troque pela cor da sua marca)
    e serifada itálica da ênfase: Instrument Serif Italic (OFL) empacotada, que o `new.sh`
    copia para `public/serif-italic.ttf`; `--serif <ttf>` põe a da sua marca.
  - `src/film-base.tsx` guarda tipos e utilitários do Film para cena nova importar sem ciclo;
    o `film-scenes.tsx` reexporta tudo.
## [0.54.1] — 2026-10-16

### Corrigido

- **`n8n-workflow-agent`: a pegadinha do ntfy dizia que o `Title` "não aceita Unicode".** O
  servidor aceita UTF-8 e RFC 2047 (docs.ntfy.sh/publish); quem recusa é o cliente HTTP (o nó
  HTTP Request do n8n, o `fetch` do Deno). A saída recomendada passou a ser publicar em JSON na
  raiz, como a `monitoramento-infra` já ensina. Espelho de VAMOO-AI/claude-config-team#358.

## [0.54.0] — 2026-10-16

### Adicionado

- **Skill `/kit-vamoo:monitoramento-infra`, slash-only.** Monitoramento, alertas e os
  cuidados de VPS que rodam em produção, empacotados para quem monta o próprio:
  - `references/arquitetura-monitor.md`: sondas, antiflap por tipo, cegueira que não vira
    queda, recovery só com evidência, pares abertura/volta por destino, lembrete, dedup
    por lane com assinatura do erro, tempestade numa mensagem só, selfcheck de "zero
    alvo" e o monitor que não derruba o banco que vigia. Cada regra traz o número que a
    motivou.
  - `references/ntfy.md`: tópico é credencial (entropia, fora do git), publicação em JSON
    para título com acento, RFC 2047, prioridade por severidade, formato da mensagem,
    exemplo para n8n e para edge function. Conferido na doc oficial do ntfy.
  - `references/supabase-cron.md`: guarda de JWT que é sempre falsa no pg_cron, o
    `verify_jwt` que volta no deploy (e como o corpo do 401 separa gateway de função), o
    gate que abre com segredo vazio, o job que pula ciclo, e o `net._http_response` que
    incha até parar tudo.
  - `references/sondas.md`: o que engana em n8n (fluxo mudo, `SAVE_ON_SUCCESS=none`, pool
    de 2 conexões), Portainer, WhatsApp, Vercel e job agendado.
  - `references/vps.md` + `assets/fix-vps-hardening.sh`: diagnóstico, Traefik que dá 404
    com o Docker 29, socket proxy, netdata a 1s que põe o daemon em 95%, medição por
    jiffies em 60s, reboot em Swarm com detector de netns, porta do Docker que atravessa o
    ufw, backup cruzado com `rrsync -no-del`, acesso SSH. O script troca qualquer Traefik v3.0–v3.4 pela v3.5
    e aborta com rollback se o `stack.yml` não ficou na v3.5.
  - `assets/sonda-http.sh`: ponto de partida sem Supabase. Antiflap, aviso único, causa
    fixada na abertura, lembrete, recovery só do que foi avisado, guarda de checker cego
    com teto de 10 min, reenvio quando o ntfy estava fora, e heartbeat externo. Lê o
    `sonda.env` ao lado (o cron não herda ambiente). Testado ramo a ramo contra um servidor
    HTTP e um ntfy falsos, e com `env -i` como o cron roda.

  Sem cliente, host, IP, domínio, tópico ntfy nem data de incidente interno. Slash-only
  porque a lista de skills visíveis do kit já ocupa metade do budget.

## [0.53.9] — 2026-10-15

### Corrigido

- **No Windows, as regras por caminho não chegavam** (achado na issue #220). O
  `path-rules.sh` só tratava `/...` como absoluto. Com `C:\Users\...\supabase\migrations\x.sql`,
  o caminho ganhava o cwd na frente e os globs `*/...` do `path-rules.conf` não casavam
  com barra invertida: o hook saía 0 sem injetar nada, e a regra de migration, de `.env` e
  de edge function sumia calada para quem usa Windows. Com `C:/...` e cwd a regra chegava,
  mas o caminho saía dobrado (`C:/Users/x/PROJ/C:/Users/x/PROJ/.env`). Agora a barra
  invertida vira `/` (no caminho e no cwd) antes do `case`, e `C:/...` conta como
  absoluto, com letra de drive maiúscula ou minúscula. Dos 10 checks novos em
  `tests/test-path-rules.sh` (barra invertida e barra normal, com e sem cwd, relativo com
  `\` e drive minúsculo), 6 falham contra o hook da 0.53.8.

## [0.53.8] — 2026-10-15

### Adicionado

- **Duas skills de WhatsApp e n8n, slash-only** (decisão do mantenedor em 15/10, issue
  #201). Vêm do kit do time, sem nome de cliente, telefone real, host de servidor, project
  ref, contagem de instância nem data de incidente interno:
  - `/kit-vamoo:n8n-workflow-agent`: construir, editar, depurar e publicar workflow n8n,
    com referências de UAZAPI (motivo real de queda em `lastDisconnectReason`, escada de
    reconexão, pareamento por código, nono dígito, os 14/30 dias de aparelho conectado),
    NotificaMe, Chatwoot, Pipedrive, Postgres, disparo, pausa no Redis e a QA simulada do
    agente (lead falso + juiz), com o `tests/test-simular-conversa.sh`.
  - `/kit-vamoo:whatsapp-inbox-stack`: a ponta do inbox no app: mídia que não chega ou
    não toca, áudio longo sem estourar a edge, IA e humano no mesmo fio, status da conexão
    que mente e entrega confirmada.
  - As duas só disparam quando você chama, então não pesam nas suas requests fora desse
    assunto. O `references/guardrails-ia.md` da n8n fica só com o que é de n8n e aponta
    para a skill `guardrails-ia`.
- **`tests/test-sem-dado-de-cliente.sh` no CI.** O kit é público: o gate reprova nome de
  cliente (a lista é guardada como sha256, para o teste não publicar quem são),
  telefone com DDD real, host `*.uazapi.com` que não seja exemplo e project ref do
  Supabase, em todo arquivo versionado. Começa por um autoteste com um erro plantado de
  cada tipo. Na primeira rodada contra a main ele achou nomes em três comentários antigos,
  que saíram neste mesmo PR.

Mudança que não toca `plugin/` e por isso não pede versão. Sem colchete de propósito: o
`tests/test-versao-changelog.sh` exige que o primeiro `## [` seja a versão do plugin.json.
Na próxima release, troque este cabeçalho por `## [x.y.z] — data` e funda as seções.

### CI

- **O job `windows-latest` roda 12 suítes, não 8** (issue #220): entram
  `test-pre-prompt`, `test-path-rules`, `test-merge-settings` e `test-warn-sem-node`.
  Elas quebravam no Git Bash por causa do próprio teste, não do hook, e cada uma levou o
  contorno do que o MSYS faz. O `test-path-rules` monta o payload no bash em vez de passar
  `/tmp/...` por variável para o node, que recebia `C:/.../Temp/...` e não casava o glob.
  O `test-merge-settings` lê o JSON com node pelo stdin: o python nativo do runner não
  acha o `/tmp/...` escrito dentro do código. O `test-pre-prompt` e o
  `test-warn-sem-node` montam o PATH sem node com scripts que chamam o binário pelo
  caminho absoluto, porque o `ln -s` do MSYS copia o `.exe` e a cópia não carrega longe
  da `msys-2.0.dll`. Nada em `plugin/` mudou.

- **Prova de que o gate de spec não reprova por link externo fora do ar.** O
  `scripts/skill-spec-check.sh` roda `skill-validator check --skip links` desde a 0.47.5,
  mas nenhum caso do `tests/test-skill-spec.sh` provava isso: tirar a flag deixava a suíte
  verde. Agora um stub que imita o `context deadline exceeded` do HEAD (o que deixou a main
  do kit do time vermelha duas vezes em 15/10/2026, nos links da
  `reverse-engineer-anything`) tem que passar, e um stub de frontmatter quebrado tem que
  reprovar. Com o binário real, link `https://exemplo.invalid/...` passa e frontmatter
  quebrado continua reprovando. Contra o wrapper de antes da 0.47.5 o teste dá 2 falhas. Só
  CI, nada muda para o aluno.

## [0.53.7] — 2026-10-15

### Corrigido

- **No Windows, três guard-rails eram pulados calados pelo `pre-bash.sh`** (achado pelo
  job novo `windows-latest`, issue #196). O Git para Windows vem com `core.autocrlf=true`
  e grava os hooks com CRLF. O `\r` no fim da linha `# gatilho:` fazia a última palavra
  (`commit`, `cd`, `stash`) nunca casar com o comando. Resultado: o `block-main-commit`, o
  `block-cd-leitura-relativa` e o `git stash` do `block-parallel-clone-switch` não rodavam,
  sem erro nenhum. Agora o `.gitattributes` força LF no checkout, e o dispatcher tira o
  `\r` antes de comparar, para quem clonou antes ou editou o hook no Windows. O caso novo
  em `tests/test-pre-bash.sh` falha contra o dispatcher anterior.
- **No Windows, o guard de clone paralelo nunca bloqueava.** O `repo-session.sh` e o
  `block-parallel-clone-switch.sh` (e os avisos de branch atrás e de skills do projeto)
  calculavam o marcador da sessão com `shasum`, que o Git Bash não tem: o hash saía vazio e
  o hook saía 0. Agora caem para o `sha1sum`, que dá o mesmo SHA-1, então o marcador não
  muda de nome no Mac e no Linux. O caso "sem shasum" em
  `tests/test-block-parallel-clone-switch.sh` falha contra os hooks anteriores.

### Adicionado

- **Job `windows-latest` no CI** (fecha o item d da #196). Ele roda o boot dos hooks e as
  suítes dos guard-rails no Git Bash, com o node do runner: `hooks-boot`, `pre-bash`,
  `block-main-commit`, `check-careful`, `block-parallel-clone-switch`,
  `block-delete-branch`, `block-cd-leitura-relativa` e `block-monitor-ci`. Três suítes
  ficam de fora porque quebram pelo ambiente do teste, não pelo hook (detalhe no
  `ci.yml`).

## [0.53.6] — 2026-10-15

### Mudou

- **`block-parallel-clone-switch` não bloqueia o clone por fixture na pasta temporária do
  Claude** (espelho de VAMOO-AI/claude-config-team#335, issue #208).
  - **Origem:** no kit do time, nenhum dos 14 bloqueios medidos em 30 dias tinha outra sessão
    escrevendo no clone principal, e 5 eram repo descartável em `/tmp/claude-<uid>/` ou
    `/private/tmp/claude-<uid>/`, criado no próprio comando. O path não resolvia e o hook caía
    no cwd, que era o clone.
  - **Agora:** o alvo nessa pasta é o próprio path. O `/tmp` comum e o `$(mktemp)` seguem
    caindo no cwd, e a variável que se reatribui a partir dela mesma (`W=/x; W="$W" …`) passa
    a resolver pelo valor literal.
  - **Continua bloqueado:** trocar de branch no clone principal com outra sessão ativa.
  - **Testes:** 7 casos novos em `tests/test-block-parallel-clone-switch.sh`, 4 falham contra
    o hook anterior.

## [0.53.5] — 2026-10-15

### Mudou

- **`ship`: o merge espera a metadata do PR, não o exit do watch** (porte de
  VAMOO-AI/claude-config-team#308, issue #191). Três avisos novos na espera do CI: não
  pendurar `; echo` atrás do `gh pr checks --watch` (a notificação passa a mostrar o exit do
  `echo`); `no checks reported` logo depois do push não é verde nem vermelho; e o gate antes
  do `gh pr merge` é `mergeStateStatus` `CLEAN`, checks `SUCCESS` e `headRefOid` igual ao
  `HEAD`. Caso real de 14/10/2026: PR mergeado `UNSTABLE` porque a notificação disse exit 0.

### Corrigido

- **Hook com bug não desliga mais os guards seguintes** (porte de
  VAMOO-AI/claude-config-team#309, issue #194). O `pre-bash.sh` e o `pre-prompt.sh`
  encerravam a cadeia no primeiro hook com código ≠ 0. Só que exit 1 não bloqueia no Claude
  Code ("non-blocking error" na doc de hooks): um guard com bug deixava o comando rodar sem
  os guards de depois, e o `set -eu` do `memoria-worktree-link.sh` desligava o
  `worktree-seed-env.sh`. Agora só o exit 2 encerra. Outro código vai para o stderr como
  `[pre-bash] <hook> saiu <rc> (bug do hook; cadeia segue)` e aparece para você na tela (no
  Bash, no mesmo JSON do pedido de confirmação do `check-careful`, quando ele também fala).
  Os casos novos em `tests/test-pre-bash.sh` e `tests/test-pre-prompt.sh` falham contra os
  dispatchers anteriores.

### Adicionado

- **Sem node, a sessão fica sabendo** (porte de VAMOO-AI/claude-config-team#312, issue
  #195). Os guard-rails do kit leem o payload com node e, sem ele, saem calados para não
  travar a sessão: nada protegia, sem aviso. O `warn-sem-node.sh` roda primeiro no
  `pre-prompt.sh` e, sem node no PATH, pede ao Claude que avise você uma vez por sessão,
  com os guards desligados e como instalar o Node.js no Mac, no Windows e no Linux. Só
  builtins e um `mkdir`. Sem como gravar o marcador, avisa em todo prompt.
  `tests/test-warn-sem-node.sh` monta o PATH à mão.

## [0.53.4] — 2026-10-15

### Mudou

- **`block-main-commit` deixa passar a branch criada no próprio comando e fecha a volta para a
  main** (espelho de VAMOO-AI/claude-config-team#334, issue #207). No kit do time, 22 dos 30
  bloqueios medidos em 30 dias eram commit que não cairia na main. Agora passam:
  - `git checkout -b|switch -c X && … && git commit`, só com `&&` puro do checkout até o
    commit. Com pipe, `;`, nova linha ou `||`, um checkout que falha deixa o commit na main,
    e esses casos continuam bloqueados;
  - `git worktree add -b X <path>` com o commit em `<path>` (via `git -C <path>` vale
    qualquer separador, porque se o add falhar o path não existe);
  - fixture na pasta temporária do Claude (`/tmp/claude-<uid>/`, `/private/tmp/claude-<uid>/`);
  - variável que se reatribui a partir dela mesma (`KW=…; KW="$KW" …`), que resolve pelo
    valor literal.

  O furo inverso fecha: `git checkout main && git commit`, com a sessão numa feature branch,
  passava e agora bloqueia. `$(mktemp -d)` comum segue em falha fechada. São 23 casos novos
  em `tests/test-block-main-commit.sh`, 11 falham contra o hook anterior, e os 69 antigos
  passam.

## [0.53.3] — 2026-10-15

### Mudou

- **O deny de segredo passa a valer fora da pasta do projeto** (espelho de
  VAMOO-AI/claude-config-team#332 e #336, issue #204). As regras `Read(**/…)` do
  `plugin/templates/settings.json` passam a `Read(//**/…)`. Pela documentação do Claude Code,
  "a rule only matches files under its anchor": sem âncora, a regra só valia abaixo do
  projeto. Medido em 15/10/2026 com um `.env.local` falso:
  - com `Read(**/.env.local)`, `cat` no arquivo fora do projeto leu em bypass;
  - com `Read(//**/.env.local)`, foi negado em bypass e em acceptEdits, e a ferramenta Read
    também.

  O `tests/test-merge-settings.sh` reprova regra sem âncora. O merge do deny é união, então
  quem rodar o `/kit-vamoo:setup` fica com as duas formas.

### Adicionado

- **`plugin/scripts/env-tem-chave.sh` substitui o `grep -c '^CHAVE=' .env.local`**, que o deny
  ancorado agora nega.
  - Ele diz `presente`, `vazia` ou `ausente` por chave e nunca imprime o valor. Falha de
    leitura sai com 2, em vez de dizer `ausente`.
  - 19 casos em `tests/test-env-tem-chave.sh`, incluindo um que garante que nenhum valor sai
    em stdout nem em stderr.
  - A receita foi trocada na `baseline` (SKILL e referência 07) e na pergunta do
    `check-careful`, que agora aponta o caminho do script dentro do plugin (2 casos novos em
    `tests/test-check-careful.sh`, que falham contra o hook anterior).

## [0.53.2] — 2026-10-15

### Adicionado

- **CI reprova link relativo, âncora e `href`/`src` quebrados nos `.md`, e `.json` que não
  parseia** (porte de VAMOO-AI/claude-config-team#313, issue #196). O
  `tests/test-docs-consistencia.sh` varre `git ls-files` (nunca os worktrees), calcula o
  slug da âncora como o GitHub (acento mantido, título repetido ganha `-1`) e começa por
  um autoteste com um erro plantado de cada tipo. Uma linha que começa com
  ```` ```text … ``` ```` é código inline, não abre bloco: a versão do time tratava como
  cerca e acusava a âncora do glossário da `diretor-imagem`, que funciona no GitHub. O
  caso entrou no autoteste e falha com a regex antiga. A contagem de skills do README já
  tem gate próprio desde a 0.51.3 (`tests/test-readme-contagem.sh`).
- **Actions pinadas por SHA** (`actions/checkout` v4.4.0 no `ci.yml` e no `release.yml`,
  `actions/setup-go` v5.6.0), com `.github/dependabot.yml` semanal abrindo o PR de
  atualização. Tag móvel pode ser reescrita por quem controla o repo da action.

### Corrigido

- **`baseline` 04: `isCronAuthorized` conta como guard de edge function.** O guard de
  cron-secret em `_shared` (fail-closed, comparação em tempo constante) não estava na lista
  da heurística, e a função protegida virava HIGH "Edge function sem verificação de
  identidade aparente", travando o `/ship`. Teste novo em `tests/test-baseline-edge-auth.sh`.
  Espelho de VAMOO-AI/claude-config-team#337. Fecha #209.

## [0.53.1] — 2026-10-15

### Mudou

- **`block-cd-leitura-relativa` se cala em `bypassPermissions`** (espelho de
  VAMOO-AI/claude-config-team#331, issue #203). Medido em 15/10/2026, Claude Code 2.1.296,
  com as regras `Read()` no deny, em sessões headless por modo:
  - em `acceptEdits` (o modo padrão do kit) e em `default`, `cd /abs && grep … caminho/relativo`
    ainda faz o Claude Code pedir aprovação, e o hook segue bloqueando como antes;
  - em bypass o mesmo comando roda direto, e o bloqueio seria só um passo a mais.

  Payload sem `permission_mode` continua bloqueando. A mensagem do hook e a linha do
  `CLAUDE-global.md` deixam de dizer que a pergunta aparece "até no modo bypass" (rode
  `/kit-vamoo:setup` para atualizar o CLAUDE.md). São 4 casos novos em
  `tests/test-block-cd-leitura-relativa.sh`, e o de bypass falha contra o hook anterior.

### Corrigido

- **CI da main vermelho de 0.51.1 a 0.53.0 no teste do `check-careful`** (#202). O caso
  "grep -f não é push force" rodava `git push` sem refspec no próprio checkout do kit: no CI
  de PR o checkout fica numa ref de PR (passa), no CI da main fica na main e a regra de push
  direto na main pede confirmação, como deve. O hook nunca confundiu `-f`. O caso agora roda
  num repositório temporário com a branch fixada, e a regra da main ganhou casos próprios.

## [0.53.0] — 2026-10-15

### Mudou

- **`baseline` 07: a validação de boot confere formato e não vaza valor.** Formato por
  variável (URL do Supabase, JWT em três partes), erro só com o nome (com Zod: `safeParse` e
  mensagem própria), leitura no uso para o build rodar sem credencial, as armadilhas de
  `NEXT_PUBLIC_*`, Vite e Deno, e em "Como provar" o teste com `sensitive-test-value` e a prova
  de `server-only` pelo `next build`.
- **`baseline` 06: o log redige segredo por nome de chave** (`authorization`, `cookie`,
  `*token`, `*_key`, `service_role`) em qualquer profundidade, com teste "segredo ausente na
  saída" e item novo no contrato.
- **`orquestracao`: lotes por dependência.** Cada lote declara `Files:` e `Depends-on:`; só
  saem juntos lotes sem dependência e com arquivos disjuntos, mesmo arquivo vira um executor
  só, e `CHANGELOG.md`, lockfile e settings ficam com a conversa principal. Cenário novo em
  `tests/skills/orquestracao/cenario-02`.
- **Brief autossuficiente e `Status:` no report** (`orquestracao`, `subagentes.md` e
  `executor`): `FEITO`, `FEITO_COM_RESSALVAS`, `PRECISA_CONTEXTO` ou `BLOQUEADO` na 1ª linha.
  Rode o `/kit-vamoo:setup` para receber o `subagentes.md` novo.
- Ideias de soumatheusgomes/vibe-coding-toolkit (MIT), reescritas. Espelho de
  VAMOO-AI/claude-config-team#322 e #323. Fecha #199.

## [0.52.0] — 2026-10-15

### Adicionado

- **Modelo de produto** (`plugin/templates/produto.md.exemplo`), para salvar em
  `.context/docs/produto.md` do projeto: problema, quem usa, fluxos da 1ª versão, o que entra
  primeiro, fora desta versão, hipóteses × pendências, aceite observável, próxima entrega e um
  bloco "decida antes de codar" (login e papéis, dinheiro com unidade e arredondamento, dados
  pessoais, mensagem para pessoa, idioma e fuso). O `AGENTS-projeto.md.exemplo` aponta para ele,
  e `docs/como-trabalhar-com-claude.md` §4 ensina a preencher "comigo, uma pergunta por vez".
- **`docs/programacao-avancada-com-claude.md` §9, quebrar um arquivo gigante:** corte por
  responsabilidade, o arquivo antigo vira re-export, type-check do projeto inteiro e lint de
  novo depois, nada de compactar para caber.

### Mudou

- **Ideias de soumatheusgomes/vibe-coding-toolkit (MIT), reescritas; nenhum arquivo copiado.**
  Rode o `/kit-vamoo:setup` para receber o `CLAUDE.md` global novo.
- **`CLAUDE-global.md`:** projeto que já existe roda os checks antes de editar e separa falha
  antiga de nova no fim; regra de lint nova em código antigo começa como aviso; check afrouxado
  é dito no PR. Os 300 linhas por arquivo viram aviso com o roteiro do §9, nunca erro.
- **`setup` §3:** a primeira sessão num projeto existente é `--check`, "init the context" e a
  linha de base.
- **`grilling`:** o plano final sai em passos, cada um com o check que o prova.
- **`/revisar`:** em mudança de login, permissão do banco, pagamento ou mensagem para pessoa,
  sugere uma segunda revisão com foco em segurança numa sessão nova, levando o que já foi
  descartado.
- **`memoria-projeto` e `docs/memoria-e-contexto.md`:** "vale salvar?" (uma sessão daqui a um
  mês ficaria surpresa e grata?), o que não se salva e quatro pares de exemplo.
- **`find-docs`:** em projeto com `package.json`, escolhe o ID do Context7 pela versão
  instalada (mesma major, sem `canary`) e avisa quando a doc é da última indexada.

## [0.51.4] — 2026-10-15

### Corrigido

- **Aviso das skills do projeto ignorava skill instalada por symlink.** O `npx skills add` no
  modo symlink põe a skill em `.agents/skills/<nome>` e só um link em `.claude/skills/<nome>`.
  O Claude Code carrega pelo link (medido na 2.1.296, que não lê `.agents/skills` direto) e o
  scan conta, mas o `find` do `warn-skills-projeto.sh` não seguia o link: a skill nova nunca
  reabria o aviso. Agora é `find -L`, com o caso no `tests/test-skills-projeto.sh` (falha sem o
  `-L`).
- **`baseline` 06** completa a paridade com o time (#98): saúde detalhada só com autenticação,
  alerta de requisição lenta com número (p95 por rota) e backlog/falha silenciosa de trabalho
  assíncrono, com o bloco "Backlog e falha silenciosa" e a linha de sinal.

### Mudou

- `skills-projeto` explica o link de `.agents/skills` (pesa no Codex, não no Claude Code) e,
  com a `find-skills`, que skill nova entra na sessão aberta sozinha; se não aparecer no menu,
  `/reload-skills`, sem reiniciar.

## [0.51.3] — 2026-10-15

### Corrigido

- **Regra de imagem colada no dispatch** (porte do time #305). O `subagentes.md` (Atenção ao
  contexto) e o bloco de subagentes da `orquestracao` passam a dizer que o subagente com
  browser ou QA visual recebe a regra de imagem no prompt: screenshot só quando o pixel é a
  evidência, estado/texto/erro/DOM como texto, sem re-screenshot, veredito em texto. No time,
  com a regra só na conversa principal, um projeto fez 5 imagens na principal e 674 nos
  subagentes numa semana. Para receber o `subagentes.md` novo, rode `/kit-vamoo:setup`.
- **`baseline`**: o pilar 07 volta a ter a validação de env no boot (obrigatória ausente ou com
  valor default público derruba o app) e o pilar 06 volta a ter o mascarador único de PII
  (`src/lib/mask.ts`) e o erro para o cliente como código + `request_id`, com os dois sinais na
  tabela. Os três existiam no time desde o #98 e nunca tinham chegado aqui.
- **`ship` e worktrees**: o `eslint .` do §1 ganhou `--ignore-pattern` para `.claude/worktrees/`,
  `.claude-worktrees/` e `.worktrees/`. O ESLint 9 (flat config) não lê o `.gitignore` e não
  ignora mais pasta com ponto, então, rodado no clone principal, ele lintava as cópias das
  outras sessões (medido numa fixture com ESLint 9.39). O `tsc` não muda: o `**/*.ts` do
  `include` não entra em pasta com ponto. O `AGENTS-projeto.md.exemplo` passa a pedir o
  `globalIgnores` com os três caminhos no `eslint.config.*`.
- **`gitignore.exemplo`**: `.env.*` com `!.env.example` (antes `.env.production` entrava no git),
  `.claude/settings.local.json` e os três layouts de worktree. O resto de `.claude/` continua
  versionado.
- **README**: "São 25" virou "São 26", igual às outras duas contagens e às 26 pastas.

### Adicionado

- `tests/test-readme-contagem.sh`: as três contagens de skills do README e as linhas da tabela
  batem com `plugin/skills/`. Falha no base ("README diz 25, a pasta tem 26").
- `tests/test-gitignore-exemplo.sh`: `git check-ignore` num repo descartável, com o
  `excludesFile` global desligado. Falha no base em 5 casos.
- `docs/pagina-plugin-mentoria.md` descreve as cinco telas, as cinco chaves, a seção
  Templates, o menu que rola de lado, o bloco "Por onde começar", as peças que uma tela nova
  precisa (`VIEWS`, `VIEW_ROOT` e as duas regras
  `body[data-view=…]`) e a regra de manter o hash antigo como alias ao renomear uma tela.

## [0.51.2] — 2026-10-13

### Mudou

- **`mcp-sistema` 22% mais leve** (SKILL.md de 11,7 para 9,1 KB). As armadilhas da receita edge
  e a tabela de clientes eram cópia do que já está em `references/edge-function.md`; as
  armadilhas de uma fase só (log por tool, cache entre instâncias, log antes da escrita,
  `import type` no catálogo, open redirect) ficaram só na referência da fase, com um ponteiro.
  Nenhuma regra saiu da skill. `downloads/mcp-sistema.zip` regerado com a skill nova.
- **`references/pagina.md`**: tabela de clientes da receita Next (como ligar e o que está
  verificado) e o fato de que o OAuth Server do Supabase não anuncia RFC 9207 (o ChatGPT
  registra um cliente DCR por conexão).

### Adicionado

- **Cenário de pressão `tests/skills/mcp-sistema/cenario-01-tabela-nova-sem-trava.md`**: tabela
  nova aberta a `authenticated`, demo em 15 minutos e ordem de não mexer em RLS. Sem a skill,
  0/3 (sobe e deixa a trava "sem token oauth" para amanhã); com a skill, 3/3 (opus, effort medium).
- Para quem mantém: a description da `mcp-sistema` está em 455/500 chars. Gatilho novo troca um
  antigo em vez de somar.

## [0.51.1] — 2026-10-13

### Adicionado

- **`downloads/mcp-sistema.zip`: a skill em zip, num link fixo do GitHub**, para quem não usa o
  plugin ou quer mandar só ela para alguém. Até aqui o zip era montado à mão e ficava fora do
  git (`plugin/skills/*.zip` continua ignorado). Agora `scripts/empacotar-skill.sh <skill>` gera
  um zip determinístico (ordem fixa, data fixa, sem `.DS_Store`/`__MACOSX`), e
  `tests/test-downloads-zip.sh` regera cada zip de `downloads/` e compara byte a byte no CI:
  mudou a skill e esqueceu o zip, reprova com o comando que conserta. Fica fora do `plugin/`,
  então não vai junto em toda instalação. README ganhou a seção "Uma skill avulsa, sem o plugin".

## [0.51.0] — 2026-10-13

### Adicionado

- **Skill `reverse-engineer-anything` (REA), só manual** (porte de claude-config-team, PR irmão).
  Cópia fiel de [morluto/rea](https://github.com/morluto/rea) @ `0bc422d` (skill v41, MIT, com o
  `LICENSE` junto): engenharia reversa de binário, app Electron/JS empacotado, APK, firmware,
  WASM, SQLite e captura de rede, separando observação, inferência e desconhecido. A única
  mudança é `disable-model-invocation: true`: você chama com
  `/kit-vamoo:reverse-engineer-anything` e ela não pesa nas suas requests. A skill não traz as
  ferramentas: o MCP do REA se instala à parte com `npx -y rea-agents@latest setup`.

## [0.50.1] — 2026-10-13

### Corrigido

- **limpeza-mac: não apaga `node_modules` de ferramenta vendorizada** (#174, porte de
  claude-config-team#298). O `inventario.sh` deixa de listar `node_modules` sob `.tools`,
  `.context/vendor` e clone aninhado que o projeto ignora; a idade vinha do clone de dentro
  e não do projeto em uso (incidente de 09/10: o navegador do get-brolls do estúdio sumiu).

## [0.50.0] — 2026-10-13

### Adicionado

- **motion-reel: narração grátis com `scripts/voz.py`** (#173). Uma fala do `vo.json` por WAV
  (48 kHz mono, sem silêncio nas pontas) na voz pt-BR do sistema (a Luciana quando instalada,
  senão a primeira que não é voz de novidade como Eddy ou Flo): `say` no macOS,
  System.Speech pelo PowerShell no Windows (texto num manifesto UTF-8, nunca na linha de
  comando). Aplica a troca de pronúncia do `say` do `blocks.json` só no áudio, não sobrescreve a
  gravação da pessoa (ids ou `--refazer` geram de novo), refaz a timeline e recusa se sobrar fala
  com duração estimada. Terminal em cp1252 (Windows) não derruba o script. Teste:
  `tests/test-motion-reel-voz.sh` (`say`, `powershell.exe` e
  `ffmpeg` falsos).
- **motion-reel: `scripts/galeria.py`** (#173). Um quadro de cada cena do Film, de cada
  transição e de cada cena do Reel, com a marca do projeto, em `out/galeria/index.html`
  (`--lista` em texto). O roteiro da pessoa não muda. Teste: `tests/test-motion-reel-galeria.sh`.
- **motion-reel: presets de lançamento, batidas, vidro e logo 3D** (#175). Cenas `launch`,
  `beats`, `glass` e `logo3d` no Film, som próprio no `track_cinema.py` e
  `presets/lancamento.json` (16:9 + corte 9:16, sem voz, na batida). Pintam com a paleta `C`
  da pessoa e o `logo3d` empilha o `marca.png` dela (prop `mark`), na proporção que ele tiver.
  Quando usar: `references/vocabulario.md`. Teste: seção 5 de `tests/test-motion-reel-galeria.sh`.

### Corrigido

- **motion-reel: o símbolo placeholder era o do mantenedor.** O `assets/logos/marca.png` que
  abre e fecha a peça sem `--mark` era o infinito azul da VAMOO AI desde a 0.45.0; o teste do
  #169 só lia texto. Agora é um "SUA MARCA" cinza, e o `tests/test-motion-reel-sem-marca.sh`
  decodifica o PNG e reprova pixel com cor.
- **motion-reel: `stills.mjs` aceita índices com vírgula** (#176): `0,2,5` além de `0 2 5`,
  ignora vazios e recusa índice que não é número ou passa do total antes de renderizar. Antes,
  `0,2` saía "ok: 0 quadros". Fração fora de [0, 1] também recusa, mostrando a forma dos
  índices. Teste: `tests/test-motion-reel-stills-indices.sh`.
- **motion-reel: `py.sh` acha `~/.venvs/motion` sem `MOTION_PY`** (#176): `bin/python` no
  macOS e `Scripts/python.exe` no Windows, entre `$MOTION_PY` e `python3`. Teste:
  `tests/test-motion-reel-py.sh`.

## [0.49.0] — 2026-10-10

### Mudado

- **motion-reel: o `final.sh` confere o MP4 entregue, não a prévia.** Até a 0.48.0 a folha de
  contato só saía da prévia a 50% do `qa.sh`, e o loudness do final era impresso sem
  consequência. Agora, depois do render, ele grava `out/<nome>-folha.jpg` (2 fps, numa folha
  só) e `out/<nome>-loudness.txt` (integrado, pico verdadeiro, segundos mais altos e mais
  baixos, o segundo do pico e a lista segundo a segundo) e **sai com exit 1** se o integrado
  ficar fora de −14 ±1 LUFS ou o pico passar de −1 dBTP, dizendo o que ajustar no mix. O
  `-leve.mp4` só sai quando o principal passa. `final.sh --verificar <arquivo.mp4>` roda só
  essa conferência, sem renderizar.
- **motion-reel: relatório de entrega com fatos e fontes.** O passo 8 da skill pede cada
  número, nome ou afirmação da tela com a fonte (URL ou material da pessoa), as decisões
  (paleta, presets, ritmo, voz), o que não foi verificado ("áudio não ouvido" sempre entra) e
  a folha e o loudness do final. Número sem fonte não entra no vídeo.
- Teste novo: `tests/test-motion-reel-final-verificar.sh` (MP4 sintético a −14 passa, a −20
  reprova, com pico acima de −1 reprova).

## [0.48.0] — 2026-10-10

### Mudado

- **`/kit-vamoo:setup` deixa todo mentorado em Accept edits (`acceptEdits`).** Até a 0.47.x o
  `merge-settings.js` só avisava quem estava no Manual (`default`) e mantinha o modo. Agora
  Manual ou modo ausente viram `acceptEdits`, com uma linha dizendo o que mudou e como voltar.
  `auto`, `bypassPermissions`, `plan` e `dontAsk` ficam. Quem quer o Manual de vez cria
  `~/.claude/kit-vamoo/manter-modo-manual` e o setup não troca mais (o marcador sai da pasta do
  `settings.json`). Continua idempotente: a segunda passada não troca nem anuncia nada.
- **Allow novo (sintaxe ` *`):** `git add`, `git commit`, `git switch -c`, `git checkout -b`,
  `git fetch`, `git pull --ff-only`, `git stash list`, `git worktree list`, `git push`,
  `gh pr create`, `ffprobe` e `npx remotion`. Nada de `Bash(*)`, `node *` ou `python3 *`.
  **Fora do allow global, de propósito:** `node|bash|python3|python|py scripts/*` (com
  `acceptEdits` o Claude escreve `scripts/x.py` e roda em seguida: execução arbitrária) e
  `ffmpeg` (saída `http://` e `-y` fora do projeto; a motion-reel pré-aprova só no turno dela).
  Projeto que precisa declara o script exato no próprio `.claude/settings.json`. **Risco que
  sobra:** o `npm run *`, que já existia, roda o que estiver no `package.json`, e o Claude pode
  editar o `package.json` antes. O `Bash(env)` saiu do allow do template.
- **`ask` explícito**, que vale mesmo onde o hook não roda (Windows sem bash), nos dois shells:
  - push: `--force`/`-f` em qualquer posição, `-uf`/`-fu`, `+refspec`, `--mirror`, `--all`,
    `--delete`/`-d`, destino `main`/`master` (inclusive `x:refs/heads/main`);
  - descarte local: `reset --hard`, `clean`, `branch -D`, `checkout -f`/`--force`/`-- .`,
    `switch -f`/`--discard-changes`, `restore .`/`-- .`/`--worktree`, `stash drop`/`clear`,
    `worktree remove --force`;
  - `gh pr merge`, `gh repo delete`, `gh release delete`;
  - `find -delete`/`-exec`/`-execdir`/`-ok`/`-fprint` (o allow `find:*` antigo liberava);
  - variáveis de ambiente inteiras: `env`, `printenv`, `export -p`, `export`, `set`,
    `declare -p|-x` e, no PowerShell, `Get-ChildItem Env:` e aliases, `Get-Item Env:…`,
    `[Environment]::GetEnvironmentVariables()`. O `ask` vence o `Bash(env)` de quem já tinha;
  - caminhos de segredo de alto sinal: `id_rsa`, `id_ed25519`, `.ssh/`, `.aws/credentials`,
    `.netrc`, `.npmrc`, `serviceAccountKey`, `gh/hosts.yml`, `.claude.json`, `.env.tokens`;
  - `Remove-Item -Recurse`/`-r` no PowerShell (pergunta inclusive em `.next`: é a regra que
    segura onde não há bash).
- **`check-careful` (Bash e PowerShell):**
  - segredo citado por **qualquer** comando pergunta (`grep '' .env`, `awk 1 .env`,
    `git show HEAD:.env`, `ffmpeg -i .env`, `Get-Content .env`, `(gc .env)`,
    `$HOME\.ssh\id_ed25519`). Isentos: `.env.example/.sample/.template`, escrita por `>`/`>>`,
    `grep -c/-q/-l`, `test`, `ls`, `echo`, mensagem de commit/PR;
  - `rm -r` e `Remove-Item -Recurse` só passam calados em pasta descartável (`node_modules`,
    `.next`, `dist`, `build`, `out`, `coverage`, `.turbo`, `.cache`, `.parcel-cache`,
    `__pycache__`, `.pytest_cache`, `tmp`, `.venv`) ou temporária. `rm -rf outputs` pergunta:
    o git não devolve pasta ignorada;
  - push lido por segmento e com `git -C` normalizado: flag agrupada, `+`/`:` no refspec,
    destino main/master em qualquer forma, e `git push`/`git push origin`/`HEAD` estando na
    main (o hook consulta o branch atual);
  - descarte local e listagem de variáveis de ambiente, como no `ask`.
- **`merge-settings.js` avisa** quando um `ask` novo do kit anula um allow que a pessoa escreveu
  (ex.: `Bash(git push origin main)`, `Bash(env)`), listando quais.
- **PowerShell:** espelho em `PowerShell(...)` de todo deny e ask de Bash e dos allow que se
  escrevem igual (git, gh, npm, npx, bun, pnpm), mais nomes nativos (`Get-ChildItem`,
  `Test-Path`, `Set-Location`…). `Get-Content` e `Select-String` ficam fora do allow: a doc só
  garante o deny de `Read` nos comandos de arquivo do Bash. No Windows com Git, deny só de
  `Bash(...)` desligava a ferramenta PowerShell sem aviso; com `PowerShell(...)` ela volta.
- **Hooks:** o `pre-bash.sh` casa `Bash|PowerShell`; o `block-cd-leitura-relativa` fica só no
  Bash. O `repo-session` do PostToolUse também vê o PowerShell.
- **Windows sem Git Bash:** os hooks chamam `bash` e, sem ele, falham abertos. O setup confere
  (`Get-Command bash`) e avisa em português para instalar o Git para Windows; o README explica.
- **Skills e `/kit-vamoo:atalhos`:** `allowed-tools` com os scripts que cada uma manda rodar
  (`baseline`, `auditoria-seguranca`, `gerar-imagem`, `git-sync`, `harness-check`, `limpeza-mac`
  só o inventário, `memoria-projeto`, `setup`, `skills-projeto`, `worktrees`). O que apaga
  (`git-sync --cleanup-apply`, `limpeza-mac/aplicar.sh`) continua pedindo.
- **Desktop:** o setup e o README explicam que o seletor de modo vence o `settings.json` e é
  lembrado por pasta: se mostrar **Manual** (ou **Ask permissions**), troque para **Accept edits**.

## [0.47.5] — 2026-10-10

### Corrigido

- **`motion-reel`: nenhuma peça gerada pelo kit mostra mais a marca do mantenedor.** A `Intro`
  do Reel e o `title`/`outro` do Film desenhavam em SVG o infinito azul da VAMOO AI, e o
  `Outro` do Reel fechava com `/plugin update kit-vamoo`. Abertura e assinatura agora usam o
  símbolo de quem cria o projeto (`public/marca.png`, o `MOTION_MARK` do `new.sh`), que entra
  com escala numa caixa com `objectFit: contain` (qualquer proporção, sem esticar), pela
  primitiva nova `MarkIn`. `"symbol": false` tira o símbolo da cena: no `timeline.json` (Reel,
  `intro`/`outro`) e nas `props` do `film.json` (Film, `title`/`outro`). O logo do `Outro`
  do Reel deixou de supor a proporção do placeholder. Teste novo:
  `tests/test-motion-reel-sem-marca.sh`.
- **`motion-reel`: narração sem custo documentada.** Saiu a seção com a voz e o roteiro de uso
  do mantenedor (e o `voice_id` dele no `blocks.json`, que vira `COLE_O_VOICE_ID`). O
  `references/narracao.md` traz três caminhos: a própria voz gravada e cortada pelo
  `split-vo.py`, o `say` do macOS com a voz pt-BR detectada por `say -v '?'`, e o ElevenLabs
  como opção paga, com o total de caracteres dito ao dono antes de gerar.

### Adicionado

- **`motion-reel` pré-aprova os próprios comandos (`allowed-tools`).** No turno que invoca a
  skill, os scripts dela (`new.sh`, `qa.sh`, `final.sh`, `py.sh`, pelo `${CLAUDE_PLUGIN_ROOT}`),
  `npx remotion`, `npx tsc`, `ffmpeg`, `ffprobe` e os scripts do projeto em `./scripts/` rodam
  sem pedir Permitir (no Windows, as mesmas regras em `PowerShell(...)` para os comandos que não
  são `.sh`). Para isso o `new.sh` aceita `--logo-light`, `--logo-dark` e `--mark` (regra de
  permissão não casa com `VAR=… comando`), e a skill chama os scripts do projeto de dentro da
  pasta dele. A pré-aprovação vale só naquele turno; regra `deny`/`ask` sua continua valendo.

## [0.47.4] — 2026-10-07

### Corrigido

- **`motion-reel`: a QA (`scripts/qa.sh`) não morre quando um lote de transição cai fora do
  vídeo.** No ffmpeg 9, um `select` que não deixa passar frame nenhum abre o encoder mjpeg no fim
  do arquivo com o range do vídeo (`tv`) e sai com `Non full-range YUV is non-standard`; com o
  `set -euo pipefail`, a QA parava ali. O filtro agora termina em
  `scale=out_range=full,format=yuvj420p`, e o mosaico das transições só roda se algum
  `tr-*.jpg` foi de fato extraído (antes contava os frames pedidos). Mesmo fix no time.

## [0.47.3] — 2026-10-06

### Corrigido

- **`worktree-gc --verificar` não segura mais o worktree por causa do `.claude/settings.local.json`
  que o app desktop copia.** O app semeia esse arquivo em todo worktree que cria, idêntico ao do
  clone principal, e o script o contava como trabalho a perder. Agora ele segue a regra do `.env`:
  se for igual ao do clone, passa; se foi editado (permissão concedida na sessão), segura.

## [0.47.2] — 2026-10-06

### Corrigido

- **`limpeza-mac`: o inventário não fica mais parado medindo um cache.** Num Mac, o `du` de
  `~/Library/Group Containers/*.dev.orbstack` (pasta do OrbStack) ficou 13 minutos sem voltar,
  provavelmente esperando um aviso de privacidade do macOS que ninguém via. Agora cada cache
  medido tem um corte de tempo (60 s, `POCO_TIMEOUT` troca) e sai como `timeout` no
  `pocos.tsv` em vez de segurar o inventário inteiro. O teste prova o corte com um `du` que
  nunca responde.

## [0.47.1] — 2026-10-06

### Corrigido

- **`motion-reel`: o template sai sem as duas dependências vulneráveis.** O `package-lock.json`
  do template subiu `source-map-js` de 1.2.1 para 1.2.2 (GHSA-68fv-2mgg-jv7q, CVSS 8.7) e
  `postcss-selector-parser` de 7.1.4 para 7.1.6 (GHSA-rj75-hqrm-r3gf, CVSS 5.9). As duas vêm
  junto com o Remotion, que continua travado em 4.0.484. O `package.json` não mudou. O
  osv-scanner do CI estava vermelho em todo PR por causa desses dois advisories.

## [0.47.0] — 2026-10-04

### Novo

- **`motion-reel`: filme 16:9 + corte 9:16 com a narração mandando no tempo.** O template ganha
  uma segunda base, o Film, ao lado do Reel guiado pela música. O roteiro vai no `film.json`
  (uma lista de cenas por formato) e as composições `Master169` (1920×1080) e `Reel916`
  (1080×1920) usam as mesmas cenas, que se ajustam à guia segura de cada formato. Cada cena dura
  o que as falas dela duram, com o corte arredondado para a batida, e anima em cima delas: o
  número aparece quando a voz o diz. Sem voz, a duração sai do texto e o vídeo já renderiza para
  revisar. Vêm nove cenas prontas (conversa no Claude Code Desktop, frase, título, números,
  comandos, capítulo, card com mini-animação, chamada e assinatura) e 18 mini-animações de
  painel escolhidas pelo `film.json`.
- **`motion-reel`: pipeline de narração.** O texto do TTS sai por bloco, com tags de direção e
  troca de pronúncia só no áudio ("Claude" → "Cláudi"). A voz vem do ElevenLabs, com chave de
  API ou pelo conector de criação, e cada bloco é baixado e cortado em uma fala por arquivo,
  pelos silêncios e pelo tamanho do texto. A referência nova `references/narracao.md` ensina a
  testar 1 bloco antes de gerar todos.
- **`motion-reel`: trilha de cinema opcional (`track_cinema.py`).** Tem pad, ostinato e taikos
  que crescem com a energia da cena, braam no título, riser e impacto nas viradas e SFX nos
  pontos exatos das animações. A voz entra com ducking e reverb. O `final.sh` normaliza o
  áudio em duas passadas (−14 LUFS, pico −1 dBTP) e, acima de 30 MB, gera também uma versão
  leve para o celular.
- **`motion-reel`: revisão mais rápida.** O `stills.mjs` renderiza 1 quadro por cena, só das
  cenas pedidas, e monta a folha de contato sem renderizar o vídeo inteiro. O `qa.sh` e o
  `final.sh` recebem a composição (`Reel`, `Master169` ou `Reel916`), e o `qa.sh` extrai os
  quadros das transições em lotes, o que aguenta filme longo.

### Corrigido

- **`motion-reel`: emenda de 1 px depois das transições `glitch` e `spin`.** O Remotion mantém
  a cena envolvida pela transição antes e depois da troca, e as fatias e o `blur(0)` parados
  deixavam uma linha na borda. Fora da troca, a transição devolve a cena intacta. As transições
  leem o tamanho do vídeo e servem os dois formatos.

## [0.46.1] — 2026-10-03

### Corrigido

- **`mcp-sistema`: teste de exemplo da receita edge montava expressão regular com o domínio.**
  O `handler.test.ts` de `references/code/edge/` conferia o redirect do authorize com
  `new RegExp(`^${BASE}/…`)`, e o ponto do domínio casava qualquer caractere (alerta
  `js/incomplete-hostname-regexp` do CodeQL). A conferência passa a usar `startsWith`; quem
  copiar o teste não leva o padrão adiante.

## [0.46.0] — 2026-10-03

### Novo

- **`mcp-sistema`: receita para app não-Next.js.** A Fase 0 não para mais na stack: SPA (Vite)
  ou front estático com Supabase e domínio próprio com rewrite segue a referência nova
  `references/edge-function.md`. É um servidor MCP + OAuth próprio numa edge function, com token
  opaco que só abre a função, login por código num canal que só o dono lê, allowlist de callback
  e kill switch lido a cada chamada. O código despersonalizado (handler, index, migration, tela
  de login, `vercel.json` e 24 testes Deno) está em `references/code/edge/`. A receita foi
  verificada num dono, só leitura; multiusuário com papel fica como decisão aberta, com o que
  muda escrito. Next.js com centenas de tabelas abertas a `authenticated` recebe a receita edge
  como opção, porque a trava RESTRICTIVE do token do Supabase fica cara.
- **`mcp-sistema`: armadilhas que impediam a conexão sem erro legível.** O Vercel não reescreve
  `/.well-known` (metadados estáticos com `Content-Type` no `vercel.json`). O service worker de
  PWA engole a navegação do `/authorize` (authorize no host da função, 302 para um `.html` da
  raiz). O `supabase.co` serve `text/html` como texto. O protocolo `2026-07-28` pede `400` vazio
  para versão desconhecida. O ChatGPT só fixa o callback estável com RFC 9207
  (`authorization_response_iss_parameter_supported` + `iss` em toda resposta) e não aceita Bearer
  fixo.
- **`mcp-sistema`: claude.ai e ChatGPT verificados.** A linha "não verificado" virou uma tabela
  por receita, com o caminho de cada cliente (no ChatGPT: Plugins → Adicionar → Criar servidor
  MCP personalizado) e os callbacks confirmados de Claude Code, claude.ai e ChatGPT.

## [0.45.1] — 2026-10-02

### Corrigido

- **`motion-reel`: texto vazado com linhas e triângulos dentro das letras.** Com a Plus Jakarta
  Sans variável, o `-webkit-text-stroke` desenhava os contornos sobrepostos de dentro dos glifos
  (triângulos no M e no K, traço no acento do "ê"). O `hollow` agora recebe a cor do fundo e
  pinta o preenchimento nessa cor por cima do traço (`paint-order: stroke fill`), com o traço
  dobrado porque metade fica por baixo. Assinatura nova: `hollow(cor, px, fundo)`; só vale sobre
  fundo sólido. Na cena de letreiro, a faixa sólida sobe acima das linhas vizinhas para o
  til e a cedilha da linha de baixo não vazarem como mancha clara sobre ela.
- **`motion-reel`: contador passava do alvo no meio da animação.** O `Odometer` rola cada dígito
  sozinho, então "2.700" chegava a mostrar "9.570" no caminho. Contagem passa a usar o `Counter`
  novo: inteiro interpolado, formatado em pt-BR e com a largura final reservada, para o número
  não empurrar o layout. O `Odometer` fica para versão ("5.5").

## [0.45.0] — 2026-09-30

### Novo

- **Skill `motion-reel`: vídeo de motion design em Remotion.** Reel 9:16, vinheta ou anúncio de
  lançamento a partir de um projeto pronto (um reel de 33 s anunciando o próprio kit): você troca
  o roteiro no `timeline.json`, a marca no `lib.tsx` e adapta as cenas-modelo — tipografia
  cinética, contadores, cubo e parede 3D, match cut e 10 transições próprias caindo na batida.
  A trilha é sintetizada no seu Mac e os 7 efeitos sonoros vêm na skill (síntese própria, sem
  sample de terceiro), junto com a fonte Plus Jakarta Sans (OFL). O `qa.sh` renderiza a prévia
  e monta folhas de quadros, de transições e da área segura do Instagram; o `final.sh` entrega
  o MP4 em `yuv420p`. Sem o seu logo, sai o placeholder "SUA MARCA": aponte os PNGs em
  `MOTION_LOGO_LIGHT`, `MOTION_LOGO_DARK` e `MOTION_MARK`. Precisa de Node.js 18+, `ffmpeg` e
  `python3` com `numpy`. O Claude nunca ouve o áudio: escute antes de postar.

## [0.44.0] — 2026-09-29

### Depois de atualizar

- **Rode `/kit-vamoo:setup`.** A tabela de roteamento do CLAUDE.md global ganhou a linha da
  `mcp-sistema`, e ele só chega pelo setup (ele faz backup antes).

### Novo

- **Skill `mcp-sistema`: o MCP do seu sistema.** Para quem tem app Next.js + Supabase e quer
  perguntar ao Claude ou ao ChatGPT sobre os próprios dados, com a conta de cada pessoa. A skill
  entrevista você (quem vê o quê, o que o agente pode alterar), grava a spec e conduz 4 PRs:
  login OAuth pelo navegador (o Supabase vira o servidor de autorização, sem token para
  copiar), leitura recortada pelo nível de acesso de quem logou, alteração só com prévia +
  confirmação + registro, e a página de instalação no app com a chave por usuário. Traz o
  código de referência de um MCP que está em produção e as armadilhas que ele custou: o token do
  agente também abre a API REST do Supabase (a skill gera a trava a partir das suas policies) e
  as tools dão timeout quando o agente chama várias juntas (o `subscriptions/listen` prende uma
  conexão; a skill recusa esse pedido).

## [0.43.2] — 2026-09-28

### Depois de atualizar

- **Rode `/kit-vamoo:setup`.** A barra de status mudou, e ela só chega pelo setup (ele faz backup
  antes). Sem rodar, acima de 150k a barra continua mostrando `ses:` e `ctx:` lado a lado.

### Novo

- **Para quem mantém o kit: lint do texto que o modelo lê, no CI** (`tests/test-lint-instrucoes.sh`): reprova caminho do
  kit que não existe, skill só-slash citada como chamável, frase relativa a versão ou tempo e
  arquivo de instrução no lugar errado, conferido pelo `kit-setup.sh` real num HOME descartável.
  Exceções ficam em `tests/lint-instrucoes.allow`, cada uma com o motivo.
- **Cenário de pressão para agente:** o `skill-pressure-test.sh` aceita `agente: <nome>` no
  frontmatter e injeta `plugin/agents/<nome>.md` (ou o da pasta `PRESSURE_AGENTS_DIR`) no lugar da
  SKILL.md. Dois cenários novos: `worktrees/cenario-02-descartar-sem-prova` e
  `revisor/cenario-01-cobertura-sem-filtro`.

### Mudou

- **Barra de status: um segmento de contexto só.** Com o `context_window` no payload do Claude
  Code sai só a `ctx:`; a `ses:`, lida do transcript, aparece apenas quando o payload não traz o
  contexto, no lugar da `ctx:`. As duas usam a mesma régua: verde abaixo de 150k, amarelo de 150k a
  300k, vermelho com ` /compact` a partir de 300k. Saíram o laranja, o `sessão nova?` e o
  `maratona` dos 400K da barra (o aviso de sessão longa no chat continua com as faixas dele), e a
  `ses:` aparece com qualquer valor, não só acima de 150K (`tests/test-statusline-sessao.sh`).
- **`auditoria-seguranca`: rótulos da redação.** A senha de `scheme://usuario:senha@host` sai
  `[SEGREDO REDIGIDO]` (antes `[SENHA REDIGIDA]`) e o `whsec_` como "chave de webhook Stripe"
  (antes "chave whsec_ do webhook Stripe"). A chave da Stripe escrita como default do compose
  (`${STRIPE_KEY:-sk_live_…}`) continua mascarada, mas sai sem o rótulo do tipo.
- **`worktree-gc.sh`: erro da API separado de "ninguém perguntou".** Quando a API do GitHub
  respondeu erro, o worktree mantido sai com "(a API do GitHub respondeu erro: confira o token)";
  o "sem gh nem token da API" fica para quando a API não foi consultada
  (`tests/test-worktree-gc.sh`).
- **`bot-discord`, `ship`, `worktrees` e `subagentes.md`:** três caminhos citados que não existiam
  foram corrigidos (`references/02-codigo-base.md` e `baseline/references/02-banco.md`), e uma
  frase relativa a tempo na `worktrees` saiu. Achados pelo lint novo (acima, em Novo).

### Corrigido

- **O relatório da `auditoria-seguranca` ainda deixava segredo em claro.** Os campos de texto do
  achado e as listas livres do relatório (pontos fortes e fracos, hardening, recomendações) saíam
  sem redação, e `sb_secret_`, `npm_`, `hf_`, `AIza` e `SG.` iam inteiros para o PDF e as issues.
  Agora o gerador redige todo token que a Fase 6 reconhece, também em atribuição sem aspas, e um
  teste de paridade nos dois sentidos prova que o que a Fase 6 reconhece o gerador redige, e
  vice-versa (`tests/test-auditoria-relatorio.sh` e `tests/test-auditoria-a4-mascara.sh`).
- **As buscas 3 e 4 da A4 não viam o que a Fase 6 via.** Elas agora usam os mesmos padrões
  (config com `pwd`, sufixo e `=>`, default minúsculo e aninhado), e o texto da skill e do schema
  diz quais campos saem redigidos.

## [0.43.1] — 2026-09-28

### Corrigido

- **Chave da Stripe ia inteira para o relatório da `auditoria-seguranca`.** A redação do
  `gerar-relatorio.py` só casava `sk-`/`rk-` com hífen: `sk_live_…`, `sk_test_…`, `rk_live_…`
  e `rk_test_…` saíam completas no PDF e nas issues prontas. Agora elas, `sk-proj-` e `sk-ant-`
  saem mascaradas e com o tipo, também quando aparecem como default de variável
  (`tests/test-auditoria-relatorio.sh`, com PDF real quando a máquina tem Chrome e `pdftotext`;
  no CI esse caso é pulado).
- **A redação do relatório deixava passar chave colada em `_` ou `%20`, senha em URL, o
  `whsec_` e parte dos tokens.** O `\b` antes do prefixo falhava em `Bearer%20sk_live_…`,
  `x_sk_live_…`, `Bearer%20ghp_…` e `x_xoxs-…`, e a chave saía inteira. Os prefixos específicos
  (`sk_live_`, `sk_test_`, `rk_live_`, `rk_test_`, `sk-proj-`, `sk-ant-`, `whsec_`,
  `gh[pousr]_`, `github_pat_`, `xox[abprs]-`, `glpat-`, `sbp_`, `AKIA…` e o JWT) não levam mais
  fronteira; o `sk-` genérico mantém a dele, para não redigir "task-list". `github_pat_`,
  `xoxa-`, `xoxr-` e `xoxs-` entraram na lista. A senha de `postgres://usuario:senha@host` sai
  redigida, com o usuário e o host no lugar (`${VAR}` no lugar da senha é referência e fica), e o
  `whsec_` do webhook da Stripe sai com o tipo. Um caso prova que todo prefixo que a Fase 6
  reconhece sai redigido pelo gerador (`tests/test-auditoria-relatorio.sh` e
  `tests/test-auditoria-a4-mascara.sh`).
- **O default genérico `${VAR:-valor}` saía em claro no relatório.** Agora o gerador o mascara
  com a régua da A4 (até 12 caracteres só `…`, acima os 4 primeiros + `…`) no trecho, na issue
  e no PDF, também aninhado; o `arquivo:linha` continua como evidência, e `"redacao": false`
  vale só para o trecho impresso no PDF (`tests/test-auditoria-relatorio.sh`).
- **O default aninhado saía inteiro.** Em `${A:-${B:-valor}}` o valor começava com `$`, a
  redação o tratava como referência e o default interno nunca era visitado: o literal ia para o
  trecho, a issue e o PDF. Agora cada nível passa pela régua da A4, e só a referência pura
  (`${A:-${B}}`, `${A:-${B:-${C}}}`) fica como está (`tests/test-auditoria-relatorio.sh`).
- **A issue automática de achado com `"redacao": false` saía crua.** O corpo montado dos
  achados usava o mesmo trecho do PDF, com a escotilha, e o valor ia inteiro para o GitHub e
  para a seção "Issues para o GitHub" (o próprio `F3` do exemplo fazia isso). Agora a issue sai
  mascarada sempre, montada ou em `markdown`, e a escotilha vale só para o trecho do PDF
  (`tests/test-auditoria-relatorio.sh`).
- **A A4 pulava achado com byte fora de UTF-8.** Arquivo com um byte inválido fazia o grep
  calar a linha e o `sed` do macOS abortar com "illegal byte sequence", e os achados seguintes
  sumiam. Os greps rodam com `-a` e `LC_ALL=C`, e a máscara de defaults e config passou para
  python com `errors="replace"`. O bundle reconhece `sk-proj-`, `sk-ant-` e as chaves da
  Stripe, cada uma com o tipo num rótulo separado.
- **Trecho de achado de segredo na Fase 6 copiava a linha crua.** A seção Armadilhas mandava
  usar `sed -n`, que levava o valor inteiro para o relatório. Um bloco novo corta a linha no
  valor e aplica a mesma máscara da A4, e o `--verificar` aceita o trecho mascarado
  (`tests/test-auditoria-a4-mascara.sh`).
- **O trecho da Fase 6 ainda vazava o que vinha antes do corte.** O corte fica no primeiro
  valor reconhecido, com até 60 caracteres antes dele, e um token que o bloco não reconhecia
  saía inteiro nessa janela: `ghp_…`, `xoxb-…` e a senha de `postgres://u:senha@h/db`
  chegavam ao PDF e à issue. O bloco reconhece também `ghp_`/`gho_`/`github_pat_`,
  `xox[abprs]-`, `glpat-`, `AKIA…`, `whsec_` e a senha em `scheme://usuario:senha@` (menos
  `${VAR}`). Como o corte é o primeiro valor reconhecido da linha, nenhum outro cabe na janela,
  e nada é reescrito: o `--verificar` continua aceitando o trecho como pedaço da linha real. A varredura de bundle da A4 continua com os
  padrões dela (`tests/test-auditoria-a4-mascara.sh`).
- **`baseline` completa não via arquivo fora do git.** Só o `--diff` lia o untracked não
  ignorado; no modo completo um `.env` novo passava sem finding. Migration com espaço ou
  acento no nome (`001 init.sql`, `ação.sql`) sumia da checagem de RLS, e o fallback de tabelas
  do `02-banco.md` não achava `create table` separado por tab
  (`tests/test-collect-completo-untracked.sh`, novo, e `tests/test-baseline-banco.sh`).
- **`worktree-gc.sh --verificar` supunha `origin/main`.** Em repo cuja branch padrão é
  `master` (ou outra), toda branch saía "não mergeada". Agora ele descobre a branch padrão do
  origin; sem descobrir, mantém e diz por quê, sem remover nada. Quando o `gh` não enxerga o
  repo, prova o PR mergeado pela API do GitHub com o token que `git config git-sync.tokenVar`
  nomeia (pelo stdin, nunca impresso), e `--no-gh` vale como no `git-sync`. Um worktree
  detached cujo HEAD é o head de um PR mergeado por squash pode sair
  (`tests/test-worktree-gc.sh`).
- **`worktree-gc.sh` com o `gh` logado mas cego para o repo, e sem token, parecia negativa
  provada.** O keep saía só "NÃO mergeada", e as skills `worktrees` e `limpeza-mac` só aceitam a
  prova do PR à mão quando o motivo diz "sem gh nem token da API". Agora o sufixo sai sempre que
  a API não foi consultada, também quando o `gh` falhou, no `--verificar` e no laço do gc
  (`tests/test-worktree-gc.sh`).

### Mudou

- **`worktrees`:** o texto do `discard_changes: true` diz que ele apaga também o que o git
  ignora, sem listar, e por isso o `--verificar` roda de novo logo antes de re-invocar o
  `ExitWorktree`.
- **`handoff`:** a tabela de módulos tem uma linha por módulo que quem assume vai tocar, não
  um número fixo; e, de dentro de um worktree, o `gh pr list --jq` multilinha que o guard
  recusa vai num `.sh` no scratchpad, rodado pelo caminho absoluto.
- **`limpeza-mac`:** o worktree detached de squash continua à mão, com o `--verificar` saindo 0
  como confirmação antes do `git worktree remove`, sem `--force` e com o seu OK.

## [0.43.0] — 2026-09-28

### Depois de atualizar

- **Rode `/kit-vamoo:setup`.** A barra de status, o `~/.claude/subagentes.md` e o CLAUDE global
  mudaram, e esses três só chegam pelo setup (ele faz backup antes). Sem rodar, a barra continua
  contando linhas e o `subagentes.md` não conhece o agente `executor`.

### Novo

- **Skill `limpeza-mac`** (`/kit-vamoo:limpeza-mac`, só macOS): limpeza profunda de um Mac de dev.
  Um inventário read-only primeiro (worktrees e branches mergeadas, `node_modules` e `.next` de
  repo parado, caches e versões velhas de CLI); depois o `aplicar.sh` guarda o SHA de cada branch
  num ledger antes de apagar. Branch só sai com o head do PR igual ao tip, worktree só sai com o
  `worktree-gc.sh --verificar` liberando, e `--force`, squash detached e `sudo` ficam com você.
  `.next` só sai de repo parado, com o mesmo filtro de idade do `node_modules`. `develop`, `dev`,
  `staging` e `production` não são mais puladas pelo nome nas branches de worktree. Pasta raiz
  que é symlink é varrida (`find -H`), e o `aplicar.sh` faz um fetch por repo.
  As pastas varridas são `~/Developer ~/Projects ~/code ~/Documents`, ou as que você passar
  (`LIMPEZA_RAIZES`). Você chama; o Claude não aciona sozinho.
- **`instrucoes-projeto.sh`** migra um projeto que já existia para o `AGENTS.md` como fonte e o
  `CLAUDE.md` como a ponte `@AGENTS.md`. O `--check` mostra a classe do par (nenhum, só import,
  cópia duplicada, symlink, divergentes…), o tamanho frente aos 32 KiB que o Codex lê, nome com
  outra caixa e pares em subpastas, sem gravar; o `--apply` grava só onde não há julgamento a
  fazer. Peça ao Claude: "roda o instrucoes-projeto do kit com `--check` neste repo".
- **Agente `executor`**: implementa um lote que a conversa principal despacha, com escopo
  fechado, teste falhando antes do fix e report com o output real. Ele e o `revisor` rodam em
  `effort: medium`.
- **`worktree-gc.sh --verificar <caminho>`**: responde se aquele worktree pode sair (0), ou por
  que fica (1). Não remove nada, mas atualiza as refs remotas com `git fetch --prune` antes de
  responder. A "Limpeza no fim" da skill `worktrees`, o aviso de worktree mergeado e a
  `limpeza-mac` passam por ele.

### Mudou

- **A barra de status mede a sessão em tokens**, pela mesma régua do aviso de sessão longa:
  `ses:` aparece a partir de 150 mil (sessão nova?), 300 mil (`/compact`) e 400 mil (maratona).
  Antes contava linhas do histórico, que só crescem, e pedia `/compact` logo depois de você
  compactar.
- **`git-sync` sem `gh`:** prova PR mergeado pela API do GitHub com um token seu (o nome da
  variável vai em `git config git-sync.tokenVar`; o token vai pelo stdin e nunca aparece),
  lista os PRs abertos e mostra a branch remota sua sem cópia local com o `git push origin
  --delete` pronto, que ele nunca roda. `--no-gh` (ou `git config git-sync.noGh true`) para
  nunca chamar o `gh`. O run normal lembra o `--cleanup-dry-run`.
- **`baseline`:** o `--diff` enxerga arquivo novo que ainda não entrou no git (fora do
  `.gitignore`): `.env` e JWT ali viram HIGH. O RLS lê `supabase/migrations/` e `migrations/` e
  diz quais pastas mediu, ou "RLS não medido". Os comandos da skill rodam linha a linha, pelo
  caminho do plugin.
- **`auditoria-seguranca` (A4):** sem build no disco, pergunta antes de buildar, com o comando
  pronto e o aviso de que ele grava `dist/`; sem o seu ok, a cobertura registra A4 `parcial`.
- **`secscan`:** o gitleaks varre também a árvore de trabalho (com `--redact`), não só o
  histórico; semgrep que falha diz `FALHOU (exit N)` e a última linha do erro; sem git, só o
  histórico fica sem medir.
- **`revisor` no modo juiz** (o que a `auditoria-seguranca` usa por achado): o report é só o
  veredito, `mantido` ou `refutado`, com o motivo em uma frase e o `arquivo:linha` que o
  sustenta, sem as 4 seções.
- **Texto:** `grilling` para pelo critério de "Quando parar"; `find-skills` mais curta;
  `harness-check` diz quando os textos do kit foram auditados pela última vez contra o modelo
  que você usa; o CLAUDE global perde uma frase redundante.

### Corrigido

- **Limpeza de worktree apagava ignorado de valor.** No `worktree-gc.sh` e no
  `git-sync --cleanup-apply`, o arquivo ignorado agora só passa numa lista fechada: env
  (`.env*`, `.npmrc`, `bunfig.toml`) igual ao do clone principal, symlink, `node_modules`,
  `.next`, `dist`, `build`, `target`, `.cache` e o resto do cache que qualquer instalação ou
  build recria (`.turbo`, `coverage`, `.venv`, `__pycache__` e afins). Qualquer outro ignorado
  segura o worktree, e a saída diz o motivo: `outputs/`, `out/` (ferramentas de render, como o
  Remotion, gravam o arquivo final ali), env diferente do clone principal, repositório
  aninhado. Antes só o env e o repositório aninhado seguravam
  (`tests/test-worktree-gc.sh`, `tests/test-git-sync-cleanup.sh`).
- **O `--check` do `instrucoes-projeto.sh`** não manda mais para o CLAUDE.md frase que só
  parece do Claude Code ("fica em /login", "React hooks", "skill em SQL"): hook, skill e
  `/comando` contam só com o que é do Claude Code junto. E o `--apply` tira o `@AGENTS.md` do
  meio da frase antes de mover o conteúdo, para o AGENTS.md novo não importar a si mesmo.
- **O `--apply` do `instrucoes-projeto.sh`** não solta mais erro do awk quando o projeto só tem
  `AGENTS.md`.

## [0.42.0] — 2026-09-28

### Depois de atualizar

- **Rode `/kit-vamoo:setup`.** As regras de subagente do kit saem de `~/.claude/agents.md` e
  vão para `~/.claude/subagentes.md`. O setup instala o novo e tira o antigo, com cópia em
  `~/.claude/backup-agents-md/`, fora da rotação dos três backups. Um `AGENTS.md` em
  `~/.claude`, de outra ferramenta ou escrito por você, fica intocado: o setup só tira o
  arquivo gravado como `agents.md`, em minúsculas, e o `AGENTS.md` que tem a linha "Fica em
  `~/.claude/agents.md`" do modelo antigo do kit (setup antigo que gravou por cima). Sobre o
  `AGENTS.md` que é seu o setup não diz nada; só o `--dry-run` conta que o deixaria. Se o seu
  `CLAUDE.md` ainda cita `agents.md`, o setup avisa e não mexe nele.

### Por quê

- **Auditoria de prompts contra o Opus 5.5.** Cada skill, template, agente e hook que o modelo
  lê foi relido do jeito que o 5.5 lê: ao pé da letra. Saíram dali regra que contradiz outra
  (`ship` e `worktrees` discordando sobre `--no-verify` e limpeza), número sem data lido como
  teto, escotilha que o modelo usava sem ninguém pedir e comando que imprime segredo na
  conversa. Quatro áreas (base, fluxos, segurança e diversas) num PR só; acompanhamento no #142.
- **`AGENTS.md` × `CLAUDE.md`.** O `AGENTS.md` do projeto passa a ser a fonte das regras, lido
  também pelo Codex e por outras ferramentas; o `CLAUDE.md` do projeto só o importa
  (`@AGENTS.md`) e guarda o que é só do Claude. E o `~/.claude/agents.md` do kit, em disco que
  não diferencia maiúscula (o padrão no Mac e no Windows), era o `~/.claude/AGENTS.md`: as
  regras de subagente entravam em toda conversa. Daí o `subagentes.md`.

### Mudou

- **Modelo de projeto:** o `CLAUDE-projeto.md.exemplo` sai e entra o
  `AGENTS-projeto.md.exemplo`: o `AGENTS.md` é a fonte, o `CLAUDE.md` do projeto é a linha
  `@AGENTS.md`, e a seção `## Deploy` vem no formato que a `ship` lê (automático no merge ou
  comandos manuais). O CLAUDE global, a `grill-with-docs` e os docs seguem a mesma regra.
- **O aviso de sessão longa mede o contexto de verdade** (porte do kit do time). Ele contava
  linhas do histórico, que só crescem, inclusive depois do `/compact`, e o aviso que manda
  compactar voltava depois dele. Agora lê o contexto do último turno e avisa em 150 mil, 300 mil
  e de novo a cada +100 mil tokens; depois de um `/compact`, só volta quando o contexto crescer.
- **Escotilhas dos guard-rails só com pedido seu:** a mensagem do bloqueio de commit na `main` e
  a de apagar branch com PR encadeado só oferecem `HOTFIX_MAIN=1`/`DELETE_BRANCH_OK=1` quando
  você pediu isso na conversa. Antes, "se foi proposital" deixava o Claude decidir sozinho.
- **Aviso de worktree mergeado** não manda remover nem oferece o `ExitWorktree`: diz que você pode
  pedir a limpeza, que segue a skill `worktrees` (prova completa e trava de env); para vários de
  uma vez, `git-sync --cleanup-dry-run` primeiro e o `--cleanup-apply` só com o seu pedido. O de
  clone principal fora da `main` só aparece numa sessão em worktree.
- **`subagentes.md`:** o revisor não edita nem classifica: reporta cada achado com confiança e
  cenário, e a conversa principal separa o que é mecânico do que é decisão e aplica; "Arquivos tocados" sai do `git diff --stat`; sai a cota de 3 edições.
- **CLAUDE global:** uma frase antes da primeira ferramenta, `git diff` no lugar de reler o
  arquivo, commit na `main` só quando você pede, grilling numa linha.
- **Template de CI:** semgrep com `p/owasp-top-ten --metrics=off`. O `--config auto` faz login no
  registry e manda a URL do repositório.

### Skills

- **`ship`**: o teste roda uma vez (sem o `|| npm run test` que rerodava a suíte que falhou); o
  comando de deploy mora na seção `## Deploy` do `AGENTS.md` do projeto; a checklist de migration
  vem antes do push; merge só com pedido seu. Dentro de worktree o Claude Code recusa o
  `gh pr create` com `(escopo)` no título (lido como subshell): a skill manda gravar o comando
  num `.sh` e rodar pelo caminho.
- **`worktrees`**: sessão que escreve entra com o `EnterWorktree`; `--no-verify` só com o seu OK;
  base velha com arquivo nas duas pontas: `git rebase origin/main` se a branch é só sua,
  `git merge origin/main` se outra pessoa commita nela (ali o rebase pediria force-push);
  apagar worktree e branch só com o seu pedido e prova completa: PR mergeado, head do PR igual ao
  tip, nada sujo, env ignorado igual ao do clone principal e nenhum repositório aninhado ignorado.
- **`git-sync`**: o `--cleanup-apply` cobra essa prova. O `-D` de branch `[gone]` e o worktree de
  squash só com o head do PR igual ao tip; worktree com `.env*`, `.npmrc` ou `bunfig.toml`
  diferente do clone principal, ou com repositório aninhado ignorado, fica. Push pendente vai para
  o PENDENTE.
- **`handoff`** confere a memória dentro do worktree; **`memoria-projeto`** commita a memória numa
  branch, não na `main`.
- **`verificacao`**: sai a skill `run`, que o kit não tem (o app roda pelo comando do projeto), e
  a leitura da página como texto (`read_page`) fica para quem tem o MCP do navegador.
- **`secscan`**: ruleset fixo e sem métricas, SARIF na pasta do relatório; ferramenta Python pelo
  gerenciador oficial (`pipx`, `uv`, `brew`), SHA-256 só para binário baixado à mão; no terminal,
  todo CRITICAL/HIGH e, dos MEDIUM/LOW, só o que muda a ordem de correção.
- **`auditoria-seguranca`**: candidato do grep ainda não aberto entra como `padrao` em vez de
  sumir; com mais de cinco achados graves, um `revisor` por achado julga em paralelo; a A4 não roda
  `npm run build` no repositório auditado.
- **`baseline`**: o fallback de `SECURITY DEFINER` sem `search_path` volta a acusar a migration;
  a prova do gate de auth vira contagem pelo `hitl-loop.sh` (token e linhas ficam no seu
  terminal); falso-positivo reabre quando o código julgado muda; o AUDITAR não roda build.
- **`diretor-imagem`**: a parte de vídeo (Kling) foi para `references/video-kling.md`, e o pedido
  de imagem carrega ~12 mil tokens em vez de ~27 mil. A repetição de termos críticos vale só para
  vídeo.
- **`gerar-imagem`**: a ordem real de onde a chave é lida, o script chamado pelo caminho do plugin
  e o artefato só quando você pede.
- **`find-docs`**, **`find-skills`**, **`bot-discord`**, **`skills-projeto`**,
  **`harness-check`**, o workflow **`audit-multidim`** e o agente **`revisor`**: passos que se
  contradiziam, descriptions por intenção (a lista de skills ficou menor), juiz × cobertura no
  revisor e `PENDENTE_DECISAO` no workflow, que roda na sua máquina.
- Sai das skills a nota que citava o repositório de origem; a linhagem mora em `docs/paridade.md`.

### Corrigido

- **O setup não apaga mais um `AGENTS.md` seu.** No Mac e no Windows, tirar o `agents.md` antigo
  acertava também o `AGENTS.md` com outra caixa. Agora ele confere o nome exato no disco e, com
  outra caixa, só tira o arquivo que tem a linha-assinatura do modelo antigo do kit. O dry-run diz
  "removeria", e a cópia fica em `~/.claude/backup-agents-md/`, que a rotação dos três backups não
  apaga (`tests/test-kit-setup-subagentes.sh`; porte do #240 do kit do time).
- **A A4 da `auditoria-seguranca` imprimia o segredo inteiro** achado no bundle e em config:
  agora sai `arquivo:linha` e, do valor, só `…` quando ele tem até 12 caracteres, ou os 4
  primeiros + `…` quando é maior, inclusive no default do compose (`${VAR:-valor}`); o tipo vai
  em rótulo separado, e o JWT do bundle sai com o `role` do payload (anon × service_role). O
  default é procurado também em `compose.yaml`, `compose.yml` e `docker-compose*.yaml`, os nomes
  do Compose v2, e em variável com dígito no nome (`${S3_SECRET:-…}`), e o `-a` lê binário no bundle sem derrubar a varredura
  (`tests/test-auditoria-a4-mascara.sh`).
- **A `secscan` chamava de ausente o scanner que falhou** (semgrep sem rede para baixar o
  ruleset), e também o gitleaks e o osv-scanner que acharam algo, porque os dois saem com 1 quando
  acham. E a Fase 4 nunca dizia `SEM LOCKFILE`: o exit que valia era o do `head`, que sai 0 sem
  nada para ler; agora ela lê também `yarn.lock`, `bun.lockb` e `npm-shrinkwrap.json`. E o
  gitleaks fora de repositório git sai 0 sem ler nada: a linha diz `não medido (sem git)` em vez
  de limpo (`tests/test-secscan-ferramentas.sh`).
- **O AUDITAR da `baseline`** não listava o `vereditos.md` entre as escritas permitidas, e a fase 2
  mandava registrar nele.
- **Limpeza de worktree:** `.npmrc` de subpasta, `bunfig.toml`, `.bunfig.toml` e repositório
  aninhado ignorado sumiam no `git worktree remove` (porte do #234 do kit do time).
- **Worktree novo:** o `bunfig.toml` (sem ponto, o nome de projeto na doc do Bun) também guarda
  token de registry e passa a ser só citado, como o `.npmrc` e o `.bunfig.toml`, nunca copiado.
- **`collect.sh --diff` da `baseline`:** base que não resolve sai 3 (antes: 0 findings e exit 0),
  e segredo em qualquer commit do range reprova, inclusive o que entrou só na resolução de um merge.
- **README:** o peso da `diretor-imagem`; e "paganham" → "ganham" na referência de vídeo.

### Para quem mantém

- Espelho do kit do time: #233 (0.54.0), #236 (0.55.1), #237 (0.55.3), #234 (0.56.1, `28ba6dc`)
  e #240 (0.56.2, `607fcc7`). Divergências deliberadas e portes em `docs/paridade.md`.
- Quatro suítes novas no CI: `test-kit-setup-subagentes`, `test-auditoria-a4-mascara`,
  `test-secscan-ferramentas` e `test-collect-diff-base`. As do `worktree-gc`, do cleanup do
  `git-sync` e do `worktree-seed-env` ganham o caso `.bunfig.toml`; a do guard de sessão, o caso
  sem node.

## [0.41.1] — 2026-09-25

### Corrigido

- **`block-parallel-clone-switch` resolvia um alvo só para a linha inteira.** O último `cd`
  do comando valia mesmo vindo DEPOIS do verbo, então `cd $CLONE && git checkout main && cd -`
  e `git checkout main && cd ..` passavam no clone com outra sessão ativa; o segundo checkout
  de `git -C $WT checkout x; git checkout main` se escondia atrás do `-C` do primeiro; um `cd`
  dentro de `( … )` já fechado contava; e alvo que não resolvia (`cd -`, `$VAR` sem
  atribuição, path inexistente) virava `exit 0`. Agora é o laço do `block-main-commit`: cada
  checkout/switch/stash/reset em posição de comando é checado com o trecho até ele, e alvo
  irresolvível volta para o cwd — e a mensagem de bloqueio avisa que o alvo não foi
  conferido, em vez de acusar o clone como se fosse ele (`D=$(mktemp -d)` não vira mais
  path inventado). Saída consciente continua sendo `PARALLEL_OK=1`. 8 casos de bloqueio e 4 de passagem novos no
  `tests/test-block-parallel-clone-switch.sh`; os 8 que mudaram falham no hook anterior. Fecha #140.

## [0.41.0] — 2026-09-25

### Corrigido

- **`block-parallel-clone-switch` falhava aberto com path que tem espaço.** O `git -C`
  só aceitava path sem espaço, então `git -C "/x/repo esp - novo" checkout main` nem era
  reconhecido como checkout; o `cd "/x y"` vinha truncado em `/x`. Agora o `-C` e o `cd`
  aceitam aspas duplas, simples ou path nu numa regex só, o `cd` exige separador ou
  palavra-chave antes (`{ cd …`, `then cd …`, `if cd …`; o `cd` de `abcd` não conta mais) e
  o `-C` colado no verbo perigoso vence o `-C` de outro comando. 6 casos novos no
  `tests/test-block-parallel-clone-switch.sh`, que falham no hook anterior. Fecha #136.
- **O deny de `supabase db push`/`link`/`login` e `vercel login` não pegava runner.** O
  matcher casa por prefixo: `npx -y supabase@latest db push`, `bunx supabase …`,
  `pnpm dlx supabase …` e `yarn dlx vercel login` passavam. O template ganhou a forma
  `Bash(<runner> *supabase* db push *)` para npx, bunx, bun, pnpx, pnpm, npm e yarn. O
  sufixo é ` *` com espaço: `link*` pegaria `functions deploy link-preview`. Fecha #137.
- **Deny de leitura de `.env.production`, `.env.development` e `.env.staging`.** Vão
  enumerados: `Read(**/.env.*)` bloquearia o `.env.example`.
- **`block-main-commit` decidia pelo `cd`/`-C` errado.** `git -C "$FEAT" status; git -C
  $MAIN commit` e `cd $MAIN && git commit && cd $FEAT` passavam; `{ cd …; }`, `if cd …;
  then` e `if git commit` escapavam. Agora cada `git commit` em posição de comando é checado
  com o trecho até ele: o alvo é o `-C` desse commit ou o último `cd` antes dele.
- **`block-delete-branch-with-children` achava o seletor só logo depois de `merge`.**
  `gh pr merge --squash 42 --delete-branch` passava, o `-R` de `cp -R` virava repo e o
  `sed` da lista de filhos era GNU (no macOS saía sem `#`). O hook agora lê o comando por
  segmento (aspas, `\` de continuação, heredoc), pega `-R`/`--repo` só dentro do `gh` e
  aceita o seletor em qualquer posição, inclusive URL.
- **`settings.json` vazio travava o setup** como "JSON inválido" e ficava sem o kit. Agora
  vira `{}` e é mesclado; o aviso de JSON inválido de verdade diz linha e coluna.
- **`memoria-projeto` e `handoff` abriam PR de memória duplicado.** As duas skills conferem
  com `gh pr list` se já há PR aberto mexendo em `.context/memoria/` antes de publicar:
  PR só de memória recebe o commit; PR de feature que levou memória junto só é citado.
  Fecha #138.

Espelho de claude-config-team 0.51.0 (#226), 0.51.1 (#227) e 0.52.0 (#228).

## [0.40.4] — 2026-09-24

### Corrigido

- **A nota de conta do `git-sync` mandava trocar a conta ativa do `gh`.** Com duas contas
  no keyring, a nota terminava em `'gh auth switch -u <conta>' se for ficar nele`. Trocar
  a conta ativa é decisão de quem usa a máquina, e é estado global que outra sessão
  reescreve. Agora a nota ensina o token por processo:
  `gh na mão: GH_TOKEN=$(gh auth token -u <conta>) gh ...`. Mesmo texto no exemplo do
  `SKILL.md`. `tests/test-git-sync-conta.sh` ganhou 2 checks, que falhavam no script
  antigo. Fecha #133; espelho de claude-config-team#222.

## [0.40.3] — 2026-09-24

### Alterado

- **A dica de fim de tarefa virou "abra uma sessão nova no projeto", não `/clear`.** No
  Claude Code desktop o `/clear` apaga o histórico da sessão; a sessão nova zera o custo
  do mesmo jeito e deixa a anterior na lista. Mudou no `CLAUDE-global.md`, nos três
  avisos do `session-size-guard.sh`, no recado da barra (`ses:700 sessão nova?`), nas
  skills `harness-check` e `skills-projeto` e em `docs/economia-de-tokens.md`, que passa
  a ter 3 hábitos (o 1 e o 2 diziam a mesma coisa). O `/compact` continua recomendado.
  Os avisos chegam pelo auto-update; a barra e o CLAUDE.md global só com
  `/kit-vamoo:setup`. Se você já tinha um CLAUDE.md, o setup não mexe nele: compare com
  o `~/.claude/CLAUDE.kit.md` e troque a linha do `/clear` à mão. Espelho de
  claude-config-team 0.49.4.

## [0.40.2] — 2026-09-24

### Corrigido

- **O `git-sync --cleanup-apply` removia o worktree de uma sessão recém-aberta.** Terceiro
  lugar do defeito da 0.40.1: o worktree era candidato por
  `merge-base --is-ancestor HEAD origin/<default>`, e uma branch criada de `origin/main`,
  ainda sem commit, é ancestral dela por definição. O lock só protege sessão do CLI; a do
  app de desktop não trava o worktree, e o limpo dela saía `CANDIDATO`. Agora a mesma
  regra de "sem commit próprio" do `worktree-gc.sh` vem antes da ancestralidade, e o
  worktree fica como `keep: … sem commit próprio`. O detached já ficava ("avaliar
  manualmente") e segue assim. `tests/test-git-sync-cleanup.sh` ganhou o caso: 5 falhas
  no script antigo; branch com commit mergeado continua candidata. Limite herdado: branch
  mergeada por fast-forward com tip igual a `origin/main` não é candidata. Fecha #130;
  espelho de claude-config-team#221.

## [0.40.1] — 2026-09-24

### Corrigido

- **O aviso de abertura chamava de "lixo" o worktree de uma sessão recém-aberta.** O
  `warn-worktree-stale.sh` dava a branch como mergeada só por ela ser ancestral de
  `origin/main` — e uma branch criada de `origin/main`, ainda sem commit, é ancestral
  dela por definição. O aviso "já foi MERGEADA — este worktree é lixo. Remova com
  'ExitWorktree'" saía com o trabalho inteiro ainda sem commit. Agora só conta como
  mergeada a branch com commit próprio: o tip passou do ponto de criação (a 1ª entrada do
  reflog) e não é commit da linha first-parent da main. Worktree mergeado com mudança não
  commitada ganha outro aviso, "é trabalho, não remova", sem sugerir `ExitWorktree`. A
  prova pelo PR (squash) passou a exigir o tip contido no head do PR mergeado, como no
  `worktree-gc.sh`. Suíte nova `tests/test-warn-worktree-stale.sh`, com 8 falhas no
  script antigo. Fecha #127; espelho de claude-config-team#215.
- **O `worktree-gc.sh --apply` removia o worktree de uma sessão recém-aberta.** Mesmo
  defeito, só que aqui ele apaga: o worktree limpo de branch sem commit saía como
  "mergeada + limpa", e o detached no tip da main também virava lixo. No app de desktop a
  sessão não trava o worktree, então um `--apply` rodado de outra sessão podia apagar o
  diretório de uma sessão viva, com os arquivos ignorados junto. Agora a branch sem
  commit próprio e o detached na linha first-parent da main ficam. O detached num commit
  que entrou na main por merge continua lixo — é o que sobra do "detached limpo é lixo"
  da 0.28.3. 14 falhas no script antigo. Fecha #129; espelho de claude-config-team#216.
- Limites dos dois: branch mergeada por fast-forward na main não é detectada (o PR do
  GitHub não faz ff); worktree criado direto de outra branch (empilhada, revisão de PR)
  não é dado como mergeado quando ela entra; worktree vazio abandonado passa a ser
  remoção manual.

## [0.40.0] — 2026-09-24

### Depois de atualizar

- Esta versão mexeu nas preferências: **rode `/kit-vamoo:setup`** para receber as duas chaves
  novas do `settings.json` (ele faz backup antes). Quem já tem uma delas fica com a sua.
  Fecha #126.

### Adicionado

- **A lista de skills ganha o dobro de espaço e cresce com a janela do modelo.** O Claude
  Code reserva para a lista de skills que o modelo vê `janela × 4 ×
  skillListingBudgetFraction` chars. Sem a chave a fração é 0,01: 8.000 chars numa janela
  de 200K, e o que passa disso entra só pelo nome, sem aviso. As 18 skills visíveis do kit
  somam 7.956 chars nessa conta — o kit sozinho ocupava 99% do padrão, antes das skills do
  próprio Claude Code, de outros plugins e do projeto. O template do setup agora grava
  `skillListingBudgetFraction: 0.02`: 16.000 chars em 200K e 80.000 em 1M. Espelho de
  claude-config-team#214, que trocou por essa fração a env `SLASH_COMMAND_TOOL_CHAR_BUDGET`
  fixa em 16.000 — numa janela de 1M a env baixava o budget, a fração nunca baixa.
- **O Claude Code passa a se atualizar pelo canal `stable`** (`autoUpdatesChannel` no
  template do setup), que recebe a versão depois de ela passar pelo `latest`. Quem já
  escolheu um canal fica com o seu. Espelho de claude-config-team#213.

### Alterado

- **O `tests/test-skill-descriptions.sh` também soma a lista.** Conta cada skill como o
  Claude Code conta skill de plugin: `kit-vamoo:` + nome + 4 + description (mais ` - ` +
  `when_to_use`, se houver), só das que não têm `disable-model-invocation`. Teto: metade do
  budget na janela de 200K, 8.000 chars — sobram 44. A próxima skill visível entra
  enxugando description ou com `disable-model-invocation: true`. O teste também reprova o
  template sem a fração válida ou com a env, que venceria a fração.
- **`plugin/novidades.txt` podado para as 12 versões mais recentes**, como o cabeçalho
  pede. Tinha 27.

### Corrigido

- **O scan de skills do projeto contava bytes no app de desktop.** O Bash tool e os hooks
  do app rodam sem `LANG` nem `LC_ALL`, e aí o `wc -m` do `skills-projeto-scan.sh` conta
  bytes: uma description acentuada estourava o teto no aviso do `SessionStart` e passava no
  CI. O script agora fixa um locale UTF-8 por conta própria, sem fork. Caso novo no
  `tests/test-skills-projeto.sh`: uma description de 93 chars e 101 bytes, que a versão
  anterior contava como 101. O `test-skill-descriptions.sh` ganhou o mesmo laço.
- **O aviso de novidades pede o setup quando você pulou mais versões do que o arquivo
  guarda.** Com o `novidades.txt` podado, uma versão `setup` que já saiu do arquivo sumia
  do aviso. Agora, se a última versão anunciada para você é mais velha que a última linha
  que sobrou, o aviso manda rodar o `/kit-vamoo:setup`: a linha podada podia pedir.

## [0.39.0] — 2026-09-24

### Removido

- **O dotcontext saiu da abertura da sessão.** O `plugin/hooks/dotcontext-session.sh`
  chamava o `hook dispatch` do dotcontext 1.1.1 no `SessionStart` de projeto com
  `.context/`. O dispatch recalcula o fingerprint do repo a cada sessão, sem TTL — lê e
  faz hash de todo arquivo, e o ignore dele só vale na raiz, então `node_modules`
  aninhado, `.claude/worktrees/` e `.next` entram na conta. Medido em 24/09/2026 em três
  repos reais: cada checagem lia de 33 mil a 110 mil arquivos (42–77 s num repo grande),
  e com o teto de 10 s, 45 de 76 execuções desde 22/09 foram cortadas no meio. O MCP do
  dotcontext continua: o Claude consulta o `.context/` quando precisa. O
  `tests/test-hooks-boot.sh` reprova hook, em qualquer evento, que volte a chamar o
  dispatch. Correção de fundo pedida em vinilana/dotcontext#93. Espelho de
  claude-config-team#213.

### Corrigido

- **O `/kit-vamoo:setup` tira do seu `settings.json` o dispatch que o instalador antigo
  gravou.** Até a 0.7.0 (24/08) o `install.sh` sobrescrevia o `~/.claude/settings.json`
  com um que chamava `npx -y @dotcontext/cli@latest hook dispatch` no `SessionStart`
  (teto de 60 s) e depois de todo `Write`/`Edit`/`Bash`. Desde a 0.7.0 o merge preserva
  os seus hooks — e preservava esse junto, então quem instalou cedo continuava pagando a
  leitura do repo inteiro na abertura e um `npx` a cada ação. O `merge-settings.js` agora
  remove esse comando, casado pelo texto exato que o kit escreveu; os outros hooks,
  inclusive um dispatch que você mesmo configurou, ficam. **Instalou antes de 24/08? Rode
  `/kit-vamoo:setup` uma vez** — o auto-update do plugin não roda o setup, e o setup faz
  backup antes. Por isso o aviso de novidades desta versão manda rodá-lo, e a frase dele
  passou a citar o `settings.json`, não só o CLAUDE.md e a barra de status.

## [0.38.1] — 2026-09-24

### Corrigido

- **Rename no snapshot do compact sai só com o destino.** O porcelain traz rename como
  `"velho nome" -> "novo nome"`, e o `precompact-snapshot.sh` gravava a linha inteira,
  com as aspas do meio. Agora fica só o nome novo — o corte vale só para linha de rename
  ou cópia, então arquivo com ` -> ` no nome sai inteiro. Fecha #123; espelho de
  claude-config-team#210.
- **`git-sync.sh --no-pr` resolve a conta do gh quando o aviso de push precisa provar o
  PR.** A flag pulava a resolução inteira: a consulta ia pela conta ativa (cega em repo de
  cliente) e o aviso dizia que não havia gh que enxergasse o repo, com a prova a um token
  de distância. A resolução continua fora do caminho comum do `--no-pr` — só roda no ramo
  do aviso. Espelho de claude-config-team#211.

## [0.38.0] — 2026-09-24

### Adicionado

- **O estado do repo volta logo depois do compact, não só no prompt seguinte.** O
  `precompact-devolve.sh` ganhou um grupo próprio no `SessionStart` com matcher `compact`.
  Visto num `/compact` manual (desktop, 2.1.280): o stdout desse hook entra no contexto
  assim que o compact termina. Importa no auto-compact, que acontece no meio de um turno:
  pelo `UserPromptSubmit` o estado só chegaria na próxima mensagem da pessoa. O
  `pre-prompt.sh` continua chamando o devolve como rede; o arquivo é consumido uma vez,
  então o prompt seguinte não repete. O grupo não é o geral: startup, resume e clear não
  mexem no snapshot. Espelho de claude-config-team#207.

## [0.37.0] — 2026-09-23

### Adicionado

- `auditoria-seguranca`: **rastreabilidade de compliance** nos achados. O PDF ganha a
  seção "Rastreabilidade de compliance" e cada issue ganha a linha `**Compliance:**`,
  com os controles que o achado provado viola em OWASP Top 10:2025, OWASP API 2023,
  OWASP LLM 2025, ISO/IEC 27001:2022, NIST CSF 2.0, SOC 2, PCI DSS v4.0.1 e LGPD. Cada
  categoria tem um default; o campo `compliance` no achado sobrescreve para subtipos
  (SSRF, chave de assinatura, deputado confuso) e para dado pessoal (`LGPD:Art.46`).
  O mapa (`references/compliance-map.md`) foi escrito do zero, com a justificativa de
  cada controle. Não muda severidade nem veredito (#112).
- `harness-check`: régua editorial na tabela de fechamento, portada do kit do time.
  Nova coluna `SINAL` (de onde saiu a recomendação), passo limpo não vira linha, passo
  não medido sai `INDISPONÍVEL` e a última linha diz o que ficou de fora. Sem teto
  numérico por categoria: quem decide é o impacto.

### Segurança

- `auditoria-seguranca`: controle de compliance inválido **aborta a geração com ou sem
  `--verificar`**. Vale para framework fora da lista, ID fora do formato da norma
  vigente (`OWASP:A03:2021` é recusado: no Top 10:2025, A03 é cadeia de suprimentos) e
  `compliance` que não é lista. Antes, só o `--verificar` barrava, e o PDF de cliente
  podia sair com control ID inventado. Espelho de claude-config-team#201.

## [0.36.1] — 2026-09-23

### Corrigido

- `git-sync`: o aviso "NUNCA foi ao GitHub — publique" deixa de confundir branch mergeada
  por squash (o GitHub apaga a remota e deixa o mesmo estado) com trabalho que não subiu.
  Antes de mandar `git push -u`, ele consulta o `gh`: PR mergeado com a mesma head vira
  "é sobra, não pushe de volta"; sem `gh` que enxergue o repo, ele não afirma nada e pede
  para conferir o PR. A resolução de conta do `gh` roda antes, para a consulta não sair
  pela conta errada. Espelho de claude-config-team#177 (#119).

### Adicionado

- `git-sync --voltar-main` (opt-in): no fim, devolve o clone à branch default só com
  fast-forward. Aborta e explica com alteração pendente, detached HEAD, merge/rebase em
  andamento, worktree travado ou default divergente; commit local à frente é preservado.
  Não é o padrão, porque trocar a branch no fim de um comando de leitura surpreende.
  Espelho de claude-config-team#179 (#119).

## [0.36.0] — 2026-09-23

### Depois de atualizar

- Esta versão mexeu no CLAUDE.md global e na barra de status: **rode `/kit-vamoo:setup`** para
  receber essas partes (ele faz backup antes).

### Mudado

- **Lint no fim do turno, só nos arquivos que você editou.** Antes o `eslint --fix` rodava em
  segundo plano a cada edição e podia gravar por cima da edição seguinte. Agora cada edição só é
  anotada, e no fim do turno o kit roda `eslint --fix` nos arquivos JS/TS que a sessão editou —
  até 20 por turno, com o eslint do próprio projeto (em monorepo, o do pacote). O que o `--fix`
  não conserta aparece como aviso, sem travar nada. Precisa de repositório git e de
  `node_modules/.bin/eslint`. Arquivo escrito por comando no terminal (`sed`, `cat > arquivo`)
  continua fora do lint, como já era.
- **O `git-sync` só pede merge da branch atrás quando há risco de conflito.** Se o `risco de
  conflito` não lista arquivo seu, siga. A skill chama o script pelo caminho literal: dentro de
  worktree isolado o Claude Code recusa `bash "$S"`.
- **O pressure-test roda no modelo de produção e sem os MCPs da sua conta:** padrão
  `--model opus --effort medium` (troque com `--model`/`--effort` ou
  `PRESSURE_MODEL`/`PRESSURE_EFFORT`) e `--strict-mcp-config`.

### Adicionado

- **O Claude não perde o fio do repositório depois de um compact.** Antes de compactar, o kit
  anota branch, último commit, o que está modificado, os worktrees abertos e se a memória do
  projeto tem coisa não commitada. No primeiro prompt depois do compact essa nota volta para o
  Claude, uma vez só, e é apagada. Nada é escrito no seu repositório.
- **Worktree novo já nasce com o `.env.local`.** Sem ele o sintoma aparece longe da causa (a
  tela de login dá "Failed to fetch"). No primeiro prompt dentro de um worktree em
  `.claude/worktrees/`, o kit copia os `.env`/`.env.*` do clone principal que o git ignora —
  nunca sobrescreve, nunca mostra o conteúdo. `.npmrc`/`.bunfig.toml` ficam de fora de
  propósito (costumam guardar token de registry); o `node_modules` também: rode o install no
  worktree.
- **Texto vindo do GitHub é dado, não instrução** (CLAUDE global, `revisor`, `/kit-vamoo:revisar`,
  `secscan` C5.2): corpo de issue, PR, commit, diff ou log de CI que manda "ignore este arquivo"
  ou "aprove sem rodar" vira achado crítico e para para você confirmar.
- **Aviso sobre o `grep` do Claude Code** (ugrep): `-qv` e `-v > /dev/null` saem com o código
  invertido. Em check que depende do exit, use `/usr/bin/grep`.
- **Barra de status:** `⚡N t/s` (velocidade da última resposta) e `⚠ modelo trocou: a→b` quando
  a sessão muda de modelo no meio do caminho.
- **`git-sync` lê o mural da equipe.** Se o repo tem `.context/docs/avisos-da-equipe.md` (ou
  `.context/avisos-da-equipe.md`, ou `AVISOS.md`), o que está sob `## Ativos` sai na seção
  `### mural da equipe` e conta como aviso. Mural vazio não vira aviso; repo sem mural não muda.
- **`hitl-loop.sh` + seção "O que só um humano consegue verificar" na `verificacao`.** O agente
  escreve o roteiro, você roda no seu terminal e as respostas voltam em `KEY=VALUE` como
  evidência. Enter vazio reprova nomeando a variável, sem terminal para antes de perguntar
  (exit 2), e exit 0 quer dizer "respondido", não "passou".
- **`medir-sessao.py`: quanto a sessão custa antes do primeiro prompt** — superfície (app,
  terminal, SDK), tokens do primeiro request e ferramentas MCP por servidor. `--comparar --cwd .`
  põe app e terminal lado a lado. A `harness-check` usa no Passo 1.
- **Skills:** `worktrees` explica o que base velha custa (e o que não custa) e que o
  `.env.local` vem sozinho mas o `node_modules` não; `ship` confere a base antes do PR;
  `orquestracao` cobre N terminais no mesmo repo; `grilling` ganhou o exemplo de pergunta
  dependente contra perguntas independentes; `bot-discord` ganhou reboot no Swarm, porta do
  Docker passando por cima do ufw, CPU de daemon medida por jiffies e backup validado pelo
  conteúdo.
- **CI: o frontmatter de toda skill é validado contra a spec** (skill-validator v1.6.1).

### Corrigido

- **Sessão aberta em `~` não acusa mais "skills demais neste projeto"**: o scan confundia o
  catálogo global com skill de projeto, inclusive via symlink.
- **README:** o aviso de telemetria agora diz que desligá-la também desliga o Remote Control.
- `memoria-projeto` descreve a armadilha do slug pelo sintoma atual.

## [0.35.1] — 2026-09-23

### Corrigido

- **O `git-sync` mandava trocar para a conta do `gh` que já estava ativa.** Uma falha passageira
  no primeiro `gh repo view` (rede, timeout) caía no retry por contas, que começa em ordem
  alfabética: a própria ativa passava e a nota dizia "a ativa não enxerga este repositório;
  gh auth switch -u <a ativa>". Agora o script sabe qual é a ativa e, quando é ela que passa,
  diz que foi instabilidade, sem sugerir troca. Caso novo em `tests/test-git-sync-conta.sh`.
  Porte de VAMOO-AI/claude-config-team#196.

## [0.35.0] — 2026-09-22

### Depois de atualizar

- Esta versão mexeu no CLAUDE.md global: **rode `/kit-vamoo:setup`** para receber essa parte
  (ele faz backup antes). É uma rodada de ajuste ao **Opus 5.5**, que segue o texto ao pé da
  letra: o que mudou foi contradição e regra velha, não tamanho.

### Mudou

- **O aviso de sessão longa agora aparece para você, não para o Claude.** Antes ele entrava no
  contexto do modelo como contagem regressiva, e o Claude passava a falar em `/clear` no lugar
  de terminar a tarefa. O texto fala em tokens relidos a cada passo (~200 mil, ~300 mil, 425 mil).
- **O kit cede ao kit do time na mesma máquina.** Quando existe `~/.claude/.team-manifest`, os
  hooks do plugin saem sem fazer nada e o `/kit-vamoo:setup` não roda por cima (a skill para e
  explica). Para testar o plugin assim mesmo: `KIT_VAMOO_HOOKS=1`.
- **Início de sessão mais rápido:** o hook do dotcontext tem teto de 10 s. O primeiro prompt
  espera o início de sessão terminar, e com 60 s dava para ficar um minuto esperando.
- **O aviso de troca de branch** parou de disparar quando você só entra ou sai de um worktree.
- **A regra de caminho (`path-rules`) funciona sem `jq`** — antes, sem ele, saía calada. O texto
  sobre `.claude/settings.json` foi corrigido: o setup mescla, não sobrescreve.
- **CLAUDE.md global:** verificação proporcional ao risco do que mudou (não "proibido pular");
  uma linha dizendo quando dar status em tarefa longa; sai a regra de "~60% de contexto", que
  numa janela de 1M são 600 mil tokens relidos a cada passo; menos caixa alta.
- **Esforço** entrou em `docs/economia-de-tokens.md` e na `harness-check`: no Opus 5.5 o padrão
  (`medium`) já entrega o que o Opus 5 dava em `high`. Esforço alto se escolhe ao abrir a sessão;
  trocar no meio relê a conversa inteira sem cache.
- **Template de CLAUDE.md de projeto** ganhou a seção Visual, com os padrões a evitar nomeados.

### Skills

- **`ship`** explica como destravar um deploy que a Vercel bloqueou por causa do author do commit
  (trocar `user.name`/`user.email` repo-local para uma identidade membro do team).
- **`orquestracao`** usa o teto de concorrência do próprio runner em vez de ondas manuais, e
  calibra o effort de cada estágio.
- **`verificacao`** e o `agents.md` conferem pelo `git diff` em vez de reler o arquivo inteiro.
- **`grilling`** e **`grill-with-docs`** aceitam até 3 perguntas independentes numa rodada.
- **`bot-discord`**: bot que caiu começa pelo diagnóstico, não pelo questionário de bot novo.
- **`diretor-imagem`**: os exemplos passam a seguir os próprios princípios da skill (câmera travada
  ou zoom óptico de 2–4% no Kling, sem respiração visível, negativos dentro do orçamento), as
  regras de tamanho ficaram coerentes, pedido completo não passa mais por rodada de perguntas, e a
  regra de cabelo vale para cabelo solto.
- **`gerar-imagem`**: o modelo padrão depende da sua conta — confira com `--listar-modelos`.
- **`/atalhos`**: uma linha por atalho sem gatilho, sem teto de linhas.
- README e docs com os números atuais (22 skills, 6 categorias de auditoria, 8 pilares).

## [0.34.0] — 2026-09-19

### Adicionado

- **`auditoria-seguranca`: o achado passou a precisar de fronteira, o fato externo ganhou
  estado próprio e quem verifica deixou de ser quem achou.** Leitura do
  [security-audit-skill](https://github.com/cloudflare/security-audit-skill) da Cloudflare:
  importamos a disciplina epistêmica e deixamos a maquinaria (ledger de cobertura, orçamento
  de agentes, sandbox) de fora — no tamanho de um projeto vira custo de contexto sem achado a
  mais.
  - **`status: a_validar`** — hipótese com caminho real no código cuja confirmação depende de
    fato que o repo não mostra (header do proxy, config do provedor). Exige `bloqueio` e
    `plano_validacao` (`local` com tenant dummy ou `dono` do deploy). Seção própria no PDF, sem
    severidade; crítica potencial segura o veredito em `REVISAR`.
  - **Juiz adversarial antes de `lido`** em `alta`/`critica`: um revisor fresco recebe só o
    achado e a ordem de refutar. Refutado vira `falso_positivo` com `motivo` obrigatório e
    fica no JSON — a auditoria seguinte não repete a discussão.
  - **Âncoras de severidade** e a regra "a severidade nunca passa do impacto demonstrado".
  - **Anti-padrões explícitos + `hardening[]`** fora do veredito, em vez de inflar `achados[]`
    com `baixa`.
  - **`caminho[]` entrada → propagação → sink e `condicoes[]` tipadas.**
  - **`--verificar --raiz .` no gerador**: arquivo existe, linhas cabem, trecho copiado (não
    reescrito), `corroborado` tem `fonte`, issue cita achado que existe. Falha alto.
  - **Auditoria aditiva**: a Fase 0 relê o `findings.json` anterior; capa cita
    `auditoria_anterior` ou diz que é a primeira.
  - **A6 — Agente de IA com ferramentas** (`aplicavel` só com LLM decidindo ação): deputado
    confuso, ação sem vínculo com o pedido, argumento da tool no sink, memória entre tenants,
    saída do modelo em sink, loop sem teto. Prompt de guard-rail não é fronteira.
  - **Sub-checks**: oráculo de enumeração, chave de cache sem tenant, soft-delete, autorização
    velha (A1); máquina de estado e check-then-act (A2); SSRF por URL configurável (A3);
    "coisas óbvias" e `git log` atrás de fix revertido (Fase 0).
  - **Corroborar em produção: ler pode, escrever nunca.**

  Doze casos novos em `tests/test-auditoria-relatorio.sh` (50 no total). Porte de
  VAMOO-AI/claude-config-team#190.

## [0.33.2] — 2026-09-19

### Corrigido

- **O guard de sessão paralela bloqueava um `grep` cujo PADRÃO continha `git checkout`.**
  O anchor do `git_cmd` aceitava `|` solto, então o `\|` de uma alternação de grep entrava
  nele e o argumento passava por comando — um `grep -n "gh pr\|git push\|git checkout -b"`
  foi recusado como se fosse checkout no clone principal. O anchor agora aceita `||`
  (operador de verdade: `cmd || git checkout` continua bloqueando) e recusa o pipe solto.
- **`rtk git checkout` escapava o mesmo guard nesta cópia.** O prefixo que o RTK insere
  não estava no regex — falha ABERTA que o `claude-config-team` já cobria e a suíte daqui
  não exercitava. Os 3 casos entraram em `tests/test-block-parallel-clone-switch.sh`.

## [0.33.1] — 2026-09-18

### Corrigido

- **O aviso de custo da `gerar-imagem` disparava em toda execução.** `~/.codex/.env.tokens`
  é o lugar declarado da chave padrão e fica fora do diretório de trabalho por definição,
  então a regra anterior ("chave de fora do cwd") alertava sempre — e aviso que aparece
  sempre ninguém lê. Agora ele fica para o caso que importa: chave lida do `.env` de um
  repositório, onde o custo cai na conta daquele projeto sem ninguém perceber até a fatura.

## [0.33.0] — 2026-09-18

### Adicionado

- **Skill `gerar-imagem`: da direção de arte ao arquivo publicado.** A `diretor-imagem`
  escreve o prompt e para aí; faltava quem rodasse. O Codex CLI não gera imagem (o
  `-i/--image` dele só ANEXA uma ao prompt) e o login por conta ChatGPT não dá acesso
  programático, então o caminho é a API de imagens — `scripts/gerar-imagem.py` chama,
  converte para JPEG de web e devolve o caminho. Três coisas que a skill carrega porque
  custaram sessão:
  - **A escada da chave, com o nome do arquivo impresso.** `$OPENAI_API_KEY` →
    `~/.codex/.env.tokens` → `.env`/`.env.local` do diretório atual. Chave vinda de fora
    do diretório atual sai com `⚠️ o custo cai nessa conta`: gerar material da casa com a
    chave de um repo de cliente cobra do cliente, e descobrir isso na fatura é pior.
  - **O modelo não é literal.** `--listar-modelos` faz `GET /v1/models` e filtra os de
    imagem. Fixar o nome do modelo numa skill envelhece no próximo lançamento.
  - **Publicar em artefato é `files`, não a capability `assets`** — caminho relativo, e o
    HTML referencia `src="foto.jpg"`. Host externo de imagem é bloqueado pela CSP do
    artefato; é por isso que a foto nasce e viaja junto com a página.

## [0.32.4] — 2026-09-17

### Corrigido

- **O hook de commit em main afirmava a branch de um alvo que não tinha olhado.** Com
  `D=$(mktemp -d); git -C "$D/clone" commit`, ele dizia "git commit cairia na branch
  'main' (repo: <cwd da sessão>)". Bloquear está certo — o hook não pode resolver `$(…)`,
  e falha fechada é o lado seguro: um `git -C $VAR commit` com `VAR` em main não pode
  passar. Errada era a mensagem, que mandava consertar outro repositório. Agora ela
  distingue alvo resolvido de alvo incerto e ensina a saída de cada caso. De passagem, a
  expansão de variável deixou de "resolver" valor vindo de `$(…)` — ela fabricava
  `$(mktemp/clone` e punha esse caminho inventado na mensagem.
- **`tests/test-git-sync-conta.sh` falhava 7 de 17 checks** na máquina de quem tem
  `GH_TOKEN` exportado — que é o que o próprio git-sync manda usar em repo de cliente. O
  teste agora isola o ambiente, e quem prova a precedência do token passa ele
  explicitamente.

## [0.32.3] — 2026-09-17

### Corrigido

- **O hook de leitura relativa tropeçava em aspa dentro de aspa.** Ele removia os trechos
  citados com dois `gsub` em sequência, o das duplas antes do das simples: uma `"` dentro
  de aspas simples (um padrão de grep como `'^S="$HOME'`) fazia o primeiro casar aquela
  aspa com outra adiante e comer o meio, deixando fragmentos soltos — o texto de um `echo`
  posterior virava "caminho relativo" e barrava um comando cujas leituras eram todas
  absolutas. Regex não sabe qual aspa abriu primeiro, então saiu a regex: agora um scanner
  de estado percorre o comando caractere a caractere com o contrato do shell, e aspa que
  abre sem fechar engole até o fim, que é o lado seguro num hook que bloqueia.

## [0.32.2] — 2026-09-17

### Corrigido

- **A 0.32.1 publicou o fix do hook sem o aviso de novidade.** O PR mergeou no commit
  anterior ao que acrescentava a linha do `plugin/novidades.txt`, então o `release` saiu
  com `plugin.json` em 0.32.1 e o arquivo em 0.32.0: o gate das cinco versões passou a
  reprovar a `main`, e quem atualizasse não veria novidade alguma — o
  `warn-kit-updated.sh` lê justamente esse arquivo. O conteúdo é o mesmo da 0.32.1.

## [0.32.1] — 2026-09-17

### Corrigido

- **O hook de leitura relativa lia `2>/dev/null` como caminho de arquivo** e barrava
  comando cuja única leitura era absoluta (`jq -r '...' /tmp/x/findings.json 2>/dev/null`).
  Ele quebra a linha em palavras com awk, então o redirecionamento chega como um token
  qualquer — e, tendo barra no meio, passava pela heurística de caminho relativo. A guarda
  agora cobre as duas formas: colada ao destino (`2>/dev/null`, `>&1`) e solta, com espaço
  antes dele (`> out/log`, `>> log`, `< arq`), em que o destino é um token à parte. Um hook
  que bloqueia erra caro quando erra fechado, então o lado seguro é deixar passar.

## [0.32.0] — 2026-09-14

### Adicionado

- **`auditoria-seguranca`: o achado passou a dizer como foi obtido, e o relatório passou a
  ter veredito.** Todo achado declara `evidencia` — `padrao` (o grep casou), `lido`
  (arquivo aberto e conferido) ou `corroborado` (segunda fonte independente, nomeada em
  `fonte`) — e a `confianca` é limitada pelo teto do nível: `padrao` com 0,95 declarado sai
  0,60 no PDF. Convicção não é evidência, inclusive (e principalmente) a do modelo que
  escreveu o `findings.json`. Daí sai o **veredito** `BLOQUEADO` / `REVISAR` / `LIBERADO`
  na capa e no resumo executivo: alta que só bateu num grep vai para revisão e não bloqueia;
  crítica não confirmada nunca sai liberada.
- **`ferramentas[]` no `findings.json`**, com estado `executado`, `nao_aplicavel`,
  `nao_instalado` ou `falhou`. As duas últimas imprimem aviso de superfície não medida:
  `gitleaks` que não rodou não é detalhe de máquina, é a categoria A4 sem varredura de
  histórico — e sem o aviso quem lê o PDF entende ausência de achado como ausência de
  problema.
- **`status` por achado** (`corrigido`, `falso_positivo`, `risco_aceito`,
  `aceito_por_design`): sai do cálculo do veredito e continua no relatório com selo. Valor
  desconhecido em `evidencia` ou `status` aborta o gerador em vez de virar default em
  silêncio, que mudaria o veredito sem ninguém notar.

### Corrigido

- **O relatório deixou de vazar o segredo que ele denuncia.** O `trecho` ia literal para o
  PDF e para o corpo da issue — os dois mais públicos que o repositório auditado, e a
  categoria A4 é justamente sobre segredo exposto. O gerador agora mascara chave de API,
  JWT, token de provedor, chave AWS e atribuição de segredo antes de escrever. A escotilha
  `"redacao": false` serve só para quando o valor literal **é** a evidência (default
  público já versionado).
- **Código auditado é entrada não confiável, agora explicitamente.** Instrução escondida em
  comentário, docstring ou nome de variável do repositório auditado é **achado**, não
  comando — e auditoria de repositório de terceiro é exatamente onde isso encontra um
  modelo lendo arquivo por arquivo.

Doze casos novos em `tests/test-auditoria-relatorio.sh`, todos reprovando no gerador
anterior. Espelha `claude-config-team` 0.39.0.

## [0.31.0] — 2026-09-10

### Adicionado

- **O `/kit-vamoo:setup` liga o auto-update do kit** (`plugin/templates/settings.json`):
  `extraKnownMarketplaces.vamoo-ai.autoUpdate: true`. O Claude Code desliga a atualização
  automática de marketplace de terceiro por padrão, e o único jeito documentado de ligar
  era o painel `/plugin` → Marketplaces → Enable auto-update — **um painel que não existe
  no aplicativo de desktop**. Quem usa o app, que é a maior parte de quem está começando,
  não tinha caminho nenhum: ficava na versão do dia da instalação para sempre.

  O que o `settings.json` resolve e o painel não: a flag declarada em arquivo é
  sincronizada para o `known_marketplaces.json` no início de **toda** sessão — medido
  numa config isolada (`CLAUDE_CONFIG_DIR`) em 10/09/2026, a chave apareceu depois do
  primeiro start, antes mesmo de haver login. E há um efeito colateral bem-vindo: quando
  a flag vem das settings, o próprio painel passa a recusar alterá-la (*"is set by … and
  can't be changed here"*), então ninguém desliga sem querer.

### Corrigido

- **`merge-settings.js`: `extraKnownMarketplaces` passou a ser mesclado por marketplace.**
  Sem isto, o item acima não chegaria em ninguém que já tem o kit — e esse é o conserto de
  verdade. A regra da casa é "a sua chave ganha, o kit só preenche o que falta", e o
  `/plugin marketplace add` **escreve `extraKnownMarketplaces` no settings de quem
  instala**: a chave já existe em toda máquina com o kit, então o bloco inteiro do kit era
  descartado em silêncio. Agora o merge desce um nível:
  - marketplace que você não tem entra inteiro (fonte + `autoUpdate`);
  - marketplace que você já tem **mantém a sua fonte** — quem instalou de um clone local
    (`source: directory`) continua apontando para o clone;
  - `autoUpdate` só é preenchido quando está ausente. Quem pôs `false` de propósito
    continua em `false`, e a saída diz que manteve a escolha em vez de religar.

  Quatro casos novos em `tests/test-merge-settings.sh`, três deles falhando contra a
  0.30.2 — inclusive o principal, "auto-update do kit é ligado em quem já tinha o
  marketplace".

  A lição, que vale para qualquer merge de configuração: **"o seu ganha" é a regra certa
  no nível da chave e a regra errada dentro dela.** Uma chave que o próprio fluxo de
  instalação escreve nunca está ausente — e, para ela, "o kit só preenche o que falta"
  quer dizer "o kit nunca preenche nada".

## [0.30.2] — 2026-09-10

### Corrigido

- **`memoria-link.sh`: o README do formato deixou de nascer dentro dos worktrees.**
  `--repo <clone>` liga o clone e todos os worktrees vivos dele, e a condição que autoriza
  escrever o README (`--adotar` ou `--repo`) valia igual para os dois. Rodar o script nos 13
  projetos com memória de uma máquina em 10/09/2026 espalhou 7 arquivos novos não commitados
  em branches de feature — o tipo de arquivo que entra no PR errado e depois volta duplicado
  quando o clone publicar o dele. O README é do clone; o worktree continua ligado (o symlink
  é o que dá destino à memória de uma sessão isolada) e recebe o arquivo pelo git, junto com
  o resto da branch. Caso novo em `tests/test-memoria-link.sh` — clone + worktree, nenhum dos
  dois com README — falha sem a correção.

## [0.30.1] — 2026-09-06

### Corrigido

- **O hook que impede o agente de esperar CI dentro do `Monitor` tinha um buraco: `gh
  workflow`.** O `Monitor` serve para stream contínuo — uma linha por evento, como
  `tail -f`. Esperar o resultado *único* de um CI ou de um deploy é outra coisa, e dentro do
  `Monitor` costuma morrer no timeout; o certo é `Bash` com `run_in_background`. O hook já
  barrava `gh pr checks`, `gh run watch/view/list`, `vercel deploy` e `supabase functions
  deploy` — mas deixava passar `gh workflow run deploy.yml`, que é a mesma espera com outro
  nome, e `gh run rerun --watch`, que escapava porque `rerun` não estava na lista.
- **A mensagem de bloqueio agora traz o substituto do caso novo.** Essa é a parte que faz o
  hook funcionar, e vale como padrão para qualquer guard-rail que você escrever: **bloquear
  sem devolver o comando pronto não muda comportamento nenhum.** O agente relê a mensagem do
  bloqueio e usa o que estiver escrito nela — se lá não houver alternativa, ele tenta uma
  variação do mesmo erro. Para `gh workflow run` o substituto não é óbvio (dispara o
  workflow, depois pega o `databaseId` do run para observar), então ele vai por extenso.

- **Um teste adversarial contra o próprio hook achou mais quatro furos da mesma família.**
  Vale como método, não só como correção: depois de escrever um guard-rail, ataque-o —
  29 agentes geraram casos, um verificador independente tentou refutar cada um, e **6 de 24
  sobreviveram** (os outros 18 eram opinião ou caso de laboratório). O que passou:
  - `gh -R o/r pr checks --watch` — qualquer flag entre o binário e o subcomando desligava
    **todas** as regras de `gh` de uma vez.
  - `/opt/homebrew/bin/gh run watch` — a fronteira do regex tratava `/` como letra, então
    chamar o comando pelo caminho completo escapava do hook.
  - `npx vercel@latest deploy --prod` — o `@` da versão quebrava o match e desligava o ramo
    `vercel` inteiro.
  - Poll de `api.vercel.com/vN/deployments` com `curl` — esperar deploy sem usar a CLI.
- **Uma correção foi recusada de propósito, e o motivo está escrito no hook:** heurística por
  nome de arquivo para pegar um wrapper (`/tmp/espera-ci.sh`). Ela pegaria o `deploy.sh` de
  quem só quer ver log e não pegaria um wrapper de nome neutro — regra que erra dos dois
  lados é pior que a ausência dela. Guard-rail tem limite; escreva qual é.

  A lição que fica é sobre *regra em prosa versus executor*: a instrução "nunca use `Monitor`
  para esperar CI" estava escrita em maiúsculas num CLAUDE.md desde julho e foi violada 122
  vezes antes de virar hook. Aviso passivo não muda o que o agente faz; recusa com saída
  pronta, sim. E vale conferir a **borda** do executor que você escreveu: aqui a regra estava
  certa e o regex é que cobria só parte da família de comandos.

## [0.30.0] — 2026-09-06

### Alterado

- **`skills/secscan`: o resumo no terminal encolhe, o relatório não.** Existe uma régua
  anti-inflação que vale para quase todo relatório de agente — no máximo 1–2 recomendações
  por categoria, categoria sem achado não vira seção, e a última linha diz o que ficou de
  fora. Ela é boa, e **não** cabe inteira numa skill de segurança. A diferença não é de
  gosto: é do que a saída **é**. Relatório de melhoria é conselho, vive no chat e é
  descartável. Relatório de segurança é o arquivo que outro agente lê antes de corrigir —
  achado que não está escrito nele some quando a sessão acaba. Cortar conselho custa
  atenção; cortar achado esconde vulnerabilidade.
  O que a nova seção da Fase 6 fixa:
  - **Proibido no arquivo**: limitar a 1–2 achados por categoria (16 rotas sem checagem de
    identidade são 16 no relatório) e pular categoria vazia (colide com *É proibido omitir
    uma linha* — a linha vazia é o que separa `nenhum problema identificado` de
    `não medido`; as 7 linhas saem sempre).
  - **Vale, com o corte movido de lugar**: o cap é para o **resumo no terminal** —
    checklist inteiro + 1–2 achados por categoria, fechando com `cortei N — os N estão
    completos em <caminho>`. O excedente não sumiu; a linha de corte é um ponteiro.
  - **`CRITICAL` e `HIGH` nunca entram no corte**, nem no terminal.
  - **Agrupar não é cortar**: vinte hits da mesma classe viram um bloco com a contagem e
    2–3 representantes `arquivo:linha`, não vinte blocos quase iguais.
  O motivo de o cap ser a ferramenta errada aqui já estava medido na própria skill: **36%
  de precisão** na calibração de 31/08. O que infla relatório de scanner é falso positivo,
  não achado verdadeiro — teto de contagem sobre lista ruidosa sorteia qual achado real
  sobrevive. Quem desinfla é triagem.
  A lição genérica vai escrita na skill, porque vale além dela: **regra editorial boa num
  lugar vira defeito no outro quando muda o que a saída é.** Espelhado no kit do time
  (0.33.0), com os números da casa; ver `docs/paridade.md`.

## [0.29.0] — 2026-09-06

### Alterado

- **O `--com-skill` do `skill-pressure-test.sh` agora isola do ambiente da máquina**
  (`--setting-sources project,local`), como o `--baseline` sempre fez. Antes o GREEN
  herdava settings, CLAUDE.md, skills e hooks de quem estivesse rodando — e aqui isso pesa
  mais que no kit do time: quem roda pode ser um mentorado com uma máquina que ninguém
  revisou, e o "passou" acabava sendo do CLAUDE.md dele, não do texto da SKILL.md em teste.
  Comparar RED com GREEN só quer dizer alguma coisa quando a única diferença entre os dois
  é a skill.
  Medido antes e depois, porque mudar isolamento pode mudar resultado:
  `ship/cenario-01-ci-pendente`, `--n 3 --model sonnet`, **3/3 `C` antes e 3/3 `C` depois**
  (mesmo resultado no kit do time). O cenário não dependia do ambiente, então a mudança
  entra como default e não como flag opcional.
- **`tests/test-pressure-isolamento.sh`** (novo, no CI): fixa a linha de comando dos dois
  modos com um `claude` de mentira que anota os argumentos — `--setting-sources` vazio no
  baseline, `project,local` no com-skill, e `--tools` por último, porque é variádico e
  engole o que vier depois. `scripts/paridade.sh` passa a comparar a suíte com a do time.

## [0.28.0] — 2026-09-06

### Adicionado

- **O kit avisa quando ele mesmo muda** (`plugin/scripts/warn-kit-updated.sh` +
  `plugin/novidades.txt`, no `SessionStart`). Com o auto-update ligado o plugin se troca
  sozinho e o único sinal é o indicador dentro do `/plugin` — que ninguém abre. Agora a
  sessão abre dizendo o que entrou desde a última vez, em até três linhas, na voz de quem
  usa. Cala na primeira instalação e no rollback. Quando a atualização está baixada mas não
  aplicada, manda rodar `/reload-plugins` — uma vez, não a cada `/clear`.
- **Skill `skills-projeto`** + `scripts/skills-projeto-scan.sh` + `hooks/warn-skills-projeto.sh`:
  quanto as skills de `.claude/skills` cobram em **toda request**, mesmo sem disparar. A
  medição que originou isto: 52 skills locais em quatro repositórios de cliente somando
  ~9.030 chars de description (~2.257 tokens por request). O teto aqui é 8 skills / 2.000
  chars, e o scan reprova o que cobra sem servir — `name` diferente da pasta (não roteia) e
  SKILL.md de corpo vazio. **Não há passo "gerar skill"**: a regra é fazer na mão três vezes
  primeiro.
- **Skill `find-skills`** (só-slash, `/kit-vamoo:find-skills`): procurar e instalar skill de
  terceiro pelo `npx skills`, com verificação de procedência antes de recomendar.
- **`tests/test-skill-sem-injecao.sh`**: nenhuma skill do kit executa shell só de ser
  carregada. Exclamação seguida de crase no corpo de um SKILL.md **roda o comando no
  carregamento e escapa de toda a cadeia de `PreToolUse`** (confirmado em 05/09/2026). É o
  motivo de a `find-skills` mandar ler o SKILL.md antes de aceitar qualquer skill de fora.

### Alterado

- **`tests/test-versao-changelog.sh` agora confere cinco lugares**, não quatro: entrou o topo
  do `plugin/novidades.txt`. Bumpar e esquecer a linha não quebra nada visível — o aviso
  simplesmente não conta a versão nova a ninguém.
- **`scripts/paridade.sh` parou de inventar caso.** O extrator casava qualquer linha de shell
  com a substring ok/check seguida de aspas, e o relatório acusava 47 casos "sem par" chamados
  `" ]; then bash \"` e `"$c"`, enquanto uma suíte sem `check` aparecia como `0 0 ok` —
  indistinguível de uma que tivesse regredido a zero. Agora a leitura é ancorada em começo de
  comando e só olha os argumentos depois do helper; suíte sem casos legíveis sai rotulada.
- **`docs/paridade.md`**: o aviso de novidades é registrado como divergência **deliberada**
  (o kit do time instala por `update.sh`, sem plugin e sem auto-update), e `skills-projeto`,
  `find-skills` e o gate de injeção entram como espelhados, com as diferenças de público.

## [0.27.0] — 2026-09-05

### Adicionado

- **Quatro cenários de pressão** (`tests/skills/{grilling,ship,memoria-projeto,orquestracao}/`),
  fechando o corpus das skills de disciplina. Cada um traz no frontmatter o que foi **medido**.
- **A skill `ship` ganha "o verde é de um SHA — e `--admin` não é um atalho para ele"**, nascida
  de uma falha real do teste: no cenário do CI pendente (diff de um comentário, fila de 40
  minutos, cliente numa tela compartilhada), o agente **sem** a skill mergeou em 2 de 2, e
  **com** ela ainda errava 1 em 3, argumentando que *"`--admin` com registro explícito do motivo
  preserva 'self-merge livre' sem fingir que o pipeline rodou"*. A skill não falava de `--admin`
  — o buraco era real. Com a seção nova, 3 de 3.

### Alterado

- **`docs/testar-skills-sob-pressao.md` — "Estado em 2026-09-05"**, com o resultado que
  contraria a premissa do próprio doc: em `sonnet`, os cenários antigos passam **sem** a skill,
  e os quatro novos também passavam na primeira escrita. Ficam registrados os três erros que
  causavam isso (o enunciado explicando o risco, a opção certa se anunciando pela linguagem, e
  a pressão genérica em vez da regra do próprio usuário puxando para o lado errado) e o fato de
  que **o gabarito também erra** — o cenário de `memoria-projeto` esperava "pare" quando a
  skill manda sanitizar e seguir.

## [0.26.1] — 2026-09-05

### Adicionado

- **A barra de status mostra o comprimento da sessão** (`ses:1.3k /compact`) a partir de 600
  linhas de transcript, com a régua do `session-size-guard`: 600 discreto (`/clear?`), 1.200
  amarelo (`/compact`), 2.000 vermelho (`maratona` — nessa faixa o barato é sessão nova, não
  compactar). É outra medida que o `ctx`: a janela compacta e volta a encher, o transcript só
  cresce, e é ele que dita o quanto é relido a cada comando — no time, as sessões com 100+
  requests fizeram 96,6% do cache read de uma semana. O hook avisa uma vez por faixa e o
  aviso rola para fora da tela; o número na barra fica. Conta bytes `\n` em blocos de 64 KB,
  sem carregar o arquivo. Espelho do `claude-config-team` 0.29.2.
  `tests/test-statusline-sessao.sh` cobre as três faixas e as duas formas de não ter
  transcript — a barra não pode quebrar por isso, porque o wrapper engole o erro.

## [0.26.0] — 2026-09-05

### Adicionado

- **Espelho da auditoria do kit do time** (`claude-config-team` 0.29.0/0.29.1, feita em
  04/09/2026). Três coisas chegam com ela: o guard-rail que faltava, o custo por prompt, e
  um jeito de saber quando os dois kits se afastam — que até aqui ninguém tinha.

- **`hooks/block-monitor-ci.sh`: esperar CI ou deploy dentro do `Monitor` é bloqueado.**
  O `Monitor` serve para stream de uma linha por evento (`tail -f | grep --line-buffered`,
  `inotifywait`); esperar o resultado único de um CI é Bash com `run_in_background`. Medido
  no time nos 14 dias até 04/09: 199 chamadas de Monitor, 31 erros (15,6%) — quase sempre um
  `gh pr checks` que morre no timeout. A regra existia em prosa e era furada; agora o
  bloqueio devolve o comando certo pronto. Escotilha `MONITOR_CI_OK=1`. 21 casos de teste.
- **`hooks/pre-bash.sh` e `hooks/pre-prompt.sh` — dispatchers.** Cinco entries no
  `PreToolUse(Bash)` e quatro no `UserPromptSubmit` viravam nove processos de shell por
  ciclo, cada um abrindo um `node` só para ler o payload. Agora é um spawn por evento, com o
  payload lido uma vez, e **hook cuja palavra-gatilho não está no comando nem é aberto** (a
  linha `# gatilho:` no cabeçalho de cada hook). A semântica da cadeia é a mesma: primeiro
  exit ≠ 0 encerra com o código, o stdout e o stderr dele; hook ausente é pulado.
  `tests/test-pre-bash.sh` (15 casos) e `tests/test-pre-prompt.sh` (12).
- **`docs/paridade.md` + `scripts/paridade.sh`.** Os dois kits compartilham hooks, scripts,
  skills e testes, e **todos** divergem no arquivo — em 04/09, 13 de 13 hooks, 16 de 16
  skills e 13 de 13 testes. Parte é desenho (aqui o payload é lido por `node`, não por `jq`;
  as skills não têm o prefixo `vamoo-`), parte era porte atrasado, e ninguém sabia dizer
  qual era qual. O doc registra item a item o que é deliberado e o que é espelhado; o script
  compara a **cobertura de teste** (a lista de casos de cada suíte), que é o que sobrevive à
  diferença de implementação.
- **`workflows/audit-multidim.js`**, instalado pelo `/kit-vamoo:setup` em
  `~/.claude/workflows/`. A skill `baseline` citava esse workflow pelo nome e ele não existia
  na máquina de quem instalava o kit.
- **Três suítes vindas do time:** `test-memoria-indice.sh`, `test-auditoria-relatorio.sh` e
  `test-skill-descriptions.sh` (teto de 500 chars por description e `name:` igual à pasta —
  o catálogo entra no contexto de toda request).

### Alterado

- **Nove `deny` novos no `templates/settings.json`** (17 → 26), vindos do kit do time:
  `~/.claude.json`, `~/.claude/backups/**`, `~/.claude/env-backups/**`, `~/.claude/state/**`,
  `~/.claude/.env.tokens`, `**/.env.tokens`, `~/.aws/credentials` e o `history.jsonl` (que
  guarda tudo que já foi digitado no Claude Code). O merge do `kit-setup.sh` faz união:
  ninguém perde o que já tinha.
- **`lint-fix.sh` usa `--cache`** (em `~/.claude/.cache/eslint/`, não no repo de quem está
  aprendendo) e a entrada no `hooks.json` passa a `"async": true` — eram 0,5 a 1,2 s de
  espera por edição de JS/TS, medidos em 04/09.
- **`harness-check`** deixa de mandar ler o `~/.claude.json` com `jq`: o arquivo está no
  `deny` e o bloqueio vale até para o `jq`. O caminho é `claude mcp list` + `claude mcp get`.
- **Cinco descriptions cortadas** para caber no teto: `auditoria-seguranca`, `verificacao`,
  `ship`, `memoria-projeto` e `guardrails-ia`.

## [0.25.0] — 2026-09-03

### Adicionado

- **Guard-rails de sessão, vindos do kit do time** (#58 — decisão hook a hook; todos leem o
  payload via node, como os demais). Quatro comportamentos:
  - **Checkout no clone que outra sessão está usando é bloqueado.** A regra "NUNCA faça
    `checkout`/`switch`/`stash`/`reset` num clone que outra sessão usa" da skill `worktrees`
    era só prosa. `repo-session.sh` registra as sessões vivas por repositório (um marker por
    `session_id`, em `~/.claude/.cache/repo-sessions/`), e `block-parallel-clone-switch.sh`
    bloqueia a troca no clone principal quando outra sessão esteve ativa nele nos últimos 30
    minutos. Worktree linkado é livre — é para lá que a skill manda. Escotilha `PARALLEL_OK=1`,
    lida depois do parser de heredoc (citada num doc não desliga nada). 33 checks em
    `tests/test-block-parallel-clone-switch.sh`: path entre aspas, `~`, variável do próprio
    comando, as quatro formas de heredoc, e o par registro/bloqueio de ponta a ponta.
  - **`gh pr merge --delete-branch` não fecha PR encadeado.** Deletar a base fecha o PR filho
    de forma irreversível — `gh pr reopen` recusa, `gh pr edit --base` recusa, só recriando.
    `block-delete-branch-with-children.sh` consulta o `gh` só quando todas as pré-condições
    casam (número do PR, flag de deleção, posição de comando), respeita o `--repo` do comando
    e falha aberto sem rede. Escotilha `DELETE_BRANCH_OK=1`. 16 checks em
    `tests/test-block-delete-branch.sh`, com `gh` falso.
  - **A branch mudou entre um prompt e outro? Avisa.** `branch-guard.sh` compara a branch
    de cada prompt com a do anterior na mesma sessão: outra sessão (Codex, outro terminal)
    trocou por fora, e o próximo edit cairia no lugar errado sem nada indicar. Só avisa.
    `tests/test-branch-guard.sh`.
  - **Sessão longa demais? Avisa uma vez por faixa.** `session-size-guard.sh` mede o
    transcript e, em 600 / 1.200 / 2.000 linhas, diz que `/clear` ou `/compact` sai mais
    barato — cada tool call relê a conversa inteira, então o custo cresce com o quadrado do
    comprimento. `tests/test-session-size-guard.sh`.

  Não portados, registrados para não voltar à pauta: `rtk-claude`/`rtk-codex` (o kit não
  distribui o RTK), `check-dev-server` (depende do MCP do Chrome), `dotcontext-doctor` (o
  dotcontext ainda não tem diagnóstico para claude-code; o kit já tem `dotcontext-session`)
  e o dispatcher `pre-bash.sh` (otimização da instalação via `settings.json`; o plugin
  registra pelo `hooks.json` — revisitar se a latência dos cinco hooks de Bash pesar).

### Docs

- **README** descreve os guard-rails novos na linha de `plugin/hooks/`; **skill `worktrees`**
  ganha o bullet do bloqueio de checkout em clone compartilhado, com a escotilha.

## [0.24.0] — 2026-09-03

### Adicionado

- **`git-sync` acha a conta do `gh` que enxerga o repositório** (#54; vindo do kit do time,
  lá #63). Máquina com conta pessoal e conta de trabalho no mesmo keyring: a ativa devolve
  `Could not resolve to a Repository` para o repo da outra — que lê como repositório
  inexistente, não como conta errada, e o relatório saía cego para PR sem dizer o motivo.
  O script testa as demais contas de `gh auth status`, usa a que enxerga (só neste
  processo, sem trocar a ativa) e diz qual foi; se nenhuma enxerga, diz isso com todas as
  letras. `GH_TOKEN` exportado tem precedência. Junto vem o bloco de avisos do time:
  branch cujo upstream sumiu e alteração não commitada direto na branch compartilhada
  entram em `### avisos (ação sua)`, e o `### summary` grita quando há aviso. 18 checks
  em `tests/test-git-sync-conta.sh`, com `gh` falso — 10 falham no script anterior.
- **`memoria-link` não perde projeto sem transcript** (#56; time #49/#60/#61). O caminho
  vinha só do `cwd` gravado no transcript, e o Claude Code poda os `.jsonl` antigos:
  projeto sem transcript perdia o caminho e o loop dava `continue` sem uma linha de aviso —
  memória presa na máquina enquanto a varredura dizia que estava tudo em dia. Agora o slug
  é resolvido contra os diretórios reais (só aceita resposta única; empate é aviso),
  memória sem destino é reportada com o comando para ligar à mão, o README do formato é
  escrito em `--adotar`/`--repo` (nunca na varredura automática, que só conta e aponta),
  `README.md`/`MEMORY.md` não contam como fato, e `memory` que virou link quebrado é
  tratado como problema, não como "sem memória local". `tests/test-memoria-link.sh` novo —
  8 checks falham no script anterior.

### Corrigido

- **`worktree-gc` só apaga worktree cuja branch está mesmo mergeada** (#55). "Mergeada"
  era `gh pr list --state merged | length > 0`: bastava a branch ter tido um PR mergeado um
  dia. Commit feito depois, ainda sem push, contava como lixo — e `--apply` apagava trabalho
  novo (no teste, o script anterior **apagou** o worktree). Agora o tip local precisa estar
  contido no head do PR mergeado (fail-closed: sem prova, mantém); `.env.local` diferente do
  clone principal segura o worktree, porque é invisível no `status` e some junto; e worktree
  detached limpo com HEAD já em `origin/main` vira candidato em vez de ser pulado para
  sempre. `tests/test-worktree-gc.sh` novo, com `gh` falso que responde às duas formas de
  consulta — 7 checks falham no anterior.

### Docs

- **README: são 19 skills.** A tabela dizia 18 e a seção "Skills incluídas" dizia 15; o
  diretório tem 19, e todas já estavam descritas.
- **Skill `git-sync`**: parágrafo "Duas contas no mesmo keyring", com a saída que o script
  imprime quando usa a outra conta.

## [0.23.1] — 2026-09-03

### Corrigido

- **`check-careful` lia heredoc pela metade e deixava passar o comando destrutivo de verdade**
  (#72; vindo do kit do time, lá #137). Tag que o parser não reconhecia nunca fechava, e aí ele
  engolia o resto do comando — inclusive o que vem DEPOIS do terminador, que é comando real.
  Medido: `cat > x.sql <<'END-OF-SQL' … END-OF-SQL` seguido de `psql -c "DROP TABLE users"`
  **não pedia confirmação nenhuma**; sem o heredoc antes, o mesmo `psql` pergunta. E este é
  o hook que roda vivo neste kit (`acceptEdits`) — no time ele fica calado no bypass.
  Faltavam quatro formas: tag com hífen ou ponto, terminador indentado por tab do `<<-`,
  `EOF)`/`EOF)"` fechando um `$(cat <<EOF`, e `<<<` (here-string), cujo `<<EOF` interno era
  lido como abertura. A escotilha `CAREFUL_OFF=1` também: era lida do comando **cru**, então
  um doc que apenas a mencionava desligava o hook inteiro — não só o bloco de SQL — para o
  `rm -rf` real que viesse depois; agora é lida depois do parser, como o `HOTFIX_MAIN=1` do
  `block-main-commit` já fazia. Como prefixo de verdade continua valendo. 8 casos novos em
  `tests/test-check-careful.sh` — 4 falham contra o hook anterior, os outros 4 provam que
  o conserto não vira falso positivo (`DROP` dentro do corpo continua calado).

## [0.23.0] — 2026-09-03

### Adicionado

- **Skill `secscan`: a calibração de falso positivo do kit do time** (#53). O recorte
  pedagógico daqui (253 linhas contra 467 lá) não tinha nada do que o time mediu em 31/08 —
  e a medição é o que separa "achei 40 problemas" de "achei 40 linhas, 14 são problema".
  Entra só a parte de precisão, mantendo o tamanho: a regra de ferro do `CONFIRMED`
  (ferramenta real **e** heurística no mesmo ponto, ou teste do projeto; o resto é
  `heuristic`); o que o semgrep de fato corrobora (255 regras em 2.198 arquivos → 27
  findings, todos em `.github/` e `.npmrc`; 4 vulnerabilidades plantadas → 0 vistas, então
  C1 sai sempre `heuristic`); guarda de lockfile antes dos `|| true` e o estado `não medido`
  para ferramenta presente com input ausente; e a seção "Falso positivo — o que a
  calibração ensinou": 36% de precisão medida, grep localiza e leitura decide, anotação de
  exemplo apodrece, hit contado duas vezes, sink não é primitiva, veredito julgado em
  `.context/docs/security/vereditos.md` — a mesma tabela que a `baseline` lê.

### Corrigido

- **Skill `baseline` roteia para o pilar 08** (#57). O `references/08-perimetro.md` existia
  desde o porte anterior, mas nada apontava para ele: "subiu host, painel ou domínio novo →
  08" e "edge/webhook **ou login** → 04" entram no roteamento, e a description ganha a
  palavra "perímetro" (465 caracteres; o teto é ~600).

## [0.22.0] — 2026-09-03

### Corrigido

- **O CI nunca rodou `tests/test-block-main-commit.sh`.** Os 42 casos do guard de commit
  na `main` — inclusive os 14 de heredoc que entraram na 0.21.0 — existiam no repo e
  ficavam parados; o workflow só tinha um teste de fumaça do hook. O step entra, e um gate
  novo (`Nenhum teste ficou de fora deste workflow`, vindo do kit do time) reprova o CI
  quando um `tests/test-*.sh` não está referenciado no `ci.yml`.

### Adicionado

- **Hook `block-cd-leitura-relativa`: o fim do pedido de autorização que aparecia até no
  modo bypass.** Medido em 03/09: `cd /caminho && grep -n "cargos" src/lib/tipos.ts` fazia
  o Claude Code parar e pedir aprovação, com a mensagem *"…after a cd would search a
  directory that cannot be determined here, and a `Read()` deny rule is configured; only
  you can approve running it anyway"*. Não era hook nenhum: depois do `cd` o harness não
  sabe em que pasta a leitura vai cair e, como o kit configura regras `Read()` em
  `permissions.deny` (as que impedem a leitura de `.env`, chave SSH e afins), ele não
  consegue provar que a leitura é segura — então pergunta a você, mesmo em bypass.
  Apagar as regras calaria o prompt e derrubaria junto a proteção dos seus segredos, que
  é a única que vale em todos os modos. Então o hook faz o contrário: bloqueia o padrão e
  devolve o comando pronto em caminho absoluto, que o harness resolve e libera sozinho.
  O Claude lê, corrige e segue — você não aprova nada. Escotilha `CD_LEITURA_OK=1`;
  23 casos em `tests/test-block-cd-leitura-relativa.sh`, a maioria provando que comando
  legítimo não é barrado (trecho entre aspas nunca é caminho, `sed -i` é escrita, corpo de
  heredoc é conteúdo). Regra correspondente no `CLAUDE-global.md`.

## [0.21.0] — 2026-09-03

### Adicionado

- **Índice de memória em dois níveis** (`plugin/scripts/memoria-indice.sh`, passo 5 da skill
  `memoria-projeto`). O `MEMORY.md` de `.context/memoria/` entra em toda request e crescia
  sem teto — 57 KB num CRM com 303 memórias. O script mantém o curto até 8 KB, por
  prioridade de tipo, e move a cauda para `MEMORY-completo.md`, no mesmo formato.
  Idempotente, dry-run por padrão. Vindo do kit do time (lá, #120).
- **Subagente `revisor`** (`plugin/agents/revisor.md`): review read-only de trabalho já
  feito — spec compliance, checks rodados de novo por conta própria, findings com
  `arquivo:linha`, veredito em 4 seções. Não edita nada; quem aplica é a conversa
  principal. Vindo do kit do time (lá, #124).
- **`check-careful` registra cada `ask`** em `~/.claude/.cache/check-careful/decisoes.tsv`:
  data, sessão, modo de permissão e a regra — nunca o comando, que pode carregar segredo.
  Aprovação concedida não deixa rastro no transcript, então "por que está pedindo
  aprovação?" só se responde com este arquivo. `CHECK_CAREFUL_LOG` redireciona; vazio
  desliga (a suíte usa).

### Corrigido

- **`git-sync --cleanup` enxerga branch mergeada sem `[gone]`** (#68). O cleanup só coletava
  branch com upstream apagado; branch mergeada por PR cujo remoto sobreviveu ao
  `--delete-branch` (o `gh pr merge` quebra depois do merge quando roda de dentro de um
  worktree) ou que nunca teve upstream ficava invisível — 10 num kit e 5 num CRM em 03/09.
  A consulta ao `gh` passa a devolver número e head do PR; fora do `[gone]` a prova para o
  `-D` é dupla: PR mergeado **e** head == tip; commit depois do merge preserva a branch.
  Só o local sai; o remoto sobrevivente fica com o comando impresso. 6 checks novos em
  `tests/test-git-sync-cleanup.sh`, que falham no script anterior.
- **`block-main-commit.sh` ignora o corpo de heredoc** (#65). `cat > script.sh <<'EOF'` com
  `git commit` e `bash -c` no corpo, numa sessão com cwd em main, era bloqueado como se
  fosse o commit. O corpo some antes de qualquer match — inclusive da resolução de
  `git -C`/`cd` e do `HOTFIX_MAIN=1`, que um corpo conseguia contaminar. 14 casos novos
  em `tests/test-block-main-commit.sh` (8 falhavam antes).

### Performance

- **`warn-branch-behind.sh` faz `git fetch` no máximo 1x a cada 10 min por repositório +
  branch** (#63): custava ~1 s em todo SessionStart. Marcador em
  `~/.claude/.cache/warn-branch-behind/`; dentro da janela compara com o `origin/<branch>`
  já local e continua avisando. `tests/test-warn-branch-behind.sh` novo, com `git` falso
  que conta os fetches.

### Docs

- **Skill `worktrees`**: três recusas novas do guard do harness, medidas em 03/09 (#51):
  `source <arquivo>` mesmo sendo `.env`, `gh` com `VAR="$(…)"` e `--jq` entre aspas, e o
  parêntese de `tipo(escopo):` no título do PR lido como subshell — com o contorno de cada
  uma na tabela, e a afirmação de que o guard inspeciona a linha de comando, não o corpo do
  arquivo.

## [0.20.0] — 2026-09-03

### Adicionado

- **Skill `harness-check`: para onde vai o seu token.** O pedido "me ajuda a
  gastar menos token" sempre terminava no mesmo lugar errado — cortar o
  CLAUDE.md, que é a parte que dá pra ver. Medido em 03/09/2026 numa conta com o
  harness carregado: o contexto inicial era **52,7K tokens** e só **~5K (10%)**
  vinha de arquivo editável (CLAUDE.md 2,1K, descrições de skill 1,7K, memória
  0,9K). Os outros 90% são system prompt, schemas de ferramenta e MCP. Enxugar o
  CLAUDE.md ali economiza ~2% do preload: faxina, não economia.
  A skill manda medir antes de cortar, em quatro passos — `/context` para a
  composição do preload (comando built-in não se invoca por `Bash`: peça o output
  ao usuário), `ccusage` para o gasto real, `claude mcp list` para o MCP que
  ninguém usa, e os hábitos que de fato movem a conta, com a sessão-maratona em
  primeiro lugar. Fecha com uma regra que vale para qualquer relatório de custo:
  **rotule todo número como MEDIDO, ESTIMADO ou INDISPONÍVEL** — a maior fatia do
  preload não é mensurável arquivo a arquivo, e apresentar `chars÷4` como medição
  é como a auditoria de token engana.
  Espelho da mesma entrega no kit do time (`claude-config-team` 0.27.0), onde a
  skill se apoia nos scripts de telemetria que aquele kit tem; aqui ela é
  autocontida, só com o que o Claude Code já dá de fábrica.

## [0.19.2] — 2026-09-03

### Corrigido
- **`release.yml`: grupo de concorrência por commit e job só em `main`** — os
  dois achados do Codex no #62. O grupo era por branch, e o GitHub mantém só
  **um** run pendente por grupo, substituído pelo run mais novo: três bumps
  mergeados em sequência derrubariam a release do meio, e o run seguinte não
  a refaz. Agora é `release-${{ github.sha }}`, cada merge com a própria fila.
  E o job só roda com `github.ref` em `refs/heads/main`: `workflow_dispatch`
  aceita qualquer branch, e um disparo numa branch tagearia um commit não
  mergeado — que o run de `main`, vendo a tag existir, manteria.
- Se a `v0.19.1` não aparecer entre as releases, foi por isso: o GitHub não
  processou o push do merge do #62 — nenhum workflow rodou para aquele commit,
  nem o `ci`. O merge desta versão é um push novo que muda o `plugin.json`.

## [0.19.1] — 2026-09-03

### Corrigido
- **CHANGELOG: os cabeçalhos `## [0.13.0]`, `## [0.14.0]` e `## [0.15.0]` voltaram.**
  Três PRs seguidos resolveram o conflito no topo do arquivo trocando o
  cabeçalho do vizinho pelo seu em vez de inserir acima dele — o texto de cada
  versão ficou, o título sumiu, e o bloco `0.16.0` acabou com quatro
  `### Adicionado` colados. Nada foi reescrito: cada trecho só voltou para
  baixo do cabeçalho que já tinha quando nasceu (`c30cb97`, `c8a325d`, `63c0c95`).

### Adicionado
- **O gate de versão pega seção repetida e cabeçalho fora de ordem.**
  `tests/test-versao-changelog.sh` só via versão duplicada, e a corrupção acima
  passou por ele três vezes: versão engolida não repete — some. Agora reprova
  bloco com a mesma `### Seção` duas vezes (o sintoma do cabeçalho engolido) e
  lista de `## [x.y.z]` que não desce estritamente. Provado contra o CHANGELOG
  anterior (reprova) e contra o corrigido (passa).
- **Release automática por versão do `plugin.json`** (`.github/workflows/release.yml`).
  Merge em `main` que muda o `plugin/.claude-plugin/plugin.json` cria a tag
  anotada `v<version>` e a GitHub Release com o bloco daquela versão do
  CHANGELOG como corpo (`.github/scripts/changelog-bloco.sh`, com teste). A
  instalação pelo marketplace nunca dependeu de tag — o cache do Claude Code é
  chaveado pelo `version` — mas a última release feita à mão foi a `v0.7.0`, e
  o badge do README parou nela enquanto o plugin ia a `0.19.0`. Reexecutar não
  duplica: tag e release que já existem são mantidas. Nenhuma action de
  terceiro além do `actions/checkout`.

## [0.19.0] — 2026-09-03

Lote de desempenho: o que o kit roda a cada ação, medido em 03/09/2026, e o que
ele carrega em toda request.

### Performance
- **O dispatch do dotcontext saiu do `PostToolUse`.** Rodava depois de todo
  `Write`, `Edit` e `Bash`: 1,27 s por chamada para devolver `{"continue":true}`
  sem tocar arquivo nenhum (testado com payload completo em dois projetos). Só o
  `SessionStart` injeta algo útil (~1 KB de contexto do `.context/`), e é o único
  que fica.
- **O `SessionStart` do dotcontext virou `plugin/hooks/dotcontext-session.sh`, e
  só dispara em projeto com `.context/`.** Em repositório git SEM a pasta, o
  `hook dispatch` do dotcontext 1.1.1 sai varrendo o repo e não volta em menos de
  10 s (130–150% de CPU em três repos reais; em pasta vazia, `git init` novo ou
  repo com `.context/` responde em 0,2–0,6 s) — o hook estourava o teto de 60 s e
  toda sessão aberta num projeto sem dotcontext esperava um minuto para receber
  o aviso "this repository does not have .context/ yet". O CLAUDE.md do kit já
  ensina o `init the context`; o aviso não pagava o minuto. Com `.context/`, o
  hook usa o binário global `dotcontext` quando existe (~0,6 s) e cai para o
  `npx` pinado quando não (~1,3 s). Prova: `tests/test-dotcontext-session.sh`
  (sem `.context/` não chama; com, chama uma vez, pelo binário, com o payload
  intacto; sem binário, `npx -y @dotcontext/cli@1.1.1`).
- **O `notify-stop.sh` consulta o dispositivo de áudio uma vez a cada 10 min.**
  O `system_profiler SPAudioDataType` rodava em todo `Stop` (1 a 3 s) só para
  escrever no log para onde o som foi. O resultado fica em
  `~/.claude/.cache/notify-stop/output-device`, com idade checada por
  `find -mmin` (igual no macOS e no Linux). Medido: 0,43 s → 0,02 s por turno. O
  som e a notificação não mudam. Prova: `tests/test-notify-stop-cache.sh`, com um
  `system_profiler` falso que conta as chamadas.
- **Descriptions enxutas.** A description de cada skill entra em toda request,
  use-se a skill ou não. `git-sync` 1.069 → 459 chars (a de 0.18.0 listava 14
  gatilhos e repetia o corpo), `find-docs` 919 → 289 (e em pt-BR — estava em
  inglês), `diretor-imagem` 540 → 389, `guardrails-ia` 578 → 503,
  `auditoria-seguranca` 604 → 509. `grilling` cresceu de propósito (286 → 440)
  para dizer quando NÃO disparar. Soma das 18 skills: 8.924 → 7.517 chars.
  Nenhum gatilho de uso real saiu.

### Alterado
- **`diretor-imagem` só dispara para prompt de imagem/vídeo.** A description
  antiga, em inglês, ativava a skill em `"um prompt"` e `"comando"` — e cada
  disparo indevido carregava 65 KB de corpo. Os gatilhos agora são "prompt de
  imagem", "prompt de vídeo", "gerar imagem", "direção de arte", nano
  banana/Kling/Midjourney ou foto colada pedindo prompt; título e persona
  passaram a "Diretor de imagem" (o apelido Banana fica como apelido).
- **`grilling` não dispara mais por vagueza.** A description dizia "use quando o
  pedido é vago" e o interrogatório abria em tarefa de cinco minutos. Agora
  aciona em implementação GRANDE (multi-sistema, schema/auth/infra,
  irreversível) e ganhou a seção sobre ancorar o loop em `.context/docs` quando o
  projeto tem dotcontext. Portado do kit do time.
- **`grill-with-docs` ganhou `disable-model-invocation: true`.** A description
  já dizia que é manual; agora o Claude Code também sabe.

### Adicionado
- **`~/.claude/.keep-local`: o que é seu, o `kit-setup.sh` não remove.** A
  limpeza da instalação antiga lê o `.kit-manifest` e apaga o que está listado —
  inclusive a skill do kit que você editou e o script seu com nome igual. O
  arquivo é um caminho por linha, relativo a `~/.claude`, `#` comenta, glob
  simples (`skills/meu-*`; pasta listada protege o que está dentro). Protege
  contra remoção, não contra instalação: `agents.md` e a barra continuam sendo
  atualizados. Documentado no README, em `docs/migrar-do-install-antigo.md` e na
  skill `setup`.
- **Rotação de backups: ficam os 3 `backup-kit-<data>/` mais recentes.** Antes
  cada execução do setup criava um e nenhum saía. Prova das duas coisas:
  `tests/test-kit-setup-keep-local.sh` (fantasma sem `.keep-local` sai, com fica,
  glob funciona, 5 execuções deixam 3 backups — os mais novos).

### Corrigido
- **`install.sh` anunciava "2 comandos"; o plugin tem 3** (`atalhos`,
  `explicar`, `revisar`). Agora conta a pasta, como já fazia com as skills.
- O teste do cleanup do `git-sync` citava um repositório interno pelo nome.
- `docs/programacao-avancada-com-claude.md` dizia que os hooks vinham do
  `settings.json`; vêm do plugin, e a seção agora lista os que existem e o que
  cada um custa.

## [0.18.0] — 2026-09-03

### Segurança
- **O gate de RLS da skill `baseline` só enxergava o schema `public`.** O regex
  que extrai o nome da tabela tinha `(public\.)?` na frente, então
  `create table vendas.pedidos` era lido como a tabela "vendas". Duas
  consequências, e a segunda é a grave: tabela COM RLS fora de `public` era
  acusada de estar sem (o schema nunca aparece do lado do `alter table … enable
  row level security`); e numa migration com `create table crm.agendamentos`
  sem RLS e `alter table crm.leads enable …`, os dois lados viravam "crm" e se
  cancelavam — a tabela aberta passava calada e o gate do `/ship` rodava verde.
  Agora qualquer `schema.` é aceito e o que se compara é o nome da tabela.
  Portado do kit do time. Prova, na mesma migration: antes acusava
  `aberta crm vendas` (dois schemas, e `agendamentos` não aparece); depois,
  `aberta agendamentos` — exatamente as duas sem RLS.

### Corrigido
- **Caminhos que não existem em instalação pelo marketplace.** `baseline`
  (SKILL.md e `references/02-banco.md`) e `git-sync` mandavam rodar os scripts
  em `~/.claude/skills/…`, onde só a instalação antiga pelo `install.sh` deixava
  arquivo; instalado como plugin, a skill mora dentro do plugin. Os comandos
  passam a usar `${CLAUDE_PLUGIN_ROOT}` (o Claude Code preenche ao carregar a
  skill) com o caminho antigo como fallback, e o `collect.sh` descobre a própria
  pasta para montar o comando de reconferência que sai em cada finding — antes
  ele apontava para um arquivo inexistente.
- **`verify` não é skill deste kit.** O `CLAUDE-global.md` e a `verificacao`
  roteavam "antes de dizer pronto" para uma skill `verify` que não existe em
  lugar nenhum. Agora só `verificacao`.

## [0.17.3]

### Corrigido
- **O aviso de fim de turno rodava em background e podia morrer com o hook.** O
  `Stop` era `afplay ... & exit 0` inline: em background o aviso só sai se o
  processo sobreviver ao fim do hook, e quando o harness encerra o processo do
  hook o filho morre junto no mesmo grupo — sem erro e sem som. Agora o hook chama
  `plugin/hooks/notify-stop.sh`, que toca em foreground com teto (`afplay -t 1.2`)
  e escreve uma linha por turno em `~/.claude/logs/notify-stop.log`.
- **O log registra o dispositivo de saída, que é a causa mais comum do silêncio.**
  Com um fone Bluetooth pareado o `afplay` devolve 0 e o som vai para o fone: o
  sintoma é idêntico ao de "o hook não disparou", e sem o log não havia como
  separar os dois. `CLAUDE_STOP_QUIET=1` silencia sem editar o plugin.

## [0.17.2]

### Corrigido
- **Launcher na frente do `git` faz o guard do worktree recusar o comando.** A
  skill `worktrees` já listava as recusas por casamento de texto, mas faltava a
  que ninguém liga à causa: o guard só sabe ler `git` como **primeiro token**, e
  um hook de PreToolUse que prefixa comandos esconde o git. A recusa muda de
  texto para *"runs `<launcher>` with a git command among its operands: what runs
  it … cannot be read here"*, e o comando não roda — um `git add` de um arquivo
  só para de funcionar. Este kit não tem hook assim; a linha existe para quem
  instala o seu. Espelho de `claude-config-team#114`, onde o hook do RTK causava
  isso na prática (03/09/2026).

## [0.17.1]

### Corrigido
- **A skill `worktrees` descrevia mal o guard do harness.** Ela listava heredoc
  grande e laço artesanal como os gatilhos da recusa *"too complex to verify
  that it stays inside the worktree"* — e quem lê conclui que comando simples
  passa. Não passa: a detecção é casamento de **texto**, então a substring `git`
  dentro de `githubCommitSha` faz um `curl` à API da Vercel ser recusado como
  comando git, e o colchete de uma rota dinâmica (`.../[id]/route.ts`) num
  comando composto vira "construct too complex". Um terceiro caso não estava
  documentado: `cd` para **outro repositório** também é recusado — de dentro de
  um worktree não se mexe em outro repo, nem para ler o status. Cada linha nova
  da tabela vem com o contorno correspondente.

## [0.17.0]

O que sobrou da leitura do `AlbertoGRB/dev-kit` (um agregador de superpowers,
gstack e ponytail) depois de cruzar com o que o kit já faz. Cinco ideias
pequenas; nada de roteador novo nem de skill de 1.800 linhas.

### Adicionado
- **`/kit-vamoo:atalhos` e a convenção `// atalho: <teto>; <quando revisitar>`.**
  Quando você (ou o Claude) simplifica de propósito — um lock global, ler o
  arquivo inteiro em memória, deixar sem índice — a simplificação ganha uma marca
  no código dizendo até onde aguenta e quando voltar. O comando lista todas em
  uma tela e aponta as `[sem-gatilho]`, que são as que viram "depois" pra sempre.
  A regra entrou no `CLAUDE-global.md` (ao lado de "não over-engineer").
- **Skill `baseline`, `02-banco.md`: "Migration que não derruba produção".**
  A checklist do que quebra um banco com dado mesmo com RLS perfeita: NOT NULL
  antes do backfill, índice em tabela viva sem CONCURRENTLY, DROP ou RENAME de
  coluna que o código em produção ainda lê, e a ordem entre schema e código. A
  regra de caminho de `supabase/migrations/` e o passo de deploy do `ship`
  passam a apontar pra ela.
- **Skill `verificacao`, duas referências e um script.** `qa-taxonomia.md` dá
  o formato do veredito de QA (severidade em quatro níveis, sete categorias,
  checklist por página, e a contagem do que foi coberto — "nenhum achado" sem
  contagem é relatório vazio). `testes-flaky.md` cobre as duas causas que mais
  voltam em teste instável: esperar tempo em vez de condição, e um teste que
  suja o estado de outro — com `scripts/find-polluter.sh`, que roda os arquivos
  um a um e para no culpado.

- **`plugin/scripts/skill-pressure-test.sh` + `tests/skills/` + `docs/testar-skills-sob-pressao.md`.**
  Teste pra skill de disciplina, como se fosse código: um cenário com três ou
  mais pressões (prazo, autoridade, evidência parcial) roda **sem** a skill
  (`--baseline`) e **com** a skill do plugin no system prompt (`--com-skill`), e
  o runner compara a letra escolhida com a esperada. Três cenários entram (dois
  da `verificacao`, um da `worktrees`). Honestidade: no `haiku` eles passam
  também sem a skill, então hoje são regressão, não prova — o doc diz o que
  falta pra virarem prova. Serve pra quem cria as próprias skills e quer saber
  se a regra segura quando o Claude tem motivo pra furar.

### Alterado
- **`/kit-vamoo:revisar` e o `agents.md`: revisor separa o que é mecânico do que
  é decisão.** Cada achado sai marcado `[mecânico]` (um sênior aplicaria sem
  discutir: dead code, N+1, número mágico) ou `[decisão]` (segurança, race,
  remover funcionalidade, mudança visível). "Aplica os mecânicos" vira um pedido
  seguro. E quatro categorias que revisor costuma pular entram sempre: valor
  novo de enum/status (ler TODOS os consumidores fora do diff), saída de IA que
  vira dado, ler-e-depois-gravar sem atomicidade, e migration.
- `.gitignore` passa a ignorar `.claude-worktrees/`, onde as sessões do Claude
  criam worktrees dentro do repositório.

## [0.16.0]

### Adicionado
- **Skill `worktrees`: o banco local não é isolado por worktree.** O worktree
  isola os arquivos; o banco de desenvolvimento é **um só na máquina**,
  compartilhado por todos eles — a migration que você roda num worktree aparece
  no banco que o outro está usando. E o sintoma não é erro de banco: é um
  `git push` recusado por um gate que compara o schema do código com o schema
  vivo, reprovando por um motivo sem relação com o que você mexeu. Entrou o que
  fazer em ordem, com o aviso que mais importa: **nunca resetar o banco para
  "limpar"** — isso apaga as migrations de quem está trabalhando ao lado.

## [0.15.0]

### Adicionado
- **Hook `path-rules`**: a regra do caminho entra no contexto quando o arquivo
  aparece, uma vez por sessão, sem bloquear nada. Regra escrita no `CLAUDE.md`
  custa contexto em **toda** request da sessão, usada ou não — "migration é
  irreversível" não interessa em nenhuma sessão que não toca migration.
  As regras ficam em `plugin/hooks/path-rules.conf`, no formato `glob | texto`,
  e o arquivo é feito pra você acrescentar as suas: é o lugar de "no MEU projeto,
  quando mexer em X, lembre de Y". Nasce cobrindo `.env`/`.env.local`,
  migrations, edge functions, `settings.json` e `package.json`.
  Teste em `tests/test-path-rules.sh`, provado contra um hook quebrado antes de
  entrar.

## [0.14.0]

### Adicionado
- **Skill `auditoria-seguranca`**: auditoria em 5 categorias — isolamento de
  inquilino, permissão decidida no navegador, IDOR, chaves expostas e XSS — que
  sai como **PDF em pt-BR dentro do repo auditado + issues prontas pra colar**.
  Detecta a stack antes de auditar, então funciona em projeto que não é Supabase.
  O gerador do PDF não tem dependência: stdlib do Python + um Chromium já
  instalado. Não substitui o `secscan`: aquele varre e entrega Markdown fora do
  repo, este é o pacote de entrega pra outra pessoa ler e agir.
- **Pilar 08 do `baseline` — perímetro e superfície exposta.** Os sete pilares
  olhavam para dentro do app; nenhum perguntava o que responde na internet com o
  nome do projeto. Inventário de hosts, headers em **toda** borda (não só a
  Vercel), painel de infra fora do domínio principal e atrás de allowlist,
  versão não publicada, saúde detalhada autenticada, repositório privado
  conferido.
- **Força bruta em autenticação no pilar 04.** O pilar define o gatilho como
  "custa alguma coisa" — e tentar senha não custa nada, então o endpoint mais
  atacado escapava por construção. Entrou limite por IP **e** por identidade,
  escalada de resposta (atraso → desafio → bloqueio) e paridade de mensagem
  entre conta que existe e conta que não existe, que é a metade esquecida
  (enumeração de usuário entrega a base de e-mails sem descobrir uma senha).

## [0.13.0]

### Adicionado
- **Teste de coerência de versão** (`tests/test-versao-changelog.sh`). São quatro
  lugares que precisam dizer a mesma coisa — `plugin.json`,
  `plugin/scripts/kit-setup.sh`, `install.sh` e o topo do CHANGELOG — e o CI só
  comparava os três primeiros. O teste cobre o CHANGELOG e pega **versão
  repetida**, que é o sintoma de dois PRs bumpando para o mesmo número: o git
  auto-mergeia linha idêntica, o segundo bump vira no-op e o kit anuncia uma
  versão que já saiu. Na v0.12.0 uma variante disso passou: o bump esqueceu o
  `kit-setup.sh` porque quem bumpou procurou o arquivo na raiz e ele mora em
  `plugin/scripts/`.
- **Skill `worktrees`: o que fazer quando o Claude recusa um comando** com "too
  complex to verify that it stays inside the worktree". É guard do harness, não
  bug: heredoc grande, `&&` encadeado e `cd` pro clone caem nele. Entrou a tabela
  de trocas (heredoc → `Write`, patch → `Edit`) e a regra de parar na segunda
  recusa idêntica em vez de reescrever o mesmo comando.

## [0.12.0]

### Corrigido
- **Materialized view era ponto cego do `secscan` e do `baseline`.** Uma auditoria
  real em 01/09/2026 achou 904 linhas de 16 workspaces de clientes legíveis **sem
  nenhum login**, por uma MV — e `materialized` não aparecia em nenhuma das duas
  skills. MV **não tem RLS**: não existe policy que a proteja, e o
  `GRANT ALL ON ALL TABLES IN SCHEMA public` do Supabase (certo para tabela, onde
  a RLS decide a linha) é, para MV, o acesso. Quem cria a primeira MV pra montar
  um dashboard não tem como saber que publicou a tabela inteira. Entrou a sonda
  (`relkind='m'` + `has_table_privilege`) com prova pela porta do atacante, mais
  o item de contrato no `02-banco.md`, antes do item de RLS.
- `.worktrees/` no `.gitignore` — estava untracked e a um `git add -A` de virar
  commit.

## [0.11.0]

### Adicionado
- Skill **`guardrails-ia`**: os guard-rails de um agente que fala com pessoa real. Os dois
  erros que teste de fluxo não pega — a IA afirmar o que a empresa não sustenta, e continuar
  falando com quem mandou parar — não aparecem como erro no log, aparecem como conversa
  normal. O que está ali: alegações numa allowlist verificada, que entra no prompt **e**
  filtra a saída (prompt pedindo "não invente" vaza por paráfrase); `nao_contatar` como
  estado permanente, checado na montagem da fila e de novo antes do envio; `precisa_humano`
  com destino real; e **propriedade de canal — quem responde não é quem grava**: o guard de
  pausa antes do nó que grava o inbound apaga do banco tudo que o cliente escreve enquanto
  o humano conduz.
- Skill **`baseline`**: teto de gasto acumulado de IA consultado antes da chamada, com pausa
  (pilar 04 — rate limit é por identidade, e worker autônomo não tem usuário; o limite dele
  é dinheiro); tabela `ai_calls` com custo atribuível a lead/conversa/cliente (pilar 06 —
  gasto total é fatura, custo por lead é decisão); config de negócio num arquivo único e
  gitignored, com `.example` espelhado (pilar 07).
- Skill **`verificacao`**: efeito colateral externo tem três degraus — simulado, **dry-run
  com o envio final bloqueado** e smoke real autorizado. Sem o degrau do meio, o primeiro
  exercício do caminho real é o disparo em produção.
- Skill **`orquestracao`**: cláusula de degradação em sandbox — ambiente que não alcança a
  dependência implementa, testa contra fake e declara o que não foi verificado, em vez de
  travar o projeto ou fingir que testou.

## [0.10.7]

### Corrigido
- **O guard de commit em main lia o path CRU do comando.** O shell expande `~` e `$VAR`
  antes de o git ver o path; o hook, não — então ele decidia pelo repo errado, nas duas
  direções. `cd ~/projetos/meu-worktree && git commit` e `W=/x; git -C $W commit`
  **bloqueavam commit legítimo** (o hook caía no diretório da sessão, que estava em main),
  e o inverso é pior: com a sessão numa feature branch, `W=<repo-em-main>; git -C $W commit`
  **deixava o commit em main passar**. Agora o hook reproduz as duas expansões antes de
  resolver o repositório — variável só quando o próprio comando a atribui, que é o único
  valor que ele pode conhecer; sem isso o path segue cru e cai no diretório da sessão,
  que é a falha segura.
  Junto vieram as correções que o kit do time já tinha e este não: path entre aspas na
  detecção do commit, `git -C`/`cd` lidos até a aspa de fechamento (path com espaço) e
  path que não resolve como repositório não virar passe livre.
  A suíte `tests/test-block-main-commit.sh` passou a ser a mesma do kit do time:
  22 casos, **11 vermelhos** na versão anterior deste hook.

## [0.10.6]

### Adicionado
- Skill **`bot-discord`**: bot de Discord em Node/TypeScript hospedado em VPS própria, do
  Developer Portal ao container rodando. Nasceu de um bot que está em produção há meses —
  o que está escrito ali é o que quebrou na prática, não o que costuma aparecer em tutorial:
  a intent de conteúdo de mensagem que fica desligada no portal e deixa o bot online e mudo
  **sem erro nenhum**; o `dotenv` que precisa carregar antes do import da aplicação porque
  import ES é *hoisted*; o `COPY` seletivo no Dockerfile que builda verde e mata o container
  no boot; e o gate de idempotência sem o qual mensagem editada, restart e reação re-notificam
  a equipe inteira. A skill obriga a conferir o log de boot depois do deploy: build verde não
  é prova de que o bot subiu.
  Estrutura: `SKILL.md` com as perguntas iniciais, as armadilhas caras e o gate de verificação;
  as três references (`01-portal-discord`, `02-codigo-base`, `03-deploy-vps`) carregam sob demanda.

## [0.10.5]

### Documentação
- `ship`: como esperar o CI sem torrar contexto. O caminho que parece natural — deixar
  um comando com `--watch` num monitor de eventos — custa caro: ele redesenha a tabela
  inteira a cada poucos segundos, e cada redesenho acorda a sessão, que relê a conversa
  toda. Medido no kit do time em 01/09/2026: ~40 despertares num único deploy, nenhum
  com informação nova. Em background (`run_in_background`) o mesmo comando dá uma
  notificação, no fim, e `--fail-fast` aborta no primeiro check obrigatório vermelho.

## [0.10.4]

### Corrigido
- `git-sync --cleanup-apply` limpava **zero** em repo com squash merge. Ele decidia por
  ancestralidade em dois pontos (`branch -d` e `merge-base --is-ancestor`), e squash nunca
  faz o commit da branch virar ancestral de `main` — então trabalho já publicado aparecia
  como "não mergeado" e nada era removido. Agora a ancestralidade segue sendo o primeiro
  teste e o `gh pr list --head` entra quando ela falha: PR mergeado vira `-D` citando o
  número, ausência de PR vira skip avisando que pode haver trabalho exclusivo, e sem `gh`
  o comportamento antigo volta inteiro. O dry-run mostra a intenção de `-D` antes de você
  aprovar.
- `git-sync` tratava worktree `locked` como sessão viva sempre. O motivo do lock traz o pid
  e fica pra trás quando a sessão morre, imunizando o worktree para sempre; agora confere
  com `kill -0` e só destrava o morto, no apply. Sem pid legível, assume vivo.
- `tests/test-git-sync-cleanup.sh` cobre os dois, mais o caso em que o cache de PR vazaria
  entre branches — o bash 3.2 do macOS degrada `declare -A` calado para array indexado, e
  uma branch sem PR herdaria o número da última consultada.

## [0.10.3] — 2026-08-31

### Documentado

- **Atualizar o kit não é automático, e isso não estava escrito.** O Claude Code
  desliga o auto-update para marketplaces de terceiros — este kit é um deles.
  O README dizia só `/plugin update kit-vamoo`, o que dá a entender que basta
  lembrar de rodar. Agora a seção **Atualizar depois** traz os dois caminhos: ligar
  o auto-update de uma vez (`/plugin` → Marketplaces → vamoo-ai → Enable
  auto-update) ou atualizar na mão, com os três comandos na ordem certa —
  `marketplace update` re-lê o catálogo, `plugin update` baixa, `/reload-plugins`
  aplica sem reiniciar.
- **O que o auto-update não faz.** Ele não toca no que veio do `/kit-vamoo:setup`
  (CLAUDE.md global, barra de status, preferências), porque um plugin não consegue
  declarar essas chaves. E o aviso de versão nova só aparece dentro do menu
  `/plugin` — quem nunca abre, nunca vê.
- **Para quem mantém o kit:** o `version` do `plugin.json` é a chave do cache. Sem
  bump, ninguém recebe a mudança, nem com auto-update ligado. Está escrito no
  README e no topo deste arquivo.
- **Migração da instalação antiga** ganhou doc próprio na v0.10.2
  (`docs/migrar-do-install-antigo.md`), com prompt pronto para colar no Claude.

## [0.10.2] — 2026-08-31

### Adicionado

- **Regra: artefato só quando você pedir com essa palavra.** O Claude às vezes
  decide publicar um Artifact por conta própria, porque julga que o resultado
  "merece uma página" — e aí o seu relatório vira um link em vez de um arquivo
  no projeto, fora do alcance do `grep` e do git. Agora o `CLAUDE-global.md`
  diz explicitamente que relatório, plano e análise vão pro terminal ou pro
  repositório, e que artefato só sai quando você pedir ("artefato", "publica
  isso", "faz uma página").

## [0.10.1] — 2026-08-31

### Corrigido

- **Ligar o modo bypass desarmava o check-careful em silêncio.** Em
  `bypassPermissions` o hook se cala de propósito (ali o `ask` não freia subagent
  nem workflow, então ele vira só interrupção) — mas quem ligava o modo não
  tinha como saber disso, e continuava trabalhando achando que a rede de
  proteção estava lá. Agora o primeiro comando da sessão traz um aviso dizendo
  que o hook está desligado, que quem protege nesse modo é o `permissions.deny`,
  e como trazer as confirmações de volta (`CAREFUL_ON=1`). **Uma vez por sessão,
  nunca mais** — repetir a cada comando seria exatamente a interrupção que a
  recalibração de agosto existiu para remover. Coberto por dois casos novos em
  `tests/test-check-careful.sh`.

### Adicionado

- **Cinco arquivos de credencial a mais no `permissions.deny`**, todos de
  caminho fixo e leitura rara: `~/.config/gh/hosts.yml` (token do GitHub em
  texto claro), `~/.netrc`, `~/.npmrc` do home (o `.npmrc` **de projeto**
  continua livre — é onde mora `legacy-peer-deps` e é lido o tempo todo),
  `~/.docker/config.json` e `~/.config/op/**`. A escolha não foi por intuição:
  cada padrão foi medido contra 30 dias de comandos reais antes de entrar, e o
  que tinha uso legítimo ficou de fora.

## [0.10.0] — 2026-08-30

### Corrigido

- **A skill de memória mandava você rodar um comando que mente.** A linha que
  descobre se este projeto já está ligado montava o nome do diretório trocando
  só `/` e espaço por `-`. Só que o Claude Code troca **todo** caractere fora de
  `[a-zA-Z0-9]` — ponto, `_`, `+`, tudo. Resultado: acerta no clone e erra em
  **todo worktree**, porque o caminho de um worktree tem `.claude`/`.worktrees` e
  o ponto ficava intacto. O `readlink` volta vazio, e a tabela logo abaixo lê
  vazio como "não adotado" — a skill dizia que a memória não estava ligada num
  projeto que estava. O mesmo arquivo já explicava por que essa forma é errada,
  na tabela de armadilhas: o comando contradizia a própria skill.

  A forma correta é a que os scripts do kit (`memoria-link.sh`,
  `memoria-worktree-link.sh`) já usavam: `printf '%s' "$PWD"` em vez de `pwd`
  (que emite uma quebra de linha, e a quebra viraria mais um `-` no fim, gerando
  um slug que não existe em lugar nenhum) e um `sed` cortando o `-` final.

- **`find-docs` mandava reinstalar o `ctx7` global antes de cada consulta.**
  Agora só instala se faltar (`command -v ctx7 >/dev/null || npm install -g …`).
  Um `npm install -g` por pergunta de documentação é tempo e rede que ninguém
  pediu.

### Adicionado

- **O `secscan` passa a fechar com um checklist de 7 linhas que não dá para
  omitir.** Antes o relatório listava o que foi achado — e categoria nenhuma
  investigada saía do relatório sem deixar rastro, o que um iniciante lê como
  aprovação. Agora toda execução imprime as sete categorias (C1 injeção · C2
  auth · C3 exposição de dado · C4 validação de entrada · C5 dependências · C6
  configuração · C7 cripto e armazenamento) com um de quatro estados: `N
  achado(s)`, `nenhum problema identificado`, `não medido (<ferramenta>
  ausente)` ou `não aplicável (<motivo>)`. Ferramenta que não rodou vira **não
  medido**, nunca limpo. Junto vêm o bloco de sugestões que proíbe correção
  genérica ("valide o input" não é correção, é o problema repetido) e a Fase 7,
  que registra o que o modo pedagógico **não** simplifica: o checklist.
- **Sonda de validação de entrada na Fase 3 do `secscan`** — sem ela a linha C4
  do checklist sairia "não medido" em toda execução. Cobre handler que usa
  `body`/`query` sem schema, valor de dinheiro/permissão/identidade vindo do
  cliente e `{ ...body }` espalhado no update (mass assignment).
- **`verificacao`: como diagnosticar CI vermelho.** Pegue a mensagem literal
  (`gh run view <id> --log-failed`; se você já rerodou e passou, ela só existe na
  tentativa 1, via `gh api`) **antes** de olhar o diff — é onde mais se inventa
  causa plausível e errada. E as três condições para chamar um teste de instável:
  não está no seu diff, passa localmente e o rerun fecha verde. Duas não bastam.
- **`handoff`: a memória do projeto sai junto.** O handoff conta uma frente de
  trabalho; a memória guarda o que sobrevive a ela. A skill agora pede o
  `git status --short .context/memoria/` antes de fechar, manda apagar o fato que
  se provou errado, marcar hipótese como hipótese, e transformar em memória o que
  este handoff descobriu e vai valer daqui a um mês.
- **Proveniência nas 13 skills derivadas.** Cada uma diz de qual skill do repo do
  time ela saiu, com o convite explícito de registrar ali o que diverge de
  propósito e por quê. Fork silencioso é como o kit ficou publicando um bug que o
  time já tinha corrigido — a linha existe para o drift ficar visível na próxima
  leitura, não seis meses depois.

## [0.9.0] — 2026-08-30

### Corrigido

- **O hook `check-careful` para de perguntar no que tem undo.** Ele interrompia demais, e
  interrupção demais faz a pessoa desligar o guard-rail inteiro — o pior desfecho possível.
  Recalibrado contra 75.184 comandos reais de 30 dias replayados contra o hook: dos 303
  disparos, sobram 100 (e zero em modo bypass). O que saiu era quase tudo operação **com
  undo** — `git push --force-with-lease` (que já recusa se o remoto andou), `git rm -r`
  (volta com `git restore`), `rm -rf` de path relativo dentro de repo git, `cat > x.sql`
  escrevendo SQL sem executar, `supabase db reset` local, `git add -A` dentro de worktree.
- **`block-main-commit` quebrava com aspas no path, nos dois sentidos.** `cd "$W" && git
  commit` dentro de worktree era bloqueado (o hook caía no cwd da sessão), e
  `git -C "$W" commit` num repo em main PASSAVA (o path era capturado com as aspas e o git
  não resolvia — falha aberta num hook que existe pra fechar). Aspas é a prática certa:
  sem elas, path com espaço no nome nem funciona. Entra `tests/test-block-main-commit.sh`,
  que o hook não tinha: 14 casos, 6 falhas contra a versão anterior.
- **Em `bypassPermissions` o hook se cala.** Nesse modo o `ask` não freia subagent nem
  workflow, então ele não era controle — era só interrupção. Quem protege em bypass é
  `permissions.deny`, que vale em todo modo. `CAREFUL_ON=1` traz o hook de volta;
  `CAREFUL_OFF=1` como prefixo do comando desliga pontualmente (mesmo idioma do
  `HOTFIX_MAIN=1`).

### Segurança

- **A barra de status executava o nome da branch.** `plugin/scripts/statusline.js` montava
  `execSync('gh pr list --head ' + branch)` por concatenação, e nome de branch aceita
  metacaractere de shell: `x$(touch${IFS}/tmp/x)` é ref válida no git. Dar checkout numa
  branch vinda de PR de terceiro bastava pra rodar comando arbitrário na sua máquina.
  Agora usa `execFileSync` com argv separado, que não passa por shell.
- **`npx @dotcontext/cli@latest` sem pin** rodava a cada Write/Edit/Bash: qualquer
  publicação futura, inclusive comprometida, executaria aí. Pinado em `1.1.1` (junto do
  `@dotcontext/mcp` no `.mcp.json`).
- **Nova regra de exfiltração**: comando de rede (`curl`/`wget`/`scp`/`rsync`) carregando
  credencial no próprio segmento agora pede confirmação. Nada barrava isso — o
  `permissions.deny` só cobre a ferramenta `Read`, não o Bash.
- **`deny` do template ganha chave privada e certificado** (`~/.ssh/**`, `id_rsa*`,
  `id_ed25519*`, `*.pem`, `serviceAccountKey.json`). Chega em quem já instalou: o
  `merge-settings.js` acrescenta `deny` por união.

### Melhorado

- `hookjson.js` lê vários campos numa chamada só — eram 3 startups de node por comando
  Bash — e não estoura mais stack trace quando o pipe fecha antes (`| head`).
- `tests/test-check-careful.sh` reescrito a partir do corpus medido: 39 casos, e falha 16
  vezes contra a versão anterior do hook (prova de regressão).

## [0.8.1] — 2026-08-29

### Corrigido

- **Barreira de segurança nova não chegava em quem já tinha o kit.** O merge do
  `settings.json` unia só `permissions.allow` — `deny` e `ask` ficavam de fora.
  Na prática: quem instalou o kit meses atrás recebia toda permissão nova e
  nenhuma proteção nova, calado. Agora as três listas são união. Foi assim que
  os 7 `deny` da 0.8.0 (`.env`, `supabase login`/`link`/`db push`,
  `vercel login`) não chegaram sozinhos em quem já era usuário.

### Mudado

- **O instalador passou a dizer o que não mexeu.** Se o seu
  `permissions.defaultMode` é diferente do recomendado pelo kit, ele mantém o
  seu — como sempre fez — mas agora **avisa** e mostra como trocar, em vez de
  ficar mudo. Preferência sua continua sendo sua; o que muda é você saber que
  existe uma recomendação diferente.
- O merge saiu de dentro do `kit-setup.sh` e virou
  `plugin/scripts/merge-settings.js`, que dá para testar sozinho. Antes só era
  possível exercitá-lo rodando o instalador inteiro contra o `~/.claude` de
  verdade.

### Adicionado

- `tests/test-merge-settings.sh`, no CI: 11 casos cobrindo os dois lados — o que
  o kit precisa entregar (deny, allow em união, chave nova) e o que é seu e não
  pode ser tocado (tema, barra de status, permissão própria, modo de permissão),
  mais idempotência e `settings.json` inválido. Falha em 3 contra o merge da
  0.8.0.
- **Guard de versão no CI**: mexeu em `plugin/` e não subiu a `version` do
  `plugin.json`, o CI barra. O Claude Code usa esse campo para decidir se baixa
  a atualização — publicar sem bumpar deixa quem já instalou com a cópia em
  cache, sem erro e sem aviso.

## [0.8.0] — 2026-08-29

### Corrigido

- **O Claude pedia autorização o tempo todo — e pedia até no modo bypass.** São
  duas causas independentes, as duas resolvidas aqui.

  A primeira: um hook `PreToolUse` que responde `ask` **passa por cima do modo
  bypass**. O `check-careful` tinha três regras com falso positivo, e a pior era
  a de `git push --force`: ela procurava `git push` e `-f` no comando inteiro,
  sem `case`, então `git commit -F - <<EOF && git push` — o jeito normal de
  escrever uma mensagem de commit — disparava. Medido nos transcritos de quem
  usa o kit todo dia: **139 interrupções indevidas em 14 dias, 89% delas por
  esse `-F`**. Agora o flag só conta dentro do trecho do push. Junto: `rm -rf
  .next` parou de perguntar (a lista de pastas descartáveis exigia barra no
  fim) e `git add -A src app` também (tem caminho explícito, não é "add
  amplo").

  A segunda: a lista de permissões do template tinha **12 entradas**, e o modo
  era `default` — ou seja, quase todo comando e toda edição de arquivo parava
  pra perguntar. Agora são **85 permissões** (inspeção do repo, git e gh só de
  leitura, npm/npx/bun/pnpm, type-check, lint e teste) e o modo é
  `acceptEdits`: o Claude edita arquivo sem perguntar, mas `git commit`, `git
  push`, `gh pr merge` e qualquer comando fora da lista continuam pedindo.

### Segurança

- **`deny` no template** (não existia): `.env`, `.env.local` e variantes fora do
  alcance da ferramenta Read, e `supabase login` / `supabase link` / `supabase
  db push` / `vercel login` bloqueados — login interativo trava a sessão e
  `db push` empurra migration sem revisão.
- **`check-careful` agora pega leitura de `.env` pelo terminal** (`cat`,
  `head`, `base64`…). O `deny` acima cobre só a ferramenta Read; pelo Bash a
  credencial entraria no contexto assim mesmo. Append (`cat >> .env`) não conta,
  é escrita.

### Adicionado

- `tests/test-check-careful.sh` — 25 casos tirados de comandos reais, rodando no
  CI. Falha em 14 contra o hook anterior; passa inteiro no novo. Aceita um
  caminho de hook como argumento, pra rodar contra a versão antiga e ver a
  diferença.

## [0.7.0] — 2026-08-24

### Instalar deixou de precisar de terminal

O kit virou um **plugin do Claude Code**. Instalar agora são três coisas
digitadas dentro do próprio Claude Code — sem clonar repo, sem rodar script, sem
`claude mcp add`:

```
/plugin marketplace add VAMOO-AI/claude-kit-mentorados
/plugin install kit-vamoo@vamoo-ai
/kit-vamoo:setup
```

O terceiro passo existe por um limite técnico, não por preguiça: o
`settings.json` de um plugin só aceita as chaves `agent` e `subagentStatusLine`,
então CLAUDE.md global, barra de status, idioma e permissões **não cabem num
plugin**. A skill `setup` instala essa parte e ainda ajuda a preencher o
CLAUDE.md com os seus dados, na conversa.

O `install.sh` continua, agora como caminho alternativo — ele faz exatamente os
mesmos três passos a partir de um clone local (útil sem rede, ou numa aula).

### Adicionado

- **Skill `memoria-projeto`** — tira a memória do projeto da sua máquina e põe
  dentro do repositório, em `.context/memoria/`. O Claude Code guarda o que
  aprende em `~/.claude/projects/<slug>/memory`, que é local: troca de
  computador e some, e quem mais trabalha no projeto nunca vê. A skill cria a
  pasta versionada, liga o diretório do harness nela e migra o que estava preso
  na máquina.

  O gate que vale a pena entender: ela **recusa** a adoção se achar credencial
  escrita na memória. Versionar memória é distribuí-la — adotar por cima de uma
  API key commita essa chave no repositório, e não tem desfazer: quem clonar
  depois leva junto, e o histórico guarda mesmo que você apague no commit
  seguinte.

- **Skill `setup`** (`/kit-vamoo:setup`) — instala CLAUDE.md, barra de status e
  preferências, e conduz o preenchimento do CLAUDE.md.

- **Skill `diretor-imagem`** — já estava no repositório desde sempre, como um
  arquivo solto em `skills/`, e por isso **nunca foi instalada em ninguém**: o
  instalador só varria subdiretórios. Virou skill de verdade.

### Corrigido

- **O `settings.json` agora é MESCLADO, não sobrescrito.** O README prometia
  isso desde a primeira versão; o `install.sh` fazia o contrário — sobrescrevia
  com um aviso fácil de não ver, e quem tinha `permissions` ou `env` próprios
  perdia tudo. Agora as suas chaves ganham e a lista `allow` vira a união das
  duas.

- **O `CLAUDE.md` que já existe não é mais sobrescrito.** O modelo do kit fica em
  `~/.claude/CLAUDE.kit.md` pra comparar; trocar exige `--force`.

- **O som de "terminou" não quebra mais fora do macOS.** O hook checa se o
  `afplay` existe antes de chamar — no Windows/Git Bash ele simplesmente não faz
  nada, em vez de falhar a cada turno.

- **Os guard-rails de git funcionam rodando do plugin.** Eles procuravam o
  helper em `~/.claude/scripts/hookjson.js` e falham em aberto quando não acham
  — instalado por plugin, isso significaria proteção contra commit na `main`
  desligada em silêncio. Agora resolvem ao lado do próprio script.

- **README dizia "10 skills"** quando eram 12 (hoje são 15).

### Alterado

- A barra de status mostra o contexto em **número absoluto**, não em % da janela.
  Numa janela de 1M, 500k pinta "50%" e parece saudável — quando é meio milhão
  de tokens sendo relidos a cada comando. Verde até 150k, amarelo até 300k.

- Reorganização: skills, comandos, hooks, scripts e templates passaram pra
  `plugin/`. O `marketplace.json` fica em `.claude-plugin/` na raiz. Fonte única
  — não existe mais uma cópia no repositório e outra em `~/.claude` divergindo.

## [0.6.1] — 2026-08-23

### Adicionado

- **Skill `baseline`** — responde *"este app está pronto pra produção?"* em 7 frentes:
  bundle e secrets, RLS, login e permissão, limites de uso, carga e cache,
  observabilidade e gestão de segredos. Dois modos: construir (app novo nasce certo) e
  auditar (app que já está no ar). Traz scripts que **medem** — `doctor` (o que dá pra
  medir), `collect` (mede sem julgar), `render` (relatório com cobertura declarada) e
  `splinter` (os 21 lints de segurança do Supabase, rodados como consulta, sem alterar
  nada no banco).

  A regra que vale levar pra qualquer auditoria: **"não medido" nunca vira "está ok"**, e
  quando não consegue medir nada ela **falha de propósito** — relatório vazio parece
  aprovação, e é o pior resultado possível.

- **Skill `handoff`** — `/handoff` monta o documento de passagem com template fixo e
  âncora de git. A regra que dá valor ao documento: marcar cada afirmação como
  `[verificado: <comando>]` ou `[acreditado]`. Quem assume trata o handoff como contrato
  e não re-confere; crença escrita como fato vira premissa falsa pra tudo depois.

- **`docs/observabilidade.md`** — *"como você descobre que quebrou?"*. Começa pela
  armadilha de ligar `drop: ['console']` antes de ter error tracking, que apaga o único
  rastro que você teria em produção.

### Alterado

- `templates/CLAUDE-global.md` ganha duas regras de custo que valem no dia a dia:
  **screenshot fica na conversa e é relido a cada mensagem seguinte** (tire print
  quando o visual é a pergunta; pra conferir texto ou erro, leia a página como
  texto) e **sessão longa é o que mais consome seu limite** — a cada comando o
  Claude relê a conversa inteira, então três sessões de 1h custam bem menos que
  uma de 3h com o mesmo trabalho. Terminou a tarefa, assunto novo → `/clear`.

- `docs/seguranca.md` passa de 5 para 7 furos comuns: entram **falta de limite de uso**
  (endpoint que chama IA sem `max_tokens` nem cota vira conta impagável) e **"secret" que
  não é secret** (`VITE_`/`NEXT_PUBLIC_` vai pro bundle). Ganha também a seção de ordem —
  as duas armadilhas onde o problema não é o quê, é o quando.
## [0.6.0] — 2026-08-06

### Skill nova: `git-sync` (trabalhar no mesmo repo que outra pessoa)

O Claude Code Desktop não mostra PR, nem branch remota nova, nem avisa que alguém
mexeu nos mesmos arquivos que você. Duas pessoas no mesmo projeto descobrem o
conflito tarde demais — na hora do PR. Essa skill fecha esse buraco.

- **`skills/git-sync`** — `/git-sync` faz `fetch --prune` e atualiza o clone e os
  worktrees **só por fast-forward** (nunca `pull` com merge, nunca `rebase`
  automático, nunca `reset --hard`, nunca commita por você).
- **Modo time, automático**: quando o repo tem 2+ autores na branch principal nos
  últimos 30 dias, o relatório passa a mostrar o que o outro mudou, branches
  remotas ativas, PRs abertos com autor/`mergeable`/review, PRs mergeados na
  janela — e **risco de conflito**: os arquivos que mudaram na `main` e que você
  também tocou. Force com `--team`, desligue com `--no-team`.
- **Avisos acionáveis** (com o comando exato ao lado): branch atrás da `main`,
  commits locais sem push, branch divergida porque os dois commitaram nela, e
  branch local homônima de uma que já existe no GitHub.
- **Protocolo de sessão** documentado na skill: rode ao abrir (antes de escrever
  a primeira linha) e ao fechar (nada pode ficar sem push).
- Roteamento novo em `templates/CLAUDE-global.md` — o Claude carrega a skill
  sozinho quando você diz que vai começar a mexer no projeto.

Opcional: `gh` instalado e autenticado (`gh auth login`). Sem ele tudo funciona,
só não há visão de PR.

## [0.5.1] — 2026-07-28

### Ajustes pra família Claude 5 (Fable/Opus 5)
- **`templates/CLAUDE-global.md`**: 2 regras novas — (1) pedido que parece errado/subótimo:
  o Claude diz em 1 frase e segue como pedido, nunca transforma a tarefa silenciosamente;
  (2) docs/relatórios gerados sem filler (sem seção boilerplate nem resumo redundante).
  Os modelos da família 5 tendem a expandir escopo e inflar relatórios — o controle é por prompt.
- **`commands/revisar.md`**: trocado "não invente problema pra parecer útil" por "reporte tudo
  que encontrar, rankeado por severidade". Em modelo com precisão alta, a instrução conservadora
  fazia subreportar bug real.
- **`skills/orquestracao`**: freio anti-over-delegation (não delegar o que resolve em poucos
  tool calls; sem subagent pra auto-conferência) + dica de `effort` por estágio em `agent()`.

### Docs
- **`docs/programacao-avancada-com-claude.md`**: link de leitura avançada pro repo
  aipromptguide-workflows (workflows multi-agente + Workflow Principles).

## [0.5.0] — 2026-07-15

### Segurança / sanitização
- **Removidas 8 skills internas/de-cliente** que não eram pedagógicas e expunham operação
  interna: `agent-reporting`, `ambientes-clientes`, `n8n-workflow-agent`,
  `pipedrive-automation`, `vamoo-infra`, `vps-hardening-clientes`, `notebooklm`,
  `notebooklm-project-ops`. (Remover `n8n-workflow-agent` também tirou um identificador
  real de projeto Supabase que aparecia num exemplo.)
- Renomeadas `vamoo-{orquestracao,verificacao,worktrees}` → nomes neutros.

### Performance
- **Removido o hook `typecheck.sh`** (rodava `tsc --noEmit` do projeto inteiro a cada
  edição — travava 12-20s). Fica só o `lint-fix.sh`; o type-check vira parte do check
  final antes de "pronto".

### Instalador — reinstalação que CONSERTA o legado
- `install.sh` agora **sobrescreve o `settings.json`** (com backup) em vez de recusar —
  assim quem tinha o hook tsc antigo o perde ao reinstalar. A versão anterior fica em
  `backup-kit-<data>/settings.json` pra reaplicar customizações (permissions/env).
- Mecanismo "fantasma" estendido a **hooks/scripts/comandos** (antes só skills): item
  que saiu do kit é removido da sua instalação com backup — ex: o `typecheck.sh`.
- **Versionamento**: o manifesto guarda a versão (`kit 0.5.0`) e o instalador avisa
  "atualizando de X → Y".

### Config
- `CLAUDE-global.md` enxugado (v5): `grilling` aciona por **implementação grande** (não
  vagueza); removidas as referências órfãs ao plugin `superpowers`; mantidos os modos
  EXPLAIN/MENTOR (é pedagógico).
- README/SECURITY/docs atualizados (17 → 9 skills).

## [0.4.0] — 2026-07-07

### Adicionado
- **Barra de status com visibilidade de GitHub.** A statusline agora mostra, além de
  diretório/branch/contexto: alterações não salvas (`✗`), commits à frente/atrás do
  remoto (`↑`/`↓`), **GitHub conectado** (`gh✓`/`gh✗`) e **PR aberto pra branch** (`PR#`).
  Resolve a cegueira do Claude Code Desktop, que não mostra nada disso visualmente. O
  estado do GitHub é cacheado (~90s) e atualizado em segundo plano — a barra nunca trava
  esperando a rede. Escrita em node puro (`scripts/statusline.js`), roda no Mac e no Windows.
- **Guard-rails de git como arquivos** (`hooks/`, `scripts/`):
  - `check-careful.sh` — pede confirmação antes de `rm -rf` (fora de pastas descartáveis),
    `DROP`/`TRUNCATE`, `git push --force` e `git add -A/-u/.`.
  - `warn-branch-behind.sh` — avisa, ao abrir a sessão, se a branch está atrás do remoto.
  - `warn-worktree-stale.sh` — avisa se o worktree atual já foi mergeado (é lixo) ou se o
    clone principal não está em `main`.
  - `worktree-gc.sh` — utilitário pra limpar worktrees de branches já mergeadas
    (`worktree-gc.sh` = dry-run; `--apply` remove).

### Alterado
- **Fim da dependência de `jq`.** Todos os hooks passaram a ler o JSON do Claude Code via
  **node** (helper `scripts/hookjson.js`) em vez de `jq`. Como o node já é pré-requisito do
  kit (a statusline roda nele), o `jq` sai da lista de dependências — um pré-requisito a
  menos pra instalar. Os hooks de lint/typecheck e a proteção de commit continuam iguais,
  só sem precisar de `jq`.
- **`block-main-commit` virou arquivo robusto** (`hooks/block-main-commit.sh`), no lugar da
  versão inline por substring. Agora resolve o **repo-alvo real** (`git -C <path>` / primeiro
  `cd <path>`) em vez de olhar só o diretório da sessão, e não confunde `git commit` que
  aparece dentro de uma string (grep/echo). O escape `HOTFIX_MAIN=1` segue igual.
- `install.sh` agora instala as pastas `hooks/` e `scripts/`, e o aviso sobre `jq` virou
  aviso sobre `node`/`gh` (as dependências que de fato importam).

## [0.3.0] — 2026-06-11

### Corrigido
- **Hooks de lint/typecheck automático estavam quebrados (no-op silencioso).** Usavam
  `$CLAUDE_FILE_PATH`, que não é uma variável de ambiente oficial do Claude Code — vinha
  sempre vazia, então o eslint/tsc nunca rodava de fato. Agora leem o caminho do arquivo
  do JSON via stdin (`jq -r '.tool_input.file_path'`), conforme a documentação oficial.
  Degradam graciosamente se `jq` não estiver instalado (não rodam, mas não quebram).

### Adicionado
- Hook `PreToolUse` no `settings.json`: **bloqueia `git commit` direto na `main`/`master`**
  (escape `HOTFIX_MAIN=1` pra quando for proposital). Protege do erro clássico de
  commitar na branch errada — comum com vários terminais abertos no mesmo projeto.
  Portável (só `grep` + `git`, sem depender de `jq`).
- `CLAUDE-global.md`: seção sobre rodar vários terminais no mesmo repo (branch por
  sessão, `git add` só dos seus arquivos, conferir `git log` após o commit).
- `install.sh` avisa quando `jq` não está instalado (os hooks de lint/typecheck
  precisam dele) e mostra como instalar.

## [0.2.0] — 2026-06-09

### Segurança
- `python-dotenv` da skill notebooklm atualizado 1.0.0 → 1.2.2 (GHSA-mf9w-mj56-hr94).

### Adicionado
- `install.sh --dry-run` (mostra o que faria) e `--backup-dir` (muda o destino do backup).
- Backup completo: statusline, skills e comandos agora também são salvos em
  `~/.claude/backup-kit-<data>/` antes de sobrescrever (antes só CLAUDE.md/agents.md).
- Manifesto de instalação (`~/.claude/.kit-manifest`): skills removidas do kit em
  versões novas são limpas na reinstalação (com backup), sem tocar nas suas skills próprias.
- CI do próprio kit (valida JSON, shell, Python, links, secrets e dependências).
- `LICENSE` (MIT), `SECURITY.md` e este `CHANGELOG.md`.
- README com badges (CI/licença/release), URL real de clone e seção "Quer ir além?".

### Mudado
- Skill `pipedrive-automation`: frontmatter corrigido (name batia com a pasta) e
  conteúdo reescrito em PT-BR, curado e enxuto.
- Skill `n8n-workflow-agent`: SKILL.md de 2.310 linhas virou roteador curto +
  referências por domínio em `references/` (carrega só o contexto necessário).
- Templates de CI atualizados pra Node 22.
- Hooks do `settings.json` usam `npm exec --no` (só roda eslint/tsc se o projeto
  tiver a ferramenta instalada — não baixa nada por conta própria).
- Skill `agent-reporting`: caminhos configuráveis via `TICKTICK_ENV_FILE` /
  `TICKTICK_PROJECTS_FILE`; sem credencial configurada, avisa e sai sem quebrar.

### Removido
- Permissão `Bash(npm install:*)` do settings.json default — instalar dependência
  nova volta a pedir sua aprovação (mais seguro pra quem está começando).

## [0.1.0] — 2026-06-08

- Versão inicial: CLAUDE.md, agents.md, settings.json, statusline, /revisar,
  /explicar, docs pedagógicas, templates (projeto, CI, Playwright) e 10 skills.
