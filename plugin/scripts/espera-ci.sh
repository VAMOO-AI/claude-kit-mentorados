#!/usr/bin/env bash
# espera-ci.sh <pr|commit> [dono/repo] — espera o CI e refaz sozinho só o job que ficou sem máquina.
#
# Sai 0 com tudo verde. Sai 1 no primeiro vermelho, sem esperar o resto. Sai 2 sem veredito: push
# novo, cancelado à mão, commit sem CI, seis vezes sem máquina, GitHub fora do ar ou fim do prazo.
#
# O `gh pr checks --watch` não serve: sai 0 com job cancelado, e sai 1 quando a rede cai ou o check
# ainda não foi registrado.
# Sem máquina: o GitHub tenta 3 vezes achar um runner (uns 15 min, quase sempre no macOS) e cancela
# o job sem rodar teste nenhum. O timeout-minutes não muda isso; só `gh run rerun --failed` resolve.
# Quem distingue é a anotação do job. "0 passos" não basta: push novo e cancelamento à mão também
# deixam 0 passos, e refazer o run velho derruba o do push novo.
#
# Uso, em segundo plano: bash "${CLAUDE_PLUGIN_ROOT}/scripts/espera-ci.sh" 461 [dono/repo]
# Sem o repositório, vale o da pasta atual. Só refaz run: não mergeia nem mexe no PR.
# Ambiente: ESPERA_CI_PAUSA (30 s entre leituras) e ESPERA_CI_LEITURAS (360, umas 3 h).
set -uo pipefail
# O corpo inteiro num bloco: o bash lê tudo antes de rodar, e uma atualização do plugin pode trocar
# este arquivo no meio da espera.
{

uso() { echo "uso: espera-ci.sh <pr|commit> [dono/repo]" >&2; exit 2; }
fim() { local c="$1"; shift; echo "espera-ci: $*"; exit "$c"; }
[ $# -ge 1 ] && [ $# -le 2 ] || uso
case "$1" in
  ''|*[!0-9a-fA-F]*) uso ;;
  *[!0-9]*|???????*) PR=""; REF="commits/$1"; CAMPO=.sha ;;
  *) PR="$1"; REF="pulls/$1"; CAMPO=.head.sha ;;
esac
R="${2:-$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null)}"
[ -n "$R" ] || fim 2 "não achei o repositório desta pasta: passe dono/repo"
PAUSA="${ESPERA_CI_PAUSA:-30}"; LEITURAS="${ESPERA_CI_LEITURAS:-360}"

# O run mais novo de cada workflow do push, do PR e do CodeQL. Agendado e manual não são o CI.
RUNS='[.workflow_runs[] | select(.event == "push" or .event == "pull_request" or (.path | startswith("dynamic/github-code-scanning")))]
  | group_by([.workflow_id, .event])[] | max_by(.id)
  | [.id, .run_attempt, .event, .status, (.conclusion // "-"), (.path | split("/") | last)] | @tsv'
JOBS='.jobs[] | [.id, (.conclusion // "-"), .name] | @tsv'
# De fora do Actions, só o que não está verde: qualquer linha aqui impede o verde.
CHECKS='.check_runs[] | select(.app.slug != "github-actions") | [(.conclusion // "pending"), .name]
  | select(.[0] | test("^(success|skipped|neutral)$") | not) | @tsv'
STATUS='.statuses[] | select(.state != "success") | [.state, .context] | @tsv'
# Em erro o gh sai diferente de 0 e escreve o corpo do erro no stdout: quem chama confere o rc.
ler() { gh api "repos/$R/$1" --jq "$2" 2>/dev/null; }

# Uma leitura do commit. Sai 0 com tudo terminado, 1 se falta algo (em FALTA), 2 se o commit não tem
# CI e 3 se o GitHub não respondeu. Em 0, 1 e 2, VERMELHO, PARADO, SEM e REFAZER dizem o que achou.
# Os laços leem de < <(printf), e não de <<<: o bash 3.2 do macOS grava o <<< em arquivo, e com o
# disco cheio o laço não roda e o script segue como se não houvesse nada.
olha() {
  local runs jobs nota fora id tent ev st con wf jid jc jn tem="" explica semmaq
  VERMELHO=""; PARADO=""; SEM=""; REFAZER=""; FALTA=""
  runs="$(ler "actions/runs?head_sha=$SHA&per_page=100" "$RUNS")" || return 3
  while IFS=$'\t' read -r id tent ev st con wf; do
    [ -n "$id" ] || continue
    [ "$ev" = dynamic ] || tem=1
    # Já mandei refazer esta tentativa, e a lista do GitHub ainda não mostra a nova.
    case " $REFEITOS " in *" $id:$tent "*) FALTA="$FALTA, $wf"; continue ;; esac
    [ "$st" = completed ] || FALTA="$FALTA, $wf"
    case "$con" in success|skipped|neutral) continue ;; esac
    jobs="$(ler "actions/runs/$id/jobs?per_page=100" "$JOBS")" || return 3
    explica=""; semmaq=""
    while IFS=$'\t' read -r jid jc jn; do
      case "$jc" in ''|-|success|skipped|neutral) continue ;; esac
      explica=1
      if [ "$jc" != cancelled ]; then VERMELHO="$VERMELHO, $jn=$jc"; continue; fi
      nota="$(ler "check-runs/$jid/annotations" '.[].message')" || return 3
      case "$nota" in
        '') FALTA="$FALTA, o motivo do cancelamento de $jn" ;;
        *"higher priority"*|*"canceled by @"*) PARADO="$PARADO, $jn" ;;
        *"not acquired by Runner"*) SEM="$SEM, $jn"; semmaq=1 ;;
        *) VERMELHO="$VERMELHO, $jn=cancelled" ;;
      esac
    done < <(printf '%s\n' "$jobs")
    [ -z "$semmaq" ] || REFAZER="$REFAZER $id:$tent"
    [ "$st" = completed ] && [ -z "$explica" ] || continue
    if [ "$con" = cancelled ]; then PARADO="$PARADO, $wf"; else VERMELHO="$VERMELHO, $wf=$con"; fi
  done < <(printf '%s\n' "$runs")
  fora="$(ler "commits/$SHA/check-runs?per_page=100" "$CHECKS" && ler "commits/$SHA/status" "$STATUS")" || return 3
  while IFS=$'\t' read -r jc jn; do
    case "$jc" in
      '') ;;
      pending) FALTA="$FALTA, $jn" ;;
      *) VERMELHO="$VERMELHO, $jn=$jc" ;;
    esac
  done < <(printf '%s\n' "$fora")
  [ -n "$tem" ] || return 2
  [ -z "$FALTA$fora" ]
}

