#!/usr/bin/env bash
# O scripts/release-trem.sh junta os PRs, sobe a versão nos cinco lugares e não faz push?
#
# Sem rede: o origin é um repo bare de mentira, com refs/pull/<n>/head como no GitHub, e o gh
# é um stub que devolve o corpo de cada PR de um JSON. Os gates de versão que o script roda
# são os de verdade (tests/test-versao-changelog.sh e tests/test-changelog-bloco.sh), copiados
# para o repo de mentira.
#
# Casos: três PRs (seções ### repetidas entre eles, um só com bullets, um que marca setup e
# um gh que falha na 1ª chamada), conflito no segundo PR, PR sem "## Para o CHANGELOG",
# PR fechado e versão que não sobe.
#
# Uso: bash tests/test-release-trem.sh
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
S="$RAIZ/scripts/release-trem.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/release-trem-teste.XXXXXX")"; trap 'rm -rf "$T"' EXIT
falhas=0
check() { if [ "$2" = ok ]; then printf '  ok    %s\n' "$1"; else printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); fi; }
[ -f "$S" ] || { echo "  FALHA $S não existe"; exit 1; }

export GIT_AUTHOR_NAME=teste GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=teste GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$T/gitconfig" init.defaultBranch main
export RELEASE_TREM_SLEEP=0 RELEASE_TREM_DATA=2026-10-24

# gh de mentira: `gh pr view <n> --json ...` imprime $FIX/pr-<n>.json (com `--jq .state`, só
# o estado). Com $FIX/falha-<n>, a primeira chamada sai 1 (prova o retry) e apaga o marcador.
# `gh pr close <n> ...` marca o PR como CLOSED; com $FIX/nao-fecha-<n>, sai 1 sempre.
FIX="$T/fix"; mkdir -p "$T/bin" "$FIX"; export FIX
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$FIX/gh.log"
case "$1 $2" in
  "pr view")
    [ -f "$FIX/falha-$3" ] && { rm -f "$FIX/falha-$3"; echo "HTTP 502" >&2; exit 1; }
    case " $* " in
      *" --jq "*) python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["state"])' "$FIX/pr-$3.json" ;;
      *) cat "$FIX/pr-$3.json" ;;
    esac ;;
  "pr close")
    [ -f "$FIX/nao-fecha-$3" ] && { echo "HTTP 403" >&2; exit 1; }
    python3 -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["state"]="CLOSED";json.dump(d,open(p,"w"))' "$FIX/pr-$3.json" ;;
  *) echo "stub: só pr view e pr close" >&2; exit 9 ;;
esac
GH
chmod +x "$T/bin/gh"; export PATH="$T/bin:$PATH"

# pr <n> <estado> <título> <corpo>: grava o JSON que o gh devolve.
pr() { python3 -c 'import json,sys;json.dump({"number":int(sys.argv[1]),"state":sys.argv[2],"title":sys.argv[3],"body":sys.argv[4]},open(sys.argv[5],"w"))' "$1" "$2" "$3" "$4" "$FIX/pr-$1.json"; }

