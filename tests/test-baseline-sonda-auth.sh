#!/usr/bin/env bash
# sonda-auth-viva.sh (pilar 03 da baseline): o que o Auth diz hoje, com um curl falso.
#
# Pentest de 26/11/2026: o "esqueci a senha" (/auth/v1/recover) respondia diferente para conta
# que existe, e o CAPTCHA do Auth estava desligado. A sonda só lia o /auth/v1/settings, que não
# traz nenhum dos dois. Aqui: o captcha sai da Management API sem o segredo, e a paridade do
# recover só roda com RECOVER_EMAIL_TESTE (opt-in, conta de teste do time).
#
# Uso: bash tests/test-baseline-sonda-auth.sh
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SONDA="$RAIZ/plugin/skills/baseline/scripts/sonda-auth-viva.sh"
command -v jq >/dev/null 2>&1 || { echo "jq ausente"; exit 2; }

falhas=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sonda-auth.XXXXXX")"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "mktemp -d falhou"; exit 2; }
trap 'rm -rf "$TMP"' EXIT
ok()    { printf '  ok    %s\n' "$1"; }
falha() { printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); }

# curl falso: entende -o, -w '%{http_code}', --data @arquivo e a URL; registra os POST.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'CURL'
#!/usr/bin/env bash
out=/dev/stdout; data=""; url=""; metodo=GET
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w|-H|--max-time|--max-redirs) shift 2 ;;
    -X) metodo="$2"; shift 2 ;;
    --data) data="$(cat "${2#@}")"; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
cod=200; corpo='{}'
case "$url" in
  */auth/v1/settings) corpo='{"disable_signup":true,"mailer_autoconfirm":false,"external":{}}' ;;
  */config/auth) corpo="$(cat "$FAKE_AUTH")" ;;
  */auth/v1/recover)
    echo "POST $data" >> "$FAKE_LOG"
    if [ "$FAKE_RECOVER" = enumera ] && ! printf '%s' "$data" | grep -q '.invalid'; then corpo='{}'
    elif [ "$FAKE_RECOVER" = enumera ]; then cod=400; corpo='{"code":400,"msg":"User not found"}'
    elif [ "$FAKE_RECOVER" = captcha ]; then cod=400; corpo='{"code":400,"msg":"captcha protection: request disallowed (no captcha response)"}'
    fi ;;
esac
printf '%s' "$corpo" > "$out"
printf '%s' "$cod"
CURL
chmod +x "$TMP/bin/curl"
roda() { # roda <arquivo auth.json> <modo recover> [RECOVER_EMAIL_TESTE]
  : > "$TMP/post.log"
  SOUT="$(PATH="$TMP/bin:$PATH" FAKE_AUTH="$1" FAKE_RECOVER="$2" FAKE_LOG="$TMP/post.log" \
          SUPABASE_URL=https://abc.supabase.co SUPABASE_ANON_KEY=anon SUPABASE_ACCESS_TOKEN=pat \
          RECOVER_EMAIL_TESTE="${3:-}" bash "$SONDA" 2>&1)"
}

printf '{"password_min_length":10,"disable_signup":true,"mailer_autoconfirm":false,"security_captcha_enabled":false,"security_captcha_provider":null,"security_captcha_secret":"SEGREDO-NAO-SAI"}' > "$TMP/sem.json"
printf '{"password_min_length":10,"disable_signup":true,"mailer_autoconfirm":false,"security_captcha_enabled":true,"security_captcha_provider":"turnstile","security_captcha_secret":"SEGREDO-NAO-SAI"}' > "$TMP/com.json"

echo "== captcha pela Management API =="
roda "$TMP/sem.json" igual
printf '%s' "$SOUT" | grep -q 'captcha DESLIGADO' && ok "captcha desligado é dito" || falha "captcha desligado não apareceu: $SOUT"
roda "$TMP/com.json" igual
printf '%s' "$SOUT" | grep -q 'captcha LIGADO.*turnstile' && ok "captcha ligado sai com o provedor" || falha "captcha ligado não apareceu: $SOUT"
printf '%s' "$SOUT" | grep -q 'SEGREDO-NAO-SAI' && falha "o security_captcha_secret vazou na saída" || ok "security_captcha_secret nunca sai"
[ -s "$TMP/post.log" ] && falha "sem RECOVER_EMAIL_TESTE a sonda fez POST: $(cat "$TMP/post.log")" || ok "sem RECOVER_EMAIL_TESTE: nenhum POST (só GET)"
SOUT="$(PATH="$TMP/bin:$PATH" SUPABASE_URL=https://abc.supabase.co SUPABASE_ANON_KEY=anon bash "$SONDA" 2>&1)"
printf '%s' "$SOUT" | grep -q 'NAO_MEDIDO captcha' && ok "sem PAT: captcha não medido, apontando o painel" || falha "sem PAT o captcha calou: $SOUT"

echo "== paridade do /auth/v1/recover (opt-in) =="
roda "$TMP/sem.json" igual teste@time.exemplo
printf '%s' "$SOUT" | grep -q 'recover responde igual' && ok "resposta igual = sem enumeração" || falha "recover igual não reconhecido: $SOUT"
[ "$(grep -c . "$TMP/post.log")" -eq 2 ] && grep -q 'teste@time.exemplo' "$TMP/post.log" && grep -q '\.invalid' "$TMP/post.log" \
  && ok "dois POST: a conta de teste e um .invalid" || falha "POSTs do recover errados: $(cat "$TMP/post.log")"
roda "$TMP/sem.json" enumera teste@time.exemplo
printf '%s' "$SOUT" | grep -q 'recover ENUMERA.*400' && ok "resposta diferente = ENUMERA, com os dois status" || falha "enumeração não acusada: $SOUT"
roda "$TMP/com.json" captcha teste@time.exemplo
printf '%s' "$SOUT" | grep -q 'recover exige captcha' && ok "com captcha: diz que o desafio barra, não mede paridade" || falha "recover com captcha mal lido: $SOUT"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; exit 0; fi
echo "$falhas falha(s)"; exit 1
