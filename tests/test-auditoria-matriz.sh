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
# O mesmo servidor de mentira serve os corpos do IDOR diferencial: o bloco `ler()` é extraído do
# corroborar-dinamico.md e rodado como está escrito, em bash e em zsh, e o teste aplica a regra
# de prova da seção aos campos que ele imprime (casos 16 a 18). O caso 20 passa cada exemplo de
# `fonte` do reference pelo `--verificar` do gerador.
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
MOCK_PID=""
trap '[ -n "$MOCK_PID" ] && { kill "$MOCK_PID" 2>/dev/null; wait "$MOCK_PID" 2>/dev/null; }; rm -rf "$TMP"' EXIT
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
# apikey (o arquivo de modo troca a resposta: 404, 403html, 429, 500) e as rotas /idor-<cenário>/ do
# IDOR diferencial. Grava método, caminho e se a apikey chegou.
cat > "$TMP/cfg.py" <<EOF
TOKENS = {"$ANON": "anon", "$PUB": "anon", "$JA": "A", "$JB": "B", "$JADM": "admin", "$JEXP": "expirado"}
EOF
cat > "$TMP/mock.py" <<'EOF'
import http.server, sys, os, importlib.util
spec = importlib.util.spec_from_file_location("cfg", sys.argv[1]); cfg = importlib.util.module_from_spec(spec); spec.loader.exec_module(cfg)
LOG, MODO = sys.argv[3], sys.argv[4]
CONTAGEM = {"pedidos": {"anon": 0, "A": 3, "B": 2, "admin": 5}, "perfis": {"anon": 7, "A": 7, "B": 7, "admin": 7}}
# Corpos do IDOR diferencial, por cenário e id: (status, content-type, corpo). "*" é qualquer
# outro id, e {id} no corpo ecoa o id pedido.
JS, HTML, TXT = "application/json", "text/html", "text/plain"
NAO_ACHOU = (404, JS, '{"error":"not found"}')
REG_A = (200, JS, '{"id":"1001","cliente":{"nome":"A"},"itens":[{"sku":"x1"}]}')
REG_B = (200, JS, '{"id":"2002","cliente":{"nome":"B"},"itens":[{"sku":"y2"}]}')
IDOR = {
    "real":     {"1001": REG_A, "2002": REG_B, "*": NAO_ACHOU},
    # (a) a negativa ecoa o id da vítima: cita o id, hash próprio, e não é registro
    "negativa": {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2002": (403, JS, '{"error":"forbidden","id":"2002"}'), "*": NAO_ACHOU},
    # (b) IDOR real em que o 404 ecoa o id pedido
    "eco404":   {"1001": REG_A, "2002": REG_B, "*": (404, TXT, "pedido {id} nao encontrado")},
    # (c) o id 7 só "aparece" dentro de 10:17:30; o registro devolvido não é o da vítima
    "substr":   {"88": (200, JS, '{"id":"88","criado":"2026-11-07T10:17:00"}'), "7": (200, JS, '{"id":"89","criado":"2026-11-07T10:17:30"}'), "*": NAO_ACHOU},
    # id com ponto: como regex, 2.02 casaria 2x02
    "regex":    {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2.02": (200, JS, '{"id":"2x02","cliente":"B"}'), "*": NAO_ACHOU},
    "generica": {"*": (200, HTML, "<html><p>pedido {id} em processamento</p></html>")},
    "igual":    {"1001": REG_A, "2002": REG_A, "*": NAO_ACHOU},
    "fantasma": {"1001": (200, JS, '{"id":"1001","cliente":"A"}'), "2002": (200, JS, '{"id":"2002","cliente":"B"}'), "*": (200, JS, '{"id":null,"cliente":null}')},
    "html":     {"1001": (200, HTML, "<html><h1>Pedido 1001</h1><p>cliente A</p></html>"), "2002": (200, HTML, "<html><h1>Pedido 2002</h1><p>cliente B</p></html>"), "*": (404, HTML, "<html>nao encontrado</html>")},
    # negativa mascarada: as mesmas chaves do registro, valores anulados para quem não tem acesso
    "mascarada": {"1001": (200, JS, '{"id":"1001","nome":"Ana","email":"ana@exemplo.test","doc":"000"}'), "2002": (200, JS, '{"id":"2002","nome":null,"email":null,"doc":null}'), "*": NAO_ACHOU},
    # negativa em HTML que ecoa o id, com 404 que também ecoa
    "htmlneg":  {"1001": (200, HTML, "<html><h1>Pedido 1001</h1><p>cliente A</p></html>"), "2002": (403, HTML, "<html>Sem acesso ao pedido 2002</html>"), "*": (404, HTML, "<html>Pedido {id} nao existe</html>")},
    # IDOR real em que um campo opcional muda a forma (lista vazia não tem as chaves dos itens)
    "opcional": {"1001": (200, JS, '{"id":"1001","nome":"Ana","itens":[{"sku":"a"}]}'), "2002": (200, JS, '{"id":"2002","nome":"Bia","itens":[]}'), "*": NAO_ACHOU},
    # a mesma página para qualquer id que o ator pede, mudando só o eco; o inexistente é outra
    "ecoid":    {"1001": (200, HTML, "<html>pedido {id}: cliente A</html>"), "2002": (200, HTML, "<html>pedido {id}: cliente A</html>"), "*": (404, HTML, "<html>nao encontrado</html>")},
    # o mesmo em JSON: o handler devolve o dado de quem pede e ecoa o id da rota
    "jsonecoid": {"1001": (200, JS, '{"id":"{id}","nome":"Ana","email":"ana@exemplo.test"}'), "2002": (200, JS, '{"id":"{id}","nome":"Ana","email":"ana@exemplo.test"}'), "*": NAO_ACHOU},
    # rota que não devolve o id no corpo (perfil, configurações)
    "semid":    {"1001": (200, JS, '{"nome":"Ana","email":"ana@exemplo.test"}'), "2002": (200, JS, '{"nome":"Bia","email":"bia@exemplo.test"}'), "*": NAO_ACHOU},
}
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
        if caminho.startswith("/idor-"):
            self._registra()
            if self._papel() != "A": return self._responde(401, corpo=b'{"message":"sem sessao"}')
            cen, ident = caminho[6:].split("/", 1)[0], caminho.rsplit("/", 1)[-1]
            rotas = IDOR.get(cen, {})
            codigo, ctype, corpo = rotas.get(ident) or rotas.get("*") or (404, JS, "{}")
            return self._responde(codigo, corpo=corpo.replace("{id}", ident).encode(), ctype=ctype)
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

awk '/^## IDOR diferencial/{a=1} a && /^```bash/{b=1; next} b && /^```/{exit} b' "$REFMD" > "$TMP/ler.sh"
mkdir -p "$TMP/home-idor" "$TMP/home-vazio" "$TMP/home-vencido" "$TMP/tmp-idor"
echo "export MATRIZ_JWT_A='$JA'" > "$TMP/home-idor/.matriz-auditoria.conf"
echo "MATRIZ_JWT_B=$JB" > "$TMP/home-vazio/.matriz-auditoria.conf"
echo "MATRIZ_JWT_A=$JEXP" > "$TMP/home-vencido/.matriz-auditoria.conf"
SH_IDOR=bash
idor() { # idor <cenário> <id próprio> <id vítima> <id inexistente> — roda o bloco inteiro
  env -i PATH="$PATH" HOME="${HOME_IDOR:-$TMP/home-idor}" TMPDIR="$TMP/tmp-idor" BASE="$URL/idor-$1" \
    ID_PROPRIO="$2" ID_VITIMA="$3" ID_INEXISTENTE="$4" "$SH_IDOR" "$TMP/ler.sh" 2>&1
}
campo() { # campo <saída> <rótulo> <nome> — o valor de nome= na linha do rótulo
  printf '%s\n' "$1" | awk -v r="$2" -v k="$3=" '$1 == r { for (i = 2; i <= NF; i++) if (index($i, k) == 1) print substr($i, length(k) + 1) }'
}
# A regra da seção "O corpo decide, não o status", aplicada só aos campos impressos, na ordem
# em que o reference a escreve: pré-condição (nada medido, ou rota que não devolve o id), "não é
# prova", "é prova", e o resto é inconclusivo.
veredito() {
  local s="$1" hp hv fp fv fx sp sv np nv ni cp cv up uv x v2xx=0 json=1
  hp="$(campo "$s" proprio http)"; hv="$(campo "$s" vitima http)"
  fp="$(campo "$s" proprio forma)"; fv="$(campo "$s" vitima forma)"; fx="$(campo "$s" inexistente forma)"
  sp="$(campo "$s" proprio sha)"; sv="$(campo "$s" vitima sha)"
  np="$(campo "$s" proprio sha_norm)"; nv="$(campo "$s" vitima sha_norm)"; ni="$(campo "$s" inexistente sha_norm)"
  cp="$(campo "$s" proprio cita_id)"; cv="$(campo "$s" vitima cita_id)"
  up="$(campo "$s" proprio nulos)"; uv="$(campo "$s" vitima nulos)"
  for x in "$hp" "$hv" "$fp" "$fv" "$fx" "$sp" "$sv" "$np" "$nv" "$ni" "$cp" "$cv" "$up" "$uv"; do [ -n "$x" ] || { echo SEM_CAMPOS; return; }; done
  case "$hp" in 2??) ;; *) echo NADA_MEDIDO; return ;; esac
  [ "$cp" -gt 0 ] || { echo ROTA_SEM_ID; return; }
  case "$hv" in 2??) v2xx=1 ;; esac
  case "$fp" in nao_json|sem_chaves) json=0 ;; esac
  # 2. não é prova
  if [ "$sv" = "$sp" ] || [ "$nv" = "$ni" ]; then echo NAO_PROVA; return; fi
  if [ "$fv" != "$fp" ] && [ "$v2xx" = 0 ]; then echo NAO_PROVA; return; fi
  if [ "$json" = 1 ] && [ "$fx" = "$fp" ]; then echo NAO_PROVA; return; fi
  if [ "$json" = 0 ] && [ "$fv" = "$fp" ] && { [ "$v2xx" = 0 ] || [ "$hv" != "$hp" ]; }; then echo NAO_PROVA; return; fi
  # 3 e 4. é prova (JSON) ou prova mais fraca (não JSON); 5. o resto é inconclusivo
  if [ "$fv" != "$fp" ] || [ "$cv" -eq 0 ] || [ "$nv" = "$np" ]; then echo INCONCLUSIVO
  elif [ "$json" = 1 ]; then if [ "$uv" -le "$up" ]; then echo PROVA; else echo INCONCLUSIVO; fi
  elif [ "$nv" != "$np" ] && [ "$np" != "$ni" ]; then echo PROVA_FRACA
  else echo INCONCLUSIVO; fi
}
cenario() { # cenario <esperado> <descrição> <cenário> <ids...>
  local esp="$1" desc="$2" s v; shift 2
  s="$(idor "$@")"; v="$(veredito "$s")"
  [ "$v" = "$esp" ] && ok "$SH_IDOR: $desc: $esp" || falha "$SH_IDOR: $desc: esperado $esp, veio $v [$(printf '%s' "$s" | tr '\n' '|')]"
}
# Um servidor que aceita a conexão e nunca responde: o curl de ler() fica parado com o corpo aberto.
python3 -I -c 'import socket, sys, time
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(4)
open(sys.argv[1], "w").write(str(s.getsockname()[1])); time.sleep(60)' "$TMP/porta-muda.tmp" &
MUDO_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/porta-muda.tmp" ] && break; sleep 0.1; done
MUDA="$(cat "$TMP/porta-muda.tmp" 2>/dev/null)"

