# Checklist de incidentes — 27 checks que já custaram caro

> Referência da skill `secscan`. Consulte durante as Fases 2 (C2/C3), 4 (C5) e o fim da
> Fase 3 e da Fase 5 (C6), ou quando um finding precisar de precedente. Não é leitura
> obrigatória.

Cada check nasceu de um incidente real num stack Next.js/React + Supabase + n8n: um deploy
que derrubou alertas em silêncio, um cron que falhou por semanas sem ninguém ver, uma view que
entregou dado de todos os clientes. O que está aqui é a parte que vale em qualquer projeto,
com como achar a ferramenta equivalente no repo auditado. Todo comando **localiza**; nenhum
aplica fix. Se a casa tem o comando exato do stack dela, ele está no guia de calibração (ver
"Calibração da casa" na `SKILL.md`).

## C1 — Injeção

Sem item aqui: os oito grupos estão em `c1-injecao.md`, e nenhum tem incidente registrado.

## C2 — Autenticação e autorização (13 itens · a categoria com mais incidentes)

### C2.1 Toda função serverless tem entrada explícita no manifesto, com a política de auth que ela de fato precisa?
- deploy que não acha declaração cai no **default da plataforma**, e o default costuma ser o oposto do que a função server-to-server precisa. Ache o manifesto (`supabase/config.toml`, `vercel.json`, `serverless.yml`, `wrangler.toml`, `*.tf`) e faça o diff entre "funções que existem no disco" e "funções declaradas".

### C2.2 Toda função com auth de gateway desligada valida o chamador internamente?
- desligar a verificação no gateway transforma o endpoint em público; a única defesa passa a ser o código. Enumere os endpoints com auth desligada no manifesto e exija, no corpo de cada um, uma prova de chamador: segredo compartilhado em header, HMAC do payload, ou validação de token.

### C2.3 Toda chamada server-to-server usa o helper de invocação interna, e não `fetch` montado à mão?
- quando existe um helper que carimba a credencial interna, `fetch` na mão é a forma de esquecê-la. Ache o helper (`grep -rl 'internalInvoke\|internal_client\|service_client'`) e liste quem monta a URL de função sem passar por ele.

### C2.4 A guarda de autorização reconhece o scheduler do banco como chamador legítimo?
- job agendado dentro do banco (pg_cron, Hangfire, cron do SO) roda **sem sessão de usuário**: guarda baseada em claim de JWT ou id de usuário fica permanentemente falsa. Antes de pôr guarda em qualquer função, pergunte quem mais a chama — e confirme que alguém observa a taxa de falha do scheduler.

### C2.5 Nenhuma chamada com credencial de serviço depende de função que lê a identidade do usuário?
- cliente admin/service (edge function, MCP, job) não carrega o contexto do usuário, e validar o token antes não muda as chamadas seguintes. A função que decide por "quem é o chamador" quebra para os **dois** lados: devolve vazio quando filtra por `auth.uid()`, ou **falha aberto** quando o helper trata `role = service_role` ou JWT nulo como "pode tudo" (um pentest de 11/2026 achou quatro RPCs de BI vazando assim pelo MCP, não uma). Regra: com `service_role`, o escopo do ator vai **por parâmetro**.
- liste o cruzamento: `baseline/scripts/quem-entra.py` acusa `service_role_rpc_invoker` (arquivo que cria cliente com a chave de serviço × `.rpc()` de função sem `SECURITY DEFINER` que lê o chamador, direto ou num helper). É lista de revisão: leia o corpo de cada uma.
- **semântica da lista de escopo:** `NULL` = sem filtro (só para quem pode tudo), lista vazia = nada. `cardinality(p) = 0 or …` entrega tudo a quem não tem carteira; o `quem-entra.py` acusa como `lista_vazia_sem_filtro`.
- **prova:** teste de paridade, a RPC como `service_role` com o escopo do ator devolve o mesmo que a RPC com o JWT do ator, e escopo vazio devolve 0 (`templates/teste-rls/paridade.test.sql`, rodado pelo `baseline/scripts/testes-rls.sh`). Filtro só por código perde o registro que tem nome e não tem código: a paridade pega, a leitura não.

### C2.6 Todo trigger que escreve em tabela com autorização restritiva roda com privilégio elevado?
- trigger roda com a permissão de quem disparou o DML. Se ele escreve numa tabela com regra restritiva, a operação **do usuário** quebra (não a do trigger). E confirme que a migration que corrige isso está **aplicada no ambiente**, não só no repo.

### C2.7 Toda troca de insert por upsert veio no mesmo PR com o privilégio e a regra de UPDATE?
- upsert é `INSERT … ON CONFLICT DO UPDATE`: o ramo de update exige **privilégio e regra próprios**. Vale em qualquer camada com autorização por linha (RLS, Firestore rules, Hasura permissions). Grep pelo verbo do seu client (`upsert`, `merge`, `save()` com pk) e cruze com a lista de regras por comando.

