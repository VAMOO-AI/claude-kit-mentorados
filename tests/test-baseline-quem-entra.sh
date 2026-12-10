#!/usr/bin/env bash
# quem-entra.py (pilar 03 da baseline, também lido pelo secscan e pela auditoria-seguranca).
#
# Dois pentests de 11/2026 acharam o mesmo caminho em sistemas com RLS certa em todas as
# tabelas: cadastro do Auth aberto + autorização que confia em "estar autenticado" ou em
# user_metadata. Nenhuma skill do kit via o caminho inteiro:
#   - o bloco [auth] do config.toml não era lido, e sem config.toml a varredura calava;
#   - o grep de user_metadata era só de *.ts e não casava raw_user_meta_data do trigger em .sql;
#   - "auth.role() = 'authenticated'" e "<getter>() is not null" passavam como RLS correta;
#   - o trigger que cria a ficha de acesso com papel padrão não era cruzado com a policy.
# E o grep cru acusava o que a migration seguinte já tinha corrigido, ou lia o _apply_all.sql
# concatenado como se fosse a definição efetiva.
#
# Este teste monta três projetos sintéticos: vulnerável (cada check tem que disparar), o
# mesmo corrigido por migration posterior (os achados corrigidos têm que sumir) e um sem
# config.toml (o cadastro tem que sair "nao_medido", nunca calado). Também confere que o
# collect.sh leva os achados para o pilar 03 e sai 1 com HIGH.
#
# Uso: bash tests/test-baseline-quem-entra.sh [quem-entra.py] [collect.sh]
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
QE="${1:-$RAIZ/plugin/skills/baseline/scripts/quem-entra.py}"
COLLECT="${2:-$RAIZ/plugin/skills/baseline/scripts/collect.sh}"
[ -f "$QE" ] || { echo "script não encontrado: $QE"; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "python3 ausente"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq ausente — o collect.sh depende dele"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/quem-entra.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou — abortando"; exit 2; }
trap 'rm -rf "$TMP"' EXIT

ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }
grava() { mkdir -p "$(dirname "$1")"; cat > "$1"; }
tem()   { grep -q "$(printf 'ACHADO\t%s\t%s\t' "$2" "$3")" "$1"; }   # tem <saida> <sev> <check>
tem_check() { grep -q "$(printf '\t%s\t' "$2")" "$1"; }                 # qualquer severidade
cob()   { grep -q "$(printf 'COBERTURA\t%s\t%s\t' "$2" "$3")" "$1"; }

# ───────────── projeto vulnerável
V="$TMP/vuln"
printf '{"name":"fixture"}\n' | grava "$V/package.json"
grava "$V/supabase/config.toml" <<'EOF'
[auth]
enabled = true
site_url = "http://127.0.0.1:3000"
enable_signup = true
minimum_password_length = 6
password_requirements = ""

[auth.email]
enable_signup = true
enable_confirmations = false
EOF
grava "$V/supabase/migrations/0001_base.sql" <<'EOF'
create table profiles (id uuid primary key, role text, ativo boolean default true);
create table liberacoes (usuario_id uuid, modulo text);
create table fichas (id uuid primary key, papel text);
create table mensagens (id bigint, conversa_id bigint, criado_em timestamptz);

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, role)
  values (new.id, coalesce((new.raw_user_meta_data->>'role'), 'membro'));
  return new;
end;
$$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_membro() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid());
$$;

create or replace function public.papel_ficha() returns text
language sql stable security definer set search_path = public as $$
  select papel from fichas where id = auth.uid();
$$;

create or replace function public.provisiona_ficha() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into fichas (id, papel)
  select new.usuario_id, case when new.modulo = 'fin' then 'financeiro' else 'coordenador' end;
  return new;
end;
$$;
create trigger trg_provisiona after insert on liberacoes
  for each row execute function public.provisiona_ficha();

create or replace function public.meu_email() returns text
language sql stable as $$ select lower(auth.jwt() ->> 'email'); $$;

alter table profiles enable row level security;
drop policy if exists "todos veem perfis" on profiles;
create policy "todos veem perfis" on profiles for select using (auth.role() = 'authenticated');
create policy "membro edita" on profiles for update to authenticated using (is_membro());

do $$ declare t text; begin
  foreach t in array array['contatos','eventos'] loop
    execute format('create policy "leitura com ficha" on public.%I for select to authenticated using (papel_ficha() is not null)', t);
  end loop;
end $$;

