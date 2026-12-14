#!/usr/bin/env bash
# matriz-supabase.sh — matriz de RLS do Supabase: papel × tabela × operação, contando linhas.
#
# Parte da auditoria-seguranca (references/corroborar-dinamico.md). Serve para subir um achado
# de RLS de `lido` para `corroborado` com uma medição repetível, sem colar token na conversa.
#
# Entradas por VARIÁVEL DE AMBIENTE (argumento vai para o histórico do shell e para o `ps`):
#   SUPABASE_URL              ex.: http://127.0.0.1:54321  (só esquema, host, porta e caminho são usados)
#   SUPABASE_ANON_KEY         anon/publishable key (SUPABASE_PUBLISHABLE_KEY também serve).
#                             A anon legada (JWT) vai em apikey e no Bearer; a sb_publishable_,
#                             que não é JWT, vai só em apikey (no Bearer o gateway recusa).
#   MATRIZ_JWT_A, MATRIZ_JWT_B, MATRIZ_JWT_ADMIN   JWT de cada papel; papel sem JWT fica de fora
# Só no modo escrita:
#   MATRIZ_FILTRO             filtro PostgREST do UPDATE/DELETE, ex.: id=eq.<uuid-do-seed>
#   MATRIZ_CORPO_INSERT       JSON do INSERT;  MATRIZ_CORPO_UPDATE  JSON do UPDATE
#
# Argumentos: nomes de tabela, `--escrita`, `--env <arquivo>` e `--recibo <arquivo>`. Token nunca é argumento.
#   --env <arquivo>  lê as variáveis acima de um arquivo NOME=valor (fora do repo, chmod 600),
#                    para quando o shell que roda o script não é o da pessoa. O arquivo é lido,
#                    nunca executado; só os nomes acima são aceitos, e variável já definida no
#                    ambiente vence o arquivo.
#   --recibo <arquivo>  grava, ao fim, um JSON .json só com metadados: modo, esquema, host, porta, o
#                    controle da apikey e uma célula por papel, tabela e operação (resultado, http,
#                    motivo). Nunca token, apikey, filtro, corpo nem URL. Vai para
#                    docs/security-audit/recibos/ e o gerador o confere (gerar-relatorio.py --recibo).
#                    SÓ grava ali (o diretório ou uma subpasta, a partir do diretório atual, sem link
#                    simbólico no caminho); qualquer outro destino sai 2 antes da primeira requisição.
#                    O nome só aceita letras, números, ponto, hífen, sublinhado e barra. Grava também
#                    com exit 3 e com a matriz travada pelo controle; não grava se o script recusar rodar.
#                    Tabela repetida na linha de comando conta uma vez; o recibo tem no máximo 2000 células.
#
# Modo padrão: só leitura. HEAD com `Prefer: count=exact` por papel; nenhum dado volta, só a
# contagem do Content-Range. Modo `--escrita`: também INSERT/UPDATE/DELETE, e SÓ se o host for
# localhost, 127.0.0.1 ou [::1] (Supabase local). Não há flag que libere host remoto.
#
# Antes de medir, um controle da apikey: um GET em /auth/v1/settings. Apikey recusada
# (`apikey_invalida`), borda na frente (`borda`, 401/403 sem JSON) ou erro de rede (`rede`) trava
# a matriz: toda célula sai `nao_medido`, sem requisição. 404 é host sem GoTrue (PostgREST puro):
# o controle sai `indisponivel` e as células são medidas. Outro status (3xx, 429, 5xx) sai
# `controle_status_<code>`: as células são medidas sem a apikey conferida, e ali o 401 do anon
# sai `nao_medido motivo=controle_inconclusivo`, não `negado`. O JWT de cada papel não é
# conferido no GoTrue (JWT de auth de terceiro vale no PostgREST e não lá): quem o julga é a
# resposta da própria célula.
#
# Resultado por célula: número de linhas, `negado` (a API negou em JSON: 403 a papel com JWT,
# 401 ao anon), `aceito` (INSERT 2xx) ou `nao_medido` (rede, status inesperado, sem
# Content-Range, `content_range_invalido` (total com mais de 12 dígitos ou não numérico),
# controle reprovado, 401/403 da borda, 401 a papel com JWT: `jwt_recusado`).
# Erro de rede nunca vira 0, e token vencido nunca vira `negado`.
# Saída: exit 0 tudo medido; 3 sobrou célula não medida; 2 uso inválido ou escrita recusada.
set -uo pipefail

