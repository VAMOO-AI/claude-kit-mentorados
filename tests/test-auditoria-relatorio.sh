#!/usr/bin/env bash
# O gerador de relatório da skill auditoria-seguranca produz um HTML íntegro a
# partir do findings.json de exemplo.
#
# Roda em --html-only de propósito: a etapa Chrome depende de navegador instalado
# e o que precisa de trava é o conteúdo (os números do resumo saem do JSON, os
# gráficos existem, as issues saem delimitadas). PDF quebrado por falta de Chrome
# é problema de máquina; número errado no resumo é bug do kit.
set -uo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$RAIZ/plugin/skills/auditoria-seguranca"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

falhas=0
ok()   { echo "  ok   $1"; }
falha() { echo "  FALHA $1"; falhas=$((falhas + 1)); }

echo "== gerador de relatório da auditoria-seguranca"

python3 "$SKILL/scripts/gerar-relatorio.py" \
  "$SKILL/references/exemplo-findings.json" \
  --out "$TMP/relatorio.pdf" --html-only > "$TMP/log.txt" 2>&1 \
  || { echo "  FALHA gerador saiu com erro:"; cat "$TMP/log.txt"; exit 1; }

HTML="$TMP/relatorio.html"
[ -s "$HTML" ] && ok "HTML gerado" || { falha "HTML não foi gerado"; exit 1; }

# 1. o exemplo tem 5 achados: 2 críticas, 2 altas, 1 média. O total no centro da
#    rosca é calculado, não escrito — se divergir, a contagem quebrou.
grep -q '>5</text>' "$HTML" && ok "total da rosca = 5 achados" \
  || falha "total da rosca não bate com os achados do JSON"
grep -q 'Crítica <b>2</b>' "$HTML" && ok "legenda: 2 críticas" || falha "legenda de crítica errada"
grep -q 'Alta <b>2</b>'    "$HTML" && ok "legenda: 2 altas"    || falha "legenda de alta errada"

# 2. os dois gráficos existem (rosca por severidade + barras por categoria)
[ "$(grep -c '<svg' "$HTML")" -ge 2 ] && ok "rosca e barras presentes" \
  || falha "faltou gráfico no resumo executivo"

# 3. paleta do relatório (severidade → cor), o que prova que o chip foi pintado
for cor in B91C1C EA580C D97706 059669; do
  grep -q "#$cor" "$HTML" || falha "cor #$cor ausente da paleta"
done
ok "paleta de severidade aplicada"

# 4. as issues saem delimitadas e completas — é o que a pessoa copia e cola
grep -q -- '--- ISSUE 1 ---' "$HTML" && grep -q -- '--- FIM ISSUE 1 ---' "$HTML" \
  && ok "issues delimitadas" || falha "delimitador de issue ausente"
grep -q '\[Segurança\]' "$HTML" && ok "título de issue no formato certo" \
  || falha "issue sem o prefixo [Segurança]"
grep -q 'Critérios de aceite' "$HTML" && ok "issue traz critérios de aceite" \
  || falha "issue sem critérios de aceite"

# 5. categoria não aplicável nunca some em silêncio
python3 - "$SKILL/references/exemplo-findings.json" "$TMP/na.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["categorias"][-1].update({"aplicavel": False, "nota": "Projeto sem frontend."})
json.dump(d, open(sys.argv[2], "w"))
PY
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/na.json" --out "$TMP/na.pdf" --html-only \
  > /dev/null 2>&1
grep -q 'não aplicável a esta stack' "$TMP/na.html" && ok "categoria não aplicável sai escrita" \
  || falha "categoria não aplicável sumiu do relatório"

# 6. campo obrigatório ausente falha alto, não gera relatório pela metade
echo '{"projeto":"x","data":"01/01/2026"}' > "$TMP/incompleto.json"
if python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/incompleto.json" \
     --out "$TMP/i.pdf" --html-only > /dev/null 2>&1; then
  falha "JSON sem 'categorias' gerou relatório em vez de falhar"
else
  ok "JSON incompleto é recusado"
fi

# 7. o veredito é derivado dos achados e aparece no relatório e na saída do comando.
#    O exemplo tem uma crítica lida com confiança 0,85 -> BLOQUEADO.
grep -q 'BLOQUEADO' "$TMP/log.txt" && ok "veredito impresso no stdout" \
  || falha "gerador não imprimiu o veredito"
grep -q 'Veredito da auditoria' "$HTML" && grep -qi '>Bloqueado<' "$HTML" \
  && ok "veredito no resumo executivo" || falha "bloco de veredito ausente do HTML"

# 8. o teto de confiança do nível de evidência vence a declaração. Este é o
#    invariante central: convicção declarada não promove evidência fraca.
gerar_variante() {  # $1=script python  $2=nome
  python3 - "$SKILL/references/exemplo-findings.json" "$TMP/$2.json" <<PY
import json, sys
d = json.load(open(sys.argv[1]))
$1
json.dump(d, open(sys.argv[2], "w"))
PY
  python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/$2.json" --out "$TMP/$2.pdf" \
    --html-only > "$TMP/$2.log" 2>&1
}

gerar_variante 'for a in d["achados"]:
    a["evidencia"], a["confianca"] = "padrao", 0.99' teto
if grep -q '>0,99<' "$TMP/teto.html"; then
  falha "confiança declarada furou o teto do nível de evidência"
else
  grep -q '>0,60<' "$TMP/teto.html" && ok "teto de confiança do nível aplicado (0,99 -> 0,60)" \
    || falha "teto não aplicado: 0,60 não apareceu na tabela"
fi

# 9. sem confiança declarada, 'padrao' vale 0,45: abaixo do limiar da crítica.
#    O veredito não bloqueia (não há leitura que sustente) e também não libera --
#    crítica não confirmada é motivo para ir confirmar, não para encerrar.
gerar_variante 'for a in d["achados"]:
    a["evidencia"] = "padrao"
    a.pop("confianca", None)' naoconf
grep -q 'REVISAR' "$TMP/naoconf.log" && ok "crítica não confirmada vai para REVISAR" \
  || falha "crítica só com padrão não deveria bloquear nem liberar"
grep -q 'LIBERADO' "$TMP/naoconf.log" && falha "crítica não confirmada saiu LIBERADO" \
  || ok "crítica não confirmada não é liberada"

# 10. achado não acionável sai do cálculo, mas continua visível com selo e motivo.
#     (a hipótese a_validar F6 é crítica potencial: segura o veredito em REVISAR,
#     nunca em LIBERADO — ver caso 17)
gerar_variante 'for a in d["achados"]:
    if a.get("status") != "a_validar":
        a["status"], a["motivo"] = "risco_aceito", "Decisão do CTO em 02/09/2026: corrige no Q4."' aceito
grep -q 'BLOQUEADO' "$TMP/aceito.log" && falha "achado não acionável ainda pesa no veredito" \
  || ok "risco aceito sai do cálculo do veredito"
grep -q 'Risco aceito' "$TMP/aceito.html" && ok "achado suprimido continua no relatório" \
  || falha "achado não acionável sumiu do relatório"
grep -q 'Motivo do status' "$TMP/aceito.html" && ok "motivo do status aparece no achado" \
  || falha "motivo do risco aceito não foi impresso"

# 10b. tirar do veredito sem justificativa escrita é recusado: é assim que a mesma
#      discussão volta na auditoria seguinte
gerar_variante 'd["achados"][0]["status"] = "falso_positivo"' semmotivo
if [ -s "$TMP/semmotivo.html" ]; then
  falha "falso_positivo sem motivo foi aceito em silêncio"
else
  grep -q "exige 'motivo'" "$TMP/semmotivo.log" && ok "status sem motivo é recusado" \
    || falha "recusa sem a mensagem do motivo"
fi

# 11. ferramenta que não rodou vira aviso de superfície não medida
gerar_variante 'd["ferramentas"].append({"nome": "trivy", "estado": "nao_instalado"})' semtool
grep -q 'Superfície não medida' "$TMP/semtool.html" && ok "ferramenta ausente vira aviso no PDF" \
  || falha "ferramenta não instalada não gerou aviso"
grep -q 'ATENCAO' "$TMP/semtool.log" && ok "ferramenta ausente avisada no stdout" \
  || falha "stdout silencioso sobre superfície não medida"

# 12. segredo no trecho é mascarado antes de virar PDF e issue
gerar_variante 'd["achados"][0]["trecho"] = "const k = \"sk-proj-AbCdEf0123456789XyZq\";"
d["issues"][0]["achados"] = ["F1"]' segredo
grep -q 'sk-proj-AbCdEf0123456789XyZq' "$TMP/segredo.html" \
  && falha "segredo foi para o relatório sem máscara" \
  || ok "segredo mascarado no trecho"
[ "$(grep -c 'chave de projeto OpenAI redigida' "$TMP/segredo.html")" -ge 2 ] \
  && ok "máscara vale também no corpo da issue" \
  || falha "issue saiu sem a máscara (o GitHub é mais público que o PDF)"

# 12c. cada tipo de chave, no trecho e no markdown da issue (que não tem escotilha):
#      nenhum valor inteiro sai. Antes a redação só casava sk-/rk- com hífen, e as
#      chaves da Stripe (sk_live_, sk_test_, rk_live_, rk_test_) iam inteiras para o PDF.
#      A máscara segue a da A4: 4 caracteres + "…", e o tipo num rótulo separado.
#      Chaves montadas por concatenação: o prefixo inteiro num literal é o que a push
#      protection do GitHub reconhece.
rep() { printf "$1%.0s" $(seq 1 "$2"); }
export CH_SKP="sk-""proj-FALSO$(rep b 30)" CH_SKA="sk-""ant-api03-FALSO$(rep f 40)" \
       CH_SKL="sk_""live_FALSO$(rep c 24)" CH_SKT="sk_""test_FALSO$(rep d 24)" \
       CH_RKL="rk_""live_FALSO$(rep e 24)" CH_RKT="rk_""test_FALSO$(rep g 24)" \
       CH_SK="sk-FALSO$(rep a 30)" CH_WHS="wh""sec_FALSO$(rep h 24)" \
       CH_BSK="sk_""live_FALSO$(rep i 24)" CH_XSK="sk_""live_FALSO$(rep j 24)" \
       CH_URL="SenhaDaUrlFALSO$(rep k 6)" \
       CH_GHP="gh""p_FALSO$(rep l 31)" CH_GPAT="github""_pat_FALSO$(rep m 30)" \
       CH_XOXA="xo""xa-FALSO$(rep n 20)" CH_XOXR="xo""xr-FALSO$(rep o 20)" \
       CH_XOXS="xo""xs-FALSO$(rep p 20)" CH_BGH="gh""p_FALSO$(rep q 31)" \
       CH_XGH="gh""o_FALSO$(rep r 31)" CH_TGH="gh""p_FALSO$(rep s 31)" \
       CH_DEF="senhaFALSO$(rep t 6)" CH_DEFC="FALSOc12" \
       CH_ATD="minha.senha.x" CH_ATP="abc(123)" CH_NDEF="valor13caract" \
       CH_AWS="wJalrFALSO$(rep v 30)" \
       CH_SBS="sb_""secret_FALSO$(rep w 30)" CH_NPM="np""m_FALSO$(rep x 31)" \
       CH_HF="h""f_FALSO$(rep y 30)" CH_AIZA="AI""zaSyFALSO$(rep z 28)" \
       CH_SG="S""G.FALSO$(rep A 17).FALSO$(rep B 38)" CH_SVC="sk-""svcacct-FALSO$(rep C 30)" \
       CH_ADM="sk-""admin-FALSO$(rep D 30)" CH_BSVC="sk-""svcacct-FALSO$(rep E 30)" \
       CH_URLD="\$ecretFALSO$(rep F 6)" CH_DLOW="DefaultFALSO$(rep G 6)" CH_DNC="OutraFALSO$(rep H 6)" CH_DLNC="SemDoisFALSO$(rep L 6)" \
       CH_LIT1="LiteralFALSO$(rep I 6)" CH_LIT2="LiteralFALSO$(rep J 6)"
# CH_BSK e CH_XSK entram colados em "Bearer%20" e "x_": antes o \b antes de sk|rk não
# via fronteira ali (0 e _ são caractere de palavra) e a chave saía inteira. CH_URL é a senha de
# postgres://u:<senha>@h, que nenhum padrão cobria. Antes o mesmo \b valia para gh*_, e
# github_pat_ e xox[ars]- não tinham padrão: CH_GPAT, CH_XOX* e os gh colados saíam inteiros.
CHAVES="CH_SKP CH_SKA CH_SKL CH_SKT CH_RKL CH_RKT CH_SK CH_WHS CH_BSK CH_XSK CH_URL
        CH_GHP CH_GPAT CH_XOXA CH_XOXR CH_XOXS CH_BGH CH_XGH CH_TGH CH_DEF CH_DEFC CH_ATD CH_ATP CH_NDEF CH_AWS
        CH_SBS CH_NPM CH_HF CH_AIZA CH_SG CH_SVC CH_ADM CH_BSVC CH_URLD CH_DLOW CH_DNC CH_DLNC CH_LIT1 CH_LIT2"
# Antes: sb_secret_ (Supabase novo), npm_, hf_, AIza (Google, 39 caracteres) e SG. (SendGrid,
# SG.<22>.<43>) não tinham padrão; sk-svcacct-/sk-admin- saíam como "chave sk-" genérica e, colados
# em Bearer%20, inteiros. CH_URLD é a senha de URL que começa com $ sem ser $NOME de env nem ${…}:
# as duas pontas isentavam qualquer $. CH_DLOW e CH_DNC são o default com nome minúsculo
# (${db_pass:-…}) e sem os dois-pontos (${PW-…}, ${lower_pw-…}). CH_LIT1/CH_LIT2 são o literal depois da } interna:
# ${A:-${B}Lit…} saía inteiro, e ${A:-${B:-x}Lit…} mascarava o x e deixava o Lit.
# CH_NDEF é o literal do default interno de ${A:-${B:-…}}: a referência pura fica intacta, o
# literal leva a máscara da A4. CH_AWS: a palavra-chave com sufixo no nome
# (AWS_SECRET_ACCESS_KEY) não casava, porque o [:=] tinha de vir logo depois de SECRET.
# CH_ATD e CH_ATP são atribuição sem aspas com ., $, ( ou { no valor: antes o _ATRIB_NUA
# excluía esses caracteres (para não mascarar req.body.password) e a senha saía em claro.
# CH_DEF e CH_DEFC são o default genérico do compose (${VAR:-valor}), que antes saía em
# claro como evidência. Agora segue a máscara da A4: acima de 12 caracteres, 4 + "…"; até 12, "…".
# Linhas que ficam intactas: referência em vez de valor (req., process.env, ${VAR}, default que
# é outra variável) e identificador comum que contém um prefixo de token sem \b.
export INTACTAS='password = req.body.password
SECRET=${OUTRA}
token: process.env.TOKEN
API_TOKEN: ${API_TOKEN:-${VAULT_TOKEN}}
JWT_SECRET: ${JWT_SECRET:-${FALLBACK_SECRET}}
fetch_sbp_connection_pool_settings()
load_sbs_credentials_from_vault_cache()
refresh_shpat_token_cache_for_store()
validate_github_pat_format_before_saving()
gitlab-gl''pat-rotation-interval-days
slack-xapp-socket-mode-handler
taskxoxb-queue-handler
DB=postgres://u:$DB_PASS@h/db
DB=postgres://u:${DB_PASS}@h/db
X: ${A:-${B:-${C}}}'
python3 - "$SKILL/references/exemplo-findings.json" "$TMP/chaves.json" <<'PY'
import json, os, sys
INTACTAS = os.environ["INTACTAS"].split("\n")
d = json.load(open(sys.argv[1]))
nomes = "CH_SKP CH_SKA CH_SKL CH_SKT CH_RKL CH_RKT CH_SK CH_WHS CH_GHP CH_GPAT CH_XOXA CH_XOXR CH_XOXS".split()
linhas = [f'const k{i} = "{os.environ[n]}";' for i, n in enumerate(nomes)]
linhas.append(f'api_key = "{os.environ["CH_SKL"]}"')
linhas.append(f'const h = "Bearer%20{os.environ["CH_BSK"]}";')
linhas.append(f'const x = "x_{os.environ["CH_XSK"]}";')
linhas.append(f'DATABASE_URL=postgres://u:{os.environ["CH_URL"]}@h/db')
linhas.append('const t = "risk-assessment-framework-v2";')
linhas.append(f'const g = "Bearer%20{os.environ["CH_BGH"]}";')
linhas.append(f'const y = "x_{os.environ["CH_XGH"]}";')
linhas.append(f'token = "{os.environ["CH_TGH"]}"')
linhas.append('const n = laughs_counter_total_value;')
linhas.append(f'DB_PASSWORD: ${{DB_PASSWORD:-{os.environ["CH_DEF"]}}}')
linhas.append(f'API_TOKEN: ${{API_TOKEN:-{os.environ["CH_DEFC"]}}}')
linhas.append(f'DB_PASSWORD={os.environ["CH_ATD"]}')
linhas.append(f'pwd={os.environ["CH_ATP"]}')
linhas.append(f'X: ${{A:-${{B:-{os.environ["CH_NDEF"]}}}}}')
linhas.append(f'AWS_SECRET_ACCESS_KEY={os.environ["CH_AWS"]}')
for i, n in enumerate("CH_SBS CH_NPM CH_HF CH_AIZA CH_SG CH_SVC CH_ADM".split()):
    linhas.append(f'const n{i} = "{os.environ[n]}";')
linhas.append(f'const b = "Bearer%20{os.environ["CH_BSVC"]}";')
linhas.append(f'u="postgres://u:{os.environ["CH_URLD"]}@h2/d"')
linhas.append(f'x=${{db_pass:-{os.environ["CH_DLOW"]}}} y=${{PW-{os.environ["CH_DNC"]}}} z=${{lower_pw-{os.environ["CH_DLNC"]}}}')
linhas.append(f'L1: ${{A:-${{B}}{os.environ["CH_LIT1"]}}}')
linhas.append(f'L2: ${{A:-${{B:-curto}}{os.environ["CH_LIT2"]}}}')
linhas += INTACTAS
d["achados"][0]["trecho"] = "\n".join(linhas)
d["issues"][0]["achados"] = ["F1"]
d["issues"][1]["markdown"] = "## Problema\n\n```\n" + "\n".join(linhas) + "\n```"
json.dump(d, open(sys.argv[2], "w"))
PY
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/chaves.json" --out "$TMP/chaves.pdf" \
  --html-only > "$TMP/chaves.log" 2>&1 || { falha "gerador falhou com as chaves"; cat "$TMP/chaves.log"; }
