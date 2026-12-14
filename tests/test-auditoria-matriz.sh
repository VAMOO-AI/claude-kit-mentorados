#!/usr/bin/env bash
# A matriz de RLS da auditoria-seguranca mede sem vazar token e sem escrever fora da máquina local.
#
# O `matriz-supabase.sh` é o caminho repetível para subir um achado de RLS de `lido` para
# `corroborado`: conta linhas por papel (anon, A, B, admin) com `Prefer: count=exact`. A saída
# vai para a conversa e para o campo `fonte` do findings.json, então quatro coisas não podem
# falhar, e este teste prova cada uma contra um PostgREST de mentira em 127.0.0.1:
#
#   1. a leitura sai certa por papel, e 401/403 aparece como "negado", não como zero;
#   2. nenhum JWT nem a anon key aparecem no stdout ou no stderr, nem no caminho de erro;
#   3. `--escrita` contra host que não é localhost/127.0.0.1/[::1] sai ≠ 0 SEM chamar o curl
#      (um curl falso no PATH grava cada chamada; o arquivo tem que ficar vazio), inclusive
#      nas formas que enganam um teste ingênuo de string (userinfo, subdomínio, caminho);
#   4. erro de conexão vira "não medido", nunca 0;
#   5. "negado" só sai quando a API negou a policy: 401 em papel que manda JWT (token expirado ou
#      recusado), apikey inválida e 401/403 da borda (HTML do WAF) saem "não medido", senão a
#      matriz inteira "negado" de um token vencido passaria por medição (casos 13 a 15).
#
# O IDOR diferencial (medição, veredito e o bloco do reference) é testado em
# `tests/test-auditoria-sonda-idor.sh`. O caso 20 passa cada exemplo de `fonte` do reference
# pelo `--verificar` do gerador.
#
# O teste não aborta quando o script falta: roda todos os casos e conta as falhas, para que a
# execução antes do script mostre cada asserção caindo.
#
# Uso: bash tests/test-auditoria-matriz.sh [caminho-do-matriz-supabase.sh]
# shellcheck disable=SC2015  # `[ ] && ok || falha`: ok só imprime, não falha.
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${1:-$RAIZ/plugin/skills/auditoria-seguranca/scripts/matriz-supabase.sh}"
REFMD="$RAIZ/plugin/skills/auditoria-seguranca/references/corroborar-dinamico.md"

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/auditoria-matriz.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
MOCK_PID=""; DRIP_PID=""
trap '[ -n "$MOCK_PID" ] && { kill "$MOCK_PID" 2>/dev/null; wait "$MOCK_PID" 2>/dev/null; }; [ -n "$DRIP_PID" ] && { kill "$DRIP_PID" 2>/dev/null; wait "$DRIP_PID" 2>/dev/null; }; rm -rf "$TMP"' EXIT
ok()      { printf '  ok    %s\n' "$1"; }
falha()   { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
tem()     { case "$2" in *"$1"*) ok "$3" ;; *) falha "$3 (não achei '$1')" ;; esac; }
nao_tem() { case "$2" in *"$1"*) falha "$3 (achei '$1')" ;; *) ok "$3" ;; esac; }

[ -f "$SCRIPT" ] || echo "AVISO: script não encontrado ($SCRIPT); todos os casos vão falhar"

# Tokens falsos montados na hora: literal com cara de JWT no fonte reprova os scanners do repo.
b64url() { printf '%s' "$1" | base64 | tr '+/' '-_' | tr -d '=\n'; }
jwt() { # payload montado com printf: `{a,b}` solto sofre brace expansion e quebra o JWT em 4 partes
  local payload; payload="$(printf '{"role":"%s","sub":"%s"}' "$1" "$2")"
  printf '%s.%s.%s' "$(b64url '{"alg":"HS256","typ":"JWT"}')" "$(b64url "$payload")" "FALSO$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')assinatura$RANDOM"
}
ANON="$(jwt anon anonimo)"
[ "$(printf '%s' "$ANON" | tr -cd . | wc -c | tr -d ' ')" = 2 ] || { echo "JWT falso malformado"; exit 2; }
JA="$(jwt authenticated usuarioa)"
JB="$(jwt authenticated usuariob)"
JADM="$(jwt authenticated administrador)"
JEXP="$(jwt authenticated vencido)"        # o mock conhece e trata como expirado
ANON_RUIM="$(jwt anon desconhecida)"       # apikey que o mock não conhece
# Publishable key nova: não é JWT. O gateway não aceita no Bearer; vai só na apikey.
PUB="sb_publishable_FALSO$(printf 'p%.0s' $(seq 1 20))assinatura"

# O PostgREST de mentira: Content-Range diferente por JWT, 401 para o anon na tabela "segredo",
# 200 sem Content-Range na tabela "semrange", 403 text/html (a borda) na tabela "borda". Como o
# PostgREST, a negativa da API vem com content-type JSON: 401 para JWT expirado, e na tabela
# "restrita" (sem privilégio) 401 para o anon e 403 para quem está autenticado. Como o gateway,
# apikey desconhecida leva 401 JSON em tudo. Responde também o /auth/v1/settings do controle da
# apikey (o arquivo de modo troca a resposta: 404, 403html, 429, 500). Grava método, caminho e se a
# apikey chegou.
cat > "$TMP/cfg.py" <<EOF
TOKENS = {"$ANON": "anon", "$PUB": "anon", "$JA": "A", "$JB": "B", "$JADM": "admin", "$JEXP": "expirado"}
EOF
cat > "$TMP/mock.py" <<'EOF'
import http.server, sys, os, importlib.util
spec = importlib.util.spec_from_file_location("cfg", sys.argv[1]); cfg = importlib.util.module_from_spec(spec); spec.loader.exec_module(cfg)
LOG, MODO = sys.argv[3], sys.argv[4]
CONTAGEM = {"pedidos": {"anon": 0, "A": 3, "B": 2, "admin": 5}, "perfis": {"anon": 7, "A": 7, "B": 7, "admin": 7}}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _papel(self):
        auth = self.headers.get("Authorization")
        if auth is None:  # sem Authorization, o PostgREST trata como anon (pela apikey)
            return "anon" if cfg.TOKENS.get(self.headers.get("apikey") or "") == "anon" else "?"
        tok = auth[7:] if auth.startswith("Bearer ") else ""
        if tok.count(".") != 2: return "rejeitado"  # Bearer que não é JWT: o gateway barra
        return cfg.TOKENS.get(tok, "?")
    def _registra(self):
        with open(LOG, "a") as f:
            f.write("%s %s host=%s apikey=%s papel=%s\n" % (self.command, self.path, self.headers.get("Host"), "sim" if self.headers.get("apikey") in cfg.TOKENS else "nao", self._papel()))
    def _responde(self, codigo, faixa=None, corpo=b"", ctype="application/json; charset=utf-8"):
        self.send_response(codigo)
        if faixa is not None: self.send_header("Content-Range", faixa)
        if ctype: self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(corpo))); self.end_headers()
        if self.command != "HEAD": self.wfile.write(corpo)
    def _tabela(self): return self.path.split("?")[0].rsplit("/", 1)[-1]
    def _apikey_ok(self): return self.headers.get("apikey") in cfg.TOKENS
    def do_HEAD(self):
        self._registra(); t, p = self._tabela(), self._papel()
        if not self._apikey_ok(): return self._responde(401)  # o gateway barra antes do PostgREST
        if p in ("rejeitado", "expirado"): return self._responde(401)
        if t == "borda": return self._responde(403, ctype="text/html")
        if t == "restrita": return self._responde(401 if p == "anon" else 403)
        if t == "segredo": return self._responde(401 if p == "anon" else 200, None if p == "anon" else "*/1")
        if t == "semrange": return self._responde(200)
        # Content-Range hostil ou torto: o total vem do servidor do cliente e vai para a saída e o recibo.
        if t == "gigante": return self._responde(200, "0-0/" + "9" * 60000)
        if t == "treze": return self._responde(200, "0-0/" + "1" * 13)
        if t == "doze": return self._responde(200, "0-0/" + "9" * 12)
        if t == "naonum": return self._responde(200, "0-0/abc")
        n = CONTAGEM.get(t, {}).get(p)
        if n is None: return self._responde(404)
        self._responde(200, ("0-%d/%d" % (n - 1, n)) if n else "*/0")
    def do_GET(self):
        caminho = self.path.split("?")[0]
        if caminho == "/auth/v1/settings":
            self._registra()
            modo = open(MODO).read().strip() if os.path.exists(MODO) else ""
            if modo == "404": return self._responde(404, corpo=b"{}")
            if modo == "403html": return self._responde(403, corpo=b"<html>bloqueado</html>", ctype="text/html")
            if modo == "429": return self._responde(429, corpo=b"{}")
            if modo == "500": return self._responde(500, corpo=b"{}")
            return self._responde(200 if cfg.TOKENS.get(self.headers.get("apikey") or "") == "anon" else 401, corpo=b"{}")
        self.do_HEAD()
    def _escrita(self):
        self._registra(); p = self._papel()
        n = int(self.headers.get("Content-Length") or 0)
        if n: self.rfile.read(n)
        if not self._apikey_ok() or p in ("anon", "expirado"): return self._responde(401)
        if self.command == "POST": return self._responde(201, "*/1")
        self._responde(204, "*/%d" % (1 if p == "A" else 0))
    do_POST = do_PATCH = do_DELETE = _escrita
