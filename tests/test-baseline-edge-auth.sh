#!/usr/bin/env bash
# Pilar 04 do collect.sh (edge_auth): guard de cron-secret reconhecido, função aberta acusada.
#
# A heurística procura um guard conhecido no index.ts de cada edge function. Até 15/10/2026 a
# lista não tinha `isCronAuthorized` (guard de cron-secret em _shared, fail-closed e com
# comparação em tempo constante): função protegida virava HIGH "Edge function sem verificação
# de identidade aparente" e travava o /ship. Portado de VAMOO-AI/claude-config-team#337.
#
# Uso: bash tests/test-baseline-edge-auth.sh [caminho-do-collect.sh]
set -uo pipefail
SCRIPT="${1:-$(cd "$(dirname "$0")/.." && pwd)/plugin/skills/baseline/scripts/collect.sh}"
[ -f "$SCRIPT" ] || { echo "script não encontrado: $SCRIPT"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq ausente — o collect.sh depende dele"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/baseline-edge.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
trap 'rm -rf "$TMP"' EXIT

ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }

R="$TMP/repo"
git init -q -b main "$R"
git -C "$R" config user.email t@t; git -C "$R" config user.name t
git -C "$R" config commit.gpgsign false
printf '{"name":"fixture"}\n' > "$R/package.json"
F="$R/supabase/functions"
mkdir -p "$F/_shared" "$F/cron-resumo" "$F/cron-antigo" "$F/aberta"
printf 'export function isCronAuthorized(req: Request): boolean { return false; }\n' > "$F/_shared/cronAuth.ts"
cat > "$F/cron-resumo/index.ts" <<'TS'
import { isCronAuthorized } from "../_shared/cronAuth.ts";
Deno.serve((req) => isCronAuthorized(req) ? new Response("ok") : new Response("no", { status: 401 }));
TS
cat > "$F/cron-antigo/index.ts" <<'TS'
import { verifyCronSecret } from "../_shared/cron.ts";
Deno.serve((req) => verifyCronSecret(req) ? new Response("ok") : new Response("no", { status: 401 }));
TS
cat > "$F/aberta/index.ts" <<'TS'
Deno.serve(() => new Response("qualquer um entra"));
TS
git -C "$R" add -A; git -C "$R" commit -qm base

bash "$SCRIPT" --root "$R" --out "$TMP/out" --pilar 04 >/dev/null 2>"$TMP/err"
J="$TMP/out/findings.json"
[ -f "$J" ] || { echo "findings.json não saiu; stderr: $(head -c 300 "$TMP/err")"; exit 2; }
det="$(jq -r '.findings[] | select(.pilar=="04" and (.title | test("sem verificação de identidade"))) | .detail' "$J")"

echo "== pilar 04: edge_auth =="
case "$det" in *" aberta"*) ok "função sem guard é acusada" ;; *) falha "função aberta não apareceu: ${det:-<sem finding>}" ;; esac
case "$det" in *cron-resumo*) falha "isCronAuthorized não foi reconhecido como guard: $det" ;; *) ok "isCronAuthorized conta como guard" ;; esac
case "$det" in *cron-antigo*) falha "verifyCronSecret deixou de contar como guard: $det" ;; *) ok "verifyCronSecret continua contando" ;; esac
cob="$(jq -r '.coverage[]? | select(.pilar=="04" and .check=="edge_auth") | .reason' "$J" 2>/dev/null)"
case "$cob" in "3 funções"*) ok "_shared fica fora da contagem (3 funções)" ;; *) falha "cobertura inesperada: ${cob:-<vazia>}" ;; esac

