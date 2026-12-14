#!/usr/bin/env bash
# Prova de regressão do plugin/scripts/memoria-link.sh.
#
# O caminho do projeto vinha só do `cwd` gravado no transcript — e o Claude Code poda os
# `.jsonl` antigos. Projeto sem transcript perdia o caminho e o loop dava `continue` SEM
# UMA LINHA de aviso: no kit do time, 131 fatos em 3 projetos ficaram presos na máquina
# enquanto a varredura dizia que estava tudo em dia. Agora o slug é resolvido contra os
# diretórios reais (resposta única, senão é ambiguidade) e memória sem destino é
# reportada, não esquecida.
#
# Cobre também: contagem que exclui README/MEMORY.md (andaime, não fato), README do
# formato escrito só quando alguém pediu (`--adotar`/`--repo`) e nunca na varredura
# automática, e link quebrado tratado como problema — não como "sem memória local".
#
# Uso: bash tests/test-memoria-link.sh [caminho-do-script]
set -uo pipefail
SCRIPT="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/scripts/memoria-link.sh}"
[ -f "$SCRIPT" ] || { echo "script não encontrado: $SCRIPT"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/memlink.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou"; exit 2; }
trap 'rm -rf "$TMP"' EXIT
# /var → /private/var no macOS: o script compara caminhos reais (git rev-parse), então o
# fixture nasce já resolvido, senão o slug do repo não bate com o do diretório de memória.
TMP="$(cd "$TMP" && pwd -P)"
export HOME="$TMP/home"          # o script deriva tudo do HOME
PROJ="$HOME/.claude/projects"
mkdir -p "$PROJ" "$HOME/WORKSPACES"

check() { # <esperado-regex> <descrição> <saída>
  if printf '%s' "$3" | grep >/dev/null -E -- "$1"; then printf '  ok    %s\n' "$2"
  else printf '  FALHA %s (não casou: %s)\n' "$2" "$1"; falhas=$((falhas+1)); fi
}
existe() { # <existe|nao> <caminho> <descrição>
  local ok=1
  case "$1" in existe) [ -e "$2" ] || ok=0 ;; nao) [ ! -e "$2" ] || ok=0 ;; esac
  if [ "$ok" = 1 ]; then printf '  ok    %s\n' "$3"
  else printf '  FALHA %s\n' "$3"; falhas=$((falhas+1)); fi
}
slug() { printf '%s' "$1" | LC_ALL=C tr -c 'a-zA-Z0-9' '-' | sed 's/-$//'; }
fato() { printf -- '---\nname: %s\ndescription: x\nmetadata:\n  type: project\n---\n\nfato\n' "$2" > "$1/$2.md"; }
run() { bash "$SCRIPT" "$@" 2>&1; }

# A: sem transcript, slug resolve para um diretório único → tem que aparecer
A="$HOME/WORKSPACES/proj-a"; mkdir -p "$A"; git -C "$A" init -q
mkdir -p "$PROJ/$(slug "$A")/memory"
fato "$PROJ/$(slug "$A")/memory" um; fato "$PROJ/$(slug "$A")/memory" dois
echo idx > "$PROJ/$(slug "$A")/memory/MEMORY.md"; echo r > "$PROJ/$(slug "$A")/memory/README.md"
# B: sem transcript e slug que não corresponde a diretório nenhum → aviso, não silêncio
mkdir -p "$PROJ/-nada-a-ver-xyz/memory"; fato "$PROJ/-nada-a-ver-xyz/memory" preso
# C: já tem .context/memoria (sem README) e memória local para migrar
C="$HOME/WORKSPACES/proj-c"; mkdir -p "$C/.context/memoria"; git -C "$C" init -q
mkdir -p "$PROJ/$(slug "$C")/memory"; fato "$PROJ/$(slug "$C")/memory" c1
# D: com transcript, .context/memoria sem README → varredura liga mas NÃO escreve README
D="$HOME/WORKSPACES/proj-d"; mkdir -p "$D/.context/memoria"; git -C "$D" init -q
mkdir -p "$PROJ/$(slug "$D")"; printf '{"cwd":"%s"}\n' "$D" > "$PROJ/$(slug "$D")/s.jsonl"
# E: 'memory' é symlink para pasta que não existe (worktree/projeto apagado)
E="$HOME/WORKSPACES/proj-e"; mkdir -p "$E"; git -C "$E" init -q
mkdir -p "$PROJ/$(slug "$E")"; ln -s "$TMP/nao-existe/memoria" "$PROJ/$(slug "$E")/memory"
# G: clone com worktree vivo, os dois com .context/memoria e nenhum README
G="$HOME/WORKSPACES/proj-g"; mkdir -p "$G/.context/memoria"; git -C "$G" init -q
GW="$G/.claude/worktrees/feat-x"; mkdir -p "$GW/.context/memoria"

