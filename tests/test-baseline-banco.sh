#!/usr/bin/env bash
# O pilar 02 da baseline diz o que mediu, o fallback do 02-banco.md acha o que promete, e os
# blocos de comando do SKILL.md rodam linha a linha.
#
# collect.sh: com supabase/migrations/ e migrations/ na mesma raiz só a primeira era lida, e a
# pasta sem nenhum .sql saía "medido" — relatório verde sem uma linha de SQL lida. Sem pasta de
# migration, o motivo não dizia que o RLS ficou sem medir (28/09/2026). A cobertura passa a
# nomear as pastas medidas, e o que não mediu sai "RLS não medido".
#
# 02-banco.md: o fallback de SECURITY DEFINER sem search_path era um `grep -L` sobre stdin, que
# nunca imprime nome de arquivo. O teste roda o bloco copiado da própria referência, então ele
# reprova se o texto voltar a prometer o que o comando não faz.
#
# SKILL.md e 02-banco.md: os blocos definiam `SK=` e `OUT=` numa linha e liam nas seguintes. O shell não
# guarda variável de uma chamada para a outra, e o modelo costuma rodar linha a linha: o
# `$SK/scripts/collect.sh` virava `/scripts/collect.sh`. Nenhuma linha de bloco lê `$SK`/`$OUT`
# que ela mesma não define.
#
# Uso: bash tests/test-baseline-banco.sh [collect.sh] [02-banco.md] [SKILL.md]
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${1:-$RAIZ/plugin/skills/baseline/scripts/collect.sh}"
BANCO="${2:-$RAIZ/plugin/skills/baseline/references/02-banco.md}"
SKILL="${3:-$RAIZ/plugin/skills/baseline/SKILL.md}"
[ -f "$SCRIPT" ] || { echo "script não encontrado: $SCRIPT"; exit 2; }
[ -f "$BANCO" ]  || { echo "referência não encontrada: $BANCO"; exit 2; }
[ -f "$SKILL" ]  || { echo "SKILL.md não encontrado: $SKILL"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq ausente — o collect.sh depende dele"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/baseline-banco.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
trap 'rm -rf "$TMP"' EXIT

ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }

repo() { # repo <nome> — projeto git com um commit; o caminho fica em $R
  R="$TMP/$1"
  git init -q -b main "$R"
  git -C "$R" config user.email t@t; git -C "$R" config user.name t
  git -C "$R" config commit.gpgsign false
  printf '{"name":"fixture"}\n' > "$R/package.json"
  git -C "$R" add package.json
  git -C "$R" commit -qm base
}
arquivo() { # arquivo <caminho> <conteúdo> — grava no repo $R e commita
  mkdir -p "$(dirname "$R/$1")"
  printf '%s\n' "$2" > "$R/$1"
  git -C "$R" add "$1"
  git -C "$R" commit -qm "$1"
}
roda() { # roda <n> [args do collect] — o 07 entra porque mede sempre: o 02 sozinho sai 3
  local n="$1"; shift
  bash "$SCRIPT" --root "$R" --out "$TMP/out-$n" --pilar 02,07 "$@" >"$TMP/stdout-$n" 2>"$TMP/stderr-$n"
  EXIT=$?
  COB="$(jq -r '.coverage[] | select(.pilar=="02" and .check=="rls_migrations") | "\(.status) | \(.reason)"' \
         "$TMP/out-$n/findings.json" 2>/dev/null)"
}

echo "== sem pasta de migration: RLS não medido, com essas palavras =="
repo sem-pasta
roda 1
case "$COB" in
  nao_medido*"RLS não medido"*) ok "rls_migrations: $COB" ;;
  *) falha "rls_migrations sem pasta: ${COB:-<ausente>} (esperado nao_medido com 'RLS não medido')" ;;
esac

echo "== pasta sem nenhum .sql não é medição =="
repo pasta-vazia
arquivo supabase/migrations/.gitkeep ''
roda 2
case "$COB" in
  nao_medido*"RLS não medido"*supabase/migrations*) ok "rls_migrations: $COB" ;;
  *) falha "pasta sem .sql: ${COB:-<ausente>} (esperado nao_medido, 'RLS não medido' e o nome da pasta)" ;;
esac

echo "== as duas pastas na raiz: as duas são lidas, e o relatório nomeia as duas =="
# O `ls -d ... | head -1` antigo ficava com migrations/ (ordem alfabética) e pulava a outra:
# uma tabela sem RLS em cada pasta, e o finding tem que citar as duas.
repo duas-pastas
arquivo supabase/migrations/20260901000000_exposta_a.sql 'create table public.exposta_a (id int);'
arquivo migrations/001_exposta_b.sql 'create table public.exposta_b (id int);
create table public.protegida (id int);
alter table public.protegida enable row level security;'
roda 3
[ "$EXIT" -eq 1 ] && ok "tabela sem RLS: exit 1" || falha "tabela sem RLS saiu $EXIT (esperado 1)"
for t in exposta_a exposta_b; do
  jq -e --arg t "$t" '[.findings[] | select(.pilar=="02" and .severity=="HIGH" and (.detail | test($t)))] | length > 0' \
       "$TMP/out-3/findings.json" >/dev/null 2>&1 \
    && ok "o finding cita $t" || falha "a tabela sem RLS $t não virou finding"
done
jq -e '[.findings[] | select(.pilar=="02" and (.detail | test("protegida")))] | length == 0' \
     "$TMP/out-3/findings.json" >/dev/null 2>&1 \
  && ok "a tabela com RLS não vira finding" || falha "a tabela com RLS virou finding"
case "$COB" in
  medido*supabase/migrations*) ok "o motivo nomeia supabase/migrations: $COB" ;;
  *) falha "o motivo não nomeia supabase/migrations: ${COB:-<ausente>}" ;;
esac
# "migrations" também está dentro de "supabase/migrations": a da raiz vem depois de espaço ou ':'
printf '%s' "$COB" | grep >/dev/null -E '(^|[ :(])migrations' \
  && ok "o motivo nomeia migrations/ da raiz" || falha "o motivo não nomeia migrations/ da raiz: ${COB:-<ausente>}"

echo "== --diff: a cobertura nomeia a pasta da migration medida =="
repo diff-com
BASE="$(git -C "$R" rev-parse HEAD)"
arquivo supabase/migrations/20260902000000_nova.sql 'create table public.nova (id int);
alter table public.nova enable row level security;'
roda 4 --diff "$BASE"
case "$COB" in
  medido*supabase/migrations*) ok "rls_migrations: $COB" ;;
  *) falha "--diff com migration: ${COB:-<ausente>} (esperado medido, com a pasta)" ;;
esac

echo "== --diff sem migration no diff: RLS não medido =="
repo diff-sem
arquivo supabase/migrations/20260903000000_velha.sql 'create table public.velha (id int);
alter table public.velha enable row level security;'
BASE="$(git -C "$R" rev-parse HEAD)"
arquivo src/a.ts 'export const x = 1;'
roda 5 --diff "$BASE"
case "$COB" in
  nao_medido*"RLS não medido"*) ok "rls_migrations: $COB" ;;
  *) falha "--diff sem migration: ${COB:-<ausente>} (esperado nao_medido com 'RLS não medido')" ;;
esac

echo "== 02-banco.md: o fallback de search_path acusa a migration que não tem =="
repo banco
arquivo supabase/migrations/001_com_sp.sql "create function public.a() returns int language sql
security definer set search_path = '' as \$\$ select 1 \$\$;"
arquivo supabase/migrations/002_sem_sp.sql 'create function public.b() returns int language sql
security definer as $$ select 1 $$;'
# o bloco da referência: do comentário do SECURITY DEFINER até o fim do trecho de código
BLOCO="$(awk '/^# SECURITY DEFINER sem search_path/{p=1} p && /^```/{exit} p' "$BANCO")"
if [ -z "$BLOCO" ]; then
  falha "não achei no 02-banco.md o bloco '# SECURITY DEFINER sem search_path'"
