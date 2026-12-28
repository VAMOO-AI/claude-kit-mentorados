#!/usr/bin/env bash
# O frontmatter de cada plugin/agents/*.md é o que o Claude Code lê para rotear e configurar
# o subagente. Sem `name` ou `description` o agente não aparece para o `subagent_type`; um
# `effort` com valor inválido não vira erro visível.
#
# Subagente sem `effort:` herda o effort da sessão: quem trabalha em max paga max em todo
# revisor e todo lote despachado. Decisão de 28/09/2026: o `revisor` e o `executor` do kit
# rodam em `effort: medium`, que no Opus 5.5 é o padrão.
#
# Uso: bash tests/test-agentes-frontmatter.sh [raiz-do-repo]
set -uo pipefail
RAIZ="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
DIR="$RAIZ/plugin/agents"
[ -d "$DIR" ] || { echo "plugin/agents/ não encontrado em $RAIZ"; exit 2; }

falhas=0
TMP=$(mktemp -d "${TMPDIR:-/tmp}/agentes.XXXXXX"); trap 'rm -rf "$TMP"' EXIT
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }

# campo <arquivo> <chave>: valor da chave no frontmatter (entre os dois primeiros ---)
campo() {
  awk -v k="$2" '
    NR==1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit }
  ' "$1"
}