### C2.8 Antes de `CREATE OR REPLACE` numa função usada por autorização, alguém greppou todas as regras que a chamam?
- redefinir um predicado compartilhado por N regras é **ampliação silenciosa de acesso**: não gera erro, gera leitura a mais. Grep o nome em todo lugar que possa referenciá-lo, inclusive migrations arquivadas e testes, antes de mudar a semântica.

### C2.9 Toda policy que filtra por papel usa a função helper, e não um SELECT direto na tabela de perfis?
- regra sobre a tabela X que faz SELECT em X entra em **recursão infinita** e derruba a tabela inteira, não só a query. Use a função estável/elevada do projeto. Grep o padrão de subselect dentro das definições de policy.

### C2.10 As RPCs internas continuam negadas ao papel do browser depois da última migration que mexeu em GRANT?
- migration de "restaurar grants" costuma conceder mais do que devia, e privilégio default (`ALTER DEFAULT PRIVILEGES`) atinge o que ainda nem existe. Depois de qualquer mexida em GRANT, re-enumere o que o papel anônimo/autenticado consegue executar e compare com uma allowlist versionada. No Supabase o grant nasce do default, então não existe `GRANT ... TO anon` para o grep achar, e `revoke ... from public` não o tira. A enumeração é a Q1 de `baseline/scripts/estado-do-banco.sql`; a comparação com a allowlist versionada do projeto é o `baseline/scripts/allowlist-banco.py --definer` (e `--privilegios` para tabela e view); sem banco, `auditoria-seguranca/scripts/familias-rpc.py` lê as migrations com essa regra.

### C2.11 Toda função com privilégio elevado fixa o `search_path`?
- função que roda como owner sem resolução de nomes fixada é vetor de escalação: quem controla o schema de busca controla qual `tabela` ou `função()` ela chama. O equivalente fora do Postgres é qualquer execução privilegiada herdando `PATH`/classpath do chamador.

### C2.12 A verificação de autorização que **não** roda no CI foi rodada à mão antes deste PR?
- todo repo tem um check que foi removido do CI por motivo de infra e virou disciplina. Ache: `grep -rn 'verify:\|check:' package.json` e compare com os steps do workflow — o que existe no `package.json` e não está no CI é o ponto cego.

### C2.13 A conta usada no teste tem realmente o privilégio que o teste supõe?
- antes de concluir "401/403 = bug de autorização", prove a identidade do lado que testou. Fixture com nome de admin não é admin, e a credencial do seu `.env` local pode não ser a que o runtime enxerga.

## C3 — Exposição de dado (7 itens)

### C3.1 Existe mais de uma policy PERMISSIVE do mesmo comando para o mesmo papel na mesma tabela?
- regras permissivas **se somam com OR**: a mais frouxa vence e torna a restritiva decorativa. Vale pra RLS, IAM e qualquer motor de policy aditivo. Agrupe as regras por (recurso, comando, papel) e olhe todo grupo com mais de uma.

### C3.2 Toda view legível pelo browser que roda como definer tem a porta dentro da definição?
- view no Postgres roda por default como **definer** e **bypassa a RLS da tabela base**; o equivalente noutros bancos é qualquer objeto derivado que herda o privilégio do criador. Isso é legítimo quando a view existe para expor parte de uma tabela que o usuário não lê (status sem o segredo, agregado de BI). O achado é a view definer **sem predicado de porta** no `WHERE` (papel, módulo, dono) quando as irmãs têm; `comment on view` explica o definer, não quem lê. Enumere as views, leia a definição de cada uma e confira os grants de escrita para `anon` e `authenticated`.
- **não receite "troque para invoker" sem medir.** Com `security_invoker = true` a view passa a obedecer a RLS da tabela base: se a base nega tudo ao papel, a view zera para todos. Antes de sugerir, conte o que a view devolve hoje para cada papel (com denominador: `skills/baseline/references/veredito.md`, regra 3). O conserto que não depende da medição é o predicado de porta dentro da view; invoker só junto com a policy equivalente na tabela base.

### C3.3 Acesso público a dado de negócio passa só por função controlada, nunca por regra de leitura para o papel anônimo?
- regra de SELECT para anônimo numa tabela de negócio é **enumeração** via a API REST automática: o cliente pede um id, o atacante pede a coleção. O padrão seguro é uma função que recebe o identificador e devolve só o registro.

### C3.4 Nenhuma variável do prefixo público carrega segredo de servidor?
- o prefixo que o bundler injeta no browser (`VITE_`, `NEXT_PUBLIC_`, `REACT_APP_`, `PUBLIC_`) é **publicação**, não configuração. Liste as usadas de fato no código (não as do `.env`) e confronte com a lista do que pode ser público. Depois confira o artefato buildado, não só a fonte. Ver Fase 1.

