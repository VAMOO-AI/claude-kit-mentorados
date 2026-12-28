#!/usr/bin/env bash
# Prova de regressão do plugin/hooks/pre-prompt.sh, o dispatcher do UserPromptSubmit.
#
# Até a 0.28.3 eram entries separados no settings.json, cada um um processo `sh` mais um
# `bash <hook>` por prompt. O dispatcher lê o payload uma vez e tem que devolver o que os
# hooks devolviam separados: os avisos concatenados na ordem, o exit ≠ 0 do primeiro que
# falha, e nada quando ninguém fala. Cada caso passa pelo DISPATCHER, com os hooks reais
# ao lado dele.
#
# Depois da 0.64 a fila ficou com três (warn-sem-node, session-size-guard, repo-session): o
# branch-guard, o memoria-worktree-link e o worktree-seed-env foram cortados, e a
# devolução do compact virou o compact-estado.sh no SessionStart(compact). Em 09/11/2026
# (decisão D3) o repo-session saiu junto com o block-parallel-clone-switch, que era o único
# leitor dos markers dele: ficaram dois.
#
# Linha que começa com `@usuario ` (o aviso do session-size) é para a pessoa: sai num JSON,
# no systemMessage, e o resto vai para o modelo no additionalContext do mesmo JSON. Sem
# linha assim, a saída continua texto puro. Sem node, ou com a cadeia saindo ≠ 0, sai o
# texto sem o prefixo.
#
# Uso: bash tests/test-pre-prompt.sh [caminho-do-dispatcher]
set -uo pipefail
HOOK="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/hooks/pre-prompt.sh}"
[ -f "$HOOK" ] || { echo "dispatcher não encontrado: $HOOK"; exit 2; }
command -v node >/dev/null 2>&1 || { echo "node é pré-requisito do kit"; exit 2; }
HOOKS_DIR="$(cd "$(dirname "$HOOK")" && pwd)"
SCRIPTS_DIR="$(cd "$HOOKS_DIR/../scripts" && pwd)"
BASH_BIN="$(command -v bash)"
# Hook do plugin resolve o hookjson.js em ../scripts: pasta de hooks avulsa precisa do
# helper ao lado, senão o hook sai 0 fail-open e o teste aprovaria um dispatcher mudo.
árvore() { mkdir -p "$1/hooks" "$1/scripts"; cp "$SCRIPTS_DIR/hookjson.js" "$1/scripts/"; printf '%s' "$1/hooks"; }
# Cada comando entra no PATH falso como um script que chama o binário pelo caminho
# absoluto, e não por `ln -s`: no Git Bash o MSYS copia o .exe em vez de ligar, e a cópia,
# longe da msys-2.0.dll de /usr/bin, nem carrega. O cat que lê o payload morria e o
# dispatcher via payload vazio.
liga() { printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$2")" > "$1/$2"; chmod +x "$1/$2"; }
# PATH só com o que o dispatcher e os hooks falsos usam — sem node.
sem_node() { mkdir -p "$1"; for c in cat sed; do liga "$1" "$c"; done; printf '%s' "$1"; }

falhas=0
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
REPO="$TMP/repo"; mkdir -p "$REPO"
git -C "$REPO" init -q -b main
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
TP="$TMP/transcript.jsonl"; : > "$TP"
# transcript cujo último turno tem <ctx> tokens de contexto: o session-size-guard mede o usage
contexto() { printf '{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":2,"cache_creation_input_tokens":1000,"cache_read_input_tokens":%d}}}\n' $(( $1 - 1002 )) > "$TP"; }

# roda <sid> <cwd> [pasta-de-hooks] [PATH] → rc; stdout em $TMP/out, stderr em $TMP/err
roda() {
  S="$1" D="$2" T="$TP" node -e 'process.stdout.write(JSON.stringify({session_id:process.env.S,cwd:process.env.D,transcript_path:process.env.T,prompt:"oi"}))' \
    | ( cd "$2" && PATH="${4:-$PATH}" PRE_PROMPT_HOOKS_DIR="${3:-}" "$BASH_BIN" "$HOOK" ) >"$TMP/out" 2>"$TMP/err"
  echo $?
}
# json <campo.com.pontos> → o valor no JSON de $TMP/out; <ausente> se o campo não existe;
# <não é JSON> se a saída não é UM objeto JSON (o Claude Code só lê JSON assim).
json() {
  node -e '
    let o;
    try { o = JSON.parse(require("fs").readFileSync(0, "utf8")); } catch (e) { process.stdout.write("<não é JSON>"); process.exit(0); }
    for (const k of process.argv[1].split(".")) o = o == null ? undefined : o[k];
    process.stdout.write(o === undefined ? "<ausente>" : String(o));
  ' "$1" < "$TMP/out"
}
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
espera_rc() { [ "$1" = "$2" ] && ok "$3" || falha "$3 (esperado rc=$1, veio rc=$2)"; }
contem()     { grep -qF -- "$2" "$1" && ok "$3" || falha "$3 (não achei '$2' em: $(cat "$1"))"; }
nao_contem() { grep -qF -- "$2" "$1" && falha "$3 (achei '$2')" || ok "$3"; }
igual()   { [ "$1" = "$2" ] && ok "$3" || falha "$3 (esperado '$1', veio '$2')"; }
tem()     { case "$2" in *"$1"*) ok "$3" ;; *) falha "$3 (não achei '$1' em: $2)" ;; esac; }
nao_tem() { case "$2" in *"$1"*) falha "$3 (achei '$1' em: $2)" ;; *) ok "$3" ;; esac; }
texto_puro() { case "$(head -c1 "$TMP/out")" in "{") falha "$1 (saiu JSON: $(cat "$TMP/out"))" ;; *) ok "$1" ;; esac; }

