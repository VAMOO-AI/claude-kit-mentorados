#!/usr/bin/env bash
# Os greps de XSS (A5), de handlers e de SSRF (A1-A3) da auditoria-seguranca não devolvem zero
# calado num projeto Next + Supabase.
#
# Os três blocos varriam o que não existe nesse layout: o XSS olhava só src/, app/ e templates/
# (components/ e lib/ na raiz, ou o app numa subpasta, davam zero com o erro engolido por
# 2>/dev/null); a lista de handlers só casava Express/Fastify/Nest/Python/Rails/Go, e a matriz
# das rotas saía vazia; o SSRF só via a origem inline (`fetch(body.url)`), e o comum no App
# Router é `const { url } = await req.json(); ... fetch(url)`. Zero parecia categoria limpa.
#
# O teste extrai cada bloco do próprio .md (o bloco que contém o marcador), roda como está
# escrito em fixtures montadas na hora (só os caminhos de saída em /tmp trocam para a pasta do
# teste) e afirma que cada fixture aparece. Roda em bash e, havendo zsh, no zsh: o agente cola
# o bloco num shell zsh, e `$VAR` sem aspas não separa palavras lá.
#
# Uso: bash tests/test-auditoria-sondas.sh [pasta-das-references]
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
REF="${1:-$RAIZ/plugin/skills/auditoria-seguranca/references}"
A13="$REF/a1-a3-inquilino-permissao-idor.md"; A56="$REF/a5-a6-xss-agente.md"
F0="$REF/fase-0-stack.md"; F67="$REF/fase-6-7-relatorio-issues.md"; A4="$REF/a4-chaves-expostas.md"
[ -f "$A13" ] && [ -f "$A56" ] && [ -f "$F0" ] && [ -f "$F67" ] && [ -f "$A4" ] || { echo "references não encontradas em $REF"; exit 2; }
# Os blocos chamam o denominador.py por ${CLAUDE_PLUGIN_ROOT}, como o agente os cola.
export CLAUDE_PLUGIN_ROOT="$RAIZ/plugin"
DEN="$CLAUDE_PLUGIN_ROOT/skills/auditoria-seguranca/scripts/denominador.py"
[ -f "$DEN" ] || { echo "denominador.py não encontrado em $DEN"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/auditoria-sondas.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
trap 'rm -rf "$TMP"' EXIT
ok()      { printf '  ok    %s\n' "$1"; }
falha()   { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
tem()     { case "$2" in *"$1"*) ok "$3" ;; *) falha "$3 (não achei '$1')" ;; esac; }
nao_tem() { case "$2" in *"$1"*) falha "$3 (achei '$1')" ;; *) ok "$3" ;; esac; }

# Todo bloco ```bash do arquivo que contém o marcador, na ordem em que aparecem.
bloco() {
  awk -v m="$2" '
    /^```bash/ { b = 1; buf = ""; next }
    b && /^```/ { if (index(buf, m)) printf "%s", buf; b = 0; next }
    b { buf = buf $0 "\n" }' "$1"
}
mkdir -p "$TMP/out"
# Um marcador próprio por bloco (`# sonda: <nome>`), para o bloco novo rodar sozinho: os
# marcadores soltos (`webhook`, `/tmp/handlers`) casavam dois blocos cada.
bloco "$A56" '# sonda: xss'              > "$TMP/xss.sh"
bloco "$A13" '# sonda: handlers-next'    | sed "s#/tmp/#$TMP/out/#g" > "$TMP/handlers.sh"
bloco "$A13" '# sonda: ssrf-dois-passos' | sed "s#/tmp/#$TMP/out/#g" > "$TMP/ssrf.sh"
bloco "$A13" 'integration'                | sed "s#/tmp/#$TMP/out/#g" > "$TMP/ssrf-inline.sh"
bloco "$A13" '# sonda: gates-a2'         > "$TMP/gates.sh"
for b in xss handlers ssrf ssrf-inline; do
  [ -s "$TMP/$b.sh" ] || { echo "bloco $b não encontrado nas references"; exit 2; }
done
# Cada marcador casa um bloco só: o texto extraído tem uma linha `# sonda:` e nenhuma outra.
for b in xss handlers ssrf gates; do
  [ "$(/usr/bin/grep -c '^# sonda: ' "$TMP/$b.sh")" -eq 1 ] || falha "marcador do bloco $b não é único (ou não existe)"
done