uso() { awk 'NR==1{next} /^#/{sub(/^# ?/, ""); print; next} {exit}' "$0"; }

# carrega_env <arquivo>: NOME=valor, com `export ` e aspas opcionais; nunca `source`.
carrega_env() {
  local linha nome valor
  [ -f "$1" ] && [ -r "$1" ] || { echo "matriz-supabase: --env: arquivo não encontrado ou ilegível" >&2; exit 2; }
  while IFS= read -r linha || [ -n "$linha" ]; do
    linha="${linha%$'\r'}"
    linha="${linha#"${linha%%[![:space:]]*}"}"
    linha="${linha#export }"
    case "$linha" in ''|'#'*) continue ;; esac
    nome="${linha%%=*}"; valor="${linha#*=}"
    [ "$nome" != "$linha" ] || continue
    case "$valor" in \"*\") valor="${valor#\"}"; valor="${valor%\"}" ;; \'*\') valor="${valor#\'}"; valor="${valor%\'}" ;; esac
    case "$nome" in
      SUPABASE_URL|SUPABASE_ANON_KEY|SUPABASE_PUBLISHABLE_KEY|MATRIZ_JWT_A|MATRIZ_JWT_B|MATRIZ_JWT_ADMIN|MATRIZ_FILTRO|MATRIZ_CORPO_INSERT|MATRIZ_CORPO_UPDATE)
        [ -n "${!nome:-}" ] || printf -v "$nome" '%s' "$valor" ;;
    esac
  done < "$1"
}

ESCRITA=0
TABELAS=()
VISTAS=""
ENVARQ=""
RECIBO=""
POS=0
while [ "$#" -gt 0 ]; do
  a="$1"; shift; POS=$((POS+1))
  case "$a" in
    --escrita) ESCRITA=1 ;;
    --env) [ "$#" -gt 0 ] || { echo "matriz-supabase: --env pede um arquivo" >&2; exit 2; }; ENVARQ="$1"; shift ;;
    # Nunca ecoa o valor: um JWT colado no lugar do caminho apareceria na saída.
    --recibo) [ "$#" -gt 0 ] || { echo "matriz-supabase: --recibo pede um arquivo .json" >&2; exit 2; }
              # Só o conjunto [A-Za-z0-9._/-] (lista explícita: faixa depende do locale). O valor nunca é ecoado.
              case "$1" in
                ''|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/-]*)
                  echo "matriz-supabase: --recibo recusado (o nome só aceita letras, números, ponto, hífen, sublinhado e barra)" >&2; exit 2 ;;
                *.json) RECIBO="$1" ;;
                *) echo "matriz-supabase: --recibo recusado (o arquivo tem de terminar em .json)" >&2; exit 2 ;;
              esac
              shift ;;
    -h|--help) uso; exit 0 ;;
    # Nunca ecoa o argumento: um token colado com "--" na frente apareceria na saída.
    -*) echo "matriz-supabase: flag desconhecida na posição $POS (aceitas: --escrita, --env, --recibo, --help)" >&2; exit 2 ;;
    *)
      # Nome de tabela é identificador. Qualquer outra coisa (inclusive um token colado por
      # engano) é recusada sem ecoar o valor.
      if printf '%s' "$a" | LC_ALL=C grep -Eq '^[A-Za-z_][A-Za-z0-9_]{0,62}$'; then
        # Tabela repetida contaria duas vezes e o recibo teria célula duplicada.
        case " $VISTAS " in *" $a "*) ;; *) TABELAS+=("$a"); VISTAS="$VISTAS $a" ;; esac
      else
        echo "matriz-supabase: argumento recusado (não é nome de tabela; token vai por variável de ambiente)" >&2
        exit 2
      fi ;;
  esac