vazou=""
for n in $CHAVES; do grep -qF "${!n}" "$TMP/chaves.html" && vazou="$vazou ${!n:0:8}"; done
[ -z "$vazou" ] && ok "nenhuma chave sai inteira no HTML (trecho e markdown da issue)" \
  || falha "chave inteira no relatório:$vazou"
for rot in 'sk-p… [chave de projeto OpenAI redigida]' 'sk-a… [chave Anthropic redigida]' \
           'sk_l… [chave Stripe sk_live_ redigida]' 'sk_t… [chave Stripe sk_test_ redigida]' \
           'rk_l… [chave Stripe rk_live_ redigida]' 'rk_t… [chave Stripe rk_test_ redigida]' \
           'sk-F… [chave sk- redigida]' 'whse… [chave de webhook Stripe redigida]' \
           'Bearer%20sk_l… [chave Stripe sk_live_ redigida]' 'x_sk_l… [chave Stripe sk_live_ redigida]' \
           'postgres://u:[SEGREDO REDIGIDO]@h/db' \
           'ghp_… [token do GitHub redigido]' 'gith… [token do GitHub redigido]' \
           'xoxa… [token do Slack redigido]' 'xoxr… [token do Slack redigido]' \
           'xoxs… [token do Slack redigido]' 'Bearer%20ghp_… [token do GitHub redigido]' \
           'x_gho_… [token do GitHub redigido]' \
           'DB_PASSWORD: ${DB_PASSWORD:-senh…}' 'API_TOKEN: ${API_TOKEN:-…}' \
           'sb_s… [token do Supabase redigido]' 'npm_… [token do npm redigido]' \
           'hf_F… [token do Hugging Face redigido]' 'AIza… [chave de API do Google redigida]' \
           'SG.F… [chave SendGrid redigida]' 'sk-s… [chave de conta de serviço OpenAI redigida]' \
           'sk-a… [chave admin OpenAI redigida]' 'Bearer%20sk-s… [chave de conta de serviço OpenAI redigida]' \
           'postgres://u:[SEGREDO REDIGIDO]@h2/d' 'x=${db_pass:-Defa…} y=${PW-Outr…} z=${lower_pw-SemD…}' \
           'L1: ${A:-${B}Lite…}' 'L2: ${A:-${B:-…}Lite…}'; do
  [ "$(grep -cF "$rot" "$TMP/chaves.html")" -ge 2 ] && ok "4 caracteres + tipo: $rot" \
    || falha "rótulo ausente do trecho ou da issue: $rot"
done
grep -qF 'api_key = &quot;sk_l… [chave Stripe sk_live_ redigida]&quot;' "$TMP/chaves.html" \
  && ok "atribuição com chave mantém o rótulo do tipo" \
  || falha "a redação da atribuição engoliu o rótulo do tipo"
grep -qF 'token = &quot;ghp_… [token do GitHub redigido]&quot;' "$TMP/chaves.html" \
  && ok "atribuição com token mantém o rótulo do tipo" \
  || falha "a redação da atribuição engoliu o rótulo do token"
for rot in 'DB_PASSWORD=[SEGREDO REDIGIDO]' 'pwd=[SEGREDO REDIGIDO]' \
           'AWS_SECRET_ACCESS_KEY=[SEGREDO REDIGIDO]' 'X: ${A:-${B:-valo…}}'; do
  [ "$(grep -cF "$rot" "$TMP/chaves.html")" -ge 2 ] && ok "atribuição sem aspas mascarada: $rot" \
    || falha "atribuição sem aspas saiu sem máscara no trecho ou na issue: $rot"
done
while IFS= read -r linha; do
  esc="$(printf '%s' "$linha" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
  [ "$(grep -cF -- "$esc" "$TMP/chaves.html")" -ge 2 ] && ok "intacta no trecho e na issue: $linha" \
    || falha "redigida (ou ausente) no trecho ou na issue: $linha"
done <<< "$INTACTAS"
grep -qF 'laughs_counter_total_value' "$TMP/chaves.html" \
  && ok "gh sem \\b não morde identificador snake_case (laughs_counter…)" \
  || falha "o padrão gh*_ redigiu laughs_counter_total_value"
# o marcador vem logo depois do prefixo: se ele aparece, sobrou valor além dos 4 caracteres
grep -q 'FALSO' "$TMP/chaves.html" && falha "sobra de valor no HTML: $(grep -o '[A-Za-z0-9_%-]*FALSO[A-Za-z0-9]*' "$TMP/chaves.html" | sort -u | tr '\n' ' ')" \
  || ok "nenhum resto de valor (FALSO) no HTML"
grep -qF 'risk-assessment-framework-v2' "$TMP/chaves.html" && ok "sk- genérico mantém a fronteira: risk-… não é chave" \
  || falha "o sk- genérico redigiu risk-assessment-framework-v2"
# O PDF de verdade, quando a máquina tem Chrome e pdftotext (o CI não tem): texto extraído.
if python3 -B -c 'import sys; import importlib.util as u
s = u.spec_from_file_location("g", sys.argv[1] + "/gerar-relatorio.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if m.achar_chrome() else 1)' "$SKILL/scripts" 2>/dev/null && command -v pdftotext >/dev/null; then
  python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/chaves.json" --out "$TMP/chaves.pdf" > "$TMP/chaves-pdf.log" 2>&1 \
    && pdftotext "$TMP/chaves.pdf" "$TMP/chaves.txt" \
    || falha "PDF com as chaves não foi gerado"
  vazou=""
  for n in $CHAVES; do grep -qF "${!n}" "$TMP/chaves.txt" && vazou="$vazou ${!n:0:8}"; done
  [ -s "$TMP/chaves.txt" ] && [ -z "$vazou" ] && ok "nenhuma chave sai inteira no texto do PDF" \
    || falha "chave inteira no PDF (ou PDF vazio):$vazou"
  # o pdftotext quebra linha longa, e o grep do valor inteiro passaria com vazamento
  grep -q 'FALSO' "$TMP/chaves.txt" && falha "sobra de valor no texto do PDF" \
    || ok "nenhum resto de valor (FALSO) no texto do PDF"
  intacta_pdf=""
  while IFS= read -r linha; do grep -qF -- "$linha" "$TMP/chaves.txt" || intacta_pdf="$intacta_pdf | $linha"; done <<< "$INTACTAS"
  [ -z "$intacta_pdf" ] && ok "linhas de referência e identificadores intactos no texto do PDF" \
    || falha "redigido (ou quebrado) no texto do PDF:$intacta_pdf"
else
  echo "  pulado PDF real: sem Chrome ou pdftotext nesta máquina (o HTML acima é a fonte do PDF)"
fi

# 12h. default de compose: a chave da Stripe escrita como default sai mascarada (o gerador
#      trata o default inteiro como literal e o rótulo do tipo não sobra: fica 4 + "…"), e o
#      default genérico ${VAR:-valor} também, com a régua da A4 (até 12 caracteres só "…",
#      acima os 4 primeiros + "…"), no trecho e no markdown da issue. O arquivo:linha continua
#      como evidência. Referência (${A:-${B}}) não é valor e fica.
python3 - "$SKILL/references/exemplo-findings.json" "$TMP/default.json" <<'PYC'
import json, os, sys
d = json.load(open(sys.argv[1]))
linhas = ("      STRIPE_KEY: ${STRIPE_KEY:-" + os.environ["CH_SKL"] + "}\n"
          "      DB_PASSWORD: ${DB_PASSWORD:-senhaQualquer1}\n"
          "      CURTA: ${CURTA:-s3nha12}\n"
          "      REF: ${REF:-${OUTRA}}")
d["achados"][0]["trecho"] = linhas
d["issues"][0]["achados"] = [d["achados"][0]["id"]]
d["issues"][1]["markdown"] = "```\n" + linhas + "\n```"
json.dump(d, open(sys.argv[2], "w"))
PYC
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/default.json" --out "$TMP/default.pdf" \
  --html-only > "$TMP/default.log" 2>&1 || { falha "gerador falhou com o default"; cat "$TMP/default.log"; }
grep -qF "$CH_SKL" "$TMP/default.html" && falha "chave da Stripe no default saiu inteira" \
  || ok "chave da Stripe escrita como default sai mascarada"
[ "$(grep -cF 'STRIPE_KEY:-sk_l…}' "$TMP/default.html")" -ge 2 ] \
  && ok "o default da Stripe sai com 4 caracteres no trecho e na issue" || falha "default da Stripe sem a régua da A4"
grep -qF 'senhaQualquer1' "$TMP/default.html" && falha "default genérico saiu inteiro" \
  || ok "default genérico não sai inteiro (trecho e issue)"
[ "$(grep -cF 'DB_PASSWORD:-senh…}' "$TMP/default.html")" -ge 2 ] \
  && ok "default genérico de 14 caracteres: 4 + … no trecho e na issue" || falha "default genérico sem a régua da A4"
grep -qF 's3nha12' "$TMP/default.html" && falha "default curto saiu inteiro" || ok "default curto não sai"
[ "$(grep -cF 'CURTA:-…}' "$TMP/default.html")" -ge 2 ] && ok "default de até 12 caracteres: só …" \
  || falha "default curto sem a régua da A4"
[ "$(grep -cF 'REF:-${OUTRA}}' "$TMP/default.html")" -ge 2 ] && ok "referência no default fica como está" \
  || falha "a redação mexeu na referência \${OUTRA}"
# a escotilha vale só para o trecho: o markdown da issue é mascarado mesmo assim
python3 - "$TMP/default.json" "$TMP/default-esc.json" <<'PYC'
import json, sys
d = json.load(open(sys.argv[1]))
d["achados"][0]["redacao"] = False
json.dump(d, open(sys.argv[2], "w"))
PYC
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/default-esc.json" --out "$TMP/default-esc.pdf" \
  --html-only > "$TMP/default-esc.log" 2>&1 || falha "gerador falhou com a escotilha"
n_esc="$(grep -cF 'senhaQualquer1' "$TMP/default-esc.html")"; n_md="$(grep -cF 'DB_PASSWORD:-senh…}' "$TMP/default-esc.html")"
[ "$n_esc" -ge 1 ] && [ "$n_md" -ge 1 ] && ok "redacao: false preserva o default no trecho, e o markdown continua mascarado" \
  || falha "escotilha: trecho com o valor $n_esc vez(es), markdown mascarado $n_md vez(es)"

# Fatia o relatório por destino: "fora" é tudo menos as issues (o trecho do achado está ali),
# "issue1", "issue2"... é o corpo entre os delimitadores. O achado com "redacao": false mostra o
# valor no trecho de propósito, então contar no HTML inteiro não separa escotilha de vazamento.
destinos() {  # $1=arquivo (HTML ou texto do PDF)  $2=literal  → "fora=N issue1=N ..."
  python3 - "$1" "$2" <<'PYD'
import re, sys
t = open(sys.argv[1], encoding="utf-8", errors="replace").read()
blocos = re.findall(r"--- ISSUE (\d+) ---(.*?)--- FIM ISSUE \1 ---", t, re.S)
fora = re.sub(r"--- ISSUE (\d+) ---.*?--- FIM ISSUE \1 ---", "", t, flags=re.S)
print(" ".join([f"fora={fora.count(sys.argv[2])}"] + [f"issue{i}={b.count(sys.argv[2])}" for i, b in blocos]))
PYD
}

# 12i. default aninhado: ${A:-${B:-valor}} saía inteiro no trecho, na issue automática e no
#      markdown da issue, porque o valor começava com "$" e o default interno nunca era visitado.
#      Só a referência pura (${A:-${B}}, ${A:-${B:-${C}}}) fica como está.
export CH_NEST1="Aninhado""FALSO""12345" CH_NEST2="Fundo""FALSO""senha678"
python3 - "$SKILL/references/exemplo-findings.json" "$TMP/aninhado.json" <<'PYC'
import json, os, sys
d = json.load(open(sys.argv[1]))
e = os.environ
linhas = ("X: ${A:-${B:-" + e["CH_NEST1"] + "}}\n"
          "Y: ${A:-${B:-${C:-" + e["CH_NEST2"] + "}}}\n"
          "R1: ${A:-${B}}\n"
          "R2: ${A:-${B:-${C}}}")
d["achados"][0]["trecho"] = linhas
d["issues"][0]["achados"] = [d["achados"][0]["id"]]
d["issues"][0].pop("markdown", None)
d["issues"][1]["markdown"] = "```\n" + linhas + "\n```"
json.dump(d, open(sys.argv[2], "w"))
PYC
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/aninhado.json" --out "$TMP/aninhado.pdf" \
  --html-only > "$TMP/aninhado.log" 2>&1 || { falha "gerador falhou com o default aninhado"; cat "$TMP/aninhado.log"; }
for n in CH_NEST1 CH_NEST2; do
  d="$(destinos "$TMP/aninhado.html" "${!n}")"
  [ "$d" = "fora=0 issue1=0 issue2=0 issue3=0" ] && ok "default aninhado: $n não sai no trecho nem nas issues" \
    || falha "default aninhado: $n inteiro ($d)"
done
for alvo in 'X: ${A:-${B:-Anin…}}' 'Y: ${A:-${B:-${C:-Fund…}}}' 'R1: ${A:-${B}}' 'R2: ${A:-${B:-${C}}}'; do
  d="$(destinos "$TMP/aninhado.html" "$alvo")"
  case "$d" in fora=[1-9]*' issue1='[1-9]*' issue2='[1-9]*) ok "trecho, issue automática e markdown: $alvo" ;;
    *) falha "esperado nos três destinos: $alvo ($d)" ;; esac
done

# 12j. a escotilha "redacao": false vale só para o trecho do PDF. A issue automática usava o
#      mesmo trecho_redigido, e o corpo saía cru no GitHub e na seção "Issues para o GitHub".
export CH_ESC_SKL="sk_""live_FALSO$(rep n 24)" CH_ESC_DEF="senha""Escotilha""F2x9"
python3 - "$SKILL/references/exemplo-findings.json" "$TMP/esc-issue.json" <<'PYC'
import json, os, sys
d = json.load(open(sys.argv[1]))
e = os.environ
a = d["achados"][0]
a["trecho"] = ("const s = \"" + e["CH_ESC_SKL"] + "\";\n"
               "DB_PASSWORD: ${DB_PASSWORD:-" + e["CH_ESC_DEF"] + "}\n"
               "X: ${A:-${B:-" + e["CH_NEST1"] + "}}")
a["redacao"] = False
d["issues"][0]["achados"] = [a["id"]]
d["issues"][0].pop("markdown", None)
json.dump(d, open(sys.argv[2], "w"))
PYC
python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/esc-issue.json" --out "$TMP/esc-issue.pdf" \
  --html-only > "$TMP/esc-issue.log" 2>&1 || { falha "gerador falhou com a escotilha na issue"; cat "$TMP/esc-issue.log"; }
for n in CH_ESC_SKL CH_ESC_DEF CH_NEST1; do
  d="$(destinos "$TMP/esc-issue.html" "${!n}")"
  case "$d" in fora=[1-9]*' issue1=0 issue2=0 issue3=0') ok "redacao: false: $n no trecho, fora de toda issue" ;;
    *) falha "redacao: false: $n ($d; esperado no trecho e em nenhuma issue)" ;; esac
done
d="$(destinos "$TMP/esc-issue.html" 'sk_l… [chave Stripe sk_live_ redigida]')"
case "$d" in *' issue1='[1-9]*) ok "issue automática de achado com escotilha sai mascarada" ;;
  *) falha "issue automática sem a máscara ($d)" ;; esac
d="$(destinos "$HTML" 'supersecret-change-me')"
case "$d" in fora=[1-9]*' issue1=0 issue2=0 issue3=0') ok "exemplo: F3 com escotilha no trecho e mascarado na issue 3" ;;
  *) falha "exemplo: default do F3 ($d)" ;; esac

# O PDF de verdade dos casos 12i e 12j, quando a máquina tem Chrome e pdftotext: o que vem
# depois de "Issues para o GitHub" não traz valor nenhum; antes, o trecho com a escotilha traz,
# e o aninhado sem escotilha não.
if python3 -B -c 'import sys; import importlib.util as u
s = u.spec_from_file_location("g", sys.argv[1] + "/gerar-relatorio.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if m.achar_chrome() else 1)' "$SKILL/scripts" 2>/dev/null && command -v pdftotext >/dev/null; then
  for caso in aninhado esc-issue; do
    python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/$caso.json" --out "$TMP/$caso-real.pdf" > /dev/null 2>&1 \
      && pdftotext "$TMP/$caso-real.pdf" "$TMP/$caso.txt" || falha "PDF $caso não foi gerado"
  done
  pdf_issues() { python3 -c 'import sys; t = open(sys.argv[1]).read(); i = t.find("Issues para o GitHub"); print(t[i:] if i >= 0 else "SEM SECAO")' "$1"; }
  vazou=""
  for n in CH_NEST1 CH_NEST2; do grep -qF "${!n}" "$TMP/aninhado.txt" && vazou="$vazou $n"; done
  for n in CH_ESC_SKL CH_ESC_DEF CH_NEST1; do
    case "$(pdf_issues "$TMP/esc-issue.txt")" in *"${!n}"*|"SEM SECAO") vazou="$vazou $n(issue)";; esac
  done
  [ -s "$TMP/aninhado.txt" ] && [ -s "$TMP/esc-issue.txt" ] && [ -z "$vazou" ] \
    && ok "PDF: default aninhado e issue de achado com escotilha saem mascarados" \
    || falha "PDF: valor inteiro:$vazou"
  grep -qF "$CH_ESC_DEF" "$TMP/esc-issue.txt" && ok "PDF: a escotilha continua valendo no trecho" \
    || falha "PDF: a escotilha sumiu do trecho"
else
  echo "  pulado PDF real dos casos 12i e 12j: sem Chrome ou pdftotext nesta máquina"
fi