echo "== o inventário e a contagem saem do denominador.py, não de blocos colados =="
H="$(cat "$TMP/handlers.sh")"; X="$(cat "$TMP/xss.sh")"
tem 'denominador.py' "$H" "bloco de handlers chama o denominador.py"
nao_tem 'find .' "$H" "bloco de handlers não tem find"
nao_tem 'acha()' "$H" "bloco de handlers não tem a função acha()"
nao_tem 'find .' "$X" "bloco de XSS não tem find"
tem '--varridos A5.sinks' "$X" "bloco de XSS conta os arquivos pelo denominador.py --varridos A5.sinks"
tem 'denominador.py' "$(bloco "$F0" 'denominador.py')" "fase-0 roda o denominador.py num bloco bash"
/usr/bin/grep -qF 'workflow n8n exportado' "$F0" \
  && ok "fase-0 diz que só workflow n8n exportado no repo entra no denominador" \
  || falha "fase-0 não diz que só workflow n8n exportado no repo conta"
g="$(bloco "$F67" '--gravar docs/security-audit/findings.json')"
tem 'denominador.py' "$g" "fase-6-7 grava o denominador com --gravar docs/security-audit/findings.json"
gl="$(printf '%s\n' "$g" | /usr/bin/grep -n -- '--gravar' | head -n 1 | cut -d: -f1)"; vl="$(printf '%s\n' "$g" | /usr/bin/grep -n -- '--verificar' | head -n 1 | cut -d: -f1)"
[ -n "$gl" ] && [ -n "$vl" ] && [ "$gl" -lt "$vl" ] && ok "fase-6-7: --gravar vem antes do --verificar" || falha "fase-6-7: --gravar deveria vir antes do --verificar"
if /usr/bin/grep -qF 'lidos' "$A13" && /usr/bin/grep -qF 'triados' "$A13" && /usr/bin/grep -qF 'conta como triado' "$A13"; then
  ok "a1-a3 cita lidos, triados e total, e diz que item do inventário que não é handler conta como triado"
else falha "a1-a3 não cita lidos, triados e 'conta como triado'"; fi

# Projeto Next + Supabase sem src/: app/, components/ e lib/ na raiz.
P="$TMP/next"; mkdir -p "$P/app/api/x" "$P/app/api/y" "$P/app/api/proxy" "$P/app/api/img" \
  "$P/components" "$P/lib" "$P/pages/api" "$P/supabase/functions/f" "$P/supabase/functions/_shared" \
  "$P/node_modules/pkg" "$P/.next/server"
printf 'export default function P({ h }) { return <div dangerouslySetInnerHTML={{ __html: h }} /> }\n' > "$P/app/page.tsx"
printf 'export function L({ url }) { return <a href={url}>ir</a> }\n' > "$P/components/Link.tsx"
printf 'export async function POST(req: Request) { return Response.json({}) }\n' > "$P/app/api/x/route.ts"
printf 'export const dynamic = "force-dynamic"\n' > "$P/app/api/y/route.ts"
printf "'use server'\nexport async function salvar(fd: FormData) {}\n" > "$P/app/actions.ts"
printf 'export default function handler(req, res) { res.json({}) }\n' > "$P/pages/api/legado.ts"
printf 'Deno.serve(() => new Response("ok"))\n' > "$P/supabase/functions/f/index.ts"
printf 'export const x = 1\n' > "$P/supabase/functions/_shared/index.ts"
# SSRF: a origem não está na chamada (corpo lido antes; searchParams), e o inline de sempre.
printf 'export async function POST(req: Request) {\n  const { url } = await req.json()\n  const r = await fetch(url)\n  return new Response(await r.text())\n}\n' > "$P/app/api/proxy/route.ts"
printf 'export async function GET(req: Request) {\n  const alvo = new URL(req.url).searchParams.get("callback")\n  return fetch(alvo)\n}\n' > "$P/app/api/img/route.ts"
printf 'export const avisa = (body) => fetch(body.webhook)\n' > "$P/lib/hook.ts"
# Express junto, para provar que o grep antigo continua contando.
printf "const app = require('express')()\napp.get('/ping', (q, r) => r.send('ok'))\n" > "$P/server.js"
# Não contam: dependência e saída de build com os mesmos sinks.
printf 'export default function P({ h }) { return <div dangerouslySetInnerHTML={{ __html: h }} /> }\n' > "$P/node_modules/pkg/x.tsx"
printf 'export async function POST(req) { const { url } = await req.json(); return fetch(url) }\n' > "$P/node_modules/pkg/route.ts"
printf "'use server'\nexport async function a() {}\n" > "$P/node_modules/pkg/acao.ts"
printf 'export async function POST(req) { const { url } = await req.json(); return fetch(url) }\n' > "$P/.next/server/route.ts"
# Busca de variável que não lê o request (um cliente) não é candidato a SSRF.
printf 'export const baixa = (endpoint) => fetch(endpoint)\n' > "$P/lib/cliente.ts"
# Ambiente virtual e cache do Python: sink dentro deles não conta no XSS.
mkdir -p "$P/venv/lib" "$P/.venv/lib" "$P/app/__pycache__"
for f in venv/lib/x.py .venv/lib/x.py app/__pycache__/x.py; do printf 'def f(h):\n    return raw(h)\n' > "$P/$f"; done