else
  SAIDA="$(cd "$R" && bash -c "$BLOCO" 2>&1)"
  case "$SAIDA" in
    *002_sem_sp.sql*) ok "acusa a migration sem search_path" ;;
    *) falha "o bloco não acusou 002_sem_sp.sql; saiu: ${SAIDA:-<vazio>}" ;;
  esac
  case "$SAIDA" in
    *001_com_sp.sql*) falha "acusou 001_com_sp.sql, que tem search_path" ;;
    *) ok "não acusa a que tem search_path" ;;
  esac
fi

echo "== SKILL.md e 02-banco.md: nenhuma linha de bloco lê \$SK ou \$OUT de outra linha =="
presas="$(awk '/^```bash/{b=1; next} b && /^```/{b=0} b' "$SKILL" "$BANCO" \
  | grep -E '\$\{?(SK|OUT)\b' | grep -vE '(^|[;[:space:]])(SK|OUT)=')"
[ -z "$presas" ] && ok "cada linha se basta" \
  || falha "linha que lê variável definida em outra linha: $(printf '%s' "$presas" | head -3)"

echo "== 02-banco.md: o fallback de tabelas criadas aceita tab e vários espaços =="
# Com um espaço literal no regex, `create<TAB>table` nem entrava na lista, e
# `alter table x<TAB>enable row level security` saía "nunca protegida" mesmo protegida.
repo banco-espacos
arquivo supabase/migrations/001_alinhada.sql "$(printf 'create\ttable public.aberta_tab (id int);\ncreate   table   if   not   exists   public.aberta_esp (id int);\ncreate table public.tab_tab (id int);\ncreate table public.espacos (id int);\nalter table public.tab_tab\tenable row level security;\nalter   table   public.espacos   enable   row   level   security;')"
BLOCO="$(awk '/^# tabelas criadas vs tabelas com RLS/{p=1} p{print} p && /^comm /{exit}' "$BANCO")"
if [ -z "$BLOCO" ]; then
  falha "não achei no 02-banco.md o bloco '# tabelas criadas vs tabelas com RLS'"
else
  SAIDA="$(cd "$R" && bash -c "$BLOCO" 2>&1)"
  for t in aberta_tab aberta_esp; do
    case "$SAIDA" in
      *"$t"*) ok "acusa $t, criada sem RLS com separador fora do padrão" ;;
      *) falha "o fallback não acusou $t; saiu: $(printf '%s' "${SAIDA:-<vazio>}" | tr '\n' ' ')" ;;
    esac
  done
  for t in tab_tab espacos; do
    case "$SAIDA" in
      *"$t"*) falha "acusou $t, que tem RLS (separador com tab ou vários espaços)" ;;
      *) ok "não acusa $t, protegida com separador fora do padrão" ;;
    esac
  done
fi

echo "== collect.sh: migration com espaço ou acento no nome é lida =="
# O `$MIG_FILES` sem aspas partia "001 init.sql" em dois caminhos que não existem, e o
# git citava "ação.sql" com escape octal: nos dois casos a tabela sem RLS sumia calada.
repo nomes
arquivo "supabase/migrations/001 init.sql" 'create table public.aberta_espaco (id int);
create policy p on public.aberta_espaco using (true);'
arquivo "supabase/migrations/002 ação.sql" 'create table public.aberta_acento (id int);'
roda 6
for t in aberta_espaco aberta_acento; do
  jq -e --arg t "$t" '[.findings[] | select(.pilar=="02" and .severity=="HIGH" and (.detail | test($t)))] | length > 0' \
       "$TMP/out-6/findings.json" >/dev/null 2>&1 \
    && ok "modo completo: o finding cita $t" || falha "modo completo: a tabela sem RLS $t não virou finding"
done
jq -e '[.findings[] | select(.pilar=="02" and (.title | test("USING \\(true\\)")))] | length > 0' \
     "$TMP/out-6/findings.json" >/dev/null 2>&1 \
  && ok "modo completo: o USING (true) do arquivo com espaço conta" || falha "o USING (true) de '001 init.sql' não contou"

BASE="$(git -C "$R" rev-parse HEAD)"
printf 'create table public.nova_espaco (id int);\n' > "$R/supabase/migrations/003 nova ação.sql"
roda 7 --diff "$BASE"
jq -e '[.findings[] | select(.pilar=="02" and .severity=="HIGH" and (.detail | test("nova_espaco")))] | length > 0' \
     "$TMP/out-7/findings.json" >/dev/null 2>&1 \
  && ok "--diff: a migration untracked com espaço e acento vira finding" \
  || falha "--diff: a tabela de '003 nova ação.sql' não virou finding ($COB)"

echo "== migrations fora de supabase/migrations: a pasta é descoberta, não fixa =="
# Em três pentests de 11/2026 as migrations moravam em src/db/migrations, src/sql e
# <app>/supabase/migrations. O pilar 02 saía nao_medido e a classe mais grave passava calada.
for pasta in src/db/migrations src/sql app/supabase/migrations; do
  nome="desc-$(printf '%s' "$pasta" | tr '/' '-')"
  repo "$nome"
  arquivo "$pasta/001_exposta.sql" 'create table public.exposta_desc (id int);'
  roda "$nome"
  case "$COB" in
    medido*"$pasta"*) ok "$pasta é lida: $COB" ;;
    *) falha "$pasta não foi lida: ${COB:-<ausente>}" ;;
  esac
  jq -e '[.findings[] | select(.pilar=="02" and .severity=="HIGH" and (.detail | test("exposta_desc")))] | length > 0' \
       "$TMP/out-$nome/findings.json" >/dev/null 2>&1 \
    && ok "$pasta: a tabela sem RLS vira finding" || falha "$pasta: a tabela sem RLS não virou finding"
done

echo "== .sql de teste e .sql solto não são migration =="
repo desc-ruido
arquivo src/sql/tests/001_caso.test.sql 'create table public.so_de_teste (id int);'
arquivo docs/consulta.sql 'create table public.so_de_doc (id int);'
roda desc-ruido
case "$COB" in
  nao_medido*"RLS não medido"*) ok "pasta de teste e .sql solto não contam: $COB" ;;
  *) falha "tomou .sql de teste ou de doc por migration: ${COB:-<ausente>}" ;;
esac

echo "== pilar 05: sem pasta de migration, índice é nao_medido, não 'medido: 0' =="
repo idx-sem-pasta
bash "$SCRIPT" --root "$R" --out "$TMP/out-idx" --pilar 05,07 >/dev/null 2>&1
I="$(jq -r '.coverage[] | select(.pilar=="05" and .check=="indices") | "\(.status) | \(.reason)"' "$TMP/out-idx/findings.json" 2>/dev/null)"
case "$I" in nao_medido*) ok "indices: $I" ;; *) falha "indices sem pasta: ${I:-<ausente>} (esperado nao_medido)" ;; esac
repo idx-src-sql
arquivo src/sql/001.sql 'create table public.t (id int); alter table public.t enable row level security;
create index t_id on public.t (id);'
bash "$SCRIPT" --root "$R" --out "$TMP/out-idx2" --pilar 05,07 >/dev/null 2>&1
I="$(jq -r '.coverage[] | select(.pilar=="05" and .check=="indices") | "\(.status) | \(.reason)"' "$TMP/out-idx2/findings.json" 2>/dev/null)"
case "$I" in medido*"1 CREATE INDEX"*src/sql*) ok "indices: $I" ;; *) falha "indices em src/sql: ${I:-<ausente>} (esperado medido, 1 CREATE INDEX, src/sql)" ;; esac