echo "== varredura --adotar --dry-run: ninguém some calado =="
OUT="$(run --adotar --dry-run)"
check 'adotaria .*proj-a \(2 fato\(s\)\)'                 "proj-a sem transcript é achado pelo slug; README/MEMORY não contam" "$OUT"
check '-nada-a-ver-xyz: 1 fato\(s\) presos na máquina' "memória cujo slug não resolve é reportada"                          "$OUT"
check 'memoria-link.sh --repo <caminho-do-repo>'          "…com o comando para ligar à mão"                                    "$OUT"
check 'ligaria .*proj-d'                                  "projeto com transcript segue sendo ligado"                          "$OUT"
check "proj-e: 'memory' aponta para .* link quebrado"     "link quebrado é problema, não 'sem memória local'"                  "$OUT"

echo "== --repo escreve o README do formato onde falta =="
OUT="$(run --repo "$C")"
check 'README.md do formato criado'                       "avisa que escreveu o README"                                        "$OUT"
existe existe "$C/.context/memoria/README.md"             "README.md existe em proj-c"
grep -q '^# Memória do projeto' "$C/.context/memoria/README.md" && printf '  ok    README tem o formato do fato\n' || { printf '  FALHA README sem o cabeçalho esperado\n'; falhas=$((falhas+1)); }
check 'commite: git add .context/memoria'                 "diz como publicar (sem script que o kit não tem)"                   "$OUT"
existe existe "$C/.context/memoria/c1.md"                 "fato da máquina migrou para o repositório"
# Com o publicar-memoria.sh instalado (o kit do time), a dica aponta ele: o que está instalado
# decide o texto, não quem é a pessoa (F5 do núcleo único, #241).
CT="$HOME/WORKSPACES/proj-ct"; mkdir -p "$CT/.context/memoria"; git -C "$CT" init -q
mkdir -p "$PROJ/$(slug "$CT")/memory"; fato "$PROJ/$(slug "$CT")/memory" ct1
mkdir -p "$HOME/.claude/scripts"; printf '#!/bin/sh\n' > "$HOME/.claude/scripts/publicar-memoria.sh"
OUT="$(run --repo "$CT")"
check 'publique com: .*publicar-memoria\.sh --repo'        "com o publicar-memoria.sh instalado, a dica é ele"                  "$OUT"
rm -f "$HOME/.claude/scripts/publicar-memoria.sh"

echo "== --repo liga só o clone: a memória é por repositório, e o README é do clone =="
OUT="$(run --repo "$G")"
existe existe "$G/.context/memoria/README.md"             "clone proj-g ganhou o README"
existe nao "$GW/.context/memoria/README.md"               "worktree NÃO ganhou README (nasceria untracked numa branch de feature)"
[ -e "$PROJ/$(slug "$GW")/memory" ] && { printf '  FALHA worktree de proj-g ganhou link próprio (nunca é lido; a memória é por repositório)\n'; falhas=$((falhas+1)); } || printf '  ok    worktree sem link próprio\n'

