#!/usr/bin/env bash
# Prova do plugin/hooks/permission-request.sh (evento PermissionRequest: roda quando o Claude Code
# ia abrir um pedido de permissão, por regra `ask`, por `ask` de hook ou por freio dele).
#
# Em auto e dontAsk a resposta é sempre negar, porque um allow ali anularia o classificador. Em bypass,
# e com o marcador sem-perguntas nos outros modos, aprova; a exceção é o rm recursivo que ainda chegou a
# pedir confirmação (caminho crítico ou comando que o Claude Code não conseguiu ler), negado com o
# jeito de refazer. Sem o marcador fora desses modos, ou com as perguntas pedidas de volta, o hook não diz nada.
#
# Uso: bash tests/test-permission-request.sh [caminho-do-hook]
set -uo pipefail
HOOK="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/hooks/permission-request.sh}"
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

payload() { # <modo> <ferramenta> <comando>
  M="$1" T="$2" C="$3" node -e 'const e=process.env; process.stdout.write(JSON.stringify({session_id:"s",cwd:"/tmp",hook_event_name:"PermissionRequest",permission_mode:e.M,tool_name:e.T,tool_input:{command:e.C}}))'
}
# decide <home> <modo> <ferramenta> <comando> → allow | deny | calado | invalido
decide() {
  local out rc; out=$(payload "$2" "$3" "$4" | HOME="$1" bash "$HOOK" 2>"$TMP/err"); rc=$?
  [ "$rc" = 0 ] || { echo "rc=$rc"; return; }
  [ -n "$out" ] || { echo calado; return; }
  printf '%s' "$out" | node -e 'try { const o = JSON.parse(require("fs").readFileSync(0,"utf8")).hookSpecificOutput;
    console.log(o.hookEventName === "PermissionRequest" ? o.decision.behavior : "invalido") } catch { console.log("invalido") }'
}
caso() { # <esperado> <home> <modo> <descrição> <comando> [ferramenta]
  local got; got=$(decide "$2" "$3" "${6:-Bash}" "$5")
  [ "$got" = "$1" ] && ok "[$3] $4" || falha "[$3] $4 (esperado $1, veio $got)"
}

echo "== auto e dontAsk: nega, com ou sem marcador, nunca aprova =="
for m in auto dontAsk; do
  caso deny "$NADA" "$m" "sem o marcador"            'git push --force origin feat/x'
  caso deny "$SEM"  "$m" "com o marcador"            'git push --force origin feat/x'
  caso deny "$SEM"  "$m" "ferramenta sem comando"    '' mcp__x__y
done
echo "== marcador sem-perguntas, fora do auto: aprova =="
for m in default acceptEdits plan bypassPermissions; do
  caso allow "$SEM" "$m" "comando com regra ask"     'git push --force origin feat/x'