drop policy if exists mensagens_inserir on public.mensagens;
create policy mensagens_inserir on public.mensagens
  for insert to authenticated with check (true);
EOF
grava "$V/src/lib/hmac.ts" <<'EOF'
import { createHmac, timingSafeEqual } from "node:crypto";
export function confere(corpo: string, assinatura: string, segredo: string) {
  const esperado = createHmac("sha256", segredo).update(corpo).digest("hex");
  return timingSafeEqual(Buffer.from(esperado), Buffer.from(assinatura));
}
EOF
grava "$V/src/app/api/feed/route.ts" <<'EOF'
export async function GET(req: Request) {
  const url = new URL(req.url);
  if (url.searchParams.get("secret") !== process.env.FEED_SECRET) return new Response(null, { status: 401 });
  return new Response("ok");
}
EOF
grava "$V/src/app/(painel)/loading.tsx" <<'EOF'
export default function Loading() { return null; }
EOF
grava "$V/src/app/(painel)/admin/page.tsx" <<'EOF'
import { redirect } from "next/navigation";
export default async function Admin() {
  const ok = await souAdmin();
  if (!ok) redirect("/");
  return null;
}
EOF
grava "$V/src/app/api/chat/route.ts" <<'EOF'
const LIMITE_DIARIO = 20;
export async function POST() {
  const { count } = await supabase
    .from("mensagens")
    .select("id", { count: "exact", head: true })
    .gte("criado_em", inicio);
  if ((count ?? 0) >= LIMITE_DIARIO) return new Response(null, { status: 429 });
  await supabase.from("perfis").update({ nome: "x" }).eq("id", id);
}
EOF
grava "$V/src/lib/cookies.ts" <<'EOF'
export const opcoesCookie = { domain: ".exemplo.com", maxAge: 34560000 }; // cookie de sessão
EOF
grava "$V/src/lib/papel.ts" <<'EOF'
export const papelDe = (user: any) => user.user_metadata?.role ?? "membro";
EOF

python3 -I "$QE" --root "$V" > "$TMP/v.tsv" 2>"$TMP/v.err"; rc=$?
echo "· projeto vulnerável (exit $rc)"
[ $rc -eq 0 ] && ok "sai 0" || falha "saiu $rc: $(head -3 "$TMP/v.err")"
for par in "MEDIUM auth_signup_aberto" "MEDIUM auth_sem_confirmacao" "MEDIUM auth_senha_curta" \
           "LOW auth_senha_sem_requisito" "HIGH papel_do_metadata" "HIGH papel_do_metadata_app" \
           "MEDIUM autoprovisao_acesso" "MEDIUM papel_sem_conta_ativa" "MEDIUM identidade_por_email" \
           "MEDIUM hmac_sem_janela" "LOW segredo_na_query" "LOW guard_depois_do_stream" \
           "MEDIUM cota_em_tabela_do_usuario" "LOW escrita_sem_conferir" "LOW cookie_longo" \
           "INFO cookie_dominio_mae"; do
  set -- $par
  tem "$TMP/v.tsv" "$1" "$2" && ok "$2 ($1)" || falha "$2 ($1) não disparou"
done
# auth.role() = 'authenticated' (leitura) é MEDIUM; update com is_membro() não entra como
# predicado de existência, mas o helper sem ativo sim. O laço format('... on public.%I ...')
# precisa ser lido como policy.
grep "autenticado_e_membro" "$TMP/v.tsv" | grep -q "todos veem perfis" \
  && ok "auth.role() = 'authenticated' acusado" || falha "auth.role() = 'authenticated' passou calado"
grep "autenticado_e_membro" "$TMP/v.tsv" | grep -q "leitura com ficha" \
  && ok "policy em laço format(... on public.%I) lida" || falha "policy em laço não foi lida"
grep -P 'ACHADO\tHIGH\tpapel_do_metadata_app' "$TMP/v.tsv" 2>/dev/null | grep -q "papel.ts" \
  || grep "papel_do_metadata_app" "$TMP/v.tsv" | grep -q "papel.ts" \
  && ok "user_metadata?.role no app acusado" || falha "user_metadata?.role no app passou"

# ───────────── o mesmo projeto, corrigido por migration posterior
F="$TMP/fix"
cp -R "$V" "$F"
grava "$F/supabase/migrations/0002_corrige.sql" <<'EOF'
-- o papel do cadastro é ignorado: toda conta nasce membro inativo
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, role, ativo) values (new.id, 'membro', false);
  return new;