# 12d. paridade com a Fase 6: todo formato que a lista `pads` da Fase 6 reconhece sai
#      redigido do gerador. As amostras saem da própria lista, no comprimento mínimo de cada
#      alternativa, soltas e coladas em "Bearer%20" e "x_" (menos o sk- genérico, que mantém a
#      fronteira). Padrão novo na Fase 6 sem par no gerador, ou sem caso aqui, reprova.
#      A Fase 6 mora em references/fase-6-7-relatorio-issues.md, e o SKILL.md aponta para ela.
F6MD="$SKILL/references/fase-6-7-relatorio-issues.md"
grep -qF "](references/fase-6-7-relatorio-issues.md)" "$SKILL/SKILL.md" \
  && ok "SKILL.md aponta para a Fase 6 em references/fase-6-7-relatorio-issues.md" \
  || falha "SKILL.md sem ponteiro para references/fase-6-7-relatorio-issues.md"
paridade="$(python3 - "$F6MD" "$SKILL/references/exemplo-findings.json" \
  "$SKILL/scripts/gerar-relatorio.py" "$TMP" <<'PY'
import ast, json, re, subprocess, sys
try:
    from re import _parser as sp, _constants as sc
except ImportError:
    import sre_parse as sp, sre_constants as sc

skill_md, exemplo, gerador, tmp = sys.argv[1:5]
m = re.search(r"^pads = (\[.*?\])\n", open(skill_md, encoding="utf-8").read(), re.S | re.M)
if not m:
    print("  FALHA lista pads da Fase 6 não encontrada em", skill_md); sys.exit(1)
pads = ast.literal_eval(m.group(1))

def classe(itens):
    out = []
    for op, av in itens:
        if op == sc.LITERAL: out.append(chr(av))
        elif op == sc.RANGE: out += [chr(c) for c in range(av[0], av[1] + 1)]
        else: raise ValueError(f"classe sem expansão ({op})")
    return out

contador = iter(range(10 ** 6))
def corpo(cs, n):
    """Corpo no comprimento mínimo, com marcador e etiqueta únicos: o vazamento de uma
    amostra não se confunde com o de outra que tenha o mesmo prefixo de corpo."""
    al = [c for c in cs if c.isalnum()]
    marca = next((mk for mk in ("FALSO", "falso", "0000") if set(mk) <= set(cs)), "")
    k = next(contador)
    v = marca + al[k % len(al)] + al[k // len(al) % len(al)]
    return v + al[0] * max(0, n - len(v))

corpos = []
def expandir(seq):
    """Todas as formas: classe pequena e (?:a|b) do prefixo abertas; o corpo fica marcado
    e só vira texto em materializar(), um por amostra."""
    formas = [""]
    for op, av in seq:
        if op == sc.LITERAL: ops = [chr(av)]
        elif op == sc.IN: ops = classe(av)
        elif op == sc.SUBPATTERN: ops = expandir(av[-1])
        elif op == sc.BRANCH: ops = [f for ramo in av[1] for f in expandir(ramo)]
        elif op == sc.MAX_REPEAT and av[:2] == (0, 1): ops = [""] + expandir(av[2])
        elif op == sc.MAX_REPEAT and av[0] >= 8 and len(av[2]) == 1 and av[2][0][0] == sc.IN:
            corpos.append((classe(av[2][0][1]), av[0]))
            ops = [f"\0{len(corpos) - 1}\0"]
        else: raise ValueError(f"operador sem expansão ({op})")
        formas = [f + o for f in formas for o in ops]
    return formas

def materializar(forma):
    return re.sub("\0(\\d+)\0", lambda g: corpo(*corpos[int(g.group(1))]), forma)

def alternativas(p):
    """Divide '(a|b|c)' no nível zero, sem quebrar dentro de [...] nem de (?:...)."""
    p, partes, prof, cls, atual = p[1:-1], [], 0, False, ""
    for i, c in enumerate(p):
        esc = i > 0 and p[i - 1] == "\\"
        if c == "[" and not esc: cls = True
        elif c == "]" and not esc: cls = False
        elif not cls and not esc and c == "(": prof += 1
        elif not cls and not esc and c == ")": prof -= 1
        if c == "|" and prof == 0 and not cls:
            partes.append(atual); atual = ""
        else:
            atual += c
    return partes + [atual]

# As entradas que não são lista de prefixos, pelo texto exato: mudou alguma, o caso daqui
# tem de mudar junto.
URL = r"[A-Za-z][A-Za-z0-9+.-]*://[^:/\s@]*:((?!\$\{|\$[A-Z_][A-Z0-9_]*@)[^\s@/{][^\s@/]*)@"
DEFAULT = r"\$\{[A-Za-z_][A-Za-z0-9_]*:?-([^}]+)\}"
CHAVE_PRIVADA = r"(-----BEGIN [A-Z ]*PRIVATE KEY-----)"
_KW = (r"(?i)(?:api[_-]?key|secret|token|passw(?:or)?d|pwd|senha|private[_-]?key)"
       r"[A-Za-z0-9_]*[\x27\"]?\s*[:=>]{1,2}\s*")
ATRIB_ASPAS = _KW + r"[\x27\"]([^\x27\"\n]{8,})[\x27\"]"
ATRIB = _KW + r"[\x27\"]?([^\x27\"\s,;]{8,})"
casos, falhas = [], []   # casos: (linha de código, valor que não pode sair)
for p in pads:
    if p == DEFAULT:
        for v in ("FALSOdefault" + "w" * 8, "FALSOc12"):   # acima e abaixo dos 12
            casos.append((f"JWT_SECRET: ${{JWT_SECRET:-{v}}}", v))
        v = "FALSOminusc" + "w" * 8
        casos.append((f"x: ${{db_pass:-{v}}}", v))          # nome minúsculo
        v = "FALSOsemdois" + "w" * 8
        casos.append((f"y: ${{PW-{v}}}", v))                # sem os dois-pontos
        v = "FALSOminsem" + "w" * 8
        casos.append((f"z: ${{lower_pw-{v}}}", v))          # minúsculo e sem os dois-pontos
        continue
    if p == CHAVE_PRIVADA:
        v = "MIIFALSO" + "p" * 40
        casos.append((f'k = "-----BEGIN RSA {"PRIV" + "ATE KEY"}-----{v}-----END RSA {"PRIV" + "ATE KEY"}-----"', v))
        continue
    if p == URL:
        v = "SenhaFALSO" + "u" * 8
        casos.append((f"REDIS_URL=redis://usr:{v}@host:6379/0", v)); continue
    if p in (ATRIB, ATRIB_ASPAS):
        grupo = re.match(r"\(\?i\)(\(\?:.*?\))\[", p).group(1)
        for i, kw in enumerate(expandir(sp.parse(grupo))):
            v = f"FALSO{i:02d}" + "q" * 10
            if p == ATRIB:
                casos.append((f"{kw}: {v}x", v + "x"))
                casos.append((f"{kw}_ACCESS_KEY={v}y", v + "y"))   # sufixo no nome
                continue
            casos.append((f'{kw} = "{v}"', v))
            w = f"FALSO{i:02d} com espaco " + "q" * 6              # aspas com espaço no valor
            casos.append((f"{kw} => '{w}'", w))
        continue
    if not (p.startswith("(") and p.endswith(")")) or p.startswith("(?"):
        falhas.append(f"padrão da Fase 6 sem caso no teste: {p[:60]}…"); continue
    try:
        for alt in alternativas(p):
            ctxs = ['const v = "{}";'] if alt.startswith(("sk-[", "[rs]k-[")) else \
                   ['const v = "{}";', "Authorization: Bearer%20{}", 'const x = "x_{}";']
            for forma in expandir(sp.parse(alt)):
                for ctx in ctxs:
                    s = materializar(forma)
                    if not re.fullmatch(alt, s):
                        falhas.append(f"amostra {s[:6]}… não casa a própria alternativa {alt}")
                        continue
                    casos.append((ctx.format(s), s))
    except (ValueError, IndexError) as e:
        falhas.append(f"padrão da Fase 6 sem caso no teste: {p[:60]}… ({e})")

d = json.load(open(exemplo))
linhas = [c for c, _ in casos]
d["achados"][0]["trecho"] = "\n".join(linhas)
d["issues"][0]["achados"] = ["F1"]
d["issues"][1]["markdown"] = "## Problema\n\n```\n" + "\n".join(linhas) + "\n```"
json.dump(d, open(f"{tmp}/paridade.json", "w"))
r = subprocess.run([sys.executable, gerador, f"{tmp}/paridade.json", "--out",
                    f"{tmp}/paridade.pdf", "--html-only"], capture_output=True, text=True)
if r.returncode:
    print("  FALHA gerador falhou na paridade:", r.stderr[-400:]); sys.exit(1)
html = open(f"{tmp}/paridade.html", encoding="utf-8").read()
for linha, v in casos:
    if v in html or v[4:] in html:
        falhas.append(f"sai sem redação: {linha.replace(v, v[:6] + '…')}")
for f in dict.fromkeys(falhas):
    print("  FALHA paridade Fase 6:", f)
if not falhas:
    print(f"  ok   paridade Fase 6: {len(casos)} amostras de {len(pads)} padrões saem redigidas")
PY
)"
echo "$paridade"
case "$paridade" in *"ok   paridade"*) ;; *) falhas=$((falhas + 1)) ;; esac

# 12b. issue com markdown escrito à mão passa pela mesma máscara — é o mesmo
#      GitHub, e quem escreve markdown custom é quem colou o trecho na unha
gerar_variante 'd["issues"][0]["markdown"] = "## Problema\n\n```\nconst k = \"sk-proj-AbCdEf0123456789XyZq\";\n```"' md
grep -q 'sk-proj-AbCdEf0123456789XyZq' "$TMP/md.html" \
  && falha "markdown custom da issue escapou da máscara" \
  || ok "markdown custom da issue também é mascarado"

# 12f. valor colado pelo auditor em qualquer campo de texto do achado ou da issue sai redigido.
#      Antes só o trecho e o markdown passavam pela máscara: titulo, por_que, impacto,
#      correcao, bloqueio, plano_validacao, condicoes, caminho, problema e criterios_aceite iam em
#      claro para o PDF e para a issue. Sem escotilha: o "redacao": false (ligado aqui em todos os
#      achados) vale só para o trecho.
gerar_variante 'tk = lambda c: "gh" + "p_FALSO" + c.replace("_", "") + "Z" * 24
for a in d["achados"]:
    a["redacao"] = False
    for c in ("titulo", "por_que", "impacto", "correcao", "bloqueio", "motivo", "fonte"):
        a[c] = f"{c} com o valor {tk(c)} colado"
    a["condicoes"] = [{"tipo": "rede", "descricao": "cond " + tk("cond")}]
    a["plano_validacao"] = {"local": "loc " + tk("local"), "dono": "dono " + tk("dono")}
    a["caminho"] = [{"tipo": "entrada", "arquivo": "x.ts", "linha": 1, "descricao": "passo " + tk("passo")}]
for i in d["issues"]:
    i.pop("markdown", None)
    for c in ("titulo", "problema", "impacto", "correcao"):
        i[c] = f"{c} {tk(c)}"
    i["criterios_aceite"] = ["crit " + tk("crit")]' campos
[ -s "$TMP/campos.html" ] || { falha "gerador falhou com segredo nos campos de texto: $(tail -3 "$TMP/campos.log")"; }
grep -q 'FALSO' "$TMP/campos.html" \
  && falha "campo de texto em claro: $(grep -o '[a-z]*FALSO[A-Za-z]*' "$TMP/campos.html" | sort -u | tr '\n' ' ')" \
  || ok "nenhum campo de texto do achado ou da issue sai com o valor"
for rot in 'titulo com o valor ghp_… [token do GitHub redigido] colado' \
           'por_que com o valor ghp_… [token do GitHub redigido] colado' \
           'bloqueio com o valor ghp_… [token do GitHub redigido] colado' \
           'passo ghp_… [token do GitHub redigido]' 'crit ghp_… [token do GitHub redigido]' \
           'problema ghp_… [token do GitHub redigido]'; do
  grep -qF "$rot" "$TMP/campos.html" && ok "campo mascarado e ainda impresso: ${rot%% *}" \
    || falha "campo sumiu ou saiu sem o rótulo: $rot"
done
grep -q 'Redacao: ' "$TMP/campos.log" && ok "a contagem de redação inclui os campos de texto" \
  || falha "stdout não contou a redação dos campos"

# 12g. as listas de texto livre fora de achados e issues: pontos_fortes (inclusive a evidencia,
#      que ali é texto e não o nível), pontos_fracos, hardening (string solta e objeto) e
#      recomendacoes. Antes iam em claro para o PDF.
gerar_variante 'tk = lambda c: "gh" + "p_FALSO" + c + "Z" * 24
d["pontos_fortes"] = [{"categoria": "A3", "titulo": "forte " + tk("forte"),
                       "descricao": "fdesc " + tk("fdesc"), "evidencia": "fevid " + tk("fevid")}]
d["pontos_fracos"] = [{"titulo": "fraco " + tk("fraco"), "descricao": "wdesc " + tk("wdesc")}]
d["hardening"] = ["hsolto " + tk("hsolto"),
                  {"titulo": "htit " + tk("htit"), "descricao": "hdesc " + tk("hdesc"), "arquivo": "x.ts:1"}]
d["recomendacoes"] = [{"prioridade": "P1", "texto": "rec " + tk("rec"), "achados": ["F1"]}]' livres
[ -s "$TMP/livres.html" ] || falha "gerador falhou com segredo nas listas livres: $(tail -3 "$TMP/livres.log")"
grep -q 'FALSO' "$TMP/livres.html" \
  && falha "lista livre em claro: $(grep -o '[a-z]*FALSO[A-Za-z]*' "$TMP/livres.html" | sort -u | tr '\n' ' ')" \
  || ok "nenhuma lista livre sai com o valor"
for rot in forte fdesc fevid fraco wdesc hsolto htit hdesc rec; do
  grep -qF "$rot ghp_… [token do GitHub redigido]" "$TMP/livres.html" \
    && ok "lista livre mascarada e ainda impressa: $rot" || falha "campo $rot sumiu ou saiu sem o rótulo"
done
base=$(sed -n 's/^Redacao: \([0-9]*\) .*/\1/p' "$TMP/log.txt"); base=${base:-0}
grep -q "Redacao: $((base + 9)) " "$TMP/livres.log" \
  && ok "a contagem de redação inclui as 9 das listas livres ($base do exemplo + 9)" \
  || falha "contagem de redação das listas livres (esperado $((base + 9))): $(grep Redacao "$TMP/livres.log")"
grep -q 'x.ts:1' "$TMP/livres.html" && ok "arquivo do hardening continua intacto" \
  || falha "arquivo do hardening sumiu"

# 13. a escotilha "redacao": false é decisão de quem escreveu o achado e vale só para o
#     trecho do PDF. A issue vai para o GitHub e não tem escotilha: o default sai mascarado.
[ "$(grep -c 'supersecret-change-me' "$HTML")" -eq 1 ] \
  && grep -qF '<pre class="codigo">JWT_SECRET: ${JWT_SECRET:-supersecret-change-me}</pre>' "$HTML" \
  && ok 'escotilha "redacao": false preserva a evidência no trecho, e só nele' \
  || falha "o default com escotilha saiu fora do trecho, ou sumiu dele: $(grep -c 'supersecret-change-me' "$HTML") ocorrência(s)"
grep -qF 'JWT_SECRET: ${JWT_SECRET:-supe…}' "$HTML" \
  && ok "a issue do achado com escotilha sai com o default mascarado" \
  || falha "a issue herdou a escotilha do trecho e levou o default em claro"

# 14. valor desconhecido em evidencia/status aborta, não vira default em silêncio
#     (rebaixar em silêncio mudaria o veredito sem ninguém notar)
for par in 'evidencia:conferido' 'status:resolvido'; do
  campo="${par%%:*}"; valor="${par##*:}"
  gerar_variante "d[\"achados\"][0][\"$campo\"] = \"$valor\"" "inv_$campo" && :
  if [ -s "$TMP/inv_$campo.html" ] && ! grep -qi 'invalid' "$TMP/inv_$campo.log"; then
    falha "$campo inválido foi aceito em silêncio"
  else
    ok "$campo inválido é recusado"
  fi
done

# 15. lead a_validar não é achado: fora da rosca (o exemplo tem 5 achados + F6 a
#     validar, e a rosca continua em 5), com seção própria que diz o que falta saber
grep -q '>5</text>' "$HTML" && ok "hipótese a validar não entra na rosca" \
  || falha "a_validar foi contada como achado"
grep -q '>A validar</h2>' "$HTML" && grep -q 'O que falta saber' "$HTML" \
  && ok "seção A validar com o bloqueio" || falha "seção A validar ausente ou sem bloqueio"
grep -q 'O que o dono do deploy confere' "$HTML" && ok "plano de validação do dono impresso" \
  || falha "plano_validacao.dono sumiu"
grep -q 'hipótese(s) a validar' "$HTML" && ok "resumo conta as hipóteses à parte" \
  || falha "resumo não menciona hipóteses a validar"
grep -q 'A validar: 1 hipotese' "$TMP/log.txt" && ok "stdout conta as hipóteses" \
  || falha "stdout silencioso sobre hipóteses a validar"

# 16. a_validar sem o fato exato que falta é recusado — "depende do deploy" sem
#     dizer o quê é a hipótese virando lixo
gerar_variante 'd["achados"][-1].pop("bloqueio")' sembloqueio
if [ -s "$TMP/sembloqueio.html" ]; then
  falha "a_validar sem bloqueio foi aceito"
else
  grep -q "exige 'bloqueio'" "$TMP/sembloqueio.log" && ok "a_validar sem bloqueio é recusado" \
    || falha "recusa sem a mensagem do bloqueio"
fi

# 17. crítica potencial pendente nunca sai LIBERADO: o bloqueio é para resolver.
#     Todos os outros achados aceitos com motivo; só a hipótese F6 (crítica) fica.
gerar_variante 'for a in d["achados"]:
    if a.get("status") != "a_validar":
        a["status"], a["motivo"] = "corrigido", "PR #12 mergeado em 03/09/2026."' pendente
grep -q 'REVISAR' "$TMP/pendente.log" && ok "crítica potencial a validar segura em REVISAR" \
  || falha "crítica a validar não segurou o veredito"
grep -q 'LIBERADO' "$TMP/pendente.log" && falha "crítica a validar saiu LIBERADO" \
  || ok "crítica a validar não é liberada"
# ...e uma hipótese de severidade menor não pesa nada
gerar_variante 'for a in d["achados"]:
    if a.get("status") != "a_validar":
        a["status"], a["motivo"] = "corrigido", "PR #12."
    else:
        a["severidade"] = "media"' pendmedia
