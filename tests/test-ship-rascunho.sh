#!/usr/bin/env bash
# PR em rascunho e CI. Há repos que não rodam CI em PR rascunho (os jobs saem SKIPPED) e só
# rodam ao marcar "Ready for review". Num PR rascunho, a ship §2b esperaria checks que nunca
# vêm, ou leria SKIPPED como verde. Este teste exige que a §2b tire o PR do rascunho antes do
# watch e que a §2 abra em rascunho o PR que ainda vai receber push.
#
# Veio do kit do time na F7 (lote 4), quando a ship de lá saiu. A metade que olhava o
# agents/executor.md do time não veio: o executor daqui é outro arquivo, fora deste lote.
#
# Uso: bash tests/test-ship-rascunho.sh [caminho-da-SKILL.md]
set -uo pipefail
SHIP="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/skills/ship/SKILL.md}"
[ -f "$SHIP" ] || { echo "ship/SKILL.md não encontrado: $SHIP"; exit 2; }
# O detalhe do §2b mora em references/pr-ci-merge.md desde que a skill foi fatiada para caber
# no reanexo da compactação (tests/test-skill-tamanho.sh); a regra curta fica no SKILL.md.
REF="$(dirname "$SHIP")/references/pr-ci-merge.md"
[ -f "$REF" ] || { echo "references/pr-ci-merge.md não encontrado: $REF"; exit 2; }

falhas=0
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }

# secao <prefixo do título>: do "### <prefixo>" até o próximo "## " ou "### "
secao() { awk -v t="$1" 'index($0, t) == 1 { dentro = 1; next } dentro && /^##/ { exit } dentro' "$REF"; }

S2=$(awk '/^## 2\. / { dentro = 1; next } dentro && /^##/ { exit } dentro' "$SHIP")
S2B=$(secao "### 2b.")

echo "== ship §2: PR que ainda vai receber push nasce rascunho =="
grep -qF -- "--draft" <<<"$S2" && ok "§2 cita gh pr create --draft" || falha "§2 cita gh pr create --draft"

echo "== ship §2b: rascunho sai antes do watch =="
grep -qF "isDraft" <<<"$S2B" && ok "§2b confere isDraft" || falha "§2b confere isDraft"
grep -qF "gh pr ready" <<<"$S2B" && ok "§2b roda gh pr ready" || falha "§2b roda gh pr ready"
pronto=$(grep -nF "gh pr ready" <<<"$S2B" | head -1 | cut -d: -f1)
watch=$(grep -nF 'espera-ci.sh" <n>' <<<"$S2B" | head -1 | cut -d: -f1)
[ -n "$pronto" ] && [ -n "$watch" ] && [ "$pronto" -lt "$watch" ] \
  && ok "§2b: gh pr ready vem antes do watch" || falha "§2b: gh pr ready vem antes do watch"
grep -qF "SKIPPED" <<<"$S2B" && ok "§2b diz que SKIPPED do rascunho não é verde" \
  || falha "§2b diz que SKIPPED do rascunho não é verde"
grep -qF "run novo" <<<"$S2B" && ok "§2b confirma que o run novo apareceu antes do watch" \
  || falha "§2b confirma que o run novo apareceu antes do watch"

echo "== ship: espera pelo espera-ci.sh, sem parar para perguntar =="
TUDO=("$SHIP" "$(dirname "$SHIP")"/references/*.md)
grep -qE -- 'gh pr checks( <n>)? --watch' "${TUDO[@]}" \
  && falha "a ship ainda manda gh pr checks --watch" || ok "sem gh pr checks --watch"
grep -qF 'espera-ci.sh <n>' <<<"$S2" && ok "§2 do SKILL.md espera com espera-ci.sh" \
  || falha "§2 do SKILL.md espera com espera-ci.sh"
achou=$(grep -nE '(^|[^[:alpha:]])(e|ou) pergunte|pergunte (o resto|antes)|\*\*PARE\*\* e pergunte|devolv(a|e) a decisão' "${TUDO[@]}")
[ -z "$achou" ] && ok "nenhum passo espera resposta" || falha "passo que espera resposta: $achou"
# Sem o par no allowed-tools, cada espera abre um pedido de permissão (e em dontAsk é negada).
FM=$(awk '/^---$/ { n++; next } n == 1' "$SHIP")
grep -qF "'Bash(bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/espera-ci.sh\" *)'" <<<"$FM" \
  && grep -qF "'Bash(bash \${CLAUDE_PLUGIN_ROOT}/scripts/espera-ci.sh *)'" <<<"$FM" \
  && ok "allowed-tools libera o espera-ci.sh, com e sem aspas" || falha "allowed-tools libera o espera-ci.sh, com e sem aspas"
# O redirecionamento para fora do projeto pede permissão à parte, e o segundo plano já guarda a saída.
grep -qE 'espera-ci\.sh"?( <[a-z]+>)? +[0-9]?>' "${TUDO[@]}" \
  && falha "a espera redireciona a saída" || ok "a espera não redireciona a saída"
grep -qF 'sem GitHub Actions' <<<"$S2B" && ok "§2b diz o que fazer em repo sem Actions" \
  || falha "§2b diz o que fazer em repo sem Actions"
grep -qF "Em aberto" <<<"$S2" && grep -qF '**Em aberto**' "$REF" \
  && ok "o corpo do PR leva o que ficou em aberto" || falha "o corpo do PR leva o que ficou em aberto"
grep -qF 'gh pr merge --auto' "$SHIP" && grep -qF 'todo check `SUCCESS`' "$SHIP" \
  && ok "o portão do merge continua" || falha "o portão do merge continua"

echo "== SKILL.md: a regra curta sobrevive à compactação =="
grep -qF "SKIPPED" "$SHIP" && ok "SKILL.md diz que SKIPPED de rascunho não é verde" \
  || falha "SKILL.md diz que SKIPPED de rascunho não é verde"
grep -qF "gh pr ready" <<<"$S2" && ok "§2 do SKILL.md manda o gh pr ready antes do watch" \
  || falha "§2 do SKILL.md manda o gh pr ready antes do watch"
grep -qF "references/pr-ci-merge.md" <<<"$S2" && ok "§2 aponta references/pr-ci-merge.md" \
  || falha "§2 aponta references/pr-ci-merge.md"

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; exit 0; fi
echo "FALHOU ($falhas)"; exit 1