# Formatos que o inventário e a poda já perderam. Rota, página e função chamadas build, dist e
# coverage existem; a poda por nome em qualquer profundidade as escondia do denominador.
R="$TMP/formatos"
mkdir -p "$R/app/api/"{build,coverage,ok,auth,all,head,tsx,semverbo,s1,s2,s3,s4,s5} "$R/app/dist" \
  "$R/app/inline" "$R/app/__tests__" "$R/pages/api/coverage" "$R/lib" "$R/scripts" "$R/gerado" \
  "$R/supabase/functions/"{build,tsxfn,mtsfn,jsfn,com-hifen,com-json,_shared} "$R/supabase/functions/aninhada/sub" \
  "$R/dist/app/api/z" "$R/out/app" "$R/.turbo/x" "$R/.open-next/x" "$R/.claude/worktrees/w/app/api" "$R/dist/componentes"
SINK='export default function P({ h }) { return <div dangerouslySetInnerHTML={{ __html: h }} /> }'
for d in build coverage ok; do printf 'export async function POST() { return Response.json({}) }\n' > "$R/app/api/$d/route.ts"; done
printf 'export const { GET, POST } = handlers\n' > "$R/app/api/auth/route.ts"
printf 'export {\n  handler as GET,\n  handler as POST,\n}\n' > "$R/app/api/all/route.ts"
printf 'export function HEAD() { return new Response(null) }\nexport function OPTIONS() { return new Response(null) }\n' > "$R/app/api/head/route.ts"
printf 'export const GET = () => Response.json({})\n' > "$R/app/api/tsx/route.tsx"
printf 'export const dynamic = "force-dynamic"\n' > "$R/app/api/semverbo/route.ts"
printf 'export async function POST() { return Response.json({}) }\n' > "$R/app/__tests__/route.ts"
printf 'export default function handler(req, res) { res.json({}) }\n' > "$R/pages/api/coverage/index.ts"
printf 'module.exports = (req, res) => res.json({})\n' > "$R/pages/api/legado.js"
printf '"use server"\nexport async function a() {}\n' > "$R/app/acoes.ts"
printf 'export function Form() {\n  async function salvar(fd) { "use server"; await db.x(fd) }\n  return null\n}\n' > "$R/app/inline/Inline.tsx"
for f in build tsxfn mtsfn jsfn com-hifen; do
  e=ts; case "$f" in tsxfn) e=tsx ;; mtsfn) e=mts ;; jsfn) e=js ;; esac
  printf 'Deno.serve(() => new Response("ok"))\n' > "$R/supabase/functions/$f/index.$e"
done
printf '{}\n' > "$R/supabase/functions/com-json/index.json"
printf 'Deno.serve(() => new Response("ok"))\n' > "$R/supabase/functions/aninhada/sub/index.ts"
printf 'export const x = 1\n' > "$R/supabase/functions/_shared/index.ts"
# Saída de build e cópia de worktree na raiz do app: fora.
for f in dist/app/api/z/route.ts out/app/route.ts .turbo/x/route.ts .open-next/x/route.ts .claude/worktrees/w/app/api/route.ts; do
  printf 'export async function POST(req) { const { url } = await req.json(); return fetch(url) }\n' > "$R/$f"
