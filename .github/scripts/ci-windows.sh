#!/usr/bin/env bash
# Imprime o que a parte <i> de <n> do Windows roda, uma passada por linha: a suíte, ou a suíte
# e "--codex" quando ela tem esse modo.
#
# O job windows-parte do ci.yml roda esta lista em <n> máquinas ao mesmo tempo. Em série ela
# levava 16,4 min em 25/12/2026 e, numa máquina lenta, passou do teto de 20. Sem o CI verde da
# main, a versão não vai para o stable.
#
# Filtra primeiro e divide depois, pelo índice módulo <n>, e por passada, não por suíte: o
# check-careful e o check-careful --codex são 9 dos 16 min e precisam cair em partes diferentes.
#
# No push da main sai a lista inteira: o que escapar do PR aparece lá. No PR sai um subconjunto:
# sempre o boot dos hooks e o pre-bash, mais a suíte cujo arquivo o PR mudou ou que cita um
# arquivo de plugin/ que o PR mudou (a suíte nomeia o hook que testa). PR que muda o ci.yml ou
# este script roda a lista inteira, porque é a única prova dele antes da main.
#
# O tests/test-ci-shard.sh prova que a soma das partes é a lista inteira, sem repetição.
#
# Uso: [EVENTO=pull_request BASE=main] ci-windows.sh <i> <n> [raiz-do-repo]   (0 <= i < n)
set -euo pipefail
i="${1:?uso: ci-windows.sh <i> <n> [raiz]}"
n="${2:?uso: ci-windows.sh <i> <n> [raiz]}"
cd "${3:-$(dirname "$0")/../..}"
case "$i$n" in *[!0-9]*) echo "i e n são inteiros" >&2; exit 2 ;; esac
[ "$n" -ge 1 ] && [ "$i" -lt "$n" ] || { echo "precisa 0 <= i < n (veio i=$i n=$n)" >&2; exit 2; }

lista="test-hooks-boot test-pre-bash test-block-main-commit
       test-check-careful
       test-block-delete-branch test-permission-request test-pergunta-em-auto
       test-pre-prompt test-path-rules test-session-start
       test-merge-settings test-warn-sem-node test-check-dev-server"
for t in $lista; do
  [ -f "tests/$t.sh" ] || { echo "suíte da lista não existe: tests/$t.sh" >&2; exit 2; }
done

sel="$lista"
if [ "${EVENTO:-}" = pull_request ]; then
  mudou="$(git diff --name-only "origin/${BASE:?PR sem BASE}...HEAD")"
  sel="test-hooks-boot test-pre-bash"
  for t in $lista; do
    case " $sel " in *" $t "*) continue ;; esac
    for f in $mudou; do
      case "$f" in
        .github/workflows/ci.yml|.github/scripts/ci-windows.sh) sel="$lista"; break 2 ;;
        "tests/$t.sh") sel="$sel $t"; break ;;
        plugin/*) if grep -qF -- "${f#plugin/}" "tests/$t.sh"; then sel="$sel $t"; break; fi ;;
      esac
    done
  done
fi

for t in $sel; do
  echo "$t"
  if grep -q -- '"--codex"' "tests/$t.sh"; then echo "$t --codex"; fi
done | awk -v i="$i" -v n="$n" '(NR - 1) % n == i'