done
[ "${#TABELAS[@]}" -gt 0 ] || { echo "matriz-supabase: informe ao menos uma tabela" >&2; uso >&2; exit 2; }
[ -z "$ENVARQ" ] || carrega_env "$ENVARQ"

# O filtro vai na URL. Aspa, barra invertida, espaço e caractere de controle não têm uso num
# filtro PostgREST e são o que permitiria fugir do valor; recusa antes de qualquer requisição.
if [ -n "${MATRIZ_FILTRO:-}" ] && printf '%s' "$MATRIZ_FILTRO" | LC_ALL=C grep -q '[[:cntrl:][:space:]"\\#]'; then
  echo "matriz-supabase: MATRIZ_FILTRO recusado (aspa, barra invertida, espaço, # ou caractere de controle)" >&2
  exit 2
fi
case "${MATRIZ_FILTRO:-}" in *$'\n'*|*$'\r'*) echo "matriz-supabase: MATRIZ_FILTRO recusado (quebra de linha)" >&2; exit 2 ;; esac

KEY="${SUPABASE_ANON_KEY:-${SUPABASE_PUBLISHABLE_KEY:-}}"
[ -n "${SUPABASE_URL:-}" ] || { echo "matriz-supabase: defina SUPABASE_URL" >&2; exit 2; }
[ -n "$KEY" ] || { echo "matriz-supabase: defina SUPABASE_ANON_KEY (ou SUPABASE_PUBLISHABLE_KEY)" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "matriz-supabase: python3 não encontrado" >&2; exit 2; }

# Esquema, host e a base sem userinfo, query nem fragmento. A requisição usa ESTA base, então o
# host checado é o host contatado (http://127.0.0.1@exemplo.test vira exemplo.test).
PARSE="$(python3 -I -c '
import sys, urllib.parse
try:
    u = urllib.parse.urlsplit(sys.argv[1].strip())
    h = (u.hostname or "").lower().rstrip(".")
    p = u.port
except ValueError:
    sys.exit(1)
if u.scheme not in ("http", "https") or not h:
    sys.exit(1)
hp = ("[%s]" % h) if ":" in h else h
if p: hp += ":%d" % p
print(u.scheme, h, p or (443 if u.scheme == "https" else 80), "%s://%s%s" % (u.scheme, hp, u.path.rstrip("/")))
' "$SUPABASE_URL")" || { echo "matriz-supabase: SUPABASE_URL inválida (esperado http(s)://host[:porta])" >&2; exit 2; }
read -r _ESQUEMA HOST PORTA BASE <<EOF
$PARSE
EOF

if [ "$ESCRITA" -eq 1 ]; then
  case "$HOST" in
    localhost|127.0.0.1|::1) ;;
    *) echo "matriz-supabase: --escrita recusada: host '$HOST' não é localhost, 127.0.0.1 nem [::1]." >&2
       echo "  Escrita só roda contra Supabase local (supabase start) com usuários seed. Nunca contra o projeto do cliente." >&2
       exit 2 ;;
  esac
fi

command -v curl >/dev/null 2>&1 || { echo "matriz-supabase: curl não encontrado" >&2; exit 2; }

