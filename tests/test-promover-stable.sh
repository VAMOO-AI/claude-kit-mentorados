#!/usr/bin/env bash
# scripts/promover-stable.sh só avança o canal estável, e só com --push.
#
# Uso: bash tests/test-promover-stable.sh
set -uo pipefail
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/scripts/promover-stable.sh"
[ -f "$SCRIPT" ] || { echo "script não encontrado: $SCRIPT"; exit 2; }

falhas=0
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/promover-stable.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou"; exit 2; }
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# gh falso no PATH: o portão de CI pergunta o run do SHA (`run list`) e, quando ele falhou, os
# jobs que não passaram (`run view`). CI_STATUS/CI_CONCL/CI_JOBS dizem o que ele responde;
# CI_STATUS=nenhum simula SHA sem run.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'GH'
#!/bin/sh
case "$1 $2" in
  "run list") [ "${CI_STATUS:-completed}" = nenhum ] && exit 0
              echo "77 ${CI_STATUS:-completed} ${CI_CONCL:-success}" ;;
  "run view") printf '%b' "${CI_JOBS:-}" ;;
  *) exit 1 ;;
esac
GH
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# Remote de mentira: main com três releases, stable parado na primeira.
git init -q --bare "$TMP/remoto.git"
git init -q -b main "$TMP/clone"
g() { git -C "$TMP/clone" -c user.name=t -c user.email=t@t.invalid "$@"; }
g remote add origin "$TMP/remoto.git"
for v in 0.1.0 0.2.0 0.3.0; do
  echo "$v" > "$TMP/clone/versao"; g add versao; g commit -q -m "release: $v"; g tag "v$v"
done
g push -q origin main --tags
g push -q origin "v0.1.0^{commit}:refs/heads/stable"
remoto() { git -C "$TMP/remoto.git" rev-parse "$1^{commit}"; }
roda() { ( cd "$TMP/clone" && bash "$SCRIPT" "$@" ) > "$TMP/out" 2>&1; echo $?; }

echo "== sem --push: confere e não envia =="
rc=$(roda 0.2.0)
[ "$rc" = 0 ] && ok "sai 0" || falha "sai 0 (veio $rc: $(cat "$TMP/out"))"
[ "$(remoto stable)" = "$(remoto v0.1.0)" ] && ok "o stable não saiu do lugar" || falha "o stable andou sem --push"
grep -q "Nada foi enviado" "$TMP/out" && ok "diz que nada foi enviado" || falha "não diz que nada foi enviado"

echo "== com --push: avança até a tag =="
rc=$(roda 0.2.0 --push)
[ "$rc" = 0 ] && ok "sai 0" || falha "sai 0 (veio $rc: $(cat "$TMP/out"))"
[ "$(remoto stable)" = "$(remoto v0.2.0)" ] && ok "o stable está em v0.2.0" || falha "o stable não chegou em v0.2.0"
[ "$(remoto main)" = "$(remoto v0.3.0)" ] && ok "a main não foi tocada" || falha "a main mudou"

echo "== já está na versão: não faz nada =="
rc=$(roda 0.2.0 --push)
[ "$rc" = 0 ] && grep -q "já está em v0.2.0" "$TMP/out" && ok "diz que já está" || falha "não reconhece que já está (rc=$rc)"

echo "== voltar o canal é recusado =="
rc=$(roda 0.1.0 --push)
[ "$rc" != 0 ] && ok "sai diferente de 0" || falha "aceitou voltar o stable"
[ "$(remoto stable)" = "$(remoto v0.2.0)" ] && ok "o stable ficou em v0.2.0" || falha "o stable voltou"

echo "== portão de CI: só promove SHA com o CI concluído e verde =="
rc=$(CI_STATUS=in_progress CI_CONCL= roda 0.3.0 --push)
[ "$rc" != 0 ] && ok "CI rodando: recusa" || falha "promoveu com o CI rodando"
grep -q "ainda não terminou" "$TMP/out" && ok "diz que o CI não terminou" || falha "não diz que o CI não terminou: $(cat "$TMP/out")"
[ "$(remoto stable)" = "$(remoto v0.2.0)" ] && ok "o stable não andou" || falha "o stable andou com o CI rodando"
rc=$(CI_STATUS=nenhum roda 0.3.0 --push)
[ "$rc" != 0 ] && ok "SHA sem run de CI: recusa" || falha "promoveu sem run de CI"
rc=$(CI_CONCL=failure CI_JOBS='validate\tfailure\n' roda 0.3.0 --push)
[ "$rc" != 0 ] && ok "validate vermelho: recusa" || falha "promoveu com o validate vermelho"
grep -q "validate" "$TMP/out" && ok "diz qual job falhou" || falha "não diz qual job falhou"
rc=$(CI_CONCL=failure CI_JOBS='macos (1)\tcancelled\nwindows\tfailure\n' roda 0.3.0 --push)
[ "$rc" != 0 ] && ok "macOS cancelado junto com outro vermelho: recusa" || falha "promoveu com windows vermelho"
[ "$(remoto stable)" = "$(remoto v0.2.0)" ] && ok "nenhum dos vermelhos mexeu no stable" || falha "o stable mudou com CI vermelho"
rc=$(CI_STATUS=in_progress CI_CONCL= roda 0.3.0)
[ "$rc" = 0 ] && grep -q "ainda não terminou" "$TMP/out" && ok "sem --push só mostra o estado do CI" || falha "sem --push: rc=$rc $(cat "$TMP/out")"
echo "x" > "$TMP/clone/plugin-hook.sh"
mkdir -p "$TMP/clone/plugin/hooks"; echo "# hook" > "$TMP/clone/plugin/hooks/guard.sh"
echo 0.4.0 > "$TMP/clone/versao"; g add -A; g commit -q -m "release: 0.4.0"; g tag v0.4.0; g push -q origin main --tags
rc=$(CI_CONCL=failure CI_JOBS='macos (2)\tcancelled\n' roda 0.4.0 --push)
[ "$rc" = 0 ] && ok "só shard macOS cancelado: avisa e promove" || falha "shard macOS cancelado recusou (rc=$rc: $(cat "$TMP/out"))"
grep -q "gh run rerun 77 --failed" "$TMP/out" && ok "sugere o rerun do shard" || falha "não sugeriu o rerun"
grep -q "v0.3.0" "$TMP/out" && grep -q "v0.4.0" "$TMP/out" && ok "lista as versões do lote" || falha "não listou as versões do lote: $(cat "$TMP/out")"
grep -q "plugin/hooks/guard.sh" "$TMP/out" && ok "lista os hooks que mudaram" || falha "não listou o hook que mudou"
[ "$(remoto stable)" = "$(remoto v0.4.0)" ] && ok "o stable está em v0.4.0" || falha "o stable não chegou em v0.4.0"

echo "== tag que não existe e argumento ruim =="
rc=$(roda 9.9.9 --push); [ "$rc" != 0 ] && ok "tag inexistente é recusada" || falha "aceitou tag inexistente"
rc=$(roda abc);          [ "$rc" = 2 ] && ok "versão malformada sai 2" || falha "versão malformada veio rc=$rc"
rc=$(roda 0.3.0 --force); [ "$rc" = 2 ] && ok "flag desconhecida sai 2" || falha "flag desconhecida veio rc=$rc"
[ "$(remoto stable)" = "$(remoto v0.4.0)" ] && ok "nenhum dos três mexeu no stable" || falha "o stable mudou"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