end;
$$;
create or replace function public.is_membro() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and ativo);
$$;
drop policy if exists "todos veem perfis" on profiles;
create policy "todos veem perfis" on profiles for select using (is_membro());
EOF
grava "$F/supabase/migrations/_apply_all.sql" <<'EOF'
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer as $$
begin
  insert into profiles (id, role) values (new.id, coalesce(new.raw_user_meta_data->>'role', 'membro'));
  return new;
end;
$$;
EOF
python3 -I "$QE" --root "$F" > "$TMP/f.tsv" 2>"$TMP/f.err"; rc=$?
echo "· projeto corrigido por migration posterior (exit $rc)"
tem_check "$TMP/f.tsv" papel_do_metadata && grep "papel_do_metadata" "$TMP/f.tsv" | grep -v "papel.ts" | grep -q ACHADO \
  && falha "papel_do_metadata ainda acusado depois da correção (lido o _apply_all ou a 1ª definição?)" \
  || ok "papel_do_metadata some quando a função efetiva não lê o metadata"
grep "autenticado_e_membro" "$TMP/f.tsv" | grep -q "todos veem perfis" \
  && falha "policy recriada (drop + create) ainda acusada" || ok "drop + create na ordem do arquivo vale o create"
grep "papel_sem_conta_ativa" "$TMP/f.tsv" | grep -q "is_membro" \
  && falha "is_membro com ativo ainda acusado" || ok "helper com ativo não é acusado"
grep "autoprovisao_cadastro" "$TMP/f.tsv" | grep -q "^ACHADO	INFO" \
  && ok "conta que nasce inativa vira INFO" || falha "conta que nasce inativa não virou INFO"
cob "$TMP/f.tsv" sql_fora_do_padrao nao_medido \
  && ok "_apply_all.sql fora do padrão é ignorado e dito na cobertura" || falha "_apply_all.sql não foi para a cobertura"

# ───────────── sem config.toml: o cadastro é não medido, nunca calado
N="$TMP/semcfg"
cp -R "$V" "$N"; rm -f "$N/supabase/config.toml"
python3 -I "$QE" --root "$N" > "$TMP/n.tsv" 2>&1
echo "· projeto sem config.toml"
cob "$TMP/n.tsv" auth_config nao_medido && ok "auth_config sai nao_medido" || falha "sem config.toml o cadastro calou"
grep "autenticado_e_membro" "$TMP/n.tsv" | grep -q "não foi medido" \
  && ok "o achado de predicado diz que o cadastro não foi medido" || falha "o achado de predicado não cita o cadastro não medido"

# ───────────── integração no collect.sh (pilar 03)
if [ -f "$COLLECT" ]; then
  echo "· collect.sh --pilar 03"
  ( cd "$V" && git init -q -b main . && git config user.email t@t && git config user.name t \
      && git config commit.gpgsign false && git add -A && git commit -qm base ) >/dev/null 2>&1
  bash "$COLLECT" --root "$V" --out "$TMP/col" --pilar 03 >/dev/null 2>"$TMP/col.err"; rc=$?
  [ $rc -eq 1 ] && ok "collect sai 1 com HIGH do pilar 03" || falha "collect saiu $rc (esperado 1): $(head -2 "$TMP/col.err")"
  n="$(jq '[.findings[] | select(.pilar=="03" and (.ref|test("quem vira membro")))] | length' "$TMP/col/findings.json" 2>/dev/null)"
  [ "${n:-0}" -ge 10 ] && ok "$n achados do quem-entra no findings.json" || falha "só ${n:-0} achados do quem-entra no findings.json"
  jq -e '.coverage[] | select(.pilar=="03" and .check=="auth_config" and .status=="medido")' "$TMP/col/findings.json" >/dev/null 2>&1 \
    && ok "cobertura auth_config no findings.json" || falha "cobertura auth_config ausente no findings.json"
fi

# ───────────── posse em storage.objects (pentest de 26/11: avatar sem posse)
# "Estar logado" não é dono do arquivo: UPDATE/DELETE sem predicado de posse deixa um usuário
# trocar ou apagar o arquivo do outro. SELECT que faz EXISTS em outra tabela herda a RLS dela.
S="$TMP/storage"
printf '{"name":"fixture"}\n' | grava "$S/package.json"
grava "$S/supabase/migrations/0001_storage.sql" <<'EOF'
create policy "avatar troca" on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and auth.role() = 'authenticated');
create policy "avatar apaga" on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and auth.uid() is not null);
create policy "doc troca" on storage.objects for update to authenticated
  using (bucket_id = 'docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "doc apaga" on storage.objects for delete to authenticated
  using (bucket_id = 'docs' and owner_id = (select auth.uid())::text);
create policy "foto apaga" on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and starts_with(storage.filename(name), public.meu_perfil_id() || '-'));
create policy "midia le" on storage.objects for select to authenticated
  using (bucket_id = 'midia' and exists (select 1 from public.conversas c
                                          where c.id::text = (storage.foldername(name))[1]));