echo "== varredura automática: liga, conta, mas não escreve README em repo alheio =="
OUT="$(run)"
existe nao "$D/.context/memoria/README.md"                "proj-d NÃO ganhou README na varredura"
check '1 projeto\(s\) com memória e sem README'           "…mas a varredura conta e aponta o --adotar"                         "$OUT"
check 'link quebrado removido'                            "link quebrado de proj-e foi limpo"                                  "$OUT"
[ -L "$PROJ/$(slug "$D")/memory" ] && printf '  ok    proj-d ligado (symlink)\n' || { printf '  FALHA proj-d não foi ligado\n'; falhas=$((falhas+1)); }

echo "== gate de credencial: token genérico e --checar antes do commit =="
# Valores sintéticos montados em tempo de execução: nenhum literal com cara de token fica no
# arquivo (scanner de segredo do GitHub e test-sem-dado-de-cliente).
rep() { printf "%.0s$1" $(seq 1 "$2"); }
HEX40="$(rep 'a1' 20)"
GHP="ghp_$(rep 'Zx9' 12)"
S="$HOME/WORKSPACES/proj-s"; mkdir -p "$S"; git -C "$S" init -q
mkdir -p "$PROJ/$(slug "$S")/memory"
printf -- '---\nname: api\n---\n\nAPI token: `%s`\n' "$HEX40" > "$PROJ/$(slug "$S")/memory/api.md"
OUT="$(run --adotar --repo "$S")"
check 'proj-s NÃO adotado — tem credencial'                "token genérico (palavra de credencial + 40 hex) barra a adoção"     "$OUT"
existe nao "$S/.context/memoria"                          "proj-s não ganhou .context/memoria"
V="$HOME/WORKSPACES/proj-v"; mkdir -p "$V"; git -C "$V" init -q
mkdir -p "$PROJ/$(slug "$V")/memory"
printf -- '---\nname: onde\n---\n\nO `PIPEDRIVE_API_TOKEN_DE_PRODUCAO_DO_CLIENTE` fica no .env.local; segredo em /Users/x/WORKSPACES/projeto-com-nome-bem-comprido-aqui/.env.local\nO `TOKEN` e `VERCEL_PROJECT_ID=prj_%s` ficam no .env\n' "$(rep 'Ab3d' 7)" > "$PROJ/$(slug "$V")/memory/onde.md"
OUT="$(run --adotar --repo "$V")"
existe existe "$V/.context/memoria/onde.md"                "nome de variável e caminho não são credencial: proj-v adotado"
# --checar varre a pasta versionada e sai != 0 quando acha algo
printf -- 'token do GitHub: %s\n' "$GHP" > "$V/.context/memoria/gh.md"
OUT="$(run --checar --repo "$V")"; rc=$?
[ "$rc" -eq 1 ] && printf '  ok    --checar sai 1 com ghp_ na memória\n' || { printf '  FALHA --checar saiu %s com ghp_ na memória (esperado 1)\n' "$rc"; falhas=$((falhas+1)); }
check 'gh\.md'                                             "--checar aponta o arquivo"                                          "$OUT"
rm -f "$V/.context/memoria/gh.md"
OUT="$(run --checar --repo "$V")"; rc=$?
[ "$rc" -eq 0 ] && printf '  ok    --checar sai 0 sem credencial\n' || { printf '  FALHA --checar saiu %s sem credencial: %s\n' "$rc" "$OUT"; falhas=$((falhas+1)); }
for t in "github_pat_$(rep 'Ab1' 10)" "sk_live_$(rep 'q7' 12)" "sbp_$(rep 'f0' 12)" "sb_secret_$(rep 'k3' 12)"; do
  printf 'x: %s\n' "$t" > "$V/.context/memoria/t.md"
  run --checar --repo "$V" >/dev/null; rc=$?
  [ "$rc" -eq 1 ] && printf '  ok    --checar pega %s…\n' "${t%%_*}" || { printf '  FALHA --checar não pegou %s…\n' "${t:0:10}"; falhas=$((falhas+1)); }
