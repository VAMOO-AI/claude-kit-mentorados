# 02 · Banco, RLS e estrutura de permissões

No Supabase o banco **é** a API. Toda tabela em schema exposto ao PostgREST está a
um `fetch` de distância de qualquer um com a anon key — que está no bundle, por
design. RLS não é uma camada extra: é a única camada.

## Contrato

- [ ] **Nenhuma materialized view do schema exposto é legível por `anon` ou
      `authenticated`.** Materialized view **não tem RLS** — não existe policy
      que a proteja. O Supabase concede `ALL ON ALL TABLES IN SCHEMA public` por
      padrão (e o restore depois de um squash de migrations aplica de novo), o que está certo para tabela (a RLS decide a linha) e, para MV,
      **é** o acesso. Quem cria a primeira MV para um dashboard não tem como
      saber que acabou de publicar a tabela inteira.
- [ ] **100% das tabelas em schema exposto têm RLS habilitado.** Sem exceção
      silenciosa.
- [ ] **Toda tabela com RLS tem policy, ou é declarada deny-all intencional** no
      contrato do projeto. RLS ligado sem policy = ninguém lê exceto
      `service_role` — que é seguro, mas quebra no dia em que alguém precisar ler
      e não souber por quê.
- [ ] **Toda função `SECURITY DEFINER` tem `SET search_path`.** Sem isso é vetor
      de escalonamento de privilégio, e é pior quando a função é chamada de dentro
      de uma policy.
- [ ] **`USING (true)` e `security_invoker = false` exigem justificativa
      versionada.** Não são proibidos — são decisões, e decisão sem registro vira
      acidente.
- [ ] **Grants a `anon` inventariados.** Cada objeto legível sem login é uma
      escolha explícita.
- [ ] **Bucket com dado de usuário é privado**, acesso por URL assinada.
- [ ] Migration é a fonte de verdade: **SQL aplicado direto no banco vira
      migration no mesmo dia**, senão prod e repo divergem em silêncio.

## Como implementar

**Tabela nova — os dois statements andam juntos, no mesmo PR:**

```sql
create table public.pedidos (...);
alter table public.pedidos enable row level security;

-- e imediatamente a policy, ou o comentário dizendo que é deny-all de propósito
create policy "pedidos: dono lê"
  on public.pedidos for select to authenticated
  using (owner_id = (select auth.uid()));
```

`(select auth.uid())` em vez de `auth.uid()` puro: o planner avalia uma vez em
vez de por linha. Em tabela grande a diferença é de segundos. É o lint 0003.

**Função `SECURITY DEFINER` — o `set search_path` é parte da assinatura:**

```sql
create or replace function public.is_supervisor()
returns boolean
language sql
security definer
set search_path = ''            -- <- sem isso, a função é um vetor
stable
as $$ select exists (
  select 1 from public.user_profiles
  where id = (select auth.uid()) and role in ('ADMIN','DIRETOR','SUPERVISOR')
) $$;
```

Com `search_path = ''`, todo objeto precisa ser qualificado (`public.x`). É
chato e é o ponto: elimina a possibilidade de alguém plantar um `user_profiles`
num schema que venha antes no path.

**View que precisa furar RLS** — existe caso legítimo (agregação de BI sobre
tabelas que o usuário não lê linha a linha). O que não é legítimo é ela existir
sem registro:

```sql
create view public.v_faturamento_mensal
with (security_invoker = false)   -- roda com privilégio do dono
as select ...;

comment on view public.v_faturamento_mensal is
  'security_invoker=false intencional: agrega erp_faturamento, que o vendedor
   não lê linha a linha. Filtro por vendedor aplicado DENTRO da view.
   Aceito pelo dono do projeto em 2026-08-22. Revisar em 2027-02-22.';
```

O `comment on` é o melhor lugar: viaja com o objeto, aparece no `\d+`, e não
depende de alguém lembrar de abrir um markdown.