# Repo de mentira na 0.2.0, com os cinco lugares da versão e os gates de verdade.
novo_repo() { # novo_repo <pasta>  → <pasta>/origin.git (bare) e <pasta>/clone
  b="$1"; mkdir -p "$b/semente"; git init -q "$b/semente"; s="$b/semente"
  mkdir -p "$s/plugin/.claude-plugin" "$s/plugin/scripts" "$s/tests" "$s/.github/scripts"
  printf '{\n  "name": "kit-vamoo",\n  "version": "0.2.0"\n}\n' > "$s/plugin/.claude-plugin/plugin.json"
  printf '#!/usr/bin/env bash\nKIT_VERSION="0.2.0"\n' > "$s/install.sh"
  printf '#!/usr/bin/env bash\nKIT_VERSION="0.2.0"\n' > "$s/plugin/scripts/kit-setup.sh"
  printf '# Changelog\n\nAbertura.\n\n## [0.2.0] — 2026-10-01\n\n### Mudado\n\n- antes\n\n## [0.1.0]\n\n### Adicionado\n\n- início\n' > "$s/CHANGELOG.md"
  printf '# comentário\n# formato <versão>|<resumo>[|setup]\n0.2.0|antes\n0.1.0|início\n' > "$s/plugin/novidades.txt"
  printf 'a\nb\nc\n' > "$s/x.txt"
  cp "$RAIZ/tests/test-versao-changelog.sh" "$RAIZ/tests/test-changelog-bloco.sh" "$s/tests/"
  cp "$RAIZ/.github/scripts/changelog-bloco.sh" "$s/.github/scripts/"
  git -C "$s" add -A; git -C "$s" commit -q -m base
  git clone -q --bare "$s" "$b/origin.git"
  git clone -q "$b/origin.git" "$b/clone"
}
# ramo_pr <pasta> <n> <arquivo> <conteúdo>: commit a partir da main publicado em refs/pull/<n>/head.
ramo_pr() {
  c="$1/clone"; git -C "$c" checkout -q -b "f$2" origin/main
  printf '%s\n' "$4" > "$c/$3"; git -C "$c" add "$3"; git -C "$c" commit -q -m "feat $2"
  git -C "$c" push -q origin "HEAD:refs/pull/$2/head"; git -C "$c" checkout -q main
}

