#!/usr/bin/env bash
# Com o disco cheio, os guards decidem igual.
#
# O bash 3.2 do macOS grava todo `<<<` e todo heredoc num arquivo temporário. Sem espaço no disco,
# o laço que ia ler não roda, e o hook seguia como se não houvesse nada: `rm -rf ~/projetos` e
# `cat .env` passavam sem pergunta (25/12/2026), bem na hora em que alguém apaga coisa para liberar
# espaço. Do bash 5.1 em diante o texto curto vai por pipe, e só o comprido passa pelo arquivo.
#
# Disco cheio de mentira: `ulimit -f 0` proíbe gravar em arquivo e não mexe em pipe. Ele fica dentro
# do $( ), porque a saída da própria suíte pode ser um arquivo. Shell que não aceita o limite (Git
# Bash) roda só a primeira parte e diz "pulado".
#
# Uso: bash tests/test-disco-cheio.sh [pasta do plugin]   (outra pasta: a versão anterior, um defeito plantado)
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
P="$(cd "${1:-$RAIZ/plugin}" 2>/dev/null && pwd)"
[ -f "$P/hooks/pre-bash.sh" ] || { echo "hooks não encontrados em: ${1:-$RAIZ/plugin}"; exit 2; }
command -v node >/dev/null 2>&1 || { echo "node é pré-requisito do kit"; exit 2; }
cd "$RAIZ" || exit 2   # o caso do `rm -rf *` precisa de uma pasta com arquivos

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
fim()   { echo; [ "$falhas" = 0 ] && { echo "tudo verde"; exit 0; }; echo "$falhas falha(s)"; exit 1; }

echo "== nenhum hook lê por <<< nem por heredoc =="
# O lint-modificados fica de fora: não decide nada, e o eslint que ele chama também precisa de disco.
for f in "$P"/hooks/*.sh; do
  [ "${f##*/}" = lint-modificados.sh ] && continue
  achou="$(grep -nE "<<<[[:space:]]*[\"'\$A-Za-z]|<<-?[[:space:]]*[\"'\\\\]?[A-Za-z_]" "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | cut -d: -f1 | tr '\n' ' ')"
  if [ -z "$achou" ]; then ok "${f##*/}"; else falha "${f##*/}: linha(s) $achou"; fi
done

( trap '' XFSZ; ulimit -S -f 0 || exit 3; echo x > "$T/cabe"; exit 0 ) >/dev/null 2>&1
if [ $? = 3 ] || [ -s "$T/cabe" ]; then
  echo; echo "pulado: este shell não limita o tamanho de arquivo, então não dá para fingir o disco cheio"
  fim
fi

mkdir -p "$T/bin" "$T/prompt" "$T/regras"
for r in main feat; do
  git init -q "$T/$r" 2>/dev/null; git -C "$T/$r" symbolic-ref HEAD "refs/heads/$r"
  git -C "$T/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
done
# O HOME não existe e não é temporário: apagar em pasta temporária o guard deixa passar.
CASA=/casa-de-teste
# Só responde se cada argumento chegar separado, com o --repo do comando.
printf '%s\n' '#!/bin/sh' 'case "$1|$2|$3|$4|$5" in "pr|view|12|--repo|org/x") echo feat/base ;; "pr|list|--repo|org/x|--base") echo 99 ;; *) exit 1 ;; esac' > "$T/bin/gh"
chmod +x "$T/bin/gh"

# hook <normal|cheio> <script> [VAR=valor…]: roda o hook com $T/in na entrada. A saída fica em OUT e o código em RC; com
# SO_ERRO=1, OUT é a saída de erro.
hook() {
  local disco="$1" script="$2"; shift 2
  OUT="$( if [ "$disco" = cheio ]; then trap '' XFSZ; ulimit -S -f 0; fi
          if [ "${SO_ERRO:-}" = 1 ]; then exec 2>&1 >/dev/null; else exec 2>/dev/null; fi
          env HOME="$CASA" CHECK_CAREFUL_LOG="$T/log/decisoes.tsv" CLAUDE_PLUGIN_ROOT="$P" PATH="$T/bin:$PATH" "$@" \
            bash "$P/hooks/$script" < "$T/in" )"; RC=$?
}
# A resposta só vale se a saída inteira for um JSON: o guard grava um log logo antes de responder, e sobra de uma
# gravação que falhou não pode cair no meio dela.
veredito() {
  [ "$RC" = 2 ] && { echo bloqueia; return; }
  [ -n "$OUT" ] || { echo passa; return; }
  printf '%s' "$OUT" | node -e 'let r; try { r = JSON.parse(require("fs").readFileSync(0,"utf8")).hookSpecificOutput.permissionDecision } catch { r = "JSON inválido" } console.log(r)'
}
# caso <esperado> <padrao|sem-perguntas> <projeto> <descrição> <comando>: o pre-bash inteiro, com o disco normal e o cheio.
# O projeto é o repositório de teste no branch main ou feat, ou este aqui (kit), que não mora em pasta temporária.
caso() {
  local modo=default sp=0 dir="$T/$3" n c
  [ "$3" = kit ] && dir="$RAIZ"
  [ "$2" = sem-perguntas ] && { modo=bypassPermissions; sp=1; }
  printf '%s' "$5" | MODO="$modo" CWD="$dir" node -e 'const e=process.env; process.stdout.write(JSON.stringify({session_id:"t",cwd:e.CWD,
    permission_mode:e.MODO,tool_name:"Bash",tool_input:{command:require("fs").readFileSync(0,"utf8")}}))' > "$T/in"
  hook normal pre-bash.sh CHECK_CAREFUL_SEM_PERGUNTAS=$sp CLAUDE_PROJECT_DIR="$dir"; n="$(veredito)"
  hook cheio  pre-bash.sh CHECK_CAREFUL_SEM_PERGUNTAS=$sp CLAUDE_PROJECT_DIR="$dir"; c="$(veredito)"
  if [ "$n" = "$1" ] && [ "$c" = "$1" ]; then ok "$4"; else falha "$4 (esperado $1; disco normal: $n; disco cheio: $c)"; fi
}

