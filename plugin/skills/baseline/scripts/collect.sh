#!/usr/bin/env bash
# baseline · collect — mede. Não julga.
#
# Emite findings.json com dois arrays: findings (fatos observados) e coverage
# (o que foi medido, o que não foi e por quê). O julgamento — severidade final,
# exceção aceita, falso-positivo — é da fase 2, com o contrato do projeto na mão.
#
# INVARIANTE: se nenhum check rodou, sai com exit 3. Relatório vazio parece
# aprovação, e é o pior resultado possível.
#
#   collect.sh [--out DIR] [--root DIR] [--diff BASE] [--pilar 01,07]
#
#   --diff BASE   o que o diff contra BASE toca, mais o untracked fora do .gitignore (gate do /ship; sem rede)

set -uo pipefail

# Onde a skill mora, resolvido pelo próprio arquivo. Instalada como plugin ela
# fica no cache do marketplace, não num caminho fixo — e o comando de
# reconferência emitido em cada finding precisa apontar para um arquivo real.
SK="$(cd "$(dirname "$0")/.." && pwd)"

OUT="" ; ROOT="$PWD" ; DIFF_BASE="" ; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out)   OUT="${2:-}"; shift 2 ;;
    --root)  ROOT="${2:-}"; shift 2 ;;
    --diff)  DIFF_BASE="${2:-}"; shift 2 ;;
    --pilar) ONLY="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "argumento desconhecido: $1" >&2; exit 2 ;;
  esac
done
cd "$ROOT" 2>/dev/null || { echo "root inválido: $ROOT" >&2; exit 2; }
ROOT="$PWD"
[ -n "$OUT" ] || OUT="/tmp/baseline-$(basename "$ROOT")"
mkdir -p "$OUT"
# O relatório da passada anterior não pode sobrar: com exit 3, quem lê o --out depois o
# tomaria por desta passada.
rm -f "$OUT/findings.json"

# Pré-condição: isto é um projeto? "Não achei CSP" num diretório sem projeto não
# é medição, é ausência de alvo — e sairia como relatório limpo. Invariante 2.
is_project=0
for m in package.json .git supabase src pyproject.toml go.mod Cargo.toml; do
  [ -e "$m" ] && is_project=1 && break
done
if [ $is_project -eq 0 ]; then
  echo "ERRO: $ROOT não parece um projeto (sem package.json, .git, src/, supabase/...)." >&2
  echo "Medir aqui produziria um relatório limpo por ausência de alvo, não por conformidade." >&2
  exit 3
fi

# --diff origin/HEAD quer dizer "a base do repo", e o gate do /ship passa assim. Mas a default
# do GitHub nem sempre é onde o trabalho entra: no kit, o origin/HEAD é o `stable` (o canal do
# marketplace) e todo PR vai para a main. Medido contra o stable, o range levava tudo o que a
# main andou desde ele, e o PR era bloqueado por arquivo que não era dele (25/11/2026, o mesmo
# defeito do git-sync e do worktree-gc). origin/HEAD = X ancestral de origin/main (ou master)
# → a base é a main. `git config git-sync.defaultBranch <b>` fixa a base. Base explícita
# (origin/stable, um sha) é usada como veio.
if [ "$DIFF_BASE" = origin/HEAD ]; then
  _b="$(git config --get git-sync.defaultBranch 2>/dev/null)"
  if [ -n "$_b" ]; then
    git rev-parse --verify -q "refs/remotes/origin/$_b" >/dev/null && DIFF_BASE="origin/$_b"
  else
    _h="$(git symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null)"
    # atalho: canal = ancestral da main ou master, sem ler a config do repo no GitHub; rever se um repo usar outro nome de base
    for _w in origin/main origin/master; do
      [ -n "$_h" ] && [ "$_h" != "$_w" ] || break
      if git rev-parse --verify -q "$_w" >/dev/null && git merge-base --is-ancestor "$_h" "$_w" 2>/dev/null; then
        echo "baseline: --diff origin/HEAD mede contra $_w (origin/HEAD = ${_h#origin/}, ancestral de $_w: o trabalho entra na ${_w#origin/}; outra base: git config git-sync.defaultBranch <branch>)" >&2
        DIFF_BASE="$_w"; break
      fi
    done
  fi
  unset _b _h _w
fi

# Base do --diff que não resolve não é diff vazio. O `git diff` falharia calado, o escopo
# sairia vazio e todo check "mediria" nada: o gate aprovava assim (exit 0, 0 findings).
if [ -n "$DIFF_BASE" ] && ! git rev-parse --verify --quiet "${DIFF_BASE}^{commit}" >/dev/null 2>&1; then
  echo "ERRO: --diff $DIFF_BASE não resolve para um commit em $ROOT." >&2
  echo "Sem base não há diff para medir, e um escopo vazio sairia como gate limpo." >&2
  echo "origin/HEAD ausente? git remote set-head origin --auto — ou passe a branch padrão (origin/main)." >&2
  exit 3
fi

F="$OUT/.findings.ndjson" ; C="$OUT/.coverage.ndjson"
: > "$F" ; : > "$C"
CHECKS_RUN=0     # todos os checks registrados
MEASURED=0       # só os que efetivamente mediram alguma coisa

want() { [ -z "$ONLY" ] || case ",$ONLY," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
jstr() { printf '%s' "${1-}" | tr -d '\000' | jq -Rs .; }

# add_finding pilar sev conf titulo arquivo detalhe recheck ref
add_finding() {
  jq -nc --argjson p "$(jstr "$1")" --argjson s "$(jstr "$2")" --argjson c "$(jstr "$3")" \
        --argjson t "$(jstr "$4")" --argjson f "$(jstr "$5")" --argjson d "$(jstr "$6")" \
        --argjson r "$(jstr "$7")" --argjson e "$(jstr "$8")" \
    '{pilar:$p,severity:$s,confidence:$c,title:$t,file:$f,detail:$d,recheck:$r,ref:$e}' >> "$F"
}
# add_coverage pilar check status tool motivo
add_coverage() {
  CHECKS_RUN=$((CHECKS_RUN+1))
  [ "$3" = "medido" ] && MEASURED=$((MEASURED+1))
  jq -nc --argjson p "$(jstr "$1")" --argjson k "$(jstr "$2")" --argjson s "$(jstr "$3")" \
        --argjson t "$(jstr "$4")" --argjson r "$(jstr "$5")" \
    '{pilar:$p,check:$k,status:$s,tool:$t,reason:$r}' >> "$C"
}

# Escopo de arquivos. Em --diff, o que mudou mais o untracked; senão, tudo que o git rastreia.
# Nenhum `git diff` vê arquivo que ainda não entrou no git: o .env e a migration novos, que o
# próximo `git add -A` leva, passavam pelo gate sem ninguém olhar. O .gitignore decide o que
# fica fora — arquivo ignorado não entra. O pilar 07 lê o untracked nos dois modos.
# Todo git que lista caminho roda com core.quotePath=false: com o padrão, "ação.sql" sai como
# "a\303\247\303\243o.sql", entre aspas, e vira arquivo que não existe.
QGIT=(git -c core.quotePath=false)
UNTRACKED_FILE="$OUT/.untracked"
"${QGIT[@]}" ls-files --others --exclude-standard 2>/dev/null > "$UNTRACKED_FILE"
if [ -n "$DIFF_BASE" ]; then
  SCOPE="$("${QGIT[@]}" diff --name-only --diff-filter=ACMR "$DIFF_BASE"...HEAD 2>/dev/null)"
  [ -n "$SCOPE" ] || SCOPE="$("${QGIT[@]}" diff --name-only --diff-filter=ACMR "$DIFF_BASE" 2>/dev/null)"
  SCOPE="$(printf '%s\n' "$SCOPE"; cat "$UNTRACKED_FILE")"
else
  SCOPE="$("${QGIT[@]}" ls-files 2>/dev/null)"
fi
SCOPE_FILE="$OUT/.scope"; printf '%s\n' "$SCOPE" | grep -v '^$' > "$SCOPE_FILE"
DIFF_MODE=0; [ -n "$DIFF_BASE" ] && DIFF_MODE=1

# No modo --diff o gate é incremental: só interessa o que ESTE diff introduziu.
# Check agregado sobre o repo inteiro (histórico do gitleaks, contagem global de
# ErrorBoundary, CSP do projeto) não pertence a um gate de commit — é lento e
# reprova por dívida que o autor do PR não criou.
global_check() { [ $DIFF_MODE -eq 0 ]; }

# Filtra saída "arquivo:linha:..." mantendo só arquivos do diff.
only_scope() {
  if [ $DIFF_MODE -eq 0 ]; then cat; else
    awk -F: 'NR==FNR{s[$0];next} {p=$1; sub(/^\.\//,"",p); if (p in s) print}' \
      "$SCOPE_FILE" - 2>/dev/null
  fi
}
# Idem para saída que é só o caminho (grep -l, git grep -l, find).
only_scope_paths() {
  if [ $DIFF_MODE -eq 0 ]; then cat; else
    awk 'NR==FNR{s[$0];next} {p=$0; sub(/^\.\//,"",p); if (p in s) print}' \
      "$SCOPE_FILE" - 2>/dev/null
  fi
}

# Onde moram o app e as migrations: descoberto, não suposto (raizes.sh). As duas pastas
# convencionais entram mesmo vazias, para o motivo do nao_medido dizer o nome delas.
RAIZES="$(bash "$SK/scripts/raizes.sh" --root "$ROOT" 2>/dev/null)"
MIG_DIRS=""
for d in supabase/migrations migrations; do [ -d "$d" ] && MIG_DIRS="$MIG_DIRS $d"; done
while IFS=$'\t' read -r _t _d _n; do
  [ "$_t" = MIGRATIONS ] && [ -n "$_d" ] || continue
  case " $MIG_DIRS " in *" $_d "*) : ;; *) MIG_DIRS="$MIG_DIRS $_d" ;; esac