echo "== pilar 04: aal2 por edge sensível e rate limit por RPC anônima (F10) =="
# Pentest de 26/11: o projeto exigia aal2 nas policies, mas a edge com service_role que agia em
# nome do usuário não conferia o aal; e o rate limit "existia" porque havia um 429 em algum lugar.
A="$TMP/aal"; mkdir -p "$A/supabase/functions/"{exporta,publica,_shared} "$A/supabase/migrations"
printf '{"name":"fixture"}\n' > "$A/package.json"
cat > "$A/supabase/migrations/001.sql" <<'SQL'
create function public.auth_has_aal2() returns boolean language sql stable as $$ select (auth.jwt() ->> 'aal') = 'aal2' $$;
create function public.busca_cpf(p text) returns int language plpgsql security definer set search_path = '' as $$ begin return 1; end $$;
create function public.busca_ok(p text) returns int language plpgsql security definer set search_path = '' as $$ begin perform public.rate_limit_take('b', 5); return 1; end $$;
SQL
cat > "$A/supabase/functions/exporta/index.ts" <<'TS'
import { createClient } from "npm:@supabase/supabase-js@2";
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
Deno.serve(async (req) => { const { data } = await admin.auth.getUser(req.headers.get("authorization")!); return new Response(JSON.stringify(data)); });
TS
cat > "$A/supabase/functions/publica/index.ts" <<'TS'
// baseline: sem-aal2 webhook do provedor de pagamento, autentica por HMAC
import { createClient } from "npm:@supabase/supabase-js@2";
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
Deno.serve(async (req) => { const u = await admin.auth.getUser(req.headers.get("authorization")!); return new Response("ok"); });
TS
( cd "$A" && git init -q -b main . && git config user.email t@t && git config user.name t && git config commit.gpgsign false && git add -A && git commit -qm base ) >/dev/null 2>&1
bash "$SCRIPT" --root "$A" --out "$TMP/out-aal" --pilar 04 >/dev/null 2>&1
JA="$TMP/out-aal/findings.json"
d="$(jq -r '.findings[] | select(.pilar=="04" and (.title|test("aal2"))) | .detail' "$JA" 2>/dev/null)"
case "$d" in *exporta*) ok "edge com service_role e getUser sem aal = achado, no projeto que usa aal2" ;; *) falha "edge sem aal2 não acusada: ${d:-<sem finding>}" ;; esac
# Só a lista de edges conta: o "citado em <arquivo>" do começo da mensagem pode ser o
# publica/index.ts, conforme a ordem em que o disco lista os arquivos (o CI do 0.115.0 caiu aí).
lista="${d#*sem olhar o aal do JWT:}"; lista="${lista%%. A chave*}"
case "$lista" in *publica*) falha "a marca 'baseline: sem-aal2 <motivo>' não valeu: $d" ;; *) ok "marca 'baseline: sem-aal2 <motivo>' tira a edge da lista" ;; esac
case "$d" in *"citado em supabase/functions/publica"*) falha "a própria marca sem-aal2 virou prova de que o projeto usa aal2: $d" ;; *) ok "a marca sem-aal2 não é citada como uso de aal2" ;; esac
r="$(jq -r '.findings[] | select(.pilar=="04" and (.title|test("RPC .*anon"))) | .detail' "$JA" 2>/dev/null)"
case "$r" in *busca_cpf*) ok "RPC SECURITY DEFINER que anon executa sem rate limit = achado" ;; *) falha "busca_cpf não acusada: ${r:-<sem finding>}" ;; esac
case "$r" in *busca_ok*) falha "RPC com rate_limit no corpo foi acusada: $r" ;; *) ok "RPC com limitador no corpo não é acusada" ;; esac
B="$TMP/semaal"; mkdir -p "$B/supabase/functions/exporta"; printf '{"name":"f"}\n' > "$B/package.json"
cp "$A/supabase/functions/exporta/index.ts" "$B/supabase/functions/exporta/"
( cd "$B" && git init -q -b main . && git config user.email t@t && git config user.name t && git config commit.gpgsign false && git add -A && git commit -qm base ) >/dev/null 2>&1
bash "$SCRIPT" --root "$B" --out "$TMP/out-semaal" --pilar 04 >/dev/null 2>&1
jq -e '.findings[] | select(.title|test("aal2"))' "$TMP/out-semaal/findings.json" >/dev/null 2>&1 && falha "projeto sem MFA recebeu achado de aal2" || ok "projeto que não usa aal2 não recebe o achado"
jq -e '.coverage[] | select(.check=="edge_aal2" and .status=="nao_medido")' "$TMP/out-semaal/findings.json" >/dev/null 2>&1 && ok "sem aal2 no projeto: edge_aal2 nao_medido, dizendo por quê" || falha "cobertura edge_aal2 ausente no projeto sem MFA"
# A marca de exceção contém "aal2". Projeto em que ela é a única menção não exige MFA.
M="$TMP/somarca"; mkdir -p "$M/supabase/functions/"{exporta,publica}; printf '{"name":"f"}\n' > "$M/package.json"
cp "$A/supabase/functions/exporta/index.ts" "$M/supabase/functions/exporta/"
cp "$A/supabase/functions/publica/index.ts" "$M/supabase/functions/publica/"
( cd "$M" && git init -q -b main . && git config user.email t@t && git config user.name t && git config commit.gpgsign false && git add -A && git commit -qm base ) >/dev/null 2>&1
bash "$SCRIPT" --root "$M" --out "$TMP/out-somarca" --pilar 04 >/dev/null 2>&1
jq -e '.findings[] | select(.title|test("aal2"))' "$TMP/out-somarca/findings.json" >/dev/null 2>&1 && falha "só a marca sem-aal2 cita aal2 e o projeto recebeu achado de aal2" || ok "a marca sem-aal2 sozinha não faz o projeto 'usar aal2'"