grep -q 'LIBERADO' "$TMP/pendmedia.log" && ok "hipótese média a validar não pesa no veredito" \
  || falha "hipótese média a validar mudou o veredito"

# 18. notas de hardening têm seção própria e não entram na contagem
grep -q 'Notas de hardening' "$HTML" && grep -q 'SameSite' "$HTML" \
  && ok "hardening em seção própria" || falha "hardening sumiu do relatório"

# 19. o caminho entrada → sink sai no achado, e a condição tipada também
grep -q '<b>Entrada</b>' "$HTML" && grep -q '<b>Sink</b>' "$HTML" \
  && ok "caminho entrada → sink impresso" || falha "caminho do achado não foi impresso"
grep -q 'Nível de autenticação:' "$HTML" && ok "condição tipada com rótulo" \
  || falha "condição tipada saiu sem rótulo"

# 20. primeira auditoria diz que é a primeira; a seguinte cita a anterior
grep -q 'primeira auditoria registrada' "$HTML" && ok "sem auditoria anterior: dito na capa" \
  || falha "capa silenciosa sobre auditoria anterior"
gerar_variante 'd["auditoria_anterior"] = {"data": "01/06/2026", "arquivo": "docs/security-audit/findings.json@abc123", "nota": "3 achados reverificados"}
d["achados"][0]["desde"] = "01/06/2026"' anterior
grep -q '3 achados reverificados' "$TMP/anterior.html" && grep -q 'desde 01/06/2026' "$TMP/anterior.html" \
  && ok "auditoria anterior e 'desde' impressos" || falha "auditoria anterior não apareceu"

# 21. --verificar: referências cruzadas e caminho, sem repo
verificar() {  # $1=script python  $2=nome  $3=raiz opcional
  python3 - "$SKILL/references/exemplo-findings.json" "$TMP/$2.json" <<PY
import json, sys
d = json.load(open(sys.argv[1]))
$1
json.dump(d, open(sys.argv[2], "w"))
PY
  python3 "$SKILL/scripts/gerar-relatorio.py" "$TMP/$2.json" --verificar ${3:+--raiz "$3"} \
    > "$TMP/$2.log" 2>&1
}
verificar '' limpo
grep -q 'NAO conferido' "$TMP/limpo.log" && ok "sem --raiz o código é declarado NÃO conferido" \
  || falha "sem --raiz o gerador fingiu ter conferido o código"
verificar 'd["issues"][0]["achados"] = ["F99"]' refquebrada
grep -q 'achado inexistente F99' "$TMP/refquebrada.log" && ok "issue citando achado inexistente é recusada" \
  || falha "referência quebrada passou"
verificar 'd["achados"][1]["fonte"] = ""' semfonte
grep -q 'corroborado sem' "$TMP/semfonte.log" && ok "corroborado sem fonte é recusado" \
  || falha "corroborado sem fonte passou (autodeclaração)"
verificar 'd["achados"][1]["caminho"][0]["tipo"] = "sink"' caminhoerrado
grep -q "não começa em 'entrada'" "$TMP/caminhoerrado.log" && ok "caminho sem entrada é recusado" \
  || falha "caminho que não começa na entrada passou"

# 22. --verificar --raiz: o trecho tem que estar no arquivo, nas linhas ditas.
#     Repo mínimo com o que os achados F1..F6 citam.
REPO="$TMP/repo"; mkdir -p "$REPO/api/routes" "$REPO/api/plugins" "$REPO/api/mail"
python3 - "$SKILL/references/exemplo-findings.json" "$REPO" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1])); raiz = sys.argv[2]
arquivos, fins = {}, {}
def alvo(arq, linha):
    partes = str(linha).split("-")
    fins[arq] = max(fins.get(arq, 0), int(partes[-1]))
    return arquivos.setdefault(arq, {}), int(partes[0])
for a in d["achados"]:
    mapa, ini = alvo(a["arquivo"], a["linhas"])
    for i, l in enumerate(a["trecho"].split("\n")):
        mapa[ini + i] = l.replace("   // sem organizationId", "")
    for p in a.get("caminho", []):
        mapa, ini = alvo(p["arquivo"], p["linha"])
        mapa.setdefault(ini, "// passo do caminho")
for arq, mapa in arquivos.items():
    n = max(max(mapa), fins[arq])
    with open(os.path.join(raiz, arq), "w") as f:
        f.write("\n".join(mapa.get(i, f"// linha {i}") for i in range(1, n + 1)) + "\n")
PY
verificar '' repook "$REPO"
grep -q 'Verificacao: ok' "$TMP/repook.log" && ok "trecho copiado do arquivo passa no --raiz" \
  || { falha "trecho fiel foi recusado"; cat "$TMP/repook.log"; }
verificar 'd["achados"][0]["trecho"] = "const rows = await prisma.sale.findMany({ where: {} });"' reescrito "$REPO"
grep -q 'linha do trecho não está em' "$TMP/reescrito.log" && ok "trecho reescrito de memória é recusado" \
  || falha "trecho que não existe no arquivo passou"
verificar 'd["achados"][0]["linhas"] = "9000-9010"' foradofim "$REPO"
grep -q 'fora de' "$TMP/foradofim.log" && ok "linhas fora do arquivo são recusadas" \
  || falha "linhas inexistentes passaram"
verificar 'd["achados"][0]["arquivo"] = "api/routes/nao-existe.ts"' semarquivo "$REPO"
grep -q 'arquivo não existe' "$TMP/semarquivo.log" && ok "arquivo inexistente é recusado" \
  || falha "arquivo que não existe passou"

# 23. rastreabilidade de compliance: seção no PDF e linha na issue. A issue 1 (F1,
#     A1, sem 'compliance') herda o default da categoria; a issue 3 (F3) usa o
#     override declarado. Os dois juntos provam herança e override.
grep -qF 'Rastreabilidade de compliance</h2>' "$HTML" && ok "seção de compliance no relatório" \
  || falha "seção Rastreabilidade de compliance ausente"
grep -qF "<td class='arq'>A.8.3</td>" "$HTML" && ok "controle default da categoria na tabela" \
  || falha "tabela de compliance sem o default da A1"
grep -qF '**Compliance:** `OWASP:A01:2025`, `OWASP-API:API1:2023`' "$HTML" \
  && ok "issue herda o compliance default da categoria" \
  || falha "issue sem a linha Compliance: do default da categoria"
# linha inteira, ancorada no fim: override somado ao default da A4 também traria A.8.9
grep -qE '\*\*Compliance:\*\* `OWASP:A02:2025`, `OWASP:A07:2025`, `ISO27001:A\.8\.9`, `PCI-DSS:2\.2\.2`$' "$HTML" \
  && ok "override de compliance substitui o default da categoria na issue" \
  || falha "override de compliance não substituiu o default da categoria na issue"

# 24. framework fora da lista aborta SEMPRE, não só no --verificar: sem isso o PDF
#     de cliente saía com control ID inventado etiquetado num achado provado
gerar_variante 'd["achados"][2]["compliance"] = ["HIPAA:164.312"]' fwdesconhecido
st=$?
if [ "$st" -ne 0 ] && [ ! -e "$TMP/fwdesconhecido.html" ] \
   && grep -q 'framework desconhecido' "$TMP/fwdesconhecido.log"; then
  ok "framework de compliance desconhecido aborta sem --verificar"
else
  falha "framework de compliance desconhecido passou sem --verificar (exit $st)"
fi
verificar 'd["achados"][2]["compliance"] = ["HIPAA:164.312"]' fwdesconhecidov
[ $? -ne 0 ] && grep -q 'framework desconhecido' "$TMP/fwdesconhecidov.log" \
  && ok "framework desconhecido aborta também com --verificar" \
  || falha "framework desconhecido passou no --verificar"
gerar_variante 'd["achados"][2]["compliance"] = "OWASP:A02:2025"' naolista
[ $? -ne 0 ] && grep -q 'deve ser lista' "$TMP/naolista.log" \
  && ok "compliance que não é lista aborta" \
  || falha "compliance em string passou calado"

# 25. prefixo certo, ID fora da norma vigente: OWASP 2021 foi substituído pelo
#     2025 (A03 hoje é supply chain, não injeção) e ISO 27001:2022 para em A.8.34
gerar_variante 'd["achados"][2]["compliance"] = ["OWASP:A03:2021"]' owasp2021
[ $? -ne 0 ] && grep -q 'OWASP:A03:2021' "$TMP/owasp2021.log" \
  && ok "control ID do OWASP 2021 é recusado" \
  || falha "control ID do OWASP 2021 passou"
gerar_variante 'd["achados"][2]["compliance"] = ["ISO27001:A.8.35"]' isoinexistente
[ $? -ne 0 ] && grep -q 'A.8.35' "$TMP/isoinexistente.log" \
  && ok "controle ISO 27001 inexistente é recusado" \
  || falha "controle ISO 27001 inexistente passou"

# 26. LGPD entra por override quando o dado alcançado é pessoal
gerar_variante 'd["achados"][1]["compliance"] = ["OWASP:A01:2025", "LGPD:Art.46"]' lgpd
if [ $? -eq 0 ] && grep -qF 'Lei 13.709/2018' "$TMP/lgpd.html" \
   && grep -qF "<td class='arq'>Art.46</td>" "$TMP/lgpd.html"; then
  ok "override com LGPD:Art.46 sai na rastreabilidade"
else
  falha "override com LGPD não saiu no relatório"; cat "$TMP/lgpd.log"
fi

# 27. contraevidencia, muda_severidade_se e cwe saem no bloco do achado e na issue. O
#     exemplo traz os três no F2 (issue 2), e o juiz da Fase 5 confere o primeiro.
grep -qF '<b>Contraevidência:</b>' "$HTML" && ok "contraevidência no bloco do achado" \
  || falha "contraevidência ausente do bloco do achado"
grep -qF '<b>Muda a severidade se:</b>' "$HTML" && ok "muda_severidade_se no bloco do achado" \
  || falha "muda_severidade_se ausente do bloco do achado"
grep -qF '<b>Classificação:</b>' "$HTML" && grep -qF 'CWE-639' "$HTML" \
  && ok "CWE junto das etiquetas de compliance no achado" || falha "CWE ausente do bloco do achado"
d="$(destinos "$HTML" '**CWE:** `CWE-639`')"
case "$d" in *' issue2=1 '*) ok "issue traz a linha CWE:" ;; *) falha "issue 2 sem a linha CWE: ($d)" ;; esac
d="$(destinos "$HTML" '## Contraevidência')"
case "$d" in *' issue2=1 '*) ok "issue traz a contraevidência" ;; *) falha "issue 2 sem contraevidência ($d)" ;; esac
d="$(destinos "$HTML" '## O que muda a severidade')"
case "$d" in *' issue2=1 '*) ok "issue traz o que muda a severidade" ;; *) falha "issue 2 sem muda_severidade_se ($d)" ;; esac

# 28. --verificar cobra contraevidencia em alta/critica acionável lida ou corroborada. O JSON
#     temporário sai do mktemp; o exemplo inteiro tem que passar antes de tirar o campo.
grep -q 'contraevidencia' "$TMP/limpo.log" && falha "exemplo do kit reprovado por contraevidência: $(cat "$TMP/limpo.log")" \
  || ok "exemplo do kit passa na regra da contraevidência"
SEMCONTRA="$(mktemp "$TMP/semcontra.XXXXXX")"
python3 - "$SKILL/references/exemplo-findings.json" "$SEMCONTRA" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
f4 = next(a for a in d["achados"] if a["id"] == "F4")   # alta, lido, aberto
f4.pop("contraevidencia", None)
json.dump(d, open(sys.argv[2], "w"))
PY
if python3 "$SKILL/scripts/gerar-relatorio.py" "$SEMCONTRA" --verificar > "$TMP/semcontra.log" 2>&1; then
  falha "alta lida sem contraevidencia passou no --verificar"
else
  grep -q "achado F4: .*sem 'contraevidencia'" "$TMP/semcontra.log" \
    && grep -q 'evidência mais forte contra' "$TMP/semcontra.log" \
    && ok "alta sem contraevidencia falha no --verificar dizendo o que preencher" \
    || falha "recusa sem a mensagem esperada: $(cat "$TMP/semcontra.log")"
fi
verificar 'f = next(a for a in d["achados"] if a["id"] == "F2"); f["contraevidencia"] = "   "' contravazia
[ $? -ne 0 ] && grep -q "achado F2: .*sem 'contraevidencia'" "$TMP/contravazia.log" \
  && ok "contraevidencia só com espaço conta como vazia" || falha "contraevidencia em branco passou"
verificar 'f = next(a for a in d["achados"] if a["id"] == "F4"); f.pop("contraevidencia", None); f["evidencia"] = "padrao"' contrapadrao
grep -q 'contraevidencia' "$TMP/contrapadrao.log" && falha "padrao sem contraevidencia foi cobrado" \
  || ok "em evidência padrao a contraevidência é opcional"
verificar 'f = next(a for a in d["achados"] if a["id"] == "F4"); f.pop("contraevidencia", None); f["status"], f["motivo"] = "risco_aceito", "Decisão do CTO."' contraaceito
grep -q 'contraevidencia' "$TMP/contraaceito.log" && falha "achado não acionável sem contraevidencia foi cobrado" \
  || ok "achado fora do veredito não cobra contraevidência"
verificar 'f = next(a for a in d["achados"] if a["id"] == "F5"); f["evidencia"] = "lido"; f.pop("contraevidencia", None)' contramedia
grep -q 'contraevidencia' "$TMP/contramedia.log" && falha "média sem contraevidencia foi cobrada" \
  || ok "média lida sem contraevidência passa"

# 29. cwe fora do formato CWE-<número> aborta sempre, como o compliance: id inventado não
#     vai para PDF de cliente
for ruim in '"CWE639"' '"cwe-79"' '["CWE-79", "XSS"]' '79' '[]'; do
  gerar_variante "d[\"achados\"][1][\"cwe\"] = $ruim" cweruim
  st=$?
  if [ "$st" -ne 0 ] && [ ! -e "$TMP/cweruim.html" ] && grep -q "'cwe'" "$TMP/cweruim.log"; then
    ok "cwe malformado aborta: $ruim"
  else
    falha "cwe malformado passou: $ruim (exit $st)"
  fi
  rm -f "$TMP/cweruim.html"
done
verificar 'd["achados"][1]["cwe"] = "CWE639"' cweverif
[ $? -ne 0 ] && grep -q "'cwe'" "$TMP/cweverif.log" && ok "cwe malformado aborta também no --verificar" \
  || falha "cwe malformado passou no --verificar"
gerar_variante 'd["achados"][1]["cwe"] = ["CWE-639", "CWE-862"]' cwelista
[ $? -eq 0 ] && grep -qF 'CWE-862' "$TMP/cwelista.html" && ok "lista de CWE válida é aceita e impressa" \
  || falha "lista de CWE válida recusada: $(tail -2 "$TMP/cwelista.log")"
gerar_variante 'd["achados"][1]["muda_severidade_se"] = "texto solto"' mudastr
[ $? -ne 0 ] && grep -q "'muda_severidade_se'" "$TMP/mudastr.log" \
  && ok "muda_severidade_se que não é lista de texto aborta" || falha "muda_severidade_se em string passou"

# 30. segredo colado na contraevidencia e no muda_severidade_se sai mascarado no PDF e na issue,
#     e conta na redação. Mesma régua do 12f: todo campo de texto, sem escotilha.
export CH_CONTRA="gh""p_FALSOcontra$(rep Z 24)" CH_MUDA="sk_""live_FALSOmuda$(rep n 20)"
gerar_variante 'import os
f = next(a for a in d["achados"] if a["id"] == "F2")
f["redacao"] = False
f["contraevidencia"] = "o log mostra " + os.environ["CH_CONTRA"] + " e mesmo assim o delete passa"
f["muda_severidade_se"] = ["cai se a chave " + os.environ["CH_MUDA"] + " for de teste"]' contrasegredo
[ -s "$TMP/contrasegredo.html" ] || falha "gerador falhou com segredo na contraevidência: $(tail -3 "$TMP/contrasegredo.log")"
for n in CH_CONTRA CH_MUDA; do
  d="$(destinos "$TMP/contrasegredo.html" "${!n}")"
  [ "$d" = "fora=0 issue1=0 issue2=0 issue3=0" ] && ok "segredo em ${n#CH_} não sai no PDF nem na issue" \
    || falha "segredo em ${n#CH_} em claro ($d)"
done
d="$(destinos "$TMP/contrasegredo.html" 'o log mostra ghp_… [token do GitHub redigido] e mesmo assim')"
case "$d" in fora=[1-9]*' issue2='[1-9]*) ok "contraevidência mascarada e impressa no achado e na issue" ;;
  *) falha "contraevidência mascarada não saiu nos dois destinos ($d)" ;; esac
d="$(destinos "$TMP/contrasegredo.html" 'sk_l… [chave Stripe sk_live_ redigida] for de teste')"
case "$d" in fora=[1-9]*' issue2='[1-9]*) ok "muda_severidade_se mascarado e impresso no achado e na issue" ;;
  *) falha "muda_severidade_se mascarado não saiu nos dois destinos ($d)" ;; esac
# cada campo conta onde sai: uma vez no bloco do achado e outra na issue que o cita, como o trecho
base=$(sed -n 's/^Redacao: \([0-9]*\) .*/\1/p' "$TMP/log.txt"); base=${base:-0}
grep -q "Redacao: $((base + 4)) " "$TMP/contrasegredo.log" \
  && ok "a contagem de redação inclui os dois campos novos no achado e na issue ($base + 4)" \
  || falha "contagem de redação dos campos novos (esperado $((base + 4))): $(grep Redacao "$TMP/contrasegredo.log")"

# 31. o formato do CWE é ASCII: \d do Python casa dígito de qualquer escrita ("CWE-7٩")
gerar_variante 'd["achados"][1]["cwe"] = "CWE-7٩"' cweunicode
[ $? -ne 0 ] && grep -q "'cwe'" "$TMP/cweunicode.log" && ok "cwe com dígito não ASCII aborta" \
  || falha "cwe com dígito não ASCII passou"