done <<< "$RAIZES"
MIG_DIRS="${MIG_DIRS# }"
# Apps em subpasta (monorepo, app/ com package.json próprio): medir da raiz do git dá 0 hits
# em todo grep, e ausência de pasta não é achado. O motivo do nao_medido aponta o --root.
SUBAPPS="$(printf '%s\n' "$RAIZES" | awk -F'\t' '$1=="APP" && $2!="."{print $2}' | tr '\n' ' ' | sed 's/ $//')"
dica_subapp() { [ -n "$SUBAPPS" ] && printf '; há app em subpasta (%s): rode com --root %s' "$SUBAPPS" "${SUBAPPS%% *}"; }
unset _t _d _n

hits() { # conta linhas não vazias (grep -c sai 1 quando conta 0; o ; true evita "0\n0")
  printf '%s' "${1-}" | grep -c . 2>/dev/null; true
}

# ─────────────────────────────────────────── 01 · frontend
if want 01; then
  # sourcemap presente em build já feito (agregado: não pertence a gate de diff)
  if global_check; then
  # .next/dev e .next/cache são do `next dev` e do cache de build: não vão para o bundle servido
  maps="$(find dist .next build -name '*.map' -not -path '*/node_modules/*' \
            -not -path '.next/dev/*' -not -path '.next/cache/*' 2>/dev/null | head -5)"
  if [ -n "$maps" ]; then
    add_finding 01 HIGH CONFIRMED "Sourcemap presente no diretório de build" \
      "$(printf '%s' "$maps" | head -1)" \
      "Sourcemap servido junto com o bundle publica o código-fonte original. Se for para o error tracker, gere com hidden e apague do diretório publicado." \
      "find dist .next build -name '*.map' 2>/dev/null | head" \
      "pilar 01"
    add_coverage 01 sourcemap medido find ""
  elif [ -d dist ] || [ -d .next ] || [ -d build ]; then
    add_coverage 01 sourcemap medido find ""
  else
    add_coverage 01 sourcemap nao_medido find "sem diretório de build; rode o build antes"
  fi
  fi

  # variável de prefixo público com cara de segredo
  pub="$(grep -nEr '(VITE|NEXT_PUBLIC|PUBLIC|REACT_APP)_[A-Z0-9_]*(KEY|SECRET|TOKEN|PASSWORD)' \
        --include='*.ts' --include='*.tsx' --include='*.js' --include='*.env*' . 2>/dev/null \
        | grep -v node_modules | grep -viE '_ANON_KEY|_PUBLISHABLE|_PUBLIC_KEY|test|spec|__tests__' | only_scope | head -20)"
  # Agrupado por VARIÁVEL, não por ocorrência: a mesma var citada em 13 arquivos
  # é um problema, não treze. Repetir vira ruído e enterra os outros pilares.
  if [ -n "$pub" ]; then
    vars="$(printf '%s' "$pub" | grep -oE '(VITE|NEXT_PUBLIC|PUBLIC|REACT_APP)_[A-Z0-9_]*(KEY|SECRET|TOKEN|PASSWORD)' | sort -u)"
    nv="$(hits "$vars")" ; nocc="$(hits "$pub")"
    add_finding 01 HIGH CONFIRMED "Variável de prefixo público com nome de segredo (${nv:-0})" \
      "$(printf '%s' "$pub" | head -1 | cut -d: -f1,2 | sed 's|^\./||')" \
      "Prefixo público vai para o bundle servido ao browser: se este valor autentica alguma coisa, ele não autentica mais. Variáveis: $(printf '%s' "$vars" | tr '\n' ' '). Ocorrências: ${nocc:-0} — primeira acima." \
      "grep -rnE '(VITE|NEXT_PUBLIC)_[A-Z0-9_]*(KEY|SECRET|TOKEN)' --include='*.ts' src/" \
      "pilar 01"
  fi
  add_coverage 01 prefixo_publico medido grep ""

  # CSP e headers (agregado do projeto)
  if global_check; then
  csp_src=""
  # middleware/proxy: a CSP com nonce do Next nasce lá, não no next.config
  for f in vercel.json next.config.js next.config.mjs next.config.ts public/_headers netlify.toml index.html \
           middleware.ts middleware.js src/middleware.ts src/middleware.js proxy.ts src/proxy.ts; do
    [ -f "$f" ] && grep -qi 'content-security-policy' "$f" 2>/dev/null && csp_src="$csp_src $f"
  done
  # Report-Only não bloqueia nada: só reporta. Quem aplica é o header sem o sufixo. O grep de
  # antes casava os dois, dava a Report-Only como CSP declarada e acusava o 'unsafe-inline' dela
  # como se fosse de política aplicada.
  csp_enf="" ; csp_ro=""
  for f in $csp_src; do
    grep -qiE 'content-security-policy([^-]|$)' "$f" 2>/dev/null && csp_enf="$csp_enf $f"
    grep -qi 'content-security-policy-report-only' "$f" 2>/dev/null && csp_ro="$csp_ro $f"
  done
  if [ -n "$csp_src" ] && [ -z "$csp_enf" ]; then
    add_coverage 01 csp medido grep "só Report-Only em:$csp_ro"
    relata="sem report-uri nem report-to: os relatórios não chegam a lugar nenhum"
    # shellcheck disable=SC2086
    grep -qiE 'report-uri|report-to' $csp_ro 2>/dev/null && relata="com report-uri/report-to"
    add_finding 01 MEDIUM heuristic "CSP só em Report-Only (não bloqueia)" \
      "$(printf '%s' "$csp_ro" | awk '{print $1}')" \
      "Content-Security-Policy-Report-Only reporta a violação e deixa o script rodar. Serve para calibrar a política, com data para virar aplicada. Enquanto isso, aplique o que não depende de nonce (frame-ancestors, base-uri, object-src, form-action) num header Content-Security-Policy. Relatórios: $relata." \
      "curl -sSI https://<dominio> | grep -i content-security-policy" "pilar 01"
  elif [ -n "$csp_src" ]; then
    add_coverage 01 csp medido grep "declarada em:$csp_src${csp_ro:+ (Report-Only também em:$csp_ro)}"
    # CSP aplicada também precisa reportar: sem report-to/report-uri, o XSS que ela barra (e o
    # recurso legítimo que ela quebra) não chega a ninguém (pentest de 26/11).
    # shellcheck disable=SC2086
    if ! grep -qiE 'report-uri|report-to' $csp_enf 2>/dev/null; then
      add_finding 01 LOW heuristic "CSP aplicada sem report-to/report-uri" \
        "$(printf '%s' "$csp_enf" | awk '{print $1}')" \
        "A política bloqueia e ninguém fica sabendo: tentativa de XSS barrada e recurso legítimo quebrado somem calados. Acrescente report-to (com o header Reporting-Endpoints) ou report-uri apontando para um coletor (Sentry, report-uri.com, uma rota própria)." \
        "grep -iE 'report-(uri|to)' $csp_enf" "pilar 01"
    fi
    if grep -hoi "script-src[^;\"]*" $csp_src 2>/dev/null | grep -qi "unsafe-inline"; then
      # Com as duas no repo, o grep não sabe de qual política é o script-src: sai heuristic.
      add_finding 01 MEDIUM "$( [ -n "$csp_ro" ] && echo heuristic || echo CONFIRMED )" "CSP com 'unsafe-inline' em script-src" \
        "$(printf '%s' "$csp_src" | awk '{print $1}')" \
        "script-src com unsafe-inline anula a proteção principal da CSP contra XSS refletido.${csp_ro:+ Há também uma Report-Only declarada: confira de qual das duas é este script-src.}" \
        "grep -o \"script-src[^;]*\" vercel.json" "pilar 01"
    fi
    n_csp="$(printf '%s' "$csp_src" | wc -w | tr -d ' ')"
    if [ "${n_csp:-0}" -gt 1 ]; then
      add_finding 01 MEDIUM heuristic "CSP declarada em mais de um lugar" \
        "$(printf '%s' "$csp_src" | sed 's/^ //')" \
        "A política efetiva é a interseção das cópias. Sem teste que trave a divergência, uma delas envelhece e a feature quebra só em produção." \
        "diff <(grep -o \"Content-Security-Policy.*\" vercel.json) <(grep -o 'content-equiv.*' index.html)" \
        "pilar 01"
    fi
  else
    add_finding 01 MEDIUM CONFIRMED "Nenhuma CSP declarada" "vercel.json" \
      "Sem CSP, qualquer injeção de script executa e pode exfiltrar para qualquer host." \
      "curl -sSI https://<dominio> | grep -i content-security-policy" "pilar 01"
    add_coverage 01 csp medido grep "nenhuma encontrada"
  fi

  # Os outros headers. Só a CSP era medida: nosniff, clickjacking, Referrer-Policy e
  # Permissions-Policy só apareciam no curl manual, e num pentest de 11/2026 faltavam quatro.
  fontes_h=""
  for f in vercel.json next.config.js next.config.mjs next.config.ts public/_headers netlify.toml \
           middleware.ts middleware.js src/middleware.ts src/middleware.js \
           proxy.ts proxy.js src/proxy.ts src/proxy.js; do
    [ -f "$f" ] && fontes_h="$fontes_h $f"
  done
  falta_h=""
  for h in x-content-type-options referrer-policy permissions-policy 'x-frame-options|frame-ancestors'; do
    # shellcheck disable=SC2086
    if [ -z "$fontes_h" ] || ! grep -qiE "$h" $fontes_h 2>/dev/null; then falta_h="$falta_h ${h%%|*}"; fi
  done
  if [ -n "$falta_h" ]; then
    add_finding 01 MEDIUM heuristic "Headers de segurança não declarados:$falta_h" \
      "$( [ -n "$fontes_h" ] && printf '%s' "$fontes_h" | awk '{print $1}' || echo "(nenhum arquivo de headers)" )" \
      "Ler o repo não prova o que a borda serve: header declarado em arquivo importado ou injetado pela plataforma não aparece aqui. Ausente em todo lugar é achado até o curl dizer o contrário. Permissions-Policy: liste só o que o app não usa; negar fullscreen ou autoplay quebra embed de vídeo." \
      "curl -sSI https://<dominio> | grep -iE 'x-content-type|x-frame|frame-ancestors|referrer-policy|permissions-policy'" "pilar 01"
  fi
  add_coverage 01 headers_seguranca medido grep "${fontes_h:+lidos:$fontes_h}${fontes_h:-nenhum arquivo de headers no repo}"
  fi