# Token com aspas, barra invertida ou espaço quebraria o config do curl: recusa sem mostrar.
token_ok() { case "$1" in *[\"\\[:space:]]*) return 1 ;; *) return 0 ;; esac; }
token_ok "$KEY" || { echo "matriz-supabase: a anon key tem caractere inválido" >&2; exit 2; }

PAPEIS=("anon")
TOKS=("$KEY")
for par in "A:A:${MATRIZ_JWT_A:-}" "B:B:${MATRIZ_JWT_B:-}" "admin:ADMIN:${MATRIZ_JWT_ADMIN:-}"; do
  p="${par%%:*}"; resto="${par#*:}"; var="${resto%%:*}"; t="${resto#*:}"
  if [ -z "$t" ]; then echo "# papel $p sem JWT (MATRIZ_JWT_$var): fora da matriz"; continue; fi
  token_ok "$t" || { echo "matriz-supabase: o JWT do papel $p tem caractere inválido" >&2; exit 2; }
  # Sem cara de JWT, o Bearer não sairia e o papel seria medido como anon, calado.
  case "$t" in *.*.*.*) t="" ;; *?.?*.?*) ;; *) t="" ;; esac
  [ -n "$t" ] || { echo "matriz-supabase: MATRIZ_JWT_$var não tem formato de JWT (cabeçalho.payload.assinatura)" >&2; exit 2; }
  PAPEIS+=("$p"); TOKS+=("$t")
done

# --recibo: confere o destino (antes de qualquer requisição) e grava o JSON (no fim). Os argumentos
# que chegam aqui são esquema, host, porta, modo, resultado e http do controle, o TSV e o destino:
# nenhum é segredo. Travas: .json, nome em [A-Za-z0-9._/-], nem diretório nem link, pasta-pai sem
# link simbólico e DENTRO de <cwd>/docs/security-audit/recibos (o repo auditado é dado não
# confiável: um destino livre sobrescreveria package.json), escrita atômica.
IFS= read -r -d '' RECIBO_PY <<'PY' || true
import json, os, re, sys
def sair(m):
    sys.stderr.write("matriz-supabase: --recibo recusado (%s)\n" % m)
    sys.exit(2)
fase, destino, host = sys.argv[1:4]
if not destino.endswith(".json"):
    sair("o arquivo tem de terminar em .json")
if not re.fullmatch(r"[A-Za-z0-9._/-]+", destino):
    sair("o nome só aceita letras, números, ponto, hífen, sublinhado e barra")
if not re.match(r"^[a-z0-9._:-]{1,253}$", host):
    sair("o host não cabe no formato do recibo")
dest = os.path.abspath(destino)
pai = os.path.dirname(dest)
if os.path.islink(dest):
    sair("o caminho é um link simbólico")
if os.path.isdir(dest):
    sair("o caminho é um diretório")
if os.path.realpath(pai) != pai:
    sair("a pasta-pai passa por link simbólico")
base = os.path.join(os.path.realpath(os.getcwd()), "docs", "security-audit", "recibos")
try:
    dentro = os.path.commonpath([pai, base]) == base
except ValueError:
    dentro = False
if not dentro:
    sair("o recibo só grava em docs/security-audit/recibos/")
if fase == "gravar":
    esquema, porta, modo, ctl, ctl_http, quando, tsv = sys.argv[4:11]
    celulas = []
    with open(tsv, encoding="utf-8") as f:
        for linha in f.read().split("\n"):
            if not linha:
                continue
            papel, tabela, op, res, http, motivo = (linha.split("\t") + [""])[:6]
            c = {"papel": papel, "tabela": tabela, "op": op, "resultado": res,
                 "http": int(http) if http.isdigit() else 0}
            if motivo:
                c["motivo"] = motivo
            celulas.append(c)
    rec = {"versao": 1, "tipo": "matriz_supabase", "quando": quando, "esquema": esquema, "host": host,
           "porta": int(porta), "modo": modo,
           "controle": {"resultado": ctl, "http": int(ctl_http) if ctl_http.isdigit() else 0},
           "celulas": celulas}
    tmp = "%s.tmp-%d" % (dest, os.getpid())
    criado = False  # só apaga o temporário que ESTE processo criou (O_EXCL falhou: o arquivo é de outro)
    try:
        os.makedirs(pai, exist_ok=True)
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o666)
        criado = True
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(rec, f, ensure_ascii=False, indent=1)
            f.write("\n")
        os.replace(tmp, dest)
        criado = False
    except OSError:
        sys.stderr.write("matriz-supabase: --recibo: não consegui gravar o arquivo\n")
        sys.exit(2)
    finally:
        if criado:
            try:
                os.unlink(tmp)
            except OSError:
                pass
