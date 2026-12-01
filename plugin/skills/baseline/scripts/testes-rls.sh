#!/usr/bin/env bash
# baseline · testes-rls — roda os *.test.sql do projeto (RLS por papel, paridade) contra o banco.
#
# Cada arquivo roda numa transação `read only` que termina em `rollback`: o teste lê e
# personifica (set_config + set local role), não escreve. Por isso pode rodar em produção, num
# job agendado (o CI de PR não tem banco). Modelos: templates/teste-rls/ do kit.
#
#   testes-rls.sh <pasta ou arquivos .test.sql>
#   testes-rls.sh --mordida "<sql que abre a policy>" <arquivo.test.sql>
#
# Resultado por arquivo, pelo que o teste levanta:
#   PASSOU   terminou sem erro
#   FALHOU   erro com 'FALHOU:' (ou qualquer erro que não seja SETUP)
#   SETUP    erro com 'SETUP:': sem dado ou sem ator, o teste não mediu. Não é verde.
# Exit: 0 tudo passou · 1 algum FALHOU · 2 nada falhou mas algum SETUP, ou sem banco/arquivo.
#
# Prova de mordida (--mordida): o teste tem de ficar vermelho com a policy aberta. Roda o SQL
# dado (ex.: "alter policy p on public.t using (true)") e o teste numa transação de ESCRITA que
# termina em rollback. ALTER POLICY pega lock ACCESS EXCLUSIVE na tabela até o rollback e trava
# todo o tráfego dela: só em banco local ou branch descartável. O script recusa host que não
# seja local sem MORDIDA_BANCO_DESCARTAVEL=1. MORDEU (o teste falhou) é o esperado: exit 0.
#
# Banco: $SUPABASE_DB_URL_RO (ou $SUPABASE_DB_URL). A mordida usa $SUPABASE_DB_URL.
set -uo pipefail

MORDIDA=""
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --mordida) MORDIDA="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
command -v psql >/dev/null 2>&1 || { echo "NAO_MEDIDO psql ausente"; exit 2; }

ARQS=()
for a in ${ARGS[@]+"${ARGS[@]}"}; do
  if [ -d "$a" ]; then
    while IFS= read -r f; do ARQS+=("$f"); done < <(find "$a" -type f -name '*.test.sql' | sort)
  elif [ -f "$a" ]; then ARQS+=("$a")
  else echo "NAO_MEDIDO não existe: $a"; exit 2; fi
done
[ ${#ARQS[@]} -gt 0 ] || { echo "NAO_MEDIDO nenhum *.test.sql (passe a pasta ou os arquivos)"; exit 2; }

if [ -n "$MORDIDA" ]; then
  URL="${SUPABASE_DB_URL:-}"
  [ -n "$URL" ] || { echo "NAO_MEDIDO --mordida precisa de \$SUPABASE_DB_URL (transação de escrita)"; exit 2; }
  [ ${#ARQS[@]} -eq 1 ] || { echo "NAO_MEDIDO --mordida é um arquivo por vez"; exit 2; }
  host="$(printf '%s' "$URL" | sed -E 's#^[a-z]+://([^@/]*@)?(\[[^]]*\]|[^:/?]*).*#\2#')"
  case "$host" in
    localhost|127.0.0.1|'[::1]'|::1|host.docker.internal) ;;
    *) if [ "${MORDIDA_BANCO_DESCARTAVEL:-}" != 1 ]; then
         echo "RECUSADO --mordida em '$host': ALTER POLICY trava a tabela até o rollback. Só banco local ou branch descartável (MORDIDA_BANCO_DESCARTAVEL=1)."
         exit 2
       fi ;;
  esac
else
  URL="${SUPABASE_DB_URL_RO:-${SUPABASE_DB_URL:-}}"
  [ -n "$URL" ] || { echo "NAO_MEDIDO sem \$SUPABASE_DB_URL_RO nem \$SUPABASE_DB_URL"; exit 2; }
fi

passou=0; falhou=0; setup=0
for f in "${ARQS[@]}"; do
  if [ -n "$MORDIDA" ]; then
    out="$(psql "$URL" -X -q -v ON_ERROR_STOP=1 -c 'begin' -c "$MORDIDA" -f "$f" -c 'rollback' 2>&1)"; rc=$?
  else
    out="$(psql "$URL" -X -q -v ON_ERROR_STOP=1 -c 'begin transaction read only' -f "$f" -c 'rollback' 2>&1)"; rc=$?
  fi
  msg="$(printf '%s\n' "$out" | grep -E 'ERRO|ERROR|FALHOU:|SETUP:' | head -1 | sed -E 's/^.*(ERRO|ERROR)[^:]*: *//')"
  if [ $rc -eq 0 ]; then
    passou=$((passou+1))
    [ -n "$MORDIDA" ] && echo "NAO_MORDEU $f: o teste passou com a policy aberta, não prova nada" \
                      || echo "PASSOU $f"
  elif printf '%s' "$out" | grep -q 'SETUP:'; then
    setup=$((setup+1)); echo "SETUP $f: $msg"
  else
    falhou=$((falhou+1))
    [ -n "$MORDIDA" ] && echo "MORDEU $f: $msg" || echo "FALHOU $f: $msg"
  fi
done

if [ -n "$MORDIDA" ]; then
  echo "mordida: $falhou mordeu, $passou não mordeu, $setup sem setup"
  [ $passou -gt 0 ] && exit 1
  [ $setup -gt 0 ] && exit 2
  exit 0
fi
echo "testes-rls: $passou passou, $falhou falhou, $setup sem setup (não medido)"
[ $falhou -gt 0 ] && exit 1
[ $setup -gt 0 ] && exit 2
exit 0