fi

# ─────────────────────────────────────────── 02 · banco
if want 02; then
  # As duas pastas, quando existem as duas: o `ls -d … | head -1` de antes lia só a primeira em
  # ordem alfabética e dizia "medido" sobre as duas. Pasta sem .sql também não é medição. O
  # motivo da cobertura nomeia o que foi lido — e o que não foi sai "RLS não medido".
  # MIG_DIRS vem da descoberta lá em cima (raizes.sh): supabase/migrations e migrations, mais
  # toda pasta migrations/, sql/ ou schemas/ com .sql (src/db/migrations, src/sql, app/supabase/…).
  if [ -n "$MIG_DIRS" ]; then
    # No modo --diff, só as migrations que ESTE diff traz (untracked inclusive).
    if [ $DIFF_MODE -eq 1 ]; then
      MIG_LIST="$( { grep -E '(supabase/)?migrations/.*\.sql$' "$SCOPE_FILE"
                     for d in $MIG_DIRS; do awk -v d="$d/" 'index($0, d) == 1 && /\.sql$/' "$SCOPE_FILE"; done
                   } 2>/dev/null | sort -u)"
    else
      # shellcheck disable=SC2086
      MIG_LIST="$(find $MIG_DIRS -type f -name '*.sql' -not -path '*/tests/*' -not -path '*/__tests__/*' \
                    -not -path '*/fixtures/*' 2>/dev/null | sort -u)"
    fi
    if [ -z "$MIG_LIST" ]; then
      if [ $DIFF_MODE -eq 1 ]; then
        add_coverage 02 rls_migrations nao_medido grep "RLS não medido: nenhuma migration .sql neste diff ($MIG_DIRS)"
      else
        add_coverage 02 rls_migrations nao_medido grep "RLS não medido: nenhum .sql em $MIG_DIRS"
      fi
    else
    MIG="$(printf '%s\n' "$MIG_LIST" | sed 's|/[^/]*$||' | sort -u | tr '\n' ' ' | sed 's/ $//')"
    sem_sql=""
    if [ $DIFF_MODE -eq 0 ]; then
      for d in $MIG_DIRS; do printf '%s\n' "$MIG_LIST" | grep -q "^$d/" || sem_sql="$sem_sql $d"; done
    fi
    n_sql="$(hits "$MIG_LIST")"
    # Array, não string: "001 init.sql" sem aspas virava dois caminhos que não existem, e a
    # tabela sem RLS dele sumia calada.
    MIG_FILES=()
    while IFS= read -r f; do [ -n "$f" ] && MIG_FILES+=("$f"); done <<< "$MIG_LIST"
    # [[:space:]]+ e não espaço literal: as migrations alinham as colunas
    # ("ALTER TABLE public.deal_tags     ENABLE ROW LEVEL SECURITY") e um regex
    # com espaço único reporta como desprotegida uma tabela que tem RLS.
    created="$(grep -rhoiE 'create[[:space:]]+table[[:space:]]+(if[[:space:]]+not[[:space:]]+exists[[:space:]]+)?([a-z0-9_]+\.)?"?[a-z0-9_]+' "${MIG_FILES[@]}" 2>/dev/null \
      | grep -oiE '[a-z0-9_]+$' | sort -u)"
    rls="$(grep -rhoiE 'alter[[:space:]]+table[[:space:]]+(only[[:space:]]+)?([a-z0-9_]+\.)?"?[a-z0-9_]+"?[[:space:]]+enable[[:space:]]+row[[:space:]]+level[[:space:]]+security' "${MIG_FILES[@]}" 2>/dev/null \
      | sed -E 's/.*table[[:space:]]+(only[[:space:]]+)?([a-z0-9_]+\.)?"?([a-z0-9_]+)"?[[:space:]]+enable.*/\3/I' | sort -u)"
    semrls="$(comm -23 <(printf '%s\n' "$created") <(printf '%s\n' "$rls") 2>/dev/null | grep -v '^$')"
    n="$(hits "$semrls")"
    if [ "${n:-0}" -gt 0 ]; then
      add_finding 02 HIGH heuristic "Tabela criada sem ENABLE ROW LEVEL SECURITY nas migrations ($n)" \
        "$MIG" \
        "Tabela em schema exposto sem RLS é legível por qualquer um com a anon key. Migrations podem não refletir o banco: confirme com o lint 0013. Tabelas: $(printf '%s' "$semrls" | tr '\n' ' ' | cut -c1-300)" \
        "bash $SK/scripts/splinter.sh 0013" "lint 0013_rls_disabled_in_public"
    fi
    add_coverage 02 rls_migrations medido grep "pastas medidas: $MIG ($n_sql .sql, $(hits "$created") CREATE TABLE)${sem_sql:+; sem .sql:$sem_sql}; estático: policy aplicada pelo dashboard não aparece aqui"

    # SECURITY DEFINER sem search_path (bloco de função)
    sd_total="$(grep -rioE 'security definer' "${MIG_FILES[@]}" 2>/dev/null | grep -c . 2>/dev/null; true)"
    sd_sp="$(grep -rioE 'set search_path' "${MIG_FILES[@]}" 2>/dev/null | grep -c . 2>/dev/null; true)"
    if [ "${sd_total:-0}" -gt "${sd_sp:-0}" ]; then
      add_finding 02 MEDIUM heuristic "SECURITY DEFINER sem SET search_path (aprox. $((sd_total - sd_sp)) de $sd_total)" \
        "$MIG" \
        "Função SECURITY DEFINER sem search_path fixo é vetor de escalonamento de privilégio — pior ainda quando é chamada de dentro de uma policy. Contagem aproximada; confirme com o lint 0011." \
        "bash $SK/scripts/splinter.sh 0011" "lint 0011_function_search_path_mutable"
    fi
    add_coverage 02 security_definer medido grep "contagem agregada, não por função"

    ut="$(grep -rn 'using (true)' "${MIG_FILES[@]}" 2>/dev/null | grep -c . 2>/dev/null; true)"
    if [ "${ut:-0}" -gt 0 ]; then
      add_finding 02 MEDIUM CONFIRMED "Policies com USING (true) ($ut ocorrências)" "$MIG" \
        "USING (true) libera todas as linhas para o papel da policy. Pode ser intencional — se for, precisa estar nas exceções aceitas do contrato." \
        "grep -rn 'using (true)' $MIG" "lint 0024_rls_policy_always_true"
    fi
    si="$(grep -rn 'security_invoker *= *false' "${MIG_FILES[@]}" 2>/dev/null | grep -c . 2>/dev/null; true)"
    if [ "${si:-0}" -gt 0 ]; then
      add_finding 02 MEDIUM heuristic "Views com security_invoker = false ($si)" "$MIG" \
        "View com security_invoker=false roda com o privilégio do dono e fura a RLS de quem consulta. Legítimo para agregação de BI; exige justificativa versionada." \
        "bash $SK/scripts/splinter.sh 0010" "lint 0010_security_definer_view"
    fi
    add_coverage 02 policies_permissivas medido grep ""
    fi
  else
    add_coverage 02 rls_migrations nao_medido - "RLS não medido: sem pasta de migration (procurei supabase/migrations/, migrations/ e toda pasta migrations/, sql/ ou schemas/ com .sql)$(dica_subapp)"
  fi

  # Allowlist versionada × banco vivo (allowlist-banco.py, as mesmas Q1 e Q2 do
  # estado-do-banco.sql). Cada grant que o navegador tem e a RLS não segura precisa de item com
  # motivo e revisar_em: o lint 0029 aceito em bloco e as views "fechadas por GRANT" com
  # TRUNCATE para anon (pentest de 26/11) passaram porque ninguém reconferia. Agregado do
  # projeto, só leitura: fora do --diff.
  if global_check; then
    for tipo in definer privilegios; do
      al="scripts/$tipo-allowlist.json"
      if [ ! -f "$al" ]; then
        add_coverage 02 "allowlist_$tipo" nao_medido allowlist-banco "sem $al: gere o esqueleto com python3 $SK/scripts/allowlist-banco.py --$tipo $al --gerar > $al e escreva motivo, dono e revisar_em de cada item"
        continue
      fi
      if [ -z "${SUPABASE_DB_URL_RO:-}${SUPABASE_DB_URL:-}" ]; then
        add_coverage 02 "allowlist_$tipo" nao_medido allowlist-banco "$al existe, mas sem acesso ao banco (\$SUPABASE_DB_URL_RO ou \$SUPABASE_DB_URL)"
        continue
      fi
      ab_out="$(python3 -I "$SK/scripts/allowlist-banco.py" --"$tipo" "$al" 2>&1)"; ab_rc=$?
      if [ $ab_rc -eq 2 ]; then
        add_coverage 02 "allowlist_$tipo" nao_medido allowlist-banco "$(printf '%s' "$ab_out" | head -1)"
        continue
      fi
      add_coverage 02 "allowlist_$tipo" medido allowlist-banco "$(printf '%s' "$ab_out" | tail -1)"
      nl="$(printf '%s\n' "$ab_out" | grep '^NAO_LISTADA' )"
      if [ -n "$nl" ]; then
        if [ "$tipo" = privilegios ]; then
          sev=HIGH; tit="Grant fora da RLS sem item na allowlist ($(hits "$nl"))"
          why="O papel do navegador pode isto e a RLS não segura (escrita em tabela sem RLS ou view, TRUNCATE, REFERENCES, TRIGGER). Revogue, ou ponha na allowlist com motivo e revisar_em."
        else
          sev=MEDIUM; tit="SECURITY DEFINER executável pelo navegador sem item na allowlist ($(hits "$nl"))"
          why="Função que roda como o dono e anon/authenticated executam. Revogue, ou registre na allowlist quem chama e por quê (o corpo precisa de gate de papel)."
        fi
        add_finding 02 "$sev" CONFIRMED "$tit" "$al" "$why $(printf '%s' "$nl" | head -8 | tr '\n' ' ')" \
          "python3 $SK/scripts/allowlist-banco.py --$tipo $al" "allowlist versionada (P3/P4)"
      fi
      vc="$(printf '%s\n' "$ab_out" | grep -E '^(VENCIDA|SEM_MOTIVO)')"
      [ -n "$vc" ] && add_finding 02 MEDIUM CONFIRMED "Item da allowlist vencido ou sem motivo ($(hits "$vc"))" "$al" \
        "Exceção sem motivo ou com revisar_em passado não vale: rode a prova de novo e grave data nova, ou tire o grant. $(printf '%s' "$vc" | head -8 | tr '\n' ' ')" \
        "python3 $SK/scripts/allowlist-banco.py --$tipo $al" "contrato: revisar_em"
      sb="$(printf '%s\n' "$ab_out" | grep '^SOBRA')"
      [ -n "$sb" ] && add_finding 02 LOW CONFIRMED "Item da allowlist que o banco não tem ($(hits "$sb"))" "$al" \
        "Item sobrando aceita de antemão o próximo grant com o mesmo nome. $(printf '%s' "$sb" | head -8 | tr '\n' ' ')" \
        "python3 $SK/scripts/allowlist-banco.py --$tipo $al" "allowlist versionada"
    done
  fi

  if [ -x scripts/db-query.sh ] || [ -n "${SUPABASE_DB_URL:-}" ]; then
    add_coverage 02 lints_banco nao_medido splinter "acesso disponível — rode splinter.sh para medir no banco real"
  else
    add_coverage 02 lints_banco nao_medido splinter "sem acesso ao banco (scripts/db-query.sh ou SUPABASE_DB_URL)"
  fi