PY
if [ -n "$RECIBO" ]; then
  [ $(( ${#PAPEIS[@]} * ${#TABELAS[@]} * (ESCRITA * 3 + 1) )) -le 2000 ] || { echo "matriz-supabase: --recibo recusado (mais de 2000 células)" >&2; exit 2; }
  python3 -I -c "$RECIBO_PY" checar "$RECIBO" "$HOST" || exit 2
fi

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/matriz-supabase.XXXXXX")" || { echo "matriz-supabase: mktemp falhou" >&2; exit 2; }
trap 'rm -rf "$TMPD"' EXIT
CELULAS="$TMPD/celulas.tsv"; : > "$CELULAS"
NAO_MEDIDAS=0

# Três partes separadas por ponto: cara de JWT. A publishable key nova não é JWT.
eh_jwt() { case "$1" in *.*.*.*) return 1 ;; *?.?*.?*) return 0 ;; *) return 1 ;; esac; }

# requisita <token> <metodo> <url> [arquivo-de-corpo]
#   -> imprime "<http_code> <total-do-Content-Range> <json|outro, pelo Content-Type>"
# Os headers com token vão pelo stdin (curl -K -): não aparecem no argv nem no `ps`. Só os
# headers: a URL vai no argv (não é segredo), para nenhum valor montado virar opção do config.
# -q primeiro ignora ~/.curlrc; sem proxy, sem redirect e só http(s): o que se mede é o host
# checado, nada desviado. -g: { } e [ ] do filtro (cs.{a,b}) são literais; sem ele o curl
# expande e uma chamada vira várias requisições com filtros que ninguém configurou.
requisita() {
  local tok="$1" met="$2" url="$3" corpo="${4:-}" code total tipo rc=0
  local args=(-q -g -sS --noproxy '*' --proto '=http,https' --max-redirs 0 --connect-timeout 5 --max-time 20
              -o /dev/null -D "$TMPD/h" -w '%{http_code}' -K - --url "$url")
  : > "$TMPD/h"
  if [ "$met" = "HEAD" ]; then args+=(--head); else args+=(-X "$met"); fi
  [ -n "$corpo" ] && args+=(-H 'Content-Type: application/json' --data-binary "@$corpo")
  code="$( { printf 'header = "apikey: %s"\nheader = "Prefer: return=minimal, count=exact"\n' "$KEY"
             eh_jwt "$tok" && printf 'header = "Authorization: Bearer %s"\n' "$tok"; true; } | curl "${args[@]}" 2>/dev/null)" || rc=$?
  # Prazo estourado ou conexão cortada no meio (resposta em goteira): o curl ainda imprime o status
  # lido até ali, mas a resposta não chegou inteira. É rede, nunca um 200 sem Content-Range.
  # (O `true` do grupo acima: a publishable key não vai no Bearer e o `&&` devolveria 1 com pipefail.)
  [ "$rc" -eq 0 ] || code=000
  case "$code" in [0-9][0-9][0-9]) ;; *) code=000 ;; esac
  total="$(tr -d '\r' < "$TMPD/h" | awk 'tolower($1)=="content-range:"{print $2}' | tail -1)"
  # Sem cabeçalho: '-'. Total do servidor com mais de 12 dígitos ou não numérico: '!' (nunca vai
  # para a saída nem para o recibo, que é texto do alvo).
  if [ -z "$total" ]; then total='-'
  else
    total="${total##*/}"
    case "$total" in ''|*[!0-9]*) total='!' ;; *) [ "${#total}" -le 12 ] || total='!' ;; esac
  fi
  tipo="$(tr -d '\r' < "$TMPD/h" | awk 'tolower($1)=="content-type:"{v=tolower($0)} END{print (v ~ /json/) ? "json" : "outro"}')"
  printf '%s %s %s\n' "$code" "$total" "$tipo"
}

