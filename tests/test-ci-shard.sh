#!/usr/bin/env bash
# Todo teste roda em algum shard do macOS, e em um só? E toda passada do Windows em uma parte?
#
# O job macos do ci.yml divide tests/test-*.sh em shards pelo .github/scripts/ci-shard.sh.
# Errar a divisão não fica vermelho: a suíte que cai fora de todo shard simplesmente não roda
# no Mac, e a que cai em dois roda duas vezes. Este teste prova, na lista real e numa de
# mentira, que a união dos shards é a lista inteira e que nenhum par de shards se sobrepõe. E
# confere que o número de shards da matriz do ci.yml é o mesmo que ele passa ao script.
#
# O Windows tem a lista e a divisão dele no .github/scripts/ci-windows.sh. Além da união, aqui o
# passo do job e o do agregador rodam de verdade, extraídos do ci.yml: parte que não rodou nada,
# ou que passou do teto, não pode deixar o check `windows` verde, porque é ele que o stable exige.
#
# Uso: bash tests/test-ci-shard.sh
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
S="$RAIZ/.github/scripts/ci-shard.sh"
CI="$RAIZ/.github/workflows/ci.yml"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
falhas=0
check() { if [ "$2" = ok ]; then printf '  ok    %s\n' "$1"; else printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); fi; }
[ -f "$S" ] || { echo "  FALHA $S não existe"; exit 1; }

# uniao <n> <raiz> <prefixo>: grava a lista inteira e cada shard, e confere união e disjunção.
uniao() {
  n="$1"; r="$2"; p="$3"
  (cd "$r" && ls tests/test-*.sh) | LC_ALL=C sort > "$tmp/$p.todos"
  : > "$tmp/$p.uniao"; rc=0
  i=0
  while [ "$i" -lt "$n" ]; do
    bash "$S" "$i" "$n" "$r" > "$tmp/$p.$i" || rc=1
    cat "$tmp/$p.$i" >> "$tmp/$p.uniao"
    i=$((i+1))
  done
  check "$p: o script sai 0 nos $n shards" "$([ "$rc" = 0 ] && echo ok || echo fail)"
  check "$p: a união dos $n shards é a lista inteira ($(wc -l < "$tmp/$p.todos" | tr -d ' ') suítes)" \
    "$(LC_ALL=C sort "$tmp/$p.uniao" | cmp -s - "$tmp/$p.todos" && echo ok || echo fail)"
  check "$p: nenhuma suíte cai em dois shards" \
    "$([ -z "$(LC_ALL=C sort "$tmp/$p.uniao" | uniq -d)" ] && echo ok || echo fail)"
}

echo "== lista de mentira (7 suítes, 3 shards) =="
mkdir -p "$tmp/f/tests"
for t in a b-c b.d cleanup cleanup-head-pr z x; do : > "$tmp/f/tests/test-$t.sh"; done
uniao 3 "$tmp/f" falsa
check "falsa: shard 0 pega o 1º, o 4º e o 7º na ordem de bytes" \
  "$([ "$(tr '\n' ' ' < "$tmp/falsa.0")" = "tests/test-a.sh tests/test-cleanup-head-pr.sh tests/test-z.sh " ] && echo ok || echo fail)"
check "falsa: a mesma entrada dá a mesma divisão" \
  "$(bash "$S" 1 3 "$tmp/f" | cmp -s - "$tmp/falsa.1" && echo ok || echo fail)"
bash "$S" 3 3 "$tmp/f" >/dev/null 2>&1; rc=$?
check "índice fora da faixa (3 de 3) sai 2" "$([ "$rc" = 2 ] && echo ok || echo fail)"

echo "== lista real =="
n_ci="$(awk '/^  macos:/{m=1} m && /shard: \[/{gsub(/[^0-9,]/,""); print split($0, a, ","); exit}' "$CI")"
check "a matriz do job macos declara os shards (veio ${n_ci:-nada})" "$([ -n "$n_ci" ] && [ "$n_ci" -ge 2 ] && echo ok || echo fail)"
check "o job macos passa ao ci-shard.sh o mesmo total da matriz ($n_ci)" \
  "$(grep -qF "ci-shard.sh \"\${{ matrix.shard }}\" ${n_ci:-x}" "$CI" && echo ok || echo fail)"
uniao "${n_ci:-3}" "$RAIZ" real