EOF
python3 -I "$QE" --root "$S" > "$TMP/s.tsv" 2>&1
echo "· posse em storage.objects"
grep "storage_sem_posse" "$TMP/s.tsv" | grep -q "avatar troca" && ok "UPDATE com auth.role() = 'authenticated' é acusado" || falha "UPDATE sem posse não acusado: $(head -3 "$TMP/s.tsv")"
grep "storage_sem_posse" "$TMP/s.tsv" | grep -q "avatar apaga" && ok "DELETE com auth.uid() is not null é acusado (existir não é ser dono)" || falha "DELETE com is not null não acusado"
grep "storage_sem_posse" "$TMP/s.tsv" | grep -qE "doc troca|doc apaga|foto apaga" \
  && falha "posse por pasta, owner_id ou prefixo do nome foi acusada" || ok "posse por pasta, owner_id e prefixo do nome passa"
grep "storage_herda_rls" "$TMP/s.tsv" | grep -q "midia le" && ok "SELECT com EXISTS em outra tabela avisa que herda a RLS dela" || falha "SELECT com EXISTS não avisou a herança"
cob "$TMP/s.tsv" storage_posse medido && ok "cobertura storage_posse medida" || falha "cobertura storage_posse ausente"

# ───────────── service_role chamando RPC invoker que lê o chamador (pentest de 26/11, MCP)
# Com service_role não há auth.uid(): a RPC invoker que decide por "quem chama" devolve vazio
# ou, pior, o helper que trata service_role/jwt nulo como "pode tudo" falha aberto. E lista
# vazia tratada como "sem filtro" entrega tudo a quem não tem carteira.
M="$TMP/mcp"
printf '{"name":"fixture"}\n' | grava "$M/package.json"
grava "$M/supabase/migrations/0001_rpc.sql" <<'EOF'
create function public.resumo_invoker() returns bigint language sql stable security invoker
  as $$ select count(*) from public.vendas where dono = auth.uid() $$;
create function public.resumo_definer() returns bigint language sql stable
  as $$ select count(*) from public.vendas where dono = auth.uid() $$
  security definer set search_path = '';
create function public.por_parametro(p_codigos text[]) returns bigint language sql stable
  as $$ select count(*) from public.vendas where p_codigos is null or codigo = any(p_codigos) $$;
create function public.pode_tudo() returns boolean language sql stable
  as $$ select coalesce(auth.jwt() ->> 'role', '') = 'service_role' $$;
create function public.usa_helper() returns bigint language sql stable
  as $$ select count(*) from public.vendas where public.pode_tudo() $$;
create function public.filtra(p_codigos text[]) returns bigint language sql stable
  as $$ select count(*) from public.vendas where cardinality(p_codigos) = 0 or codigo = any(p_codigos) $$;