echo "== estado-do-banco.sql e matriz-rls.sql: só leitura, por construção =="
# O CI não tem banco: o que dá para travar aqui é que os dois arquivos abrem transação read
# only, terminam em rollback e não trazem comando que escreve. Eles rodam em produção.
for sql in estado-do-banco.sql matriz-rls.sql; do
  f="$(dirname "$SCRIPT")/$sql"
  [ -f "$f" ] || { falha "$sql não existe ao lado do collect.sh"; continue; }
  grep -qiE '^begin transaction read only;' "$f" && ok "$sql abre transação read only" || falha "$sql não abre 'begin transaction read only;'"
  [ "$(grep -vE '^[[:space:]]*(--|$)' "$f" | tail -1)" = "rollback;" ] && ok "$sql termina em rollback" || falha "$sql não termina em rollback;"
  escreve="$(grep -vE '^[[:space:]]*(--|\\)' "$f" | grep -inE '^[[:space:]]*(insert|update|delete|truncate|drop|alter|create|grant|revoke|copy|call|do|commit|merge)\b' | head -3)"
  [ -z "$escreve" ] && ok "$sql não tem comando que escreve" || falha "$sql tem comando que escreve: $escreve"
  grep -vE '^[[:space:]]*--' "$f" | grep -qiE 'set[[:space:]]+(local[[:space:]]+)?role[[:space:]]+(postgres|service_role|supabase_admin)' \
    && falha "$sql assume papel privilegiado" || ok "$sql não assume papel privilegiado"
done
grep -q 'estado-do-banco.sql' "$BANCO" && ok "02-banco.md aponta o estado-do-banco.sql" || falha "02-banco.md não cita o estado-do-banco.sql"

echo "== drift: o bloco do 02-banco.md separa 'não aplicada' de 'aplicada fora do repo' =="
# Pentests de 26/11: produção tinha o código novo e não tinha as migrations da semana, e a
# referência dizia "o banco vivo vence" sem dar o comando. O bloco roda aqui com um psql
# falso: versão no banco 20260101 e 20260103, arquivos 20260101 e 20260102. Se o psql falha
# (tabela ausente, sem acesso), o bloco não pode listar todo arquivo como "não aplicada".
DRIFT="$(awk '/^### Drift entre migrations e banco/{a=1;next} a&&/^##/{exit} a&&/^```bash/{b=1;next} b&&/^```/{exit} b' "$BANCO")"
if [ -z "$DRIFT" ]; then
  falha "02-banco.md não tem o bloco bash em '### Drift entre migrations e banco'"
else
  grep -q 'SQL Editor' <(awk '/^### Drift entre migrations e banco/{a=1;next} a&&/^##/{exit} a' "$BANCO") \
    && ok "a seção de drift avisa que o SQL Editor não grava em schema_migrations" \
    || falha "a seção de drift não avisa do SQL Editor"
  D="$TMP/drift"; mkdir -p "$D/bin" "$D/supabase/migrations"
  : > "$D/supabase/migrations/20260101_a.sql"; : > "$D/supabase/migrations/20260102_b.sql"
  printf '#!/bin/sh\n[ -n "$PSQL_FALHA" ] && { echo "ERROR: relation does not exist" >&2; exit 1; }\nprintf "20260103\\n20260101\\n"\n' > "$D/bin/psql"
  chmod +x "$D/bin/psql"
  linhas="$(printf '%s\n' "$DRIFT" | grep -vE '^[[:space:]]*(#|$)')"
  n="$(printf '%s\n' "$linhas" | wc -l | tr -d ' ')"
  [ "$n" -ge 2 ] && ok "o bloco tem $n comandos" || falha "o bloco de drift tem $n comando(s), esperado 2"
  l1="$(printf '%s\n' "$linhas" | sed -n 1p)"; l2="$(printf '%s\n' "$linhas" | sed -n 2p)"
  o1="$(cd "$D" && PATH="$D/bin:$PATH" SUPABASE_DB_URL_RO=x bash -c "$l1" 2>/dev/null)"
  o2="$(cd "$D" && PATH="$D/bin:$PATH" SUPABASE_DB_URL_RO=x bash -c "$l2" 2>/dev/null)"
  [ "$o1" = "20260102" ] && ok "1º comando: arquivo sem versão = não aplicada (20260102)" || falha "1º comando devolveu '${o1}', esperado 20260102"
  [ "$o2" = "20260103" ] && ok "2º comando: versão sem arquivo = aplicada fora do repo (20260103)" || falha "2º comando devolveu '${o2}', esperado 20260103"
  f1="$(cd "$D" && PATH="$D/bin:$PATH" SUPABASE_DB_URL_RO=x PSQL_FALHA=1 bash -c "$l1" 2>/dev/null)"
  [ -z "$f1" ] && ok "psql falhou: o bloco não lista todo arquivo como não aplicado" || falha "psql falhou e o bloco listou: $f1"
fi

echo "== gate de migration do template: certo, errado e multilinha =="
# Pentests de 26/11: tabela nova em public sem RLS e função SECURITY DEFINER sem search_path
# entraram por migration e só o pentest viu. O template é o gate que o projeto copia para o
# CI. Lê o arquivo inteiro: statement em várias linhas não pode dar falso positivo, e
# comentário ou corpo de função não podem satisfazer a regra.
GATE_DIR="$RAIZ/plugin/templates/gate-migration"
GATE="$GATE_DIR/check-migration.py"
if [ ! -f "$GATE" ]; then
  falha "template ausente: $GATE"
else
  G="$TMP/gate"; mkdir -p "$G/scripts"
  cp "$GATE" "$G/scripts/"; cp "$(dirname "$SCRIPT")/raizes.sh" "$G/scripts/"
  gate() { # gate <dir-do-projeto> [args] — saída em $GOUT, exit em $GEXIT
    GOUT="$(cd "$1" && shift && python3 "$G/scripts/check-migration.py" "$@" 2>&1)"; GEXIT=$?
  }
  sql() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }

  sql "$G/c/certo.sql" 'create table public.a (id int);
alter table public.a enable row level security;
revoke all on public.a from anon;
create function public.fa() returns int language sql security definer set search_path = '"''"' as $$ select 1 $$;'
  gate "$G/c" certo.sql
  [ "$GEXIT" -eq 0 ] && ok "certo: passa" || falha "certo reprovou ($GEXIT): $GOUT"

  sql "$G/c/errado.sql" 'create table public.b (id int);
create function public.fb() returns int language sql security definer as $$ select 1 $$;'
  gate "$G/c" errado.sql
  [ "$GEXIT" -eq 1 ] && ok "errado: exit 1" || falha "errado saiu $GEXIT: $GOUT"
  printf '%s' "$GOUT" | grep -q 'errado.sql:1.*public\.b' && ok "errado: aponta a tabela b na linha 1" || falha "errado não apontou public.b em errado.sql:1: $GOUT"
  printf '%s' "$GOUT" | grep -q 'errado.sql:2.*fb' && ok "errado: aponta a função fb na linha 2" || falha "errado não apontou fb em errado.sql:2: $GOUT"

  sql "$G/c/multi.sql" 'CREATE TABLE
  IF NOT EXISTS
  "public"."c" (
    id int
  );
ALTER TABLE ONLY
  public.c
  ENABLE ROW LEVEL
  SECURITY;
REVOKE ALL PRIVILEGES
  ON "public"."c"
  FROM anon;
CREATE OR REPLACE FUNCTION public.fc()
RETURNS int
AS $corpo$
  select 1; select 2;