s = http.server.HTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[2] + ".tmp", "w") as f: f.write(str(s.server_address[1]))
os.rename(sys.argv[2] + ".tmp", sys.argv[2])
s.serve_forever()
EOF
python3 -I "$TMP/mock.py" "$TMP/cfg.py" "$TMP/porta" "$TMP/reqs.log" "$TMP/modo-controle" &
MOCK_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/porta" ] && break; sleep 0.1; done
[ -s "$TMP/porta" ] || { echo "mock não subiu"; exit 2; }
PORTA="$(cat "$TMP/porta")"
URL="http://127.0.0.1:$PORTA"

# Porta fechada: abre, pega o número e fecha. Ninguém escuta lá.
FECHADA="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

roda() { # roda <url> [args...] — ambiente só com o que o script deve ler
  local u="$1"; shift
  # EXTRA_ENV é uma lista VAR=valor, quebrada por espaço de propósito.
  # shellcheck disable=SC2086
  env -i PATH="${PATH_TESTE:-$PATH}" HOME="${HOME_TESTE:-$TMP}" TMPDIR="$TMP" \
    SUPABASE_URL="$u" SUPABASE_ANON_KEY="$ANON" MATRIZ_JWT_A="$JA" MATRIZ_JWT_B="$JB" MATRIZ_JWT_ADMIN="$JADM" \
    ${EXTRA_ENV:-} bash "$SCRIPT" "$@" 2>&1
}
sem_token() { # sem_token <saida> <rótulo>
  local s="$1" vazou=""
  for t in "$ANON" "$PUB" "$JA" "$JB" "$JADM" "$JEXP" "$ANON_RUIM"; do case "$s" in *"$t"*) vazou=1 ;; esac; done
  # nem o miolo da assinatura (pega token cortado ou embrulhado)
  case "$s" in *assinatura*) vazou=1 ;; esac
  [ -z "$vazou" ] && ok "$2: nenhum token na saída" || falha "$2: token apareceu na saída"
}

echo "== 1. leitura: papel × tabela × contagem =="
: > "$TMP/reqs.log"
saida="$(roda "$URL" pedidos perfis segredo semrange)"; rc=$?
[ "$rc" -eq 3 ] && ok "sai 3 quando sobra célula não medida (semrange)" || falha "exit esperado 3, veio $rc"
tem "op=SELECT papel=anon tabela=pedidos resultado=0 http=200" "$saida" "anon vê 0 em pedidos"
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "A vê 3 em pedidos"
tem "op=SELECT papel=B tabela=pedidos resultado=2 http=200" "$saida" "B vê 2 em pedidos"
tem "op=SELECT papel=admin tabela=pedidos resultado=5 http=200" "$saida" "admin vê 5 em pedidos"
tem "op=SELECT papel=A tabela=perfis resultado=7 http=200" "$saida" "A vê 7 em perfis"
tem "op=SELECT papel=anon tabela=segredo resultado=negado http=401" "$saida" "401 vira negado, não 0"
tem "op=SELECT papel=A tabela=semrange resultado=nao_medido" "$saida" "200 sem Content-Range vira não medido"
tem "url=$URL/rest/v1/pedidos" "$saida" "linha da célula traz a URL, pronta para fonte"
tem "papel" "$saida" "imprime o cabeçalho da tabela legível"
sem_token "$saida" "leitura"
reqs="$(cat "$TMP/reqs.log" 2>/dev/null)"
nao_tem "POST" "$reqs" "leitura não faz POST"; nao_tem "PATCH" "$reqs" "leitura não faz PATCH"; nao_tem "DELETE" "$reqs" "leitura não faz DELETE"
nao_tem "apikey=nao" "$reqs" "toda requisição leva a apikey"
case "$reqs" in *"HEAD /rest/v1/pedidos"*|*"GET /rest/v1/pedidos"*) ok "leu pedidos pelo /rest/v1" ;; *) falha "não leu /rest/v1/pedidos" ;; esac

echo "== 2. sem tabela ou sem variável: recusa sem rede =="
saida="$(roda "$URL")"; rc=$?
[ "$rc" -ne 0 ] && ok "sem tabela sai ≠ 0" || falha "sem tabela saiu 0"
saida="$(env -i PATH="$PATH" HOME="$TMP" SUPABASE_URL="$URL" bash "$SCRIPT" pedidos 2>&1)"; rc=$?
[ "$rc" -ne 0 ] && ok "sem SUPABASE_ANON_KEY sai ≠ 0" || falha "sem anon key saiu 0"
saida="$(roda "$URL" "$JA" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] && ok "token passado como argumento é recusado" || falha "aceitou token como argumento"
sem_token "$saida" "argumento recusado (o script não ecoa o argv suspeito)"

echo "== 3. --escrita contra host não local: recusa sem chamar o curl =="
mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<EOF
#!/bin/sh
echo "chamado \$*" >> "$TMP/curl-falso.log"
exit 7
EOF
chmod +x "$TMP/bin/curl"
for alvo in "https://abcdefghij.supabase.co" "http://localhost.exemplo.test" "http://127.0.0.1@exemplo.test" \
            "http://exemplo.test/localhost" "http://127.0.0.1.exemplo.test:54321" "http://exemplo.test#@127.0.0.1"; do
  : > "$TMP/curl-falso.log"
  saida="$(PATH_TESTE="$TMP/bin:$PATH" roda "$alvo" --escrita pedidos)"; rc=$?
  [ "$rc" -ne 0 ] && ok "recusa $alvo (exit $rc)" || falha "aceitou --escrita em $alvo"
  [ ! -s "$TMP/curl-falso.log" ] && ok "nenhuma requisição para $alvo" || falha "curl foi chamado para $alvo"
  sem_token "$saida" "recusa de $alvo"
done
: > "$TMP/curl-falso.log"
saida="$(PATH_TESTE="$TMP/bin:$PATH" roda "https://abcdefghij.supabase.co" pedidos --escrita --forcar)"; rc=$?
[ "$rc" -ne 0 ] && [ ! -s "$TMP/curl-falso.log" ] && ok "não existe escotilha por flag" || falha "alguma flag liberou escrita remota"

echo "== 4. --escrita contra 127.0.0.1: mede INSERT/UPDATE/DELETE =="
: > "$TMP/reqs.log"
saida="$(EXTRA_ENV="MATRIZ_FILTRO=id=eq.1 MATRIZ_CORPO_INSERT={\"x\":1} MATRIZ_CORPO_UPDATE={\"x\":2}" roda "$URL" --escrita pedidos)"; rc=$?
[ "$rc" -eq 0 ] && ok "escrita local sai 0" || falha "escrita local saiu $rc"
tem "op=INSERT papel=anon tabela=pedidos resultado=negado http=401" "$saida" "anon não insere"
tem "op=INSERT papel=A tabela=pedidos resultado=aceito http=201" "$saida" "A insere"
tem "op=UPDATE papel=A tabela=pedidos resultado=1 http=204" "$saida" "A atualiza 1 linha"
tem "op=UPDATE papel=B tabela=pedidos resultado=0 http=204" "$saida" "B atualiza 0 linhas"
tem "op=DELETE papel=B tabela=pedidos resultado=0 http=204" "$saida" "B apaga 0 linhas"
tem "op=SELECT papel=A tabela=pedidos resultado=3" "$saida" "modo escrita também mede a leitura"
sem_token "$saida" "escrita local"
reqs="$(cat "$TMP/reqs.log" 2>/dev/null)"
tem "DELETE /rest/v1/pedidos?id=eq.1" "$reqs" "DELETE vai com o filtro da variável"
tem "PATCH /rest/v1/pedidos?id=eq.1" "$reqs" "PATCH vai com o filtro da variável"
: > "$TMP/reqs.log"
saida="$(roda "$URL" --escrita pedidos)"; rc=$?
tem "op=UPDATE papel=A tabela=pedidos resultado=nao_medido" "$saida" "sem filtro/corpo, a escrita vira não medido"
reqs="$(cat "$TMP/reqs.log" 2>/dev/null)"
nao_tem "DELETE" "$reqs" "sem MATRIZ_FILTRO não sai DELETE sem filtro (apagaria a tabela)"