done
# SSRF: um formato por arquivo (a URL vem do request, mas não de um identificador simples).
printf 'export async function POST(req: Request) {\n  const { target } = await req.json()\n  return fetch(target)\n}\n' > "$R/app/api/s1/route.ts"
printf 'export async function POST(req: Request) {\n  const { host } = await req.json()\n  return fetch(`https://${host}/x`)\n}\n' > "$R/app/api/s2/route.ts"
printf 'export async function POST(req: Request) {\n  const { host } = await req.json()\n  return fetch(\n    host,\n    { method: "GET" }\n  )\n}\n' > "$R/app/api/s3/route.ts"
printf 'export async function POST(req: Request) {\n  const { host } = await req.json()\n  return axios({ url: host })\n}\n' > "$R/app/api/s4/route.ts"
printf 'export async function POST(req: Request) {\n  const { host } = await req.json()\n  https.get(host)\n  return new Response()\n}\n' > "$R/app/api/s5/route.ts"
printf '"use server"\nexport async function baixa(fd: FormData) {\n  const link = fd.get("link")\n  return fetch(link as string)\n}\n' > "$R/app/baixa.ts"
printf 'async def job(data):\n    return await client.get(data["url"])\n' > "$R/scripts/job.py"
# Server Action com a URL como argumento tipado (o 'use server' já diz que a entrada é do cliente),
# a diretiva dentro da função, o pages/api que lê só req.body (sem json()/get()/params) e um
# candidato que não é handler com caminho que ordena antes dos handlers.
mkdir -p "$R/app/acts" "$R/aaa"
printf "'use server'\nexport async function importar(url: string) {\n  const r = await fetch(url)\n  return r.text()\n}\n" > "$R/app/acts/arg.ts"
printf 'export function F() {\n  async function importar(url: string) { "use server"; return (await fetch(url)).text() }\n  return null\n}\n' > "$R/app/acts/arg2.tsx"
printf 'export default async function handler(req, res) {\n  const r = await fetch(req.body.url)\n  res.send(await r.text())\n}\n' > "$R/pages/api/corpo.ts"
printf 'def job(d):\n    return requests.get(d["url"])\n' > "$R/aaa/job.py"
printf 'export async function t(req) { const { host } = await req.json(); return fetch(host) }\n' > "$R/lib/x.test.ts"
printf 'export const baixa = (endpoint) => fetch(endpoint)\n' > "$R/lib/ruido.ts"
# XSS: sink em pasta chamada dist/ (não é a da raiz), na raiz podada, e em pasta que o .gitignore cobre.
printf '%s\n' "$SINK" > "$R/app/dist/page.tsx"
printf '%s\n' "$SINK" > "$R/dist/componentes/D.tsx"
printf '%s\n' "$SINK" > "$R/out/D.tsx"
printf '%s\n' "$SINK" > "$R/gerado/B.tsx"
printf 'gerado/\n' > "$R/.gitignore"

# O app numa subpasta (monorepo): o bloco roda de dentro da raiz que a Fase 0 descobre.
M="$TMP/mono/apps/web"; mkdir -p "$M/app" "$M/components"
printf 'export default function P({ h }) { return <p dangerouslySetInnerHTML={{ __html: h }} /> }\n' > "$M/app/page.tsx"
# Workflow n8n exportado no repo: o nó Webhook é handler (entrada pública). O valor de
# parameters.path é dado do alvo e não pode aparecer em saída nenhuma.
mkdir -p "$P/workflows"
printf '{"nodes":[{"name":"Entrada","type":"n8n-nodes-base.webhook","parameters":{"path":"CAMINHO-PLANTADO-9f3","authentication":"none"}},{"name":"Resp","type":"n8n-nodes-base.respondToWebhook","parameters":{}}]}\n' > "$P/workflows/lead.json"
# A2 em pasta NOVA, Next sem src/: mexer em $P mudaria o "arquivos varridos: 2" do XSS.
A2D="$TMP/a2"; mkdir -p "$A2D/components" "$A2D/lib" "$A2D/node_modules/pkg"
printf 'export const Menu = ({ u }) => u.isAdmin ? <b>admin</b> : null\n' > "$A2D/components/Menu.tsx"
printf 'export const guard = (req) => requireRole(req, "admin")\n' > "$A2D/lib/guard.ts"
printf 'export const x = (u) => u.isAdmin && requireRole(u)\n' > "$A2D/node_modules/pkg/x.tsx"
# Pasta sem nenhum arquivo daquelas extensões: o zero tem de dizer que não havia o que varrer.
V="$TMP/vazio"; mkdir -p "$V/docs"; printf '# nada\n' > "$V/docs/a.md"

roda() { # roda <shell> <bloco> <pasta>
  ( cd "$3" && "$1" "$2" 2>&1 )
}