# celula <op> <papel> <tabela> <url> <code> <total> <json|outro> [motivo-forcado]
celula() {
  local op="$1" papel="$2" tab="$3" url="$4" code="$5" total="$6" tipo="$7" motivo="${8:-}" res
  if [ -n "$motivo" ]; then res=nao_medido
  elif [ "$code" = 000 ]; then res=nao_medido; motivo=rede
  elif [ "$code" = 401 ] || [ "$code" = 403 ]; then
    # PostgREST e o gateway negam em JSON. 401/403 em HTML ou texto (ou sem content-type) é
    # WAF, proxy ou página de bloqueio: a requisição não chegou à policy, então não mediu nada.
    # Falta de privilégio sai 403 para quem está autenticado e 401 só para o anon; JWT inválido,
    # expirado ou com claim reprovada sai 401 (docs.postgrest.org, referência de erros: 42501,
    # PGRST301 e PGRST303). Em papel que manda JWT, 401 é o token recusado, nunca a policy.
    if [ "$tipo" != json ]; then res=nao_medido; motivo=borda
    elif [ "$code" = 401 ] && [ "$papel" != anon ]; then res=nao_medido; motivo=jwt_recusado
    # Controle sem resposta sobre a apikey: o 401 do anon pode ser a key recusada, não a policy.
    elif [ "$code" = 401 ] && [ "$CONTROLE_INCONCLUSIVO" -eq 1 ]; then res=nao_medido; motivo=controle_inconclusivo
    else res=negado; fi
  else
    case "$code" in
      2??) if [ "$op" = INSERT ]; then res=aceito
           elif [ "$total" = '!' ]; then res=nao_medido; motivo=content_range_invalido
           elif [ "$total" != '-' ]; then res="$total"
           else res=nao_medido; motivo=sem_content_range; fi ;;
      *) res=nao_medido; motivo="status_$code" ;;
    esac
  fi
  [ "$res" = nao_medido ] && NAO_MEDIDAS=$((NAO_MEDIDAS+1))
  printf 'matriz-supabase op=%s papel=%s tabela=%s resultado=%s http=%s%s url=%s\n' \
    "$op" "$papel" "$tab" "$res" "$code" "${motivo:+ motivo=$motivo}" "$url"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$papel" "$tab" "$op" "$res" "$code" "$motivo" >> "$CELULAS"
}

MODO=leitura; [ "$ESCRITA" -eq 1 ] && MODO=escrita
QUANDO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "# matriz-supabase modo=$MODO host=$HOST base=$BASE em $QUANDO"

if [ "$ESCRITA" -eq 1 ]; then
  [ -n "${MATRIZ_CORPO_INSERT:-}" ] && printf '%s' "$MATRIZ_CORPO_INSERT" > "$TMPD/insert.json"
  [ -n "${MATRIZ_CORPO_UPDATE:-}" ] && printf '%s' "$MATRIZ_CORPO_UPDATE" > "$TMPD/update.json"
fi
FILTRO="${MATRIZ_FILTRO:-}"

# Controle da apikey, antes de qualquer célula: um GET, com as mesmas travas das células. Com a
# apikey recusada o gateway devolve 401 em toda tabela, para todo papel, e a matriz sairia
# inteira `negado`. TRAVA preenchida deixa toda célula não medida, sem requisição.
TRAVA=""
CONTROLE_INCONCLUSIVO=0
u="$BASE/auth/v1/settings"
read -r c _ ct <<EOF
$(requisita "$KEY" GET "$u")
EOF
case "$c:$ct" in
  200:*) r=ok ;;
  000:*) r=rede; TRAVA=rede ;;
  401:json|403:json) r=apikey_invalida; TRAVA=apikey_invalida ;;
  401:*|403:*) r=borda; TRAVA=borda ;;
  # Sem GoTrue neste host (PostgREST puro): não há apikey a conferir, e as células são medidas.
  404:*) r=indisponivel ;;
  # 3xx, 429, 5xx: o controle não disse nada sobre a apikey; registra e mede, e o 401 do anon
  # deixa de valer como negado.
  *) r="controle_status_$c"; CONTROLE_INCONCLUSIVO=1 ;;