done
rm -f "$V/.context/memoria/t.md"

echo "== repo público: não adota nem publica sem --repo-publico-ok =="
# gh falso no PATH: responde a visibilidade de VIS_FALSA, ou falha sem rede com VIS_FALSA=erro.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'GH'
#!/bin/sh
[ "${VIS_FALSA:-}" = erro ] && { echo "error connecting to api.github.com" >&2; exit 1; }
echo "${VIS_FALSA:-PRIVATE}"
GH
chmod +x "$TMP/bin/gh"
PATH_ANTES="$PATH"; export PATH="$TMP/bin:$PATH"
P="$HOME/WORKSPACES/proj-p"; mkdir -p "$P"; git -C "$P" init -q
git -C "$P" remote add origin https://github.com/exemplo/proj-p.git
mkdir -p "$PROJ/$(slug "$P")/memory"; fato "$PROJ/$(slug "$P")/memory" p1
OUT="$(VIS_FALSA=PUBLIC run --adotar --repo "$P")"
check 'proj-p NÃO adotado — o repositório é público'       "repo PUBLIC não adota"                                              "$OUT"
check 'repo-publico-ok'                                    "…e diz como forçar"                                                 "$OUT"
existe nao "$P/.context/memoria"                          "proj-p continua sem .context/memoria"
OUT="$(VIS_FALSA=PUBLIC run --adotar --repo "$P" --repo-publico-ok)"
existe existe "$P/.context/memoria/p1.md"                  "--repo-publico-ok adota mesmo público"
OUT="$(VIS_FALSA=PUBLIC run --checar --repo "$P")"; rc=$?
[ "$rc" -eq 3 ] && printf '  ok    --checar sai 3 em repo PUBLIC\n' || { printf '  FALHA --checar saiu %s em repo PUBLIC (esperado 3)\n' "$rc"; falhas=$((falhas+1)); }
VIS_FALSA=PUBLIC run --checar --repo "$P" --repo-publico-ok >/dev/null; rc=$?
[ "$rc" -eq 0 ] && printf '  ok    --checar --repo-publico-ok passa\n' || { printf '  FALHA --checar --repo-publico-ok saiu %s\n' "$rc"; falhas=$((falhas+1)); }
VIS_FALSA=PRIVATE run --checar --repo "$P" >/dev/null; rc=$?
[ "$rc" -eq 0 ] && printf '  ok    --checar em repo PRIVATE passa\n' || { printf '  FALHA --checar em PRIVATE saiu %s\n' "$rc"; falhas=$((falhas+1)); }
OUT="$(VIS_FALSA=erro run --checar --repo "$P")"; rc=$?
check 'não consegui conferir a visibilidade'               "sem rede: avisa (falha nunca vira 'privado')"                       "$OUT"
[ "$rc" -eq 0 ] && printf '  ok    …e segue\n' || { printf '  FALHA sem rede o --checar saiu %s\n' "$rc"; falhas=$((falhas+1)); }
# ligar copiando fato da máquina para repo público: não liga
Q="$HOME/WORKSPACES/proj-q"; mkdir -p "$Q/.context/memoria"; git -C "$Q" init -q
git -C "$Q" remote add origin git@github.com:exemplo/proj-q.git
mkdir -p "$PROJ/$(slug "$Q")/memory"; fato "$PROJ/$(slug "$Q")/memory" q1
OUT="$(VIS_FALSA=PUBLIC run --repo "$Q")"
check 'proj-q NÃO ligado — o repositório é público'        "ligar que traria fato da máquina para repo PUBLIC recusa"           "$OUT"
existe nao "$Q/.context/memoria/q1.md"                    "fato da máquina não foi copiado para o repo público"
export PATH="$PATH_ANTES"

echo
if [ "$falhas" -eq 0 ]; then echo "TODOS OS CHECKS PASSARAM"; else echo "$falhas FALHA(S)"; fi
exit "$falhas"
