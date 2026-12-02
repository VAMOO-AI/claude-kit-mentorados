#!/usr/bin/env bash
# Medição read-only pelo CLI do CleanMyMac (cleanmymac, cask cleanmymac-cli): roda os scans de
# `clean dev|ai|junk|trash` sem TTY e sem --force, lê o último quadro do review e sai. Nada é
# apagado: sem TTY o review não recebe Enter, e o CLI 1.0 sai com "bodyDidNotComplete".
#
# Uso: bash cleanmymac.sh <dir-do-plano>
#      CMM_BIN troca o binário (padrão: `command -v cleanmymac`); CMM_TIMEOUT, o corte por scan
#      em segundos (padrão 300). Sem o CLI, ou fora do macOS, sai 0 sem escrever nada.
# Saída em <dir-do-plano>:
#   cleanmymac.tsv                 categoria  marcado(x|-)  kb  item
#                                  x = pré-selecionado: é o que `clean <categoria> --force` apaga
#   cleanmymac-total.tsv           categoria  kb-achado  completa|lista-cortada|vazio|timeout|sem-resultado
#                                  lista-cortada = a soma dos itens não bate com o total (a TUI sem
#                                  TTY corta pela altura): reveja no terminal antes de decidir
#   cleanmymac-ignore-faltando.txt caminho das Regras duras que o ignore list do CLI não cobre
set -uo pipefail
[ "$(uname -s)" = Darwin ] || { echo "limpeza-mac: só macOS (aqui: $(uname -s)); nada feito"; exit 0; }
OUT="${1:?uso: cleanmymac.sh <dir-do-plano>}"
BIN="${CMM_BIN:-$(command -v cleanmymac 2>/dev/null)}"
[ -n "$BIN" ] && [ -x "$BIN" ] || { echo "limpeza-mac: sem o CLI do CleanMyMac (brew install --cask cleanmymac-cli); medição pulada"; exit 0; }
CORTE="${CMM_TIMEOUT:-300}"
mkdir -p "$OUT"
: > "$OUT/cleanmymac.tsv"; : > "$OUT/cleanmymac-total.tsv"

# sem `timeout` no macOS: o alarm do perl sobrevive ao exec e mata o scan pendurado (rc 142)
roda() { perl -e 'alarm shift; exec @ARGV' "$CORTE" "$BIN" "$@" </dev/null 2>&1 | perl -pe 's/\e\[[0-9;?]*[a-zA-Z]//g; s/\r/\n/g'; return "${PIPESTATUS[0]}"; }

# "3,25 GB" → KB decimal (o CLI usa base 1000, com vírgula do locale); "Zero KB" → 0
kb() { awk -v s="$1" 'BEGIN{ gsub(",", ".", s); split(s, p, " ");
  m = (p[2]=="TB")?1e9:(p[2]=="GB")?1e6:(p[2]=="MB")?1e3:(p[2]=="KB")?1:0.001;
  printf "%d\n", (p[1]=="Zero"?0:p[1]) * m + 0.5 }'; }

for cat in dev ai junk trash; do
  txt="$(roda clean "$cat")"; rc=$?
  if printf '%s\n' "$txt" | grep -q 'Nothing to clean'; then
    printf '%s\t0\tvazio\n' "$cat" >> "$OUT/cleanmymac-total.tsv"; echo "cleanmymac $cat: nada"; continue
  fi
  if ! printf '%s\n' "$txt" | grep -q 'Scan complete'; then
    st=sem-resultado; [ "$rc" = 142 ] && st=timeout
    printf '%s\t0\t%s\n' "$cat" "$st" >> "$OUT/cleanmymac-total.tsv"
    echo "cleanmymac $cat: $st (rc $rc)" >&2; continue
  fi
  # só o último quadro: as linhas depois do último "Scan results"
  quadro="$(printf '%s\n' "$txt" | awk '/Scan results/{buf=""; on=1; next} on{buf=buf $0 "\n"} END{printf "%s", buf}')"
  total="$(kb "$(printf '%s\n' "$txt" | sed -nE 's/^ *([0-9][0-9.,]* [KMGT]?B|Zero KB) of items found.*/\1/p' | tail -1)")"
  soma=0; n=0; nx=0
  while IFS=$'\t' read -r marca tam item; do
    k="$(kb "$tam")"; soma=$((soma + k)); n=$((n + 1))
    [ "$marca" = x ] && nx=$((nx + 1)) || marca=-
    printf '%s\t%s\t%s\t%s\n' "$cat" "$marca" "$k" "$item" >> "$OUT/cleanmymac.tsv"
  done < <(printf '%s\n' "$quadro" | perl -ne 'print "$1\t$3\t$2\n" if /\[([ x])\]\s+(.+?)\s{2,}([0-9][0-9.,]*\s*[KMGT]?B|Zero KB)\s*>?\s*$/')
  # atalho: tolerância de 2% para o arredondamento de cada item; rever se o CLI passar a mostrar bytes
  dif=$((soma > total ? soma - total : total - soma))
  if [ $((dif * 50)) -le "$total" ] || [ "$dif" -le 1 ]; then st=completa; else st=lista-cortada; fi
  printf '%s\t%s\t%s\n' "$cat" "$total" "$st" >> "$OUT/cleanmymac-total.tsv"
  echo "cleanmymac $cat: $((total / 1000)) MB achados, $n itens, $nx pré-selecionados para o --force"
  [ "$st" = lista-cortada ] && echo "cleanmymac $cat: lista cortada (itens somam $((soma / 1000)) MB): reveja com \`cleanmymac clean $cat\` no terminal" >&2
done

# Regras duras da skill: o que o --force nunca pode alcançar. Ignore do pai cobre o filho.
ign="$(roda ignore list | sed -nE 's#.*\[[ x]\] (/.*[^ ]) *$#\1#p')"
: > "$OUT/cleanmymac-ignore-faltando.txt"
for p in "$HOME/.claude/projects" "$HOME/.cache/huggingface" "$HOME/.cache/whisper-cpp" "$HOME/Downloads"; do
  coberto=""
  while read -r i; do
    [ -n "$i" ] || continue
    case "$p/" in "$i"/*) coberto=1; break ;; esac
  done <<< "$ign"
  [ -n "$coberto" ] || echo "$p" >> "$OUT/cleanmymac-ignore-faltando.txt"
done
if [ -s "$OUT/cleanmymac-ignore-faltando.txt" ]; then
  echo "cleanmymac: o ignore list não cobre (rode \`cleanmymac ignore add <caminho>\` com o OK da pessoa antes de qualquer --force):"
  sed 's/^/  /' "$OUT/cleanmymac-ignore-faltando.txt"
fi
exit 0