fi

# ─────────────────────────────────────────── 03 · auth
if want 03; then
  # Descarta linha de comentário: um comentário que EXPLICA o antipadrão
  # ("o fail-open anterior era `?? ALL_MODULES`") reabria o achado depois de
  # corrigido — e finding que não fecha quando o bug fecha treina a ignorar o gate.
  fo="$(grep -rnE '\?\?\s*(ALL_|Object\.values)' src/ 2>/dev/null \
      | grep -iE 'role|module|permission|access' \
      | grep -vE ':[[:space:]]*(//|\*|/\*)' \
      | only_scope | head -10)"
  if [ -n "$fo" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      add_finding 03 HIGH CONFIRMED "Fail-open em mapa de permissão" \
        "$(printf '%s' "$line" | cut -d: -f1,2)" \
        "Papel desconhecido cai no conjunto máximo. Um papel novo cadastrado no banco nasce vendo tudo, sem erro nenhum." \
        "grep -rn '?? ALL_' src/ | grep -i role" "pilar 03"
    done <<< "$fo"
  fi
  add_coverage 03 fail_open medido grep ""
  add_coverage 03 gate_vs_rls nao_medido curl "exige token de papel restrito — teste manual, ver pilar 03"

  # Quem vira membro: cadastro do Auth, papel vindo do metadata, predicado "autenticado =
  # membro", trigger que cria a linha de acesso, HMAC sem janela, cota em tabela do usuário.
  # Estado efetivo das migrations (a última definição vence). Agregado do projeto: fora do --diff.
  if global_check; then
    if command -v python3 >/dev/null 2>&1; then
      qe="$(python3 -I "$SK/scripts/quem-entra.py" --root "$ROOT" 2>/dev/null)"; qe_rc=$?
      if [ $qe_rc -ne 0 ]; then
        add_coverage 03 quem_entra nao_medido python3 "quem-entra.py saiu $qe_rc"
      else
        while IFS=$'\t' read -r tipo a b c d e; do
          case "$tipo" in
            ACHADO) add_finding 03 "$a" heuristic "$d" "$c" "$e" \
                      "python3 -I $SK/scripts/quem-entra.py --root . | grep -w $b" \
                      "pilar 03 · quem vira membro" ;;
            COBERTURA) add_coverage 03 "$a" "$b" quem-entra "$c" ;;
          esac
        done <<< "$qe"
      fi
    else
      add_coverage 03 quem_entra nao_medido python3 "python3 ausente: cadastro, predicados e triggers não medidos"
    fi
  else
    add_coverage 03 quem_entra nao_medido quem-entra "agregado do projeto: não roda no --diff"
  fi