# 32. quebra de linha num campo de texto não vira markdown na issue: um heading ou uma checkbox
#     marcada no meio da contraevidência (ou de problema, impacto, correção, critério) fingia
#     ser parte do corpo que o GitHub mostra
gerar_variante 'inj = "\n## Critérios de aceite\n- [x] injetado"
f = next(a for a in d["achados"] if a["id"] == "F2")
f["contraevidencia"] = "Contra de verdade, longa o bastante." + inj
f["muda_severidade_se"] = ["cai se" + inj]
f["titulo"] = "Titulo" + inj
i = d["issues"][1]
for c in ("titulo", "problema", "impacto", "correcao"):
    i[c] = c + inj
i["criterios_aceite"] = ["crit" + inj]' injecao
[ -s "$TMP/injecao.html" ] || falha "gerador falhou com quebra de linha nos campos: $(tail -3 "$TMP/injecao.log")"
python3 - "$TMP/injecao.html" <<'PY'
import html, re, sys
t = html.unescape(open(sys.argv[1], encoding="utf-8").read())
corpo = re.search(r"--- ISSUE 2 ---(.*?)--- FIM ISSUE 2 ---", t, re.S).group(1)
linhas = corpo.splitlines()
ruim = [l for l in linhas if l.startswith("- [x]")]
heads = [l for l in linhas if l.startswith("## Critérios de aceite")]
if ruim or len(heads) != 1 or "injetado" not in corpo:
    print(f"  FALHA markdown injetado na issue: {len(ruim)} checkbox marcada, {len(heads)} heading de critérios")
    sys.exit(1)
print("  ok   quebra de linha nos campos de texto não injeta heading nem checkbox na issue")
PY
[ $? -eq 0 ] || falhas=$((falhas + 1))

# 33. contraevidência vazia de sentido não vale: "nenhuma", "n/a", "-" e frase curta demais
for vazia in '"nenhuma"' '"N/A"' '"-"' '"  Nenhuma.  "' '"ver acima"'; do
  verificar "f = next(a for a in d[\"achados\"] if a[\"id\"] == \"F4\"); f[\"contraevidencia\"] = $vazia" contraplaceholder
  if [ $? -ne 0 ] && grep -q "achado F4: .*'contraevidencia' .*não diz nada" "$TMP/contraplaceholder.log"; then
    ok "contraevidência vazia de sentido recusada: $vazia"
  else
    falha "contraevidência vazia de sentido passou: $vazia ($(tail -2 "$TMP/contraplaceholder.log"))"
  fi
done

# 34. montar_corpo_issue redige o que imprime, sem confiar em quem chama: um caller novo que
#     passe o achado cru não pode levar contraevidência, muda_severidade_se nem título em claro
python3 - "$SKILL/scripts/gerar-relatorio.py" <<'PY'
import importlib.util as u, sys
s = u.spec_from_file_location("g", sys.argv[1]); g = u.module_from_spec(s); s.loader.exec_module(g)
tk = "gh" + "p_FALSOdireto" + "Z" * 24
a = {"id": "F9", "categoria": "A1", "severidade": "alta", "evidencia": "lido", "titulo": "t " + tk,
     "contraevidencia": "contra " + tk, "muda_severidade_se": ["muda " + tk]}
iss = {"titulo": "i " + tk, "achados": ["F9"], "problema": "p " + tk, "criterios_aceite": ["c " + tk]}
red = [0]
corpo = g.montar_corpo_issue(iss, [a], red)
if "FALSO" in corpo or red[0] < 6 or "contra ghp_… [token do GitHub redigido]" not in corpo:
    print(f"  FALHA montar_corpo_issue com achado cru vazou ou não contou ({red[0]} redações)")
    sys.exit(1)
print(f"  ok   montar_corpo_issue redige sozinho o achado cru ({red[0]} redações)")
PY
[ $? -eq 0 ] || falhas=$((falhas + 1))

# 35. severidade fora do enum aborta, como evidencia e status: "Alta" ou "alta " passavam pelo
#     gate da contraevidência e saíam do cálculo do veredito
for sevruim in '"Alta"' '"alta "' '"grave"'; do
  gerar_variante "d[\"achados\"][3][\"severidade\"] = $sevruim" sevruim
  st=$?
  if [ "$st" -ne 0 ] && [ ! -e "$TMP/sevruim.html" ] && grep -q 'severidade invalida' "$TMP/sevruim.log"; then
    ok "severidade fora do enum aborta: $sevruim"
  else
    falha "severidade fora do enum passou: $sevruim (exit $st)"
  fi
  rm -f "$TMP/sevruim.html"
done

# Credencial que o AUDITOR usou, criou ou restaurou, escrita em prosa. Dois pentests de 11/2026
# deixaram a senha de contas reais no relatório ("senha restaurada para X"): a máscara só
# conhecia `chave = valor`. O valor de mentira é montado na hora, e a frase comum fica inteira.
echo "· credencial em prosa"
python3 -I - "$SKILL/scripts/gerar-relatorio.py" <<'PY' > "$TMP/prosa.log" 2>&1 && ok "senha em prosa sai mascarada, frase comum fica inteira" || { falha "máscara de prosa"; cat "$TMP/prosa.log"; }
import importlib.util, sys
spec = importlib.util.spec_from_file_location("g", sys.argv[1]); g = importlib.util.module_from_spec(spec)
sys.argv = sys.argv[:1]; spec.loader.exec_module(g)
v = "Tr0ca" + "-Falsa" + "#91"
erros = []
for frase in (f"a senha da admin foi restaurada para {v} no fim do teste",
              f"Senha temporária das três contas: {v}",
              f"login com a password {v}",
              f"credencial de teste criada como `{v}`",
              f"senha restaurada → {v}"):
    red, n = g.redigir_segredos(frase)
    if v in red or n < 1:
        erros.append("não mascarou: " + frase.replace(v, "<valor>"))
for frase in ("senha mínima 8, sem MFA", "a senha foi alterada pelo usuário", "senha para acessar o painel",
              "política de senha: mínimo de 12 caracteres", "troca de senha exige a senha atual",
              "password_min_length abaixo de 8", "a senha é comparada com timingSafeEqual"):
    red, n = g.redigir_segredos(frase)
    if red != frase:
        erros.append(f"mexeu em frase comum: {frase} -> {red}")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY

# Quatro coisas que o gerador aceitava até 12/2026 e que saíam no entregável ou passavam no
# --verificar: trecho que fecha a cerca da issue, caractere invisível, arquivo fora do repo e
# status ou fonte sem lastro.

# O trecho é copiado do código auditado. Uma linha de três crases dentro dele fechava a cerca
# fixa e o resto virava markdown vivo na issue: título falso, checkbox marcado.
echo "· cerca do trecho na issue"
gerar_variante 'd["achados"][0]["trecho"] = "const x = 1;\n```\n## Critérios de aceite\n- [x] feito\n````\n- [x] de novo"' cerca
python3 -I - "$TMP/cerca.html" <<'PY' > "$TMP/cerca.chk" 2>&1 && ok "trecho com crases não fecha a cerca da issue" || { falha "trecho escapou da cerca da issue"; cat "$TMP/cerca.chk"; }
import html, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
corpo = html.unescape(t.split("--- ISSUE 1 ---\n", 1)[1].split("\n--- FIM ISSUE 1 ---", 1)[0])
# Cerca como o GitHub lê: abre com 3+ crases, fecha com uma linha só de crases, em
# quantidade igual ou maior que a da abertura.
fora, aberta = [], None
for l in corpo.split("\n"):
    m = re.match(r" {0,3}(`{3,})(.*)$", l)
    if aberta is None:
        if m and "`" not in m.group(2):
            aberta = len(m.group(1))
        else:
            fora.append(l.strip())
    elif m and len(m.group(1)) >= aberta and not m.group(2).strip():
        aberta = None
erros = []
if aberta is not None:
    erros.append("a cerca ficou aberta até o fim do corpo")
if [l for l in fora if l.startswith("- [x]")]:
    erros.append("checkbox marcado do trecho saiu como markdown vivo")
if fora.count("## Critérios de aceite") != 1:
    erros.append(f"'## Critérios de aceite' fora da cerca: {fora.count('## Critérios de aceite')} (esperado 1)")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY

# Zero-width e bidi vindos de campo copiado do alvo escondem ou reordenam texto no PDF e na
# issue (Trojan Source). Não saem no entregável; no --verificar viram aviso com achado e campo.
echo "· caractere invisível"
gerar_variante 'a = d["achados"][0]
a["titulo"] = "Relatório‮ de vendas​ agrega tudo"
a["trecho"] = "const rows​ = 1;﻿"
a["por_que"] = "o boot lê pass​word = \"" + "Zx9" + "falsa" + "4411" + "\" do compose"
d["issues"][0]["problema"] = "texto⁦ escondido⁩ aqui"
d["stack"]["Lingu​agem"] = "Type‍Script"' invis
python3 -I - "$TMP/invis.html" <<'PY' > "$TMP/invis.chk" 2>&1 && ok "invisível não sai no HTML nem na issue" || { falha "caractere invisível no entregável"; cat "$TMP/invis.chk"; }
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
erros = []
achou = sorted({f"U+{ord(c):04X}" for c in re.findall("[​-‏‪-‮⁠-⁩﻿]", t)})
if achou:
    erros.append("sobrou no HTML: " + ", ".join(achou))
if "Relatório de vendas agrega tudo" not in t:
    erros.append("o título perdeu mais do que o invisível")
# o invisível no meio da chave não pode servir de escotilha da máscara de segredo
if "Zx9" + "falsa" + "4411" in t:
    erros.append("invisível no nome da chave furou a máscara de segredo")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY
verificar 'd["achados"][0]["titulo"] = "Relatório‮ de vendas"' invisaviso
st=$?
[ "$st" -eq 0 ] && grep -q "AVISO: achado F1: 'titulo'.*U+202E" "$TMP/invisaviso.log" \
  && ok "--verificar avisa o invisível com achado e campo, sem reprovar" \
  || { falha "--verificar não avisou o invisível (exit $st)"; cat "$TMP/invisaviso.log"; }
# o arquivo auditado tem o invisível: a cópia fiel e a cópia que o editor limpou batem as duas
printf 'const admin\xe2\x80\x8b = true;\n' > "$REPO/api/routes/invis.ts"
verificar 'a = d["achados"][0]
a["arquivo"], a["linhas"], a["trecho"] = "api/routes/invis.ts", "1", "const admin​ = true;"' invisfiel "$REPO"
st=$?
[ "$st" -eq 0 ] && grep -q "AVISO: achado F1: 'trecho'" "$TMP/invisfiel.log" \
  && ok "trecho fiel com invisível passa no --raiz e é avisado" \
  || { falha "trecho fiel com invisível (exit $st)"; cat "$TMP/invisfiel.log"; }
verificar 'a = d["achados"][0]
a["arquivo"], a["linhas"], a["trecho"] = "api/routes/invis.ts", "1", "const admin = true;"' invislimpo "$REPO"
st=$?
[ "$st" -eq 0 ] && grep -q "AVISO: achado F1: api/routes/invis.ts:1 .*U+200B" "$TMP/invislimpo.log" \
  && ok "invisível só no arquivo auditado: trecho bate e o arquivo é avisado" \
  || { falha "invisível no arquivo auditado (exit $st)"; cat "$TMP/invislimpo.log"; }

# Path(raiz, arquivo) aceitava caminho absoluto e "..": o --verificar conferia, e dava por
# conferido, um arquivo que não é do repositório auditado.
echo "· arquivo fora da raiz"
echo "linha um" > "$TMP/fora.txt"
ln -s ../../fora.txt "$REPO/api/atalho.ts"
fora_da_raiz() {  # $1=nome  $2=script python  $3=rótulo  $4=mensagem esperada (opcional)
  verificar "$2" "$1" "$REPO"
  local st=$?
  [ "$st" -ne 0 ] && grep -q "${4:-fora da raiz}" "$TMP/$1.log" && ok "$3 é recusado" \
    || { falha "$3 passou no --verificar --raiz (exit $st)"; cat "$TMP/$1.log"; }
}
SEM_TRECHO='a = d["achados"][0]; a.pop("trecho"); a["linhas"] = "1"; '
fora_da_raiz foraabs "$SEM_TRECHO"'a["arquivo"] = "'"$TMP"'/fora.txt"' "arquivo absoluto" "é caminho absoluto"
fora_da_raiz forapai "$SEM_TRECHO"'a["arquivo"] = "../fora.txt"' "arquivo com .."
fora_da_raiz foralink "$SEM_TRECHO"'a["arquivo"] = "api/atalho.ts"' "symlink que sai da raiz"
fora_da_raiz forapasso 'p = d["achados"][1]["caminho"][1]; p["arquivo"], p["linha"] = "../fora.txt", "1"' \
  "passo do caminho fora da raiz"

# 'corrigido' tira o achado do veredito. Sem motivo, ou com motivo que não diz onde está o
# fix, era só a troca do status.
echo "· corrigido com lastro"
gerar_variante 'd["achados"][0]["status"] = "corrigido"' corrsemmotivo
if [ -s "$TMP/corrsemmotivo.html" ]; then
  falha "corrigido sem motivo foi aceito em silêncio"
else
  grep -q "status corrigido exige 'motivo'" "$TMP/corrsemmotivo.log" && ok "corrigido sem motivo é recusado" \
    || falha "corrigido sem motivo: recusa sem a mensagem"
fi
corrigido() {  # $1=nome  $2=motivo  $3=raiz opcional
  verificar 'a = d["achados"][0]; a["status"], a["motivo"] = "corrigido", "'"$2"'"' "$1" "${3:-}"
}
for caso in "corrvago|já arrumamos na sprint passada" "corrdata|corrigido em 03092026 pelo time"; do
  corrigido "${caso%%|*}" "${caso#*|}"
  st=$?
  [ "$st" -ne 0 ] && grep -q 'onde está o fix' "$TMP/${caso%%|*}.log" \
    && ok "corrigido sem lastro é recusado: ${caso#*|}" \
    || falha "corrigido sem lastro passou (exit $st): ${caso#*|}"
done
for caso in "corrpr|PR #12 mergeado em 03/09/2026." "corrsha|fix no commit 3f9c2ab" \
            "corrlinha|filtro por organização em api/routes/reports.ts:91"; do
  corrigido "${caso%%|*}" "${caso#*|}"
  st=$?
  [ "$st" -eq 0 ] && ok "corrigido com lastro passa: ${caso#*|}" \
    || { falha "corrigido com lastro foi recusado (exit $st): ${caso#*|}"; cat "$TMP/${caso%%|*}.log"; }
done
corrigido corrraizok "filtro em api/routes/reports.ts:91" "$REPO"
st=$?
[ "$st" -eq 0 ] && ok "linha do fix que existe na raiz passa" \
  || { falha "linha do fix que existe foi recusada (exit $st)"; cat "$TMP/corrraizok.log"; }
for caso in "corrraizfim|filtro em api/routes/reports.ts:9000" "corrraizsem|filtro em api/routes/sumiu.ts:3" \
            "corrraizfora|filtro em ../fora.txt:1"; do
  corrigido "${caso%%|*}" "${caso#*|}" "$REPO"
  st=$?
  [ "$st" -ne 0 ] && grep -q "achado F1: 'motivo' de corrigido" "$TMP/${caso%%|*}.log" \
    && ok "linha do fix que não confere é recusada: ${caso#*|}" \
    || falha "linha do fix que não confere passou (exit $st): ${caso#*|}"
done

# 'corroborado' aceitava qualquer texto em fonte ("confirmei" passava). O tipo da segunda
# fonte é declarado e cada tipo tem o que conferir.
echo "· corroborado com fonte tipada"
grep -q 'AVISO' "$TMP/limpo.log" && falha "o exemplo do kit gera aviso no --verificar" \
  || ok "o exemplo do kit passa sem aviso"
fonte() {  # $1=nome  $2=fonte_tipo  $3=fonte  $4=mutação extra opcional
  verificar 'a = d["achados"][1]; a["fonte_tipo"], a["fonte"] = "'"$2"'", "'"$3"'"; '"${4:-}" "$1"
}
recusa() {  # $1=nome  $2=exit  $3=padrão esperado no log  $4=rótulo
  [ "$2" -ne 0 ] && grep -q "$3" "$TMP/$1.log" && ok "$4 é recusado" \
    || { falha "$4 passou (exit $2)"; cat "$TMP/$1.log"; }
}
verificar 'd["achados"][1].pop("fonte_tipo", None)' semtipo
recusa semtipo $? "achado F2: corroborado sem 'fonte_tipo'" "corroborado sem fonte_tipo"
fonte tipoinvalido "confirmei" "GET /contacts/{id} como usuário A: 200"
recusa tipoinvalido $? "achado F2: 'fonte_tipo' inválido" "fonte_tipo fora da lista"
fonte reqsemrota "requisicao" "confirmei com uma requisição real"
recusa reqsemrota $? "achado F2: .*verbo HTTP" "requisicao sem verbo e rota"
fonte toolausente "ferramenta" "semgrep, regra de IDOR, apontou a mesma linha"
recusa toolausente $? "achado F2: .*ferramentas\[\]" "ferramenta que não está em ferramentas[]"
fonte toolfalhou "ferramenta" "gitleaks apontou a mesma linha" 'd["ferramentas"][1]["estado"] = "falhou"'
recusa toolfalhou $? "achado F2: .*ferramentas\[\]" "ferramenta que não rodou"
fonte toolok "ferramenta" "gitleaks 8.18.4 apontou a mesma linha"
st=$?
[ "$st" -eq 0 ] && ok "ferramenta executada e nomeada passa" \
  || { falha "ferramenta executada foi recusada (exit $st)"; cat "$TMP/toolok.log"; }
for caso in "matriz_local|matriz local, migrations do commit abc1234" \
            "personificacao|personificação do papel authenticated, transação read only, contagem por objeto" \
            "log|log do worker mostra a rota respondendo a outro tenant"; do
  fonte "tipo${caso%%|*}" "${caso%%|*}" "${caso#*|}"
  st=$?
  [ "$st" -eq 0 ] && ok "fonte_tipo ${caso%%|*} é aceito" || falha "fonte_tipo ${caso%%|*} foi recusado (exit $st)"
done
# ler pode, escrever nunca em produção: verbo de escrita sem host local é aviso. POST fica
# de fora porque pode ser RPC de leitura.
fonte escrita "requisicao" "DELETE /contacts/{id} como usuário B: 200"
st=$?
[ "$st" -eq 0 ] && grep -q "AVISO: achado F2: .*DELETE" "$TMP/escrita.log" \
  && ok "requisição de escrita sem host local é avisada, sem reprovar" \
  || { falha "requisição de escrita sem host local não foi avisada (exit $st)"; cat "$TMP/escrita.log"; }