echo "== três PRs no trem =="
R="$T/a"; novo_repo "$R"
ramo_pr "$R" 11 onze.txt onze; ramo_pr "$R" 12 doze.txt doze; ramo_pr "$R" 13 treze.txt treze
pr 11 OPEN "feat: onze" "$(printf 'Resumo.\n\n## Para o CHANGELOG\n### Adicionado\n- **onze**: novo.\n\n### Corrigido\n- onze conserta.\n\n## Divergências do replay\nbloqueia → passa  cd x\n\n## Para o novidades\nAgora tem o onze.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n')"
pr 12 OPEN "feat: doze" "$(printf '## Para o CHANGELOG\n- doze muda | com barra.\n\n## Para o novidades\no doze | mudou\nsetup\n')"
pr 13 OPEN "feat: treze" "$(printf '## Para o CHANGELOG\n### Adicionado\n- treze também.\n\n## Teste\nnão é changelog\n')"
: > "$FIX/falha-11"
main_antes="$(git -C "$R/origin.git" rev-parse main)"
out="$(cd "$R/clone" && bash "$S" 0.3.0 11 12 13 2>&1)"; rc=$?
W="$R/clone/.claude/worktrees/release-0.3.0"
check "sai 0 (rc=$rc)" "$([ "$rc" = 0 ] && echo ok || { printf '%s\n' "$out" | tail -15 >&2; echo fail; })"
check "o gh falhou na 1ª chamada do #11 e o retry seguiu" "$([ "$(grep -c 'pr view 11' "$FIX/gh.log")" = 2 ] && echo ok || echo fail)"
check "o branch release/0.3.0 nasce de origin/main" "$(git -C "$R/clone" merge-base --is-ancestor "$main_antes" release/0.3.0 2>/dev/null && echo ok || echo fail)"
check "os três PRs entraram por merge" "$(for n in 11 12 13; do git -C "$R/clone" merge-base --is-ancestor "$(git -C "$R/origin.git" rev-parse "refs/pull/$n/head")" release/0.3.0 || exit 1; done && echo ok || echo fail)"
check "a versão é 0.3.0 nos cinco lugares (test-versao-changelog real)" "$(bash "$W/tests/test-versao-changelog.sh" "$W" >/dev/null 2>&1 && grep -q '"version": "0.3.0"' "$W/plugin/.claude-plugin/plugin.json" && echo ok || echo fail)"
bloco="$(bash "$W/.github/scripts/changelog-bloco.sh" 0.3.0 "$W/CHANGELOG.md")"
# `grep -q`/`head` leem de here-string, não de pipe: saindo no primeiro match, o printf toma
# SIGPIPE e, com `pipefail`, o ok vira fail às vezes (o kit do time viu isso no Linux).
check "o bloco da 0.3.0 começa em '### '" "$(grep -q '^### ' <<< "$(head -1 <<< "$bloco")" && echo ok || echo fail)"
check "um '### Adicionado' só, com o onze e o treze" "$([ "$(grep -c '^### Adicionado' <<< "$bloco")" = 1 ] && grep -q 'onze\*\*: novo' <<< "$bloco" && grep -q 'treze também' <<< "$bloco" && echo ok || echo fail)"
check "PR só com bullets cai em '### Mudado'" "$(grep -q 'doze muda' <<< "$(awk '/^### Mudado/{m=1;next} /^### /{m=0} m' <<< "$bloco")" && echo ok || echo fail)"
check "'### Corrigido' veio do #11" "$(grep -q 'onze conserta' <<< "$(awk '/^### Corrigido/{m=1;next} /^### /{m=0} m' <<< "$bloco")" && echo ok || echo fail)"
check "nada de fora da seção (rodapé, '## Teste', novidades) entra no CHANGELOG" "$(grep -q 'Generated\|não é changelog\|Agora tem' <<< "$bloco" && echo fail || echo ok)"
check "o cabeçalho tem a data e fica acima da 0.2.0" "$(grep '^## \[' "$W/CHANGELOG.md" | head -2 | tr '\n' ' ' | grep -q '^## \[0.3.0\] — 2026-10-24 ## \[0.2.0\]' && echo ok || echo fail)"
topo="$(grep -v '^#' "$W/plugin/novidades.txt" | head -1)"
check "novidades: 0.3.0 no topo, PRs juntos, '|' do texto trocado e setup no 3º campo" "$([ "$topo" = '0.3.0|Agora tem o onze; o doze / mudou|setup' ] && echo ok || { echo "        veio: $topo" >&2; echo fail; })"
check "nada foi enviado ao origin (main igual e sem branch release)" "$([ "$(git -C "$R/origin.git" rev-parse main)" = "$main_antes" ] && ! git -C "$R/origin.git" show-ref -q --verify refs/heads/release/0.3.0 && echo ok || echo fail)"
check "o worktree ficou limpo, com o bump commitado" "$([ -z "$(git -C "$W" status --porcelain)" ] && git -C "$W" log -1 --format=%s | grep -q '^chore(release): 0.3.0 (#11 #12 #13)' && echo ok || echo fail)"
corpo="$(git -C "$W" rev-parse --git-dir)/release-trem-0.3.0.md"
check "o corpo leva as divergências do replay do PR que as declarou (sem elas o validate do release reprova)" \
  "$([ "$(grep -c '^## Divergências do replay$' "$corpo")" = 1 ] && grep -A3 '^## Divergências do replay$' "$corpo" | grep -q '#11' && grep -q '^bloqueia → passa  cd x$' "$corpo" && echo ok || echo fail)"
check "o corpo do PR lista os PRs e o --fechar de reserva" "$(grep -q '^- #12 (feat: doze)' "$corpo" && grep -q 'release-trem.sh --fechar' "$corpo" && echo ok || echo fail)"
check "a saída diz que nada foi enviado e mostra o push" "$(grep -q 'Nada foi enviado' <<< "$out" && grep -q 'push -u origin release/0.3.0' <<< "$out" && echo ok || echo fail)"

echo "== poda do novidades: o trem deixa só as 12 versões mais novas =="
R="$T/p"; novo_repo "$R"
{ printf '# comentário\n# formato <versão>|<resumo>[|setup]\n0.2.0|antes\n'
  for m in 11 10 9 8 7 6 5 4 3 2 1; do printf '0.1.%s|velha %s\n' "$m" "$m"; done
  printf '# rodapé\n'; } > "$R/semente/plugin/novidades.txt"
