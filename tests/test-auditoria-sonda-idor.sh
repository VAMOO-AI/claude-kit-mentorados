#!/usr/bin/env bash
# A sonda do IDOR diferencial da auditoria-seguranca mede sem vazar token, sem seguir redirect, sem
# gravar corpo em disco e deixa só um recibo com metadados.
#
# `sonda-idor.py` substitui o bloco de shell `ler()`/`medir()`: faz três GET (próprio, vítima,
# inexistente) com o Bearer do ator, imprime as medidas, grava o recibo e mostra o veredito que o
# `gerar-relatorio.py --recibo` calcula (a regra de prova mora só no gerador). Este teste prova,
# contra um servidor de mentira em 127.0.0.1 (porta aleatória):
#
#   1. a medida (cita_id como token, forma, nulos, sha, sha_norm) dá o veredito de cada um dos
#      15 cenários, pela linha da sonda e de novo pelo gerador;
#   2. o recibo tem só as chaves do contrato, passa no gerador e não leva id, corpo nem token;
#   3. o token vem só do arquivo --env, nunca de argv, e uso inválido sai 2 sem enviar nada;
#   4. só GET, sem redirect, sem proxy do ambiente, TLS com verificação, prazo total;
#   5. nada em disco além do recibo, com escrita atômica e sem seguir symlink.
#
# As asserções sobre o texto do reference (bloco bash da seção IDOR, ausência de ler()/medir(),
# tabela de vereditos) ficam atrás de uma guarda: enquanto o corroborar-dinamico.md ainda traz
# `ler()`, o teste imprime "pendente do L4: N asserções" e segue; quando o reference muda, elas
# passam a cobrar sozinhas.
#
# O teste não aborta quando o script falta: roda todos os casos e conta as falhas, para que a
# execução antes do script mostre cada asserção caindo.
#
# Uso: bash tests/test-auditoria-sonda-idor.sh [caminho-da-sonda-idor.py]
#      PYTHON=/caminho/python3 bash tests/test-auditoria-sonda-idor.sh
# shellcheck disable=SC2015  # `[ ] && ok || falha`: ok só imprime, não falha.
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SK="$RAIZ/plugin/skills/auditoria-seguranca"
SONDA="${1:-$SK/scripts/sonda-idor.py}"
GERADOR="$SK/scripts/gerar-relatorio.py"
REFMD="$SK/references/corroborar-dinamico.md"
PYTHON="${PYTHON:-python3}"

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/auditoria-sonda.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
# TMP pode ser um link (/var -> /private/var no macOS): os caminhos comparados vêm resolvidos.
TMP="$(cd "$TMP" && pwd -P)"
PIDS=""
limpa() {
  local p
  for p in $PIDS; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
  rm -rf "$TMP"
}
trap limpa EXIT
ok()      { printf '  ok    %s\n' "$1"; }
falha()   { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
tem()     { case "$2" in *"$1"*) ok "$3" ;; *) falha "$3 (não achei '$1')" ;; esac; }
nao_tem() { case "$2" in *"$1"*) falha "$3 (achei '$1')" ;; *) ok "$3" ;; esac; }
conta()   { printf '%s\n' "$2" | /usr/bin/grep -cF -- "$1"; } # conta <texto> <saída>: linhas com o texto

[ -f "$SONDA" ] || echo "AVISO: sonda não encontrada ($SONDA); todos os casos vão falhar"
[ -f "$GERADOR" ] || echo "AVISO: gerador não encontrado ($GERADOR)"

# Tokens falsos montados na hora: literal com cara de JWT no fonte reprova os scanners do repo.
b64url() { printf '%s' "$1" | base64 | tr '+/' '-_' | tr -d '=\n'; }
jwt() {
  local payload; payload="$(printf '{"role":"%s","sub":"%s"}' "$1" "$2")"
  printf '%s.%s.%s' "$(b64url '{"alg":"HS256","typ":"JWT"}')" "$(b64url "$payload")" "FALSO$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')assinatura$RANDOM"
}
JA="$(jwt authenticated usuarioa)"
JB="$(jwt authenticated usuariob)"
JEXP="$(jwt authenticated vencido)"
[ "$(printf '%s' "$JA" | tr -cd . | wc -c | tr -d ' ')" = 2 ] || { echo "JWT falso malformado"; exit 2; }

