# auditoria-seguranca — Fase 6 (findings.json e PDF) e Fase 7 (issues)

Lido antes de escrever o findings.json, gerar o PDF ou montar as issues, e antes de copiar o trecho de qualquer achado de segredo.

## Fase 6 — findings.json e o PDF

O relatório é gerado por script, não escrito à mão: os números do resumo e dos
gráficos saem dos mesmos dados da tabela, e não podem discordar.

```bash
mkdir -p docs/security-audit
cp "${CLAUDE_PLUGIN_ROOT}/skills/auditoria-seguranca/scripts/gerar-relatorio.py" docs/security-audit/
# escreva docs/security-audit/findings.json (schema em references/findings-schema.md)
python3 docs/security-audit/gerar-relatorio.py docs/security-audit/findings.json --verificar --raiz .
python3 docs/security-audit/gerar-relatorio.py docs/security-audit/findings.json \
  --out docs/security-audit/relatorio-auditoria-seguranca.pdf
```

O `--verificar` é a regra "trecho copiado, não reescrito de memória" virando
código: arquivo existe, linhas cabem nele, cada linha do trecho está lá,
`corroborado` tem `fonte`, `caminho` vai de entrada a sink, alta ou crítica
acionável lida ou corroborada tem `contraevidencia`, issue cita achado que
existe. Ele **falha alto** —
corrija o JSON, não o contorne. Rodou sem `--raiz`? A saída diz que o código não
foi conferido, e isso não é "pronto".

**Que código e que régua.** O topo do JSON leva `commit_auditado`, a saída de
`git rev-parse HEAD` no repo auditado antes de commitar qualquer arquivo da
auditoria, e `versao_kit`, o campo `version` de
`${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json` (abra o arquivo e copie). O
`--verificar` reprova sem os dois e, com `--raiz`, reprova commit que não existe
no repo (você leu outro clone) ou que é nome de branch, e **avisa** quantos
arquivos fora de `docs/security-audit/` mudaram entre ele e a árvore de trabalho:
commit posterior, alteração sem commit e arquivo novo contam, porque é o arquivo
do disco que ele confere. Aviso desses pede reler o que mudou. Em clone raso sem
o commit, o aviso é "clone raso" e o commit fica sem conferência. Os dois valores
saem na capa do PDF.

**Existe auditoria anterior?** Então os dois comandos levam `--anterior` com o
JSON antigo que a Fase 0 extraiu, no mesmo caminho (troque `<nome-do-projeto>` à
mão):

```bash
python3 docs/security-audit/gerar-relatorio.py docs/security-audit/findings.json --verificar --raiz . \
  --anterior "${TMPDIR:-/tmp}/auditoria-anterior-<nome-do-projeto>.json"
python3 docs/security-audit/gerar-relatorio.py docs/security-audit/findings.json \
  --anterior "${TMPDIR:-/tmp}/auditoria-anterior-<nome-do-projeto>.json" \
  --out docs/security-audit/relatorio-auditoria-seguranca.pdf
```

No `--verificar`, reprova achado antigo sem par no JSON atual (em qualquer
status), id antigo reutilizado em outro achado, achado que segue aberto ou a
validar sem `desde` ou com `desde` mais novo que o do antigo, e todo achado antigo
que está em `risco_aceito`, `aceito_por_design` ou `falso_positivo` sem
`revisto_em` igual à `data` desta auditoria, mantido ou decidido agora. Também
reprova `auditoria_anterior` ausente ou com `data` diferente da do arquivo antigo,
e data incoerente (auditoria antiga depois da atual, `desde` no futuro). Declarar
`auditoria_anterior` e rodar sem `--anterior` reprova; com `--raiz`, rodar sem
`--anterior` quando o commit auditado já tinha o `findings.json` também, declare
você o campo ou não. Na geração, o PDF ganha o quadro "Desde a auditoria
anterior" (novos, persistem, corrigidos, reclassificados), o aviso de quantos
continuam abertos ou a validar e a idade em dias de cada um.

**Achado de segredo (A4) não copia a linha.** O `trecho` copiado com `sed -n` traz o valor
para a conversa, que é o vazamento que o achado denuncia. O achado leva `arquivo`, `linhas`
e o tipo (no título e no `por_que`), e o `trecho` é a linha cortada no valor, com a máscara
da A4 e a anotação no fim. O `--verificar` aceita porque o corte é pedaço da linha real e a
anotação `//` no fim é tolerada:

```bash
# trecho de achado de segredo: troque <linha> e <arquivo>. Linha sem segredo reconhecido
# não imprime nada e sai 1; aí o achado fica só com arquivo:linha e o tipo.
sed -n '<linha>p' <arquivo> | python3 -I -c '
import re, sys
l = open(0, encoding="utf-8", errors="replace").read().rstrip("\n")
pads = [r"(sk-(?:proj|ant|svcacct|admin)-[A-Za-z0-9_-]{16,}|[rs]k-[A-Za-z0-9_-]{16,}|[rs]k_(?:live|test)_[A-Za-z0-9]{16,}|eyJ[A-Za-z0-9._-]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|SG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{40,}|whsec_[A-Za-z0-9+/=]{16,})",
        r"(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|xapp-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|sb[ps]_[A-Za-z0-9_-]{12,}|sb_secret_[A-Za-z0-9_-]{16,}|shpat_[A-Za-z0-9_-]{12,}|npm_[A-Za-z0-9]{36,}|hf_[A-Za-z0-9]{30,})",
        r"(-----BEGIN [A-Z ]*PRIVATE KEY-----)",
        r"[A-Za-z][A-Za-z0-9+.-]*://[^:/\s@]*:((?!\$\{|\$[A-Z_][A-Z0-9_]*@)[^\s@/{][^\s@/]*)@",
        r"\$\{[A-Za-z_][A-Za-z0-9_]*:?-([^}]+)\}",
        r"(?i)(?:api[_-]?key|secret|token|passw(?:or)?d|pwd|senha|private[_-]?key)[A-Za-z0-9_]*[\x27\"]?\s*[:=>]{1,2}\s*[\x27\"]([^\x27\"\n]{8,})[\x27\"]",
        r"(?i)(?:api[_-]?key|secret|token|passw(?:or)?d|pwd|senha|private[_-]?key)[A-Za-z0-9_]*[\x27\"]?\s*[:=>]{1,2}\s*[\x27\"]?([^\x27\"\s,;]{8,})"]
achados = sorted((g.start(1), g.group(1)) for p in pads for g in re.finditer(p, l))
if not achados: sys.exit("nenhum segredo reconhecido nesta linha: o trecho não sai")
i, v = achados[0]
print(l[max(0, i - 60):i] + ("" if len(v) <= 12 else v[:4]) + "  // valor mascarado")'
```