for f in "$DIR"/*.md; do
  n="plugin/agents/$(basename "$f")"
  [ "$(head -1 "$f")" = "---" ] || { falha "$n começa com frontmatter"; continue; }
  [ -n "$(campo "$f" name)" ]        && ok "$n tem name"        || falha "$n tem name"
  [ -n "$(campo "$f" description)" ] && ok "$n tem description" || falha "$n tem description"
  e="$(campo "$f" effort)"
  case "$e" in
    ""|low|medium|high|xhigh|max) ok "$n effort válido (${e:-herda da sessão})" ;;
    *) falha "$n effort '$e' fora de low|medium|high|xhigh|max" ;;
  esac
  # `model`: alias, ID completo ou `inherit` (https://code.claude.com/docs/en/sub-agents.md,
  # "Choose a model", lido em 22/11/2026). Valor fora disso não vira erro visível.
  m="$(campo "$f" model)"
  case "$m" in
    ""|inherit|sonnet|opus|haiku|fable|claude-*) ok "$n model válido (${m:-herda da sessão})" ;;
    *) falha "$n model '$m' fora de sonnet|opus|haiku|fable|inherit|claude-<id>" ;;
  esac
done

for a in revisor executor; do
  f="$DIR/$a.md"
  if [ ! -f "$f" ]; then falha "plugin/agents/$a.md existe"; continue; fi
  [ "$(campo "$f" name)" = "$a" ] && ok "plugin/agents/$a.md name: $a" || falha "plugin/agents/$a.md name: $a"
  [ "$(campo "$f" effort)" = medium ] && ok "plugin/agents/$a.md effort: medium" \
    || falha "plugin/agents/$a.md effort: medium (tem '$(campo "$f" effort)')"
done

# Modelo (22/11/2026): subagente sem `model:` roda no modelo da sessão, e em 7 dias 98% das
# requisições de subagente saíram no modelo mais caro (3.983 de 4.070). O `executor` (lote de
# implementação com scope contract) fixa `sonnet`; o `revisor` segue sem `model`, no modelo da
# sessão, porque revisão adversarial é onde o modelo maior paga.
[ "$(campo "$DIR/executor.md" model)" = sonnet ] && ok "plugin/agents/executor.md model: sonnet" \
  || falha "plugin/agents/executor.md model: sonnet (tem '$(campo "$DIR/executor.md" model)')"
[ -z "$(campo "$DIR/revisor.md" model)" ] && ok "plugin/agents/revisor.md sem model: herda o da sessão" \
  || falha "plugin/agents/revisor.md sem model: herda o da sessão (tem '$(campo "$DIR/revisor.md" model)')"
ORQ="$RAIZ/plugin/skills/orquestracao/SKILL.md"

# Auditor enxuto (CF-3 da auditoria de 09/12/2026): subagent de workflow sem agentType nasce
# com ~79k de contexto; um agente com só Read/Grep/Glob/Bash nasce com ~17k. O auditor não
# carrega o protocolo de tsc/lint do revisor, e o audit-multidim usa ele no juiz e no critic
# (o auditor por área fica no default: a área pode pedir web ou MCP).
AUD="$DIR/auditor.md"
if [ -f "$AUD" ]; then
  [ "$(campo "$AUD" name)" = auditor ] && ok "plugin/agents/auditor.md name: auditor" || falha "plugin/agents/auditor.md name: auditor"
  [ "$(campo "$AUD" tools)" = "Read, Grep, Glob, Bash" ] && ok "plugin/agents/auditor.md tools: Read, Grep, Glob, Bash" \
    || falha "plugin/agents/auditor.md tools: Read, Grep, Glob, Bash (tem '$(campo "$AUD" tools)')"
  [ "$(campo "$AUD" effort)" = medium ] && ok "plugin/agents/auditor.md effort: medium" || falha "plugin/agents/auditor.md effort: medium"
  grep -qE 'tsc|typecheck' "$AUD" && falha "plugin/agents/auditor.md não traz o protocolo de tsc/lint do revisor" \
    || ok "plugin/agents/auditor.md não traz o protocolo de tsc/lint do revisor"
else
  falha "plugin/agents/auditor.md existe"
fi
grep -qF "agentType: 'kit-vamoo:auditor'" "$ORQ" && ok "orquestracao: regra de quando usar o kit-vamoo:auditor" \
  || falha "orquestracao: regra de quando usar o kit-vamoo:auditor"
WF="$RAIZ/plugin/workflows/audit-multidim.js"
grep -q "label: 'judge:'.*agentType: 'kit-vamoo:auditor'" "$WF" && grep -q "phase: 'Cobertura'.*agentType: 'kit-vamoo:auditor'" "$WF" \
  && ok "audit-multidim: juiz e critic rodam no kit-vamoo:auditor" \
  || falha "audit-multidim: juiz e critic rodam no kit-vamoo:auditor"

# agent() devolve null quando o subagente morre (429, skip). O retorno do workflow não pode
# ler isso como área limpa, finding rejeitado ou cobertura completa. Harness: o script roda
# com agent/pipeline/parallel de mentira, do jeito que o runner o embrulha.
cat > "$TMP/wf.mjs" <<'JS'
import fs from 'node:fs'
const src = fs.readFileSync(process.argv[2], 'utf8').replace(/^export const meta/m, 'const meta')
const AsyncFunction = (async () => {}).constructor
const rodar = async (criticVivo, morre = () => null) => {
  const prompts = []
  const agent = async (prompt, o = {}) => {
    if (o.label === 'audit:morta') return morre()
    if (o.label === 'audit:viva') return { findings: [
      { file: '/a', issue: 'sem-juiz', proposal: 'p', impact: 'ALTA' },
      { file: '/b', issue: 'refutado', proposal: 'p', impact: 'BAIXA' } ] }
    if (o.phase === 'Verificação') return prompt.includes('sem-juiz') ? morre() : { verdict: 'REJEITAR', reason: 'não existe' }
    prompts.push(prompt)
    return criticVivo ? { gaps: [] } : morre()
  }
  const parallel = (ts) => Promise.all(ts.map((t) => t().catch(() => null)))
  const pipeline = (itens, ...estagios) => Promise.all(itens.map((i) =>
    estagios.reduce((p, e) => p.then(e), Promise.resolve(i)).catch(() => null)))
  const run = new AsyncFunction('args', 'agent', 'pipeline', 'parallel', 'phase', 'log', src)
  const r = await run({ alvo: 'x', areas: [{ key: 'morta', files: 'f' }, { key: 'viva', files: 'f' }] },
    agent, pipeline, parallel, () => {}, () => {})
  return { r, critic: prompts[0] || '' }
}
const igual = (nome, tem, quer) => console.log((JSON.stringify(tem) === JSON.stringify(quer) ? 'ok ' : 'FALHA ') + nome)
const a = await rodar(false)
igual('área com auditor morto sai em areasNaoMedidas', a.r.areasNaoMedidas, ['morta'])
igual('juiz morto não conta como rejeitado', (a.r.rejeitados || []).map((f) => f.issue), ['refutado'])
igual('juiz morto sai em semVeredito', (a.r.semVeredito || []).map((f) => f.issue), ['sem-juiz'])
igual('critic morto devolve gaps null', a.r.gaps, null)
igual('critic é avisado da área não medida', a.critic.includes('Áreas não medidas: morta'), true)
const b = await rodar(true)
igual('critic vivo sem gap devolve lista vazia', b.r.gaps, [])
// a outra morte do subagente: agent() lança e o runner vira null lá na frente
const c = await rodar(false, () => { throw new Error('boom') })
igual('auditor que lança sai em areasNaoMedidas', c.r.areasNaoMedidas, ['morta'])
igual('juiz que lança sai em semVeredito', (c.r.semVeredito || []).map((f) => f.issue), ['sem-juiz'])
igual('critic que lança devolve gaps null', c.r.gaps, null)
JS
saida="$(node "$TMP/wf.mjs" "$WF" 2>&1)" || saida="FALHA harness do audit-multidim não rodou: $saida"
while IFS= read -r linha; do
  case "$linha" in
    'ok '*) ok "audit-multidim: ${linha#ok }" ;;
    *) falha "audit-multidim: ${linha#FALHA }" ;;
  esac
done <<< "$saida"

grep -qE '`model` menor' "$ORQ" && grep -qE 'revisão adversarial fica no modelo da sessão' "$ORQ" \
  && ok "orquestracao: diz que modelo vai em cada tipo de dispatch" \
  || falha "orquestracao: diz que modelo vai em cada tipo de dispatch"

# O subagentes.md não chega ao contexto do subagente (é lido pela conversa principal): o que
# o revisor precisa em todo review mora no plugin/agents/revisor.md. O executor abre PR, então
# o push da branch do lote é dele; force push e o resto do que é destrutivo, não (#246, item 5).
tem() { grep -qF -- "$2" "$DIR/$1" && ok "plugin/agents/$1: $3" || falha "plugin/agents/$1: $3"; }
tem revisor.md "grep -rnE '(^|[[:space:]]|[([{>|])!\`'" "traz a varredura de interpolação em SKILL.md"
tem revisor.md "check-then-set" "traz as cinco categorias que revisor costuma pular"
tem revisor.md "git diff origin/main...HEAD" "traz o alvo padrão do review"
tem executor.md "git push -u origin <branch do lote>" "autoriza o push da branch do lote"
grep -qiE 'force[ -]push' "$DIR/executor.md" && ok "plugin/agents/executor.md: force push segue proibido" \
  || falha "plugin/agents/executor.md: force push segue proibido"
# PR que ainda vai receber push nasce rascunho, e sai do rascunho antes do watch do CI: num repo
# que pula rascunho, o watch esperaria checks que nunca vêm (skill `ship`, §2).
tem executor.md "gh pr create --draft" "abre em rascunho o PR que ainda vai receber push"
tem executor.md "gh pr ready" "tira o PR do rascunho antes de esperar o CI"
SUB="$RAIZ/plugin/templates/subagentes.md"
grep -qF 'Exceção: o `executor`' "$SUB" && ok "subagentes.md: abre a exceção do push do executor" \
  || falha "subagentes.md: abre a exceção do push do executor"

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; exit 0; fi
echo "FALHOU ($falhas)"; exit 1
