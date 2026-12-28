#!/usr/bin/env bash
# PermissionRequest: roda quando o Claude Code ia abrir um pedido de permissão (regra `ask`, `ask`
# de hook ou freio dele). Responde no lugar da pessoa quando ela pediu para não ser perguntada.
# Não vence `permissions.deny`.
#
#   • auto e dontAsk (com ou sem marcador): deny. Um allow ali anularia o classificador.
#   • bypassPermissions, e o marcador ~/.claude/kit-vamoo/sem-perguntas nos outros modos: allow, até
#     para regra `ask` do settings.json (quem só atualizou o plugin ainda tem as do kit antigo).
#     Exceção: rm recursivo que ainda chegou a pedir (caminho crítico, ou comando que o Claude Code
#     não conseguiu ler), negado com o jeito de refazer.
#   • sem o marcador, em default, acceptEdits e plan: calado.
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
[ "$modo" = bypassPermissions ] || [ -f "$HOME/.claude/kit-vamoo/sem-perguntas" ] || exit 0

# Um comando por trecho (`;`, `&`, `|`, quebra de linha, depois de juntar a linha continuada): o `-r`
# de um `grep -r` ao lado não conta. As aspas saem antes, porque `rm "-rf"` é o mesmo comando. `-r`
# junto de outras letras só no rm/rmdir (`-Force` não é recursivo); no PowerShell vale `-r`…`-Recurse`,
# e no cmd, `/s`. `git rm -r` é versionado.
rm_recursivo() {
  local s w prog t="${c//\\$'\n'/ }" IFS=$'\n' trechos
  t="${t//[\"\']/}"
  set -f
  # shellcheck disable=SC2207  # quebrar por linha é o que se quer; o -f segura o `*`
  trechos=($(printf '%s\n' "$t" | tr ';&|' '\n\n\n'))
  IFS=$' \t\r'
  shopt -s nocasematch
  for s in ${trechos[@]+"${trechos[@]}"}; do
    [[ $s =~ (^|[^A-Za-z0-9_.-])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)*[[:space:]]+rm[[:space:]] ]] && continue
    prog=""
    for w in $s; do
      if [ -z "$prog" ]; then
        while [[ $w == [\(\{\$\\\`]* ]]; do w="${w:1}"; done
        case "${w##*/}" in
          rm|rmdir) prog="${w##*/}" ;;
          remove-item|ri|rd|del|erase) prog="ps" ;;
        esac
        continue
      fi
      [ "$w" = -- ] && break
      if [[ $w == --recursive || $w =~ ^-r(e(c(u(r(se?)?)?)?)?)?$ ]] \
         || { { [[ $prog == rm || $prog == rmdir ]]; } && [[ $w =~ ^-[dfiprv]+$ && $w == *r* ]]; } \
         || { [[ $prog != rm ]] && [[ ${w%)} == /s ]]; }; then
        shopt -u nocasematch; set +f; return 0
      fi
    done
  done
  shopt -u nocasematch; set +f
  return 1
}
rm_recursivo && responde deny "refaça com o caminho literal, sem variável nem curinga; se já era literal, não repita: siga sem apagar e diga no fim"
responde allow