$corpo$
LANGUAGE sql
SECURITY DEFINER
SET search_path
  = public;'
  gate "$G/c" multi.sql
  [ "$GEXIT" -eq 0 ] && ok "multilinha: passa (nome, ENABLE e opções da função em linhas separadas)" || falha "multilinha deu falso positivo ($GEXIT): $GOUT"

  sql "$G/c/comentario.sql" 'create table public.d (id int);
-- alter table public.d enable row level security;
/* alter table public.d enable row level security; */'
  gate "$G/c" comentario.sql
  [ "$GEXIT" -eq 1 ] && ok "ENABLE em comentário não conta" || falha "ENABLE comentado satisfez a regra: $GOUT"

  sql "$G/c/duas.sql" 'create function public.f1() returns int language sql security definer set search_path = public as $$ select 1 $$;
create function public.f2() returns int language plpgsql security definer as $$
begin perform set_config('"'search_path'"', '"''"', true); return 1; end $$;'
  gate "$G/c" duas.sql
  if [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'f2' && ! printf '%s' "$GOUT" | grep -q 'f1'; then
    ok "duas funções, um search_path: reprova só a f2 (search_path no corpo não conta)"
  else falha "duas funções: esperado reprovar só f2 ($GEXIT): $GOUT"; fi

  sql "$G/c/escopo.sql" 'create table e (id int);
create table private.f (id int);
create temp table g (id int);'
  gate "$G/c" escopo.sql
  if [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -qE '(public\.)?e\b' && ! printf '%s' "$GOUT" | grep -qE 'private\.f|\bg\b'; then
    ok "sem schema conta como public; outro schema e temp ficam fora"
  else falha "escopo de schema errado ($GEXIT): $GOUT"; fi

  sql "$G/c/alter-fn.sql" 'create function public.fh() returns int language sql security definer as $$ select 1 $$;
alter function public.fh() set search_path = '"''"';'
  gate "$G/c" alter-fn.sql
  [ "$GEXIT" -eq 0 ] && ok "ALTER FUNCTION ... SET search_path no mesmo arquivo conta" || falha "ALTER FUNCTION com search_path não contou: $GOUT"

  sql "$G/c/marcada.sql" '-- gate-migration: sem-rls public.h tabela fora da API, sem grant para anon e authenticated
create table public.h (id int);
revoke all on public.h from anon, authenticated;'
  gate "$G/c" marcada.sql
  [ "$GEXIT" -eq 0 ] && ok "sem-rls com motivo passa" || falha "a marcação sem-rls com motivo não passou: $GOUT"
  sql "$G/c/marcada-vazia.sql" '-- gate-migration: sem-rls public.h
create table public.h (id int);'
  gate "$G/c" marcada-vazia.sql
  [ "$GEXIT" -eq 1 ] && ok "sem-rls sem motivo reprova" || falha "sem-rls sem motivo passou"

  # descoberta pela raizes.sh, que mora ao lado do script (o CI do projeto não tem o plugin)
  repo gate-raizes
  arquivo src/db/migrations/001_velha.sql 'create table public.velha (id int);'
  BASE_G="$(git -C "$R" rev-parse HEAD)"
  arquivo src/db/migrations/002_nova.sql 'create table public.nova (id int);
alter table public.nova enable row level security;
revoke all on public.nova from anon;'
  gate "$R"
  if [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'src/db/migrations/001_velha.sql'; then
    ok "sem argumento: acha src/db/migrations pela raizes.sh e reprova a velha"
  else falha "sem argumento: não achou ou não reprovou src/db/migrations ($GEXIT): $GOUT"; fi
  gate "$R" --desde "$BASE_G"
  [ "$GEXIT" -eq 0 ] && ok "--desde: só a migration nova é julgada (legado não trava o CI)" || falha "--desde julgou o legado ($GEXIT): $GOUT"
  arquivo src/db/migrations/003_ruim.sql 'create table public.ruim (id int);'
  gate "$R" --desde "$BASE_G"
  [ "$GEXIT" -eq 1 ] && ok "--desde: migration nova errada reprova" || falha "--desde deixou passar a nova errada ($GEXIT): $GOUT"

  # monorepo: o CI roda com working-directory na pasta do app. O raizes.sh devolve caminho
  # relativo a ela e o git diff, relativo à raiz do repo; sem casar os dois, tudo era filtrado
  # e o gate dizia "nenhuma migration nova" com a ruim no diff.
  repo gate-mono
  arquivo app/package.json '{"name":"app"}'
  arquivo app/supabase/migrations/001_ok.sql 'create table public.ok (id int);
alter table public.ok enable row level security;'
  BASE_M="$(git -C "$R" rev-parse HEAD)"
  arquivo app/supabase/migrations/002_ruim.sql 'create table public.ruim_mono (id int);'
  gate "$R/app" --desde "$BASE_M"
  if [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'ruim_mono'; then
    ok "--desde de dentro da pasta do app (monorepo) acha a migration nova"
  else falha "--desde na subpasta deu falso verde ($GEXIT): $GOUT"; fi

  repo gate-vazio
  gate "$R"
  if [ "$GEXIT" -eq 2 ] && printf '%s' "$GOUT" | grep -q 'NÃO MEDIDO'; then
    ok "sem pasta de migration: exit 2 e 'não medido', nunca verde"
  else falha "sem pasta de migration saiu $GEXIT: $GOUT"; fi
  mv "$G/scripts/raizes.sh" "$G/raizes.sh.fora"
  gate "$R"
  [ "$GEXIT" -eq 2 ] && ok "sem raizes.sh ao lado e sem arquivo: exit 2" || falha "sem raizes.sh saiu $GEXIT: $GOUT"
  mv "$G/raizes.sh.fora" "$G/scripts/raizes.sh"
fi
echo "== gate de migration: view legível por anon, escrita concedida a anon, corpo de SECURITY DEFINER =="
# Pentests de 26/11: as views definer e as tabelas tinham escrita e TRUNCATE para anon pelo grant,
# e a função SECURITY DEFINER com search_path certo deixava qualquer autenticado rodar o que só o
# gestor devia. security_invoker não é o conserto automático da view: sem a policy equivalente nas
# tabelas, ele apaga o dado de todo mundo. Por isso a regra pede revoke de anon ou motivo.
if [ -f "$GATE" ]; then
  sql "$G/v/view-aberta.sql" 'create view public.resumo as select 1 as x;'
  gate "$G/v" view-aberta.sql
  [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'public.resumo' && ok "view definer sem revoke de anon reprova" || falha "view definer aberta passou ($GEXIT): $GOUT"
  sql "$G/v/view-revoke.sql" 'create or replace view public.resumo
  as select 1 as x;
revoke all
  on public.resumo
  from anon;'
  gate "$G/v" view-revoke.sql
  [ "$GEXIT" -eq 0 ] && ok "view com revoke de anon (multilinha) passa" || falha "view com revoke de anon reprovou: $GOUT"
  sql "$G/v/view-invoker.sql" 'create view public.resumo with (security_invoker = true) as select 1 as x;
create view public.outra as select 2 as y;
alter view public.outra set (security_invoker = on);'
  gate "$G/v" view-invoker.sql
  [ "$GEXIT" -eq 0 ] && ok "view security_invoker (no WITH ou por ALTER VIEW) passa" || falha "view invoker reprovou: $GOUT"
  sql "$G/v/mview.sql" 'create materialized view public.mv as select 1 as x;'
  gate "$G/v" mview.sql
  [ "$GEXIT" -eq 1 ] && ok "materialized view sem revoke de anon reprova" || falha "materialized view aberta passou: $GOUT"
  sql "$G/v/view-marcada.sql" '-- gate-migration: anon public.vitrine catálogo público, sem dado de usuário
create view public.vitrine as select 1 as x;'
  gate "$G/v" view-marcada.sql
  [ "$GEXIT" -eq 0 ] && ok "view marcada 'anon' com motivo passa" || falha "view marcada reprovou: $GOUT"

  sql "$G/v/grant-escrita.sql" 'grant select, insert
  on public.a to anon;'
  gate "$G/v" grant-escrita.sql
  [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -qi 'anon' && ok "GRANT de escrita para anon reprova (multilinha)" || falha "GRANT INSERT a anon passou ($GEXIT): $GOUT"
  sql "$G/v/grant-all.sql" 'grant all on all tables in schema public to anon, authenticated;'
  gate "$G/v" grant-all.sql
  [ "$GEXIT" -eq 1 ] && ok "GRANT ALL ... TO anon reprova" || falha "GRANT ALL a anon passou: $GOUT"
  sql "$G/v/grant-leitura.sql" 'grant select on public.a to anon;
grant insert on public.a to authenticated;'
  gate "$G/v" grant-leitura.sql
  [ "$GEXIT" -eq 0 ] && ok "GRANT de leitura para anon e de escrita para authenticated passam" || falha "grant legítimo reprovou: $GOUT"
  sql "$G/v/grant-marcado.sql" '-- gate-migration: anon-escreve public.leads formulário público, RLS de insert com check
grant insert on public.leads to anon;'
  gate "$G/v" grant-marcado.sql
  [ "$GEXIT" -eq 0 ] && ok "GRANT de escrita marcado 'anon-escreve' com motivo passa" || falha "grant marcado reprovou: $GOUT"

  DEF='create function public.aprova(p int) returns void language plpgsql security definer set search_path = '"''"' as $$
begin
  if not public.eh_gestor() then raise exception '"'negado'"'; end if;
  update public.t set ok = true where id = p;
end $$;'
  sql "$G/v/def-gate.sql" "$DEF"
  gate "$G/v" def-gate.sql --gates eh_gestor,tem_papel
  [ "$GEXIT" -eq 0 ] && ok "--gates: SECURITY DEFINER que chama o gate passa" || falha "definer com gate reprovou: $GOUT"
  sql "$G/v/def-sem-gate.sql" 'create function public.apaga(p int) returns void language plpgsql security definer set search_path = '"''"' as $$
begin
  -- eh_gestor() no comentário não conta
  if auth.uid() is null then raise exception '"'x'"'; end if;
  delete from public.t where id = p;
end $$;'
  gate "$G/v" def-sem-gate.sql --gates eh_gestor
  [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'apaga' && ok "--gates: auth.uid() is null e gate em comentário não contam" || falha "definer sem gate passou ($GEXIT): $GOUT"
  sql "$G/v/def-servidor.sql" 'create function public.tick() returns void language sql security definer set search_path = '"''"' as $$ select 1 $$;
revoke execute on function public.tick() from public;
revoke execute on function public.tick() from anon, authenticated;'
  gate "$G/v" def-servidor.sql --gates eh_gestor
  [ "$GEXIT" -eq 0 ] && ok "--gates: definer só de servidor (revogada de public, anon e authenticated) passa" || falha "definer revogada reprovou: $GOUT"
  sql "$G/v/def-meia.sql" 'create function public.tick2() returns void language sql security definer set search_path = '"''"' as $$ select 1 $$;
revoke execute on function public.tick2() from anon, authenticated;'
  gate "$G/v" def-meia.sql --gates eh_gestor
  [ "$GEXIT" -eq 1 ] && ok "--gates: revogar só de anon e authenticated não basta (o grant a public continua)" || falha "definer sem revoke de public passou: $GOUT"
  sql "$G/v/def-marcada.sql" '-- gate-migration: definer public.perfil qualquer autenticado lê o próprio perfil, filtro por auth.uid()
create function public.perfil() returns int language sql security definer set search_path = '"''"' as $$ select 1 $$;'
  gate "$G/v" def-marcada.sql --gates eh_gestor
  [ "$GEXIT" -eq 0 ] && ok "--gates: definer marcada com motivo passa" || falha "definer marcada reprovou: $GOUT"
  gate "$G/v" def-sem-gate.sql
  [ "$GEXIT" -eq 0 ] && printf '%s' "$GOUT" | grep -q 'não medido' && ok "sem --gates: corpo de definer sai 'não medido', sem reprovar" || falha "sem --gates: esperado exit 0 com 'não medido' ($GEXIT): $GOUT"
fi

echo "== gate de migration: tabela nova sem revoke de anon (regra 6) =="
# Pentest de 26/11: a tabela nova tinha RLS e mesmo assim anon e authenticated tinham TRUNCATE,
# REFERENCES e TRIGGER pelo default privilege do Supabase. A RLS não cobre nenhum dos três: um
# TRUNCATE pelo navegador apaga a tabela inteira. Revogar só SELECT, ou só de public, não tira.
if [ -f "$GATE" ]; then
  T6='create table public.t6 (id int);
alter table public.t6 enable row level security;'
  sql "$G/r6/sem-revoke.sql" "$T6"
  gate "$G/r6" sem-revoke.sql
  if [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -q 'sem-revoke.sql:1.*public\.t6.*anon'; then
    ok "regra 6: tabela com RLS e sem revoke de anon reprova"
  else falha "regra 6: tabela sem revoke de anon passou ($GEXIT): $GOUT"; fi
  sql "$G/r6/parcial.sql" "$T6
revoke select on public.t6 from anon;"
  gate "$G/r6" parcial.sql
  [ "$GEXIT" -eq 1 ] && ok "regra 6: revoke só de SELECT não basta (TRUNCATE continua)" || falha "regra 6: revoke parcial passou: $GOUT"
  sql "$G/r6/de-public.sql" "$T6
revoke all on public.t6 from public;"
  gate "$G/r6" de-public.sql
  [ "$GEXIT" -eq 1 ] && ok "regra 6: revoke de public não tira o grant de anon" || falha "regra 6: revoke de public passou: $GOUT"
  sql "$G/r6/all.sql" "$T6
revoke all
  on table public.t6
  from anon, authenticated;"
  gate "$G/r6" all.sql
  [ "$GEXIT" -eq 0 ] && ok "regra 6: revoke all de anon (multilinha) passa" || falha "regra 6: revoke all reprovou: $GOUT"
  sql "$G/r6/trio.sql" "$T6
revoke truncate, references, trigger on public.t6 from anon;"
  gate "$G/r6" trio.sql
  [ "$GEXIT" -eq 0 ] && ok "regra 6: revoke de truncate, references e trigger passa" || falha "regra 6: revoke do trio reprovou: $GOUT"
  sql "$G/r6/schema-depois.sql" "$T6
revoke all on all tables in schema public from anon;"
  gate "$G/r6" schema-depois.sql
  [ "$GEXIT" -eq 0 ] && ok "regra 6: revoke em todas as tabelas do schema, depois do create, passa" || falha "regra 6: revoke do schema depois reprovou: $GOUT"
  sql "$G/r6/schema-antes.sql" "revoke all on all tables in schema public from anon;
$T6"
  gate "$G/r6" schema-antes.sql
  [ "$GEXIT" -eq 1 ] && ok "regra 6: revoke do schema ANTES do create não cobre a tabela nova" || falha "regra 6: revoke do schema antes passou: $GOUT"
  sql "$G/r6/default.sql" "alter default privileges in schema public
  revoke all on tables from anon;
$T6"
  gate "$G/r6" default.sql
  [ "$GEXIT" -eq 0 ] && ok "regra 6: alter default privileges antes do create passa" || falha "regra 6: default privileges reprovou: $GOUT"
  sql "$G/r6/marcada.sql" "-- gate-migration: anon public.t6 catálogo público; anon só lê, RLS de select
$T6"
  gate "$G/r6" marcada.sql
  [ "$GEXIT" -eq 0 ] && ok "regra 6: tabela marcada 'anon' com motivo passa" || falha "regra 6: tabela marcada reprovou: $GOUT"

  # default privileges numa migration ANTIGA vale para a nova (--desde só lê a nova)
  repo gate-default
  arquivo supabase/migrations/001_default.sql 'alter default privileges in schema public revoke all on tables from anon;'
  BASE_D="$(git -C "$R" rev-parse HEAD)"
  arquivo supabase/migrations/002_nova.sql "$T6"
  gate "$R" --desde "$BASE_D"
  [ "$GEXIT" -eq 0 ] && ok "regra 6: default privileges de migration antiga cobre a nova no --desde" || falha "regra 6: --desde ignorou o default privileges antigo ($GEXIT): $GOUT"
fi

echo "== allowlist-banco.py: banco vivo × allowlist versionada (definer e privilégios) =="
# Pentest de 26/11: o lint 0029 virou ruído aceito em bloco e o baseline aceitava views "fechadas
# por GRANT" que tinham escrita e TRUNCATE para anon. Cada grant que a RLS não segura precisa de
# item com motivo e revisar_em; vencido ou sem motivo volta como achado. O CI não tem banco: o
# teste usa a saída do psql (-At -F TAB) das consultas Q1 e Q2.
AB="$(dirname "$SCRIPT")/allowlist-banco.py"
if [ ! -f "$AB" ]; then
  falha "script ausente: $AB"
else
  for q in q1-definer q2-fora-da-rls; do
    f="$(dirname "$SCRIPT")/sql/$q.sql"
    [ -f "$f" ] && grep -q "\\\\ir sql/$q.sql" "$(dirname "$SCRIPT")/estado-do-banco.sql" \
      && ok "estado-do-banco.sql inclui sql/$q.sql (um dono só para a consulta)" || falha "sql/$q.sql ausente ou não incluído pelo estado-do-banco.sql"
    escreve="$(grep -vE '^[[:space:]]*(--|\\)' "$f" 2>/dev/null | grep -inE '^[[:space:]]*(insert|update|delete|truncate|drop|alter|create|grant|revoke|copy|call|do|commit|merge)\b' | head -2)"
    [ -z "$escreve" ] && ok "sql/$q.sql não tem comando que escreve" || falha "sql/$q.sql escreve: $escreve"
  done
  A="$TMP/allow"; mkdir -p "$A"
  printf 'aprova(integer)\tpostgres\tt\tt\tf\tf\naprova(text)\tpostgres\tt\tt\tf\tf\nsolta()\tpostgres\tt\tf\tf\tf\n' > "$A/q1.tsv"
  printf '{"itens":[
 {"funcao":"public.aprova","papeis":["anon","authenticated"],"motivo":"chama o gate de papel","dono":"x","revisar_em":"2027-05-30"},
 {"funcao":"public.velha()","papeis":["authenticated"],"motivo":"x","dono":"x","revisar_em":"2027-05-30"}]}\n' > "$A/def.json"
  AOUT="$(python3 "$AB" --definer "$A/def.json" --tsv "$A/q1.tsv" --hoje 2026-12-01 2>&1)"; AEXIT=$?
  [ "$AEXIT" -eq 1 ] && ok "definer: diferença sai 1" || falha "definer saiu $AEXIT: $AOUT"
  printf '%s' "$AOUT" | grep -q '^OK aprova(integer)' && printf '%s' "$AOUT" | grep -q '^OK aprova(text)' \
    && ok "definer: nome sem parênteses cobre as sobrecargas" || falha "definer: sobrecargas não cobertas: $AOUT"
  printf '%s' "$AOUT" | grep -q '^NAO_LISTADA solta(): anon' && ok "definer: função executável fora da allowlist = NAO_LISTADA" || falha "definer: solta() não saiu NAO_LISTADA: $AOUT"
  printf '%s' "$AOUT" | grep -q '^SOBRA velha()' && ok "definer: item que o banco não tem = SOBRA" || falha "definer: velha() não saiu SOBRA: $AOUT"
  printf 'vitrine\tview\tf\tanon\tSELECT\tSELECT\ntrunc\ttabela\tt\tanon\tTRUNCATE\tTRUNCATE\naberta\ttabela\tf\tanon\tSELECT, INSERT, TRUNCATE\tSELECT, INSERT, TRUNCATE\n' > "$A/q2.tsv"
  printf '{"itens":[
 {"objeto":"public.vitrine","papel":"anon","privilegios":["SELECT"],"motivo":"catálogo","revisar_em":"2026-01-01"},
 {"objeto":"trunc","papel":"anon","privilegios":["TRUNCATE"],"motivo":"","revisar_em":"2027-01-01"},
 {"objeto":"aberta","papel":"anon","privilegios":["SELECT"],"motivo":"leitura pública","revisar_em":"2027-01-01"}]}\n' > "$A/priv.json"
  POUT="$(python3 "$AB" --privilegios "$A/priv.json" --tsv "$A/q2.tsv" --hoje 2026-12-01 2>&1)"
  printf '%s' "$POUT" | grep -q '^VENCIDA vitrine (anon)' && ok "privilégios: revisar_em passado = VENCIDA" || falha "vitrine vencida não acusada: $POUT"
  printf '%s' "$POUT" | grep -q '^SEM_MOTIVO trunc (anon)' && ok "privilégios: item sem motivo não vale" || falha "trunc sem motivo não acusado: $POUT"
  printf '%s' "$POUT" | grep -q '^NAO_LISTADA aberta (anon): INSERT, TRUNCATE' && ok "privilégios: escrita além do listado = NAO_LISTADA só do que sobra" || falha "aberta não saiu NAO_LISTADA de INSERT, TRUNCATE: $POUT"
  printf '{"itens":[{"objeto":"vitrine","papel":"anon","privilegios":["SELECT"],"motivo":"catálogo","revisar_em":"2027-01-01"}]}\n' > "$A/ok.json"
  printf 'vitrine\tview\tf\tanon\tSELECT\tSELECT\n' > "$A/q2ok.tsv"
  python3 "$AB" --privilegios "$A/ok.json" --tsv "$A/q2ok.tsv" --hoje 2026-12-01 >/dev/null 2>&1 && ok "privilégios: tudo listado e válido sai 0" || falha "allowlist que bate não saiu 0"
  GOUT2="$(python3 "$AB" --definer "$A/def.json" --tsv "$A/q1.tsv" --gerar 2>&1)"
  printf '%s' "$GOUT2" | jq -e '.itens | length == 3 and all(.motivo == "")' >/dev/null 2>&1 \
    && ok "--gerar: esqueleto com um item por função e motivo vazio (não vale até alguém escrever)" || falha "--gerar não gerou o esqueleto: $GOUT2"
  NOUT="$(env -u SUPABASE_DB_URL -u SUPABASE_DB_URL_RO python3 "$AB" --definer "$A/def.json" 2>&1)"; NEXIT=$?
  [ "$NEXIT" -eq 2 ] && ok "sem banco e sem --tsv: exit 2 (não medido)" || falha "sem banco saiu $NEXIT: $NOUT"
  NOUT="$(python3 "$AB" --definer "$A/nao-existe.json" --tsv "$A/q1.tsv" 2>&1)"; NEXIT=$?
  [ "$NEXIT" -eq 2 ] && printf '%s' "$NOUT" | grep -q -- '--gerar' && ok "sem allowlist: exit 2 e aponta o --gerar" || falha "sem allowlist saiu $NEXIT: $NOUT"
fi
echo "== collect.sh pilar 02: allowlist versionada × banco vivo =="
# psql falso: devolve a Q1 ou a Q2 conforme o -f. O collect só roda com allowlist no repo e
# acesso ao banco; sem um dos dois, a cobertura diz o que falta e como gerar.
repo allow-collect
arquivo supabase/migrations/001.sql 'create table public.t (id int);
alter table public.t enable row level security;'
PB="$TMP/allow-psql"; mkdir -p "$PB"
cat > "$PB/psql" <<'PSQL'
#!/bin/sh
case "$*" in
  *q1-definer*) printf 'solta()\tpostgres\tt\tf\tf\tf\n' ;;
  *q2-fora-da-rls*) printf 't\ttabela\tt\tanon\tTRUNCATE\tTRUNCATE\n' ;;
  *) exit 1 ;;
esac
PSQL
chmod +x "$PB/psql"
env -u SUPABASE_DB_URL -u SUPABASE_DB_URL_RO bash "$SCRIPT" --root "$R" --out "$TMP/out-al0" --pilar 02,07 >/dev/null 2>&1
jq -e '.coverage[] | select(.pilar=="02" and .check=="allowlist_definer" and .status=="nao_medido" and (.reason|test("--gerar")))' "$TMP/out-al0/findings.json" >/dev/null 2>&1 \
  && ok "sem allowlist no repo: allowlist_definer nao_medido, apontando o --gerar" || falha "sem allowlist: cobertura allowlist_definer ausente ou sem o --gerar"
arquivo scripts/definer-allowlist.json '{"itens":[]}'
arquivo scripts/privilegios-allowlist.json '{"itens":[]}'
PATH="$PB:$PATH" SUPABASE_DB_URL=x bash "$SCRIPT" --root "$R" --out "$TMP/out-al1" --pilar 02,07 >/dev/null 2>&1
jq -e '.findings[] | select(.pilar=="02" and (.title|test("allowlist")) and (.detail|test("solta")))' "$TMP/out-al1/findings.json" >/dev/null 2>&1 \
  && ok "função definer fora da allowlist vira finding do pilar 02" || falha "solta() fora da allowlist não virou finding: $(jq -c '[.findings[]|select(.pilar=="02")|.title]' "$TMP/out-al1/findings.json" 2>/dev/null)"
jq -e '.findings[] | select(.pilar=="02" and .severity=="HIGH" and (.detail|test("TRUNCATE")))' "$TMP/out-al1/findings.json" >/dev/null 2>&1 \
  && ok "TRUNCATE para anon fora da allowlist vira HIGH" || falha "TRUNCATE fora da allowlist não virou HIGH"
jq -e '.coverage[] | select(.check=="allowlist_privilegios" and .status=="medido")' "$TMP/out-al1/findings.json" >/dev/null 2>&1 \
  && ok "cobertura allowlist_privilegios medida" || falha "cobertura allowlist_privilegios não saiu medida"
env -u SUPABASE_DB_URL -u SUPABASE_DB_URL_RO bash "$SCRIPT" --root "$R" --out "$TMP/out-al2" --pilar 02,07 >/dev/null 2>&1
jq -e '.coverage[] | select(.check=="allowlist_definer" and .status=="nao_medido" and (.reason|test("banco")))' "$TMP/out-al2/findings.json" >/dev/null 2>&1 \
  && ok "allowlist sem acesso ao banco: nao_medido dizendo que falta o banco" || falha "allowlist sem banco não saiu nao_medido"

if [ -f "$GATE" ]; then
  # o gate da regra 5 aceita a mesma allowlist, com a mesma regra de validade
  printf '{"itens":[{"funcao":"public.apaga(integer)","papeis":["authenticated"],"motivo":"o corpo filtra por dono","revisar_em":"2099-01-01"}]}\n' > "$G/v/def-ok.json"
  printf '{"itens":[{"funcao":"public.apaga","papeis":["authenticated"],"motivo":"","revisar_em":"2099-01-01"}]}\n' > "$G/v/def-sem-motivo.json"
  printf '{"itens":[{"funcao":"public.apaga","papeis":["authenticated"],"motivo":"x","revisar_em":"2020-01-01"}]}\n' > "$G/v/def-vencida.json"
  gate "$G/v" def-sem-gate.sql --gates eh_gestor --allowlist def-ok.json
  [ "$GEXIT" -eq 0 ] && ok "--allowlist: função listada com motivo e data passa na regra 5" || falha "--allowlist válida não contou ($GEXIT): $GOUT"
  gate "$G/v" def-sem-gate.sql --gates eh_gestor --allowlist def-sem-motivo.json
  [ "$GEXIT" -eq 1 ] && ok "--allowlist: item sem motivo não libera a função" || falha "--allowlist sem motivo liberou: $GOUT"
  gate "$G/v" def-sem-gate.sql --gates eh_gestor --allowlist def-vencida.json
  [ "$GEXIT" -eq 1 ] && printf '%s' "$GOUT" | grep -qi 'venc' && ok "--allowlist: item vencido não libera e o gate diz que venceu" || falha "--allowlist vencida liberou ou calou: $GOUT"
  gate "$G/v" def-sem-gate.sql --gates eh_gestor --allowlist nao-existe.json
  [ "$GEXIT" -eq 2 ] && ok "--allowlist que não existe: exit 2 (não medido)" || falha "--allowlist ausente saiu $GEXIT: $GOUT"
fi

echo "== testes-rls.sh e templates/teste-rls: RLS por papel com denominador =="
# Pentest de 26/11: "0 linhas" sem denominador deu falso positivo, e o fail-open da conta sem
# carteira passou. O teste falha em SETUP sem dado, o runner roda só leitura e a prova de
# mordida (ALTER POLICY, lock ACCESS EXCLUSIVE) é recusada fora de banco local.
TR="$(dirname "$SCRIPT")/testes-rls.sh"
TT="$RAIZ/plugin/templates/teste-rls"
for t in papel paridade; do
  f="$TT/$t.test.sql"
  [ -f "$f" ] || { falha "template ausente: $f"; continue; }
  grep -q "SETUP:" "$f" && grep -q "FALHOU:" "$f" && ok "$t.test.sql: falha em SETUP sem dado e em FALHOU com o número" || falha "$t.test.sql sem SETUP:/FALHOU:"
  escreve="$(grep -vE '^[[:space:]]*--' "$f" | grep -inE '^[[:space:]]*((insert|update|delete|truncate|drop|alter|create|grant|revoke|commit)\b|begin[[:space:]]*((transaction|work)[^;]*)?;)' | head -2)"
  [ -z "$escreve" ] && ok "$t.test.sql não escreve nem abre/fecha transação" || falha "$t.test.sql: $escreve"
done
grep -q "não vínculo\|sem vínculo" "$TT/papel.test.sql" && ok "papel.test.sql tem a conta sem vínculo" || falha "papel.test.sql sem a conta sem vínculo"
grep -q "'{}'" "$TT/paridade.test.sql" && ok "paridade.test.sql prova que escopo vazio devolve 0" || falha "paridade.test.sql não testa a lista vazia"
if [ ! -f "$TR" ]; then
  falha "script ausente: $TR"
else
  TB="$TMP/trls"; mkdir -p "$TB/bin" "$TB/t"
  cat > "$TB/bin/psql" <<'PSQL'
#!/bin/sh
case "$*" in *"read only"*) : ;; *) [ -z "$PSQL_RW_OK" ] && { echo "ERROR: escreveu fora da mordida" >&2; exit 3; } ;; esac
case "$*" in
  *setup.test.sql*) echo "ERROR:  SETUP: nenhum ator" >&2; exit 3 ;;
  *falha.test.sql*) echo "ERROR:  FALHOU: vê 8 de 5 dele" >&2; exit 3 ;;
  *) [ -n "$PSQL_MORDIDA" ] && { echo "ERROR:  FALHOU: vê 8 de 5" >&2; exit 3; }; exit 0 ;;