**Estrutura de permissões — o formato que funciona:**

| Camada | Onde | Papel |
|---|---|---|
| Papel do usuário | tabela `user_profiles.role` | fonte única |
| Permissão granular | tabela `role_permissions` (papel × chave) | editável sem deploy |
| Decisão de linha | policy RLS | **a que vale** |
| Decisão de tela | constante no front | cosmética — ver pilar 03 |

Papel em enum no código e permissão em tabela é a combinação que envelhece bem:
o enum dá autocomplete e o CHECK, a tabela permite mudar permissão sem release.

## Como provar

**Onde o collect procura.** As migrations são descobertas, não supostas: o `scripts/raizes.sh`
lista toda pasta `migrations/`, `sql/` ou `schemas/` com `.sql` (`src/db/migrations`, `src/sql`,
`<app>/supabase/migrations`), e o motivo da cobertura nomeia as que foram lidas. Confira essa
lista: pasta de SQL que não é migration (consulta de n8n, script avulso) também entra. App em
subpasta (monorepo, `app/` com `package.json` próprio): rode o collect com `--root <pasta>`,
senão os pilares 04 e 05 saem `nao_medido` apontando a subpasta.

Os lints do Supabase Security/Performance Advisor são SQL puro e open-source
(`github.com/supabase/splinter`; 31 no commit fixado). O script `scripts/splinter.sh`
baixa **um commit fixado** em cache e roda cada lint como `select`, dentro de uma
transação `read only` que termina em `rollback`: sem criar o schema `lint`, sem DDL e
sem escrita no banco auditado. Ele usa `psql` com `$SUPABASE_DB_URL_RO` (ou
`$SUPABASE_DB_URL`) e, na falta, o `./scripts/db-query.sh` do projeto, mas só o executor
que devolve o `select` de dentro da transação. Se nenhum devolver, o script sai 97 e o
pilar é `nao_medido`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/splinter.sh"                   # todos
bash "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/splinter.sh" 0013 0010 0011    # só alguns
```

Os que mais importam:

| Lint | Nível | Pega |
|---|---|---|
| `0013_rls_disabled_in_public` | ERROR | tabela exposta sem RLS |
| `0010_security_definer_view` | ERROR | view que fura RLS |
| `0002_auth_users_exposed` | ERROR | `auth.users` legível pela API |
| `0015_rls_references_user_metadata` | ERROR | policy confiando em metadata que o usuário edita |
| `0023_sensitive_columns_exposed` | ERROR | coluna sensível na API |
| `0019_insecure_queue_exposed_in_api` | ERROR | fila pgmq exposta |
| `0021_fkey_to_auth_unique` | ERROR | FK pra `auth` sem unique |
| `0011_function_search_path_mutable` | WARN | `SECURITY DEFINER` sem `search_path` |
| `0028_anon_security_definer_function_executable` | WARN | função `SECURITY DEFINER` que o `anon` executa pela API |
| `0029_authenticated_security_definer_function_executable` | WARN | a mesma, executável por qualquer usuário logado |
| `0024_rls_policy_always_true` | WARN | `USING (true)` |
| `0007_policy_exists_rls_disabled` | INFO | policy escrita mas RLS desligado — o pior dos mundos |
| `0008_rls_enabled_no_policy` | INFO | RLS ligado sem policy (deny-all) |
| `0003_auth_rls_initplan` | WARN | `auth.uid()` sem `select`, reavaliado por linha |
| `0001_unindexed_foreign_keys` / `0005_unused_index` | INFO | ver pilar 05 |

O 0028 e o 0029 são os que mais enganam. Função nova em `public` nasce executável por
`anon` e `authenticated` (default privileges do Supabase), e `revoke ... from public` não
tira esse grant: só `from anon, authenticated` tira. Cada ocorrência é decisão registrada
no contrato (quem chama e por quê), não ruído aceito em bloco. Antes de propor o revoke,
veja se a função é usada dentro de uma policy: nesse caso tire só do `anon`, porque sem o
EXECUTE do `authenticated` a policy passa a falhar para todo mundo.

### O estado vivo, consulta por consulta

Os lints dizem o que está fora do padrão. O que eles não dizem, e foi por onde os pentests de
11/2026 entraram, está em `scripts/estado-do-banco.sql`: dez consultas só de leitura, numa
transação `read only`, cada uma com a regra de leitura no comentário. O secscan e a
auditoria-seguranca apontam para este arquivo em vez de manter cópia.

```bash
psql "$SUPABASE_DB_URL_RO" -X -f "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/estado-do-banco.sql"
```

| Consulta | Pergunta |
|---|---|
| Q1 | Que função `SECURITY DEFINER` o navegador executa, quem é o dono e ela é usada em policy? |
| Q2 | O que `anon` e `authenticated` podem e a RLS não segura (tabela sem RLS, view, `TRUNCATE`)? |
| Q3 | Que policy cita papel global, e ele está num `OR` solto? |
| Q4 | Que tabela tem mais de uma policy liberando `SELECT` (a `FOR ALL` de escrita conta)? |
| Q5 | Que tabela com RLS não tem policy para algum comando (o `DELETE` que responde 204)? |
| Q6 | Que view roda como dono, quem a lê e a definição olha o chamador? |
| Q7 | Que tabela só tem policy permissiva na escrita (papel imposto só no app)? |
| Q8 | Que policy de `storage.objects` não cita posse? |
| Q9 | Quem consegue inserir a própria linha na tabela de membros ou de papéis? |
| Q10 | Que policy de leitura trata inquilino nulo como global? |

Cada consulta localiza, e a leitura decide. Para saber o que um papel **de fato** lê, com o
total ao lado, use `scripts/matriz-rls.sql` (pilar 03): ele personifica um usuário existente
numa transação `read only`, sem token e sem criar conta.

**Lint 0008 não é "seguro" sozinho.** RLS ligada sem policy nega o que a RLS cobre; `TRUNCATE`,
`REFERENCES` e `TRIGGER` ela não cobre, e view definer não tem RLS. Deny-all só vale com a Q2
sem nada para `anon` e `authenticated` naquele objeto.

### Allowlist versionada: a decisão fica no repo, e vence

A Q1 e a Q2 respondem "o que está aberto hoje". A pergunta seguinte é "alguém decidiu isso?".
O projeto guarda a resposta em `./scripts/definer-allowlist.json` (função → papéis que executam)
e `./scripts/privilegios-allowlist.json` (objeto e papel → o que a RLS não segura), e o
`scripts/allowlist-banco.py` compara com o banco vivo, rodando as mesmas Q1 e Q2 (moram em
`scripts/sql/`, e o `estado-do-banco.sql` as inclui):

```bash
python3 "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/allowlist-banco.py" --definer ./scripts/definer-allowlist.json --gerar > ./scripts/definer-allowlist.json
python3 "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/allowlist-banco.py" --definer ./scripts/definer-allowlist.json
python3 "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/allowlist-banco.py" --privilegios ./scripts/privilegios-allowlist.json
```

- O `--gerar` sai com `motivo` vazio de propósito: até alguém escrever motivo, dono e
  `revisar_em`, o item não vale. A regra é a das exceções do contrato
  ([contrato-template.md](contrato-template.md)): sem motivo ou vencido, volta como achado.
- `NAO_LISTADA` é grant vivo sem decisão; `SOBRA` é item que o banco não tem mais (tire, ou o
  próximo grant com o mesmo nome entra já aceito).
- O `collect.sh` roda as duas comparações no pilar 02 quando o arquivo existe e há
  `$SUPABASE_DB_URL_RO`; o gate de migration aceita a mesma allowlist em `--allowlist`.
- Nasceu de um pentest em que o lint 0029 tinha 120 ocorrências aceitas em bloco e o baseline
  aceitava views "fechadas por GRANT" que tinham escrita e `TRUNCATE` para `anon`.

### Medição viva agendada: o gate olha o arquivo, o job olha produção

O CI de PR não tem banco, e a medição à mão envelhece: no mesmo pentest, a última passada viva
tinha três meses e uma tabela sem RLS, com `ALL` para `anon`, estava no ar desde então. O kit
traz o job para o projeto copiar, em `templates/medicao-viva/`:

- `medicao-viva.sh`: splinter, as duas allowlists, os `*.test.sql` de RLS por papel
  ([teste-rls-por-papel.md](teste-rls-por-papel.md)), as functions no ar × pasta × `verify_jwt`
  (`scripts/deploy-diff.sh`) e o Auth com o captcha (`scripts/sonda-auth-viva.sh`). Tudo só
  leitura; o que falta segredo para medir sai "não medido".
- `medicao-viva.yml`: cron semanal no GitHub Actions, que faz checkout do kit numa tag fixa e
  abre ou atualiza **uma** issue só quando o resultado muda em relação à semana anterior, para
  não virar ruído como o 0029.

Projeto com VPS de CI própria ou routine do Claude roda o mesmo `medicao-viva.sh`; o que muda
é só quem agenda.

Sem acesso ao banco, o fallback é estático sobre `supabase/migrations/`:

```bash
# tabelas criadas vs tabelas com RLS; [[:space:]]+ porque migration alinha coluna com tab
# e vários espaços, e o espaço único dava tabela protegida como "nunca protegida"
grep -rhoiE 'create[[:space:]]+table[[:space:]]+(if[[:space:]]+not[[:space:]]+exists[[:space:]]+)?(public\.)?[a-z0-9_]+' supabase/migrations | \
  grep -oiE '[a-z0-9_]+$' | sort -u > /tmp/t.txt
