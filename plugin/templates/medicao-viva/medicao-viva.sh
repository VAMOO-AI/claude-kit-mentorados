#!/usr/bin/env bash
# medição viva — o que o banco e o deploy dizem HOJE, numa passada só de leitura.
#
# Modelo para o projeto copiar em scripts/ e rodar num job agendado (medicao-viva.yml, ao
# lado). O CI de PR não tem banco: o gate de migration olha o arquivo, este job olha produção.
# Nasceu de um pentest em que a última medição viva tinha três meses e uma tabela sem RLS, com
# ALL para anon, estava no ar desde a migration seguinte.
#
#   medicao-viva.sh <pasta skills/baseline/scripts do kit> > medicao.md
#
# Mede, cada um só se o projeto tem o que ele precisa (o que falta sai "não medido", nunca some):
#   1. splinter (lints do Supabase Advisor)            SUPABASE_DB_URL_RO
#   2. allowlist de SECURITY DEFINER e de privilégios  + scripts/definer-allowlist.json, scripts/privilegios-allowlist.json
#   3. testes de RLS por papel (*.test.sql)            + TESTES_RLS (padrão: supabase/tests/rls)
#   4. functions no ar × pasta × verify_jwt            SUPABASE_URL, SUPABASE_ACCESS_TOKEN (+ PUBLICAS)
#   5. Auth: cadastro, senha mínima, captcha           SUPABASE_URL, SUPABASE_ANON_KEY (+ SUPABASE_ACCESS_TOKEN)
# A saída é Markdown estável (sem horário), para o job comparar com a da semana anterior e só
# abrir issue quando muda. Exit 0 sempre que rodou; 2 sem a pasta do kit.
set -uo pipefail
KIT="${1:-}"
[ -n "$KIT" ] && [ -f "$KIT/allowlist-banco.py" ] || { echo "uso: $0 <kit>/plugin/skills/baseline/scripts" >&2; exit 2; }
TESTES_RLS="${TESTES_RLS:-supabase/tests/rls}"

bloco() { # bloco <título> <comando...>
  local t="$1"; shift
  local out rc
  out="$("$@" 2>&1)"; rc=$?
  printf '## %s (exit %s)\n\n```\n%s\n```\n\n' "$t" "$rc" "$out"
}
nao() { printf '## %s\n\nnão medido: %s\n\n' "$1" "$2"; }

echo "# Medição viva"
echo
if [ -n "${SUPABASE_DB_URL_RO:-}" ]; then
  bloco "splinter" bash "$KIT/splinter.sh"
  for t in definer privilegios; do
    if [ -f "scripts/$t-allowlist.json" ]; then bloco "allowlist $t" python3 -I "$KIT/allowlist-banco.py" --"$t" "scripts/$t-allowlist.json"
    else nao "allowlist $t" "sem scripts/$t-allowlist.json (gere com allowlist-banco.py --$t <arquivo> --gerar)"; fi
  done
  if [ -d "$TESTES_RLS" ]; then bloco "testes de RLS por papel" bash "$KIT/testes-rls.sh" "$TESTES_RLS"
  else nao "testes de RLS por papel" "sem a pasta $TESTES_RLS (modelos em templates/teste-rls do kit)"; fi
else
  nao "banco" "sem SUPABASE_DB_URL_RO: splinter, allowlists e testes de RLS não rodaram"
fi
if [ -n "${SUPABASE_ACCESS_TOKEN:-}" ]; then bloco "functions no ar × repo × verify_jwt" bash "$KIT/deploy-diff.sh"
else nao "functions no ar × repo × verify_jwt" "sem SUPABASE_ACCESS_TOKEN"; fi
if [ -n "${SUPABASE_URL:-}" ] && [ -n "${SUPABASE_ANON_KEY:-}" ]; then bloco "Auth (cadastro, senha, captcha)" env -u RECOVER_EMAIL_TESTE bash "$KIT/sonda-auth-viva.sh"
else nao "Auth" "sem SUPABASE_URL e SUPABASE_ANON_KEY"; fi
exit 0