# o test-versao-changelog real exige bloco no CHANGELOG para toda versão do novidades
python3 - "$R/semente/CHANGELOG.md" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
novos = "".join(f"## [0.1.{m}]\n\n### Mudado\n\n- velha {m}\n\n" for m in range(11, 0, -1))
open(sys.argv[1], "w", encoding="utf-8").write(s.replace("## [0.1.0]", novos + "## [0.1.0]"))
PY
git -C "$R/semente" commit -q -am 'doze versões'
git -C "$R/semente" push -q "$R/origin.git" main; git -C "$R/clone" fetch -q origin
ramo_pr "$R" 14 catorze.txt catorze
pr 14 OPEN "feat: catorze" "$(printf '## Para o CHANGELOG\n- catorze\n\n## Para o novidades\ncatorze\n')"
out="$(cd "$R/clone" && bash "$S" 0.3.0 14 2>&1)"; rc=$?
nv="$R/clone/.claude/worktrees/release-0.3.0/plugin/novidades.txt"
check "sai 0 (rc=$rc)" "$([ "$rc" = 0 ] && echo ok || { printf '%s\n' "$out" | tail -15 >&2; echo fail; })"
linhas="$(grep -vc '^#' "$nv")"
check "sobram 12 linhas de versão ($linhas)" "$([ "$linhas" = 12 ] && echo ok || echo fail)"
check "a nova está no topo" "$([ "$(grep -v '^#' "$nv" | head -1)" = '0.3.0|catorze' ] && echo ok || echo fail)"
check "a mais velha saiu e a penúltima ficou" "$(! grep -q '^0\.1\.1|' "$nv" && grep -q '^0\.1\.2|' "$nv" && echo ok || echo fail)"
check "os comentários seguem intactos" "$([ "$(grep '^#' "$nv")" = "$(printf '# comentário\n# formato <versão>|<resumo>[|setup]\n# rodapé')" ] && echo ok || echo fail)"

echo "== conflito no segundo PR =="
R="$T/b"; novo_repo "$R"
ramo_pr "$R" 21 x.txt "$(printf 'a\nVINTE E UM\nc')"; ramo_pr "$R" 22 x.txt "$(printf 'a\nVINTE E DOIS\nc')"
pr 21 OPEN "feat: 21" "$(printf '## Para o CHANGELOG\n- 21\n\n## Para o novidades\n21\n')"
pr 22 OPEN "feat: 22" "$(printf '## Para o CHANGELOG\n- 22\n\n## Para o novidades\n22\n')"
out="$(cd "$R/clone" && bash "$S" 0.3.0 21 22 2>&1)"; rc=$?
W="$R/clone/.claude/worktrees/release-0.3.0"
check "para com exit 3" "$([ "$rc" = 3 ] && echo ok || echo fail)"
check "diz o PR e o arquivo do conflito" "$(grep -q 'conflito ao juntar o #22' <<< "$out" && grep -q '^  x.txt' <<< "$out" && echo ok || echo fail)"
check "o merge foi abortado e a versão não subiu" "$([ ! -f "$(git -C "$W" rev-parse --git-dir)/MERGE_HEAD" ] && grep -q '"0.2.0"' "$W/plugin/.claude-plugin/plugin.json" && echo ok || echo fail)"

