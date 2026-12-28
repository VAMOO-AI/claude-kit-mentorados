#!/usr/bin/env bash
# warn-sem-perguntas.sh — UserPromptSubmit (roda no pre-prompt.sh). Modo sem perguntas valendo
# (a definição do check-careful): uma linha ao modelo, uma vez por sessão, para ele saber sem
# depender do CLAUDE.md da pessoa (pelo celular ou pelo app, é o único jeito de ele saber do
# marcador). Só builtins, mais um mkdir na primeira vez: roda em todo prompt. Nunca bloqueia.
[ "${CAREFUL_ON:-}" = 1 ] && exit 0
[ -f "$HOME/.claude/kit-vamoo/com-perguntas" ] && exit 0
IFS= read -r -d '' payload || true
# O texto do prompt chega com as aspas escapadas e não casa com estas expressões.
re_modo='"permission_mode"[[:space:]]*:[[:space:]]*"(auto|bypassPermissions|dontAsk)"'
[[ $payload =~ $re_modo ]] || [ -f "$HOME/.claude/kit-vamoo/sem-perguntas" ] || exit 0
sid=""
re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
[[ $payload =~ $re_sid ]] && sid="${BASH_REMATCH[1]//[^A-Za-z0-9_-]/}"
# Sem como gravar o marcador, avisa em todo prompt: repetir é melhor que calar.
if [ -n "$sid" ]; then
  dir="$HOME/.claude/.cache/kit-vamoo/aviso-sem-perguntas"
  [ -f "$dir/$sid" ] && exit 0
  { [ -d "$dir" ] || mkdir -p "$dir"; } 2>/dev/null && { : > "$dir/$sid"; } 2>/dev/null
fi
echo "⚙️ kit-vamoo: modo sem perguntas nesta sessão. Não pergunte nem espere confirmação; no fim, diga o que assumiu e o que ficou de fora."
exit 0