`api_key: "sk-proj-…"` na linha 2 vira `api_key: "sk-p  // valor mascarado`. O corte fica
no primeiro valor da linha, com até 60 caracteres antes dele: num bundle minificado, a
linha inteira é o arquivo. Por isso a lista cobre tudo o que o gerador do relatório redige, e o
teste de paridade do kit reprova nos dois sentidos: chaves OpenAI (inclusive `sk-svcacct-` e
`sk-admin-`), Anthropic, Stripe, AWS, Google (`AIza`), SendGrid (`SG.`), JWT, tokens do GitHub,
Slack, GitLab, Supabase (`sbp_`, `sbs_`, `sb_secret_`), Shopify, npm (`npm_`) e Hugging Face
(`hf_`), `whsec_`, bloco de chave privada, a senha de `scheme://user:senha@`, o default
`${var:-valor}` ou `${var-valor}` e a atribuição a chave de senha ou segredo, com ou sem aspas.
Na senha de URL, só `${…}` e `$NOME` de env (maiúsculas e `_`) são referência: `$ecret` é senha.
O que ela reconhece nunca fica antes do corte, e a janela impressa sai sem segredo conhecido. Se
a lista não reconhecer um formato, ele pode sair cru nos 60 caracteres. Leia a janela antes de
colar.

O PDF imprime **"Rastreabilidade de compliance"** sozinho: cada achado acionável
é etiquetado nos controles de OWASP 2025/API/LLM/ISO/NIST/SOC2/PCI que viola,
herdando o default da sua categoria. É etiqueta sobre o achado já provado — não
muda severidade nem veredito, e não substitui certificação. Declare
`compliance` no achado quando o subtipo pede precisão (SSRF, chave de
assinatura, deputado confuso) ou o dado alcançado é pessoal (`LGPD:Art.46`).
Controle fora do formato da norma vigente aborta a geração mesmo sem
`--verificar`. Mapa, formatos e justificativas em `references/compliance-map.md`.

Sem dependência: stdlib + Chrome/Chromium já instalado (HTML → servidor HTTP
efêmero → `--print-to-pdf`). O servidor não é firula: o rodapé nativo do Chrome
é o único que sabe numerar `3/12`, e ele imprime a URL do documento — abrindo
`file://` o PDF entregue ao cliente carregaria o caminho absoluto da sua máquina.

**Verifique o PDF antes de entregar** (a regra de screenshot vale: no máximo
duas páginas rasterizadas, e só porque aqui o pixel é a evidência):

```bash
pdfinfo docs/security-audit/relatorio-auditoria-seguranca.pdf | head -3
pdftoppm -png -r 68 -f 2 -l 2 docs/security-audit/relatorio-auditoria-seguranca.pdf /tmp/pg
```

Olhe a página do resumo: rótulo de barra cortado, rosca sem legenda e tabela
transbordando são defeitos de entrega, não detalhe.

**Usou `--anterior`? Apague o arquivo antigo extraído**, depois do PDF gerado. Ele
é a lista de vulnerabilidades de um cliente: não fica sobrando na máquina nem é
reaproveitado na auditoria de outro projeto.

```bash
rm -f "${TMPDIR:-/tmp}/auditoria-anterior-<nome-do-projeto>.json"
```

## Fase 7 — Issues

Cada achado acionável vira uma issue completa (`[Segurança] <falha>`, labels
`security` + severidade, compliance e CWE, problema, evidência com
`arquivo:linha`, contraevidência e o que muda a severidade quando o achado
traz, impacto, correção, critérios de aceite verificáveis). O gerador já emite tudo entre
`--- ISSUE n ---` e `--- FIM ISSUE n ---` a partir do `findings.json`.

Lead `a_validar` **não** vira issue de segurança: vira a pergunta ao dono do
deploy, com o `plano_validacao.dono` como corpo. Nota de `hardening[]` vira
issue comum, sem label `security`, se o time quiser — o gerador não a emite.

Critério de aceite bom é executável: *"requisição com id de outro tenant devolve
404"* vale; *"corrigir o IDOR"* não vale. E quando o achado for bug de
comportamento, o critério inclui **o teste falhando no commit anterior ao fix** —
verde sozinho não prova regressão nenhuma.

**Correção que restringe mede antes o que vai cortar.** Allowlist (host, tipo de arquivo,
origem), view trocada para invoker e limite novo mudam comportamento: a `correcao` traz a
consulta ou o log do que produção usa hoje, e os `criterios_aceite` listam os ramos que
ela atinge (cada provedor, cada tipo, cada papel). Sem a medição, a issue propõe a variante
que não depende dela. A regra inteira está em `skills/baseline/references/veredito.md`,
"Antes de propor conserto que restringe".