echo "== 5. erro de conexão vira não medido =="
saida="$(roda "http://127.0.0.1:$FECHADA" pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "porta fechada sai 3" || falha "porta fechada: exit esperado 3, veio $rc"
tem "op=SELECT papel=A tabela=pedidos resultado=nao_medido" "$saida" "rede caída é não medido"
nao_tem "resultado=0 " "$saida" "rede caída nunca vira 0"
sem_token "$saida" "erro de conexão"

echo "== 6. --env <arquivo>: o segredo vem do arquivo, o argv só leva o caminho =="
{
  echo "# comentário ignorado"
  echo "SUPABASE_URL=$URL"
  echo "SUPABASE_ANON_KEY=\"$ANON\""
  echo "export MATRIZ_JWT_A='$JA'"
  echo "MATRIZ_JWT_B=$JB"
  echo "PATH=/nao/existe"
  echo "touch $TMP/injetado"
} > "$TMP/matriz.conf"
saida="$(env -i PATH="$PATH" HOME="$TMP" TMPDIR="$TMP" bash "$SCRIPT" --env "$TMP/matriz.conf" pedidos 2>&1)"; rc=$?
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "A medido com o JWT do arquivo (aspas simples e export aceitos)"
tem "op=SELECT papel=B tabela=pedidos resultado=2 http=200" "$saida" "B medido com o JWT do arquivo"
tem "op=SELECT papel=anon tabela=pedidos resultado=0 http=200" "$saida" "anon key do arquivo (aspas duplas aceitas)"
[ ! -e "$TMP/injetado" ] && ok "o arquivo é lido, não executado" || falha "o arquivo foi executado como shell"
sem_token "$saida" "--env"
saida="$(env -i PATH="$PATH" HOME="$TMP" bash "$SCRIPT" --env "$TMP/nao-existe.conf" pedidos 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && ok "--env com arquivo ausente sai 2" || falha "--env ausente: exit esperado 2, veio $rc"

echo "== 7. publishable key nova (sb_publishable_): vai só na apikey, anon medido =="
saida="$(env -i PATH="$PATH" HOME="$TMP" TMPDIR="$TMP" SUPABASE_URL="$URL" SUPABASE_PUBLISHABLE_KEY="$PUB" MATRIZ_JWT_A="$JA" bash "$SCRIPT" pedidos 2>&1)"; rc=$?
tem "op=SELECT papel=anon tabela=pedidos resultado=0 http=200" "$saida" "anon com sb_publishable_ medido (não sai negado falso)"
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "A medido junto com a publishable key"
sem_token "$saida" "publishable key"

echo "== 8. token vai pelo stdin do curl, nunca no argv (ps) =="
REAL_CURL="$(command -v curl)"
mkdir -p "$TMP/bin-espia"
cat > "$TMP/bin-espia/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$TMP/argv.log"
cat > "$TMP/stdin.tmp"; cat "$TMP/stdin.tmp" >> "$TMP/stdin.log"
exec "$REAL_CURL" "\$@" < "$TMP/stdin.tmp"
EOF
chmod +x "$TMP/bin-espia/curl"
: > "$TMP/argv.log"; : > "$TMP/stdin.log"
saida="$(PATH_TESTE="$TMP/bin-espia:$PATH" roda "$URL" pedidos)"; rc=$?
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "leitura funciona com o curl espião"
sem_token "$(cat "$TMP/argv.log")" "argv do curl"
tem "$JA" "$(cat "$TMP/stdin.log")" "o JWT de A chega pelo stdin (-K -)"
tem "rest/v1/pedidos" "$(cat "$TMP/argv.log" "$TMP/stdin.log")" "o espião viu a requisição de verdade"

echo "== 9. --help mostra o cabeçalho, não código =="
saida="$(bash "$SCRIPT" --help 2>&1)"
tem "MATRIZ_JWT_A" "$saida" "--help documenta as variáveis"
nao_tem "set -uo pipefail" "$saida" "--help não imprime código"

echo "== 10. MATRIZ_FILTRO não injeta opção no config do curl =="
# Payload do revisor: fecha a aspa do url, cria um resolve para um host de fora apontando para
# o mock e troca o url. Antes, saía DELETE com Bearer e apikey para evil.example.
INJ="$(printf 'id=eq.1"\nresolve = "evil.example:%s:127.0.0.1"\nurl = "http://evil.example:%s/pwn' "$PORTA" "$PORTA")"
: > "$TMP/reqs.log"
saida="$(EXTRA_ENV="" MATRIZ_FILTRO="$INJ" env -i PATH="$PATH" HOME="$TMP" TMPDIR="$TMP" SUPABASE_URL="$URL" SUPABASE_ANON_KEY="$ANON" \
  MATRIZ_JWT_A="$JA" MATRIZ_FILTRO="$INJ" MATRIZ_CORPO_UPDATE='{"x":2}' bash "$SCRIPT" --escrita pedidos 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && ok "filtro com aspa e quebra de linha é recusado (exit 2)" || falha "filtro injetado: exit esperado 2, veio $rc"
[ ! -s "$TMP/reqs.log" ] && ok "nenhuma requisição chegou ao mock com o filtro injetado" || falha "requisição saiu com filtro injetado: $(cat "$TMP/reqs.log")"
nao_tem "evil.example" "$(cat "$TMP/reqs.log")" "nenhuma requisição com Host evil.example"
sem_token "$saida" "filtro injetado"
for ruim in 'id=eq.1\x' "$(printf 'id=eq.1\tx')" 'id=eq."1"'; do
  : > "$TMP/reqs.log"
  saida="$(env -i PATH="$PATH" HOME="$TMP" TMPDIR="$TMP" SUPABASE_URL="$URL" SUPABASE_ANON_KEY="$ANON" MATRIZ_FILTRO="$ruim" bash "$SCRIPT" --escrita pedidos 2>&1)"; rc=$?
  [ "$rc" -eq 2 ] && [ ! -s "$TMP/reqs.log" ] && ok "filtro com aspa, barra ou controle recusado sem requisição" || falha "filtro ruim passou (exit $rc)"
done

echo "== 11. ~/.curlrc e proxy do ambiente não desviam a medição =="
# A URL aponta para uma porta fechada; o desvio levaria ao mock e daria contagem falsa.
# Separados: connect-to e proxy juntos se anulam no curl e esconderiam o problema.
mkdir -p "$TMP/home-rc" "$TMP/home-limpo"
printf 'location\nconnect-to = "::127.0.0.1:%s"\n' "$PORTA" > "$TMP/home-rc/.curlrc"
for desvio in curlrc proxy; do
  : > "$TMP/reqs.log"
  if [ "$desvio" = curlrc ]; then
    saida="$(HOME_TESTE="$TMP/home-rc" roda "http://127.0.0.1:$FECHADA" pedidos)"; rc=$?
  else
    saida="$(HOME_TESTE="$TMP/home-limpo" EXTRA_ENV="http_proxy=http://127.0.0.1:$PORTA" roda "http://127.0.0.1:$FECHADA" pedidos)"; rc=$?
  fi
  [ ! -s "$TMP/reqs.log" ] && ok "$desvio: nada desviado para o mock" || falha "$desvio: requisição desviada ($(head -1 "$TMP/reqs.log"))"
  tem "op=SELECT papel=A tabela=pedidos resultado=nao_medido" "$saida" "$desvio: porta fechada continua não medida"
  nao_tem "resultado=3" "$saida" "$desvio: nenhum sucesso falso"
  [ "$rc" -eq 3 ] && ok "$desvio: exit 3" || falha "$desvio: exit esperado 3, veio $rc"