echo "== deploy-diff.sh: functions no ar × pasta × verify_jwt =="
# Pentest de 26/11: functions apagadas do repo continuavam no ar e o gate lia o diretório, não o
# deploy. O verify_jwt que vale é o do deploy, não o do config.toml.
DD="$(cd "$(dirname "$0")/.." && pwd)/plugin/skills/baseline/scripts/deploy-diff.sh"
P="$TMP/deploy"; mkdir -p "$P/bin" "$P/supabase/functions/"{ok,publica,so-repo,webhook,_shared}
cat > "$P/supabase/config.toml" <<'TOML'
[functions.publica]
verify_jwt = false

[functions.ok]
import_map = "./x.json"
TOML
cat > "$P/bin/curl" <<'CURL'
#!/usr/bin/env bash
out=/dev/stdout; h=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2;; -H) h="$2"; shift 2;; -w|--max-time) shift 2;; -*) shift;; *) url="$1"; shift;; esac; done
case "$h" in @*) grep -q 'Bearer pat-teste' "${h#@}" || { printf '401'; exit 0; } ;; *) printf '401'; exit 0 ;; esac
printf '%s' '[{"slug":"ok","verify_jwt":true},{"slug":"publica","verify_jwt":false},{"slug":"morta","verify_jwt":true},{"slug":"webhook","verify_jwt":false}]' > "$out"
printf '200'
CURL
chmod +x "$P/bin/curl"
DOUT="$(PATH="$P/bin:$PATH" SUPABASE_URL=https://abc.supabase.co SUPABASE_ACCESS_TOKEN=pat-teste bash "$DD" --root "$P" 2>&1)"; DEX=$?
[ "$DEX" -eq 1 ] && ok "diferença sai 1" || falha "deploy-diff saiu $DEX: $DOUT"
printf '%s' "$DOUT" | grep -q '^SO_NO_AR morta' && ok "função no ar sem pasta = SO_NO_AR" || falha "morta não saiu SO_NO_AR: $DOUT"
printf '%s' "$DOUT" | grep -q '^SO_NO_REPO so-repo' && ok "pasta sem deploy = SO_NO_REPO" || falha "so-repo não saiu SO_NO_REPO: $DOUT"
printf '%s' "$DOUT" | grep -q '^VERIFY_JWT_DIFERE webhook' && ok "verify_jwt=false no ar sem declaração = VERIFY_JWT_DIFERE" || falha "webhook não saiu VERIFY_JWT_DIFERE: $DOUT"
printf '%s' "$DOUT" | grep -qE '^(SO_NO_AR|SO_NO_REPO|VERIFY_JWT_DIFERE) (ok|publica|_shared):' && falha "acusou função que bate ou _shared: $DOUT" || ok "ok, publica (config.toml) e _shared não aparecem"
DOUT="$(PATH="$P/bin:$PATH" SUPABASE_URL=https://abc.supabase.co SUPABASE_ACCESS_TOKEN=pat-teste PUBLICAS="webhook" bash "$DD" --root "$P" 2>&1)"
printf '%s' "$DOUT" | grep -q 'VERIFY_JWT_DIFERE webhook' && falha "PUBLICAS não declarou o webhook: $DOUT" || ok "PUBLICAS declara a função pública fora do config.toml"
printf '%s' "$DOUT" | grep -q 'pat-teste' && falha "o PAT apareceu na saída" || ok "o PAT não aparece na saída"
DOUT="$(PATH="$P/bin:$PATH" SUPABASE_URL=https://abc.supabase.co SUPABASE_ACCESS_TOKEN=errado bash "$DD" --root "$P" 2>&1)"; DEX=$?
[ "$DEX" -eq 2 ] && ok "PAT sem acesso: exit 2 (não medido)" || falha "PAT errado saiu $DEX: $DOUT"
DOUT="$(env -u SUPABASE_ACCESS_TOKEN PATH="$P/bin:$PATH" SUPABASE_URL=https://abc.supabase.co bash "$DD" --root "$P" 2>&1)"; DEX=$?
[ "$DEX" -eq 2 ] && ok "sem PAT: exit 2" || falha "sem PAT saiu $DEX"