### C3.5 Nenhum endpoint de alerta ou webhook está hardcoded em arquivo versionado?
- canal de notificação sem autenticação (ntfy, webhook de Slack/Discord/Teams) é credencial disfarçada de URL: **quem sabe o nome lê e escreve**. Grep os hosts conhecidos em tudo que é versionado, incluindo export de automação e IaC.

### C3.6 O detector de segredo do CI cobre os formatos que **este** stack já vazou?
- detector caseiro só pega o que alguém escreveu nele. Liste os padrões que ele tem e compare com os prefixos que este stack realmente emite (provedor de nuvem, forja de código, LLM, JWT). Onde houver gitleaks, ele é a fonte de verdade — ver Fase 1; este check é sobre o script **extra** do repo.

### C3.7 A mudança de visibilidade mexeu nos dois lugares: a regra no banco **e** o filtro no client?
- quando existe defense-in-depth (regra no servidor + filtro no client), mexer num lado só produz dois bugs opostos: acesso negado a quem devia ver, ou dado no browser de quem não devia. A regra derivada: **filtro em JS nunca é o sigilo** — se o dado não pode chegar ao cliente, a regra do servidor tem que barrar.

## C4 — Validação no boundary de entrada

Sem item aqui: está em `c4-validacao.md`.

## C5 — Dependências (1 item · sem cicatriz de vulnerabilidade)

### C5.1 O CI roda algum audit de dependência?
- detecte o lockfile e rode o audit nativo: `bun.lock`→`bun audit`, `package-lock.json`→`npm audit`, `pnpm-lock.yaml`→`pnpm audit`, `poetry.lock`/`requirements.txt`→`pip-audit`, `Cargo.lock`→`cargo audit`, `go.sum`→`govulncheck`; universal: `osv-scanner scan .`. Depois pergunte se ele **roda no CI**: `grep -rn audit .github/workflows/`. Ver Fase 4 para a execução e para pacote alucinado.

## C6 — Configuração e processo (6 itens)

### C6.1 A URL de callback do provedor de auth bate com a URL real de produção?
- `site_url` e allow-list de redirect erradas quebram o handoff de sessão pós-OAuth e, com `http://` ou glob frouxo, abrem redirect aberto. Compare o **arquivo versionado** com o **estado do provedor**: é drift dos dois lados.

### C6.2 A rotação de um segredo compartilhado atualizou **todos** os consumidores dele?
- segredo compartilhado por N sistemas tem N lugares de atualizar, e o provedor costuma aceitar **um valor válido por vez**: rotacionar num lugar quebra os outros silenciosamente. Antes de fechar a rotação, enumere os consumidores — inclusive valores inline em automação, que nenhum gerenciador de segredo enxerga.

### C6.3 Alguém confirmou que o valor copiado do gerenciador de segredos é o segredo, e não o hash?
- vários gerenciadores listam **digest**, não valor. Copiar o que a listagem mostra produz um `Unauthorized` que parece bug de auth e queima horas. Regra: a listagem serve só para confirmar **existência**; para diagnosticar sem expor valor, compare hashes.

### C6.4 O "dry-run" da migration realmente não aplicou nada em produção?
- envolver um script numa transação externa só é dry-run se o script **não commitar sozinho**. Antes de confiar, grep por transação dentro do arquivo — vale pro `.sql` e pro equivalente do seu migrador (`atomic=False` do Django, `disable_ddl_transaction!` do Rails). E confirme que o que foi aplicado fora do fluxo normal ficou **registrado** na tabela de versões, senão o próximo push tenta de novo.

### C6.5 O CI é gate de verdade, ou vermelho passa?
- separe "o check roda" de "o check bloqueia". Dois lugares: proteção de branch no servidor, na branch padrão de verdade e não em `main` fixo (`gh api "repos/{owner}/{repo}/branches/$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)/protection"` e `gh api "repos/{owner}/{repo}/rulesets"`; 200 = protegida; 404 = sem proteção, segundo a doc do GitHub; 403 com "Upgrade to GitHub Pro" = o plano não permite proteger repo privado, medido num repo em 11/2026: aí o achado é "sem proteção e sem como ter", e a correção é subir de plano ou pôr o gate no workflow de deploy) e `grep -rn 'continue-on-error' .github/workflows/` — step com essa flag é informativo, não gate. Um SAST assim não segura nada.

### C6.6 A permissão base da organização continua `none`?
- quem consegue **ler** o repo é parte da superfície de exposição de segredo. Permissão em forja de código é **aditiva**: criar time restrito não isola ninguém se a base já concede. Cheque a base da org, os colaboradores diretos do repo mais sensível e quais repos são públicos.

## C7 — Armazenamento e segredos em repouso

Sem item aqui: está em `c7-cripto-armazenamento.md`.
