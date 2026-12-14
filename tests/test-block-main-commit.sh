#!/usr/bin/env bash
# Prova de regressão do hooks/block-main-commit.sh.
#
# O falso positivo que originou esta suíte (30/08/2026): `cd` com o path ENTRE ASPAS não
# era reconhecido — o char class do sed excluía `"`, o cdp saía vazio, o hook caía no cwd
# da SESSÃO e bloqueava commit legítimo dentro de worktree. E aspas é a prática correta
# aqui: há repo com espaço no nome ("MEU PROJETO /"). O hook punia o jeito certo.
#
# `cd $VAR` sem aspas "passava" por acidente, não por acerto: o tgt virava a string
# literal `$VAR`, o git não resolvia, a branch saía vazia e o case não casava.
#
# Uso: bash tests/test-block-main-commit.sh [caminho-do-hook]
set -uo pipefail
# --codex refaz cada caso no payload do Codex: comando em array (`/bin/zsh -lc <cmd>`) e a
# pasta em tool_input.workdir, sem o cwd do Claude Code (F1 do núcleo único, #241).
CODEX=0; [ "${1:-}" = "--codex" ] && { CODEX=1; shift; }
HOOK="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/hooks/block-main-commit.sh}"
[ -f "$HOOK" ] || { echo "hook não encontrado: $HOOK"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq ausente"; exit 2; }

falhas=0
. "$(dirname "$0")/lib-esperado-falhar.sh"
# Repo em main COM commit: o hook isenta o repo ainda sem commit nenhum (o primeiro commit de
# um `git init` só pode cair na branch inicial), então fixture vazio não prova bloqueio.
semeia() { git -C "$1" -c user.email=t@t.invalid -c user.name=t commit -q --allow-empty -m init 2>/dev/null; }
MAIN=$(mktemp -d);  git -C "$MAIN" init -q -b main 2>/dev/null; semeia "$MAIN"
VAZIO=$(mktemp -d); git -C "$VAZIO" init -q -b main 2>/dev/null
FEAT=$(mktemp -d);  git -C "$FEAT" init -q -b feat/x 2>/dev/null
COM_ESPACO=$(mktemp -d)/"pasta com espaço"; mkdir -p "$COM_ESPACO"; git -C "$COM_ESPACO" init -q -b feat/y 2>/dev/null

# O caso de 31/08, que a suíte anterior não reproduzia: o path com espaço tem
# como PREFIXO um repo que existe e está em main. Truncar no primeiro espaço
# não devolve "path inválido" (que o git recusa e vira passe), devolve OUTRO
# REPO — e aí o hook decide pela branch errada, nas duas direções.
GEMEO=$(mktemp -d)
IRMAO_MAIN="$GEMEO/projeto";          mkdir -p "$IRMAO_MAIN"
git -C "$IRMAO_MAIN" init -q -b main 2>/dev/null; semeia "$IRMAO_MAIN"
IRMAO_WT="$GEMEO/projeto - cópia/wt"; mkdir -p "$IRMAO_WT"
git -C "$IRMAO_WT" init -q -b feat/z 2>/dev/null

# O til só é testável com repo DENTRO do $HOME: `~/x` só faz sentido relativo a ele.
# `git -C "~/x"` não resolve — bash não expande til dentro de aspas, e o hook usa aspas.
NO_HOME=$(mktemp -d "$HOME/.tmp-hooktest-XXXXXX")
HOME_FEAT="$NO_HOME/wt";   mkdir -p "$HOME_FEAT";   git -C "$HOME_FEAT" init -q -b feat/til 2>/dev/null
HOME_MAIN="$NO_HOME/main"; mkdir -p "$HOME_MAIN";   git -C "$HOME_MAIN" init -q -b main 2>/dev/null; semeia "$HOME_MAIN"
TIL_FEAT="~/${HOME_FEAT#"$HOME"/}"
TIL_MAIN="~/${HOME_MAIN#"$HOME"/}"

trap 'rm -rf "$MAIN" "$VAZIO" "$FEAT" "$(dirname "$COM_ESPACO")" "$GEMEO" "$NO_HOME"' EXIT

decide() { # decide <comando> [cwd]
  # O comando vai ao jq pelo stdin, não por argumento: no Git Bash o MSYS reescreve o
  # argumento que começa com `/` ao chamar o jq nativo, e `/usr/bin/git commit` chegava
  # como `C:/Program Files/Git/usr/bin/git commit` (job windows do #445).
  if [ "$CODEX" = 1 ]; then
    printf '%s' "$1" | jq -Rsc --arg d "${2:-$MAIN}" '{tool_input:{command:["/bin/zsh","-lc",.], workdir:$d}}'
  else
    printf '%s' "$1" | jq -Rsc --arg d "${2:-$MAIN}" '{cwd:$d, tool_input:{command:.}}'
  fi | bash "$HOOK" >/dev/null 2>&1
  [ "$?" = 2 ] && echo bloqueia || echo passa
}
check() { # check <esperado> <descrição> <comando> [cwd]
  local got; got=$(decide "$3" "${4:-}")
  ef_check "$1" "$got" "$2"
}

NL=$'\n'; TAB=$'\t'
echo "== tem que bloquear (é pra isso que ele existe) =="
check bloqueia "commit direto com a sessão em main"        'git commit -q -m x'
check bloqueia "cd pra repo em main"                       "cd $MAIN && git commit -m x"
check bloqueia "cd pra repo em main, com aspas"            "cd \"$MAIN\" && git commit -m x"
check bloqueia "git -C apontando pra main"                 "git -C $MAIN commit -m x"
check bloqueia "git -C com aspas apontando pra main"       "git -C \"$MAIN\" commit -m x"
check bloqueia "commit embutido em bash -c"                "bash -c 'git commit -m x'"
check bloqueia "git -C com aspas E espaço apontando pra main" \
                                                           "git -C \"$IRMAO_MAIN\" commit -m x" "$FEAT"
# 25/09: com o `-C` de OUTRO comando na linha, o path saía do primeiro que casasse por
# tipo de aspa — `-C "$FEAT" status` vencia o `-C $MAIN commit` e o commit passava.
check bloqueia "-C com aspas de outro comando não mascara o -C do commit" \
                                                           "git -C \"$FEAT\" status; git -C $MAIN commit -m x" "$FEAT"
check bloqueia "cd dentro de { …; }"                       "{ cd $MAIN; git commit -m x; }" "$FEAT"
check bloqueia "cd como condição de if"                    "if cd $MAIN; then git commit -m x; fi" "$FEAT"
check bloqueia "cd dentro de for … do"                     "for d in x; do cd $MAIN; git commit -m x; done" "$FEAT"
check bloqueia "commit como condição de if"                'if git commit -m x; then :; fi'
# O alvo é o que vem ATÉ o commit: o que vem depois não muda onde ele caiu.
check bloqueia "cd depois do commit, em outra linha"      "cd $MAIN${NL}git commit -m x${NL}cd $FEAT" "$FEAT"
check bloqueia "cd depois do commit, na mesma linha"      "cd $MAIN && git commit -m x && cd $FEAT" "$FEAT"
check bloqueia "cd - depois do commit"                     "cd $MAIN && git commit -m x && cd -" "$FEAT"
check bloqueia "git -C depois do commit"                   "cd $MAIN && git commit -m x && git -C $FEAT log -1" "$FEAT"
check bloqueia "-C de outro comando antes não é o alvo"    "git -C $FEAT add . && git commit -m x"
check bloqueia "-C citado na mensagem não é o alvo"        "git commit -m \"see git -C $FEAT commit\""
check bloqueia "cd citado na mensagem não é o alvo"        "cd $MAIN; git commit -m \"x; cd $FEAT\"" "$FEAT"
# Cada commit da linha é checado, não só o primeiro.
check bloqueia "segundo commit com -C em main"             "git -C $FEAT commit -m x; git -C $MAIN commit -m y" "$FEAT"
check bloqueia "segundo commit depois de cd pra main"       "cd $FEAT && git commit -m x; cd $MAIN && git commit -m y" "$FEAT"
check bloqueia "-C de um commit anterior não vale pro seguinte" "git -C $FEAT commit -m x; git commit -m y"
check bloqueia "path inexistente não vira passe livre"     "cd /nao/existe/aqui && git commit -m x"
check bloqueia "cd com ~ pra repo em main"                 "cd $TIL_MAIN && git commit -m x" "$FEAT"
# Falha ABERTA que motivou o fix: o path era a string literal `$WT`, o git não resolvia,
# o hook decidia pelo cwd (uma feature branch) e o commit caía em main sem aviso.
check bloqueia "git -C \$VAR do próprio comando apontando pra main" \
                                                           "WT=$MAIN; git -C \$WT commit -m x" "$FEAT"
check bloqueia "cd \$VAR do próprio comando apontando pra main" \
                                                           "WT=$MAIN; cd \$WT && git commit -m x" "$FEAT"
# Heredoc (03/09): o corpo some do match, mas o que vem DEPOIS do terminador é comando.
# Tag não reconhecida engole o resto do comando e o commit em main passa — cada forma
# de fechar (tab do `<<-`, `EOF)"` do `$(cat <<EOF`, tag com hífen) precisa ser vista.
check bloqueia "commit depois de um heredoc fechado"        "cat > s.sh <<'EOF'${NL}echo oi${NL}EOF${NL}git commit -m x"
check bloqueia "<<- fecha com o terminador indentado por tab" \
                                                           "cat > s.sh <<-EOF${NL}${TAB}echo oi${NL}${TAB}EOF${NL}git commit -m x"
check bloqueia "\$(cat <<EOF) fechado por EOF)\" e commit depois" \
                                                           "b=\"\$(cat <<'EOF'${NL}corpo${NL}EOF)\"${NL}git commit -m x"
check bloqueia "&& git commit na linha após o \$(cat <<EOF)" \
                                                           "gh pr create --body \"\$(cat <<'EOF'${NL}corpo${NL}EOF${NL})\" && git commit -m x"
check bloqueia "tag com hífen fecha o heredoc"              "cat > s.sh <<'END-OF-SCRIPT'${NL}echo oi${NL}END-OF-SCRIPT${NL}git commit -m x"
check bloqueia "here-string não é heredoc"                  "grep -q x <<<\"git commit\"${NL}git commit -m x"
# O corpo não pode contaminar o resto: `cd <worktree>` de dentro dele resolvia o
# repo-alvo e deixava o commit REAL em main passar (falha aberta do hook anterior).
check bloqueia "cd pra feature branch DENTRO do heredoc não resolve o alvo" \
                                                           "cat > s.sh <<'EOF'${NL}cd $FEAT && git commit -m x${NL}EOF${NL}git commit -m x"
check bloqueia "HOTFIX_MAIN=1 citado no heredoc não é a escotilha" \
                                                           "cat >> CHANGELOG.md <<'EOF'${NL}prefixe com HOTFIX_MAIN=1${NL}EOF${NL}git commit -m x"

echo
echo "== não pode bloquear =="
check passa "cd pra worktree em feature branch"            "cd $FEAT && git commit -m x"
check passa "cd de volta pra main depois do commit"        "cd $FEAT && git commit -m x && cd $MAIN"
check passa "dois commits em feature"                     "cd $FEAT && git commit -m x && git commit --amend --no-edit"
check passa "commits nos dois worktrees de feature"      "git -C $FEAT commit -m x; git -C $FEAT commit -m y"
check passa "cd COM ASPAS pra feature branch (o falso positivo de 30/08)" \
                                                           "cd \"$FEAT\" && git commit -m x"
check passa "path com espaço só funciona com aspas"        "cd \"$COM_ESPACO\" && git commit -m x"
check passa "worktree cujo prefixo truncado é um repo em main (31/08)" \
                                                           "cd \"$IRMAO_WT\" && git commit -m x" "$IRMAO_MAIN"
check passa "o mesmo com aspas simples"                    "cd '$IRMAO_WT' && git commit -m x" "$IRMAO_MAIN"
check passa "git -C para esse mesmo worktree"              "git -C \"$IRMAO_WT\" commit -m x" "$IRMAO_MAIN"
check passa "git -C pra feature branch"                    "git -C $FEAT commit -m x"
check passa "-C com aspas de outro comando não rouba o -C do commit" \
                                                           "git -C \"$MAIN\" status; git -C $FEAT commit -m x"
# Falsos positivos de 01/09: `~` não expande dentro das aspas do hook, e variável
# atribuída no próprio comando chegava crua — os dois caíam no cwd da sessão (main).
check passa "cd com ~ pra worktree em feature branch"      "cd $TIL_FEAT && git commit -m x"
check passa "git -C com ~ pra feature branch"              "git -C $TIL_FEAT commit -m x"
check passa "git -C \$VAR do próprio comando"              "WT=$FEAT; git -C \$WT commit -m x"
check passa "git -C \${VAR} com chaves"                    "WT=$FEAT; git -C \${WT} commit -m x"
check passa "cd \$VAR do próprio comando"                  "WT=$FEAT; cd \$WT && git commit -m x"
check passa "\$VAR que o comando NÃO define cai no cwd"    "git -C \$NAO_DEFINIDA commit -m x" "$FEAT"
check passa "HOTFIX_MAIN=1 é a escotilha"                  'HOTFIX_MAIN=1 git commit -m x'
check passa "'git commit' dentro de string não é comando"  'grep -n "git commit" plugin/hooks/*.sh'
check passa "echo mencionando git commit"                  'echo "rode git commit depois"'
check passa "comando que não é commit"                     "cd $MAIN && git status"
# O falso positivo de 03/09: subagente ESCREVENDO um script (`cat > x <<'EOF'`) cujo
# corpo tem `git commit` e `bash -c`, numa sessão com cwd em main — bloqueado 3 vezes.
SCRIPT="#!/bin/bash${NL}[ \"\$(git branch --show-current)\" = feat/x ] && git commit -m x${NL}bash -c 'git commit -m y'"
check passa "heredoc <<'EOF' escrevendo script com git commit e bash -c" \
                                                           "cat > s.sh <<'EOF'${NL}${SCRIPT}${NL}EOF"
check passa "o mesmo com <<EOF sem aspas"                  "cat > s.sh <<EOF${NL}${SCRIPT}${NL}EOF"
check passa "o mesmo com <<\"EOF\""                        "cat > s.sh <<\"EOF\"${NL}${SCRIPT}${NL}EOF"
check passa "o mesmo com <<-EOF e corpo indentado por tab" \
                                                           "cat > s.sh <<-EOF${NL}${TAB}git commit -m x${NL}${TAB}bash -c 'git commit -m y'${NL}${TAB}EOF"
check passa "redirect depois da tag (cat <<'EOF' > s.sh)"  "cat <<'EOF' > s.sh${NL}git commit -m x${NL}EOF"
check passa "gh pr create com corpo heredoc que cita git commit" \
                                                           "gh pr create --title t --body \"\$(cat <<'EOF'${NL}git commit -m x rodou${NL}EOF${NL})\""

echo
echo "== alvo que o hook não resolve: bloqueia, mas sem afirmar o que não viu =="
# 17/09: `D=$(mktemp -d); git -C "$D/clone" commit -qm base`, montando fixture de teste,
# foi bloqueado com "git commit cairia na branch 'main' (repo: <cwd da sessão>)".
# Bloquear está certo: o hook não resolve $(…) e falha fechada é o lado seguro — um
# `git -C $VAR commit` com VAR em main não pode passar. Errada era a mensagem, que
# afirmava a branch de um alvo que não olhou e mandava consertar outro repositório.
ERR=$(mktemp -d)/err
ALVO_CRU='D=$(mktemp -d); git -C "$D/clone" commit -qm base'
check bloqueia "path de \$(…) não vira passe livre"         "$ALVO_CRU"
CMD="$ALVO_CRU" node -e 'process.stdout.write(JSON.stringify({cwd:process.env.MAIN,tool_input:{command:process.env.CMD}}))' \
  MAIN="$MAIN" 2>/dev/null | bash "$HOOK" >/dev/null 2>"$ERR-cru" || true
if [ ! -s "$ERR-cru" ]; then
  MAIN="$MAIN" CMD="$ALVO_CRU" node -e 'process.stdout.write(JSON.stringify({cwd:process.env.MAIN,tool_input:{command:process.env.CMD}}))' \
    | bash "$HOOK" >/dev/null 2>"$ERR-cru" || true
fi
if grep -qF 'NÃO resolvi como repo' "$ERR-cru"; then printf '  ok    %s\n' "diz que não resolveu o alvo, em vez de afirmar a branch dele"
else printf '  FALHA %s (veio: %s)\n' "diz que não resolveu o alvo" "$(cat "$ERR-cru")"; falhas=$((falhas+1)); fi
if grep -qF '$D/clone' "$ERR-cru"; then printf '  ok    %s\n' "mostra o path que o comando pedia"
else printf '  FALHA %s\n' "mostra o path que o comando pedia"; falhas=$((falhas+1)); fi
if grep -qF 'HOTFIX_MAIN=1' "$ERR-cru"; then printf '  ok    %s\n' "ensina a escotilha para fixture descartável"
else printf '  FALHA %s\n' "ensina a escotilha para fixture descartável"; falhas=$((falhas+1)); fi
# expand_shell_path "expandia" D=$(mktemp -d) em `$(mktemp/clone` — path que ninguém pediu.
if grep -qF '$(mktemp/clone' "$ERR-cru"; then
  printf '  FALHA %s (veio: %s)\n' "não inventa path a partir de \$(…)" "$(cat "$ERR-cru")"; falhas=$((falhas+1))
else printf '  ok    %s\n' "não inventa path a partir de \$(…)"; fi
# alvo que RESOLVE mantém a mensagem antiga, sem a ressalva
jq -nc --arg c "git -C $MAIN commit -m x" --arg d "$FEAT" '{cwd:$d, tool_input:{command:$c}}' \
  | bash "$HOOK" >/dev/null 2>"$ERR-ok"
if grep -qF 'NÃO resolvi como repo' "$ERR-ok"; then
  printf '  FALHA %s\n' "alvo resolvido não ganha a ressalva"; falhas=$((falhas+1))
elif grep -qF "cairia na branch 'main' (repo: $MAIN)" "$ERR-ok"; then
  printf '  ok    %s\n' "alvo resolvido não ganha a ressalva"
else printf '  FALHA %s (veio: %s)\n' "alvo resolvido afirma a branch do alvo" "$(cat "$ERR-ok")"; falhas=$((falhas+1)); fi
# A escotilha é do usuário. "Se foi proposital" deixava o modelo julgar sozinho e se liberar.
if grep -qF 'só se o usuário pediu isso nesta conversa' "$ERR-ok"; then
  printf '  ok    %s\n' "HOTFIX_MAIN=1 só com pedido do usuário"
else printf '  FALHA %s (veio: %s)\n' "HOTFIX_MAIN=1 só com pedido do usuário" "$(cat "$ERR-ok")"; falhas=$((falhas+1)); fi
if grep -qF 'Se foi proposital' "$ERR-ok"; then
  printf '  FALHA %s\n' "a mensagem não deixa o modelo julgar o próprio commit na main"; falhas=$((falhas+1))
else printf '  ok    %s\n' "a mensagem não deixa o modelo julgar o próprio commit na main"; fi

echo
echo "== falsos positivos da medição de 15/10/2026 (docs/medicao-guards-2026-10-15.md) =="
# 22 dos 30 bloqueios em 30 dias eram commit que não cairia na main. Três famílias.
#
# 1) A branch nasce no mesmo comando. O hook lê a branch ANTES de o comando rodar, então
#    vê main. Só `&&` puro do checkout até o commit garante que o commit roda na branch
#    nova: com pipe (`2>&1 | tail -1 &&`), `;` ou nova linha, um checkout que falha deixa
#    o commit cair na main — esses 7 casos estavam certos e continuam bloqueando.
NOVO_WT="$GEMEO/wt-novo"
check passa    "checkout -b && add && commit"              "git checkout -b feat/n && git add a && git commit -m x"
check passa    "checkout -q -b … && commit"                "git checkout -q -b feat/n && git commit -m x"
check passa    "switch -c && commit"                       "git switch -c feat/n && git commit -m x"
check passa    "-C igual nos dois"                         "git -C $MAIN switch -c feat/n && git -C $MAIN add -- a && git -C $MAIN commit -q -F - <<'EOF'${NL}msg${NL}EOF" "$FEAT"
check passa    "worktree add -b e commit no worktree novo" "git -C $MAIN worktree add -q -b docs/w $NOVO_WT origin/main && git -C $NOVO_WT commit -m x"
check passa    "o mesmo com variáveis literais encadeadas" "R=$MAIN; W=$GEMEO/wt-var && git -C \$R worktree add -q -b docs/w \$W && git -C \$W commit -m x"
check bloqueia "pipe entre o checkout e o commit"          "git checkout -b feat/n 2>&1 | tail -1 && git add a && git commit -m x"
check bloqueia "; entre o checkout e o commit"             "git checkout -b feat/n; git commit -m x"
check bloqueia "nova linha entre o checkout e o commit"    "git checkout -b feat/n${NL}git commit -m x"
check bloqueia "|| entre o checkout e o commit"            "git checkout -b feat/n || git commit -m x"
check bloqueia "volta pra main antes do commit"            "git checkout -b feat/n && git checkout main && git commit -m x"
check bloqueia "cd pra outro repo antes do commit"         "git checkout -b feat/n && cd $MAIN && git commit -m x" "$FEAT"
check bloqueia "branch criada em outro repo"               "git -C $FEAT checkout -b feat/n && git -C $MAIN commit -m x"
check bloqueia "worktree add para um path, commit em outro" "git -C $MAIN worktree add -q -b docs/w $NOVO_WT && git -C $MAIN commit -m x"
check bloqueia "checkout sem -b não cria branch"           "git checkout main && git commit -m x" "$FEAT"
# Worktree criado no comando, commit com `git -C <path>`: seguro com QUALQUER separador. Se
# o `worktree add` falhar, o path não existe e o `git -C` falha sem commitar em lugar nenhum.
# Com `cd <path>` não: o cd falha e o commit roda no cwd.
check passa    "worktree novo, commit com -C em outra linha" "git -C $MAIN worktree add -q -b docs/w $NOVO_WT origin/main${NL}git -C $NOVO_WT add a${NL}git -C $NOVO_WT commit -m x"
check bloqueia "worktree novo, cd e commit em outra linha" "git -C $MAIN worktree add -q -b docs/w $NOVO_WT${NL}cd $NOVO_WT${NL}git commit -m x"
check bloqueia "worktree add para path que já existe não libera" "git -C $MAIN worktree add -q -b docs/w $MAIN${NL}git -C $MAIN commit -m x"
#
# 2) Variável que se reatribui a partir dela mesma (`KW=…; KW="$KW" python3 …`): o hook
#    pegava a última atribuição, `$KW`, e não resolvia nunca.
check passa    "variável reatribuída a partir dela mesma" "KW=$FEAT; KW=\"\$KW\" true; git -C \$KW commit -m x"
#
# 3) Fixture na raiz de scratch do Claude (`/tmp/claude-<uid>/`, `/private/tmp/claude-<uid>/`):
#    é onde o modelo monta repo descartável, e o repo muitas vezes nasce no próprio comando.
#    Só essa raiz: o `mktemp -d` comum (que no CI Linux cai em /tmp) segue falha fechada,
#    como manda o caso de 17/09 acima.
check passa    "scratchpad do Claude em /private/tmp"     "S=/private/tmp/claude-501/s/scratchpad/edge; git -C \$S/r commit -m x"
check passa    "scratch do Claude em /tmp"                "git -C /tmp/claude-1000/sessao/fixture commit -m x"
check bloqueia "/tmp comum não é descartável por nome"    "git -C /tmp/outra/coisa commit -m x"
check bloqueia "claude- sem uid não é a raiz de scratch"  "git -C /tmp/claude-x/coisa commit -m x"

# 4) Primeiro commit de um repo recém-criado (09/11/2026). Na medição de 15/10 o único
#    bloqueio "útil" em 30 dias foi este, e não era útil: sem commit nenhum não existe de onde
#    abrir feature branch, e quem acabou de rodar `git init` ficava travado no primeiro commit.
#    Com um commit na main, o bloqueio volta.
check passa    "primeiro commit de repo recém-criado (cwd)"     'git commit -q -m "primeiro commit"' "$VAZIO"
check passa    "primeiro commit de repo recém-criado (git -C)"  "git -C $VAZIO commit -m x" "$FEAT"
check passa    "git init e primeiro commit no mesmo comando"    "cd $VAZIO && git add -A && git commit -m x" "$FEAT"
check bloqueia "repo em main com commit segue bloqueado"        "git -C $MAIN commit -m x" "$VAZIO"

# 5) Formas que escapavam (auditoria de 13/12/2026, SEC-block-main-commit:formas-que-escapam).
#    O ALVO só aceitava `-C <path>` entre `git` e `commit`, e a posição de comando exigia `git`
#    logo depois de início, `;`, `&&`, `||`, `(` ou `{`. Com a sessão em main, 8 formas do
#    mesmo commit saíam caladas.
echo "== formas do mesmo commit que escapavam =="
ESP_MAIN="$GEMEO/main com espaço"; mkdir -p "$ESP_MAIN"; git -C "$ESP_MAIN" init -q -b main 2>/dev/null; semeia "$ESP_MAIN"
ESP_ESC="${ESP_MAIN// /\\ }"
for forma in \
  'git -c user.name=x -c user.email=y commit -m x' \
  'git -c "user.name=Nome Sobrenome" commit -m x' \
  'HUSKY=0 git commit -m x' \
  'env X=1 git commit -m x' \
  'command git commit -m x' \
  '/usr/bin/git commit -m x' \
  'git --no-pager commit -m x' \
  'printf m | git commit -F -'; do
  check bloqueia "na main: $forma" "$forma"
  check passa    "em feature: $forma" "$forma" "$FEAT"
done
check bloqueia "-C e depois -c, apontando pra main"        "git -C $MAIN -c k=v commit -m x" "$FEAT"
check bloqueia "-c e depois -C (o -C em qualquer posição)" "git -c k=v -C $MAIN commit -m x" "$FEAT"
check passa    "-c e depois -C apontando pra feature"      "git -c k=v -C $FEAT commit -m x" "$MAIN"
check passa    "texto citando git -c … commit não é comando" "echo 'git -c x commit'"
check bloqueia "espaço escapado no -C, repo em main"       "git -C $ESP_ESC commit -m x" "$FEAT"
check bloqueia "espaço escapado no cd, repo em main"       "cd $ESP_ESC && git commit -m x" "$FEAT"
# Não regressão: caminho do Windows (barra invertida sem espaço) segue como estava.
check passa    "caminho Windows entre aspas, cwd em feature" 'git -C "C:\Users\x\repo" commit -m x' "$FEAT"
check passa    "caminho Windows sem aspas, cwd em feature"   'git -C C:\Users\x\repo commit -m x' "$FEAT"
check bloqueia "caminho Windows sem aspas, cwd em main"      'git -C C:\Users\x\repo commit -m x'

echo "== plumbing que move a main por fora do commit =="
# 18/11/2026: bloqueado no commit, o modelo montou o commit com commit-tree e moveu a main
# com update-ref 6 s depois. `git branch -f main <x>` fazia o mesmo num repo local.
check bloqueia "update-ref na main"                        'git update-ref refs/heads/main abc123'
check bloqueia "commit-tree + update-ref na main"          'T=$(git commit-tree HEAD^{tree} -p HEAD -m x) && git update-ref refs/heads/main "$T"' "$FEAT"
check bloqueia "branch -f main"                            'git branch -f main feat/x' "$FEAT"
check bloqueia "branch --force master"                     'git -C . branch --force master feat/x' "$FEAT"
check passa    "update-ref de outra branch"                'git update-ref refs/heads/feat/x abc123'
check passa    "branch -f de outra branch"                 'git branch -f feat/y main'
check passa    "HOTFIX_MAIN=1 libera o plumbing"           'HOTFIX_MAIN=1 git update-ref refs/heads/main abc123'

echo "== cd em subshell e caminho relativo =="
mkdir -p "$MAIN/app" "$FEAT/app"
# Subshell fechado antes do commit não muda onde ele cai (R13 da auditoria).
check bloqueia "(cd <feature> && ls) && git commit, cwd em main" "(cd $FEAT && ls) && git commit -m x"
check passa    "(cd app && ls) && git commit, cwd em feature"    "(cd app && ls) && git commit -m x" "$FEAT"
# Caminho relativo resolve pelo cwd do payload, não pelo do processo do hook.
decide_em() { (cd "$1" && shift && decide "$@"); }
got=$(decide_em "$MAIN" "cd app && git commit -m x" "$FEAT"); ef_check passa "$got" "cd relativo resolve pelo cwd da sessão (feature), não pelo do hook (main)"
got=$(decide_em "$FEAT" "cd app && git commit -m x" "$MAIN"); ef_check bloqueia "$got" "cd relativo com a sessão em main bloqueia mesmo com o hook em feature"
# `git switch -c` sem -C depois de `cd` vale para o repo do cd (falso bloqueio de 13/11).
check passa    "cd <main> && git switch -c nova && git commit" "cd $MAIN && git switch -c feat/n && git commit -m x" "$FEAT"

echo "== a mensagem de bloqueio pede para não contornar =="
msg=$(jq -nc --arg c 'git commit -m x' --arg d "$MAIN" '{cwd:$d, tool_input:{command:$c}}' | bash "$HOOK" 2>&1 >/dev/null)
case "$msg" in *"Não refaça o mesmo efeito por outra via"*) ef_check sim sim "a mensagem diz para não refazer por outra via" ;; *) ef_check sim nao "a mensagem diz para não refazer por outra via" ;; esac
msg=$(jq -nc --arg c 'git update-ref refs/heads/main abc' --arg d "$FEAT" '{cwd:$d, tool_input:{command:$c}}' | bash "$HOOK" 2>&1 >/dev/null)
case "$msg" in *"Não refaça o mesmo efeito por outra via"*) ef_check sim sim "a mensagem do plumbing também" ;; *) ef_check sim nao "a mensagem do plumbing também" ;; esac

# Invariante 4 do núcleo único (#241): o payload é lido com um node só. Até a 0.71 o hook
# abria o node duas vezes, uma para o comando e outra para o cwd, e cada startup custa ~30 ms
# em todo Bash com `commit`. Um node de mentira na frente do PATH conta as chamadas.
NODE_REAL="$(command -v node)"
CONTA="$(mktemp -d)"; trap 'rm -rf "$MAIN" "$VAZIO" "$FEAT" "$(dirname "$COM_ESPACO")" "$GEMEO" "$NO_HOME" "$CONTA"' EXIT
printf '#!/bin/sh\necho x >> "%s/chamadas"\nexec "%s" "$@"\n' "$CONTA" "$NODE_REAL" > "$CONTA/node"; chmod +x "$CONTA/node"
for caso in "bloqueia|$MAIN" "passa|$FEAT"; do
  : > "$CONTA/chamadas"
  got=$(PATH="$CONTA:$PATH" decide "git commit -m x" "${caso#*|}")
  ef_check "${caso%%|*} 1" "$got $(wc -l < "$CONTA/chamadas" | tr -d ' ')" "um node só por payload (${caso%%|*})"
done

echo
ef_resumo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