echo "== recusas antes de criar qualquer coisa =="
R="$T/c"; novo_repo "$R"
ramo_pr "$R" 31 trinta.txt 31
pr 31 OPEN "feat: 31" "$(printf 'Só resumo, sem seção.\n\n## Para o novidades\n31\n')"
out="$(cd "$R/clone" && bash "$S" 0.3.0 31 2>&1)"; rc=$?
check "PR sem '## Para o CHANGELOG': sai 1 e diz qual" "$([ "$rc" = 1 ] && grep -q "#31 não tem a seção '## Para o CHANGELOG'" <<< "$out" && echo ok || echo fail)"
check "e não cria worktree nem branch" "$([ ! -e "$R/clone/.claude/worktrees/release-0.3.0" ] && ! git -C "$R/clone" show-ref -q --verify refs/heads/release/0.3.0 && echo ok || echo fail)"
pr 31 CLOSED "feat: 31" "$(printf '## Para o CHANGELOG\n- 31\n')"
out="$(cd "$R/clone" && bash "$S" 0.3.0 31 2>&1)"; rc=$?
check "PR fechado é recusado" "$([ "$rc" = 1 ] && grep -q '#31 está CLOSED' <<< "$out" && echo ok || echo fail)"
pr 31 OPEN "feat: 31" "$(printf '## Para o CHANGELOG\n- 31\n\n## Para o novidades\n31\n')"
out="$(cd "$R/clone" && bash "$S" 0.2.0 31 2>&1)"; rc=$?
check "versão que não passa da main (0.2.0) é recusada" "$([ "$rc" = 1 ] && grep -q 'maior que a da main (0.2.0)' <<< "$out" && echo ok || echo fail)"
out="$(cd "$R/clone" && bash "$S" 0.3 31 2>&1)"; rc=$?
check "versão fora de x.y.z sai 2" "$([ "$rc" = 2 ] && echo ok || echo fail)"