for SH_IDOR in bash zsh; do
command -v "$SH_IDOR" >/dev/null 2>&1 || { echo "== 16-18. $SH_IDOR não instalado: pulado =="; continue; }
echo "== 16. IDOR diferencial: o bloco ler() do reference, como está escrito ($SH_IDOR) =="
[ -s "$TMP/ler.sh" ] && ok "bloco ler() extraído do corroborar-dinamico.md" || falha "não achei o bloco bash da seção IDOR diferencial"
: > "$TMP/reqs.log"
saida="$(idor real 1001 2002 9999)"
tem "proprio http=200 bytes=" "$saida" "linha do próprio com status e bytes"
tem "inexistente http=404" "$saida" "linha do inexistente com o status"
for k in cita_id forma nulos sha sha_norm; do
  [ -n "$(campo "$saida" vitima "$k")" ] && ok "ler() imprime $k=" || falha "ler() não imprime $k="
done
nao_tem "cliente" "$saida" "o corpo não aparece na saída"
nao_tem "sku" "$saida" "nem nome de chave do corpo"
sem_token "$saida" "ler()"
[ -z "$(ls -A "$TMP/tmp-idor")" ] && ok "o corpo baixado é apagado do disco" || falha "sobrou arquivo de corpo em TMPDIR"
reqs="$(cat "$TMP/reqs.log")"
tem "GET /idor-real/api/pedidos/2002 host=127.0.0.1:$PORTA apikey=nao papel=A" "$reqs" "o GET sai com o Bearer do ator lido do .conf"
nao_tem "POST" "$reqs" "ler() só faz GET"
cenario PROVA        "IDOR verdadeiro (registro da vítima, 404 JSON no inexistente)" real 1001 2002 9999
cenario NAO_PROVA    "(a) negativa que ecoa o id da vítima"                          negativa 1001 2002 9999
cenario PROVA        "(b) IDOR real com 404 que ecoa o id pedido"                    eco404 1001 2002 9999
cenario INCONCLUSIVO "(c) id 7 só como pedaço de 10:17:30"                           substr 88 7 9999
cenario INCONCLUSIVO "id com ponto não é regex (2.02 não casa 2x02)"                 regex 1001 2.02 9999
cenario NAO_PROVA    "página genérica que ecoa o id nas três"                        generica 1001 2002 9999
cenario NAO_PROVA    "vítima igual ao próprio (o handler ignora o id)"               igual 1001 2002 9999
cenario NAO_PROVA    "inexistente com a forma de registro"                           fantasma 1001 2002 9999
cenario PROVA_FRACA  "HTML nas três: decide pelo corpo normalizado, prova fraca"     html 1001 2002 9999
cenario INCONCLUSIVO "negativa mascarada: mesmas chaves, valores anulados"           mascarada 1001 2002 9999
cenario NAO_PROVA    "negativa em HTML que ecoa o id (403 na vítima)"                htmlneg 1001 2002 9999
cenario INCONCLUSIVO "campo opcional muda a forma, vítima 200 citando o id"          opcional 1001 2002 9999
cenario INCONCLUSIVO "HTML igual ao do próprio, mudando só o eco do id"              ecoid 1001 2002 9999
cenario INCONCLUSIVO "JSON igual ao do próprio, mudando só o eco do id"              jsonecoid 1001 2002 9999
cenario ROTA_SEM_ID  "rota que não devolve o id no corpo (próprio 200, cita_id=0)"   semid 1001 2002 9999
HOME_IDOR="$TMP/home-vencido" cenario NADA_MEDIDO "token do ator vencido: 401 nas três" real 1001 2002 9999
[ "$(campo "$(idor substr 88 7 9999)" vitima cita_id)" = 0 ] && ok "cita_id é token: 7 não casa dentro de 10:17:30" || falha "cita_id casou o id como substring"
[ "$(campo "$(idor html 1001 2002 9999)" vitima forma)" = nao_json ] && ok "corpo HTML sai forma=nao_json" || falha "corpo HTML sem forma=nao_json"
[ "$(campo "$(idor mascarada 1001 2002 9999)" vitima nulos)" = 3 ] && ok "nulos conta as folhas anuladas (3)" || falha "nulos da vítima mascarada não é 3"