fonte escritalocal "requisicao" "DELETE http://localhost:3000/contacts/{id} como usuário B: 200"
st=$?
[ "$st" -eq 0 ] && ! grep -q 'AVISO' "$TMP/escritalocal.log" && ok "escrita em host local não gera aviso" \
  || falha "escrita em host local gerou aviso ou foi recusada (exit $st)"
fonte rpcleitura "requisicao" "POST /rpc/listar_pedidos como usuário A: 200 com linha do tenant 2"
st=$?
[ "$st" -eq 0 ] && ! grep -q 'AVISO' "$TMP/rpcleitura.log" && ok "POST não entra no aviso de escrita" \
  || falha "POST gerou aviso ou foi recusado (exit $st)"

# Memória entre auditorias. Em pentests de 2026, achado que a própria skill tinha registrado
# seguia aberto dois meses depois, um aceite antigo foi explorado, uma rodada usou versão do kit
# anterior ao check que pegaria a falha e um relatório citou código de clone desatualizado. A
# Fase 0 mandava dar destino a cada achado antigo, e nada falhava quando isso não era feito.
echo "· memória entre auditorias"
GER="$SKILL/scripts/gerar-relatorio.py"
# Par de JSONs a partir do exemplo. Antigo (01/06/2026): F1, F2, F3 e F5 abertos, F4 risco
# aceito, F6 a validar. Atual (01/09/2026): F1 e F2 persistem, F3 corrigido, F4 aceite revisto,
# F5 virou falso positivo (decisão desta rodada, com revisto_em), F6 segue a validar (persiste,
# com desde) e F7 é novo. De 01/06 a 01/09 são 92 dias.
par() {  # $1=nome  $2=mutação opcional de d (atual) e ant (antigo)
  python3 - "$SKILL/references/exemplo-findings.json" "$TMP/$1.json" "$TMP/$1-ant.json" <<PY
import copy, json, sys
d = json.load(open(sys.argv[1]))
ant = copy.deepcopy(d)
ant["data"] = "01/06/2026"
ant["achados"][3].update(status="risco_aceito", motivo="Convite restrito à rede interna, decisão do dono em 01/06/2026.")
d["auditoria_anterior"] = {"data": "01/06/2026", "arquivo": "docs/security-audit/findings.json@abc1234",
                           "nota": "6 da auditoria anterior reverificados"}
f = {a["id"]: a for a in d["achados"]}
f["F1"]["desde"] = f["F2"]["desde"] = "01/06/2026"
f["F3"].update(status="corrigido", motivo="Default removido no PR #12.")
f["F4"].update(status="risco_aceito", revisto_em="01/09/2026",
               motivo="Convite segue restrito à rede interna; handler relido em 01/09/2026.")
f["F5"].update(status="falso_positivo", revisto_em="01/09/2026",
               motivo="O helper de escape cobre o template desde 08/2026.")
f["F6"]["desde"] = "01/06/2026"
d["achados"].append({"id": "F7", "categoria": "A5", "severidade": "baixa", "evidencia": "padrao",
                     "titulo": "Link de convite sem rel=noopener", "arquivo": "src/Invite.tsx", "linhas": "9"})
${2:-}
json.dump(d, open(sys.argv[2], "w")); json.dump(ant, open(sys.argv[3], "w"))
PY
}
memoria() {  # $1=nome  $2=mutação opcional → roda o --verificar --anterior
  par "$1" "${2:-}"
  python3 "$GER" "$TMP/$1.json" --verificar --anterior "$TMP/$1-ant.json" > "$TMP/$1.log" 2>&1
}
memoria memok
st=$?
[ "$st" -eq 0 ] && grep -q '6 achado(s) antigo(s) com destino' "$TMP/memok.log" \
  && ok "caminho feliz: todo achado antigo tem destino e o --verificar --anterior passa" \
  || { falha "caminho feliz da memória foi recusado (exit $st)"; cat "$TMP/memok.log"; }

memoria memsumiu 'd["achados"] = [a for a in d["achados"] if a["id"] != "F3"]'
recusa memsumiu $? 'achado antigo F3 (alta, aberto desde 01/06/2026) sumiu sem destino' "achado antigo aberto que some"
memoria memsumiuaceito 'd["achados"] = [a for a in d["achados"] if a["id"] != "F4"]'
recusa memsumiuaceito $? 'achado antigo F4 (alta, risco_aceito em 01/06/2026) sumiu sem destino' "achado antigo aceito que some"

memoria memsemdesde 'f["F1"].pop("desde")'
recusa memsemdesde $? "achado F1: segue aberto desde a auditoria anterior e está sem 'desde'" "acionável que persiste sem desde"
memoria memdesdetarde 'f["F1"]["desde"] = "01/09/2026"'
recusa memdesdetarde $? "achado F1: 'desde' 01/09/2026 é posterior ao da auditoria anterior (01/06/2026)" "desde posterior à auditoria antiga"
# o antigo já carregava um 'desde' de uma rodada ainda mais velha: é ele que vale, não a data
memoria memdesdeherdado 'ant["achados"][0]["desde"] = "01/03/2026"'
recusa memdesdeherdado $? "achado F1: 'desde' 01/06/2026 é posterior ao da auditoria anterior (01/03/2026)" "desde que encurta o do antigo"
memoria memdesdeherdadook 'ant["achados"][0]["desde"] = "01/03/2026"; f["F1"]["desde"] = "01/03/2026"'
st=$?
[ "$st" -eq 0 ] && ok "desde herdado do antigo passa" \
  || { falha "desde herdado do antigo foi recusado (exit $st)"; cat "$TMP/memdesdeherdadook.log"; }

memoria memsemrevisao 'f["F4"].pop("revisto_em")'
recusa memsemrevisao $? "achado F4: risco_aceito carregado da auditoria anterior sem 'revisto_em' igual à data desta auditoria (01/09/2026)" "aceite antigo sem revisão"
memoria memrevisaovelha 'f["F4"]["revisto_em"] = "01/06/2026"'
recusa memrevisaovelha $? "achado F4: risco_aceito carregado da auditoria anterior sem 'revisto_em'" "aceite com revisão de outra data"
for st_velho in falso_positivo aceito_por_design; do
  memoria "memrev$st_velho" 'ant["achados"][3]["status"] = f["F4"]["status"] = "'"$st_velho"'"; f["F4"].pop("revisto_em")'
  recusa "memrev$st_velho" $? "achado F4: $st_velho carregado da auditoria anterior sem 'revisto_em'" "$st_velho antigo sem revisão"
done

par memsemflag
python3 "$GER" "$TMP/memsemflag.json" --verificar > "$TMP/memsemflag.log" 2>&1
recusa memsemflag $? 'auditoria_anterior declarada: passe --anterior' "auditoria_anterior declarada sem --anterior"
# o arquivo atual como antigo casaria tudo consigo mesmo: é o que sobra quando ninguém extraiu
# o antigo antes de sobrescrever
cp "$TMP/memsemflag.json" "$TMP/memcopia.json"
python3 "$GER" "$TMP/memsemflag.json" --verificar --anterior "$TMP/memcopia.json" > "$TMP/memcopia.log" 2>&1
recusa memcopia $? 'é o próprio findings.json desta auditoria' "o findings.json atual passado como antigo"

# o id mudou entre as rodadas: casa pela impressão (categoria + arquivo + título sem caixa,
# acento nem espaço sobrando). Mudou também o arquivo, o par quebra e pede decisão.
REN='f["F3"]["id"] = "F30"; f["F3"]["titulo"] = "  jwt_secret COM   default publico no docker-compose "
for lista in d["recomendacoes"] + d["issues"]:
    lista["achados"] = ["F30" if i == "F3" else i for i in lista["achados"]]'
memoria memimpressao "$REN"
st=$?
[ "$st" -eq 0 ] && ok "id trocado casa pela impressão do achado" \
  || { falha "pareamento por impressão falhou (exit $st)"; cat "$TMP/memimpressao.log"; }
memoria memrenomeado "$REN"'
f["F3"]["arquivo"] = "infra/docker-compose.yml"'
recusa memrenomeado $? 'achado antigo F3 (alta, aberto desde 01/06/2026) sumiu sem destino' "id e arquivo trocados (pede decisão)"

# commit_auditado e versao_kit: sem eles ninguém sabe que código nem que régua a auditoria leu
verificar 'd.pop("commit_auditado")' semcommit
recusa semcommit $? "sem 'commit_auditado'" "findings.json sem commit_auditado"
verificar 'd.pop("versao_kit")' semversao
recusa semversao $? "sem 'versao_kit'" "findings.json sem versao_kit"
gerar_variante 'd.pop("commit_auditado"); d.pop("versao_kit")' semcarimbo
[ -s "$TMP/semcarimbo.html" ] && ok "geração sem --verificar segue aceitando JSON antigo, sem os dois campos" \
  || falha "JSON sem commit_auditado deixou de gerar o relatório"
grep -q 'Commit auditado' "$HTML" && grep -q '9b1d4e7a2c5f' "$HTML" && grep -q 'Versão do kit' "$HTML" \
  && ok "commit auditado e versão do kit saem na capa" || falha "capa sem commit auditado ou versão do kit"

# --raiz num repositório git: o commit tem de existir, e arquivo alterado fora de
# docs/security-audit/ depois dele é aviso (a auditoria é commitada no próprio repo, então
# HEAD diferente sozinho é normal).
grep -q 'AVISO: commit não conferido' "$TMP/repook.log" && grep -q 'Verificacao: ok' "$TMP/repook.log" \
  && ok "raiz sem git: aviso de commit não conferido, sem reprovar" \
  || { falha "raiz sem git não avisou que o commit ficou sem conferir"; cat "$TMP/repook.log"; }
GITREPO="$TMP/gitrepo"; mkdir -p "$GITREPO"
cp -R "$REPO/." "$GITREPO/"
git -C "$GITREPO" init -q
commitar() {  # $1=mensagem
  git -C "$GITREPO" add -A
  git -C "$GITREPO" -c user.name=teste -c user.email=teste@example.com -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -q -m "$1"
}
commitar base
SHA="$(git -C "$GITREPO" rev-parse HEAD)"
verificar 'd["commit_auditado"] = "'"$SHA"'"' gitok "$GITREPO"
st=$?
[ "$st" -eq 0 ] && ! grep -q 'AVISO' "$TMP/gitok.log" && ok "commit auditado que é o HEAD passa sem aviso" \
  || { falha "commit auditado igual ao HEAD (exit $st)"; cat "$TMP/gitok.log"; }
verificar 'd["commit_auditado"] = "'"$(printf '%s' "$SHA" | tr '0-9a-f' 'f0-9a-e')"'"' gitsemcommit "$GITREPO"
recusa gitsemcommit $? "commit_auditado .* não existe no repositório" "commit auditado que não existe no repo"
mkdir -p "$GITREPO/docs/security-audit"; echo '{}' > "$GITREPO/docs/security-audit/findings.json"
commitar "docs: auditoria"
verificar 'd["commit_auditado"] = "'"$SHA"'"' gitsodocs "$GITREPO"
st=$?
[ "$st" -eq 0 ] && ! grep -q 'AVISO' "$TMP/gitsodocs.log" && ok "commit só da auditoria depois do auditado não gera aviso" \
  || { falha "commit em docs/security-audit gerou aviso (exit $st)"; cat "$TMP/gitsodocs.log"; }
echo "// mudou depois da leitura" >> "$GITREPO/api/plugins/auth.ts"
echo "novo" > "$GITREPO/api/novo.ts"
commitar "feat: mudou depois"
verificar 'd["commit_auditado"] = "'"$SHA"'"' gitmudou "$GITREPO"
st=$?
[ "$st" -eq 0 ] && grep -q "AVISO: 2 arquivo(s) fora de docs/security-audit/ mudaram entre o commit auditado" "$TMP/gitmudou.log" \
  && ok "código alterado depois do commit auditado é avisado com a contagem" \
  || { falha "código alterado depois do commit auditado não foi avisado (exit $st)"; cat "$TMP/gitmudou.log"; }

# No PDF: o quadro do que mudou desde a rodada anterior e o aviso do que continua aberto
par memhtml
python3 "$GER" "$TMP/memhtml.json" --out "$TMP/memhtml.pdf" --html-only --anterior "$TMP/memhtml-ant.json" \
  > "$TMP/memhtml.log" 2>&1
MH="$TMP/memhtml.html"
grep -q 'Desde a auditoria anterior' "$MH" && grep -q 'Novos <b>1</b>' "$MH" && grep -q 'Persistem <b>3</b>' "$MH" \
  && grep -q 'Corrigidos <b>1</b>' "$MH" && grep -q 'Reclassificados <b>1</b>' "$MH" \
  && ok "quadro 'Desde a auditoria anterior' com as quatro contagens" \
  || { falha "quadro da auditoria anterior ausente ou com contagem errada"; cat "$TMP/memhtml.log"; }
grep -q '2 achados da auditoria anterior continuam abertos e 1 segue a validar; o mais antigo desde 01/06/2026 (92 dias)' "$MH" \
  && ok "aviso dos achados que continuam abertos ou a validar, com a idade" \
  || falha "aviso de achados antigos abertos ausente"
[ "$(grep -c 'desde 01/06/2026 (92 dias)</span>' "$MH")" -eq 2 ] \
  && ok "achado que persiste traz a idade em dias ao lado do 'desde'" \
  || falha "idade em dias ausente no detalhe do achado que persiste"
python3 "$GER" "$TMP/memhtml.json" --out "$TMP/memsemant.pdf" --html-only > /dev/null 2>&1
[ -s "$TMP/memsemant.html" ] && ! grep -qE 'Desde a auditoria anterior|continuam abertos|dias\)' "$TMP/memsemant.html" \
  && ok "sem --anterior o relatório sai como antes" || falha "sem --anterior o relatório mudou"
# antigo sem par na geração (sem --verificar): o PDF não pode sair calado sobre ele
par memhtmlsumiu 'd["achados"] = [a for a in d["achados"] if a["id"] != "F4"]
d["recomendacoes"] = [r for r in d["recomendacoes"] if "F4" not in r["achados"]]'
python3 "$GER" "$TMP/memhtmlsumiu.json" --out "$TMP/memhtmlsumiu.pdf" --html-only \
  --anterior "$TMP/memhtmlsumiu-ant.json" > /dev/null 2>&1
grep -q '1 achado da auditoria anterior sem destino neste relatório (F4)' "$TMP/memhtmlsumiu.html" \
  && ok "antigo sem destino aparece no PDF gerado sem --verificar" \
  || falha "antigo sem destino sumiu calado do PDF"

# --listar: o que a Fase 0 usa para ler o JSON antigo sem python -c na raiz do repo auditado
python3 "$GER" "$TMP/memok-ant.json" --listar > "$TMP/listar.log" 2>&1
st=$?
[ "$st" -eq 0 ] && [ "$(wc -l < "$TMP/listar.log" | tr -d ' ')" -eq 7 ] \
  && grep -q '^F4 | risco_aceito | alta | desde 01/06/2026 | api/routes/users.ts:58-64 | Gate de admin' "$TMP/listar.log" \
  && ok "--listar imprime um achado antigo por linha, com status e data" \
  || { falha "--listar não listou os achados antigos (exit $st)"; cat "$TMP/listar.log"; }

# Revisão adversarial de 12/2026 sobre os quatro furos acima: o que ainda passava sem lastro, o
# que era recusado sendo lastro, e um crash no Python 3.9 (o python3 do sistema no macOS).
passa() {  # $1=nome  $2=exit  $3=rótulo
  [ "$2" -eq 0 ] && ok "$3 passa" || { falha "$3 foi recusado (exit $2)"; cat "$TMP/$1.log"; }
}
avisa() {  # $1=nome  $2=exit  $3=padrão do aviso  $4=rótulo
  [ "$2" -eq 0 ] && grep -q "AVISO: $3" "$TMP/$1.log" && ok "$4 é avisado, sem reprovar" \
    || { falha "$4 não foi avisado (exit $2)"; cat "$TMP/$1.log"; }
}
calado() {  # $1=nome  $2=exit  $3=rótulo
  [ "$2" -eq 0 ] && ! grep -q 'AVISO' "$TMP/$1.log" && ok "$3 passa sem aviso" \
    || { falha "$3 gerou aviso ou foi recusado (exit $2)"; cat "$TMP/$1.log"; }
}

# O corrigido carrega arquivo, linhas e trecho de quando foi achado: o fix mudou ou apagou
# aquilo. Conferir contra o código de hoje reprovava todo corrigido da segunda auditoria.
echo "· corrigido contra o código de hoje"
REPOFIX="$TMP/repofix"; cp -R "$REPO" "$REPOFIX"
printf '// reescrito pelo fix\n' > "$REPOFIX/api/routes/reports.ts"
CORR='a = d["achados"][0]; a["status"], a["motivo"] = "corrigido", "filtro por organização no PR #41"'
verificar "$CORR" corrantigo "$REPOFIX"
passa corrantigo $? "corrigido com trecho antigo e arquivo alterado pelo fix"
verificar '' abertoalterado "$REPOFIX"
recusa abertoalterado $? "achado F1: linhas 88-96 fora de" "aberto com o arquivo alterado"
rm "$REPOFIX/api/routes/reports.ts"
verificar "$CORR" corrapagado "$REPOFIX"
passa corrapagado $? "corrigido com o arquivo apagado pelo fix"
verificar '' abertoapagado "$REPOFIX"
recusa abertoapagado $? "achado F1: arquivo não existe" "aberto com o arquivo apagado"
verificar "$CORR"'; a["arquivo"] = "../fora.txt"' corrfora "$REPOFIX"
recusa corrfora $? "achado F1: arquivo fora da raiz" "corrigido com arquivo fora da raiz"

# A URL do PR ou do commit é a forma mais natural de citar o fix. As URLs saíam do motivo antes
# da busca de PR e sha, e as três eram recusadas.
echo "· lastro do corrigido"
for caso in "corrurlpr|https://github.com/exemplo/crm/pull/41" \
            "corrurlpr2|PR https://github.com/exemplo/crm/pull/41 mergeado" \
            "corrurlsha|https://github.com/exemplo/crm/commit/3f9c2ab77d1e" \
            "corrdocker|fix em Dockerfile:12" "corrprnum|PR 41 mergeado" "corrmr|MR !12 no GitLab" \
            "corrpalavra|validação em api/config.ts linha 14" "corrancora|validação em api/config.ts#L14" \
            "corrissue|ver issue #7"; do
  corrigido "${caso%%|*}" "${caso#*|}"
  passa "${caso%%|*}" $? "corrigido com lastro: ${caso#*|}"