SHELLS=(bash); command -v zsh >/dev/null 2>&1 && SHELLS+=(zsh)
for sh in "${SHELLS[@]}"; do
  echo "== $sh: XSS (A5) varre a partir da raiz do app =="
  s="$(roda "$sh" "$TMP/xss.sh" "$P")"
  tem 'app/page.tsx' "$s" "$sh: dangerouslySetInnerHTML em app/ sem src/"
  tem 'components/Link.tsx' "$s" "$sh: href={url} em components/ (o segundo grep só olhava src/)"
  nao_tem 'node_modules' "$s" "$sh: sink dentro de node_modules não conta"
  nao_tem 'venv' "$s" "$sh: sink em venv/ e .venv/ não conta"
  nao_tem '__pycache__' "$s" "$sh: sink em __pycache__ não conta"
  tem 'arquivos varridos: 2' "$s" "$sh: diz quantos arquivos varreu (2, sem contar node_modules)"
  s="$(roda "$sh" "$TMP/xss.sh" "$M")"
  tem 'app/page.tsx' "$s" "$sh: app dentro de subpasta, rodando da raiz dele"
  s="$(roda "$sh" "$TMP/xss.sh" "$V")"
  tem 'arquivos varridos: 0' "$s" "$sh: sem arquivo daquelas extensões o zero diz que não varreu nada"

  echo "== $sh: handlers por tipo, não só Express =="
  s="$(roda "$sh" "$TMP/handlers.sh" "$P")"
  tem 'app/api/x/route.ts' "$s" "$sh: route handler do App Router"
  y="$(printf '%s\n' "$s" | /usr/bin/grep 'app/api/y/route.ts')"
  tem 'sem verbo exportado' "$y" "$sh: route.ts sem verbo é rota por definição do Next e sai marcada para conferir"
  tem 'app/actions.ts' "$s" "$sh: Server Action ('use server')"
  tem 'pages/api/legado.ts' "$s" "$sh: pages/api"
  tem 'supabase/functions/f/index.ts' "$s" "$sh: Edge Function do Supabase"
  nao_tem '_shared' "$s" "$sh: _shared das Edge Functions não é função"
  nao_tem 'node_modules' "$s" "$sh: handler dentro de node_modules não conta"
  nao_tem '.next/' "$s" "$sh: saída de build não conta"
  tem "$(printf 'rota-app-router\t4')" "$s" "$sh: denominador de rotas do App Router = 4 (x, y, proxy, img; as de node_modules/.next ficam fora)"
  tem "$(printf 'pages-api\t1')" "$s" "$sh: denominador de pages/api = 1"
  tem "$(printf 'server-action\t1')" "$s" "$sh: denominador de Server Actions = 1"
  tem "$(printf 'edge-function\t1')" "$s" "$sh: denominador de Edge Functions = 1"
  tem "$(printf 'n8n-webhook\t1')" "$s" "$sh: nó Webhook de workflow n8n exportado conta como handler (respondToWebhook não)"
  tem 'workflows/lead.json' "$s" "$sh: o workflow n8n aparece na lista"
  nao_tem 'CAMINHO-PLANTADO' "$s" "$sh: parameters.path do nó nunca sai"
  /usr/bin/grep -q 'workflows/lead.json' "$TMP/out/handlers-next.txt" && ok "$sh: a lista gravada em handlers-next.txt leva a linha n8n" || falha "$sh: handlers-next.txt sem a linha n8n"
  nao_tem 'CAMINHO-PLANTADO' "$(cat "$TMP/out/handlers-next.txt")" "$sh: handlers-next.txt não leva o path do nó"
  s="$(roda "$sh" "$TMP/handlers.sh" "$V")"
  tem "$(printf 'n8n-webhook\t0')" "$s" "$sh: sem workflow, o zero de n8n-webhook sai escrito"
  tem "$(printf 'rota-app-router\t0')" "$s" "$sh: sem handler, o zero sai escrito por tipo"
  tem "$(printf 'edge-function\t0')" "$s" "$sh: zero de Edge Function sai escrito"
  tem "$(printf 'server-action\t0')" "$s" "$sh: zero de Server Action sai escrito"

  echo "== $sh: script que não roda não deixa lista de outro projeto =="
  printf 'handler\tvelho/de-outro-projeto.ts\n' > "$TMP/out/handlers-next.txt"
  s="$(cd "$P" && CLAUDE_PLUGIN_ROOT="$TMP/nao-existe" "$sh" "$TMP/handlers.sh" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] && ok "$sh: sem o script, o bloco de handlers sai com erro (rc=$rc)" || falha "$sh: bloco de handlers saiu 0 sem o script"
  [ ! -s "$TMP/out/handlers-next.txt" ] && ok "$sh: handlers-next.txt fica vazio, o antigo não sobrevive" || falha "$sh: handlers-next.txt antigo sobreviveu ao script ausente"
  roda "$sh" "$TMP/handlers.sh" "$P" >/dev/null

  echo "== $sh: gates da A2 varrem a raiz do app =="
  s="$(roda "$sh" "$TMP/gates.sh" "$A2D")"
  tem 'components/Menu.tsx' "$s" "$sh: isAdmin em components/ (sem src/ nem app/)"
  tem 'lib/guard.ts' "$s" "$sh: requireRole em lib/"
  nao_tem 'node_modules' "$s" "$sh: node_modules não conta"

  echo "== $sh: SSRF com a URL fora da chamada =="
  s="$(roda "$sh" "$TMP/ssrf-inline.sh" "$P")"
  tem 'lib/hook.ts' "$s" "$sh: o grep inline de antes continua achando fetch(body.webhook)"
  roda "$sh" "$TMP/handlers.sh" "$P" >/dev/null
  s="$(roda "$sh" "$TMP/ssrf.sh" "$P")"
  tem 'app/api/proxy/route.ts' "$s" "$sh: const { url } = await req.json(); fetch(url)"
  tem 'app/api/img/route.ts' "$s" "$sh: searchParams.get('callback') depois fetch(alvo)"
  nao_tem 'lib/cliente.ts' "$s" "$sh: fetch de variável sem ler o request não é candidato"
  nao_tem 'node_modules' "$s" "$sh: node_modules não conta"
  nao_tem '.next/' "$s" "$sh: saída de build não conta"
  tem 'candidatos: 2 (' "$s" "$sh: candidatos medidos nas fixtures do Next = 2 (proxy, img)"

  echo "== $sh: nome de pasta de saída só poda na raiz do app =="
  s="$(roda "$sh" "$TMP/handlers.sh" "$R")"
  tem 'app/api/build/route.ts' "$s" "$sh: rota chamada build não some"
  tem 'app/api/coverage/route.ts' "$s" "$sh: rota chamada coverage não some"
  tem 'pages/api/coverage/index.ts' "$s" "$sh: pages/api/coverage não some"
  tem 'supabase/functions/build/index.ts' "$s" "$sh: Edge Function chamada build não some"
  for f in dist/app out/app .turbo .open-next .claude; do nao_tem "$f" "$s" "$sh: $f na raiz do app é saída/cópia e fica fora"; done
  nao_tem './' "$s" "$sh: caminho sai sem o prefixo ./"
  s="$(roda "$sh" "$TMP/xss.sh" "$R")"
  tem 'app/dist/page.tsx' "$s" "$sh: sink em app/dist/ continua varrido"
  nao_tem 'dist/componentes' "$s" "$sh: dist/ da raiz fica fora"
  nao_tem 'out/D.tsx' "$s" "$sh: out/ da raiz fica fora"

  echo "== $sh: formatos de rota, Server Action e Edge Function =="
  s="$(roda "$sh" "$TMP/handlers.sh" "$R")"
  tem 'app/api/auth/route.ts' "$s" "$sh: export const { GET, POST } = handlers"
  tem 'app/api/all/route.ts' "$s" "$sh: export { com os nomes na linha seguinte"
  tem 'app/api/head/route.ts' "$s" "$sh: rota que só exporta HEAD e OPTIONS"
  tem 'app/api/tsx/route.tsx' "$s" "$sh: route.tsx com export const GET ="
  nao_tem 'app/__tests__' "$s" "$sh: rota dentro de __tests__ não conta"
  y="$(printf '%s\n' "$s" | /usr/bin/grep 'semverbo')"
  tem 'sem verbo exportado' "$y" "$sh: rota sem verbo sai marcada"
  tem 'app/acoes.ts' "$s" "$sh: 'use server' com aspas duplas"
  tem 'app/inline/Inline.tsx' "$s" "$sh: diretiva dentro da função, na mesma linha da chave"
  tem 'supabase/functions/tsxfn/index.tsx' "$s" "$sh: Edge Function index.tsx"
  tem 'supabase/functions/mtsfn/index.mts' "$s" "$sh: Edge Function index.mts"
  tem 'supabase/functions/jsfn/index.js' "$s" "$sh: Edge Function index.js"
  tem 'supabase/functions/com-hifen/index.ts' "$s" "$sh: Edge Function com hífen no nome"
  nao_tem 'index.json' "$s" "$sh: index.json não é função"
  nao_tem 'aninhada/sub' "$s" "$sh: index.ts de subpasta da função não é função"
  tem "$(printf 'rota-app-router\t13')" "$s" "$sh: denominador de rotas = 13"
  tem "$(printf 'pages-api\t3')" "$s" "$sh: denominador de pages/api = 3"
  tem "$(printf 'server-action\t5')" "$s" "$sh: denominador de Server Actions = 5"
  tem "$(printf 'edge-function\t5')" "$s" "$sh: denominador de Edge Functions = 5"

  echo "== $sh: SSRF, formatos e ordem dos candidatos =="
  s="$(roda "$sh" "$TMP/ssrf.sh" "$R")"
  tem 'app/api/s1/route.ts' "$s" "$sh: const { target } = await req.json(); fetch(target)"
  tem 'app/api/s2/route.ts' "$s" "$sh: fetch(template literal)"
  tem 'app/api/s3/route.ts' "$s" "$sh: fetch( com o argumento na linha seguinte"
  tem 'app/api/s4/route.ts' "$s" "$sh: axios({ url })"
  tem 'app/api/s5/route.ts' "$s" "$sh: https.get(url)"
  tem 'app/baixa.ts' "$s" "$sh: Server Action com fd.get() e fetch(link as string)"
  tem 'scripts/job.py' "$s" "$sh: Python client.get(data[\"url\"])"
  tem 'app/acts/arg.ts' "$s" "$sh: Server Action com a URL como argumento tipado ('use server' no arquivo)"
  tem 'app/acts/arg2.tsx' "$s" "$sh: Server Action com a diretiva dentro da função"
  tem 'pages/api/corpo.ts' "$s" "$sh: pages/api que lê só req.body, sem json() nem get()"
  nao_tem 'lib/ruido.ts' "$s" "$sh: fetch de variável sem ler o request não é candidato"
  nao_tem 'x.test.ts' "$s" "$sh: teste não é candidato"
  nao_tem 'dist/app' "$s" "$sh: saída de build não é candidato"
  tem 'candidatos: 11 (handlers: 9)' "$s" "$sh: candidatos medidos = 11, 9 deles handler do inventário"
  # ordem: o último handler sai antes do primeiro que não é, mesmo com aaa/job.py ordenando antes de app/
  ult="$(printf '%s\n' "$s" | /usr/bin/grep -n '^handler' | tail -n 1 | cut -d: -f1)"; pri="$(printf '%s\n' "$s" | /usr/bin/grep -n '^outro' | head -n 1 | cut -d: -f1)"
  tem 'outro	aaa/job.py' "$s" "$sh: candidato que não é handler sai marcado como outro"
  [ -n "$ult" ] && [ -n "$pri" ] && [ "$ult" -lt "$pri" ] && ok "$sh: candidato que é handler vem antes do que não é" || falha "$sh: handler deveria vir antes de aaa/job.py e scripts/job.py"

  echo "== $sh: SSRF sem o inventário de handlers não engole candidato =="
  rm -f "$TMP/out/handlers-next.txt"
  s="$(roda "$sh" "$TMP/ssrf.sh" "$P")"
  tem 'app/api/proxy/route.ts' "$s" "$sh: sem /tmp/handlers-next.txt o candidato continua na saída"
  tem 'candidatos: 2 (handlers: 0)' "$s" "$sh: sem inventário, 2 candidatos e nenhum marcado handler"
  : > "$TMP/out/handlers-next.txt"
  s="$(roda "$sh" "$TMP/ssrf.sh" "$P")"
  tem 'app/api/img/route.ts' "$s" "$sh: com o inventário vazio o candidato continua na saída"
  tem 'candidatos: 2 (handlers: 0)' "$s" "$sh: inventário vazio, 2 candidatos"
  roda "$sh" "$TMP/handlers.sh" "$P" >/dev/null

  echo "== $sh: grep do shell do agente (função ugrep) não muda o universo =="
  for b in xss handlers ssrf; do
    { printf 'grep() { return 7; }\n'; cat "$TMP/$b.sh"; } > "$TMP/sab-$b.sh"
  done
  s="$(roda "$sh" "$TMP/sab-xss.sh" "$R")"
  tem 'gerado/B.tsx' "$s" "$sh: sink em pasta do .gitignore continua varrido"
  tem 'arquivos varridos: 8' "$s" "$sh: a contagem do find e a varredura do grep são o mesmo universo (8: sem dist/ e out/ da raiz)"
  s="$(roda "$sh" "$TMP/sab-handlers.sh" "$R")"
  tem "$(printf 'rota-app-router\t13')" "$s" "$sh: inventário igual com grep sabotado"
  s="$(roda "$sh" "$TMP/sab-ssrf.sh" "$R")"
  tem 'candidatos: 11 (handlers: 9)' "$s" "$sh: levantamento de SSRF igual com grep sabotado"