# ---- o servidor de mentira ---------------------------------------------------------------------
cat > "$TMP/cfg.py" <<EOF
TOKENS = {"$JA": "A", "$JB": "B", "$JEXP": "expirado"}
EOF
cat > "$TMP/mock.py" <<'EOF'
import http.server, sys, os, time, ssl, json, importlib.util, urllib.parse
spec = importlib.util.spec_from_file_location("cfg", sys.argv[1]); cfg = importlib.util.module_from_spec(spec); spec.loader.exec_module(cfg)
LOG, MODO = sys.argv[3], sys.argv[4]
JS, HTML, TXT = "application/json", "text/html", "text/plain"
NAO_ACHOU = (404, JS, '{"error":"not found"}')
REG_A = (200, JS, '{"id":"1001","cliente":{"nome":"A"},"itens":[{"sku":"x1"}]}')
REG_B = (200, JS, '{"id":"2002","cliente":{"nome":"B"},"itens":[{"sku":"y2"}]}')
GRANDE = (200, JS, '{"id":"{id}","pad":"' + "x" * (3 * 1024 * 1024) + '"}')
IDOR = {
    "real":     {"1001": REG_A, "2002": REG_B, "*": NAO_ACHOU},
    "negativa": {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2002": (403, JS, '{"error":"forbidden","id":"2002"}'), "*": NAO_ACHOU},
    "eco404":   {"1001": REG_A, "2002": REG_B, "*": (404, TXT, "pedido {id} nao encontrado")},
    "substr":   {"88": (200, JS, '{"id":"88","criado":"2026-11-07T10:17:00"}'), "7": (200, JS, '{"id":"89","criado":"2026-11-07T10:17:30"}'), "*": NAO_ACHOU},
    "regex":    {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2.02": (200, JS, '{"id":"2x02","cliente":"B"}'), "*": NAO_ACHOU},
    "generica": {"*": (200, HTML, "<html><p>pedido {id} em processamento</p></html>")},
    "igual":    {"1001": REG_A, "2002": REG_A, "*": NAO_ACHOU},
    "fantasma": {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2002": (200, JS, '{"id":"2002","cliente":"B"}'), "*": (200, JS, '{"id":null,"cliente":null}')},
    "html":     {"1001": (200, HTML, "<html><h1>Pedido 1001</h1><p>cliente A</p></html>"), "2002": (200, HTML, "<html><h1>Pedido 2002</h1><p>cliente B</p></html>"), "*": (404, HTML, "<html>nao encontrado</html>")},
    "mascarada": {"1001": (200, JS, '{"id":"1001","nome":"Ana","email":"ana@exemplo.test","doc":"000"}'), "2002": (200, JS, '{"id":"2002","nome":null,"email":null,"doc":null}'), "*": NAO_ACHOU},
    "htmlneg":  {"1001": (200, HTML, "<html><h1>Pedido 1001</h1><p>cliente A</p></html>"), "2002": (403, HTML, "<html>Sem acesso ao pedido 2002</html>"), "*": (404, HTML, "<html>Pedido {id} nao existe</html>")},
    "opcional": {"1001": (200, JS, '{"id":"1001","nome":"Ana","itens":[{"sku":"a"}]}'), "2002": (200, JS, '{"id":"2002","nome":"Bia","itens":[]}'), "*": NAO_ACHOU},
    "ecoid":    {"1001": (200, HTML, "<html>pedido {id}: cliente A</html>"), "2002": (200, HTML, "<html>pedido {id}: cliente A</html>"), "*": (404, HTML, "<html>nao encontrado</html>")},
    "jsonecoid": {"1001": (200, JS, '{"id":"{id}","nome":"Ana","email":"ana@exemplo.test"}'), "2002": (200, JS, '{"id":"{id}","nome":"Ana","email":"ana@exemplo.test"}'), "*": NAO_ACHOU},
    "semid":    {"1001": (200, JS, '{"nome":"Ana","email":"ana@exemplo.test"}'), "2002": (200, JS, '{"nome":"Bia","email":"bia@exemplo.test"}'), "*": NAO_ACHOU},
    # ids opacos: nada que colida com a porta aleatória do servidor
    "opaco":    {"idp_QZX": (200, JS, '{"id":"idp_QZX","cliente":{"nome":"A"},"itens":[{"sku":"x1"}]}'), "idv_QZX": (200, JS, '{"id":"idv_QZX","cliente":{"nome":"B"},"itens":[{"sku":"y2"}]}'), "*": NAO_ACHOU},
    "grande":   {"*": GRANDE},
}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _papel(self):
        auth = self.headers.get("Authorization")
        if auth is None: return "anon"
        tok = auth[7:] if auth.startswith("Bearer ") else ""
        return cfg.TOKENS.get(tok, "?")
    def _registra(self):
        with open(LOG, "a") as f:
            f.write("%s %s ua=%s papel=%s\n" % (self.command, self.path, self.headers.get("User-Agent"), self._papel()))
    def _responde(self, codigo, corpo=b"", ctype="application/json; charset=utf-8", extra=None):
        self.send_response(codigo)
        if ctype: self.send_header("Content-Type", ctype)
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(corpo))); self.end_headers()
        self.wfile.write(corpo)
    def do_GET(self):
        self._registra()
        u = urllib.parse.urlsplit(self.path); caminho = u.path
        if caminho.startswith("/goteira/"):
            # um byte a cada 0,5 s, sem fim: timeout por recv sozinho nunca dispara
            self.send_response(200); self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", "100000"); self.end_headers()
            try:
                while True:
                    self.wfile.write(b"x"); self.wfile.flush(); time.sleep(0.5)
            except OSError:
                return
        # Respostas hostis do alvo (seção 23): cada uma vem crua, sem o formato do servidor padrão.
        if caminho.startswith("/hostil-chaves/"):
            # corpo pequeno, custo K x N: uma chave de 100 mil bytes com 4 mil filhos
            corpo = ('{"' + "k" * 100000 + '":{' + ",".join('"%d":0' % i for i in range(4000)) + "}}").encode()
            return self._responde(200, corpo=corpo)
        if caminho.startswith("/caminhos-"):
            # objeto plano com exatamente N chaves (N caminhos distintos), N no segundo segmento
            n = int(caminho.split("/")[1][len("caminhos-"):])
            ident = caminho.rsplit("/", 1)[-1]
            corpo = {"id": ident}
            corpo.update(("k%d" % i, 0) for i in range(n - 1))
            return self._responde(200, corpo=json.dumps(corpo).encode())
        if caminho.startswith("/hostil-digitos/"):
            return self._responde(200, corpo=b'{"a":' + b"9" * 1500000 + b"}")
        if caminho.startswith("/curto/"):
            self.close_connection = True
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 999999\r\n\r\n{\"a\":1}\n")
            return
        if caminho.startswith("/chunk-curto/"):
            self.close_connection = True
            self.wfile.write(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nff\r\n{\"a\":1}\n")
            return
        if caminho.startswith("/lixo/"):
            self.close_connection = True
            lixo = {"lixo": b"SEGREDO_DO_SERVIDOR_XYZ\r\n\r\n",
                    "versao": b"HTTP/SEGREDO_DO_SERVIDOR_XYZ 200 OK\r\n\r\n",
                    "status": b"HTTP/1.1 SEGREDO_DO_SERVIDOR_XYZ OK\r\n\r\n"}
            self.wfile.write(lixo[caminho.split("/")[2]])
            return
        if caminho.startswith("/redir/"):
            return self._responde(302, b"", extra={"Location": "/idor-real/" + caminho.split("/", 2)[2]})
        if caminho.startswith("/idor-"):
            if self._papel() != "A": return self._responde(401, corpo=b'{"message":"sem sessao"}')
            cen = caminho[6:].split("/", 1)[0]
            q = urllib.parse.parse_qs(u.query)
            ident = q["id"][0] if "id" in q else caminho.rsplit("/", 1)[-1]
            rotas = IDOR.get(cen, {})
            codigo, ctype, corpo = rotas.get(ident) or rotas.get("*") or (404, JS, "{}")
            return self._responde(codigo, corpo=corpo.replace("{id}", ident).encode(), ctype=ctype)
        self._responde(404, b"{}")
    def do_POST(self): self._registra(); self._responde(405, b"{}")
    do_PUT = do_PATCH = do_DELETE = do_HEAD = do_POST
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
s.daemon_threads = True
if MODO == "https":
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(sys.argv[5], sys.argv[6])
    s.socket = ctx.wrap_socket(s.socket, server_side=True)
with open(sys.argv[2] + ".tmp", "w") as f: f.write(str(s.server_address[1]))
os.rename(sys.argv[2] + ".tmp", sys.argv[2])
s.serve_forever()
EOF
# Um servidor que aceita a conexão e nunca responde.
cat > "$TMP/mudo.py" <<'EOF'
import socket, sys, time, os
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(8)
with open(sys.argv[1] + ".tmp", "w") as f: f.write(str(s.getsockname()[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
time.sleep(300)
EOF
cat > "$TMP/jget.py" <<'EOF'
import json, sys
v = json.load(open(sys.argv[1], encoding="utf-8"))
for k in sys.argv[2].split("."):
    v = v[k]
print(v if isinstance(v, str) else json.dumps(v))
EOF
cat > "$TMP/chaves.py" <<'EOF'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
top = {"versao", "tipo", "quando", "esquema", "host", "porta", "metodo", "rota", "chave", "leituras"}
med = {"http", "bytes", "cita_id", "forma", "nulos", "sha", "sha_norm", "truncado"}
assert set(r) == top, sorted(r)
assert set(r["leituras"]) == {"proprio", "vitima", "inexistente"}
for k, l in r["leituras"].items():
    assert set(l) == med, k
assert r["versao"] == 1 and r["tipo"] == "idor_diferencial" and r["metodo"] == "GET"
assert r["chave"] == sys.argv[2] and r["esquema"] == "http" and r["host"] == "127.0.0.1"
print("OK")
EOF
cat > "$TMP/vereditos.py" <<'EOF'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("g", sys.argv[1]); g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
print("\n".join(g.VEREDITOS_IDOR))
EOF

# medir.py <prazo> <arquivo de saída> <comando...>: devolve "<rss em MB> <segundos> <rc>" (rc 124: matou no prazo). O
# pico de memória vem do getrusage dos filhos: ru_maxrss é bytes no macOS e KB no Linux.
cat > "$TMP/medir.py" <<'EOF'
import os, resource, subprocess, sys, time
prazo = float(sys.argv[1]); t0 = time.time()
p = subprocess.Popen(sys.argv[3:], stdout=open(sys.argv[2], "w"), stderr=subprocess.STDOUT)
try:
    rc = p.wait(prazo)
except subprocess.TimeoutExpired:
    p.kill(); p.wait(); rc = 124
rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
mb = rss / 1048576 if sys.platform == "darwin" else rss / 1024
print("%d %d %d" % (mb, time.time() - t0, rc))
EOF

PORTA_ARQ="$TMP/porta"
"$PYTHON" -I "$TMP/mock.py" "$TMP/cfg.py" "$PORTA_ARQ" "$TMP/reqs.log" http > /dev/null 2>&1 &
PIDS="$PIDS $!"
"$PYTHON" -I "$TMP/mudo.py" "$TMP/porta-muda" &
PIDS="$PIDS $!"
for _ in $(seq 1 50); do [ -s "$PORTA_ARQ" ] && [ -s "$TMP/porta-muda" ] && break; sleep 0.1; done
[ -s "$PORTA_ARQ" ] && [ -s "$TMP/porta-muda" ] || { echo "servidores de mentira não subiram"; exit 2; }
PORTA="$(cat "$PORTA_ARQ")"; MUDA="$(cat "$TMP/porta-muda")"
URL="http://127.0.0.1:$PORTA"
FECHADA="$("$PYTHON" -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

# TLS autoassinado: sem openssl o caso fica pulado.
TLS=0
if command -v openssl >/dev/null 2>&1 && openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/k.pem" -out "$TMP/c.pem" \
     -days 1 -subj "/CN=127.0.0.1" >/dev/null 2>&1; then
  "$PYTHON" -I "$TMP/mock.py" "$TMP/cfg.py" "$TMP/porta-tls" "$TMP/reqs-tls.log" https "$TMP/c.pem" "$TMP/k.pem" > /dev/null 2>&1 &
  PIDS="$PIDS $!"
  for _ in $(seq 1 50); do [ -s "$TMP/porta-tls" ] && break; sleep 0.1; done
  [ -s "$TMP/porta-tls" ] && TLS=1
fi

# Credenciais: aspas, export e CRLF fazem parte do formato.
mkdir -p "$TMP/home" "$TMP/home-vencido" "$TMP/home-fmt" "$TMP/tmp-s"
printf 'MATRIZ_JWT_A=%s\nMATRIZ_JWT_B=%s\n' "$JA" "$JB" > "$TMP/home/.matriz-auditoria.conf"
printf 'MATRIZ_JWT_A=%s\n' "$JEXP" > "$TMP/home-vencido/.matriz-auditoria.conf"
printf '# comentário\r\nlinha sem igual\r\nexport MATRIZ_JWT_A='"'%s'"'\r\n  MATRIZ_JWT_B="%s"\r\n' "$JA" "$JB" > "$TMP/home-fmt/.matriz-auditoria.conf"
CONF="$TMP/home/.matriz-auditoria.conf"

# sonda <cwd> [args...] — ambiente só com o que ela deve ler (e o que EXTRA_ENV acrescentar).
# shellcheck disable=SC2086
sonda() {
  local cwd="$1"; shift
  ( cd "$cwd" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" ${EXTRA_ENV:-} "$PYTHON" -I "$SONDA" "$@" 2>&1 )
}
campo() { # campo <saída> <rótulo> <nome> — o valor de nome= na linha do rótulo
  printf '%s\n' "$1" | awk -v r="$2" -v k="$3=" '$1 == r { for (i = 2; i <= NF; i++) if (index($i, k) == 1) print substr($i, length(k) + 1) }'
}
sem_token() { # sem_token <saída> <rótulo>
  local s="$1" t vazou=""
  for t in "$JA" "$JB" "$JEXP"; do case "$s" in *"$t"*) vazou=1 ;; esac; done
  case "$s" in *assinatura*) vazou=1 ;; esac
  [ -z "$vazou" ] && ok "$2: nenhum token na saída" || falha "$2: token apareceu na saída"
}
novo_repo() { rm -rf "$TMP/$1"; mkdir -p "$TMP/$1"; (cd "$TMP/$1" && pwd -P); }
reset_log() { : > "$TMP/reqs.log"; }
log() { cat "$TMP/reqs.log"; }
REC="docs/security-audit/recibos"
cen_url() { printf '%s/idor-%s/api/pedidos/{id}' "$URL" "$1"; }
# cenario_sonda <repo> <cenário> <p> <v> <x> [args] — roda a sonda; SAIDA e RC ficam nas globais.
cenario_sonda() {
  local repo="$1" cen="$2" p="$3" v="$4" x="$5"; shift 5
  SAIDA="$(sonda "$repo" --env "$CONF" --url "$(cen_url "$cen")" --proprio "$p" --vitima "$v" --inexistente "$x" \
    --recibo "$REC/$cen.json" "$@")"; RC=$?
}
confere() { # confere <esperado> <descrição> <cenário> <p> <v> <x> — pela sonda e pelo gerador
  local esp="$1" desc="$2" cen="$3"; shift 3
  local repo; repo="$(novo_repo "r-$cen")"
  cenario_sonda "$repo" "$cen" "$@"
  local v; v="$(printf '%s\n' "$SAIDA" | sed -n 's/.*veredito=\([A-Z_]*\).*/\1/p' | head -1)"
  [ "$v" = "$esp" ] && [ "$RC" -eq 0 ] && ok "$desc: $esp (sonda, exit 0)" || falha "$desc: esperado $esp, veio '$v' exit $RC [$(printf '%s' "$SAIDA" | tr '\n' '|')]"
  local g; g="$(cd "$repo" && "$PYTHON" -I "$GERADOR" --recibo "$REC/$cen.json" 2>&1)"
  tem "veredito=$esp" "$g" "$desc: o gerador --recibo recalcula $esp"
}

echo "== 0. o script existe e o CI roda este teste =="
[ -f "$SONDA" ] && ok "sonda-idor.py existe" || falha "sonda-idor.py não existe ($SONDA)"
tem "bash tests/test-auditoria-sonda-idor.sh" "$(cat "$RAIZ/.github/workflows/ci.yml" 2>/dev/null)" "ci.yml tem o passo deste teste"
if [ -f "$SONDA" ]; then
  # Nada que desligue a verificação de certificado, e nada que dê pelo processo filho do curl.
  /usr/bin/grep -qE '_create_unverified_context|CERT_NONE|check_hostname *= *False|verify_mode' "$SONDA" \
    && falha "a sonda tem caminho para desligar a verificação de TLS" || ok "nenhum caminho para desligar a verificação de TLS"
  /usr/bin/grep -qE '^import (urllib\.request|requests)|ProxyHandler|getproxies|os\.environ' "$SONDA" \
    && falha "a sonda lê o ambiente ou usa cliente com proxy" || ok "a sonda não lê o ambiente nem usa cliente com proxy"
  sed -n '1p' "$SONDA" | /usr/bin/grep -q 'python' && ok "a primeira linha é shebang de python" || falha "sem shebang de python"
fi

echo "== 1. cenário real: três linhas, recibo, veredito =="
reset_log
REPO1="$(novo_repo repo1)"
cenario_sonda "$REPO1" real 1001 2002 9999
[ "$RC" -eq 0 ] && ok "sai 0 com as três leituras e o recibo" || falha "exit esperado 0, veio $RC [$SAIDA]"
for l in proprio vitima inexistente; do
  for k in http bytes cita_id forma nulos sha sha_norm; do
    [ -n "$(campo "$SAIDA" "$l" "$k")" ] && ok "linha $l traz $k=" || falha "linha $l sem $k="
  done
done
tem "inexistente http=404" "$SAIDA" "linha do inexistente com o status"
tem "# sonda-idor GET http://127.0.0.1:$PORTA/idor-real/api/pedidos/{id} chave=MATRIZ_JWT_A em " "$SAIDA" "cabeçalho com método, URL (rota sem id), chave e data"
tem "recibo=$REC/real.json" "$SAIDA" "imprime recibo=<caminho>"
tem "veredito=PROVA" "$SAIDA" "veredito PROVA no fim"
[ -f "$REPO1/$REC/real.json" ] && ok "o recibo foi gravado (pasta criada)" || falha "recibo não gravado"
[ "$("$PYTHON" -I "$TMP/chaves.py" "$REPO1/$REC/real.json" MATRIZ_JWT_A 2>&1)" = OK ] && ok "o recibo tem exatamente as chaves do contrato (json.load)" || falha "chaves do recibo fora do contrato"
g="$(cd "$REPO1" && "$PYTHON" -I "$GERADOR" --recibo "$REC/real.json" 2>&1)"; grc=$?
[ "$grc" -eq 0 ] && tem "veredito=PROVA" "$g" "o recibo passa no gerador --recibo" || falha "gerador recusou o recibo (exit $grc): $g"
nao_tem "cliente" "$SAIDA" "o corpo não aparece na saída"
nao_tem "sku" "$SAIDA" "nem nome de chave do corpo"
sem_token "$SAIDA" "cenário real"
reqs="$(log)"
[ "$(conta "GET /idor-real/api/pedidos/" "$reqs")" = 3 ] && ok "três GET" || falha "esperado 3 GET, veio $(conta "GET /idor-real/api/pedidos/" "$reqs")"
for id in 1001 2002 9999; do tem "GET /idor-real/api/pedidos/$id ua=kit-auditoria-sonda-idor/1 papel=A" "$reqs" "GET do id $id com o Bearer de A e o User-Agent da sonda"; done
for m in POST PUT PATCH DELETE HEAD; do nao_tem "$m " "$reqs" "nenhum $m"; done
ordem="$(printf '%s\n' "$reqs" | sed -n 's|^GET /idor-real/api/pedidos/\([0-9]*\) .*|\1|p' | tr '\n' ' ')"
[ "$ordem" = "1001 2002 9999 " ] && ok "ordem: próprio, vítima, inexistente" || falha "ordem das leituras: $ordem"
[ -z "$(ls -A "$TMP/tmp-s")" ] && ok "TMPDIR vazio: corpo nunca vai a disco" || falha "sobrou arquivo em TMPDIR: $(ls "$TMP/tmp-s")"
[ "$(cd "$REPO1" && find . -type f | tr '\n' ' ')" = "./$REC/real.json " ] && ok "o cwd só ganhou o recibo (sem .tmp-)" || falha "arquivos no cwd: $(cd "$REPO1" && find . -type f | tr '\n' ' ')"

echo "== 2. ids opacos: o recibo não leva id, corpo nem token =="
reset_log
REPO2="$(novo_repo repo2)"
SAIDA="$(sonda "$REPO2" --env "$CONF" --url "$URL/idor-opaco/api/pedidos/{id}" --proprio idp_QZX --vitima idv_QZX --inexistente idx_QZX --recibo "$REC/F3.json")"; RC=$?
tem "veredito=PROVA" "$SAIDA" "cenário opaco dá PROVA"
rec="$(cat "$REPO2/$REC/F3.json" 2>/dev/null)"
[ -n "$rec" ] && ok "recibo do cenário opaco gravado" || falha "recibo do cenário opaco ausente"
for w in idp_QZX idv_QZX idx_QZX cliente sku assinatura "$JA" "$JB"; do nao_tem "$w" "$rec" "o recibo não contém '${w:0:12}'"; done
for w in idp_QZX idv_QZX idx_QZX cliente sku; do nao_tem "$w" "$SAIDA" "a saída não contém '$w'"; done
sem_token "$SAIDA$rec" "cenário opaco"

echo "== 3. os 15 cenários dão o veredito de hoje, pela sonda e pelo gerador =="
confere PROVA        "IDOR verdadeiro"                          real      1001 2002 9999
confere NAO_PROVA    "(a) negativa que ecoa o id da vítima"     negativa  1001 2002 9999
confere PROVA        "(b) IDOR real com 404 que ecoa o id"      eco404    1001 2002 9999
confere INCONCLUSIVO "(c) id 7 só dentro de 10:17:30"           substr    88 7 9999
confere INCONCLUSIVO "id com ponto não é regex"                 regex     1001 2.02 9999
confere NAO_PROVA    "página genérica que ecoa o id"            generica  1001 2002 9999
confere NAO_PROVA    "vítima igual ao próprio"                  igual     1001 2002 9999
confere NAO_PROVA    "inexistente com a forma de registro"      fantasma  1001 2002 9999
confere PROVA_FRACA  "HTML nas três"                            html      1001 2002 9999
confere INCONCLUSIVO "negativa mascarada"                       mascarada 1001 2002 9999
confere NAO_PROVA    "negativa em HTML que ecoa o id"           htmlneg   1001 2002 9999
confere INCONCLUSIVO "campo opcional muda a forma"              opcional  1001 2002 9999
confere INCONCLUSIVO "HTML igual, muda só o eco do id"          ecoid     1001 2002 9999
confere INCONCLUSIVO "JSON igual, muda só o eco do id"          jsonecoid 1001 2002 9999
confere ROTA_SEM_ID  "rota que não devolve o id"                semid     1001 2002 9999

echo "== 4. medidas: cita_id é token, HTML é nao_json, mascarada conta nulos =="
R4="$(novo_repo r4)"
cenario_sonda "$R4" substr 88 7 9999
[ "$(campo "$SAIDA" vitima cita_id)" = 0 ] && ok "cita_id é token: 7 não casa dentro de 10:17:30" || falha "cita_id casou o id como substring"
cenario_sonda "$R4" html 1001 2002 9999
[ "$(campo "$SAIDA" vitima forma)" = nao_json ] && ok "corpo HTML sai forma=nao_json" || falha "HTML sem forma=nao_json"
[ "$(campo "$SAIDA" vitima nulos)" = "-" ] && ok "HTML sai nulos=-" || falha "HTML sem nulos=-"
cenario_sonda "$R4" mascarada 1001 2002 9999
[ "$(campo "$SAIDA" vitima nulos)" = 3 ] && ok "nulos conta as folhas anuladas (3)" || falha "nulos da vítima mascarada não é 3"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R4/$REC/html.json" leituras.vitima.nulos 2>&1)" = null ] && ok "no recibo, nulos do HTML é null" || falha "nulos do HTML não é null no recibo"

echo "== 5. token vencido: NADA_MEDIDO, um GET só, recibo com nao_enviada =="
reset_log
R5="$(novo_repo r5)"
SAIDA="$(cd "$R5" && env -i PATH="$PATH" HOME="$TMP/home-vencido" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$SONDA" --env "$TMP/home-vencido/.matriz-auditoria.conf" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/v.json" 2>&1)"; RC=$?
[ "$RC" -eq 3 ] && ok "sai 3" || falha "exit esperado 3, veio $RC"
tem "veredito=NADA_MEDIDO" "$SAIDA" "veredito NADA_MEDIDO"
tem "proprio http=401" "$SAIDA" "o próprio sai 401"
tem "vitima http=000 erro=nao_enviada" "$SAIDA" "a vítima não foi enviada"
[ "$(conta "GET " "$(log)")" = 1 ] && ok "o log do stub tem UM GET" || falha "esperado 1 GET, veio $(conta "GET " "$(log)")"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R5/$REC/v.json" leituras.vitima.erro 2>&1)" = nao_enviada ] && ok "recibo: vítima com erro nao_enviada" || falha "recibo sem nao_enviada na vítima"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R5/$REC/v.json" leituras.inexistente.erro 2>&1)" = nao_enviada ] && ok "recibo: inexistente com erro nao_enviada" || falha "recibo sem nao_enviada no inexistente"
sem_token "$SAIDA" "token vencido"

echo "== 6. uso inválido: exit 2, nada enviado, nada criado =="
uso_erro() { # uso_erro <descrição> <args...> — a sonda roda com os args dados, no repo vazio
  local desc="$1" repo; shift; repo="$(novo_repo r-uso)"; reset_log
  local s; s="$(sonda "$repo" "$@")"; local rc=$?
  [ "$rc" -eq 2 ] && ok "$desc: exit 2" || falha "$desc: exit esperado 2, veio $rc [$s]"
  case "$s" in sonda-idor:*) ok "$desc: mensagem da sonda" ;; *) falha "$desc: sem mensagem 'sonda-idor:' [$s]" ;; esac
  [ ! -s "$TMP/reqs.log" ] && ok "$desc: nada enviado" || falha "$desc: requisição saiu"
  [ -z "$(find "$repo" -type f)" ] && ok "$desc: nada gravado" || falha "$desc: arquivo criado"
  USO_SAIDA="$s"
}
U="$(cen_url real)"
uso_erro "conf sem a chave" --env "$TMP/home-vencido/.matriz-auditoria.conf" --chave MATRIZ_JWT_B --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "conf ausente" --env "$TMP/nao-existe.conf" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "id vazio" --env "$CONF" --url "$U" --proprio 1001 --vitima "" --inexistente 9999 --recibo "$REC/x.json"
uso_erro "dois ids iguais" --env "$CONF" --url "$U" --proprio 1001 --vitima 1001 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "id com barra" --env "$CONF" --url "$U" --proprio 1001 --vitima "20/02" --inexistente 9999 --recibo "$REC/x.json"
uso_erro "id não ASCII" --env "$CONF" --url "$U" --proprio 1001 --vitima "víti" --inexistente 9999 --recibo "$REC/x.json"
tem "%XX" "$USO_SAIDA" "id não ASCII: a mensagem pede a forma %XX"
uso_erro "url sem {id}" --env "$CONF" --url "$URL/idor-real/api/pedidos/1" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "url com userinfo" --env "$CONF" --url "http://usr:SENHAXYZ@127.0.0.1:$PORTA/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
nao_tem "SENHAXYZ" "$USO_SAIDA" "userinfo não é ecoado"
uso_erro "esquema file://" --env "$CONF" --url "file:///etc/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "url com fragmento" --env "$CONF" --url "$URL/api/{id}#x" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "parâmetro token" --env "$CONF" --url "$URL/api/{id}?token=SEGREDOXYZ" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
nao_tem "SEGREDOXYZ" "$USO_SAIDA" "o valor do parâmetro de segredo não é ecoado"
uso_erro "parâmetro access_token" --env "$CONF" --url "$URL/api/{id}?access_token=SEGREDOXYZ" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "parâmetro api-key" --env "$CONF" --url "$URL/api/{id}?api-key=SEGREDOXYZ" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
uso_erro "--recibo ausente" --env "$CONF" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999
uso_erro "--timeout fora da faixa" --env "$CONF" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json" --timeout 61
uso_erro "--teto-bytes fora da faixa" --env "$CONF" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json" --teto-bytes 10
uso_erro "--chave inválida" --env "$CONF" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json" --chave minuscula
uso_erro "flag desconhecida" --env "$CONF" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json" "--$JA"
sem_token "$USO_SAIDA" "flag desconhecida com token"
# Token mal formado no arquivo: nada enviado, e o valor nunca é ecoado.
for caso in 'abc def' 'abc"def' 'abc\def' 'tókén'; do
  printf 'MATRIZ_JWT_A=%s\n' "$caso" > "$TMP/ruim.conf"
  uso_erro "token '${caso:0:3}...' recusado" --env "$TMP/ruim.conf" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
  nao_tem "def" "$USO_SAIDA" "o valor do token não é ecoado"