W="$RAIZ/.github/scripts/ci-windows.sh"
# job <nome>: o corpo do job no ci.yml, sem comentário. passo: o "run: |" dele que vem depois de <nome do passo>.
job() { awk -v j="  $1:" '$0 == j {f=1; next} f && /^  [a-z0-9-]+:$/ {exit} f && !/^ *#/' "$CI"; }
passo() {
  awk -v p="$1" 'index($0, "- name: " p) {f=1} f && /^        run: \|/ {r=1; next}
    r && $0 != "" && substr($0, 1, 10) != "          " {exit} r {print substr($0, 11)}' "$CI" \
    | sed 's/\${{ matrix.shard }}/0/g'
}

echo "== macOS: a fila não derruba o job =="
# O limite do job corta também a espera por máquina. O dos testes tem de estar no passo, e ser menor.
job macos > "$tmp/m.job"
m_job="$(awk '/^    timeout-minutes: /{print $2; exit}' "$tmp/m.job")"
m_passo="$(awk '/- name: A suíte roda no macOS/{f=1} f && /^        timeout-minutes: /{print $2; exit}' "$tmp/m.job")"
check "o passo dos testes tem limite próprio (veio ${m_passo:-nada})" "$([ -n "$m_passo" ] && echo ok || echo fail)"
check "o job espera a máquina por 45 min ou mais (veio ${m_job:-nada})" "$([ "${m_job:-0}" -ge 45 ] && echo ok || echo fail)"

echo "== Windows: a soma das partes =="
job windows-parte > "$tmp/w.job"
n_w="$(awk '/shard: \[/{gsub(/[^0-9,]/,""); print split($0, a, ","); exit}' "$tmp/w.job")"
check "a matriz do windows-parte declara as partes (veio ${n_w:-nada})" "$([ -n "$n_w" ] && [ "$n_w" -ge 2 ] && echo ok || echo fail)"
check "o job passa ao ci-windows.sh o mesmo total da matriz ($n_w)" \
  "$(grep -qF "ci-windows.sh \"\${{ matrix.shard }}\" ${n_w:-x})" "$tmp/w.job" && echo ok || echo fail)"
EVENTO='' bash "$W" 0 1 "$RAIZ" > "$tmp/w.todos"; rc=$?
: > "$tmp/w.uniao"; juntas=0; k=0
while [ "$k" -lt "${n_w:-3}" ]; do
  EVENTO='' bash "$W" "$k" "${n_w:-3}" "$RAIZ" > "$tmp/w.$k" || rc=1
  cat "$tmp/w.$k" >> "$tmp/w.uniao"
  [ "$(grep -c '^test-check-careful' "$tmp/w.$k")" -le 1 ] || juntas=1
  k=$((k+1))
done
check "o script sai 0 em todas as partes" "$([ "$rc" = 0 ] && echo ok || echo fail)"
check "a soma das partes é a lista inteira, sem repetir ($(wc -l < "$tmp/w.todos" | tr -d ' ') passadas)" \
  "$([ -s "$tmp/w.todos" ] && [ "$(LC_ALL=C sort "$tmp/w.uniao")" = "$(LC_ALL=C sort -u "$tmp/w.todos")" ] && echo ok || echo fail)"
sem=""
for t in $(grep -v -- ' --codex$' "$tmp/w.todos"); do
  grep -q -- '"--codex"' "$RAIZ/tests/$t.sh" || continue
  grep -qxF -- "$t --codex" "$tmp/w.todos" || sem="$sem $t"
done
check "suíte com modo --codex sai nas duas passadas${sem:+ (faltou:$sem)}" "$([ -z "$sem" ] && echo ok || echo fail)"
check "o check-careful e o check-careful --codex caem em partes diferentes" "$([ "$juntas" = 0 ] && echo ok || echo fail)"
EVENTO='' bash "$W" 3 3 "$RAIZ" >/dev/null 2>&1; rc=$?
check "índice fora da faixa (3 de 3) sai 2" "$([ "$rc" = 2 ] && echo ok || echo fail)"