done

echo "== 12. flag desconhecida não ecoa o argumento =="
saida="$(roda "$URL" "--$JA" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "flag desconhecida sai 2" || falha "flag desconhecida: exit $rc"
sem_token "$saida" "flag desconhecida com token"
tem "posição 1" "$saida" "a mensagem diz a posição, não o valor"

conta() { printf '%s\n' "$2" | /usr/bin/grep -cF -- "$1"; } # conta <texto> <saída>: linhas com o texto

echo "== 13. papel com JWT: 401 é token recusado (não medido), 403 JSON é negado =="
# O PostgREST responde 401 a JWT expirado ou inválido e 403 a quem está autenticado e não tem
# privilégio. Antes, o 401 de token vencido virava "negado" em toda tabela, com exit 0.
: > "$TMP/reqs.log"
saida="$(EXTRA_ENV="MATRIZ_JWT_B=$JEXP" roda "$URL" pedidos perfis)"; rc=$?
[ "$rc" -eq 3 ] && ok "JWT expirado sai 3" || falha "JWT expirado: exit esperado 3, veio $rc"
nao_tem "papel=B tabela=pedidos resultado=negado" "$saida" "B com JWT expirado não sai negado em pedidos"
nao_tem "papel=B tabela=perfis resultado=negado" "$saida" "B com JWT expirado não sai negado em perfis"
tem "op=SELECT papel=B tabela=pedidos resultado=nao_medido http=401 motivo=jwt_recusado" "$saida" "a célula de B diz o motivo (jwt_recusado)"
tem "matriz-supabase controle=apikey papel=anon resultado=ok http=200" "$saida" "linha do controle da apikey (anon)"
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "os outros papéis seguem medidos"
sem_token "$saida" "JWT expirado"
reqs="$(cat "$TMP/reqs.log" 2>/dev/null)"
[ "$(conta "GET /auth/v1/settings" "$reqs")" = 1 ] && ok "o controle da apikey é um GET só no /auth/v1/settings" || falha "esperado 1 GET no /auth/v1/settings, veio $(conta "GET /auth/v1/settings" "$reqs")"
# JWT de auth de terceiro vale no PostgREST e não no GoTrue: conferir lá tiraria papel medível.
nao_tem "/auth/v1/user" "$reqs" "nenhum JWT de papel é conferido no GoTrue"
nao_tem "POST" "$reqs" "o controle não faz POST"
saida="$(EXTRA_ENV="MATRIZ_JWT_B=$JEXP MATRIZ_FILTRO=id=eq.1 MATRIZ_CORPO_INSERT={\"x\":1} MATRIZ_CORPO_UPDATE={\"x\":2}" roda "$URL" --escrita pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "escrita com JWT expirado sai 3" || falha "escrita com JWT expirado: exit esperado 3, veio $rc"
tem "op=INSERT papel=B tabela=pedidos resultado=nao_medido http=401 motivo=jwt_recusado" "$saida" "a regra do 401 vale no modo escrita"
nao_tem "papel=B tabela=pedidos resultado=negado" "$saida" "B com JWT expirado não sai negado na escrita"
tem "op=INSERT papel=A tabela=pedidos resultado=aceito http=201" "$saida" "A segue medido na escrita"
tem "op=INSERT papel=anon tabela=pedidos resultado=negado http=401" "$saida" "401 JSON do anon segue negado na escrita"
saida="$(roda "$URL" restrita)"; rc=$?
[ "$rc" -eq 0 ] && ok "tabela sem privilégio: tudo medido, sai 0" || falha "tabela sem privilégio: exit esperado 0, veio $rc"
tem "op=SELECT papel=A tabela=restrita resultado=negado http=403" "$saida" "403 JSON de papel autenticado é negado"
tem "op=SELECT papel=anon tabela=restrita resultado=negado http=401" "$saida" "401 JSON do anon com o controle ok é negado"

echo "== 14. controle da apikey: inválida ou borda trava a matriz; sem GoTrue, mede =="
: > "$TMP/reqs.log"
saida="$(EXTRA_ENV="SUPABASE_ANON_KEY=$ANON_RUIM" roda "$URL" pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "apikey inválida sai 3" || falha "apikey inválida: exit esperado 3, veio $rc"
tem "matriz-supabase controle=apikey papel=anon resultado=apikey_invalida http=401" "$saida" "linha do controle da apikey reprovada"
for p in anon A B admin; do
  tem "op=SELECT papel=$p tabela=pedidos resultado=nao_medido http=- motivo=apikey_invalida" "$saida" "apikey inválida: $p sai não medido com o motivo"
done
nao_tem "resultado=negado" "$saida" "nenhuma célula negado com a apikey inválida"
nao_tem "jwt_" "$saida" "apikey inválida não culpa o JWT de ninguém"
nao_tem "/rest/v1/" "$(cat "$TMP/reqs.log")" "apikey inválida: nenhuma requisição de célula"
sem_token "$saida" "apikey inválida"
echo 404 > "$TMP/modo-controle"
saida="$(roda "$URL" pedidos)"; rc=$?
[ "$rc" -eq 0 ] && ok "host sem GoTrue (controle 404): células medidas, sai 0" || falha "controle 404: exit esperado 0, veio $rc"
tem "matriz-supabase controle=apikey papel=anon resultado=indisponivel http=404" "$saida" "controle 404 sai indisponivel, não apikey_invalida"
tem "op=SELECT papel=A tabela=pedidos resultado=3 http=200" "$saida" "controle 404: A medido"
tem "op=SELECT papel=anon tabela=pedidos resultado=0 http=200" "$saida" "controle 404: anon medido"
echo 429 > "$TMP/modo-controle"
saida="$(roda "$URL" pedidos)"; rc=$?
tem "matriz-supabase controle=apikey papel=anon resultado=controle_status_429 http=429" "$saida" "status inesperado no controle fica registrado como é"
tem "op=SELECT papel=B tabela=pedidos resultado=2 http=200" "$saida" "controle 429: células medidas"
# Controle 500 não confere a apikey: com a key recusada, o 401 do anon não pode sair negado.
echo 500 > "$TMP/modo-controle"
saida="$(EXTRA_ENV="SUPABASE_ANON_KEY=$ANON_RUIM MATRIZ_JWT_A= MATRIZ_JWT_B= MATRIZ_JWT_ADMIN=" roda "$URL" pedidos)"; rc=$?
tem "matriz-supabase controle=apikey papel=anon resultado=controle_status_500 http=500" "$saida" "controle 500 sai controle_status_500"
tem "op=SELECT papel=anon tabela=pedidos resultado=nao_medido http=401 motivo=controle_inconclusivo" "$saida" "controle 500 + apikey recusada: anon 401 sai não medido (controle_inconclusivo)"
nao_tem "resultado=negado" "$saida" "controle 500 + apikey recusada: nenhuma célula negado"
[ "$rc" -eq 3 ] && ok "controle 500 + apikey recusada sai 3" || falha "controle 500 + apikey recusada: exit esperado 3, veio $rc"
saida="$(roda "$URL" pedidos)"; rc=$?
tem "op=SELECT papel=anon tabela=pedidos resultado=0 http=200" "$saida" "controle 500 com a apikey boa: anon 200 segue medido"
for f in "$SCRIPT" "$REFMD"; do
  for rot in 'controle_status_<code>' controle_inconclusivo '`rede`'; do
    /usr/bin/grep -qF -- "$rot" "$f" && ok "${f##*/} documenta $rot" || falha "${f##*/} não documenta $rot"
  done
done
echo 403html > "$TMP/modo-controle"; : > "$TMP/reqs.log"
saida="$(roda "$URL" pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "403 text/html no controle sai 3" || falha "controle 403 html: exit esperado 3, veio $rc"
tem "matriz-supabase controle=apikey papel=anon resultado=borda http=403" "$saida" "403 text/html no controle é borda, não apikey_invalida"
tem "op=SELECT papel=A tabela=pedidos resultado=nao_medido http=- motivo=borda" "$saida" "borda no controle: A sai não medido"
nao_tem "/rest/v1/" "$(cat "$TMP/reqs.log")" "borda no controle: nenhuma requisição de célula"
rm -f "$TMP/modo-controle"

echo "== 15. 401/403 que não vem da API (borda): não medido =="
saida="$(roda "$URL" borda segredo)"; rc=$?
[ "$rc" -eq 3 ] && ok "403 da borda sai 3" || falha "403 da borda: exit esperado 3, veio $rc"
tem "op=SELECT papel=A tabela=borda resultado=nao_medido http=403 motivo=borda" "$saida" "403 text/html vira não medido motivo=borda"
nao_tem "tabela=borda resultado=negado" "$saida" "403 da borda nunca sai negado"
tem "op=SELECT papel=anon tabela=segredo resultado=negado http=401" "$saida" "401 JSON da API segue negado"

# O bloco do reference e o IDOR diferencial ficam em test-auditoria-sonda-idor.sh. Aqui, os
# outros blocos: o aviso vale para a página inteira, e as duas linhas que quebravam caladas.
awk '/^## /{exit} 1' "$REFMD" | /usr/bin/grep -q 'zsh interativo' && ok "o aviso do zsh interativo abre o reference, antes da primeira seção" || falha "o aviso do zsh interativo não está no começo do reference"
com="$(/usr/bin/grep -nE '^[[:space:]]*SENHA_SEED=.*[[:space:]]#' "$REFMD")"
[ -z "$com" ] && ok "a atribuição de SENHA_SEED não tem comentário na mesma linha" || falha "SENHA_SEED com comentário na linha (em zsh interativo a variável fica vazia): $com"
com="$(/usr/bin/grep -nE '#.*rpc_local.*[<>]' "$REFMD")"
[ -z "$com" ] && ok "o comentário de rpc_local não tem < nem >" || falha "comentário de rpc_local com < ou >: $com"

echo "== 19. matriz --escrita: filtro com { } vai intacto, uma requisição por papel =="
: > "$TMP/reqs.log"
saida="$(EXTRA_ENV="MATRIZ_FILTRO=tags=cs.{a,b} MATRIZ_CORPO_UPDATE={\"x\":2}" roda "$URL" --escrita pedidos)"; rc=$?
reqs="$(cat "$TMP/reqs.log")"
tem "PATCH /rest/v1/pedidos?tags=cs.{a,b} host=127.0.0.1:$PORTA apikey=sim papel=A" "$reqs" "o PATCH de A sai com o filtro intacto"
[ "$(conta "PATCH /rest/v1/pedidos" "$reqs")" = 4 ] && ok "um PATCH por papel (4), nenhum a mais" || falha "esperado 4 PATCH, veio $(conta "PATCH /rest/v1/pedidos" "$reqs")"
[ "$(conta "DELETE /rest/v1/pedidos" "$reqs")" = 4 ] && ok "um DELETE por papel (4), nenhum a mais" || falha "esperado 4 DELETE, veio $(conta "DELETE /rest/v1/pedidos" "$reqs")"
nao_tem "tags=cs.a " "$reqs" "nenhuma requisição com filtro que não é o configurado"
tem "op=UPDATE papel=A tabela=pedidos resultado=1 http=204" "$saida" "a célula mede o UPDATE com o filtro de chaves"

echo "== 20. cada exemplo de fonte do reference passa no --verificar do gerador =="
GERADOR="$RAIZ/plugin/skills/auditoria-seguranca/scripts/gerar-relatorio.py"
EXEMPLO="$RAIZ/plugin/skills/auditoria-seguranca/references/exemplo-findings.json"
# Troca fonte e fonte_tipo do primeiro achado corroborado do exemplo e roda o --verificar.
verifica_fonte() { # verifica_fonte <fonte_tipo> <fonte> — imprime as reclamações sobre a fonte
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
a = next(x for x in d["achados"] if x.get("evidencia") == "corroborado")
a["fonte_tipo"], a["fonte"] = sys.argv[3], sys.argv[4]
json.dump(d, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)' "$EXEMPLO" "$TMP/fonte.json" "$1" "$2" || { echo "não montei o findings"; return; }
  python3 -I "$GERADOR" --verificar "$TMP/fonte.json" 2>&1 | /usr/bin/grep -E "'fonte'|fonte_tipo"
}
python3 -I -c 'import re, sys
for t, f in re.findall(r"\"fonte_tipo\": \"(\w+)\", \"fonte\": \"([^\"]+)\"", open(sys.argv[1], encoding="utf-8").read()):
    print(t + "\t" + f)' "$REFMD" > "$TMP/fontes.tsv"
for t in requisicao matriz_local personificacao; do
  [ -n "$(awk -F'\t' -v t="$t" '$1 == t' "$TMP/fontes.tsv")" ] && ok "o reference traz exemplo de fonte para $t" || falha "sem exemplo \"fonte_tipo\": \"$t\", \"fonte\": \"...\" no reference"
done
while IFS="$(printf '\t')" read -r t f; do
  r="$(verifica_fonte "$t" "$f")"
  [ -z "$r" ] && ok "exemplo de $t aceito: ${f%%:*}" || falha "exemplo de $t reprovado [$f]: $r"
done < "$TMP/fontes.tsv"
r="$(verifica_fonte requisicao "matriz-supabase op=SELECT papel=B tabela=pedidos resultado=3 http=200 url=https://abc.supabase.co/rest/v1/pedidos")"
[ -n "$r" ] && ok "controle: a linha da célula crua é reprovada como fonte" || falha "o --verificar aceitou a linha da célula crua (o caso 20 não mede nada)"
nao_tem "a linha da célula" "$(cat "$REFMD")" "o reference não manda colar a linha da célula em fonte"

# --recibo: o JSON com os metadados das células. Roda num cwd real (pwd -P): o script recusa
# pasta-pai que seja link ou que saia do diretório atual, e o TMPDIR do macOS passa por link.
RC="$(mkdir -p "$TMP/cwd" && cd "$TMP/cwd" && pwd -P)"
RD=docs/security-audit/recibos # o único lugar onde --recibo grava
rrecibo() { ( cd "$RC" && roda "$@" ); } # rrecibo <url> [args...]: roda dentro do cwd real
# pj <arquivo> <código python sobre d>: imprime o que o código imprimir; erro vira texto "ERRO ..."
pj() {
  python3 -I -c 'import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    exec(sys.argv[2])
except Exception as e:
    print("ERRO", type(e).__name__)' "$1" "$2"
}
gera() { ( cd "$RC" && python3 -I "$GERADOR" --recibo "$1" 2>&1 ); } # saída do gerador sobre um recibo

echo "== 21. --recibo (leitura): uma célula por papel e tabela, sem segredo =="
rm -rf "$RC/docs"; : > "$TMP/reqs.log"
saida="$(rrecibo "$URL" --recibo "$RD/r1.json" pedidos perfis)"; rc=$?
[ "$rc" -eq 0 ] && ok "leitura com --recibo sai 0" || falha "leitura com --recibo: exit esperado 0, veio $rc"
[ "$(printf '%s\n' "$saida" | tail -1)" = "recibo=$RD/r1.json" ] && ok "a saída termina com recibo=<caminho>" || falha "última linha: $(printf '%s\n' "$saida" | tail -1)"
[ -f "$RC/$RD/r1.json" ] && ok "o arquivo foi gravado" || falha "r1.json não existe"
r="$(pj "$RC/$RD/r1.json" 'c = {(x["papel"], x["tabela"], x["op"]): (x["resultado"], x["http"]) for x in d["celulas"]}
chaves = sorted(d)
ok = (chaves == ["celulas", "controle", "esquema", "host", "modo", "porta", "quando", "tipo", "versao"]
      and d["versao"] == 1 and d["tipo"] == "matriz_supabase" and d["modo"] == "leitura"
      and d["esquema"] == "http" and d["host"] == "127.0.0.1" and isinstance(d["porta"], int)
      and d["controle"] == {"resultado": "ok", "http": 200}
      and len(d["celulas"]) == 8 and all(sorted(x) == ["http", "op", "papel", "resultado", "tabela"] for x in d["celulas"])
      and c[("A", "pedidos", "SELECT")] == ("3", 200) and c[("B", "pedidos", "SELECT")] == ("2", 200)
      and c[("anon", "pedidos", "SELECT")] == ("0", 200) and c[("admin", "perfis", "SELECT")] == ("7", 200)
      and d["quando"][4] == "-" and d["quando"].endswith("Z"))
print("OK" if ok else "DIFERENTE", chaves, d["porta"])')"
case "$r" in OK*) ok "JSON com as chaves da spec, controle ok/200 e as 8 células com resultado e http da linha impressa" ;; *) falha "conteúdo do recibo: $r" ;; esac
r="$(pj "$RC/$RD/r1.json" 'print(d["porta"])')"
[ "$r" = "$PORTA" ] && ok "a porta do recibo é a do SUPABASE_URL ($PORTA)" || falha "porta do recibo: $r (esperado $PORTA)"
arq="$(cat "$RC/$RD/r1.json")"
sem_token "$arq" "o arquivo do recibo"
nao_tem '"url"' "$arq" "o recibo não tem url"
nao_tem '"metodo"' "$arq" "o recibo não tem metodo"
nao_tem "rest/v1" "$arq" "o recibo não traz a URL de nenhuma célula"
r="$(gera "$RD/r1.json")"
tem "tabela=pedidos op=SELECT medidos=4 positivos=3 sustenta=sim" "$r" "o gerador --recibo aceita e dá sustenta=sim em pedidos"
tem "tipo=matriz_supabase modo=leitura host=127.0.0.1 controle=ok" "$r" "o gerador lê o modo, o host e o controle"
saida2="$(rrecibo "$URL" pedidos perfis)"
nao_tem "recibo=" "$saida2" "sem --recibo a saída não fala de recibo"