done
printf 'MATRIZ_JWT_A=abc\rdef\n' > "$TMP/ruim.conf"
uso_erro "token com CR no meio" --env "$TMP/ruim.conf" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
printf 'MATRIZ_JWT_A=\n' > "$TMP/ruim.conf"
uso_erro "token vazio" --env "$TMP/ruim.conf" --url "$U" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"

echo "== 7. parâmetros author, keyword e design não são segredo =="
reset_log
R7="$(novo_repo r7)"
SAIDA="$(sonda "$R7" --env "$CONF" --url "$URL/idor-real/api/pedidos/{id}?author=1&keyword=2&design=3" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/a.json")"; RC=$?
[ "$RC" -eq 0 ] && tem "veredito=PROVA" "$SAIDA" "author, keyword e design aceitos" || falha "recusou parâmetro inocente (exit $RC) [$SAIDA]"
tem "GET /idor-real/api/pedidos/1001?author=1&keyword=2&design=3 " "$(log)" "a query vai na requisição"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R7/$REC/a.json" rota 2>&1)" = "/idor-real/api/pedidos/{id}?author&keyword&design" ] && ok "recibo: a query entra só com os nomes dos parâmetros" || falha "rota do recibo: $("$PYTHON" -I "$TMP/jget.py" "$R7/$REC/a.json" rota 2>&1)"