echo "== --fechar: depois do merge, fecha os PRs do release e apaga o branch =="
: > "$FIX/gh.log"
pr 40 MERGED "release: 0.3.0" "$(printf 'Release.\n\n**PRs incluídos:**\n- #41 (feat: a)\n- #42 (feat: b)\n- #43 (feat: c)\n\n- #99 citado fora da lista não tem parêntese\n')"
pr 41 OPEN "feat: a" "x"; pr 42 CLOSED "feat: b" "x"; pr 43 OPEN "feat: c" "x"
: > "$FIX/falha-41"
out="$(cd "$R/clone" && bash "$S" --fechar 40 2>&1)"; rc=$?
check "sai 0 (rc=$rc)" "$([ "$rc" = 0 ] && echo ok || { printf '%s\n' "$out" | tail -5 >&2; echo fail; })"
check "fecha o #41 com --delete-branch e o comentário do release" "$(grep -qF "gh pr close 41 --delete-branch --comment Entrou no release 0.3.0 (#40)." "$FIX/gh.log" && echo ok || echo fail)"
check "fecha o #43 também" "$(grep -q '^gh pr close 43 --delete-branch' "$FIX/gh.log" && echo ok || echo fail)"
check "pula o #42, que já estava fechado" "$(grep -q 'pr close 42' "$FIX/gh.log" && echo fail || grep -q '#42 já está CLOSED' <<< "$out" && echo ok || echo fail)"
check "não toca em #n fora do formato '- #n ('" "$(grep -q ' 99' "$FIX/gh.log" && echo fail || echo ok)"
out="$(cd "$R/clone" && bash "$S" --fechar 40 2>&1)"; rc=$?
check "rodar de novo é seguro: sai 0 sem fechar nada" "$([ "$rc" = 0 ] && [ "$(grep -c 'pr close' "$FIX/gh.log")" = 2 ] && echo ok || echo fail)"
pr 50 OPEN "release: 0.4.0" "$(printf -- '- #51 (feat: d)\n')"; pr 51 OPEN "feat: d" "x"
out="$(cd "$R/clone" && bash "$S" --fechar 50 2>&1)"; rc=$?
check "release ainda não mergeado: sai 1 e não fecha nada" "$([ "$rc" = 1 ] && grep -q 'não MERGED' <<< "$out" && ! grep -q 'pr close 51' "$FIX/gh.log" && echo ok || echo fail)"
pr 60 MERGED "feat: não é release" "$(printf -- '- #51 (feat: d)\n')"
out="$(cd "$R/clone" && bash "$S" --fechar 60 2>&1)"; rc=$?
check "PR que não é 'release: x.y.z' é recusado" "$([ "$rc" = 1 ] && grep -q 'não é um release' <<< "$out" && ! grep -q 'pr close 51' "$FIX/gh.log" && echo ok || echo fail)"
pr 70 MERGED "release: 0.5.0" "$(printf -- '- #71 (feat: e)\n')"; pr 71 OPEN "feat: e" "x"; : > "$FIX/nao-fecha-71"
out="$(cd "$R/clone" && bash "$S" --fechar 70 2>&1)"; rc=$?
check "close que falha: sai 1 e diz qual" "$([ "$rc" = 1 ] && grep -q 'não fechei: #71' <<< "$out" && echo ok || echo fail)"
out="$(cd "$R/clone" && bash "$S" --fechar abc 2>&1)"; rc=$?
check "--fechar sem número sai 2" "$([ "$rc" = 2 ] && echo ok || echo fail)"

# O workflow release achava o PR pelo `commits/<sha>/pulls`, índice que o GitHub preenche quando
# quer: no 0.114.0 (#426) ele voltou vazio e o job saiu verde com "nada a fechar", deixando o #425
# aberto. O --achar lê o (#N) do assunto do squash e confere o mergeCommit no próprio PR.
echo "== --achar: acha o PR de release pelo assunto do squash =="
prj() { python3 -c 'import json,sys;json.dump({"number":int(sys.argv[1]),"state":sys.argv[2],"title":sys.argv[3],"body":"","mergeCommit":{"oid":sys.argv[4]}},open(sys.argv[5],"w"))' "$1" "$2" "$3" "$4" "$FIX/pr-$1.json"; }
commit() { git -C "$R/clone" commit -q --allow-empty -m "$1" && git -C "$R/clone" rev-parse HEAD; }
sha="$(commit "release: 0.6.0 (#80)")"; prj 80 MERGED "release: 0.6.0" "$sha"
out="$(cd "$R/clone" && bash "$S" --achar "$sha" 2>&1)"; rc=$?
check "squash de release: imprime 80 (rc=$rc)" "$([ "$rc" = 0 ] && [ "$out" = 80 ] && echo ok || { printf '%s\n' "$out" >&2; echo fail; })"
sha="$(commit "feat: qualquer (#81)")"
out="$(cd "$R/clone" && bash "$S" --achar "$sha" 2>/dev/null)"; rc=$?
check "commit que não é release: sai 0 sem número" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo fail)"
sha="$(commit "release: 0.7.0 (#82)")"; prj 82 MERGED "release: 0.7.0" "0000000000000000000000000000000000000000"
out="$(cd "$R/clone" && bash "$S" --achar "$sha" 2>&1)"; rc=$?
check "mergeCommit do #82 não é este commit: sai 1" "$([ "$rc" = 1 ] && grep -q 'mergeCommit' <<< "$out" && echo ok || echo fail)"
sha="$(commit "release: 0.8.0 (#83)")"; prj 83 OPEN "release: 0.8.0" "$sha"
out="$(cd "$R/clone" && bash "$S" --achar "$sha" 2>&1)"; rc=$?
check "PR de release não MERGED: sai 1" "$([ "$rc" = 1 ] && echo ok || echo fail)"
sha="$(commit "release: 0.9.0")"
out="$(cd "$R/clone" && bash "$S" --achar "$sha" 2>&1)"; rc=$?
check "cara de release sem (#N): sai 1, não 'nada a fechar'" "$([ "$rc" = 1 ] && echo ok || echo fail)"
out="$(cd "$R/clone" && bash "$S" --achar xyz 2>&1)"; rc=$?
check "--achar com sha inválido sai 2" "$([ "$rc" = 2 ] && echo ok || echo fail)"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