echo "== primeiro prompt: silêncio, e nenhum marker de sessão é gravado (o repo-session saiu) =="
rc=$(roda s1 "$REPO")
espera_rc 0 "$rc" "sai 0"
[ -s "$TMP/out" ] && falha "stdout deveria estar vazio: $(cat "$TMP/out")" || ok "stdout vazio (nenhum hook tinha o que dizer)"
[ -e "$HOME/.claude/.cache/repo-sessions" ] && falha "o pre-prompt ainda grava marker em ~/.claude/.cache/repo-sessions" || ok "nada em ~/.claude/.cache/repo-sessions"
[ -e "$HOOKS_DIR/repo-session.sh" ] && falha "repo-session.sh ainda está em plugin/hooks" || ok "repo-session.sh saiu de plugin/hooks"

echo
echo "== contexto de 310K: o session-size vai para a pessoa, e nada para o modelo =="
contexto 310000
git -C "$REPO" switch -q -c feat/outra
rc=$(roda s1 "$REPO")
espera_rc 0 "$rc" "sai 0"
aviso=$(json systemMessage)
tem "~310K tokens" "$aviso" "systemMessage traz o aviso do session-size"
case "$aviso" in "@usuario"*|"<"*) falha "systemMessage com o prefixo, ou ausente: $aviso" ;; *) ok "systemMessage sem o prefixo @usuario" ;; esac
igual "<ausente>" "$(json hookSpecificOutput)" "troca de branch entre prompts não vira aviso (o branch-guard saiu)"
rc=$(roda s1 "$REPO")
[ -s "$TMP/out" ] && falha "repetiu aviso: $(cat "$TMP/out")" || ok "prompt seguinte: nada a repetir"
rc=$(roda s2 "$REPO")
tem "~310K tokens" "$(json systemMessage)" "sessão nova com 310K: aviso para a pessoa"
igual "<ausente>" "$(json hookSpecificOutput)" "…e sem additionalContext quando só a pessoa tem aviso"

echo
echo "== aviso para a pessoa com outros hooks falando: separa, na ordem =="
PESSOA="$(árvore "$TMP/pessoa")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo "@usuario pra-pessoa"' 'exit 0' > "$PESSOA/session-size-guard.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo primeiro' 'exit 0' > "$PESSOA/warn-sem-node.sh"
rc=$(roda s5 "$REPO" "$PESSOA")
espera_rc 0 "$rc" "sai 0"
igual "pra-pessoa" "$(json systemMessage)" "systemMessage é só a linha @usuario, sem o prefixo"
igual "primeiro" "$(json hookSpecificOutput.additionalContext)" "additionalContext tem o resto"

echo
echo "== dois hooks, na ordem, os dois com o payload; os cortados não rodam mais =="
TRES="$(árvore "$TMP/tres")"
for h in warn-sem-node session-size-guard; do
  printf '%s\n' '#!/bin/bash' "case \"\$(cat)\" in *'\"session_id\":\"s4\"'*) echo $h-leu ;; *) echo $h-sem-payload ;; esac" 'exit 0' > "$TRES/$h.sh"
done
for h in precompact-devolve branch-guard memoria-worktree-link worktree-seed-env warn-sem-jq repo-session; do
  printf '%s\n' '#!/bin/bash' "echo $h-RODOU" 'exit 0' > "$TRES/$h.sh"