echo "== 8. {id} na query: três GET com o id na query, rota com nome={id} =="
reset_log
R8="$(novo_repo r8)"
SAIDA="$(sonda "$R8" --env "$CONF" --url "$URL/idor-real/api/pedidos?select=*&id={id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/q.json")"; RC=$?
tem "veredito=PROVA" "$SAIDA" "id na query dá PROVA"
for id in 1001 2002 9999; do tem "GET /idor-real/api/pedidos?select=*&id=$id " "$(log)" "GET com id=$id na query"; done
[ "$("$PYTHON" -I "$TMP/jget.py" "$R8/$REC/q.json" rota 2>&1)" = "/idor-real/api/pedidos?select&id={id}" ] && ok "recibo: outro parâmetro com valor sai só com o nome; o do id sai nome={id}" || falha "rota do recibo: $("$PYTHON" -I "$TMP/jget.py" "$R8/$REC/q.json" rota 2>&1)"

echo "== 9. formato do .conf (export, aspas, CRLF) e --chave =="
reset_log
R9="$(novo_repo r9)"
SAIDA="$(sonda "$R9" --env "$TMP/home-fmt/.matriz-auditoria.conf" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/f.json")"; RC=$?
[ "$RC" -eq 0 ] && tem "veredito=PROVA" "$SAIDA" "export, aspas simples e CRLF são lidos" || falha "conf formatado não lido (exit $RC) [$SAIDA]"
reset_log
SAIDA="$(sonda "$R9" --env "$TMP/home-fmt/.matriz-auditoria.conf" --chave MATRIZ_JWT_B --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/b.json")"; RC=$?
tem "papel=B" "$(log)" "--chave MATRIZ_JWT_B manda o Bearer de B (aspas duplas lidas)"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R9/$REC/b.json" chave 2>&1)" = MATRIZ_JWT_B ] && ok "o recibo grava o nome da chave" || falha "recibo sem chave=MATRIZ_JWT_B"
rec="$(cat "$R9/$REC/b.json" 2>/dev/null)"
nao_tem "$JB" "$rec" "o recibo não grava o valor da credencial"
sem_token "$SAIDA$rec" "--chave"

