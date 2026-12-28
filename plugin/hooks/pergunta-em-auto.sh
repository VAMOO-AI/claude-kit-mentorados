#!/usr/bin/env bash
# PreToolUse(AskUserQuestion): no modo sem pergunta (a mesma definição do check-careful) nega a
# pergunta e diz o que fazer no lugar. Fora dele, calado.
#
# Modo sem pergunta: permission_mode auto, bypassPermissions ou dontAsk, ou o marcador
# ~/.claude/kit-vamoo/sem-perguntas em qualquer modo. O marcador com-perguntas e CAREFUL_ON=1
# devolvem as perguntas. Sem node: calado.
# A entrada é consumida antes de qualquer saída: quem escreve no pipe não leva SIGPIPE.
command -v node >/dev/null 2>&1 || exit 0
payload="$(cat)"
[ "${CAREFUL_ON:-}" = 1 ] && exit 0
[ -f "$HOME/.claude/kit-vamoo/com-perguntas" ] && exit 0
H="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" 2>/dev/null && pwd)/hookjson.js"
[ -f "$H" ] || exit 0
if [ ! -f "$HOME/.claude/kit-vamoo/sem-perguntas" ]; then
  case "$(printf '%s' "$payload" | node "$H" permission_mode)" in auto|bypassPermissions|dontAsk) ;; *) exit 0 ;; esac
fi
printf '%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"decida pela opção recomendada, registre em uma linha e siga; se a pessoa pediu para ser interrogada nesta conversa, faça as perguntas em texto numerado"}}'
exit 0