grep -rhoiE 'alter[[:space:]]+table[[:space:]]+(only[[:space:]]+)?(public\.)?[a-z0-9_]+[[:space:]]+enable[[:space:]]+row[[:space:]]+level[[:space:]]+security' supabase/migrations | \
  sed -E 's/.*table[[:space:]]+(only[[:space:]]+)?(public\.)?([a-z0-9_]+)[[:space:]]+enable.*/\3/I' | sort -u > /tmp/r.txt
comm -23 /tmp/t.txt /tmp/r.txt        # criadas e nunca protegidas

# SECURITY DEFINER sem search_path. É por arquivo: migration com duas funções e um só
# search_path passa; quem decide é o lint 0011 (ou o pg_proc) no banco
grep -rli 'security definer' supabase/migrations | while read -r f; do
  grep -qi 'search_path' "$f" || echo "SEM search_path: $f"; done
```

**O fallback estático mente em dois sentidos** e o report tem que dizer isso:
policy aplicada pelo dashboard não está no repo, e migration revertida à mão
ainda está. Estático é `nao_medido` com ressalva, nunca `conforme`.

**O gate de CI do projeto** é a mesma pergunta feita antes do merge, por arquivo inteiro:
`templates/gate-migration/check-migration.py` reprova `CREATE TABLE` em `public` sem o
`ENABLE ROW LEVEL SECURITY` no mesmo arquivo, a mesma tabela sem `revoke` de `anon` que tire
`TRUNCATE`, `REFERENCES` e `TRIGGER` (o default privilege dá os três, e a RLS não cobre nenhum;
`revoke select` ou `revoke ... from public` não bastam), e `SECURITY DEFINER` sem
`SET search_path` na definição de cada função (statement em várias linhas conta, comentário e
corpo de função não). Um `alter default privileges ... revoke ... on tables from anon` numa
migration anterior cobre as tabelas criadas depois dele.
Também reprova view ou materialized view em `public` que roda como o dono e não foi revogada de
`anon` (o conserto não é ligar `security_invoker` às cegas: sem a policy equivalente nas
tabelas, ele zera o dado de todo mundo), `GRANT` de escrita para `anon`, e, com
`--gates <funções de papel do projeto>`, `SECURITY DEFINER` executável pelo navegador cujo
corpo não chama nenhuma delas (função listada na `definer-allowlist.json`, com `--allowlist`,
conta como decidida). Exceção de propósito vai marcada no arquivo, com o motivo.
O projeto copia o script e o `scripts/raizes.sh` desta skill para a mesma pasta, porque o CI
não tem o plugin. Em projeto com legado, o CI roda `--desde origin/<base>`: só a migration nova
é julgada. O cabeçalho do script traz o passo do workflow.

### Drift entre migrations e banco

O banco vivo vence a migration, mas só depois de saber onde os dois divergem. O Supabase CLI
grava em `supabase_migrations.schema_migrations` o prefixo do nome de cada arquivo que ele
aplicou (`<versão>_<nome>.sql`). Rode na pasta que o `raizes.sh` listou (troque
`supabase/migrations`):

```bash
# 1. arquivo sem versão no banco = migration que não chegou em produção
v="$(psql "$SUPABASE_DB_URL_RO" -XAtc 'select version from supabase_migrations.schema_migrations')" && comm -13 <(printf '%s\n' "$v" | sed '/^$/d' | sort) <(ls supabase/migrations | sed -n 's/^\([0-9][0-9]*\)_.*\.sql$/\1/p' | sort)
# 2. versão no banco sem arquivo = aplicada fora do repo, ou arquivo renomeado ou apagado
v="$(psql "$SUPABASE_DB_URL_RO" -XAtc 'select version from supabase_migrations.schema_migrations')" && comm -23 <(printf '%s\n' "$v" | sed '/^$/d' | sort) <(ls supabase/migrations | sed -n 's/^\([0-9][0-9]*\)_.*\.sql$/\1/p' | sort)
```

O `&&` existe porque, sem ele, um `psql` que falha deixa a lista do banco vazia e o primeiro
comando aponta **toda** migration como não aplicada. Erro de "relation does not exist" quer
dizer que o projeto não aplica pelo CLI: o drift fica `nao_medido` com esse motivo, nunca
"nada aplicado". `supabase migration list --db-url "$SUPABASE_DB_URL_RO"` faz a mesma
comparação lado a lado.

**SQL aplicado pelo SQL Editor do dashboard (ou por `psql` direto) não grava nessa tabela.**
A migration rodou, o banco tem a mudança, e o comando 1 continua dizendo "não aplicada"; o
próximo `db push` tenta aplicar de novo. Quem aplica fora do CLI registra a versão em seguida
com `supabase migration repair --status applied <versão>`, e o contrato diz qual dos dois
caminhos o projeto usa. Pasta numerada sem timestamp (`0001_init.sql`) fora do CLI também não
tem o que comparar: registre `nao_medido`.

Versão bater não prova que a policy viva é a do repo: o dashboard muda policy sem migration.
`scripts/drift-policies.py` compara o `pg_policies` vivo com a última definição de cada policy
nas migrations (CREATE, ALTER, DROP POLICY e DROP TABLE, em ordem de arquivo). Ele não conecta
em banco: lê um TSV que você gera com a URL só de leitura (o `psql` está no cabeçalho do
script). `VIVA_SEM_REPO` é policy aplicada à mão, e é o que explica a leitura que o pentest
mede em produção e a matriz local não reproduz. `EXPRESSAO_DIFERE` pede leitura: o Postgres
guarda a expressão reescrita (parênteses, casts), e o script só tira o que é cosmético.

## Armadilhas

| Sintoma | Causa real |
|---|---|
| Query volta 200 com array vazio, sem erro | RLS negou. PostgREST não distingue "não existe" de "não pode ver" — é por design |
| "Object not found" no Storage | Bucket privado + sem URL assinada. Parece 404, é RLS |
| Vendedor via a base inteira | Hook de filtro retornava cedo, e a tabela tinha `USING (true) TO authenticated`. O gate era da UI; a policy autorizava tudo |
| Policy correta, comportamento errado | A função no banco não é a da migration. `select prosrc from pg_proc where proname = '...'` antes de qualquer diagnóstico |
| Migration nova quebrou prod na hora | Deploy do front é automático e foi junto. Migration que muda contrato de coluna entra **antes** do merge |
| Lint acusa `0007` | Alguém escreveu policy e esqueceu do `enable row level security`. A policy existe e não vale nada — pior que não ter |
| Cliente diz que "está tudo com RLS" | Confirme com `0013` no banco real. Migration é intenção, `pg_tables.rowsecurity` é fato |

## Migration que não derruba produção

RLS protege o dado de quem não devia ler. Esta seção protege o dado de quem
devia escrever: a migration certa, aplicada na ordem errada, derruba o app sem
tocar em nenhuma policy. No Supabase o deploy do front é automático e sai junto
com o merge, então "código velho rodando com schema novo" e "código novo
rodando com schema velho" são estados reais, não hipótese.

Checklist antes de aplicar qualquer migration em banco com dado:

- [ ] **Reversível.** Existe o caminho de volta e ele desfaz de verdade — não um
      arquivo `down` vazio. Se a volta perde dado (DROP, TRUNCATE, type que
      trunca), isso está escrito na migration, com o dono que aceitou.
- [ ] **NOT NULL só depois do backfill.** `ALTER TABLE … ADD COLUMN x NOT NULL`
      sem `DEFAULT` falha em tabela com linhas; com `DEFAULT` funciona e esconde
      o problema: toda linha antiga recebe um valor que ninguém escolheu. A
      ordem é ADD COLUMN nullable → backfill em lotes → `SET NOT NULL`. Três
      migrations, não uma.
- [ ] **Índice em tabela viva é `CREATE INDEX CONCURRENTLY`.** Sem o
      CONCURRENTLY o Postgres tranca a tabela pra escrita até o índice
      terminar. Em tabela de 100 mil linhas isso é segundos de app parado; em
      um milhão, minutos. CONCURRENTLY não roda dentro de transação, então a
      migration precisa de uma marcação que o runner respeite (no Supabase CLI,
      um arquivo só com esse statement).
- [ ] **Um ALTER por lock, não cinco.** Vários `ALTER TABLE` na mesma tabela
      viram um só statement com cláusulas separadas por vírgula. Cada ALTER
      separado adquire e solta o lock exclusivo, e cada aquisição espera as
      queries em voo terminarem.
- [ ] **Coluna que some passa por depreciação.** DROP COLUMN só depois que
      nenhum código lê a coluna em produção há pelo menos um deploy. Renomear é
      o mesmo caso com outro nome: o código antigo continua rodando com o nome
      antigo até o próximo deploy terminar. Renomeie criando a nova, copiando,
      trocando o código, e só então dropando a velha.
- [ ] **Foreign key nova tem índice.** O Postgres não cria índice na coluna que
      referencia. Sem ele, todo DELETE ou UPDATE na tabela referenciada faz
      seq scan na referenciadora pra checar a constraint.
- [ ] **A ordem entre schema e código está decidida.** Migration que ADICIONA
      (coluna, tabela, índice) vai antes do merge, porque o código novo
      depende dela e o código velho a ignora. Migration que REMOVE ou RENOMEIA
      vai depois de o código que parou de usar estar em produção. Migration que
      muda contrato de coluna que o front lê (tipo, nome, semântica) é a que
      mais quebra, e é a que o `ship` já exige antes do merge.

O `data-migration` do gstack (garrytan/gstack, MIT) é a origem desta lista; o
que mudou foi tirar Rails e pôr o cenário Supabase.