echo "== 10. id com [1-3] vai literal, sem expandir =="
reset_log
R10="$(novo_repo r10)"
SAIDA="$(sonda "$R10" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima '200[1-3]' --inexistente 9999 --recibo "$REC/g.json")"
reqs="$(log)"
tem "GET /idor-real/api/pedidos/200[1-3] " "$reqs" "o id com colchetes vai literal na URL"
for n in 2001 2002 2003; do nao_tem "pedidos/$n " "$reqs" "nenhum GET em id que ninguém pediu ($n)"; done
[ "$(conta "GET /idor-real/" "$reqs")" = 3 ] && ok "três requisições" || falha "esperado 3 GET, veio $(conta "GET /idor-real/" "$reqs")"
reset_log
sonda "$R10" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima '{2002,2003}' --inexistente 9999 --recibo "$REC/g.json" >/dev/null
tem "GET /idor-real/api/pedidos/{2002,2003} " "$(log)" "o id com chaves vai literal na URL"

echo "== 11. redirect não é seguido =="
reset_log
R11="$(novo_repo r11)"
SAIDA="$(sonda "$R11" --env "$CONF" --url "$URL/redir/api/pedidos/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/r.json")"; RC=$?
tem "veredito=NADA_MEDIDO" "$SAIDA" "302 no próprio sai NADA_MEDIDO"
tem "proprio http=302" "$SAIDA" "o status 302 é medido, não seguido"
[ "$(conta "GET /redir/" "$(log)")" = 1 ] && ok "um GET só na rota que redireciona" || falha "esperado 1 GET em /redir, veio $(conta "GET /redir/" "$(log)")"
nao_tem "GET /idor-real/" "$(log)" "o Location nunca é pedido"

echo "== 12. proxy do ambiente é ignorado =="
reset_log
R12="$(novo_repo r12)"
SAIDA="$(EXTRA_ENV="HTTP_PROXY=$URL http_proxy=$URL HTTPS_PROXY=$URL https_proxy=$URL ALL_PROXY=$URL all_proxy=$URL" \
  sonda "$R12" --env "$CONF" --url "http://127.0.0.1:$FECHADA/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/p.json")"; RC=$?
tem "proprio http=000 erro=rede" "$SAIDA" "porta fechada com proxy no ambiente: erro=rede"
[ ! -s "$TMP/reqs.log" ] && ok "nada chegou ao stub pelo proxy" || falha "requisição desviada para o proxy: $(head -1 "$TMP/reqs.log")"
[ "$RC" -eq 3 ] && ok "sai 3" || falha "exit esperado 3, veio $RC"

echo "== 13. corpo acima do teto: truncado =="
reset_log
R13="$(novo_repo r13)"
cenario_sonda "$R13" grande 1001 2002 9999 --teto-bytes 1024
tem "proprio http=200 bytes=1024" "$SAIDA" "bytes igual ao teto"
tem "truncado=sim" "$SAIDA" "linha marca truncado=sim"
nao_tem "limite=estrutura" "$SAIDA" "truncado por bytes não diz limite=estrutura"
tem "veredito=INCONCLUSIVO" "$SAIDA" "truncado é INCONCLUSIVO"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R13/$REC/grande.json" leituras.proprio.bytes 2>&1)" = 1024 ] && ok "recibo: bytes=1024" || falha "recibo sem bytes=1024"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R13/$REC/grande.json" leituras.proprio.truncado 2>&1)" = true ] && ok "recibo: truncado=true" || falha "recibo sem truncado=true"
[ -z "$(ls -A "$TMP/tmp-s")" ] && ok "TMPDIR continua vazio" || falha "sobrou arquivo em TMPDIR"

echo "== 14. servidor mudo e goteira: prazo =="
R14="$(novo_repo r14)"
t0=$SECONDS
SAIDA="$(sonda "$R14" --env "$CONF" --url "http://127.0.0.1:$MUDA/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/m.json" --timeout 1)"; RC=$?
dt=$((SECONDS - t0))
tem "proprio http=000 erro=timeout" "$SAIDA" "servidor mudo: erro=timeout"
[ "$RC" -eq 3 ] && ok "sai 3" || falha "exit esperado 3, veio $RC"
[ "$dt" -lt 15 ] && ok "terminou em ${dt}s (< 15)" || falha "demorou ${dt}s"
[ "$("$PYTHON" -I "$TMP/jget.py" "$R14/$REC/m.json" leituras.vitima.erro 2>&1)" = nao_enviada ] && ok "recibo do timeout: vítima nao_enviada" || falha "recibo do timeout sem nao_enviada"
t0=$SECONDS
SAIDA="$(sonda "$R14" --env "$CONF" --url "$URL/goteira/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/gt.json" --timeout 1)"; RC=$?
dt=$((SECONDS - t0))
tem "proprio http=000 erro=timeout" "$SAIDA" "goteira: erro=timeout (prazo total, não só o de cada recv)"
[ "$dt" -lt 20 ] && ok "goteira terminou em ${dt}s (< 20)" || falha "goteira demorou ${dt}s"
[ "$RC" -eq 3 ] && ok "goteira sai 3" || falha "goteira: exit esperado 3, veio $RC"

echo "== 15. TLS: certificado autoassinado falha fechado =="
if [ "$TLS" = 1 ]; then
  : > "$TMP/reqs-tls.log"
  R15="$(novo_repo r15)"
  SAIDA="$(sonda "$R15" --env "$CONF" --url "https://127.0.0.1:$(cat "$TMP/porta-tls")/idor-real/api/pedidos/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/t.json")"; RC=$?
  tem "proprio http=000 erro=tls" "$SAIDA" "autoassinado: erro=tls"
  [ "$RC" -eq 3 ] && ok "sai 3" || falha "exit esperado 3, veio $RC"
  [ ! -s "$TMP/reqs-tls.log" ] && ok "nenhum Authorization chegou ao stub (a verificação falha antes)" || falha "o stub TLS recebeu requisição"
  [ "$("$PYTHON" -I "$TMP/jget.py" "$R15/$REC/t.json" esquema 2>&1)" = https ] && ok "recibo: esquema https" || falha "recibo sem esquema https"
  sem_token "$SAIDA" "TLS"
else
  echo "  pulado: sem openssl para gerar o certificado autoassinado"
fi

echo "== 16. token fora do argv (ps) =="
R16="$(novo_repo r16)"
( cd "$R16" && exec env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$SONDA" --env "$CONF" \
    --url "http://127.0.0.1:$MUDA/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/ps.json" --timeout 4 >/dev/null 2>&1 ) &
PSPID=$!; PIDS="$PIDS $PSPID"
sleep 1
args="$(ps -o args= -p "$PSPID" 2>/dev/null)"
tem "sonda-idor.py" "$args" "ps enxerga a sonda"
nao_tem "$JA" "$args" "o token não está no argv"
nao_tem "assinatura" "$args" "nem o miolo do token"
kill "$PSPID" 2>/dev/null; wait "$PSPID" 2>/dev/null

echo "== 17. recibo: caminho inválido, diretório, symlink, pasta-pai symlink =="
R17="$(novo_repo r17)"
reset_log
saida="$(sonda "$R17" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo recibo.txt)"; rc=$?
[ "$rc" -eq 2 ] && ok "recibo sem .json: exit 2" || falha "recibo sem .json: exit $rc"
mkdir "$R17/dir.json"
saida="$(sonda "$R17" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo dir.json)"; rc=$?
[ "$rc" -eq 2 ] && ok "recibo que é diretório: exit 2" || falha "recibo diretório: exit $rc"
ln -s "$TMP/alvo-fora.json" "$R17/link.json"
saida="$(sonda "$R17" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo link.json)"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$TMP/alvo-fora.json" ] && ok "recibo que é symlink: exit 2 e nada escrito no alvo" || falha "recibo symlink: exit $rc, alvo existe=$([ -e "$TMP/alvo-fora.json" ] && echo sim || echo nao)"
mkdir -p "$R17/docs/security-audit" "$TMP/fora"
ln -s "$TMP/fora" "$R17/docs/security-audit/recibos"
saida="$(sonda "$R17" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/F3.json")"; rc=$?
[ "$rc" -eq 2 ] && [ -z "$(ls -A "$TMP/fora")" ] && ok "pasta-pai symlink para fora: exit 2 e nada gravado fora" || falha "pasta-pai symlink: exit $rc, fora=[$(ls "$TMP/fora")]"
[ ! -s "$TMP/reqs.log" ] && ok "em nenhum desses casos algo foi enviado" || falha "requisição saiu com recibo inválido"
saida="$(sonda "$R17" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "../fora-do-cwd.json")"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$(dirname "$R17")/fora-do-cwd.json" ] && ok "recibo fora do diretório atual: exit 2" || falha "recibo fora do cwd: exit $rc"

echo "== 18. recibo existente é substituído inteiro =="
R18="$(novo_repo r18)"
mkdir -p "$R18/$REC"; printf 'lixo antigo que nao e json' > "$R18/$REC/F3.json"
cenario_sonda "$R18" real 1001 2002 9999
sonda "$R18" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/F3.json" >/dev/null
[ "$("$PYTHON" -I "$TMP/chaves.py" "$R18/$REC/F3.json" MATRIZ_JWT_A 2>&1)" = OK ] && ok "o recibo antigo foi trocado pela nova medição" || falha "recibo não substituído"
[ -z "$(find "$R18/$REC" -name '*.tmp-*')" ] && ok "nenhum .tmp- sobrou na pasta do recibo" || falha "sobrou temporário"