esac
PSQL
  chmod +x "$TB/bin/psql"
  : > "$TB/t/ok.test.sql"
  TO="$(PATH="$TB/bin:$PATH" SUPABASE_DB_URL_RO=x bash "$TR" "$TB/t" 2>&1)"; TE=$?
  [ "$TE" -eq 0 ] && printf '%s' "$TO" | grep -q '^PASSOU' && ok "runner: teste que passa = PASSOU, exit 0, em transação read only" || falha "runner ok saiu $TE: $TO"
  : > "$TB/t/setup.test.sql"
  TO="$(PATH="$TB/bin:$PATH" SUPABASE_DB_URL_RO=x bash "$TR" "$TB/t" 2>&1)"; TE=$?
  [ "$TE" -eq 2 ] && printf '%s' "$TO" | grep -q '^SETUP' && ok "runner: SETUP é não medido (exit 2), nunca verde" || falha "runner com SETUP saiu $TE: $TO"
  : > "$TB/t/falha.test.sql"
  TO="$(PATH="$TB/bin:$PATH" SUPABASE_DB_URL_RO=x bash "$TR" "$TB/t" 2>&1)"; TE=$?
  [ "$TE" -eq 1 ] && printf '%s' "$TO" | grep -q '^FALHOU.*8 de 5' && ok "runner: FALHOU com a mensagem do teste, exit 1" || falha "runner com falha saiu $TE: $TO"
  TO="$(PATH="$TB/bin:$PATH" SUPABASE_DB_URL='postgresql://u@db.prod.exemplo.co:5432/postgres' bash "$TR" --mordida "alter policy p on public.t using (true)" "$TB/t/ok.test.sql" 2>&1)"; TE=$?
  [ "$TE" -eq 2 ] && printf '%s' "$TO" | grep -q '^RECUSADO' && ok "mordida em host remoto é recusada (lock ACCESS EXCLUSIVE)" || falha "mordida remota não foi recusada ($TE): $TO"
  TO="$(PATH="$TB/bin:$PATH" PSQL_RW_OK=1 PSQL_MORDIDA=1 SUPABASE_DB_URL='postgresql://postgres@127.0.0.1:54322/postgres' bash "$TR" --mordida "alter policy p on public.t using (true)" "$TB/t/ok.test.sql" 2>&1)"; TE=$?
  [ "$TE" -eq 0 ] && printf '%s' "$TO" | grep -q '^MORDEU' && ok "mordida local: teste vermelho com a policy aberta = MORDEU, exit 0" || falha "mordida local saiu $TE: $TO"
  TO="$(PATH="$TB/bin:$PATH" PSQL_RW_OK=1 SUPABASE_DB_URL='postgresql://postgres@localhost/postgres' bash "$TR" --mordida "select 1" "$TB/t/ok.test.sql" 2>&1)"; TE=$?
  [ "$TE" -eq 1 ] && printf '%s' "$TO" | grep -q '^NAO_MORDEU' && ok "mordida: teste que passa com a policy aberta = NAO_MORDEU, exit 1" || falha "não mordeu saiu $TE: $TO"
  TO="$(env -u SUPABASE_DB_URL -u SUPABASE_DB_URL_RO PATH="$TB/bin:$PATH" bash "$TR" "$TB/t" 2>&1)"; TE=$?
  [ "$TE" -eq 2 ] && ok "runner sem banco: exit 2" || falha "runner sem banco saiu $TE"