echo "== 22. --recibo com --escrita local: INSERT, UPDATE e DELETE; filtro e corpos ficam de fora =="
rm -rf "$RC/docs"
saida="$(EXTRA_ENV="MATRIZ_FILTRO=id=eq.FILTROZZ MATRIZ_CORPO_INSERT={\"segredo\":\"CORPOZZ\"} MATRIZ_CORPO_UPDATE={\"segredo\":\"CORPOYY\"}" rrecibo "$URL" --escrita --recibo "$RD/r2.json" pedidos)"; rc=$?
[ "$rc" -eq 0 ] && ok "escrita local com --recibo sai 0" || falha "escrita local com --recibo: exit $rc"
r="$(pj "$RC/$RD/r2.json" 'c = {(x["papel"], x["op"]): (x["resultado"], x["http"]) for x in d["celulas"]}
ok = (d["modo"] == "escrita" and len(d["celulas"]) == 16
      and c[("A", "INSERT")] == ("aceito", 201) and c[("anon", "INSERT")] == ("negado", 401)
      and c[("A", "UPDATE")] == ("1", 204) and c[("B", "DELETE")] == ("0", 204) and c[("A", "SELECT")] == ("3", 200))
print("OK" if ok else "DIFERENTE")')"
[ "$r" = OK ] && ok "16 células (4 papéis × SELECT, INSERT, UPDATE, DELETE) com o resultado de cada uma" || falha "recibo de escrita: $r"
arq="$(cat "$RC/$RD/r2.json")"
for proibido in FILTROZZ CORPOZZ CORPOYY "eq." segredo; do nao_tem "$proibido" "$arq" "o recibo de escrita não traz '$proibido'"; done
sem_token "$arq" "o recibo de escrita"
r="$(gera "$RD/r2.json")"
tem "modo=escrita host=127.0.0.1" "$r" "o gerador aceita escrita em host local"

