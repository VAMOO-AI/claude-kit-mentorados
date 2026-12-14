#!/usr/bin/env bash
# Sem node, o kit-setup.sh terminava em "Pronto." sem ter gravado deny, ask nem auto-update (o
# merge do settings.json é em node), imprimia o bloco do modo de permissão como se tivesse
# valido e, com --sem-perguntas, gravava o marcador do modo. Nada mandava rodar de novo
# quando o Node chegasse (auditoria de 13/12/2026, KIT-setup-without-node:half-install).
#
# Agora: sem node não há "Pronto." nem bloco de modo nem marcador sem-perguntas; o setup grava
# ~/.claude/.cache/kit-vamoo/merge-pendente e fecha dizendo que a instalação ficou pela metade.
# O SessionStart, já com node, vê o marcador e pede o /kit-vamoo:setup; o setup com node apaga
# o marcador.
#
# Uso: bash tests/test-kit-setup-sem-node.sh [caminho-do-kit-setup.sh]
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SETUP="${1:-$RAIZ/plugin/scripts/kit-setup.sh}"
[ -f "$SETUP" ] || { echo "script não encontrado: $SETUP"; exit 2; }
command -v node >/dev/null 2>&1 || { echo "sem node — pulando (a outra metade precisa dele)"; exit 0; }

HOME_REAL="$HOME"
falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kit-setup-sem-node.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
contem()    { grep -qF -- "$2" "$1" && ok "$3" || falha "$3 (sem '$2')"; }
nao_contem() { grep -qF -- "$2" "$1" && falha "$3 (veio '$2')" || ok "$3"; }

# PATH sem node: um script por comando que o setup usa, chamando o binário pelo caminho
# absoluto (no Git Bash o `ln -s` copia o .exe e a cópia não carrega; ver test-warn-sem-node).
SEM="$TMP/bin-sem-node"; mkdir -p "$SEM"
for c in bash sh cat sed awk grep mkdir cp mv rm ln date ls find sort tail head tr wc cut \
         dirname basename uname chmod touch readlink mktemp diff cmp env tee xargs git stat \
         rmdir sleep id expr od; do
  b="$(command -v "$c" 2>/dev/null)" || continue
  case "$b" in /*) printf '#!/bin/sh\nexec "%s" "$@"\n' "$b" > "$SEM/$c"; chmod +x "$SEM/$c" ;; esac
done
[ -e "$SEM/node" ] && { echo "PATH falso ficou com node — abortando"; exit 2; }

H="$TMP/home"; mkdir -p "$H"
roda_setup() { # roda_setup <PATH> [args] → saída em $TMP/setup.log
  local p="$1"; shift
  [ "$H/.claude" = "$HOME_REAL/.claude" ] && { echo "GUARDA: destino é o ~/.claude real — abortando"; exit 2; }
  HOME="$H" PATH="$p" bash "$SETUP" "$@" >"$TMP/setup.log" 2>&1
}
MARCA="$H/.claude/.cache/kit-vamoo/merge-pendente"

echo "== sem node: diz a verdade e deixa o marcador =="
roda_setup "$SEM" --sem-perguntas
nao_contem "$TMP/setup.log" "Pronto."                      "não fecha em 'Pronto.'"
contem     "$TMP/setup.log" "Instalação pela metade"        "diz que a instalação ficou pela metade"
contem     "$TMP/setup.log" "/kit-vamoo:setup"              "manda rodar o /kit-vamoo:setup de novo"
nao_contem "$TMP/setup.log" "Modo sem perguntas LIGADO"     "não anuncia o modo sem perguntas"
nao_contem "$TMP/setup.log" "Modo de permissão:"            "não imprime o bloco do modo de permissão"
[ -f "$MARCA" ] && ok "grava o marcador merge-pendente" || falha "não gravou $MARCA"
[ -e "$H/.claude/kit-vamoo/sem-perguntas" ] && falha "gravou o marcador sem-perguntas sem o merge" || ok "não grava o marcador sem-perguntas"

echo "== SessionStart com node: vê o marcador e pede o setup =="
out="$(printf '{"cwd":"/"}' | HOME="$H" SESSION_START_ROOT="$RAIZ/plugin" bash "$RAIZ/plugin/hooks/session-start.sh" 2>/dev/null)"
case "$out" in *"/kit-vamoo:setup"*) ok "avisa que o setup ficou pela metade" ;; *) falha "SessionStart não avisou (veio: ${out:0:200})" ;; esac
out="$(printf '{"cwd":"/"}' | HOME="$H" PATH="$SEM" SESSION_START_ROOT="$RAIZ/plugin" bash "$RAIZ/plugin/hooks/session-start.sh" 2>/dev/null)"
case "$out" in *"/kit-vamoo:setup"*) falha "avisou sem node (o warn-sem-node é quem fala aí)" ;; *) ok "sem node, o SessionStart não repete o aviso" ;; esac

echo "== com node: o setup completa e tira o marcador =="
roda_setup "$PATH"
contem "$TMP/setup.log" "Pronto."                           "fecha em 'Pronto.'"
[ -f "$MARCA" ] && falha "o marcador ficou depois do setup com node" || ok "apaga o marcador merge-pendente"
out="$(printf '{"cwd":"/"}' | HOME="$H" SESSION_START_ROOT="$RAIZ/plugin" bash "$RAIZ/plugin/hooks/session-start.sh" 2>/dev/null)"
case "$out" in *"ficou pela metade"*) falha "SessionStart segue avisando sem o marcador" ;; *) ok "sem o marcador, o SessionStart fica quieto" ;; esac

echo
if [ "$falhas" -eq 0 ]; then echo "TODOS OS CHECKS PASSARAM"; else echo "$falhas FALHA(S)"; exit 1; fi
