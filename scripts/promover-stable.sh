#!/usr/bin/env bash
# Promove uma versão já lançada para o canal estável: avança o branch `stable` até a tag.
#
# O branch padrão do repo é `stable`, e é ele que o marketplace de quem instalou segue. A
# `main` recebe os releases; uma versão só chega aos mentorados quando alguém roda isto.
#
# Portão de CI (14/12/2026): só promove a tag cujo run de CI terminou verde. Em 12 promoções
# seguidas, 5 das 6 últimas foram sem o CI concluído. Run rodando, sem run ou com job vermelho
# recusa; a única exceção é shard `macos (N)` cancelado (fila do runner), que só avisa e
# sugere o `gh run rerun --failed`. Antes de enviar, lista as versões do lote e os arquivos
# de hook que mudaram desde o stable atual.
#
#   bash scripts/promover-stable.sh 0.91.0            # confere e mostra o que faria
#   bash scripts/promover-stable.sh 0.91.0 --push     # avança o stable no origin
#
# Só avança (fast-forward): a tag tem de conter o stable atual. Voltar o stable para uma
# versão anterior é decisão à parte, feita à mão.
# PROMOVER_REMOTE troca o remote (os testes usam um repo de mentira, com um gh falso no PATH).
set -euo pipefail

V="${1:-}"; MODO="${2:-}"
REMOTE="${PROMOVER_REMOTE:-origin}"
case "$V" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "uso: bash scripts/promover-stable.sh <versão> [--push]   (ex.: 0.91.0)" >&2; exit 2 ;;
esac
case "$MODO" in ""|--push) ;; *) echo "segundo argumento desconhecido: $MODO (só --push)" >&2; exit 2 ;; esac

TOP="$(git rev-parse --show-toplevel)"
git -C "$TOP" fetch -q "$REMOTE" --tags
git -C "$TOP" fetch -q "$REMOTE" "+refs/heads/stable:refs/remotes/$REMOTE/stable" 2>/dev/null || true

ALVO="$(git -C "$TOP" rev-parse -q --verify "refs/tags/v$V^{commit}" 2>/dev/null || true)"
[ -n "$ALVO" ] || { echo "a tag v$V não existe: o release dessa versão já entrou na main?" >&2; exit 1; }

ATUAL="$(git -C "$TOP" rev-parse -q --verify "refs/remotes/$REMOTE/stable^{commit}" 2>/dev/null || true)"
if [ -z "$ATUAL" ]; then
  echo "o branch stable ainda não existe em $REMOTE: ele será criado em v$V ($(git -C "$TOP" rev-parse --short "$ALVO"))."
elif [ "$ATUAL" = "$ALVO" ]; then
  echo "o stable já está em v$V. Nada a fazer."; exit 0
elif git -C "$TOP" merge-base --is-ancestor "$ATUAL" "$ALVO"; then
  n="$(git -C "$TOP" rev-list --count "$ATUAL..$ALVO")"
  echo "stable: $(git -C "$TOP" rev-parse --short "$ATUAL") → v$V ($(git -C "$TOP" rev-parse --short "$ALVO")), $n commit(s) à frente."
else
  echo "v$V não contém o stable atual ($(git -C "$TOP" rev-parse --short "$ATUAL")): isso voltaria o canal, e este script só avança." >&2
  exit 1
fi

# O que entra no lote: versões entre o stable atual e a tag, e os arquivos que mexem em hook.
if [ -n "$ATUAL" ]; then
  lote="$(git -C "$TOP" tag --merged "$ALVO" --no-merged "$ATUAL" --sort=version:refname 'v*' | tr '\n' ' ')"
  echo "versões no lote: ${lote:-v$V}"
  hooks="$(git -C "$TOP" diff --name-only "$ATUAL" "$ALVO" -- plugin/hooks plugin/scripts/hookjson.js \
    plugin/scripts/merge-settings.js 'plugin/scripts/warn-*.sh' plugin/templates/settings.json)"
  if [ -n "$hooks" ]; then echo "hooks e settings que mudaram:"; printf '  %s\n' $hooks; fi
fi

# Repo do GitHub pelo remote; remote de outro tipo (o dos testes) deixa o gh no repo do cwd.
URL="$(git -C "$TOP" remote get-url "$REMOTE" 2>/dev/null || true)"
GH_REPO_ARGS=()
if [[ $URL =~ github\.com[:/]([^/]+/[^/]+)$ ]]; then GH_REPO_ARGS=(-R "${BASH_REMATCH[1]%.git}"); fi
CI_OK=0
ci="$(gh run list ${GH_REPO_ARGS[@]+"${GH_REPO_ARGS[@]}"} --workflow ci.yml --commit "$ALVO" --limit 1 \
  --json databaseId,status,conclusion --jq '.[0] | "\(.databaseId) \(.status) \(.conclusion)"' 2>/dev/null || true)"
read -r run_id run_status run_concl <<< "$ci"
if [ -z "${run_id:-}" ]; then
  echo "CI: não achei run do ci.yml para $(git -C "$TOP" rev-parse --short "$ALVO") (sem gh, sem rede ou o CI não rodou)." >&2
  CI_OK=1
elif [ "$run_status" != completed ]; then
  echo "CI: o run $run_id ainda não terminou ($run_status). Espere: gh run watch $run_id --exit-status" >&2
  CI_OK=1
elif [ "$run_concl" != success ]; then
  vermelhos="$(gh run view ${GH_REPO_ARGS[@]+"${GH_REPO_ARGS[@]}"} "$run_id" --json jobs \
    --jq '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | "\(.name)\t\(.conclusion)"' 2>/dev/null || true)"
  outros="$(printf '%s\n' "$vermelhos" | grep -v $'^macos ([0-9]*)\tcancelled$' | grep -v '^$' || true)"
  if [ -n "$vermelhos" ] && [ -z "$outros" ]; then
    echo "CI: só shard macOS cancelado no run $run_id (fila do runner, não teste): promovo com aviso. Rode de novo: gh run rerun $run_id --failed"
  else
    echo "CI: o run $run_id terminou em $run_concl:" >&2
    printf '  %s\n' "${vermelhos:-(não consegui listar os jobs)}" >&2
    CI_OK=1
  fi
else
  echo "CI: run $run_id verde."
fi

if [ "$MODO" != "--push" ]; then
  [ "$CI_OK" -eq 0 ] || echo "Com --push isto seria recusado até o CI terminar verde."
  echo "Nada foi enviado. Para promover: bash scripts/promover-stable.sh $V --push"
  exit 0
fi
[ "$CI_OK" -eq 0 ] || { echo "Nada foi enviado: o canal stable só recebe SHA com o CI concluído e verde." >&2; exit 1; }
git -C "$TOP" push "$REMOTE" "$ALVO:refs/heads/stable"
echo "stable em v$V. Quem tem auto-update recebe na próxima sessão."