fi

echo "== drift-policies.py: policy viva × última definição nas migrations =="
DP="$(dirname "$SCRIPT")/drift-policies.py"
if [ ! -f "$DP" ]; then
  falha "script ausente: $DP"
else
  repo drift-pol
  arquivo supabase/migrations/001_base.sql 'create table public.t (id int, user_id uuid, papel text);
alter table public.t enable row level security;
create policy "Dono lê" on public.t for select to authenticated using (auth.uid() = user_id);
create policy p2 on public.t for select using (true);
create policy p3 on public.t for update using (false);
create policy p5 on public.t for insert to authenticated with check (auth.uid() = user_id);
create policy p6 on public.t for delete using (papel = '"'admin'"');'
  arquivo supabase/migrations/002_ajuste.sql 'drop policy if exists p2 on public.t;
alter policy p3 on public.t
  using (auth.uid() = user_id);
-- create policy p7 on public.t using (true);'
  printf '%s\n' \
    $'public\tt\tDono lê\tSELECT\tPERMISSIVE\t{authenticated}\t(auth.uid() = user_id)\t' \
    $'public\tt\tp3\tUPDATE\tPERMISSIVE\t{public}\t(auth.uid() = user_id)\t' \
    $'public\tt\tp4\tSELECT\tPERMISSIVE\t{anon}\ttrue\t' \
    $'public\tt\tp6\tALL\tPERMISSIVE\t{public}\t(papel = \'admin\'::text)\t' > "$TMP/vivas.tsv"
  DOUT="$(cd "$R" && python3 "$DP" --vivas "$TMP/vivas.tsv" 2>&1)"; DEXIT=$?
  [ "$DEXIT" -eq 1 ] && ok "drift achado: exit 1" || falha "drift-policies saiu $DEXIT: $DOUT"
  printf '%s' "$DOUT" | grep -q 'VIVA_SEM_REPO.*p4' && ok "p4 só no banco = VIVA_SEM_REPO" || falha "p4 não saiu VIVA_SEM_REPO: $DOUT"
  printf '%s' "$DOUT" | grep -q 'REPO_SEM_VIVA.*p5' && ok "p5 só no repo = REPO_SEM_VIVA" || falha "p5 não saiu REPO_SEM_VIVA: $DOUT"
  printf '%s' "$DOUT" | grep -q 'COMANDO_DIFERE.*p6' && ok "p6 com comando diferente = COMANDO_DIFERE" || falha "p6 não saiu COMANDO_DIFERE: $DOUT"
  printf '%s' "$DOUT" | grep -qE 'Dono lê|p2|p3|p7' && falha "acusou policy que bate (nome entre aspas, drop, alter, comentário): $DOUT" \
    || ok "policy que bate não aparece (aspas no nome, DROP, ALTER POLICY, cast e parênteses do deparse, comentário)"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t\n' public t p3 UPDATE PERMISSIVE '{public}' '(papel = auth.uid()::text)' > "$TMP/vivas2.tsv"
  DOUT2="$(cd "$R" && python3 "$DP" --vivas "$TMP/vivas2.tsv" 2>&1)"
  printf '%s' "$DOUT2" | grep -q 'EXPRESSAO_DIFERE.*p3' && ok "expressão mudada pelo dashboard = EXPRESSAO_DIFERE" || falha "p3 com USING diferente não saiu EXPRESSAO_DIFERE: $DOUT2"
  DOUT3="$(cd "$R" && python3 "$DP" 2>&1)"; DEXIT3=$?
  [ "$DEXIT3" -eq 2 ] && ok "sem --vivas: exit 2 (não medido)" || falha "sem --vivas saiu $DEXIT3: $DOUT3"
fi
grep -q 'drift-policies.py' "$BANCO" && ok "02-banco.md aponta o drift-policies.py" || falha "02-banco.md não cita o drift-policies.py"

grep -q 'gate-migration/check-migration.py' "$BANCO" && ok "02-banco.md aponta o template do gate" || falha "02-banco.md não cita templates/gate-migration/check-migration.py"

echo
if [ "$falhas" -eq 0 ]; then echo "TODOS OS CHECKS PASSARAM"; else echo "$falhas FALHA(S)"; fi
exit "$falhas"