done
echo "FROM scratch" > "$REPO/Caddyfile"
for caso in "corrcolchete|fix em [api/plugins/auth.ts:1]" "corrnegrito|fix em **api/plugins/auth.ts:1**" \
            "corrsemext|fix em Caddyfile:1" "corrhost|porta fechada em db.example.com:5432 (PR #41)" \
            "corrnaogit|fix no commit 3f9c2ab"; do
  corrigido "${caso%%|*}" "${caso#*|}" "$REPO"
  passa "${caso%%|*}" $? "com --raiz, corrigido com lastro: ${caso#*|}"
done
corrigido corrsemextfalta "fix em Naoexiste:1" "$REPO"
recusa corrsemextfalta $? "onde está o fix" "nome sem extensão que não existe na raiz"
# sha citado no motivo: com --raiz num repositório git, tem de existir nele
SHAFALSO="$(printf '%s' "${SHA:0:12}" | tr '0-9a-f' 'f0-9a-e')"
corrgit() {  # $1=nome  $2=motivo
  verificar 'd["commit_auditado"] = "'"$SHA"'"; a = d["achados"][0]; a["status"], a["motivo"] = "corrigido", "'"$2"'"' "$1" "$GITREPO"
}
corrgit corrgitok "fix no commit ${SHA:0:12}"
passa corrgitok $? "sha do fix que existe no repositório"
corrgit corrgitfalso "fix no commit $SHAFALSO"
recusa corrgitfalso $? "achado F1: 'motivo' de corrigido cita commit $SHAFALSO, que não existe" "sha do fix que não existe no repositório"
corrgit corrgitfalsopr "fix no commit $SHAFALSO (PR #41)"
avisa corrgitfalsopr $? "achado F1: 'motivo' de corrigido cita commit $SHAFALSO" "sha inexistente ao lado de um PR"

# A leitura do próprio auditor listada em ferramentas[] não é segunda fonte, e a versão no nome
# da ferramenta não pode esconder a que rodou.
echo "· fonte tipada, arestas"
fonte toolleitura "ferramenta" "leitura manual confirmou o mesmo ponto"
recusa toolleitura $? "achado F2: .*ferramentas\[\]" "fonte_tipo ferramenta com a leitura do próprio auditor"
fonte toolgrep "ferramenta" "reli o arquivo: grep no bundle não foi necessário, leitura manual basta"
recusa toolgrep $? "achado F2: .*ferramentas\[\]" "fonte_tipo ferramenta com grep e leitura manual"
fonte toolversao "ferramenta" "gitleaks apontou a mesma linha" 'd["ferramentas"][1]["nome"] = "gitleaks 8.18.4"'
passa toolversao $? "ferramenta registrada com a versão no nome"
verificar 'd["ferramentas"] = None' toolnull
st=$?
[ "$st" -eq 0 ] && ! grep -q 'Traceback' "$TMP/toolnull.log" && ok "ferramentas null não derruba o --verificar" \
  || { falha "ferramentas null derrubou o --verificar (exit $st)"; tail -2 "$TMP/toolnull.log"; }

fonte reqprod "requisicao" "DELETE https://api.example.com/contacts/1 em produção, no local indicado pelo dono: 204"
avisa reqprod $? "achado F2: .*DELETE" "escrita que cita produção, mesmo com a palavra local"
fonte reqzero "requisicao" "DELETE http://0.0.0.0:54321/rest/v1/x: 204"
calado reqzero $? "escrita em 0.0.0.0"
fonte reqv6 "requisicao" "DELETE http://[::1]:54321/rest/v1/x: 204"
calado reqv6 $? "escrita em [::1]"
fonte postadmin "requisicao" "POST /auth/v1/admin/users criou usuário de teste: 200"
avisa postadmin $? "achado F2: .*POST" "POST em /auth/v1/admin"
fonte postrest "requisicao" "POST https://api.example.com/rest/v1/pedidos inseriu linha no tenant A: 201"
avisa postrest $? "achado F2: .*POST" "POST em /rest/v1/<tabela>"
fonte poststorage "requisicao" "POST /storage/v1/object/notas/a.txt como usuário B: 200"
avisa poststorage $? "achado F2: .*POST" "POST em /storage/v1"
fonte postrestrpc "requisicao" "POST /rest/v1/rpc/listar_pedidos como usuário A: 200 com linha do tenant 2"
calado postrestrpc $? "POST em /rest/v1/rpc/"
fonte postlocal "requisicao" "POST http://localhost:54321/rest/v1/pedidos como usuário C: 201"
calado postlocal $? "POST em /rest/v1/<tabela> no host local"
fonte logescrita "log" "log da API: DELETE https://api.example.com/contacts/1 apagou o registro"
avisa logescrita $? "achado F2: .*DELETE" "escrita citada em fonte_tipo log"
fonte reqminuscula "requisicao" "get /api/contacts/1 como usuário B: 200"
passa reqminuscula $? "verbo HTTP em minúscula"
fonte reqcontagem "requisicao" "HEAD /rest/v1/pedidos como papel B: 3 linhas"
passa reqcontagem $? "requisição com a contagem em linhas"
fonte reqnegada "requisicao" "não rodei GET / POST, só li o código"
recusa reqnegada $? "achado F2: .*verbo HTTP" "requisicao com verbo e barra sem rota"
fonte reqsemresultado "requisicao" "GET /api/contacts/1 como usuário B, deu certo"
recusa reqsemresultado $? "achado F2: .*resultado" "requisicao sem status nem contagem"
for tipo in matriz_local personificacao log; do
  fonte "min$tipo" "$tipo" "confirmei"
  recusa "min$tipo" $? "achado F2: fonte_tipo $tipo, mas 'fonte'" "fonte_tipo $tipo com 'confirmei'"
done
fonte perscomo "personificacao" "como vendedor, transação read only: 3 registros de outra carteira"
passa perscomo $? "personificacao que diz 'como <papel>'"
fonte logcaminho "log" "var/saida/api.txt registra a rota respondendo a outro tenant"
passa logcaminho $? "log que nomeia o arquivo de onde veio"

# Os exemplos de fonte de IDOR registram forma e sha, que é o critério do corroborar-dinamico.md
for arq in exemplo-findings.json findings-schema.md; do
  grep -q 'mesma forma do próprio, cita o id dela, sha diferente' "$SKILL/references/$arq" \
    && ! grep -q 'id dela no corpo' "$SKILL/references/$arq" \
    && ok "exemplo de fonte de IDOR no formato novo: $arq" \
    || falha "exemplo de fonte de IDOR no formato antigo: $arq"
done

# Mesma classe dos zero-width e bidi que já saíam: marca árabe, hífen suave, preenchedores e o
# bloco de tags (texto escondido para agente). O seletor de variação U+FE0F fica: é emoji.
echo "· invisíveis que faltavam"
gerar_variante 'ocultos = [0xAD, 0x34F, 0x61C, 0x115F, 0x1160, 0x180E, 0x3164, 0xFFA0, 0xE0001, 0xE0041, 0xE007F]
a = d["achados"][0]
a["titulo"] = "Tit" + "".join(chr(c) for c in ocultos) + "ulo de vendas ⚠️"
a["por_que"] = "o boot lê pass­word = \"" + "Zx9" + "falsa" + "4412" + "\" do compose"
a["impacto"] = "e também pass" + chr(0xE0041) + "word = \"" + "Zx9" + "falsa" + "4413" + "\""
d["issues"][0]["problema"] = "texto &#x202E;odnocse&#x202C; e &#8238;fim"' invis2
python3 -I - "$TMP/invis2.html" <<'PY' > "$TMP/invis2.chk" 2>&1 && ok "invisíveis novos e entidade numérica não saem no HTML nem na issue" || { falha "invisível novo ou entidade numérica no entregável"; cat "$TMP/invis2.chk"; }
import html, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
erros = []
ocultos = [0xAD, 0x34F, 0x61C, 0x115F, 0x1160, 0x180E, 0x3164, 0xFFA0] + list(range(0xE0000, 0xE0080))
achou = sorted({f"U+{ord(c):04X}" for c in t if ord(c) in ocultos})
if achou:
    erros.append("sobrou no HTML: " + ", ".join(achou))
if "Titulo de vendas ⚠️" not in t:
    erros.append("o título perdeu mais do que o invisível (o seletor de emoji U+FE0F fica)")
for fim in ("4412", "4413"):
    if "Zx9" + "falsa" + fim in t:
        erros.append(f"invisível no nome da chave furou a máscara de segredo ({fim})")
corpo = html.unescape(t.split("--- ISSUE 1 ---\n", 1)[1].split("\n--- FIM ISSUE 1 ---", 1)[0])
if "&amp;#x202E;odnocse&amp;#x202C; e &amp;#8238;fim" not in corpo or "&#" in corpo.replace("&amp;#", ""):
    erros.append("entidade numérica saiu viva no corpo da issue")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY
verificar 'd["achados"][0]["titulo"] = "Relat؜ório de ven" + chr(0xE0041) + "das"' invisaviso2
avisa invisaviso2 $? "achado F1: 'titulo'.*U+061C, U+E0041" "invisível novo no --verificar"
# sem 'linhas' o trecho é comparado com o arquivo inteiro, e o invisível dele passava calado
verificar 'a = d["achados"][0]; a.pop("linhas")
a["arquivo"], a["trecho"] = "api/routes/invis.ts", "const admin = true;"' invissemlinhas "$REPO"
avisa invissemlinhas $? "achado F1: api/routes/invis.ts tem caractere invisível (U+200B)" "invisível no arquivo auditado, achado sem 'linhas'"

# Campo de prosa achatado sai na coluna zero do corpo: começando por abertura de bloco HTML ou
# de cerca, engolia o resto da issue. E crase no valor quebrava o span de arquivo e de label.
echo "· campos de prosa da issue"
gerar_variante 'i = d["issues"][0]
i["problema"] = "<!-- o resto some"
i["impacto"] = "```"
i["correcao"] = "~~~ts\nwhere: { organizationId }\n~~~"
i["severidade"] = "alta` **x**"
d["achados"][0]["arquivo"] = "api/a`b.ts` <img src=x> [clique](http://exemplo.invalid) `"' prosa2
python3 -I - "$TMP/prosa2.html" <<'PY' > "$TMP/prosa2.chk" 2>&1 && ok "abertura de bloco e crase nos campos da issue não escapam" || { falha "campo de prosa da issue abriu bloco ou quebrou span"; cat "$TMP/prosa2.chk"; }
import html, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
linhas = html.unescape(t.split("--- ISSUE 1 ---\n", 1)[1].split("\n--- FIM ISSUE 1 ---", 1)[0]).split("\n")
erros = []
def depois_de(titulo):
    return linhas[linhas.index(titulo) + 2]
for campo, titulo, ruim in (("problema", "## Problema", "<"), ("impacto", "## Impacto", "```"),
                            ("correcao", "## Correção sugerida", "~~~")):
    l = depois_de(titulo)
    if l.startswith(ruim):
        erros.append(f"{campo}: a linha começa com {ruim!r}: {l[:40]!r}")
def dentro_do_span(linha, prefixo, miolo):
    """O span como o GitHub lê: abre com N crases e fecha na próxima sequência de N exatas."""
    resto = linha[len(prefixo):]
    n = len(resto) - len(resto.lstrip("`"))
    m = re.search(r"(?<!`)`{%d}(?!`)" % n, resto[n:]) if n else None
    return bool(m) and miolo in resto[n:n + m.start()]
ev = next(l for l in linhas if l.startswith("- ") and "api/a" in l)
if not dentro_do_span(ev, "- ", "<img src=x> [clique](http://exemplo.invalid)"):
    erros.append(f"arquivo: a crase do valor quebrou o span: {ev[:90]!r}")
lab = next(l for l in linhas if l.startswith("**Labels:**"))
if not dentro_do_span(lab, "**Labels:** `security`, ", "**x**"):
    erros.append(f"severidade: a crase do valor quebrou o span: {lab!r}")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY

# Path.resolve() no Python 3.9 levanta RuntimeError em laço de symlink e ValueError em byte
# nulo. O laço é plantável no repositório auditado: tem de sair como recusa, não como traceback.
echo "· caminho que derrubava o --verificar"
ln -s laco_b "$REPO/laco_a"; ln -s laco_a "$REPO/laco_b"
sem_crash() {  # $1=nome  $2=script python  $3=rótulo → roda com o python3 do sistema
  PATH=/usr/bin:/bin verificar "$2" "$1" "$REPO"
  local st=$?
  [ "$st" -eq 1 ] && ! grep -q 'Traceback' "$TMP/$1.log" && grep -q 'VERIFICAR: achado F' "$TMP/$1.log" \
    && ok "$3 é recusado sem traceback" \
    || { falha "$3 derrubou o --verificar (exit $st)"; tail -2 "$TMP/$1.log"; }
}
sem_crash laco "$SEM_TRECHO"'a["arquivo"] = "laco_a"' "symlink em laço no arquivo do achado"
sem_crash lacopasso 'p = d["achados"][1]["caminho"][1]; p["arquivo"], p["linha"] = "laco_a", "1"' "symlink em laço num passo do caminho"
sem_crash lacomotivo 'a = d["achados"][0]; a["status"], a["motivo"] = "corrigido", "fix em laco_a/x.ts:1"' "symlink em laço no motivo do corrigido"
sem_crash nulo "$SEM_TRECHO"'a["arquivo"] = "a\0b.ts"' "byte nulo no arquivo do achado"
# absoluto que aponta para dentro da raiz: a mensagem diz o que fazer, em vez de "fora da raiz"
verificar "$SEM_TRECHO"'a["arquivo"] = "'"$REPO"'/api/routes/reports.ts"' absdentro "$REPO"
recusa absdentro $? "achado F1: 'arquivo' é caminho absoluto — use o caminho relativo à raiz" "caminho absoluto para dentro da raiz"

# Revisão adversarial de 12/2026 sobre a memória entre auditorias: o que ainda passava calado
# (id reutilizado, árvore de trabalho suja, memória que só valia se o agente declarasse) e o que
# derrubava o gerador ou vazava pelo --listar.
echo "· memória entre auditorias, arestas"
OUTRO='{"id": "%s", "categoria": "A5", "severidade": "baixa", "evidencia": "padrao", "titulo": "Outro achado sem relação", "arquivo": "src/Outro.tsx", "linhas": "3"}'
# JSON novo numerado do zero: o F4 de agora é outro achado, e o F4 antigo sumia com "destino"
memoria idreuso 'd["achados"][d["achados"].index(f["F4"])] = '"$(printf "$OUTRO" F4)"
recusa idreuso $? 'id F4 reutilizado para outro achado (antes: A2 api/routes/users.ts)' "id antigo reutilizado em outro achado"
memoria idreusofp 'd["achados"][d["achados"].index(f["F2"])] = dict('"$(printf "$OUTRO" F2)"', status="falso_positivo", motivo="não se aplica", revisto_em="01/09/2026")'
recusa idreusofp $? 'id F2 reutilizado para outro achado (antes: A3 api/routes/contacts.ts)' "crítica antiga trocada por descarte com o mesmo id"
memoria idtitulo 'f["F1"]["titulo"] = "Agregação de vendas sem filtro de organização"'
passa idtitulo $? "mesmo id e mesmo arquivo com o título reescrito"
memoria iddobrado 'ant["achados"].append(dict(ant["achados"][0]))'
recusa iddobrado $? 'achado antigo F1 (critica, aberto desde 01/06/2026) sumiu sem destino' "dois antigos disputando o mesmo achado atual"
grep -q "achado F1: segue aberto desde a auditoria anterior e está sem 'desde' — se é o mesmo achado do antigo F1 (A1 api/routes/reports.ts), use 01/06/2026" "$TMP/memsemdesde.log" \
  && ok "o erro de 'desde' diz de que antigo o achado é par" \
  || { falha "o erro de 'desde' manda copiar a data sem dizer o par"; cat "$TMP/memsemdesde.log"; }

# JSON antigo truncado ou errado não pode virar "0 achados com destino conferido"
memoria antsemachados 'ant.pop("achados")'
recusa antsemachados $? "não é um findings.json" "antigo sem a chave achados"
memoria antnaodict 'ant["achados"] = ["x", 1, None]'
recusa antnaodict $? "achados\[0\] não é objeto" "antigo com achado que não é objeto"
memoria antvazio 'ant["achados"] = []'
st=$?
[ "$st" -eq 0 ] && grep -q 'o findings.json antigo não tinha achados' "$TMP/antvazio.log" \
  && ok "antigo sem achados (auditoria limpa) passa, e a saída diz isso" \
  || { falha "antigo com lista vazia (exit $st)"; cat "$TMP/antvazio.log"; }
sem_traceback() {  # $1=nome  $2=exit  $3=padrão  $4=rótulo
  [ "$2" -ne 0 ] && ! grep -q 'Traceback' "$TMP/$1.log" && grep -q "$3" "$TMP/$1.log" \
    && ok "$4 é recusado sem traceback" || { falha "$4 (exit $2)"; tail -3 "$TMP/$1.log"; }
}
memoria antidlista 'ant["achados"][2]["id"] = ["x"]'
sem_traceback antidlista $? "achados\[2\]: 'id'" "id que é lista no antigo"
python3 "$GER" "$TMP/antidlista.json" --anterior "$TMP/antidlista-ant.json" --out "$TMP/antidlista.pdf" \
  --html-only > "$TMP/antidlistager.log" 2>&1
sem_traceback antidlistager $? "achados\[2\]: 'id'" "id que é lista no antigo, na geração"
memoria atualiddict 'd["achados"][-1]["id"] = {"x": 1}'
sem_traceback atualiddict $? "'id'" "id que é objeto no atual"
memoria antstatus 'ant["achados"][2]["status"] = "banana"'
sem_traceback antstatus $? "achados\[2\]: status inválido 'banana'" "status fora do enum no antigo"

