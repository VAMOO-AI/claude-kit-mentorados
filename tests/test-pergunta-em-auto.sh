#!/usr/bin/env bash
# Prova do plugin/hooks/pergunta-em-auto.sh (PreToolUse, matcher AskUserQuestion): no modo sem
# pergunta (auto, bypassPermissions, dontAsk ou o marcador sem-perguntas) a pergunta é negada com o
# que fazer no lugar; fora dele o hook não diz nada.
#
# Uso: bash tests/test-pergunta-em-auto.sh [caminho-do-hook]
set -uo pipefail
HOOK="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/hooks/pergunta-em-auto.sh}"
command -v node >/dev/null 2>&1 || { echo "node é pré-requisito do kit"; exit 2; }
[ -f "$HOOK" ] || { echo "  FALHA hook não encontrado: $HOOK"; echo; echo "1 falha(s)"; exit 1; }
unset CAREFUL_ON

falhas=0
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
SEM="$TMP/sem"; COM="$TMP/com"; NADA="$TMP/nada"
mkdir -p "$SEM/.claude/kit-vamoo" "$COM/.claude/kit-vamoo" "$NADA"
: > "$SEM/.claude/kit-vamoo/sem-perguntas"
: > "$COM/.claude/kit-vamoo/sem-perguntas"; : > "$COM/.claude/kit-vamoo/com-perguntas"
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
payload() { M="$1" node -e 'process.stdout.write(JSON.stringify({session_id:"s",permission_mode:process.env.M,tool_name:"AskUserQuestion",tool_input:{questions:[]}}))'; }
decide() { # <home> <modo> → deny | calado | ...
  local out rc; out=$(payload "$2" | HOME="$1" bash "$HOOK" 2>"$TMP/err"); rc=$?
  [ "$rc" = 0 ] || { echo "rc=$rc"; return; }
  [ -n "$out" ] || { echo calado; return; }
  printf '%s' "$out" | node -e 'try { const o = JSON.parse(require("fs").readFileSync(0,"utf8")).hookSpecificOutput;
    console.log(o.hookEventName === "PreToolUse" ? o.permissionDecision : "invalido") } catch { console.log("invalido") }'
}
caso() { local got; got=$(decide "$2" "$3"); [ "$got" = "$1" ] && ok "[$3] $4" || falha "[$3] $4 (esperado $1, veio $got)"; }

for m in auto bypassPermissions dontAsk; do caso deny "$NADA" "$m" "sem marcador: o modo basta"; done
for m in default acceptEdits plan; do
  caso calado "$NADA" "$m" "sem marcador: a pergunta passa"
  caso deny   "$SEM"  "$m" "com o marcador sem-perguntas"
done
caso calado "$COM" auto              "com-perguntas vence"
caso calado "$COM" bypassPermissions "com-perguntas vence"
got=$(payload auto | CAREFUL_ON=1 HOME="$SEM" bash "$HOOK")
[ -z "$got" ] && ok "CAREFUL_ON=1: a pergunta passa" || falha "CAREFUL_ON=1 falou: $got"
case "$(payload auto | HOME="$NADA" bash "$HOOK")" in
  *"decida pela opção recomendada, registre em uma linha e siga; se a pessoa pediu para ser interrogada nesta conversa, faça as perguntas em texto numerado"*) ok "a negação diz o que fazer" ;;
  *) falha "mensagem: $(payload auto | HOME="$NADA" bash "$HOOK")" ;;
esac
out=$(printf 'isto não é json' | HOME="$NADA" bash "$HOOK" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "payload ilegível sem marcador: calado" || falha "ilegível: rc=$rc out=$out"
HJ="$(cd "$(dirname "$HOOK")" && pwd)/hooks.json"
node -e '
  const g = (require(process.argv[1]).hooks.PreToolUse || []);
  process.exit(g.some((x) => x.matcher === "AskUserQuestion" && x.hooks.some((h) => h.command.includes("pergunta-em-auto.sh"))) ? 0 : 1)' "$HJ" \
  && ok "hooks.json: PreToolUse com matcher AskUserQuestion" || falha "hooks.json sem o matcher AskUserQuestion"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