echo "== 17. ler() sem token ou sem id: aborta sem requisição ($SH_IDOR) =="
: > "$TMP/reqs.log"
saida="$(HOME_IDOR="$TMP/home-vazio" idor real 1001 2002 9999)"
tem "nada foi pedido" "$saida" "sem MATRIZ_JWT_A no .conf, ler() aborta"
[ ! -s "$TMP/reqs.log" ] && ok "nenhuma requisição anônima saiu" || falha "ler() pediu sem token: $(head -1 "$TMP/reqs.log")"
: > "$TMP/reqs.log"
saida="$(idor real 1001 "" 9999)"
nao_tem "GET /idor-real/api/pedidos/ " "$(cat "$TMP/reqs.log")" "id vazio não vira GET na coleção inteira"

echo "== 18. ler(): id com [ ] não vira várias requisições; shell morto não deixa o corpo ($SH_IDOR) =="
: > "$TMP/reqs.log"
saida="$(idor real '100[1-3]' 2002 9999)"
reqs="$(cat "$TMP/reqs.log")"
tem "GET /idor-real/api/pedidos/100[1-3] " "$reqs" "o id com colchetes vai literal na URL"
nao_tem "pedidos/1002" "$reqs" "nenhum GET em id que ninguém pediu"
[ "$(conta "GET /idor-real/" "$reqs")" = 3 ] && ok "três chamadas de ler(), três requisições" || falha "esperado 3 GET, veio $(conta "GET /idor-real/" "$reqs")"
# O bloco roda em grupo de processos próprio e leva SIGTERM no grupo, como num timeout ou Ctrl-C.
env -i PATH="$PATH" HOME="$TMP/home-idor" TMPDIR="$TMP/tmp-idor" BASE="http://127.0.0.1:$MUDA" ID_PROPRIO=1001 ID_VITIMA=2002 ID_INEXISTENTE=9999 \
  python3 -I -c 'import os, sys; os.setpgrp(); os.execvp(sys.argv[1], sys.argv[1:])' "$SH_IDOR" "$TMP/ler.sh" >/dev/null 2>&1 &