esac
CONTROLE_R="$r"; CONTROLE_HTTP="$c"
printf 'matriz-supabase controle=apikey papel=anon resultado=%s http=%s url=%s\n' "$r" "$c" "$u"

for tab in "${TABELAS[@]}"; do
  url="$BASE/rest/v1/$tab"
  i=0
  while [ "$i" -lt "${#PAPEIS[@]}" ]; do
    if [ -n "$TRAVA" ]; then
      celula SELECT "${PAPEIS[$i]}" "$tab" "$url" - - - "$TRAVA"
    else
      read -r c t ct <<EOF
$(requisita "${TOKS[$i]}" HEAD "$url")
EOF
      celula SELECT "${PAPEIS[$i]}" "$tab" "$url" "$c" "$t" "$ct"
    fi
    i=$((i+1))
  done
  [ "$ESCRITA" -eq 1 ] || continue
  for op in INSERT UPDATE DELETE; do
    i=0
    while [ "$i" -lt "${#PAPEIS[@]}" ]; do
      p="${PAPEIS[$i]}"; falta=""; u="$url"; met=""; corpo=""
      case "$op" in
        INSERT) met=POST;   corpo="$TMPD/insert.json"; [ -f "$corpo" ] || falta=sem_MATRIZ_CORPO_INSERT ;;
        UPDATE) met=PATCH;  corpo="$TMPD/update.json"; [ -f "$corpo" ] || falta=sem_MATRIZ_CORPO_UPDATE
                [ -n "$FILTRO" ] || falta=sem_MATRIZ_FILTRO; u="$url?$FILTRO" ;;
        DELETE) met=DELETE; [ -n "$FILTRO" ] || falta=sem_MATRIZ_FILTRO; u="$url?$FILTRO" ;;
      esac
      # Sem filtro, UPDATE/DELETE pegaria a tabela inteira: não sai requisição.
      [ -z "$TRAVA" ] || falta="$TRAVA"
      if [ -n "$falta" ]; then
        celula "$op" "$p" "$tab" "$u" - - - "$falta"
      else
        read -r c t ct <<EOF
$(requisita "${TOKS[$i]}" "$met" "$u" "$corpo")
EOF
        celula "$op" "$p" "$tab" "$u" "$c" "$t" "$ct"
      fi
      i=$((i+1))
    done
  done
done

echo
awk -F'\t' -v escrita="$ESCRITA" '
  { k=$1 SUBSEP $2; v[k SUBSEP $3]=$4; if(!(k in visto)){visto[k]=1; ordem[++n]=k} }
  END {
    ops = escrita ? "SELECT INSERT UPDATE DELETE" : "SELECT"; m = split(ops, o, " ")
    printf "%-8s %-24s", "papel", "tabela"; for(j=1;j<=m;j++) printf " %-11s", o[j]; print ""
    for(i=1;i<=n;i++){ split(ordem[i], pt, SUBSEP); printf "%-8s %-24s", pt[1], pt[2]
      for(j=1;j<=m;j++){ x=v[ordem[i] SUBSEP o[j]]; printf " %-11s", (x==""?"-":x) } print "" }
  }' "$CELULAS"
TOTAL="$(wc -l < "$CELULAS" | tr -d ' ')"
echo
echo "# $TOTAL célula(s), $NAO_MEDIDAS não medida(s). nao_medido não é 0: não cite como prova."
if [ -n "$RECIBO" ]; then
  python3 -I -c "$RECIBO_PY" gravar "$RECIBO" "$HOST" "$_ESQUEMA" "$PORTA" "$MODO" "$CONTROLE_R" "$CONTROLE_HTTP" "$QUANDO" "$CELULAS" || exit 2
  echo "recibo=$RECIBO"
fi
[ "$NAO_MEDIDAS" -eq 0 ] || exit 3
exit 0