done
rc=$(roda s4 "$REPO" "$TRES")
espera_rc 0 "$rc" "sai 0"
# O warn-sem-jq do kit do time saiu da cadeia (F8a do núcleo único): mesmo que um
# ~/.claude/hooks antigo ainda o tenha, ele não roda.
igual "$(printf 'warn-sem-node-leu\nsession-size-guard-leu')" "$(cat "$TMP/out")" "os dois leem o payload, nesta ordem, e nenhum hook cortado roda (nem o repo-session de um ~/.claude/hooks antigo)"

echo
echo "== sem linha @usuario, texto puro como antes, na ordem =="
TEXTO="$(árvore "$TMP/texto")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo primeiro' 'exit 0' > "$TEXTO/warn-sem-node.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo segundo' 'exit 0' > "$TEXTO/session-size-guard.sh"
rc=$(roda s6 "$REPO" "$TEXTO")
espera_rc 0 "$rc" "sai 0"
texto_puro "não vira JSON"
igual "$(printf 'primeiro\nsegundo')" "$(cat "$TMP/out")" "os textos chegam concatenados, na ordem"

echo
echo "== sem node (ou com o node quebrado): texto puro, sem o prefixo =="
SEM="$(sem_node "$TMP/sem-node")"
rc=$(roda s7 "$REPO" "$PESSOA" "$SEM")
espera_rc 0 "$rc" "sem node: sai 0"
igual "$(printf 'primeiro\npra-pessoa')" "$(cat "$TMP/out")" "sem node: tudo em texto, o aviso sem @usuario"
QUEBRADO="$(sem_node "$TMP/node-quebrado")"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$QUEBRADO/node"; chmod +x "$QUEBRADO/node"
rc=$(roda s8 "$REPO" "$PESSOA" "$QUEBRADO")
espera_rc 0 "$rc" "node que falha: sai 0"
igual "$(printf 'primeiro\npra-pessoa')" "$(cat "$TMP/out")" "node que falha: mesmo texto de quem não tem node"
# Sem node e sem sed: o prefixo sai em bash puro. A máquina sem node é justamente a que pode
# não ter outras coisas, e o fallback com sed devolvia nada.
MINIMO="$TMP/minimo"; mkdir -p "$MINIMO"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v cat)" > "$MINIMO/cat"; chmod +x "$MINIMO/cat"
rc=$(roda s9 "$REPO" "$PESSOA" "$MINIMO")
espera_rc 0 "$rc" "PATH só com cat: sai 0"
igual "$(printf 'primeiro\npra-pessoa')" "$(cat "$TMP/out")" "PATH só com cat: o mesmo texto, sem o prefixo"

echo
echo "== hook ausente é pulado; pasta vazia sai 0 calado =="
SO_UM="$(árvore "$TMP/so-um")"; cp "$HOOKS_DIR/session-size-guard.sh" "$SO_UM/"
rc=$(roda s10 "$REPO" "$SO_UM")
espera_rc 0 "$rc" "só session-size-guard instalado: sai 0"
tem "~310K tokens" "$(json systemMessage)" "…e o session-size-guard que existe segue avisando"
VAZIO="$(árvore "$TMP/vazio")"
rc=$(roda s1 "$REPO" "$VAZIO")
espera_rc 0 "$rc" "pasta sem hook sai 0"
[ -s "$TMP/out" ] && falha "stdout deveria estar vazio" || ok "stdout vazio"

echo
echo "== cadeia: o primeiro código ≠ 0 encerra, com o stdout e o stderr dele =="
FALSOS="$(árvore "$TMP/falsos")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo "@usuario aviso-do-primeiro"' 'exit 0' > "$FALSOS/warn-sem-node.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo bloqueio' 'echo motivo >&2' 'exit 2' > "$FALSOS/session-size-guard.sh"
rc=$(roda s9 "$REPO" "$FALSOS")
espera_rc 2 "$rc" "exit 2 do hook vira exit 2 da cadeia"
contem "$TMP/out" 'aviso-do-primeiro' "o que os anteriores disseram é repassado"
nao_contem "$TMP/out" '@usuario' "…sem o prefixo @usuario"
texto_puro "…em texto puro, como antes (JSON mudaria o efeito do exit ≠ 0)"
contem "$TMP/out" 'bloqueio' "stdout do hook que saiu ≠ 0 é repassado"
contem "$TMP/err" 'motivo' "stderr do hook que saiu ≠ 0 é repassado"
# Com dois hooks na cadeia, "o seguinte não roda" precisa do bloqueio no primeiro.
PRIMEIRO="$(árvore "$TMP/bloqueia-primeiro")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo bloqueio' 'exit 2' > "$PRIMEIRO/warn-sem-node.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo NAO-DEVIA-RODAR' 'exit 0' > "$PRIMEIRO/session-size-guard.sh"
rc=$(roda s9 "$REPO" "$PRIMEIRO")
espera_rc 2 "$rc" "exit 2 do primeiro hook encerra a cadeia"
nao_contem "$TMP/out" 'NAO-DEVIA-RODAR' "o hook seguinte não roda"