echo "== Windows: o que entra no PR =="
r="$tmp/r"; mkdir -p "$r/tests"
for t in $(sed 's/ --codex$//' "$tmp/w.todos" | LC_ALL=C sort -u); do echo "# $t" > "$r/tests/$t.sh"; done
echo '# hooks/check-careful.sh "--codex"' >> "$r/tests/test-check-careful.sh"
g() { git -C "$r" -c user.email=t@example.com -c user.name=t -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@"; }
g init -q; g add .; g commit -qm base; g update-ref refs/remotes/origin/main HEAD
muda() { # muda <arquivo>: um PR que só mexe nele; imprime o que o Windows roda
  g checkout -q --detach refs/remotes/origin/main; mkdir -p "$(dirname "$r/$1")"; echo x >> "$r/$1"; g add .; g commit -qm pr
  EVENTO=pull_request BASE="${2:-main}" bash "$W" 0 1 "$r" 2>/dev/null | tr '\n' ','
}
igual() { check "$1" "$([ "$2" = "$3" ] && echo ok || echo fail)"; }
fixas="test-hooks-boot,test-pre-bash,"
igual "PR que só muda o README: o boot dos hooks e o pre-bash" "$(muda README.md)" "$fixas"
igual "PR que muda uma suíte: entra a suíte" "$(muda tests/test-path-rules.sh)" "${fixas}test-path-rules,"
igual "PR que muda um hook: entra a suíte que o cita, nas duas passadas" "$(muda plugin/hooks/check-careful.sh)" \
  "${fixas}test-check-careful,test-check-careful --codex,"
todas="$(EVENTO='' bash "$W" 0 1 "$r" | tr '\n' ',')"
igual "PR que muda o ci.yml: a lista inteira" "$(muda .github/workflows/ci.yml)" "$todas"
igual "PR que muda o ci-windows.sh: a lista inteira" "$(muda .github/scripts/ci-windows.sh)" "$todas"
EVENTO=pull_request BASE=nao-existe bash "$W" 0 1 "$r" > "$tmp/w.sembase" 2>/dev/null; rc=$?
check "PR com base que não está no clone: sai com erro, sem lista" "$([ "$rc" != 0 ] && [ ! -s "$tmp/w.sembase" ] && echo ok || echo fail)"

echo "== Windows: o passo do job, rodado de verdade =="
f="$tmp/p"; mkdir -p "$f/tests" "$f/.github/scripts"
passo "Boot dos hooks e guard-rails no Git Bash" > "$tmp/passo.sh"
echo 'cat > /dev/null' > "$f/tests/test-le-stdin.sh" # suíte que come o stdin não pode comer a lista
echo '[ "${1:-}" = --codex ]' > "$f/tests/test-so-codex.sh"
echo 'exit 1' > "$f/tests/test-vermelha.sh"
echo '[ $# = 0 ]' > "$f/tests/test-boa.sh"
roda() { # roda <evento> <corpo do ci-windows.sh>: sai com o rc do passo; a saída fica em p.out
  printf '%s\n' "$2" > "$f/.github/scripts/ci-windows.sh"
  (cd "$f" && EVENTO="$1" BASE=main bash --noprofile --norc -eo pipefail "$tmp/passo.sh" < /dev/null) > "$tmp/p.out" 2>&1
}
oks() { grep '^ok ' "$tmp/p.out" | tr '\n' ','; }
roda push 'printf "test-le-stdin\ntest-so-codex --codex\ntest-boa\n"'; rc=$?
check "roda todas, com o --codex só onde pede, e fica verde" \
  "$([ "$rc" = 0 ] && [ "$(oks)" = "ok test-le-stdin,ok test-so-codex --codex,ok test-boa," ] && echo ok || echo fail)"
roda push 'printf "test-vermelha\ntest-boa\n"'; rc=$?
check "suíte vermelha: segue até o fim e fica vermelha" "$([ "$rc" != 0 ] && [ "$(oks)" = "ok test-boa," ] && echo ok || echo fail)"
roda push 'printf "test-boa\n"; exit 1'; rc=$?
check "erro do ci-windows.sh: fica vermelha" "$([ "$rc" != 0 ] && echo ok || echo fail)"
roda push ':'; rc=$?
check "parte vazia fora de PR: fica vermelha" "$([ "$rc" != 0 ] && echo ok || echo fail)"
roda pull_request ':'; rc=$?
check "parte vazia em PR: fica verde" "$([ "$rc" = 0 ] && echo ok || echo fail)"

echo "== Windows: o check que o stable exige =="
job windows > "$tmp/w.agrega"
for l in "needs: windows-parte" "if: always()" 'RESULTADO: ${{ needs.windows-parte.result }}'; do
  check "o job windows tem \"$l\"" "$(grep -qF -- "$l" "$tmp/w.agrega" && echo ok || echo fail)"
done
passo "As três partes do Windows passaram" > "$tmp/agrega.sh"
for r in success failure cancelled skipped ""; do
  RESULTADO="$r" bash --noprofile --norc -eo pipefail "$tmp/agrega.sh" > /dev/null 2>&1; rc=$?
  if [ "$r" = success ]; then check "partes em success: verde" "$([ "$rc" = 0 ] && echo ok || echo fail)"
  else check "partes em ${r:-(vazio)}: vermelho" "$([ "$rc" != 0 ] && echo ok || echo fail)"; fi
done

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