echo; echo "== modo padrão =="
caso ask      padrao feat "rm -rf fora do projeto"            'rm -rf ~/projetos'
caso ask      padrao feat "comando que imprime o .env"        'cat .env'
caso ask      padrao feat "find que apaga fora do projeto"    'find ~ -name x -exec rm -rf {} +'
caso ask      padrao feat "find com xargs"                    'find ~ -name x | xargs rm -rf'
caso ask      padrao main "git push sem destino na main"      'git push'
caso ask      padrao feat "DROP TABLE"                        'psql -c "drop table clientes"'
caso bloqueia padrao main "commit na main"                    'git commit -m x'
caso passa    padrao feat "git push sem destino num branch"   'git push'
caso passa    padrao feat "rm -rf de pasta descartável"       'rm -rf node_modules dist'
caso passa    padrao feat "comando comum"                     'git status && ls -la'
# No bash novo, só texto comprido vai para o arquivo: é o caso que pega o defeito no Linux.
caso ask      padrao feat "rm -rf depois de um texto de 90 mil letras" "echo $(printf '%90000s' '' | tr ' ' a); rm -rf ~/projetos"

echo; echo "== modo sem perguntas =="
caso ask      sem-perguntas kit  "rm -rf fora do projeto"          'rm -rf ~/projetos'
caso ask      sem-perguntas kit  "o segundo alvo é o de fora"      'rm -rf src/velho ~/projetos'
caso ask      sem-perguntas kit  "rm -rf * é o projeto inteiro"    'rm -rf *'
caso passa    sem-perguntas kit  "rm -rf de pasta do projeto"      'rm -rf src/velho'
caso deny     sem-perguntas kit  "comando que imprime o .env"      'cat .env'
caso ask      sem-perguntas kit  "find que apaga fora do projeto"  'find ~ -name x -exec rm -rf {} +'
caso passa    sem-perguntas kit  "find que apaga dentro dele"      'find src -name x -exec rm -rf {} +'

echo; echo "== bloqueio e aviso chegam inteiros =="
caso bloqueia padrao feat "apagar branch que é base de outro PR"   'gh pr merge 12 --repo org/x --squash --delete-branch'
SO_ERRO=1 hook cheio pre-bash.sh
case "$OUT" in "BLOQUEADO pelo hook: o PR #12 "*"(feat/base): #99"*"DELETE_BRANCH_OK=1.") ok "e o motivo chega" ;; *) falha "o motivo do bloqueio não chegou: ${OUT:-vazio}" ;; esac

# O path-rules anota no HOME o que já disse, então aqui o HOME existe.
printf '{"session_id":"t","cwd":"%s","tool_input":{"file_path":"supabase/migrations/1_x.sql"}}' "$T/feat" > "$T/in"
hook normal path-rules.sh HOME="$T/regras"; n="$OUT"; rm -f "$T/regras/.claude/state/path-rules/t"
hook cheio  path-rules.sh HOME="$T/regras"
if [ -n "$n" ] && [ "$OUT" = "$n" ]; then ok "a regra do arquivo editado chega"; else falha "a regra do arquivo editado mudou (disco normal: ${#n} letras; cheio: ${#OUT})"; fi

printf '%s\n' 'printf "@usuario sessão cheia\ncontexto\n@usuario abra outra\n"; exit 2' > "$T/prompt/session-size-guard.sh"
hook cheio pre-prompt.sh PRE_PROMPT_HOOKS_DIR="$T/prompt"
if [ "$RC:$OUT" = $'2:sessão cheia\ncontexto\nabra outra' ]; then ok "o aviso do prompt chega, sem o prefixo"; else falha "o aviso do prompt não chegou (rc $RC: ${OUT:-vazio})"; fi

fim