echo
echo "== cadeia: exit fora de 0 e 2 é bug do hook, e os seguintes rodam =="
# Até a 0.53 um `set -eu` num hook do meio desligava os seguintes. Entries separados
# rodavam todos.
BUG="$(árvore "$TMP/bug")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo aviso-do-primeiro' 'exit 0' > "$BUG/warn-sem-node.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo saida-do-bug' 'echo erro-do-bug >&2' 'exit 1' > "$BUG/session-size-guard.sh"
rc=$(roda s9 "$REPO" "$BUG")
espera_rc 0 "$rc" "hook com exit 1 não encerra a cadeia: sai 0"
modelo=$(json hookSpecificOutput.additionalContext)
pessoa=$(json systemMessage)
tem 'aviso-do-primeiro' "$modelo" "o que os anteriores disseram continua chegando"
nao_tem 'saida-do-bug' "$modelo" "o stdout do hook com bug não vira contexto"
tem 'session-size-guard.sh saiu 1' "$pessoa" "a pessoa vê qual hook falhou (systemMessage)"
contem "$TMP/err" '[pre-prompt] session-size-guard.sh saiu 1 (bug do hook; cadeia segue)' "stderr diz qual hook falhou e com que código"
contem "$TMP/err" 'erro-do-bug' "stderr do hook com bug é repassado"
contem "$TMP/err" 'saida-do-bug' "…e o stdout dele também, para diagnóstico"
# Com dois hooks na cadeia, "o seguinte roda" precisa do bug no primeiro.
BUG1="$(árvore "$TMP/bug-primeiro")"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo saida-do-bug' 'exit 1' > "$BUG1/warn-sem-node.sh"
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'echo seguinte-rodou' 'exit 0' > "$BUG1/session-size-guard.sh"
rc=$(roda s9 "$REPO" "$BUG1")
espera_rc 0 "$rc" "bug no primeiro hook: a cadeia sai 0"
tem 'seguinte-rodou' "$(json hookSpecificOutput.additionalContext)" "o hook seguinte roda e chega ao modelo"

echo
echo "== modo sem perguntas: uma linha ao modelo, uma vez por sessão =="
# O payload de SessionStart não traz permission_mode (capturado na 2.1.358); o de UserPromptSubmit traz.
AVISO="kit-vamoo: modo sem perguntas"
prompt() { # prompt <home> <sid> <modo> [CAREFUL_ON]
  printf '{"session_id":"%s","cwd":"%s","transcript_path":"%s","permission_mode":"%s","hook_event_name":"UserPromptSubmit","prompt":"oi \\"permission_mode\\":\\"auto\\""}' "$2" "$REPO" "$TMP/vazio.jsonl" "$3" \
    | HOME="$1" CAREFUL_ON="${4:-}" "$BASH_BIN" "$HOOK" 2>&1
}
: > "$TMP/vazio.jsonl"
H0="$TMP/h0"; H1="$TMP/h1"; H2="$TMP/h2"; mkdir -p "$H0" "$H1/.claude/kit-vamoo" "$H2/.claude/kit-vamoo"
: > "$H1/.claude/kit-vamoo/sem-perguntas"; : > "$H2/.claude/kit-vamoo/sem-perguntas"; : > "$H2/.claude/kit-vamoo/com-perguntas"
for m in auto bypassPermissions dontAsk; do
  tem "$AVISO" "$(prompt "$H0" "m-$m" "$m")" "sem marcador, modo $m: avisa"
done
tem "$AVISO" "$(prompt "$H1" m1 default)" "marcador em default: avisa"
igual "" "$(prompt "$H1" m1 default)" "segundo prompt da mesma sessão: calado"
tem "$AVISO" "$(prompt "$H1" m2 default)" "sessão nova: avisa de novo"
igual "" "$(prompt "$H0" m3 default)" "sem marcador em default: calado (o texto do prompt não conta)"
tem "$AVISO" "$(prompt "$H0" m3 auto)" "a sessão que passou para auto é avisada"
igual "" "$(prompt "$H2" m4 auto)" "com-perguntas: calado"
igual "" "$(prompt "$H1" m5 auto 1)" "CAREFUL_ON=1: calado"
igual 1 "$(prompt "$H1" m6 auto | wc -l | tr -d ' ')" "o aviso é uma linha só"

echo
echo "== fail-open =="
rc=$(printf '' | bash "$HOOK" >/dev/null 2>&1; echo $?)
espera_rc 0 "$rc" "payload vazio sai 0"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