echo "== templates/medicao-viva: o job semanal diz o que não mediu =="
MV="$(cd "$(dirname "$0")/.." && pwd)/plugin/templates/medicao-viva"
KITB="$(cd "$(dirname "$0")/.." && pwd)/plugin/skills/baseline/scripts"
MOUT="$(cd "$P" && env -u SUPABASE_DB_URL_RO -u SUPABASE_URL -u SUPABASE_ANON_KEY -u SUPABASE_ACCESS_TOKEN bash "$MV/medicao-viva.sh" "$KITB" 2>&1)"; MEX=$?
[ "$MEX" -eq 0 ] && [ "$(printf '%s' "$MOUT" | grep -c 'não medido')" -ge 3 ] && ok "sem segredo nenhum: sai 0 e cada bloco diz 'não medido'" || falha "medicao-viva sem segredo ($MEX): $MOUT"
printf '%s' "$MOUT" | grep -qE '[0-9]{2}:[0-9]{2}:[0-9]{2}' && falha "a saída tem horário (a comparação semanal ia sempre mudar)" || ok "saída sem horário (estável para comparar com a semana anterior)"
grep -qE 'uses: actions/checkout@[0-9a-f]{40}' "$MV/medicao-viva.yml" && ! grep -qE 'uses: [^ ]+@v[0-9]' "$MV/medicao-viva.yml" \
  && ok "medicao-viva.yml fixa as actions por SHA" || falha "medicao-viva.yml com action sem SHA"
grep -q 'issues: write' "$MV/medicao-viva.yml" && grep -q 'contents: read' "$MV/medicao-viva.yml" && ok "permissões mínimas (contents read, issues write)" || falha "permissões do workflow"
grep -q 'sha256=' "$MV/medicao-viva.yml" && ok "issue só quando muda (hash da medição no corpo)" || falha "o workflow não compara com a medição anterior"

echo
if [ "$falhas" -eq 0 ]; then echo "TODOS OS CHECKS PASSARAM"; else echo "$falhas FALHA(S)"; fi
exit "$falhas"