EOF
grava "$M/supabase/functions/mcp/index.ts" <<'EOF'
import { createClient } from "npm:@supabase/supabase-js@2";
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
export async function resumo() {
  const a = await admin.rpc('resumo_invoker');
  const b = await admin.rpc('resumo_definer');
  const c = await admin.rpc('por_parametro', { p_codigos: ['A1'] });
  const d = await admin.rpc("usa_helper");
  return [a, b, c, d];
}
EOF
grava "$M/src/app.ts" <<'EOF'
import { supabase } from "./cliente";
export const x = () => supabase.rpc('resumo_invoker');
EOF
python3 -I "$QE" --root "$M" > "$TMP/m.tsv" 2>&1
echo "· service_role × RPC invoker"
grep "service_role_rpc_invoker" "$TMP/m.tsv" | grep -q "resumo_invoker" && ok "RPC invoker com auth.uid() chamada com service_role é listada" || falha "resumo_invoker não listada: $(grep -v COBERTURA "$TMP/m.tsv" | head -3)"
grep "service_role_rpc_invoker" "$TMP/m.tsv" | grep -q "usa_helper" && ok "RPC invoker que chama helper que lê o JWT é listada (um nível)" || falha "usa_helper não listada"
grep "service_role_rpc_invoker" "$TMP/m.tsv" | grep -qE "resumo_definer|por_parametro" && falha "listou definer ou RPC com escopo por parâmetro" || ok "SECURITY DEFINER e escopo por parâmetro ficam fora"
grep "service_role_rpc_invoker" "$TMP/m.tsv" | grep -q "src/app.ts" && falha "listou chamada do app (sem service_role)" || ok "chamada do app, sem service_role, fica fora"
grep "^ACHADO" "$TMP/m.tsv" | grep "service_role_rpc_invoker" | grep -qv "^ACHADO	LOW" && falha "service_role_rpc_invoker saiu acima de LOW (é lista de revisão)" || ok "é lista de revisão (LOW), não bloqueio"
grep "lista_vazia_sem_filtro" "$TMP/m.tsv" | grep -q "filtra" && ok "cardinality(p) = 0 or … (lista vazia = sem filtro) é acusado" || falha "lista vazia como sem filtro não acusada"
grep "lista_vazia_sem_filtro" "$TMP/m.tsv" | grep -q "por_parametro" && falha "p is null or … foi acusado (NULL = sem filtro é o contrato)" || ok "p is null or … não é acusado"
cob "$TMP/m.tsv" service_role_rpc medido && ok "cobertura service_role_rpc medida" || falha "cobertura service_role_rpc ausente"

# migrations em src/db/migrations: a pasta é descoberta (num pentest de 11/2026 ficou de fora)
D="$TMP/desc"; mkdir -p "$D/src/db/migrations"
printf '{"name":"fixture"}\n' > "$D/package.json"
cp "$V/supabase/migrations/"*.sql "$D/src/db/migrations/"
python3 -I "$QE" --root "$D" > "$TMP/desc.tsv" 2>&1
grep -qE '[1-9][0-9]* funções efetivas lidas' "$TMP/desc.tsv" \
  && ok "src/db/migrations é lida: $(grep -oE '[0-9]+ funções efetivas lidas' "$TMP/desc.tsv" | head -1)" \
  || falha "src/db/migrations não foi lida: $(grep -iE 'migrations|funções' "$TMP/desc.tsv" | head -2)"

# maxAge vem do repo analisado: o valor era avaliado com eval e a regex aceitava "**", então
# "9**9**9" travava a varredura (achado do piloto do SkillSpector, 10/12/2026). Produto de
# inteiros (com _ de milhar) continua sendo lido; potência e fator vazio são ignorados.
K="$TMP/cookie"; printf '{"name":"fixture"}\n' | grava "$K/package.json"
grava "$K/src/potencia.ts" <<'EOF'
export const c = { maxAge: 9**9**9 }; // cookie
EOF
grava "$K/src/ano.ts" <<'EOF'
export const c = { maxAge: 60 * 60 * 24 * 365 }; // cookie
EOF
grava "$K/src/curto.ts" <<'EOF'
export const c = { maxAge: 1_000 }; // cookie
EOF
grava "$K/src/vazio.ts" <<'EOF'
export const c = { maxAge: 60 * * 24 }; // cookie
EOF
python3 -I - "$QE" "$K" "$TMP/k.tsv" <<'PY'; rc=$?
import subprocess, sys
try:
    with open(sys.argv[3], "w") as out:
        r = subprocess.run([sys.executable, "-I", sys.argv[1], "--root", sys.argv[2]],
                           stdout=out, stderr=subprocess.STDOUT, timeout=20)
    sys.exit(r.returncode)
except subprocess.TimeoutExpired:
    sys.exit(124)
PY
echo "· maxAge lido sem eval (exit $rc)"
[ $rc -ne 124 ] && ok "maxAge: 9**9**9 não trava a varredura" || falha "maxAge: 9**9**9 travou (timeout de 20 s)"
[ $rc -eq 0 ] && ok "sai 0" || falha "saiu $rc: $(head -3 "$TMP/k.tsv")"
grep "cookie_longo" "$TMP/k.tsv" | grep -q "ano.ts" && ok "60 * 60 * 24 * 365 vira cookie_longo" || falha "60 * 60 * 24 * 365 não acusado"
grep "cookie_longo" "$TMP/k.tsv" | grep -qE "potencia.ts|curto.ts|vazio.ts" \
  && falha "potência, fator vazio ou 1_000 acusados como cookie longo" || ok "potência, fator vazio e 1_000 ficam fora"

echo
if [ $falhas -eq 0 ]; then echo "tudo verde"; exit 0; fi
echo "$falhas falha(s)"; exit 1