echo "== 19. sonda sozinha, sem o gerador irmão: NAO_CALCULADO =="
mkdir -p "$TMP/solo"; cp "$SONDA" "$TMP/solo/sonda-idor.py" 2>/dev/null
R19="$(novo_repo r19)"
SAIDA="$(cd "$R19" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$TMP/solo/sonda-idor.py" --env "$CONF" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/s.json" 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && ok "mede e sai 0" || falha "sonda sozinha: exit $RC"
tem "veredito=NAO_CALCULADO" "$SAIDA" "imprime veredito=NAO_CALCULADO"
tem "gerar-relatorio.py não está ao lado da sonda" "$SAIDA" "diz que o gerador irmão não existe"
nao_tem "python3 docs/security-audit/gerar-relatorio.py" "$SAIDA" "não manda rodar um comando que falha (docs/security-audit/gerar-relatorio.py pode não existir)"
[ -f "$R19/$REC/s.json" ] && ok "o recibo foi gravado" || falha "recibo não gravado"
# Gerador irmão presente mas que falha: a linha cita o caminho dele, o que a sonda tentou.
mkdir -p "$TMP/solo2"; cp "$SONDA" "$TMP/solo2/sonda-idor.py" 2>/dev/null
printf 'import sys\nsys.exit(1)\n' > "$TMP/solo2/gerar-relatorio.py"
R19="$(novo_repo r19b)"
SAIDA="$(cd "$R19" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$TMP/solo2/sonda-idor.py" --env "$CONF" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/s.json" 2>&1)"; RC=$?
tem "veredito=NAO_CALCULADO" "$SAIDA" "gerador que falha: NAO_CALCULADO"
tem "$TMP/solo2/gerar-relatorio.py --recibo $REC/s.json" "$SAIDA" "cita o caminho do gerador irmão que tentou"

echo "== 20. /usr/bin/python3: cenário real e gerador com o Python 3.9 do sistema =="
SYSPY=/usr/bin/python3
if [ -x "$SYSPY" ] && "$SYSPY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>/dev/null \
   && [ "$(command -v "$PYTHON")" != "$SYSPY" ]; then
  R20="$(novo_repo r20)"
  SAIDA="$(cd "$R20" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$SYSPY" -I "$SONDA" --env "$CONF" \
    --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/sys.json" 2>&1)"; RC=$?
  [ "$RC" -eq 0 ] && tem "veredito=PROVA" "$SAIDA" "$($SYSPY -c 'import sys; print("python %d.%d" % sys.version_info[:2])'): sonda dá PROVA" || falha "sonda com $SYSPY: exit $RC [$SAIDA]"
  g="$(cd "$R20" && "$SYSPY" -I "$GERADOR" --recibo "$REC/sys.json" 2>&1)"
  tem "veredito=PROVA" "$g" "gerador --recibo com $SYSPY dá PROVA"
else
  echo "  pulado: /usr/bin/python3 ausente, menor que 3.9 ou é o mesmo interpretador"
fi

echo "== 21. reference: bloco bash da seção IDOR, sem ler()/medir(), tabela de vereditos =="
# Guarda: enquanto o reference ainda traz ler(), estas asserções são do lote L4 e ficam
# pendentes (6 asserções). Quando o texto muda, passam a cobrar sozinhas.
PENDENTES=6
if /usr/bin/grep -q 'ler()' "$REFMD" 2>/dev/null; then
  echo "  pendente do L4: $PENDENTES asserções"
else
  awk '/^## IDOR diferencial/{a=1} a && /^```bash/{b=1; next} b && /^```/{exit} b' "$REFMD" > "$TMP/bloco.sh"
  [ -s "$TMP/bloco.sh" ] && ok "bloco bash da seção IDOR extraído" || falha "não achei o bloco bash da seção IDOR diferencial"
  for SH in bash zsh; do
    command -v "$SH" >/dev/null 2>&1 || { echo "  $SH não instalado: pulado"; continue; }
    RB="$(novo_repo "r-bloco-$SH")"; reset_log
    saida="$(cd "$RB" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" BASE="$URL/idor-real" \
      ID_PROPRIO=1001 ID_VITIMA=2002 ID_INEXISTENTE=9999 CLAUDE_PLUGIN_ROOT="$RAIZ/plugin" "$SH" "$TMP/bloco.sh" 2>&1)"
    case "$saida" in *veredito=PROVA*) ok "$SH: o bloco do reference, como está escrito, dá veredito=PROVA" ;; *) falha "$SH: bloco sem veredito=PROVA [$(printf '%s' "$saida" | tr '\n' '|')]" ;; esac
  done
  /usr/bin/grep -qE 'ler\(\)|medir\(\)' "$REFMD" && falha "o reference ainda cita ler() ou medir()" || ok "o reference não cita ler() nem medir()"
  com="$(/usr/bin/grep -nE '(^|[[:space:]])#.*[<>]' "$TMP/bloco.sh")"
  [ -z "$com" ] && ok "nenhum comentário do bloco tem < ou >" || falha "comentário com < ou > no bloco: $com"
  VER="$("$PYTHON" -I "$TMP/vereditos.py" "$GERADOR" 2>/dev/null)"
  tabela="$(awk '/^## IDOR diferencial/{a=1; next} a && /^## /{exit} a' "$REFMD")"
  falta=""
  for v in $VER; do case "$tabela" in *"\`$v\`"*) ;; *) falta="$falta $v" ;; esac; done
  [ -n "$VER" ] && [ -z "$falta" ] && ok "cada veredito de VEREDITOS_IDOR aparece entre crases" || falha "vereditos fora do reference:$falta"
  sobra=""
  for t in $(printf '%s\n' "$tabela" | /usr/bin/grep -oE '`[A-Z]+(_[A-Z]+)+`' | tr -d '`' | sort -u); do
    case " $(printf '%s' "$VER" | tr '\n' ' ') " in *" $t "*) ;; *) sobra="$sobra $t" ;; esac
  done
  [ -z "$sobra" ] && ok "nenhum token em maiúsculas com sublinhado fora da constante" || falha "tokens fora de VEREDITOS_IDOR:$sobra"
fi

echo "== 22. resposta hostil do alvo: memória, prazo e parse =="
# medida <interpretador> <repo> <saída> <rota> [args da sonda] — "<rss MB> <segundos> <rc>"
medida() {
  local py="$1" repo="$2" out="$3" rota="$4"; shift 4
  ( cd "$repo" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$TMP/medir.py" 50 "$out" "$py" -I "$SONDA" \
      --env "$CONF" --url "$URL/$rota/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/h.json" "$@" )
}
R22="$(novo_repo r22)"
m="$(medida "$PYTHON" "$R22" "$TMP/h22.out" hostil-chaves --timeout 5)"
mb="${m%% *}"; resto="${m#* }"; seg="${resto%% *}"; rc22="${resto##* }"
[ "$mb" -lt 300 ] && ok "chave de 100 KB com 4 mil filhos (corpo de 134 KB): pico de ${mb} MB (< 300)" || falha "memória estourou: ${mb} MB com um corpo de 134 KB (custo K x N)"
[ "$seg" -lt 20 ] && ok "terminou em ${seg}s" || falha "demorou ${seg}s"
[ "$rc22" -eq 0 ] && ok "sai 0 (as três leituras responderam)" || falha "exit $rc22 [$(cat "$TMP/h22.out")]"
h22="$(cat "$TMP/h22.out")"
tem "proprio http=200" "$h22" "o corpo hostil é medido"
tem "truncado=sim limite=estrutura" "$h22" "truncado por estrutura diz limite=estrutura"
[ "$(campo "$h22" proprio forma)" = nao_json ] && ok "estrutura além do limite: forma=nao_json" || falha "forma do corpo hostil: $(campo "$h22" proprio forma)"
tem "veredito=INCONCLUSIVO" "$h22" "corpo além do limite cai em INCONCLUSIVO, nunca em PROVA"
nao_tem "veredito=PROVA" "$h22" "nunca PROVA nem PROVA_FRACA"
g="$(cd "$R22" && "$PYTHON" -I "$GERADOR" --recibo "$REC/h.json" 2>&1)"
tem "veredito=INCONCLUSIVO" "$g" "o gerador aceita o recibo e dá INCONCLUSIVO"

# Literal numérico gigante: o json.loads do 3.9 leva minutos para converter; o parse tem de ser recusado antes.
for py in "$(command -v "$PYTHON")" /usr/bin/python3; do
  [ -x "$py" ] || continue
  [ "$py" = /usr/bin/python3 ] && [ "$(command -v "$PYTHON")" = "$py" ] && continue
  v="$("$py" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
  R22="$(novo_repo r22d)"
  m="$(medida "$py" "$R22" "$TMP/d22.out" hostil-digitos --timeout 1)"
  resto="${m#* }"; seg="${resto%% *}"; rc22="${resto##* }"
  d22="$(cat "$TMP/d22.out")"
  [ "$rc22" -ne 124 ] && [ "$seg" -lt 20 ] && ok "python $v: 1,5 MB de dígitos num literal: terminou em ${seg}s" || falha "python $v: literal numérico gigante segurou a sonda (${seg}s, rc $rc22)"
  [ "$(campo "$d22" proprio forma)" = nao_json ] && ok "python $v: literal gigante vira forma=nao_json (igual em toda versão)" || falha "python $v: forma do literal gigante: $(campo "$d22" proprio forma) [$d22]"
  tem "limite=estrutura" "$d22" "python $v: literal gigante diz limite=estrutura"
done

echo "== 23. resposta cortada e lixo do servidor =="
R23="$(novo_repo r23)"
for rota in curto chunk-curto; do
  SAIDA="$(sonda "$R23" --env "$CONF" --url "$URL/$rota/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/c.json")"; RC=$?
  tem "proprio http=000 erro=rede" "$SAIDA" "$rota: resposta mais curta que o prometido sai erro=rede, não medida"
  [ "$RC" -eq 3 ] && ok "$rota: sai 3" || falha "$rota: exit esperado 3, veio $RC"
done
# Nenhuma mensagem de exceção (que pode trazer texto do servidor) vai para stdout nem stderr.
for rota in lixo versao status; do
  SAIDA="$(sonda "$R23" --env "$CONF" --url "$URL/lixo/$rota/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/l.json")"; RC=$?
  tem "proprio http=000 erro=rede" "$SAIDA" "$rota: resposta que não é HTTP sai erro=rede"
  nao_tem "SEGREDO_DO_SERVIDOR_XYZ" "$SAIDA" "$rota: o texto do servidor não chega a stdout nem a stderr"
  nao_tem "Traceback" "$SAIDA" "$rota: sem traceback"
  nao_tem "SEGREDO_DO_SERVIDOR_XYZ" "$(cat "$R23/$REC/l.json")" "$rota: nem ao recibo"
done

echo "== 24. --recibo só em docs/security-audit/recibos/, nome só [A-Za-z0-9._/-] =="
R24="$(novo_repo r24)"
printf '{"name":"app-do-cliente"}\n' > "$R24/package.json"
mkdir -p "$R24/docs/security-audit" "$R24/fora"
printf 'do cliente\n' > "$R24/docs/security-audit/notas.json"
reset_log
for alvo in package.json docs/x.json docs/security-audit/x.json docs/security-audit/notas.json src/novo/dir/x.json \
            docs/security-audit/recibos-x/a.json "$R24/package.json" docs/security-audit/recibos/../x.json; do
  s="$(sonda "$R24" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$alvo")"; rc=$?
  [ "$rc" -eq 2 ] && ok "--recibo $alvo: exit 2" || falha "--recibo $alvo: exit esperado 2, veio $rc [$s]"