echo "== 23. --escrita em host remoto com --recibo: recusa antes de tudo, nada gravado =="
rm -rf "$RC/docs"; : > "$TMP/curl-falso.log"
saida="$(PATH_TESTE="$TMP/bin:$PATH" rrecibo "https://abcdefghij.supabase.co" --escrita --recibo "$RD/r3.json" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "escrita remota com --recibo sai 2" || falha "escrita remota com --recibo: exit esperado 2, veio $rc"
[ ! -s "$TMP/curl-falso.log" ] && ok "o curl falso não foi chamado" || falha "curl chamado na escrita remota"
[ ! -e "$RC/$RD/r3.json" ] && ok "recusa não deixa recibo" || falha "recusa deixou r3.json"

echo "== 24. controle da apikey inválida: recibo com a trava e toda célula não medida =="
rm -rf "$RC/docs"
saida="$(EXTRA_ENV="SUPABASE_ANON_KEY=$ANON_RUIM" rrecibo "$URL" --recibo "$RD/r4.json" pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "apikey inválida com --recibo sai 3" || falha "apikey inválida com --recibo: exit esperado 3, veio $rc"
r="$(pj "$RC/$RD/r4.json" 'ok = (d["controle"] == {"resultado": "apikey_invalida", "http": 401} and len(d["celulas"]) == 4
      and all(x["resultado"] == "nao_medido" and x["http"] == 0 and x.get("motivo") == "apikey_invalida" for x in d["celulas"]))
print("OK" if ok else "DIFERENTE")')"
[ "$r" = OK ] && ok "controle apikey_invalida e 4 células nao_medido, http 0, com o motivo" || falha "recibo da trava: $r"
sem_token "$(cat "$RC/$RD/r4.json" 2>/dev/null)" "o recibo da trava"
tem "tipo=matriz_supabase modo=leitura host=127.0.0.1 controle=apikey_invalida" "$(gera "$RD/r4.json")" "o gerador lê o recibo travado"

echo "== 25. exit 3 (tabela sem Content-Range) também grava o recibo =="
rm -rf "$RC/docs"
saida="$(rrecibo "$URL" --recibo "$RD/r5.json" pedidos semrange)"; rc=$?
[ "$rc" -eq 3 ] && ok "célula não medida sai 3" || falha "semrange: exit esperado 3, veio $rc"
[ "$(printf '%s\n' "$saida" | tail -1)" = "recibo=$RD/r5.json" ] && ok "e imprime recibo=" || falha "última linha: $(printf '%s\n' "$saida" | tail -1)"
r="$(pj "$RC/$RD/r5.json" 'x = [c for c in d["celulas"] if c["tabela"] == "semrange" and c["papel"] == "A"][0]
print("OK" if (x["resultado"], x["http"], x.get("motivo")) == ("nao_medido", 200, "sem_content_range") else "DIFERENTE")')"
[ "$r" = OK ] && ok "célula nao_medido, http 200, motivo sem_content_range" || falha "célula semrange: $r"
tem "tipo=matriz_supabase" "$(gera "$RD/r5.json")" "o gerador aceita recibo com célula nao_medido"

echo "== 26. SUPABASE_URL com caminho: a base continua certa com a porta no PARSE =="
rm -rf "$RC/docs"; : > "$TMP/reqs.log"
saida="$(rrecibo "$URL/prefixo/" --recibo "$RD/r6.json" pedidos)"; rc=$?
tem "url=$URL/prefixo/rest/v1/pedidos" "$saida" "a célula usa a base com o caminho (sem barra sobrando)"
tem "HEAD /prefixo/rest/v1/pedidos" "$(cat "$TMP/reqs.log")" "a requisição chegou no caminho com prefixo"
r="$(pj "$RC/$RD/r6.json" 'print(d["host"], d["porta"], d["esquema"])')"
[ "$r" = "127.0.0.1 $PORTA http" ] && ok "host, porta e esquema do recibo vêm da URL" || falha "recibo com prefixo: $r"
rm -rf "$RC/docs"
saida="$(rrecibo "http://127.0.0.1" --recibo "$RD/r6.json" pedidos)"
r="$(pj "$RC/$RD/r6.json" 'print(d["porta"])' 2>/dev/null)"
[ "$r" = 80 ] && ok "sem porta na URL o recibo grava a padrão do esquema (80)" || falha "porta padrão: '$r'"