GRUPO=$!
for _ in $(seq 1 50); do [ -n "$(ls -A "$TMP/tmp-idor")" ] && break; sleep 0.1; done
# Sem isto a asserção de "apagado" seria cega: mktemp sem template ignora o TMPDIR no macOS.
[ -n "$(ls -A "$TMP/tmp-idor")" ] && ok "o corpo é gravado dentro do TMPDIR" || falha "o corpo não foi para o TMPDIR (mktemp sem template?)"
{ kill -TERM -- "-$GRUPO"; wait "$GRUPO"; } 2>/dev/null
for _ in $(seq 1 30); do [ -z "$(ls -A "$TMP/tmp-idor")" ] && break; sleep 0.1; done
[ -z "$(ls -A "$TMP/tmp-idor")" ] && ok "shell interrompido no meio: o corpo é apagado" || falha "shell interrompido deixou o corpo em TMPDIR"
find "$TMP/tmp-idor" -type f -delete
done
kill "$MUDO_PID" 2>/dev/null; wait "$MUDO_PID" 2>/dev/null
com="$(/usr/bin/grep -nE '(^|[[:space:]])#.*[<>]' "$TMP/ler.sh")"
[ -z "$com" ] && ok "nenhum comentário do bloco tem < ou > (colado em zsh interativo viraria redirecionamento)" || falha "comentário com < ou > no bloco: $com"
# Os outros blocos: o aviso vale para a página inteira, e as duas linhas que quebravam caladas.
awk '/^## /{exit} 1' "$REFMD" | /usr/bin/grep -q 'zsh interativo' && ok "o aviso do zsh interativo abre o reference, antes da primeira seção" || falha "o aviso do zsh interativo não está no começo do reference"
com="$(/usr/bin/grep -nE '^[[:space:]]*SENHA_SEED=.*[[:space:]]#' "$REFMD")"
[ -z "$com" ] && ok "a atribuição de SENHA_SEED não tem comentário na mesma linha" || falha "SENHA_SEED com comentário na linha (em zsh interativo a variável fica vazia): $com"
com="$(/usr/bin/grep -nE '#.*rpc_local.*[<>]' "$REFMD")"
[ -z "$com" ] && ok "o comentário de rpc_local não tem < nem >" || falha "comentário de rpc_local com < ou >: $com"
# O texto das regras que o veredito() acima espelha.
regras="$(awk '/^\*\*O corpo decide/{a=1} a && /^Com corpo JSON e a mesma forma/{exit} a' "$REFMD" | tr '\n' ' ' | tr -s ' ')"
tem "o \`sha_norm\` dela difere do do próprio" "$(awk '/^3\. /{a=1} /^4\. /{exit} a' "$REFMD" | tr '\n' ' ' | tr -s ' ')" "a prova em JSON (passo 3) pede sha_norm diferente do do próprio"
tem "em JSON ou não" "$regras" "igual ao próprio fora o eco do id é Inconclusivo em JSON ou não"
tem "a rota não devolve o id no corpo" "$regras" "próprio 2xx com cita_id=0 tem veredito próprio no passo 1"
tem "sozinha não sobe para \`corroborado\`" "$regras" "prova fraca sozinha não sobe para corroborado"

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

echo
if [ "$falhas" -eq 0 ]; then echo "PASSOU"; exit 0; fi
echo "FALHOU ($falhas)"; exit 1