done
[ ! -s "$TMP/reqs.log" ] && ok "nada foi enviado em nenhuma recusa" || falha "requisição saiu com recibo fora da pasta"
[ "$(cat "$R24/package.json")" = '{"name":"app-do-cliente"}' ] && ok "package.json do cliente intacto" || falha "package.json foi sobrescrito"
[ "$(cat "$R24/docs/security-audit/notas.json")" = "do cliente" ] && ok "arquivo do cliente em docs/security-audit intacto" || falha "arquivo do cliente sobrescrito"
[ ! -e "$R24/src" ] && [ ! -e "$R24/docs/x.json" ] && ok "nenhuma pasta nova fora de recibos/" || falha "pasta criada fora de recibos/"
# docs como symlink para fora: o caminho passa no teste léxico e tem de cair no do symlink
ln -s "$R24/fora" "$R24/docs/security-audit/recibos"
s="$(sonda "$R24" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/a.json")"; rc=$?
[ "$rc" -eq 2 ] && [ -z "$(ls -A "$R24/fora")" ] && ok "recibos/ symlink dentro do próprio repo: exit 2, nada gravado" || falha "recibos/ symlink: exit $rc"
rm "$R24/docs/security-audit/recibos"
# a pasta e as subpastas dela são o destino válido
SAIDA="$(sonda "$R24" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/sub/pasta/F3.json")"; RC=$?
[ "$RC" -eq 0 ] && [ -f "$R24/$REC/sub/pasta/F3.json" ] && ok "subpasta de recibos/: exit 0 e recibo gravado" || falha "subpasta de recibos/: exit $RC [$SAIDA]"
SAIDA="$(sonda "$R24" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$R24/$REC/abs.json")"; RC=$?
[ "$RC" -eq 0 ] && [ -f "$R24/$REC/abs.json" ] && ok "caminho absoluto dentro de recibos/: exit 0" || falha "absoluto em recibos/: exit $RC [$SAIDA]"
# nome: só [A-Za-z0-9._/-]; o valor recusado não é ecoado
reset_log
for nome in "$REC/a
veredito=PROVA passo=3 motivo=FORJADO.json" "$REC/a b.json" "$REC/$(printf 'a\033[2Jb').json" "$REC/açúcar.json" "$REC/a\$x.json"; do
  s="$(sonda "$R24" --env "$CONF" --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$nome")"; rc=$?
  [ "$rc" -eq 2 ] && ok "nome com caractere fora de [A-Za-z0-9._/-]: exit 2" || falha "nome torto: exit esperado 2, veio $rc [$s]"
  nao_tem "FORJADO" "$s" "o nome recusado não é ecoado (sem linha forjada)"
  case "$s" in *"$(printf '\033')"*) falha "ESC do nome foi ecoado" ;; *) ok "sem ESC na saída" ;; esac
done
[ ! -s "$TMP/reqs.log" ] && ok "nome torto: nada enviado" || falha "nome torto: requisição saiu"

echo "== 25. o temporário de outro processo nunca é apagado =="
mkdir -p "$TMP/r25/$REC"
cat > "$TMP/tmp25.py" <<'EOF'
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1]); s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)
os.chdir(sys.argv[2]); s.os.getpid = lambda: 4242
alvo, pai, base = s.preparar_destino("docs/security-audit/recibos/F.json")
pre = os.path.join(pai, "F.json.tmp-4242")
open(pre, "w").write("do outro processo")
try:
    s.gravar_recibo(alvo, pai, base, {"a": 1})
    print("sem erro")
except OSError:
    print("OSError")
print("preexistente" if os.path.exists(pre) and open(pre).read() == "do outro processo" else "apagado")
print("gravou" if os.path.exists(alvo) else "nao gravou")
EOF
r25="$("$PYTHON" -I "$TMP/tmp25.py" "$SONDA" "$(cd "$TMP/r25" && pwd -P)" 2>&1 | tr '\n' ' ')"
[ "$r25" = "OSError preexistente nao gravou " ] && ok "colisão de nome do temporário: erro, e o arquivo alheio fica" || falha "temporário alheio: $r25"

echo "== 26. URL torta é uso inválido; PYTHONIOENCODING=ascii não derruba depois de gravar =="
uso_erro "url com colchete aberto" --env "$CONF" --url "http://[::1/a/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
nao_tem "erro interno" "$USO_SAIDA" "URL torta não cai no erro interno"
R26="$(novo_repo r26)"
SAIDA="$(cd "$R26" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" PYTHONIOENCODING=ascii "$PYTHON" "$SONDA" --env "$CONF" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/e.json" 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && ok "saída em ascii: exit 0" || falha "saída em ascii: exit $RC [$SAIDA]"
nao_tem "erro interno" "$SAIDA" "saída em ascii: sem erro interno"
tem "veredito=PROVA" "$SAIDA" "saída em ascii: o veredito sai"
SAIDA="$(cd "$R26" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" PYTHONIOENCODING=ascii "$PYTHON" "$SONDA" --env "$TMP/nao-existe.conf" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/e.json" 2>&1)"; RC=$?
[ "$RC" -eq 2 ] && nao_tem "Traceback" "$SAIDA" "saída em ascii: uso inválido sai 2, sem traceback" || falha "saída em ascii, uso inválido: exit $RC [$SAIDA]"

echo "== 26b. rota que o gerador recusaria: a sonda recusa antes de enviar (paridade com o gerador) =="
for sufixo in "m;v=1/{id}" "ok/Pedidos(id={id})" "a/b=c/{id}"; do
  uso_erro "rota com '=' no caminho ($sufixo)" --env "$CONF" --url "$URL/idor-real/$sufixo" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/x.json"
  tem "'='" "$USO_SAIDA" "rota com '=' ($sufixo): a mensagem diz o motivo"
done
cat > "$TMP/paridade.py" <<'EOF'
import importlib.util, json, os, subprocess, sys
sys.dont_write_bytecode = True
sonda, gerador, base, repo, lista = sys.argv[1:6]
spec = importlib.util.spec_from_file_location("s", sonda); s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)
rec = json.load(open(base))
pasta = os.path.join(repo, "docs", "security-audit", "recibos"); os.makedirs(pasta, exist_ok=True)
for url in open(lista).read().split("\n"):
    if not url:
        continue
    try:
        rota = s.preparar_url(url, False)[4]   # a rota que a sonda gravaria
    except s.Uso:
        print("PULA", url); continue
    try:
        s.preparar_url(url); recusa = False
    except s.Uso:
        recusa = True
    rec["rota"] = rota
    json.dump(rec, open(os.path.join(pasta, "p.json"), "w"))
    out = subprocess.run([sys.executable, "-I", gerador, "--recibo", "docs/security-audit/recibos/p.json"],
                         cwd=repo, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True).stdout
    invalido = "RECIBO_INVALIDO" in out
    print("%s sonda_recusa=%s gerador_invalido=%s %s" % ("OK" if recusa == invalido else "DIVERGE", recusa, invalido, url))
