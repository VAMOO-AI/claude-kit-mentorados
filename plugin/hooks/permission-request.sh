#!/usr/bin/env bash
# PermissionRequest: roda quando o Claude Code ia abrir um pedido de permissão (regra `ask`, `ask`
# de hook ou freio dele). Responde no lugar da pessoa quando ela pediu para não ser perguntada.
# Não vence `permissions.deny`.
#
#   • auto e dontAsk (com ou sem marcador): deny. Um allow ali anularia o classificador.
#   • marcador ~/.claude/kit-vamoo/sem-perguntas, nos outros modos: allow. Exceção: rm recursivo
#     que ainda chegou a pedir (caminho crítico, ou comando que o Claude Code não conseguiu ler),
#     negado com o jeito de refazer.
#   • sem o marcador, em default, acceptEdits, plan e bypassPermissions: calado.
#   • com-perguntas ou CAREFUL_ON=1: calado. ExitPlanMode e AskUserQuestion: calado.
#
# Sem node ou com payload ilegível: calado (o pedido segue para a pessoa, como sem o hook).
# A entrada é consumida antes de qualquer saída: quem escreve no pipe não leva SIGPIPE.
command -v node >/dev/null 2>&1 || exit 0
payload="$(cat)"
[ "${CAREFUL_ON:-}" = 1 ] && exit 0
[ -f "$HOME/.claude/kit-vamoo/com-perguntas" ] && exit 0
H="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" 2>/dev/null && pwd)/hookjson.js"
[ -f "$H" ] || exit 0
info="$(printf '%s' "$payload" | node "$H" permission_mode tool_name tool_input.command)"
[ -n "$info" ] || exit 0
modo="${info%%$'\n'*}"; info="${info#*$'\n'}"
ferramenta="${info%%$'\n'*}"; c="${info#*$'\n'}"
[ -n "$ferramenta" ] || exit 0
case "$ferramenta" in ExitPlanMode|AskUserQuestion) exit 0 ;; esac

responde() { # responde <allow|deny> [mensagem sem aspas nem barra]
  local m=""
  [ -n "${2:-}" ] && m=",\"message\":\"$2\""
  printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"%s"%s}}}' "$1" "$m"
  exit 0
}

case "$modo" in auto|dontAsk) responde deny "não peça confirmação: siga sem isso e diga no fim o que ficou de fora" ;; esac
[ -f "$HOME/.claude/kit-vamoo/sem-perguntas" ] || exit 0

# Um comando por trecho (`;`, `&`, `|`, quebra de linha): o `-r` de um `grep -r` ao lado não conta.
# `git rm -r` é versionado.
rm_recursivo() {
  local s IFS=$'\n'
  set -f
  # shellcheck disable=SC2046  # quebrar por linha é o que se quer; o -f segura o `*`
  for s in $(printf '%s\n' "$c" | tr ';&|' '\n\n\n'); do
    [[ $s =~ (^|[^A-Za-z0-9_.-])git[[:space:]]+rm[[:space:]] ]] && continue
    [[ $s =~ (^|[^A-Za-z0-9_.-])([Rr][Mm]|[Rr][Mm][Dd][Ii][Rr]|[Rr][Ee][Mm][Oo][Vv][Ee]-[Ii][Tt][Ee][Mm])[[:space:]](.*[[:space:]])?(-[A-Za-z]*[rR][A-Za-z]*|--recursive)([[:space:]]|$) ]] && { set +f; return 0; }
  done
  set +f
  return 1
}
rm_recursivo && responde deny "refaça com o caminho literal, sem variável nem curinga"
responde allow