fi

# ─────────────────────────────────────────── 04 · limites
if want 04; then
  if [ -d supabase/functions ]; then
    sem_auth="" ; total_fn=0
    # Um header só vale como guard quando tem cara de credencial: auth (sem pegar "author"),
    # cookie, secret, token, sign/signature, hmac, hottok, passw, api-key e nomes terminados em
    # -key (x-automation-key). Até 14/12/2026 qualquer headers.get( valia, e função que só lia
    # 'origin' ou 'content-type' e rodava com service_role passava como protegida. O texto vai
    # em minúsculas, numa linha só (headers.get( com o nome na linha de baixo, headers\n.get( e
    # c.req.header( do Hono), e idempotency-key / websocket-key saem antes: terminam em -key
    # mas não provam quem chama. headers.get( com argumento que não é literal (constante,
    # variável) conta como guard: o nome não dá para ler. Sem aspa simples na regex: o recheck
    # a embrulha em aspas simples.
    cred='auth(entic|oriz|[^o])|cookie|secret|token|sign|hmac|hottok|passw|api-?key|[-_]key[^a-z0-9_-]'
    guard_hdr="(headers[[:space:]]*\.[[:space:]]*get|req[[:space:]]*\.[[:space:]]*header)[[:space:]]*\([^)]*($cred)|headers[[:space:]]*\.[[:space:]]*get[[:space:]]*\([[:space:]]*[a-z_]"
    guard_re="$guard_hdr|verifysecret|secretmatches|timingsafeequal|auth\.getuser|auth\.getclaims|verifycronsecret|iscronauthorized|requireauth|assertauth|requireuser"
    guard_ok() { LC_ALL=C tr '\n' ' ' < "$1" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C sed -E 's/(idempotency|websocket)[-_]?key//g' | grep -qE "$guard_re"; }
    for d in supabase/functions/*/; do
      n="$(basename "$d")"; [ "$n" = "_shared" ] && continue
      [ -f "$d/index.ts" ] || continue
      if [ $DIFF_MODE -eq 1 ]; then grep -q "^$d" "$SCOPE_FILE" 2>/dev/null || continue; fi
      total_fn=$((total_fn+1))
      # requireAuth/assertAuth vêm de _shared e são o padrão mais comum de guard —
      # sem eles na lista, função corretamente protegida vira finding HIGH.
      # isCronAuthorized (guard de cron-secret em _shared, fail-closed + tempo constante) é o mesmo caso.
      guard_ok "$d/index.ts" 2>/dev/null || sem_auth="$sem_auth $n"
    done
    if [ -n "$sem_auth" ]; then
      add_finding 04 HIGH heuristic "Edge function sem verificação de identidade aparente" \
        "supabase/functions" \
        "Nenhuma leitura de credencial em header, segredo ou getUser encontrada em:$sem_auth. verify_jwt ligado não resolve: ele só confere que chegou um JWT do projeto, e a chave anon legada (no bundle do front) é um JWT do projeto; função que roda com service_role e não valida o chamador com auth.getUser() ou auth.getClaims() fica aberta a quem tem a anon. Se for pública de propósito, confira que valida o chamador por outro meio. Para as chaves sb_publishable_, confira na doc do Supabase." \
        "for f in supabase/functions/*/index.ts; do case \"\$f\" in */_shared/*) continue;; esac; LC_ALL=C tr '\\n' ' ' < \"\$f\" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C sed -E 's/(idempotency|websocket)[-_]?key//g' | grep -qE '$guard_re' || echo \"\$f\"; done" "pilar 04"
    fi
    add_coverage 04 edge_auth medido grep "$total_fn funções inspecionadas"

    llm_sem=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      grep -qE 'max_tokens|maxOutputTokens|max_output_tokens|max_completion_tokens' "$f" 2>/dev/null || llm_sem="$llm_sem $f"
    done <<< "$(grep -rlE 'chat\.completions\.create|generateContent|messages\.create|/v1/chat/completions' supabase/functions src 2>/dev/null | only_scope_paths | sort -u)"
    if [ -n "$llm_sem" ]; then
      add_finding 04 HIGH CONFIRMED "Chamada de LLM sem teto de tokens" \
        "$(printf '%s' "$llm_sem" | awk '{print $1}')" \
        "Sem max_tokens a resposta pode crescer sem limite. Combinado com ausência de quota por usuário, uma conta comprometida gera custo ilimitado. Arquivos:$llm_sem" \
        "grep -L max_tokens \$(grep -rl 'chat.completions.create' supabase/functions)" "pilar 04"
    fi
    add_coverage 04 llm_max_tokens medido grep ""
  else
    add_coverage 04 edge_auth nao_medido - "sem supabase/functions"
  fi

  # aal2 por edge sensível. Projeto que exige aal2 nas policies e tem edge com service_role que
  # age em nome do usuário (getUser) contorna o MFA por ali: a edge passa por cima da RLS e não
  # confere o aal (pentest de 26/11). Só mede em projeto que usa aal2 em algum lugar. Exceção:
  # "baseline: sem-aal2 <motivo>" num comentário do index.ts.
  if [ -d supabase/functions ]; then
    # shellcheck disable=SC2086
    # A marca de exceção ("baseline: sem-aal2 …") contém "aal2" e não é uso: sai antes do head.
    usa_aal2="$(grep -rnE 'aal2' supabase src app lib $MIG_DIRS 2>/dev/null | grep -v node_modules \
      | grep -vE 'baseline:[[:space:]]*sem-aal2' | head -1 | cut -d: -f1)"
    if [ -z "$usa_aal2" ]; then
      add_coverage 04 edge_aal2 nao_medido grep "o projeto não cita aal2 (sem MFA exigido no banco): nada a cobrar das edges"
    else
      sem_aal="" ; n_sens=0
      for d in supabase/functions/*/; do
        n="$(basename "$d")"; case "$n" in _*) continue ;; esac
        [ -f "$d/index.ts" ] || continue
        if [ $DIFF_MODE -eq 1 ]; then grep -q "^$d" "$SCOPE_FILE" 2>/dev/null || continue; fi
        grep -qE 'SERVICE_ROLE|service_role' "$d/index.ts" 2>/dev/null || continue
        grep -qE 'getUser|requireUser|requireAuth|assertAuth' "$d/index.ts" 2>/dev/null || continue
        n_sens=$((n_sens+1))
        grep -qE 'baseline:[[:space:]]*sem-aal2[[:space:]]+[^[:space:]]' "$d/index.ts" 2>/dev/null && continue
        achou=0
        for f in "$d/index.ts" $(grep -oE "from ['\"]\.\./_shared/[^'\"]+" "$d/index.ts" 2>/dev/null | sed -E "s#from ['\"]\.\./#supabase/functions/#"); do
          grep -qE '\baal\b|aal2|getAuthenticatorAssuranceLevel' "$f" 2>/dev/null && { achou=1; break; }
        done
        [ $achou -eq 0 ] && sem_aal="$sem_aal $n"
      done
      if [ -n "$sem_aal" ]; then
        add_finding 04 MEDIUM heuristic "Edge com service_role que age pelo usuário sem conferir aal2" "supabase/functions" \
          "O projeto exige aal2 (citado em $usa_aal2), mas estas edges validam o usuário e usam a chave de serviço sem olhar o aal do JWT:$sem_aal. A chave de serviço passa por cima da RLS que cobra o MFA. Confira o aal (claim 'aal' do JWT ou getAuthenticatorAssuranceLevel) ou marque 'baseline: sem-aal2 <motivo>' no index.ts." \
          "grep -L aal supabase/functions/*/index.ts" "pilar 04"
      fi
      add_coverage 04 edge_aal2 medido grep "$n_sens edges com service_role e getUser; o aal é procurado no index.ts e no _shared que ele importa"
    fi
  fi

  # Rate limit por RPC que anon executa. O check de baixo passa com UMA ocorrência em qualquer
  # lugar do repo; a RPC SECURITY DEFINER que o navegador chama sem login é endpoint público
  # sem rota, e cada uma precisa do limite dela (pentest de 26/11). Quem executa sai do
  # familias-rpc.py da auditoria-seguranca, que modela o grant padrão do Supabase.
  if global_check && [ -n "$MIG_DIRS" ]; then
    FR="$SK/../auditoria-seguranca/scripts/familias-rpc.py"
    if ! command -v python3 >/dev/null 2>&1 || [ ! -f "$FR" ]; then
      add_coverage 04 rpc_anon_limite nao_medido familias-rpc "python3 ou familias-rpc.py ausente"
    else
      exp="$(python3 -I "$FR" --root "$ROOT" 2>/dev/null | grep '^EXPOSTA')"
      sem_lim="$(printf '%s\n' "$exp" | awk -F'\t' '$4=="definer=sim" && $5=="limite=nao" {print $2}')"
      if [ -n "$sem_lim" ]; then
        add_finding 04 MEDIUM heuristic "RPC SECURITY DEFINER que anon executa sem rate limit ($(hits "$sem_lim"))" "$(printf '%s\n' "$exp" | awk -F'\t' '$4=="definer=sim" && $5=="limite=nao" {print $3; exit}')" \
          "Endpoint público sem login (/rest/v1/rpc/<nome>), e o corpo não chama limitador: enumeração e custo à vontade. Revogue de anon se o navegador sem login não precisa, ou chame o limitador no corpo. Funções: $(printf '%s' "$sem_lim" | head -15 | tr '\n' ' ')" \
          "python3 -I $FR --root . | grep ^EXPOSTA" "pilar 04"
      fi
      add_coverage 04 rpc_anon_limite medido familias-rpc "$(hits "$exp") RPCs que anon executa (estado efetivo das migrations); limite = o corpo chama rate_limit/throttle"
    fi
  fi

  # Rate limit IMPOSTO, não SOFRIDO. Tratar o 429 de um fornecedor
  # (TemplatesRateLimitError, RateLimitError) não é impor limite ao próprio
  # endpoint — e casar com isso produz um falso negativo tranquilizador.
  # Só padrões de IMPOSIÇÃO. '429,' solto casa com coordenada geográfica
  # (-49.6210429,) e 'Retry-After' sem aspas casa com o header sendo LIDO de um
  # fornecedor. Ambos produziriam um "tem rate limit" falso.
  if global_check; then
  # Só procura onde há código do app. Pasta que é raiz de outro app (app/ com package.json) não
  # conta: ali quem mede é o --root dela. Sem nenhuma, o resultado é nao_medido: "não achei
  # limite" numa raiz sem código saía HIGH CONFIRMED apontando para pasta inexistente.
  # O limitador também é reconhecido pelo nome da RPC (rpc('login_rate_limit')): o helper do
  # projeto pode ter qualquer nome.
  dirs_rl=""
  for d in supabase/functions src app lib; do [ -d "$d" ] && [ ! -f "$d/package.json" ] && dirs_rl="$dirs_rl $d"; done
  dirs_rl="${dirs_rl# }"
  if [ -z "$dirs_rl" ]; then
    add_coverage 04 rate_limit nao_medido grep "sem src/, app/, lib/ nem supabase/functions nesta raiz$(dica_subapp)"
  else
  # shellcheck disable=SC2086
  rl="$(grep -rnE 'rate_limit_take|rateLimitTake|checkRateLimit|new Ratelimit|status: *429|status=429|["'"'"']Retry-After["'"'"'] *:|\.rpc\([[:space:]]*["'"'"'`][A-Za-z0-9_]*rate_?limit[A-Za-z0-9_]*["'"'"'`]' \
        $dirs_rl 2>/dev/null | grep -v node_modules \
        | grep -viE 'RateLimitError|rateLimited|instanceof|=== *429|== *429|headers\.get' \
        | grep -c . 2>/dev/null; true)"
  if [ "${rl:-0}" -eq 0 ]; then
    # heuristic: é grep de nome, não ferramenta. Limitador com outro nome (ou na borda) escapa.
    add_finding 04 HIGH heuristic "Nenhum rate limit próprio encontrado" "${dirs_rl%% *}" \
      "Sem limite por identidade, uma conta legítima comprometida vale tanto quanto uma brecha — e sai mais caro, porque tráfego autenticado não levanta suspeita. Tratamento do 429 de fornecedor foi descartado da contagem: isso é sofrer limite, não impor. Busca por nome em: $dirs_rl; limitador com outro nome ou imposto na borda não aparece aqui." \
      "grep -rnE 'rate_?limit|status: *429' $dirs_rl" "pilar 04"
  fi
  add_coverage 04 rate_limit medido grep "conta só limite imposto em: $dirs_rl; 429 de terceiro descartado"
  fi
  fi