SHA=""
for _ in 1 2 3 4 5; do SHA="$(ler "$REF" "$CAMPO")" && break; SHA=""; sleep $((PAUSA / 6)); done
[ -n "$SHA" ] || fim 2 "não achei $1 em $R"
echo "espera-ci: ${SHA:0:7} de $R"

REFEITOS=""; FALTA=""; rodadas=0; verdes=0; vazias=0; erros=0; leitura=0
while [ "$leitura" -lt "$LEITURAS" ]; do
  [ "$leitura" -eq 0 ] || sleep "$PAUSA"
  leitura=$((leitura + 1))
  olha; r=$?
  if [ "$r" = 3 ]; then
    erros=$((erros + 1)); verdes=0
    [ "$erros" -lt 20 ] || fim 2 "o GitHub não respondeu 20 vezes seguidas: confira a rede e o gh auth status"
    continue
  fi
  erros=0
  [ -z "$VERMELHO" ] || fim 1 "vermelho em ${SHA:0:7}: ${VERMELHO#, }"
  [ -z "$PARADO" ] || fim 2 "cancelado por push novo ou à mão: ${PARADO#, }"
  if [ "$r" = 2 ]; then
    vazias=$((vazias + 1))
    [ "$vazias" -lt 10 ] || fim 2 "nenhum CI de push ou de PR em ${SHA:0:7}"
    continue
  fi
  vazias=0
  if [ "$r" = 1 ]; then verdes=0; continue; fi

  # Tudo terminou: ou refaz o que ficou sem máquina, ou está verde.
  if [ -n "$PR" ]; then
    novo="$(ler "$REF" "$CAMPO")" || continue
    [ "$novo" = "$SHA" ] || fim 2 "o PR $PR recebeu push novo: ${novo:0:7} no lugar de ${SHA:0:7}"
  fi
  if [ -n "$REFAZER" ]; then
    rodadas=$((rodadas + 1)); verdes=0
    [ "$rodadas" -le 6 ] || fim 2 "seis vezes sem máquina: ${SEM#, }"
    echo "espera-ci: sem máquina no GitHub, refaço (${rodadas}ª vez): ${SEM#, }"
    for par in $REFAZER; do
      gh run rerun "${par%%:*}" --repo "$R" --failed && REFEITOS="$REFEITOS $par"
    done
    continue
  fi
  # Duas leituras seguidas: um workflow pode ser registrado depois de o primeiro já ter terminado.
  verdes=$((verdes + 1))
  [ "$verdes" -lt 2 ] || fim 0 "verde: ${SHA:0:7} de $R"
done
fim 2 "não terminou em $LEITURAS leituras; faltava: ${FALTA#, }"
}