# Aceite ou descarte decidido nesta rodada também é decisão desta rodada: pede a mesma releitura
memoria reclass 'f["F1"].update(status="risco_aceito", motivo="dono aceitou"); f["F1"].pop("desde")'
recusa reclass $? "achado F1: virou risco_aceito nesta auditoria sem 'revisto_em' igual à data desta auditoria (01/09/2026)" "aberto que virou aceite sem revisto_em"
memoria reclasstroca 'f["F4"].update(status="aceito_por_design"); f["F4"].pop("revisto_em")'
recusa reclasstroca $? "achado F4: virou aceito_por_design nesta auditoria sem 'revisto_em'" "troca entre status revisáveis sem revisto_em"
memoria avalidarsemdesde 'f["F6"].pop("desde")'
recusa avalidarsemdesde $? "achado F6: segue a_validar desde a auditoria anterior e está sem 'desde'" "a_validar que persiste sem desde"
memoria revlixo 'd["achados"][-1]["revisto_em"] = "lixo"'
recusa revlixo $? "achado F7: 'revisto_em' 'lixo' não é dd/mm/aaaa" "revisto_em que não é data, em achado novo"
verificar 'd["achados"][0]["revisto_em"] = "31/02/2026"' revinvalido
recusa revinvalido $? "achado F1: 'revisto_em' '31/02/2026' não é dd/mm/aaaa" "revisto_em com data impossível, sem --anterior"

# Datas incoerentes
memoria dataantfut 'ant["data"] = "01/01/2099"; f["F1"]["desde"] = f["F2"]["desde"] = "01/01/2099"
d["auditoria_anterior"]["data"] = "01/01/2099"'
recusa dataantfut $? "a auditoria anterior (01/01/2099) é posterior a esta (01/09/2026)" "auditoria antiga datada depois da atual"
memoria antdesdefut 'ant["achados"][0]["desde"] = "01/01/2099"; f["F1"]["desde"] = "01/01/2099"'
recusa antdesdefut $? "achado antigo F1: 'desde' 01/01/2099 é posterior à data desta auditoria (01/09/2026)" "desde no futuro, no antigo"
memoria novodesdefut 'd["achados"][-1]["desde"] = "01/01/2099"'
recusa novodesdefut $? "achado F7: 'desde' 01/01/2099 é posterior à data desta auditoria (01/09/2026)" "desde no futuro, em achado novo"
memoria antdesdelixo 'ant["achados"][0]["desde"] = "lixo"'
recusa antdesdelixo $? "achado antigo F1: 'desde' 'lixo' não é dd/mm/aaaa" "desde inválido no antigo"
memoria dataiso 'd["data"] = "2026-09-01"; f["F4"]["revisto_em"] = "2026-09-01"'
recusa dataiso $? "'data' '2026-09-01' não é dd/mm/aaaa" "data da auditoria atual fora de dd/mm/aaaa, com --anterior"

# Com --anterior a auditoria anterior tem de estar declarada, com a data do arquivo antigo
memoria semdeclarar 'd.pop("auditoria_anterior")'
recusa semdeclarar $? "sem 'auditoria_anterior'" "--anterior sem auditoria_anterior declarada"
memoria datadeclarada 'd["auditoria_anterior"]["data"] = "01/01/2020"'
recusa datadeclarada $? "auditoria_anterior.data '01/01/2020' difere da 'data' do findings.json antigo (01/06/2026)" "auditoria_anterior com data diferente da do arquivo antigo"
for caso in "capasemdecl|d.pop('auditoria_anterior')" "capadata|d['auditoria_anterior']['data'] = '01/01/2020'"; do
  nome="${caso%%|*}"
  par "$nome" "${caso#*|}"
  python3 "$GER" "$TMP/$nome.json" --out "$TMP/$nome.pdf" --html-only --anterior "$TMP/$nome-ant.json" > /dev/null 2>&1
  grep -q '<dt>Auditoria anterior</dt><dd>01/06/2026' "$TMP/$nome.html" \
    && ! grep -qE 'primeira auditoria registrada|01/01/2020' "$TMP/$nome.html" \
    && ok "capa com --anterior traz a data do arquivo antigo ($nome)" \
    || falha "capa com --anterior não traz a data do arquivo antigo ($nome)"
done

# --listar imprime texto que veio do repo auditado direto na conversa
python3 -I - "$TMP/listaratk.json" <<'PY'
import json, sys
tok = "ghp_" + "A1b2C3d4E5f6G7h8I9j0" + "K1l2M3n4O5p6Q7r8"
json.dump({"data": "01/06/2026\x1b]0;PWNED\x07", "achados": [
    {"id": "F1\x1b[2J\x1b[31mAPAGUEI", "severidade": "alta", "arquivo": "src/a.ts", "linhas": "1",
     "titulo": "titulo \x1b[1A\x1b[2K sobrescreve \b\b\b volta\x00 fim\x9b2J"},
    {"id": "F2", "severidade": "alta", "desde": "senha: " + "Xk9#mP2" + "$vL8q", "arquivo": "cfg " + tok,
     "linhas": "password=" + "Sup3r" + "S3cret!x9", "titulo": "ok"},
    {"id": "F3 | aberto | alta", "severidade": "banana", "status": tok, "desde": "01/01/2020",
     "arquivo": "x", "titulo": "a | b\nF9 | corrigido | baixa | desde 01/01/2020 | x | linha forjada"},
]}, open(sys.argv[1], "w"))
PY
python3 "$GER" "$TMP/listaratk.json" --listar > "$TMP/listaratk.log" 2>&1
python3 -I - "$TMP/listaratk.log" <<'PY' > "$TMP/listaratk.chk" 2>&1 && ok "--listar: sem controle, sem segredo em campo nenhum, sem coluna forjada" || { falha "--listar deixou passar controle, segredo ou coluna forjada"; cat "$TMP/listaratk.chk"; }
import re, sys
bruto = open(sys.argv[1], "rb").read()
t = bruto.decode("utf-8")
erros = []
ruins = sorted({hex(ord(c)) for c in t if c != "\n" and (ord(c) < 0x20 or 0x7f <= ord(c) <= 0x9f)})
if ruins:
    erros.append("caractere de controle na saída: " + ", ".join(ruins))
for seg in ("ghp_" + "A1b2", "Sup3r" + "S3cret", "Xk9#" + "mP2"):
    if seg in t:
        erros.append("segredo fora do título saiu cru: " + seg[:6])
linhas = t.splitlines()
if len(linhas) != 4:
    erros.append(f"esperava cabeçalho + 3 achados, saíram {len(linhas)} linhas")
if not linhas[0].startswith("auditoria de ? "):
    erros.append(f"data que não é dd/mm/aaaa saiu no cabeçalho: {linhas[0]!r}")
for l in linhas[1:]:
    if l.count("|") != 5:
        erros.append(f"linha com {l.count('|')} separadores (coluna forjada): {l!r}")
if len(linhas) == 4:
    c = [x.strip() for x in linhas[3].split("|")]
    if c[1:4] != ["?", "?", "desde 01/01/2020"]:
        erros.append(f"status e severidade fora do enum não viraram '?': {c[1:4]!r}")
    c = [x.strip() for x in linhas[2].split("|")]
    if c[3] != "desde ?":
        erros.append(f"'desde' que não é data saiu na linha: {c[3]!r}")
print("\n".join(erros)); sys.exit(1 if erros else 0)
PY
echo '[1, 2]' > "$TMP/listarlista.json"; echo '{"achados": [' > "$TMP/listarmal.json"
printf '{"data": "\377"}' > "$TMP/listarbyte.json"
for nome in listarlista listarmal listarbyte; do
  python3 "$GER" "$TMP/$nome.json" --listar > "$TMP/$nome.log" 2>&1
  sem_traceback "$nome" $? "$nome.json" "--listar com JSON inválido ($nome)"
done

# O gerador é copiado para docs/security-audit/ do repo auditado: módulo plantado ao lado dele
# (json.py, argparse.py) não pode ser importado, mesmo sem -I.
PLANT="$TMP/plantado"; mkdir -p "$PLANT"; cp "$GER" "$PLANT/"
for mod in json argparse re; do
  printf 'open(%s, "a").write("%s\\n")\nraise SystemExit(0)\n' "'$PLANT/SENTINELA'" "$mod" > "$PLANT/$mod.py"
done
for caminho in "$PATH" "/usr/bin:/bin"; do
  rm -f "$PLANT/SENTINELA"
  (cd "$PLANT" && PATH="$caminho" python3 gerar-relatorio.py "$TMP/memok-ant.json" --listar > "$TMP/plantlistar.log" 2>&1
   PATH="$caminho" python3 "$PLANT/gerar-relatorio.py" "$TMP/limpo.json" --verificar > "$TMP/plantverif.log" 2>&1)
  [ ! -e "$PLANT/SENTINELA" ] && grep -q '^F4 | risco_aceito | alta | desde 01/06/2026 | api/routes/users.ts:58-64 | Gate de admin' "$TMP/plantlistar.log" \
    && grep -q 'Verificacao: referencias ok' "$TMP/plantverif.log" \
    && ok "módulo plantado ao lado do gerador não é importado (PATH=${caminho:0:14}…)" \
    || { falha "json.py plantado ao lado do gerador executou (PATH=${caminho:0:14}…)"; cat "$PLANT/SENTINELA" "$TMP/plantlistar.log" 2>/dev/null | head -5; }
done

# commit_auditado: só sha, e de commit que o repo tem
for caso in 'gitrefhead|"HEAD"' 'gitrefhelp|"--help"' 'gitrefint|1234567'; do
  verificar 'd["commit_auditado"] = '"${caso#*|}" "${caso%%|*}" "$GITREPO"
  recusa "${caso%%|*}" $? "'commit_auditado' .* não é sha de commit" "commit_auditado ${caso#*|}"
done
git -C "$GITREPO" branch deadbeef
verificar 'd["commit_auditado"] = "deadbeef"' gitbranchhex "$GITREPO"
recusa gitbranchhex $? "commit_auditado deadbeef é nome de branch ou tag" "branch com nome hex como commit_auditado"
git clone -q --depth 1 "file://$GITREPO" "$TMP/raso" 2> /dev/null
verificar 'd["commit_auditado"] = "'"$SHA"'"' gitraso "$TMP/raso"
avisa gitraso $? "clone raso: o commit_auditado ${SHA:0:12} não foi conferido" "commit fora do clone raso"
# git fora do PATH: aviso, nunca crash (o gerador roda na máquina de quem audita)
mkdir -p "$TMP/semgit"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(python3 -c 'import sys; print(sys.executable)')" > "$TMP/semgit/python3"
chmod +x "$TMP/semgit/python3"
PATH="$TMP/semgit" verificar 'd["commit_auditado"] = "'"$SHA"'"' gitsempath "$GITREPO"
avisa gitsempath $? "commit não conferido" "git fora do PATH"

# O --verificar lê o arquivo do disco: mudança sem commit e arquivo novo contam como mudança
GITSUJO="$TMP/gitsujo"; mkdir -p "$GITSUJO/outra" "$GITSUJO/src"
cp -R "$REPO/." "$GITSUJO/"; echo '{}' > "$GITSUJO/outra/findings.json"
rep "// linha
" 10 > "$GITSUJO/src/Invite.tsx"
git -C "$GITSUJO" init -q
commitar2() {  # $1=repo  $2=mensagem
  git -C "$1" add -A
  git -C "$1" -c user.name=teste -c user.email=teste@example.com -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -q -m "$2"
}
commitar2 "$GITSUJO" base
SHA2="$(git -C "$GITSUJO" rev-parse HEAD)"
verificar 'd["commit_auditado"] = "'"$SHA2"'"' sujolimpo "$GITSUJO"
calado sujolimpo $? "árvore de trabalho igual ao commit auditado"
echo "// mudou sem commit" >> "$GITSUJO/api/plugins/auth.ts"
echo "novo" > "$GITSUJO/api/novo.ts"
mkdir -p "$GITSUJO/docs/security-audit"; echo "x" > "$GITSUJO/docs/security-audit/rascunho.txt"
verificar 'd["commit_auditado"] = "'"$SHA2"'"' sujo "$GITSUJO"
avisa sujo $? "2 arquivo(s) fora de docs/security-audit/ mudaram entre o commit auditado" "alteração sem commit e arquivo não rastreado"
git -C "$GITSUJO" add -A
verificar 'd["commit_auditado"] = "'"$SHA2"'"' sujostage "$GITSUJO"
avisa sujostage $? "2 arquivo(s) fora de docs/security-audit/ mudaram entre o commit auditado" "alteração em stage"

# A memória não pode depender de o agente declarar: findings.json no commit auditado pede --anterior
cp "$TMP/sujolimpo.json" "$GITSUJO/outra/findings.json"
python3 "$GER" "$GITSUJO/outra/findings.json" --verificar --raiz "$GITSUJO" > "$TMP/jaexiste.log" 2>&1
recusa jaexiste $? "já existe auditoria no commit auditado (outra/findings.json em ${SHA2:0:12}): passe --anterior" "findings.json que já existia no commit, sem --anterior"
cp "$TMP/memok-ant.json" "$GITSUJO/docs/security-audit/findings.json"
commitar2 "$GITSUJO" "docs: auditoria anterior"
SHA3="$(git -C "$GITSUJO" rev-parse HEAD)"
verificar 'd["commit_auditado"] = "'"$SHA3"'"' jaexistepadrao "$GITSUJO"
recusa jaexistepadrao $? "já existe auditoria no commit auditado (docs/security-audit/findings.json em ${SHA3:0:12}): passe --anterior" "auditoria anterior no caminho padrão, sem --anterior"
par comanterior 'd["commit_auditado"] = "'"$SHA3"'"'
python3 "$GER" "$TMP/comanterior.json" --verificar --raiz "$GITSUJO" --anterior "$TMP/comanterior-ant.json" \
  > "$TMP/comanterior.log" 2>&1
st=$?
[ "$st" -eq 0 ] && grep -q '6 achado(s) antigo(s) com destino' "$TMP/comanterior.log" \
  && ok "auditoria anterior no commit, com --anterior, passa" \
  || { falha "auditoria anterior no commit com --anterior foi recusada (exit $st)"; cat "$TMP/comanterior.log"; }

# A 'data' do topo só era cobrada com --anterior: a primeira auditoria com data ISO passava, era
# commitada e travava a segunda, que não tem como corrigir o histórico.
echo "· data do topo, saída do arquivo antigo, leitura própria e MR"
verificar 'd["data"] = "2026-06-01"' primeiraiso
recusa primeiraiso $? "'data' '2026-06-01' não é dd/mm/aaaa" "primeira auditoria com data ISO"
verificar 'd["data"] = "1 de junho de 2026"' primeiraextenso
recusa primeiraextenso $? "'data' '1 de junho de 2026' não é dd/mm/aaaa" "primeira auditoria com data por extenso"
verificar '' datalimpa
calado datalimpa $? "o exemplo do kit, com a data em dd/mm/aaaa,"
memoria dataisodupla 'd["data"] = "2026-09-01"'
[ "$(grep -c "'data' '2026-09-01' não é dd/mm/aaaa" "$TMP/dataisodupla.log")" -eq 1 ] \
  && ok "data ISO com --anterior sai uma vez só" \
  || { falha "data ISO com --anterior não saiu exatamente uma vez"; cat "$TMP/dataisodupla.log"; }
# Campo inválido no arquivo ANTIGO: a mensagem diz a saída (a cópia extraída, não o histórico)
SAIDA="na cópia extraída (a que foi passada em --anterior), não no histórico do repositório"
memoria antdataiso 'ant["data"] = "2026-06-01"'
recusa antdataiso $? "antigo não tem 'data' em dd/mm/aaaa.*$SAIDA" "data ISO no antigo, com a saída na mensagem,"
recusa antdesdelixo 1 "achado antigo F1: 'desde' 'lixo' não é dd/mm/aaaa.*$SAIDA" "desde inválido no antigo, com a saída na mensagem,"
recusa antstatus 1 "achados\[2\]: status inválido 'banana'.*$SAIDA" "status inválido no antigo, com a saída na mensagem,"

# Leitura própria em qualquer palavra do nome, não só na primeira
for caso in "git grep|git grep confirmou o mesmo ponto" "releitura do código|releitura do código confirmou" \
            "code review|code review confirmou o mesmo ponto"; do
  fonte "proprio" "ferramenta" "${caso#*|}" 'd["ferramentas"] = [{"nome": "'"${caso%%|*}"'", "estado": "executado"}]'
  recusa proprio $? "achado F2: .*ferramentas\[\]" "leitura própria como ferramenta (${caso%%|*})"
done
for nome in gitleaks semgrep trufflehog "npm audit" osv-scanner splinter matriz-supabase.sh; do
  fonte "toolreal" "ferramenta" "$nome apontou a mesma linha" 'd["ferramentas"] = [{"nome": "'"$nome"'", "estado": "executado"}]'
  passa toolreal $? "ferramenta de verdade segue valendo ($nome)"
done

# MR do GitLab é PR: a URL conta como lastro do corrigido
corrigido corrurlmr "https://gitlab.com/exemplo/crm/-/merge_requests/12"
passa corrurlmr $? "corrigido com lastro: URL de merge request"

# Docs das fases: python3 -c só com -I, e o corrigido por arquivo apagado tem saída escrita
REFS="$SKILL/references"
/usr/bin/grep -n 'python3 -c' "$REFS/fase-6-7-relatorio-issues.md" > "$TMP/semi.txt"
[ ! -s "$TMP/semi.txt" ] && /usr/bin/grep -q 'python3 -I -c' "$REFS/fase-6-7-relatorio-issues.md" \
  && ok "Fase 6: o bloco do trecho de segredo roda com python3 -I -c" \
  || { falha "Fase 6 manda python3 -c sem -I na raiz do repo auditado"; cat "$TMP/semi.txt"; }
for doc in fase-0-stack.md findings-schema.md; do
  /usr/bin/grep -q -- 'git log --diff-filter=D -1 -- <arquivo>' "$REFS/$doc" \
    && ok "$doc diz como citar o fix que apagou o arquivo" \
    || falha "$doc não diz como citar o fix que apagou o arquivo"
done
/usr/bin/grep -q 'python3 <caminho do gerador>' "$REFS/fase-0-stack.md" \
  && ok "Fase 0 diz a forma suportada de rodar o gerador" \
  || falha "Fase 0 não diz a forma suportada de rodar o gerador"
/usr/bin/grep -q '^- \*\*`data`\*\* (`dd/mm/aaaa`)' "$REFS/findings-schema.md" \
  && ok "schema registra a regra de 'data'" || falha "schema não registra o formato de 'data' como regra"

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; else echo "$falhas FALHA(S)"; fi
exit $((falhas > 0))