fi

# ─────────────────────────────────────────── 05 · carga
if want 05; then
  sel="$(grep -rnE "\.from\('[^']+'\)" src/ 2>/dev/null | grep '\.select(' \
        | grep -vE '\.range\(|\.limit\(|\.single\(|\.maybeSingle\(|count:' | only_scope | head -40)"
  n="$(hits "$sel")"
  if [ "${n:-0}" -gt 0 ]; then
    add_finding 05 MEDIUM heuristic "Consultas de lista sem teto explícito ($n)" \
      "$(printf '%s' "$sel" | head -1 | cut -d: -f1,2)" \
      "PostgREST corta em 1000 linhas e devolve 200 — a lista fica truncada sem erro. Encadeamento em várias linhas gera falso-positivo aqui; confirme os casos." \
      "grep -rn \".from('\" src/ | grep '.select(' | grep -v '.range(\\|.limit('" "pilar 05"
  fi
  add_coverage 05 query_sem_teto medido grep "heurística de uma linha; encadeamento multilinha escapa"

  if global_check; then
  # shellcheck disable=SC2086
  if [ -n "$MIG_DIRS" ] && [ -n "$(find $MIG_DIRS -type f -name '*.sql' 2>/dev/null | head -1)" ]; then
    # shellcheck disable=SC2086
    idx="$(grep -rhoiE 'create[[:space:]]+(unique[[:space:]]+)?index' $MIG_DIRS --include='*.sql' 2>/dev/null | grep -c . 2>/dev/null; true)"
    add_coverage 05 indices medido grep "$idx CREATE INDEX nas migrations ($MIG_DIRS)"
  else
    add_coverage 05 indices nao_medido grep "sem .sql de migration nesta raiz$(dica_subapp)"
  fi
  fi
fi

# ─────────────────────────────────────────── 06 · observabilidade
# Agregado por natureza: 'o projeto tem error tracking' não é pergunta de diff.
if want 06 && global_check; then
  # Padrões ancorados: 'rollbar' solto casa com a classe CSS 'scrollbar' e
  # produz falso negativo de error tracking — o pior tipo de erro aqui.
  tracker="$(grep -rlE '@sentry/|Sentry\.init|captureException|captureMessage|@datadog/|posthog-js|@bugsnag/|rollbar\.init|newrelic' \
            src package.json 2>/dev/null | head -3)"
  dropc="$(grep -rlniE "drop:\s*\[?['\"]console|dropConsole|removeConsole" \
          vite.config.ts vite.config.js next.config.js next.config.mjs next.config.ts 2>/dev/null | head -2)"
  if [ -z "$tracker" ]; then
    if [ -n "$dropc" ]; then
      add_finding 06 CRITICAL CONFIRMED "console removido no build e nenhum error tracking" \
        "$(printf '%s' "$dropc" | head -1)" \
        "Erro em produção não deixa rastro em lugar nenhum: o console era o único registro e o build o apaga. Instale o tracker antes de ligar o drop — a ordem não é negociável." \
        "grep -rn 'captureException\\|Sentry.init' src/ package.json" "pilar 06"
    else
      add_finding 06 HIGH CONFIRMED "Nenhum error tracking instalado" "package.json" \
        "Erro de produção só é descoberto quando um usuário reclama, e sem stack trace não dá para chegar na linha." \
        "grep -rn '@sentry\\|captureException' package.json src/" "pilar 06"
    fi
  fi
  add_coverage 06 error_tracking medido grep ""

  eb="$(grep -rn '<ErrorBoundary' src/ 2>/dev/null | grep -c . 2>/dev/null; true)"
  if [ "${eb:-0}" -le 1 ]; then
    add_finding 06 MEDIUM CONFIRMED "ErrorBoundary montado em $eb lugar(es)" "src/" \
      "Um único boundary no topo transforma erro de qualquer componente em tela branca do app inteiro. Um por área isola o estrago." \
      "grep -rn '<ErrorBoundary' src/ | wc -l" "pilar 06"
  fi
  add_coverage 06 error_boundary medido grep "$eb montados"
fi

# ─────────────────────────────────────────── 07 · segredos
if want 07; then
  ENV_OK='\.env\.example$|\.env\.1password$|\.env\.template$'
  JWT_RE='eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}'
  # No modo --diff o push leva TODOS os commits de base..HEAD, não só o HEAD. O .env que um
  # commit do range trouxe e outro tirou, o que só saiu do índice (`git rm --cached` sem
  # --amend) e o JWT consertado só no disco continuam no histórico que sobe: índice e disco
  # não bastam, o conteúdo é o de cada commit do range. Sem --diff-merges o `git log` não
  # mostra diff de commit de merge, e segredo que entrou só na resolução do merge passava.
  RANGE_FILE="$OUT/.range"; : > "$RANGE_FILE"; RANGE_COMMITS=""; NO_RANGE=""
  if [ $DIFF_MODE -eq 1 ]; then
    "${QGIT[@]}" log --format= --name-only --diff-filter=ACMR --diff-merges=first-parent "$DIFF_BASE..HEAD" 2>/dev/null \
      | grep -v '^$' | sort -u > "$RANGE_FILE"
    RANGE_COMMITS="$(git rev-list "$DIFF_BASE..HEAD" 2>/dev/null)"
    NO_RANGE=" — em commit do range $DIFF_BASE..HEAD, que o push leva mesmo com o HEAD, o índice e o disco limpos"
  fi

  envs="$( { "${QGIT[@]}" ls-files 2>/dev/null | only_scope_paths; cat "$RANGE_FILE"; } \
          | grep -E '(^|/)\.env' | grep -vE "$ENV_OK" | sort -u)"
  if [ -n "$envs" ]; then
    add_finding 07 CRITICAL CONFIRMED "Arquivo .env versionado" "$(printf '%s' "$envs" | head -1)" \
      "Arquivo de ambiente no git expõe todo segredo do projeto para quem tiver leitura do repositório, e o histórico guarda mesmo depois de removido${NO_RANGE}. Arquivos:$(printf '%s' "$envs" | tr '\n' ' ')" \
      "git ls-files | grep -E '(^|/)\\.env'; git log --oneline --name-only <base>..HEAD | grep -E '(^|/)\\.env'" "pilar 07"
  fi
  # Untracked fora do .gitignore: nenhum commit tem o arquivo, mas nada o segura
  # fora do próximo `git add -A`. HIGH e não CRITICAL: a correção é o .gitignore antes do commit.
  envs_u="$(grep -E '(^|/)\.env' "$UNTRACKED_FILE" 2>/dev/null | grep -vE "$ENV_OK" | sort -u)"
  if [ -n "$envs_u" ]; then
    add_finding 07 HIGH CONFIRMED "Arquivo .env untracked e fora do .gitignore" "$(printf '%s' "$envs_u" | head -1)" \
      "Ainda não está em commit nenhum, mas nada o segura fora do git: o próximo git add -A o versiona, e o push leva. Ponha no .gitignore (ou tire da pasta do projeto) antes do commit. Arquivos: $(printf '%s' "$envs_u" | tr '\n' ' ')" \
      "git ls-files --others --exclude-standard | grep -E '(^|/)\\.env'" "pilar 07"
  fi
  add_coverage 07 env_versionado medido git "$([ $DIFF_MODE -eq 1 ] && echo 'índice + commits do range + untracked fora do .gitignore' || echo 'índice + untracked fora do .gitignore')"

  jwt="$("${QGIT[@]}" grep -lE "$JWT_RE" -- . ':!*.lock' ':!*.snap' ':!node_modules' 2>/dev/null | only_scope_paths)"
  if [ -n "$RANGE_COMMITS" ]; then
    # `git grep` em cada commit do range devolve "<sha>:<arquivo>"; só conta arquivo que o range tocou
    # shellcheck disable=SC2086
    jwt="$( { printf '%s\n' "$jwt"
              "${QGIT[@]}" grep -lE "$JWT_RE" $RANGE_COMMITS -- . ':!*.lock' ':!*.snap' ':!node_modules' 2>/dev/null \
                | sed 's/^[0-9a-f]*://' | grep -Fxf "$RANGE_FILE"; } | grep -v '^$' | sort -u)"
  fi
  nj="$(hits "$jwt")"
  if [ "${nj:-0}" -gt 0 ]; then
    add_finding 07 CRITICAL CONFIRMED "JWT versionado ($nj arquivos)" \
      "$(printf '%s' "$jwt" | head -1)" \
      "Token JWT em arquivo rastreado${NO_RANGE}. Se for service_role, é acesso total ao banco ignorando RLS. Gate de secret scan que só varre o diff nunca encontra isto. Arquivos: $(printf '%s' "$jwt" | tr '\n' ' ' | cut -c1-400)" \
      "git grep -lE 'eyJ[A-Za-z0-9_-]+\\.eyJ' -- . ':!*.lock'; git grep -lE 'eyJ[A-Za-z0-9_-]+\\.eyJ' \$(git rev-list <base>..HEAD)" "pilar 07"
  fi
  # O `git grep` acima só vê arquivo rastreado; o --untracked lê o resto, e o .gitignore vale.
  jwt_u=""
  if [ -s "$UNTRACKED_FILE" ]; then
    jwt_u="$("${QGIT[@]}" grep --untracked -lE "$JWT_RE" -- . ':!*.lock' ':!*.snap' ':!node_modules' 2>/dev/null \
              | grep -Fxf "$UNTRACKED_FILE")"
  fi
  nju="$(hits "$jwt_u")"
  if [ "${nju:-0}" -gt 0 ]; then
    add_finding 07 HIGH CONFIRMED "JWT em arquivo untracked e fora do .gitignore ($nju arquivos)" \
      "$(printf '%s' "$jwt_u" | head -1)" \
      "Token JWT em arquivo que ainda não está em commit nenhum, e que nada segura fora do git: o próximo commit o versiona, e o push leva. Tire o token do arquivo (variável de ambiente) ou ponha o arquivo no .gitignore antes do commit. Arquivos: $(printf '%s' "$jwt_u" | tr '\n' ' ' | cut -c1-400)" \
      "git grep --untracked -lE 'eyJ[A-Za-z0-9_-]+\\.eyJ' -- . ':!*.lock'" "pilar 07"
  fi
  add_coverage 07 jwt_no_head medido git "$([ $DIFF_MODE -eq 1 ] && echo 'disco + commits do range + untracked fora do .gitignore' || echo 'rastreado + untracked fora do .gitignore')"

  if command -v gitleaks >/dev/null 2>&1 && global_check; then
    gitleaks detect --no-banner --redact --report-format json \
      --report-path "$OUT/gitleaks.json" >/dev/null 2>&1
    gl="$(jq 'length' "$OUT/gitleaks.json" 2>/dev/null || echo 0)"
    if [ "${gl:-0}" -gt 0 ]; then
      add_finding 07 HIGH CONFIRMED "gitleaks: $gl achados no histórico" "$OUT/gitleaks.json" \
        "Varredura do histórico completo, não só do diff. Confirme quais credenciais ainda estão vivas antes de priorizar — achado antigo já rotacionado não é incidente." \
        "gitleaks detect --no-banner --redact" "pilar 07"
    fi
    add_coverage 07 gitleaks medido gitleaks "histórico completo"
  else
    add_coverage 07 gitleaks nao_medido gitleaks "gitleaks ausente ou modo diff (histórico é check agregado)"
  fi

  if [ -f .env.example ] && global_check; then
    vals="$(grep -nE '=.+' .env.example 2>/dev/null | grep -vE '=\s*(your|<|xxx|CHANGE|\.\.\.|""|$)' | head -5)"
    [ -n "$vals" ] && add_finding 07 MEDIUM heuristic ".env.example com valores preenchidos" ".env.example" \
      "O exemplo deve trazer só nomes de chave. Valor real ali vaza como qualquer outro arquivo versionado." \
      "grep -nE '=.+' .env.example" "pilar 07"
    add_coverage 07 env_example medido grep ""
  else
    add_coverage 07 env_example nao_medido - ".env.example ausente ou modo diff"
  fi
fi

# ─────────────────────────────────────────── rotas do Next (01 · 04 · 08)
# Rota por rota: rate limit em route handler, segredo de máquina compartilhado entre famílias,
# COOP/CORP onde os headers são declarados, robots.txt e security.txt. Agregado: fora do --diff.
if want 01 || want 03 || want 04 || want 08; then
  if global_check; then
    if command -v python3 >/dev/null 2>&1; then
      rn="$(python3 -I "$SK/scripts/rotas-next.py" --root "$ROOT" 2>/dev/null)"; rn_rc=$?
      if [ $rn_rc -ne 0 ]; then
        add_coverage 04 rotas_next nao_medido python3 "rotas-next.py saiu $rn_rc"
      else
        while IFS=$'\t' read -r tipo p a b c d e; do
          want "$p" || continue
          case "$tipo" in
            ACHADO) add_finding "$p" "$a" heuristic "$d" "$c" "$e" \
                      "python3 -I $SK/scripts/rotas-next.py --root . | grep -w $b" "pilar $p · rotas do Next" ;;
            COBERTURA) add_coverage "$p" "$a" "$b" rotas-next "$c" ;;
          esac
        done <<< "$rn"
      fi
    else
      add_coverage 04 rotas_next nao_medido python3 "python3 ausente: rate limit por rota, COOP/CORP e robots/security.txt não medidos"
    fi
  else
    add_coverage 04 rotas_next nao_medido rotas-next "agregado do projeto: não roda no --diff"
  fi
fi

# ─────────────────────────────────────────── montar findings.json
# INVARIANTE 2 — medição ausente nunca é veredito limpo.
# Não basta ter rodado: é preciso ter MEDIDO. Um alvo onde todo check saiu
# 'nao_medido' produziria um relatório limpo que parece aprovação. Sai 3.
if [ "$CHECKS_RUN" -eq 0 ] || [ "$MEASURED" -eq 0 ]; then
  echo "ERRO: nada foi medido ($MEASURED medições em $CHECKS_RUN checks)." >&2
  echo "Relatório vazio parece aprovação — por isso este script falha em vez de emitir um." >&2
  echo "Verifique --root ($ROOT) e --pilar ($ONLY); rode doctor.sh para ver o que falta." >&2
  exit 3
fi

SHA="$(git rev-parse --short HEAD 2>/dev/null || echo desconhecido)"
BR="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo desconhecido)"
jq -n \
  --arg project "$(basename "$ROOT")" --arg root "$ROOT" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg sha "$SHA" --arg br "$BR" \
  --arg mode "$([ -n "$DIFF_BASE" ] && echo "diff:$DIFF_BASE" || echo completo)" \
  --argjson checks "$CHECKS_RUN" --argjson measured "$MEASURED" \
  --slurpfile f "$F" --slurpfile c "$C" \
  '{meta:{project:$project,root:$root,generated_at:$at,git_sha:$sha,branch:$br,mode:$mode,
          checks_run:$checks,checks_measured:$measured},
    coverage:$c, findings:$f}' > "$OUT/findings.json" || { echo "falha ao montar findings.json" >&2; exit 4; }
rm -f "$F" "$C" "$SCOPE_FILE" "$OUT/.range" "$UNTRACKED_FILE"

nf="$(jq '.findings | length' "$OUT/findings.json")"
echo "checks: $CHECKS_RUN (medidos: $MEASURED) · findings: $nf · $OUT/findings.json"

# exit 1 quando há CRITICAL/HIGH — é o que o gate do /ship consome
jq -e '[.findings[] | select(.severity=="CRITICAL" or .severity=="HIGH")] | length == 0' \
  "$OUT/findings.json" >/dev/null 2>&1 || exit 1
exit 0