echo "== 27. --recibo inválido: exit 2, valor não ecoado, nada enviado, nada gravado =="
rm -rf "$RC"/* "$TMP/fora"; mkdir -p "$TMP/fora" "$RC/$RD"; : > "$TMP/reqs.log"
saida="$(rrecibo "$URL" pedidos --recibo)"; rc=$?
[ "$rc" -eq 2 ] && ok "--recibo sem valor sai 2" || falha "--recibo sem valor: exit $rc"
saida="$(rrecibo "$URL" --recibo "$JA" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "--recibo com valor sem .json (um JWT colado) sai 2" || falha "JWT em --recibo: exit $rc"
sem_token "$saida" "--recibo com JWT"
rm -rf "$RC/docs"; mkdir -p "$RC/docs/security-audit"
ln -s "$TMP/fora" "$RC/$RD"
saida="$(rrecibo "$URL" --recibo "$RD/r7.json" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "pasta-pai que é link para fora sai 2" || falha "pasta-pai link: exit $rc"
[ ! -e "$TMP/fora/r7.json" ] && ok "nada gravado fora do cwd" || falha "gravou em $TMP/fora"
rm "$RC/$RD"; mkdir -p "$RC/$RD"
ln -s "$TMP/fora/alvo.json" "$RC/$RD/ln.json"
saida="$(rrecibo "$URL" --recibo "$RD/ln.json" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$TMP/fora/alvo.json" ] && ok "arquivo que é link: exit 2 e o alvo não é criado" || falha "recibo em link: exit $rc"
mkdir "$RC/$RD/dir.json"
saida="$(rrecibo "$URL" --recibo "$RD/dir.json" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "diretório no lugar do arquivo sai 2" || falha "diretório: exit $rc"
saida="$(rrecibo "$URL" --recibo "$RD/../../../../fora/r8.json" pedidos)"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$TMP/fora/r8.json" ] && ok "pasta-pai fora do diretório atual: exit 2, nada gravado" || falha "recibo fora do cwd: exit $rc"
[ ! -s "$TMP/reqs.log" ] && ok "nenhuma requisição saiu em nenhuma recusa" || falha "requisição saiu: $(head -1 "$TMP/reqs.log")"

echo "== 28. flag desconhecida e --help citam --recibo =="
saida="$(roda "$URL" --nada pedidos)"
tem "--recibo" "$saida" "a mensagem de flag desconhecida lista --recibo"
tem "posição 1" "$saida" "e continua dizendo a posição"
saida="$(bash "$SCRIPT" --help 2>&1)"
tem "--recibo" "$saida" "--help documenta --recibo"

echo "== 29. sem --recibo nenhum arquivo é criado; com --recibo não sobra temporário =="
rm -rf "$TMP/cwd2"; mkdir -p "$TMP/cwd2"
( cd "$TMP/cwd2" && roda "$URL" pedidos >/dev/null )
[ -z "$(ls -A "$TMP/cwd2")" ] && ok "sem --recibo o cwd continua vazio" || falha "criou: $(ls -A "$TMP/cwd2")"
rm -rf "$RC"/*; mkdir -p "$RC"
rrecibo "$URL" --recibo "$RD/sub/r9.json" pedidos >/dev/null; rrecibo "$URL" --recibo "$RD/sub/r9.json" perfis >/dev/null
[ "$(ls "$RC/$RD/sub")" = "r9.json" ] && ok "cria a pasta, não deixa .tmp- e o recibo novo substitui o antigo" || falha "pasta: $(ls "$RC/$RD/sub")"
r="$(pj "$RC/$RD/sub/r9.json" 'print(sorted({x["tabela"] for x in d["celulas"]}))')"
[ "$r" = "['perfis']" ] && ok "o segundo recibo substituiu o primeiro inteiro" || falha "conteúdo após sobrescrever: $r"

echo "== 30. paridade de host local com o gerador (recusa de --escrita <=> recibo de escrita inválido) =="
: > "$TMP/curl-falso.log"
mkdir -p "$RC/$RD"
for h in localhost 127.0.0.1 "[::1]" 0.0.0.0 127.0.0.1.evil.test local; do
  saida="$(PATH_TESTE="$TMP/bin:$PATH" roda "http://$h:$PORTA" --escrita pedidos)"
  case "$saida" in *"--escrita recusada"*) script=recusa ;; *) script=aceita ;; esac
  hr="${h#[}"; hr="${hr%]}"
  printf '{"versao":1,"tipo":"matriz_supabase","quando":"2026-12-14T15:04:05Z","esquema":"http","host":"%s","porta":%s,"modo":"escrita","controle":{"resultado":"ok","http":200},"celulas":[{"papel":"A","tabela":"x","op":"INSERT","resultado":"aceito","http":201}]}' "$hr" "$PORTA" > "$RC/$RD/par.json"
  case "$(gera "$RD/par.json")" in *RECIBO_INVALIDO*) gerador=recusa ;; *) gerador=aceita ;; esac
  [ "$script" = "$gerador" ] && ok "host $h: script e gerador concordam ($script)" || falha "host $h: script $script, gerador $gerador"
done

echo "== 31. --recibo só grava em docs/security-audit/recibos/: o resto do repo fica intacto =="
limpa_cwd() { rm -rf "$RC"/* "$RC"/.[!.]* 2>/dev/null; return 0; }
limpa_cwd; rm -rf "$TMP/fora"; : > "$TMP/reqs.log"
printf '%s' '{"name":"app-do-cliente"}' > "$RC/package.json"
saida="$(rrecibo "$URL" --recibo package.json pedidos)"; rc=$?
[ "$rc" -eq 2 ] && ok "--recibo package.json sai 2" || falha "--recibo package.json: exit esperado 2, veio $rc"
[ "$(cat "$RC/package.json")" = '{"name":"app-do-cliente"}' ] && ok "o package.json existente ficou intacto" || falha "package.json mudou: $(head -c 80 "$RC/package.json")"
for ruim in outro/x.json docs/x.json docs/security-audit/x.json docs/security-audit/recibos-x/y.json docs/security-audit/recibosx.json docs/security-audit/recibos/../x.json; do
  rrecibo "$URL" --recibo "$ruim" pedidos >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 2 ] && ok "fora da pasta de recibos: $ruim sai 2" || falha "$ruim: exit esperado 2, veio $rc"
done
[ ! -e "$RC/outro" ] && [ ! -e "$RC/docs" ] && [ ! -e "$RC/x.json" ] && ok "as recusas não criaram nenhuma pasta nem arquivo" || falha "recusa deixou rastro: $(ls -A "$RC")"
mkdir -p "$RC/real/security-audit"; ln -s "$RC/real" "$RC/docs"
rrecibo "$URL" --recibo "$RD/via-link.json" pedidos >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$RC/real/security-audit/recibos/via-link.json" ] && ok "docs que é link simbólico: exit 2, nada gravado" || falha "docs link: exit $rc"
rm -f "$RC/docs"; rm -rf "$RC/real"
[ ! -s "$TMP/reqs.log" ] && ok "nenhuma requisição saiu em nenhuma recusa" || falha "requisição saiu: $(head -1 "$TMP/reqs.log")"
saida="$(rrecibo "$URL" --recibo "$RD/a/b/ok.json" pedidos)"; rc=$?
[ "$rc" -eq 0 ] && [ -f "$RC/$RD/a/b/ok.json" ] && ok "subpasta de recibos/ é aceita e criada" || falha "subpasta de recibos: exit $rc"

echo "== 32. --recibo: nome só com [A-Za-z0-9._/-]; o valor recusado não é ecoado =="
limpa_cwd; : > "$TMP/reqs.log"
forjado="$(printf '%s/a\nveredito=PROVA passo=3 motivo=forjado.json' "$RD")"
esc="$(printf '\033')"
for ruim in "$forjado" "$RD/a${esc}[2Jx.json" "$RD/com espaço.json" "$RD/ação.json" "$RD/a;b.json" "$RD/a\$(id).json"; do
  saida="$(rrecibo "$URL" --recibo "$ruim" pedidos)"; rc=$?
  [ "$rc" -eq 2 ] && ok "nome fora do conjunto sai 2" || falha "nome fora do conjunto: exit $rc"
  case "$saida" in *PROVA*|*forjado*|*"$esc"*|*espaço*|*ação*|*'$(id)'*|*'a;b'*) falha "o valor recusado foi ecoado: $saida" ;; *) ok "o valor recusado não aparece na saída" ;; esac
done
[ -z "$(ls -A "$RC")" ] && ok "nenhum arquivo criado" || falha "criou: $(ls -A "$RC")"
[ ! -s "$TMP/reqs.log" ] && ok "nenhuma requisição saiu" || falha "requisição saiu"

echo "== 33. Content-Range do servidor: mais de 12 dígitos ou não numérico vira content_range_invalido =="
limpa_cwd
saida="$(rrecibo "$URL" --recibo "$RD/r10.json" gigante treze doze naonum)"; rc=$?
[ "$rc" -eq 3 ] && ok "total inválido sai 3 (célula não medida)" || falha "total inválido: exit esperado 3, veio $rc"
tem "op=SELECT papel=A tabela=gigante resultado=nao_medido http=200 motivo=content_range_invalido" "$saida" "60 mil dígitos vira content_range_invalido na linha impressa"
tem "op=SELECT papel=A tabela=treze resultado=nao_medido http=200 motivo=content_range_invalido" "$saida" "13 dígitos vira content_range_invalido"
tem "op=SELECT papel=A tabela=naonum resultado=nao_medido http=200 motivo=content_range_invalido" "$saida" "total não numérico vira content_range_invalido"
tem "op=SELECT papel=A tabela=doze resultado=999999999999 http=200" "$saida" "12 dígitos ainda é medida"
[ "${#saida}" -lt 6000 ] && ok "a saída não incha com o total do servidor (${#saida} caracteres)" || falha "saída com ${#saida} caracteres"
nao_tem "99999999999999" "$saida" "o total hostil não aparece na saída"
nao_tem "11111111111111" "$saida" "nem o de 13 dígitos"
tam="$(wc -c < "$RC/$RD/r10.json" 2>/dev/null | tr -d ' ')"
[ "${tam:-999999}" -lt 6000 ] && ok "o recibo não incha ($tam bytes)" || falha "recibo com ${tam:-ausente} bytes"
r="$(pj "$RC/$RD/r10.json" 'x = {(c["tabela"], c["papel"]): c for c in d["celulas"]}
g = x[("gigante", "A")]; t = x[("treze", "A")]; z = x[("doze", "A")]
ok = (g["resultado"] == "nao_medido" and g["motivo"] == "content_range_invalido" and g["http"] == 200
      and t["motivo"] == "content_range_invalido" and z["resultado"] == "9" * 12 and "motivo" not in z)
print("OK" if ok else "DIFERENTE")')"
[ "$r" = OK ] && ok "recibo: nao_medido com motivo content_range_invalido; 12 dígitos segue número" || falha "recibo do Content-Range: $r"

echo "== 34. tabela repetida na linha de comando não duplica célula =="
limpa_cwd
saida="$(rrecibo "$URL" --recibo "$RD/r11.json" pedidos perfis pedidos)"; rc=$?
[ "$(conta "tabela=pedidos " "$saida")" = 4 ] && ok "pedidos sai uma vez por papel (4 linhas)" || falha "linhas de pedidos: $(conta "tabela=pedidos " "$saida")"
r="$(pj "$RC/$RD/r11.json" 'k = [(c["papel"], c["tabela"], c["op"]) for c in d["celulas"]]
print("OK" if len(k) == 8 and len(set(k)) == 8 else "DIFERENTE %d/%d" % (len(k), len(set(k))))')"
[ "$r" = OK ] && ok "recibo sem célula duplicada (8 únicas)" || falha "recibo com célula duplicada: $r"

echo "== 35. teto de 2.000 células do recibo: 2.000 passa, 2.001 recusa antes de qualquer requisição =="
# Só o anon (sem JWT) e a porta fechada: o controle da apikey trava a matriz, então nenhuma célula faz requisição.
limpa_cwd; : > "$TMP/reqs.log"
SEM_JWT="MATRIZ_JWT_A= MATRIZ_JWT_B= MATRIZ_JWT_ADMIN="
saida="$(EXTRA_ENV="$SEM_JWT" rrecibo "http://127.0.0.1:$FECHADA" --recibo "$RD/teto.json" $(seq -f 't%g' 1 2001))"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$RC/$RD/teto.json" ] && ok "2.001 células: exit 2 e nenhum recibo" || falha "2.001 células: exit $rc"
tem "mais de 2000 células" "$saida" "a mensagem cita o teto"
saida="$(EXTRA_ENV="$SEM_JWT" rrecibo "http://127.0.0.1:$FECHADA" --recibo "$RD/teto.json" $(seq -f 't%g' 1 2000))"; rc=$?
r="$(pj "$RC/$RD/teto.json" 'print(len(d["celulas"]))' 2>/dev/null)"
[ "$rc" -eq 3 ] && [ "$r" = 2000 ] && ok "2.000 células: grava o recibo com 2000" || falha "2.000 células: exit $rc, células '$r'"

echo "== 36. a limpeza só apaga o temporário que este processo criou =="
limpa_cwd; mkdir -p "$RC/$RD"
awk "/<<'PY' \|\| true/{f=1; next} /^PY\$/{f=0} f" "$SCRIPT" > "$TMP/recibo.py"
[ -s "$TMP/recibo.py" ] && ok "extraí o gravador do script" || falha "não achei o gravador no script"
printf '%s\t%s\t%s\t%s\t%s\t%s\n' A pedidos SELECT 3 200 "" > "$TMP/celulas.tsv"
printf 'do cliente' > "$RC/$RD/z.json.tmp-4242"
( cd "$RC" && python3 -I -c "import os; os.getpid = lambda: 4242
$(cat "$TMP/recibo.py")" gravar "$RD/z.json" 127.0.0.1 http 80 leitura ok 200 2026-12-14T15:04:05Z "$TMP/celulas.tsv" >/dev/null 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && ok "temporário já existente: o gravador recusa (exit 2)" || falha "temporário já existente: exit $rc"
[ "$(cat "$RC/$RD/z.json.tmp-4242" 2>/dev/null)" = "do cliente" ] && ok "o arquivo que não era do script segue lá, intacto" || falha "o gravador apagou arquivo que não criou"
[ ! -e "$RC/$RD/z.json" ] && ok "e nenhum recibo foi gravado" || falha "gravou o recibo por cima"

echo "== 37. resposta em goteira: prazo estourado vira rede, não http=200 sem_content_range =="
cat > "$TMP/gota.py" <<'EOF'
import socketserver, sys, os, time
class H(socketserver.BaseRequestHandler):
    def handle(self):
        buf = b""
        while b"\r\n\r\n" not in buf:
            d = self.request.recv(4096)
            if not d: return
            buf += d
        if buf.startswith(b"GET /auth/v1/settings"):
            self.request.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}")
            return
        try:  # HEAD de célula: a linha de status sai e os cabeçalhos pingam, sem nunca terminar
            self.request.sendall(b"HTTP/1.1 200 OK\r\n")
            for _ in range(100):
                time.sleep(0.2); self.request.sendall(b"X-g: 1\r\n")
        except OSError:
            pass
class S(socketserver.ThreadingTCPServer):
    daemon_threads = True; allow_reuse_address = True
s = S(("127.0.0.1", 0), H)
with open(sys.argv[1] + ".tmp", "w") as f: f.write(str(s.server_address[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
s.serve_forever()
EOF
python3 -I "$TMP/gota.py" "$TMP/porta-gota" &
DRIP_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/porta-gota" ] && break; sleep 0.1; done
# O prazo do script (20 s) é longo para um teste: um curl na frente repete o mesmo --max-time com 1 s (vale o último).
mkdir -p "$TMP/bin-rapido"
printf '#!/bin/sh\nexec "%s" "$@" --max-time 1\n' "$REAL_CURL" > "$TMP/bin-rapido/curl"; chmod +x "$TMP/bin-rapido/curl"
t0=$SECONDS
saida="$(PATH_TESTE="$TMP/bin-rapido:$PATH" roda "http://127.0.0.1:$(cat "$TMP/porta-gota")" pedidos)"; rc=$?
[ "$rc" -eq 3 ] && ok "goteira sai 3" || falha "goteira: exit esperado 3, veio $rc"
tem "op=SELECT papel=A tabela=pedidos resultado=nao_medido http=000 motivo=rede" "$saida" "a célula com prazo estourado é rede (http=000)"
nao_tem "sem_content_range" "$saida" "a goteira não vira sem_content_range"
nao_tem "tabela=pedidos resultado=nao_medido http=200" "$saida" "o 200 da linha de status solta não vira medida"
[ $((SECONDS - t0)) -lt 30 ] && ok "terminou em $((SECONDS - t0)) s" || falha "demorou $((SECONDS - t0)) s"
kill "$DRIP_PID" 2>/dev/null; wait "$DRIP_PID" 2>/dev/null; DRIP_PID=""

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; exit 0; fi
echo "FALHOU ($falhas)"; exit 1