done
caso allow "$SEM" acceptEdits "ferramenta de MCP"    '' mcp__x__y
caso allow "$SEM" acceptEdits "rm sem recursão"      'rm -f saida.txt'
caso allow "$SEM" acceptEdits "git rm -r é versionado" 'git rm -r -q src/velho'
caso allow "$SEM" acceptEdits "grep -r depois de rm comum" 'rm -f x; grep -r TODO src'
echo "== rm recursivo que chegou a pedir confirmação: nega e manda refazer com caminho literal =="
caso deny "$SEM" bypassPermissions "rm -rf com variável"      'rm -rf "$DIR"/*'
caso deny "$SEM" acceptEdits       "rm -r"                    'cd /tmp && rm -r pasta'
caso deny "$SEM" acceptEdits       "rm -f -R"                 '/bin/rm -f -R pasta'
caso deny "$SEM" acceptEdits       "rm --recursive"           'rm --force --recursive pasta'
caso deny "$SEM" acceptEdits       "opção depois do alvo"     'rm pasta -rf'
caso deny "$SEM" acceptEdits       "rm -r na linha de baixo"  $'echo a\nrm -rf /'
caso deny "$SEM" acceptEdits       "xargs rm -rf"             'find . -name x | xargs rm -rf'
caso deny "$SEM" acceptEdits       "PowerShell Remove-Item -Recurse" 'Remove-Item -Recurse -Force $alvo' PowerShell
caso deny "$SEM" acceptEdits       "PowerShell rmdir -r"      'rmdir -r pasta' PowerShell
caso deny "$SEM" acceptEdits       "linha continuada com barra" $'rm \\\n -rf "$X"'
caso deny "$SEM" acceptEdits       "opção entre aspas"        'rm "-rf" $X'
caso deny "$SEM" acceptEdits       "PowerShell ri -Recurse"   'ri -Recurse C:\x' PowerShell
caso deny "$SEM" acceptEdits       "PowerShell del -Recurse"  'del -Recurse pasta' PowerShell
caso deny "$SEM" acceptEdits       "cmd rd /s /q"             'rd /s /q C:\x' PowerShell
caso deny "$SEM" acceptEdits       "cmd erase /s"             'erase /S pasta' PowerShell
caso deny "$SEM" acceptEdits       "Remove-Item -r"           'Remove-Item -r pasta' PowerShell
caso allow "$SEM" acceptEdits      "Remove-Item -Force não é recursivo" 'Remove-Item -Force x' PowerShell
caso allow "$SEM" acceptEdits      "rm -Force do PowerShell não é recursivo" 'rm -Force x' PowerShell
caso allow "$SEM" acceptEdits      "git -C <dir> rm -r é versionado" 'git -C /x rm -r a'
caso allow "$SEM" acceptEdits      "-r depois de -- é nome de arquivo" 'rm -f -- -r'
echo "== bypass sem o marcador: aprova igual (a regra ask antiga do settings.json não pode parar) =="
caso allow "$NADA" bypassPermissions "comando com regra ask" 'git push --force origin feat/x'
caso allow "$NADA" bypassPermissions "ferramenta de MCP"     '' mcp__x__y
caso deny  "$NADA" bypassPermissions "rm -rf com variável"   'rm -rf "$DIR"/*'
echo "== sem o marcador, em default, acceptEdits e plan: calado =="
for m in default acceptEdits plan; do
  caso calado "$NADA" "$m" "não decide"              'git push --force origin feat/x'
done
echo "== perguntas de volta, plano e pergunta de verdade: calado =="
caso calado "$COM"  auto              "com-perguntas, auto"        'ls'
caso calado "$COM"  bypassPermissions "com-perguntas vence o marcador" 'ls'
mkdir -p "$TMP/socom/.claude/kit-vamoo"; : > "$TMP/socom/.claude/kit-vamoo/com-perguntas"
caso calado "$TMP/socom" bypassPermissions "só com-perguntas, bypass" 'ls'
for m in auto bypassPermissions; do
  caso calado "$SEM" "$m" "ExitPlanMode"             '' ExitPlanMode
  caso calado "$SEM" "$m" "AskUserQuestion"          '' AskUserQuestion
done
got=$(payload auto Bash ls | CAREFUL_ON=1 HOME="$SEM" bash "$HOOK")
[ -z "$got" ] && ok "CAREFUL_ON=1: calado" || falha "CAREFUL_ON=1 falou: $got"

echo "== a mensagem de cada negação =="
msg() { payload "$1" Bash "$2" | HOME="$SEM" bash "$HOOK"; }
case "$(msg auto ls)" in *"não peça confirmação: siga sem isso e diga no fim o que ficou de fora"*) ok "auto: diz para seguir sem isso" ;; *) falha "auto: $(msg auto ls)" ;; esac
case "$(msg acceptEdits 'rm -rf "$D"')" in *"refaça com o caminho literal, sem variável nem curinga; se já era literal, não repita: siga sem apagar e diga no fim"*) ok "rm recursivo: diz como refazer" ;; *) falha "rm: $(msg acceptEdits 'rm -rf x')" ;; esac

echo "== fail-open: payload ilegível ou sem node =="
out=$(printf 'isto não é json' | HOME="$SEM" bash "$HOOK" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "payload ilegível: calado" || falha "ilegível: rc=$rc out=$out"
mkdir -p "$TMP/bin"; printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v cat)" > "$TMP/bin/cat"; chmod +x "$TMP/bin/cat"
p=$(payload auto Bash ls)
out=$(printf '%s' "$p" | HOME="$SEM" PATH="$TMP/bin" "$BASH" "$HOOK" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "sem node: calado" || falha "sem node: rc=$rc out=$out"

echo "== registrado no plugin =="
HJ="$(cd "$(dirname "$HOOK")" && pwd)/hooks.json"
node -e '
  const g = (require(process.argv[1]).hooks.PermissionRequest || []);
  process.exit(g.some((x) => !x.matcher && x.hooks.some((h) => h.command.includes("permission-request.sh"))) ? 0 : 1)' "$HJ" \
  && ok "hooks.json: PermissionRequest, sem matcher" || falha "hooks.json sem o PermissionRequest"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
