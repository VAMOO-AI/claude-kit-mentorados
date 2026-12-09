#!/bin/bash
# Prova do plugin/skills/verificacao/scripts/find-polluter.sh no bash 3.2 do Mac.
#
# O script usava `shopt -s globstar`, que não existe no bash 3.2: o shopt falhava calado, o
# `**` virava `*` e `src/**/*.test.ts` listava só os arquivos de um nível (1 de 3 na
# auditoria de 09/12/2026, SM-1). O poluidor que mora fundo nunca rodava e o script dizia
# "nenhum arquivo isolado criou", um diagnóstico errado. Esta suíte roda o script com
# /bin/bash explícito (no Mac é o 3.2; no CI Linux, o 5) e cobre os três níveis, o arquivo
# de topo de um `**/` e um padrão sem `**`.
#
# Uso: bash tests/test-find-polluter.sh [caminho-do-script]
set -uo pipefail
S="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/skills/verificacao/scripts/find-polluter.sh}"
[ -f "$S" ] || { echo "script não encontrado: $S"; exit 2; }

falhas=0
TMP=$(mktemp -d "${TMPDIR:-/tmp}/polluter.XXXXXX")
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou"; exit 2; }
trap 'rm -rf "$TMP"' EXIT

ok()  { echo "ok   $1"; }
nok() { echo "FALHA $1"; falhas=$((falhas+1)); }

# Runner falso: "roda" o arquivo e, se for o poluidor, cria o alvo.
RUNNER="$TMP/runner.sh"
cat > "$RUNNER" <<'R'
#!/bin/sh
case "$1" in *"$POLUIDOR"*) : > sujeira.lock ;; esac
exit 0
R
chmod +x "$RUNNER"

P="$TMP/proj"
mkdir -p "$P/src/sub/fundo" "$P/e2e/sub" "$P/node_modules/lib"
: > "$P/raiz.test.ts"
: > "$P/src/a.test.ts"
: > "$P/src/sub/b.test.ts"
: > "$P/src/sub/fundo/c.test.ts"
: > "$P/e2e/x.spec.ts"
: > "$P/node_modules/lib/d.test.ts"

roda() { # $1=poluidor $2=padrão → saída em $TMP/out, exit em $TMP/rc
  rm -f "$P/sujeira.lock"
  (cd "$P" && POLUIDOR="$1" /bin/bash "$S" sujeira.lock "$2" "$RUNNER") > "$TMP/out" 2>&1
  echo $? > "$TMP/rc"
}

# 1) os três níveis de src/** entram, e o poluidor fundo é achado
roda "src/sub/fundo/c.test.ts" 'src/**/*.test.ts'
if grep -q '3 arquivo(s)' "$TMP/out"; then ok "src/**/*.test.ts lista os 3 níveis"
else nok "src/**/*.test.ts não listou 3 arquivos: $(grep runner: "$TMP/out")"; fi
if [ "$(cat "$TMP/rc")" = 1 ] && grep -q '^POLUIDOR: src/sub/fundo/c.test.ts$' "$TMP/out"; then
  ok "acha o poluidor no nível mais fundo"
else nok "não achou o poluidor fundo (rc=$(cat "$TMP/rc")): $(tail -3 "$TMP/out" | tr '\n' ' ')"; fi

# 2) **/ no começo pega o arquivo de topo (a receita da fase 1 perdia ele) e pula node_modules
roda "raiz.test.ts" '**/*.test.ts'
if [ "$(cat "$TMP/rc")" = 1 ] && grep -q '^POLUIDOR: raiz.test.ts$' "$TMP/out"; then
  ok "**/*.test.ts pega o arquivo de topo"
else nok "**/*.test.ts perdeu o arquivo de topo: $(tail -3 "$TMP/out" | tr '\n' ' ')"; fi
if grep -q '4 arquivo(s)' "$TMP/out" && ! grep -q node_modules "$TMP/out"; then
  ok "**/*.test.ts não desce em node_modules"
else nok "contagem ou node_modules errados: $(grep runner: "$TMP/out")"; fi

# 3) ./ no começo do padrão não muda nada
roda "src/a.test.ts" './src/**/*.test.ts'
if grep -q '3 arquivo(s)' "$TMP/out" && grep -q '^POLUIDOR: src/a.test.ts$' "$TMP/out"; then
  ok "./src/**/*.test.ts igual a src/**/*.test.ts"
else nok "./ no padrão quebrou: $(tail -3 "$TMP/out" | tr '\n' ' ')"; fi

# 4) padrão sem ** continua funcionando
roda "e2e/x.spec.ts" 'e2e/*.spec.ts'
if [ "$(cat "$TMP/rc")" = 1 ] && grep -q '^POLUIDOR: e2e/x.spec.ts$' "$TMP/out"; then
  ok "e2e/*.spec.ts acha o poluidor"
else nok "e2e/*.spec.ts: $(tail -3 "$TMP/out" | tr '\n' ' ')"; fi

# 5) nenhum casamento sai 2
roda "nada" 'nao/existe/**/*.ts'
if [ "$(cat "$TMP/rc")" = 2 ] && grep -q 'nenhum arquivo casa' "$TMP/out"; then ok "sem casamento sai 2"
else nok "sem casamento: rc=$(cat "$TMP/rc")"; fi

echo
[ "$falhas" -eq 0 ] && { echo "find-polluter: tudo ok"; exit 0; }
echo "find-polluter: $falhas falha(s)"; exit 1