done

echo "== o texto diz o que a sonda não mede =="
/usr/bin/grep -qF 'URL que vem de coluna do banco' "$A13" \
  && ok "a1-a3 avisa que URL vinda do banco continua sendo leitura" \
  || falha "a1-a3 não avisa que URL de coluna do banco fica fora do grep"
/usr/bin/grep -qiE 'arquivos varridos' "$A56" \
  && ok "a5-a6 manda conferir que havia arquivo para varrer antes de aceitar zero" \
  || falha "a5-a6 não fala em conferir os arquivos varridos"

echo "== extensões dos greps = grupos de extensão do denominador.py =="
# O script conta por grupo o que cada grep varre. Grep com extensão nova e sem grupo, ou grupo
# sem grep, deixam o denominador contar outro universo que o do grep.
incs() { /usr/bin/grep -oE "\-\-include='[^']+'" | sed "s/--include='//; s/'\$//" | sort -u | tr '\n' ' '; }
# --include do comando lógico (com as linhas continuadas por \) que contém a âncora literal.
inc_ancora() { # inc_ancora <arquivo> <âncora>
  ANCORA="$2" awk '
    /^```/ { b = !b; next }
    !b { next }
    { l = (c ? l " " : "") $0; c = ($0 ~ /\\[ \t]*$/); if (!c) { if (index(l, ENVIRON["ANCORA"])) print l; l = "" } }' "$1" | incs
}
inc_secao() { # inc_secao <arquivo> <prefixo do ## ; vazio = arquivo inteiro>
  awk -v p="$2" '
    p != "" && index($0, "## " p " ") == 1 { s = 1; next }
    p != "" && /^## / { s = 0 }
    p == "" { s = 1 }
    s && /^```bash/ { b = 1; next }
    s && b && /^```/ { b = 0; next }
    s && b { print }' "$1" | incs
}
grupo() { # grupo <cat> [<grupo>]: globs dos grupos include da categoria (ou do grupo), ordenados
  python3 -I "$DEN" --grupos | awk -F'\t' -v c="$1" -v g="${2:-}" '$1 == c && $4 == "include" && (g == "" || $2 == g) { print $3 }' \
    | tr ' ' '\n' | /usr/bin/grep . | sort -u | tr '\n' ' '
}
par_grupo() { # <arquivo> <âncora> <cat> <grupo>
  a="$(inc_ancora "$1" "$2")"; b="$(grupo "$3" "$4")"
  [ -n "$a" ] && [ "$a" = "$b" ] && ok "grupo $3.$4 = --include do grep de '$2'" || falha "grupo $3.$4: grep de '$2' tem [$a], o denominador.py conta [$b]"
}
par_grupo "$A13" '\.(findMany|findFirst'             A1 codigo
par_grupo "$A13" 'isAdmin|canEdit'                    A2 front
par_grupo "$A13" 'requireAuth|requireRole'            A2 servidor
par_grupo "$A13" 'user_meta_?data[^;]{0,40}'          A2 papel
par_grupo "$A13" '(app|router|fastify)\.(get'         A3 handlers
par_grupo "$A13" '\.rpc\('                            A3 gateway
par_grupo "$A13" 'ofetch'                             A3 ssrf
par_grupo "$A56" 'dangerouslySetInnerHTML'            A5 sinks
par_grupo "$A56" '<(p|div|a|table'                    A5 html-servidor
par_grupo "$A56" 'tools?\s*[:=]'                      A6 codigo
par_grupo "$A4"  'LC_ALL=C grep -arnoiE'              A4 config
par_secao() { # <arquivo> <prefixo ##> <cat>: união dos --include da seção = união dos grupos da categoria
  a="$(inc_secao "$1" "$2")"; b="$(grupo "$3")"
  [ -n "$a" ] && [ "$a" = "$b" ] && ok "seção $3: a união dos --include dos blocos = a dos grupos" || falha "seção $3: blocos usam [$a], o denominador.py conta [$b]"
}
par_secao "$A13" A1 A1
par_secao "$A13" A2 A2
par_secao "$A13" A3 A3
par_secao "$A56" A5 A5
par_secao "$A56" A6 A6
par_secao "$A4" '' A4

echo "== python3 -c nas references: sempre com -I =="
# Sem -I o diretório atual entra no sys.path e um re.py/json.py do repo auditado executa no lugar da stdlib.
# Vale para linha de comando dentro de bloco de código; prosa que cita `python3 -c` não conta.
sem_i="$(awk '
  FNR == 1 { b = 0 }
  /^```/ { b = !b; next }
  b && /python3[ \t]+(-c|-)([ \t]|$)/ && !/python3[ \t]+-I/ { print FILENAME ":" FNR }' "$REF"/*.md)"
[ -z "$sem_i" ] && ok "nenhum bloco das references roda python3 -c (ou python3 -) sem -I" \
  || falha "python3 sem -I em bloco de código: $(printf '%s' "$sem_i" | tr '\n' ' ')"

echo
if [ "$falhas" -eq 0 ]; then echo "sondas da auditoria: tudo ok"; exit 0; fi
echo "sondas da auditoria: $falhas falha(s)"; exit 1
