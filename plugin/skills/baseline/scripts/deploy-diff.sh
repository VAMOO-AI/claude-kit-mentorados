#!/usr/bin/env bash
# baseline · deploy-diff — as edge functions NO AR contra a pasta e contra o que foi declarado.
#
# Por que existe (pentest de 26/11/2026): funções apagadas do repo continuavam no ar (o gate do
# projeto lia o diretório, não o deploy) e o baseline aceitava o código morto. E o verify_jwt
# que vale é o do deploy: uma função publicada sem o config.toml volta para verify_jwt=true, ou
# uma publicada à mão com --no-verify-jwt fica aberta sem ninguém ter declarado.
#
# Só leitura: um GET na Management API (GET /v1/projects/<ref>/functions).
#   SUPABASE_URL           https://<ref>.supabase.co   (ou SUPABASE_PROJECT_REF=<ref>)
#   SUPABASE_ACCESS_TOKEN  PAT com acesso ao projeto (vai num arquivo de header 0600, nunca no argv)
#   PUBLICAS               opcional: nomes que o projeto publica sem verify_jwt fora do config.toml
#                          (ex.: a lista PUBLIC_FUNCTIONS do workflow de deploy), separados por espaço
#   deploy-diff.sh [--root DIR]
#
# Declarado = [functions.<nome>] verify_jwt = false no supabase/config.toml, ou o nome em
# PUBLICAS; o resto é verify_jwt = true (o padrão da plataforma).
# Saída, uma linha por fato:
#   SO_NO_AR <nome>           no ar e sem pasta em supabase/functions (código morto ou deploy à mão)
#   SO_NO_REPO <nome>         pasta sem deploy (não chegou em produção)
#   VERIFY_JWT_DIFERE <nome>  no ar=<x> declarado=<y>
#   OK <n> funções batem
# Exit: 0 bate · 1 diferença · 2 não mediu.
set -uo pipefail

ROOT="."
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "argumento desconhecido: $1" >&2; exit 2 ;;
  esac
done
cd "$ROOT" 2>/dev/null || { echo "NAO_MEDIDO root inválido: $ROOT"; exit 2; }
command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || { echo "NAO_MEDIDO curl e jq são necessários"; exit 2; }

: "${SUPABASE_ACCESS_TOKEN:=}" ; : "${SUPABASE_URL:=}" ; : "${SUPABASE_PROJECT_REF:=}" ; : "${PUBLICAS:=}"
ref="$SUPABASE_PROJECT_REF"
if [ -z "$ref" ] && [ -n "$SUPABASE_URL" ]; then ref="${SUPABASE_URL#*://}"; ref="${ref%%.*}"; fi
[ -n "$ref" ] || { echo "NAO_MEDIDO sem SUPABASE_URL nem SUPABASE_PROJECT_REF"; exit 2; }
[ -n "$SUPABASE_ACCESS_TOKEN" ] || { echo "NAO_MEDIDO sem SUPABASE_ACCESS_TOKEN: a lista do deploy só sai pela Management API"; exit 2; }
[ -d supabase/functions ] || { echo "NAO_MEDIDO sem supabase/functions nesta raiz (use --root)"; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/deploy-diff.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
( umask 077; printf 'Authorization: Bearer %s\n' "$SUPABASE_ACCESS_TOKEN" > "$TMP/pat.h" )
cod="$(curl -sS -o "$TMP/fns.json" -w '%{http_code}' --max-time 20 -H @"$TMP/pat.h" \
        "https://api.supabase.com/v1/projects/$ref/functions" 2>/dev/null)"
rm -f "$TMP/pat.h"
if [ "$cod" != "200" ] || ! jq -e 'type == "array"' "$TMP/fns.json" >/dev/null 2>&1; then
  echo "NAO_MEDIDO GET /v1/projects/<ref>/functions → ${cod:-sem resposta} (PAT sem acesso ao projeto?)"
  exit 2
fi

jq -r '.[] | "\(.slug)\t\(if has("verify_jwt") then .verify_jwt else "?" end)"' "$TMP/fns.json" | sort > "$TMP/ar.tsv"
find supabase/functions -mindepth 1 -maxdepth 1 -type d ! -name '_*' ! -name '.*' -exec basename {} \; | sort > "$TMP/repo.txt"

# [functions.<nome>] … verify_jwt = false  (só o bloco da própria função)
declarado_false=""
if [ -f supabase/config.toml ]; then
  declarado_false="$(awk '
    /^[[:space:]]*\[/ { sec=""; if (match($0, /^[[:space:]]*\[functions\.[^]]+\]/)) { s=substr($0, RSTART, RLENGTH); gsub(/^[[:space:]]*\[functions\.|\]$/, "", s); gsub(/"/, "", s); sec=s } ; next }
    sec != "" && /^[[:space:]]*verify_jwt[[:space:]]*=[[:space:]]*false/ { print sec }
  ' supabase/config.toml)"
fi
publica() { printf '%s\n%s\n' "$declarado_false" "$PUBLICAS" | tr ' ' '\n' | grep -qxF "$1"; }

dif=0; batem=0; jwt_sem_campo=0
cut -f1 "$TMP/ar.tsv" > "$TMP/ar.txt"
while IFS= read -r n; do [ -n "$n" ] && { echo "SO_NO_AR $n: publicada e sem pasta em supabase/functions (código morto no ar, ou deploy fora do repo)"; dif=$((dif+1)); }; done < <(comm -23 "$TMP/ar.txt" "$TMP/repo.txt")
while IFS= read -r n; do [ -n "$n" ] && { echo "SO_NO_REPO $n: pasta sem deploy (não chegou em produção)"; dif=$((dif+1)); }; done < <(comm -13 "$TMP/ar.txt" "$TMP/repo.txt")
while IFS=$'\t' read -r n vj; do
  grep -qxF "$n" "$TMP/repo.txt" || continue
  if [ "$vj" = "?" ]; then jwt_sem_campo=$((jwt_sem_campo+1)); continue; fi
  esperado=true; publica "$n" && esperado=false
  if [ "$vj" != "$esperado" ]; then
    echo "VERIFY_JWT_DIFERE $n: no ar verify_jwt=$vj, declarado=$esperado (config.toml ou PUBLICAS)"
    dif=$((dif+1))
  else batem=$((batem+1)); fi
done < "$TMP/ar.tsv"
[ $jwt_sem_campo -gt 0 ] && echo "NAO_MEDIDO verify_jwt ausente na resposta para $jwt_sem_campo função(ões)"
echo "OK $batem funções batem (pasta, deploy e verify_jwt)"
[ $dif -gt 0 ] && exit 1
[ $jwt_sem_campo -gt 0 ] && exit 2
exit 0