EOF
cat > "$TMP/urls-paridade.txt" <<'EOF'
http://127.0.0.1:1/a/{id}
http://127.0.0.1:1/m;v=1/{id}
http://127.0.0.1:1/a/{id};v=1
http://127.0.0.1:1/ok/Pedidos(id={id})
http://127.0.0.1:1/a/b=c/{id}
http://127.0.0.1:1/a/{id}?x=1
http://127.0.0.1:1/a?id={id}
http://127.0.0.1:1/a?select=*&id={id}
http://127.0.0.1:1/a?id={id}&filter=eq.1
http://127.0.0.1:1/a/{id}?q=a%20b
http://127.0.0.1:1/a%20b/{id}
http://127.0.0.1:1/a%3Db/{id}
http://127.0.0.1:1/a?id=x{id}
http://127.0.0.1:1/a/{id}?flag
http://127.0.0.1:1/a/{id}?=1
http://127.0.0.1:1/a/{id}?&&
http://127.0.0.1:1/a/{id}?a==b
EOF
RPAR="$(novo_repo r-paridade)"
PAR="$("$PYTHON" -I "$TMP/paridade.py" "$SONDA" "$GERADOR" "$REPO1/$REC/real.json" "$RPAR" "$TMP/urls-paridade.txt" 2>&1)"
nao_tem "DIVERGE" "$PAR" "paridade: a sonda recusa se e só se o gerador recusa o recibo que ela gravaria"
[ "$(conta "OK sonda_recusa=True gerador_invalido=True" "$PAR")" -ge 4 ] && ok "paridade: pelo menos 4 URLs recusadas pelos dois" || falha "paridade: recusas dos dois [$PAR]"
[ "$(conta "OK sonda_recusa=False gerador_invalido=False" "$PAR")" -ge 10 ] && ok "paridade: pelo menos 10 URLs aceitas pelos dois" || falha "paridade: aceitas pelos dois [$PAR]"

echo "== 26c. MAX_CAMINHOS: 20000 caminhos passam, 20001 viram limite=estrutura =="
R26C="$(novo_repo r26c)"
SAIDA="$(sonda "$R26C" --env "$CONF" --url "$URL/caminhos-20000/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/c.json")"
[ "$(campo "$SAIDA" proprio forma)" != nao_json ] && [ -n "$(campo "$SAIDA" proprio forma)" ] && ok "20000 caminhos distintos: a forma é medida" || falha "20000 caminhos: forma $(campo "$SAIDA" proprio forma) [$SAIDA]"
nao_tem "truncado=sim" "$SAIDA" "20000 caminhos: não é truncado"
SAIDA="$(sonda "$R26C" --env "$CONF" --url "$URL/caminhos-20001/api/{id}" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/c.json")"
[ "$(campo "$SAIDA" proprio forma)" = nao_json ] && ok "20001 caminhos distintos: forma=nao_json" || falha "20001 caminhos: forma $(campo "$SAIDA" proprio forma) [$SAIDA]"
tem "truncado=sim limite=estrutura" "$SAIDA" "20001 caminhos: truncado por estrutura, com o motivo"

echo "== 26d. erro interno: a mensagem da exceção nunca vai para stdout nem stderr =="
cat > "$TMP/quebra.py" <<'EOF'
import runpy, sys, time
def boom(*a, **k):
    raise RuntimeError("SEGREDO_DA_EXCECAO_XYZ")
time.strftime = boom   # depois de validar tudo e antes de enviar: erro interno do processo
sonda = sys.argv[1]
sys.argv = ["sonda-idor.py"] + sys.argv[2:]
runpy.run_path(sonda, run_name="__main__")
EOF
R26D="$(novo_repo r26d)"; reset_log
SAIDA="$(cd "$R26D" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$TMP/quebra.py" "$SONDA" --env "$CONF" \
  --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/q.json" 2>&1)"; RC=$?
[ "$RC" -eq 3 ] && ok "erro interno sai 3" || falha "erro interno: exit esperado 3, veio $RC [$SAIDA]"
tem "sonda-idor: erro interno (RuntimeError)" "$SAIDA" "erro interno diz só o tipo da exceção"
nao_tem "SEGREDO_DA_EXCECAO_XYZ" "$SAIDA" "a mensagem da exceção não chega a stdout nem a stderr"
nao_tem "Traceback" "$SAIDA" "erro interno: sem traceback"

echo "== 26e. subpasta de um repo git: aviso de uma linha, sem recusar =="
if command -v git >/dev/null 2>&1; then
  RGIT="$(novo_repo r26e)"; git init -q "$RGIT" >/dev/null 2>&1; mkdir -p "$RGIT/apps/web"; reset_log
  avisa() { # avisa <cwd> — só o stderr da sonda (a saída padrão descartada); RC fica na global
    ERR="$(cd "$1" && env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp-s" "$PYTHON" -I "$SONDA" --env "$CONF" \
      --url "$(cen_url real)" --proprio 1001 --vitima 2002 --inexistente 9999 --recibo "$REC/w.json" 2>&1 >/dev/null)"; RC=$?
  }
  avisa "$RGIT/apps/web"
  [ "$RC" -eq 0 ] && ok "subpasta: não recusa (exit 0)" || falha "subpasta: exit $RC [$ERR]"
  tem "só aceita este recibo gravado a partir da raiz do repo" "$ERR" "subpasta: avisa que o --verificar só aceita da raiz"
  [ "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" = 1 ] && ok "subpasta: o aviso é uma linha" || falha "subpasta: aviso com mais de uma linha [$ERR]"
  [ -f "$RGIT/apps/web/$REC/w.json" ] && ok "subpasta: o recibo é gravado mesmo assim" || falha "subpasta: recibo não gravado"
  avisa "$RGIT"
  [ -z "$ERR" ] && ok "raiz do repo: sem aviso" || falha "raiz do repo avisou [$ERR]"
  avisa "$(novo_repo r26e-sem-git)"
  [ -z "$ERR" ] && ok "diretório sem git: sem aviso" || falha "sem git avisou [$ERR]"
else
  ok "git ausente: aviso de subpasta não testado"
fi

echo "== 27. ao fim, TMPDIR segue vazio =="
[ -z "$(ls -A "$TMP/tmp-s")" ] && ok "TMPDIR vazio depois de todas as execuções" || falha "sobrou em TMPDIR: $(ls "$TMP/tmp-s")"

echo "== 28. texto da skill: o fluxo escrito leva a um --verificar verde =="
SKMD="$SK/SKILL.md"
bloco_fase6="$(awk '/^```bash/{b=1; next} b && /^```/{exit} b' "$SKMD")"
lg="$(printf '%s\n' "$bloco_fase6" | /usr/bin/grep -nF -- 'denominador.py" --root . --gravar docs/security-audit/findings.json' | cut -d: -f1)"
lv="$(printf '%s\n' "$bloco_fase6" | /usr/bin/grep -nF -- '--verificar --raiz .' | cut -d: -f1)"
[ -n "$lg" ] && [ -n "$lv" ] && [ "$lg" -lt "$lv" ] && ok "SKILL.md: o bloco da Fase 6 grava o denominador antes do --verificar" || falha "SKILL.md: bloco da Fase 6 sem o --gravar antes do --verificar [$lg/$lv]"
/usr/bin/grep -qF -- '`recibos`' "$SKMD" && ok "SKILL.md: a lista do que a skill escreve cita recibos" || falha "SKILL.md não cita recibos entre as escritas permitidas"
/usr/bin/grep -qF -- 'dois testes' "$SKMD" && falha "SKILL.md ainda crava 'dois testes'" || ok "SKILL.md não crava o número de testes"
antes_idor="$(awk '/^## IDOR diferencial/{exit} 1' "$REFMD")"
tem 'cp "${CLAUDE_PLUGIN_ROOT}/skills/auditoria-seguranca/scripts/gerar-relatorio.py" docs/security-audit/' "$antes_idor" "corroborar: o gerador é copiado antes da primeira sonda"
tem 'mkdir -p docs/security-audit/recibos' "$antes_idor" "corroborar: a pasta de recibos nasce antes da primeira sonda"
tem 'raiz do repo' "$antes_idor" "corroborar: sonda e matriz rodam da raiz do repo"
linha_nada="$(/usr/bin/grep -F '| `NADA_MEDIDO` |' "$REFMD")"
tem 'apague o recibo' "$linha_nada" "corroborar: NADA_MEDIDO manda apagar o recibo"
tem 'mediu de novo, grava de novo' "$(cat "$REFMD")" "corroborar: recibo não se edita"
tem 'pela sonda ou pela matriz' "$(cat "$SK/references/regras-de-ferro.md")" "regras de ferro: corroborado por requisição só pela sonda ou pela matriz"
tem 'rodam da raiz' "$(cat "$SK/references/fase-0-stack.md")" "fase 0: sonda, matriz e --gravar rodam da raiz do repo"
nao_tem 'como não medido' "$(cat "$SK/references/a1-a3-inquilino-permissao-idor.md")" "A3: o estado da cobertura é o literal nao_medido"

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; exit 0; fi
echo "FALHOU ($falhas)"; exit 1
