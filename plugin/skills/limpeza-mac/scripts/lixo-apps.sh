#!/usr/bin/env bash
# Lixo de app que só sai com o app fechado: relatórios de crash (Crashpad), cache interno de
# app Electron/Chromium e os pacotes de ~/.npm/_npx. Quem decide se o app está aberto é o `lsof +D` na
# própria pasta, não o `pgrep` pelo nome: ele devolve o processo que segura um arquivo ali.
#
# Uso: bash lixo-apps.sh <dir-do-plano>             mede, não apaga nada → lixo-apps.tsv
#      bash lixo-apps.sh <dir-do-plano> --apagar    apaga o conteúdo das linhas livres
#      DRY=1 com --apagar mostra o que sairia sem apagar
#      LIMPEZA_LSOF e LIMPEZA_PS trocam o lsof e o ps (teste); LSOF_TIMEOUT corta o lsof por pasta (padrão 20 s);
#      LIXO_MIN_KB esconde pasta menor que isso (padrão 1024)
# Saída: lixo-apps.tsv   kb  tipo  em-uso  caminho
#   tipo    crash    Crashpad/{pending,completed,new} de qualquer app
#           electron Cache, Code Cache, GPUCache e afins de um app Chromium em Application Support
#           pacote-npx  um pacote em ~/.npm/_npx (servidor MCP roda daqui: em uso, não sai)
#   em-uso  "-" livre | processo com a pasta na linha de comando ou arquivo aberto ali | "timeout" (em uso)
# O --apagar não confia no TSV: só apaga caminho que bate com os três padrões acima, que não é
# symlink e que o lsof acha livre de novo na hora. A pasta fica e sai o conteúdo dela; a de
# pacote-npx sai inteira.
# Só macOS: fora dele, sai 0 sem fazer nada.
set -uo pipefail
[ "$(uname -s)" = Darwin ] || { echo "limpeza-mac: só macOS (aqui: $(uname -s)); nada feito"; exit 0; }
OUT="${1:?uso: lixo-apps.sh <dir-do-plano> [--apagar]}"; MODO="${2:-medir}"
LSOF="${LIMPEZA_LSOF:-lsof}"; PS="${LIMPEZA_PS:-ps}";CORTE="${LSOF_TIMEOUT:-20}"; MIN="${LIXO_MIN_KB:-1024}"; DRY="${DRY:-0}"
AS="$HOME/Library/Application Support"; CA="$HOME/Library/Caches"; NPX="$HOME/.npm/_npx"
CACHES_ELECTRON="Cache|Code Cache|GPUCache|DawnGraphiteCache|DawnWebGPUCache|GrShaderCache|ShaderCache"

# quem_usa <pasta> → "-", o nome do processo ou "timeout". Duas provas: processo com a pasta
# na linha de comando (o node de um MCP baixado em _npx lê o script e fecha: o lsof não vê) e
# arquivo aberto ali (lsof)
quem_usa() {
  local saida rc procs
  # o ps termina antes do grep nascer: em `ps | grep` o próprio grep entra na lista, com a
  # pasta nos args, e tudo pareceria em uso
  procs=$("$PS" -axo args= 2>/dev/null)
  saida=$(printf '%s\n' "$procs" | grep -F -- "$1/" | head -1)
  if [ -n "$saida" ]; then saida="${saida%% *}"; echo "${saida##*/}"; return; fi
  saida=$(perl -e 'alarm shift; exec @ARGV' "$CORTE" "$LSOF" -Fc +D "$1" 2>/dev/null); rc=$?
  [ "$rc" = 142 ] && { echo timeout; return; }   # 128 + SIGALRM
  saida=$(printf '%s\n' "$saida" | sed -n 's/^c//p' | head -1)
  [ -n "$saida" ] && printf '%s\n' "$saida" || echo -
}

# tipo_de <caminho> → crash | electron | pacote-npx, ou vazio quando o caminho não é de nenhum dos três
tipo_de() {
  local p="$1" base="${1##*/}" pai
  pai="$(dirname "$p")"
  case "$base" in pending|completed|new)
    [ "${pai##*/}" = Crashpad ] && case "$pai" in "$AS"/*|"$CA"/*) echo crash; return;; esac ;;
  esac
  if [ "$(dirname "$pai")" = "$AS" ] && printf '%s\n' "$base" | grep -qxE "$CACHES_ELECTRON"; then
    echo electron; return
  fi
  [ "$pai" = "$NPX" ] && echo pacote-npx
}

# uso_de <caminho> <tipo>: no electron vale o app inteiro. O app aberto segura um cache e não
# outro (o Claude segura o Cache e larga o GPUCache), e apagar o irmão por baixo dele quebra
uso_de() {
  local s u
  [ "$2" = electron ] || { quem_usa "$1"; return; }
  while read -r s; do
    [ -d "$(dirname "$1")/$s" ] || continue
    u="$(quem_usa "$(dirname "$1")/$s")"
    [ "$u" = - ] || { echo "$u"; return; }
  done < <(printf '%s\n' "$CACHES_ELECTRON" | tr '|' '\n')
  echo -
}

candidatos() {
  local c s a
  for c in "$AS"/*/Crashpad "$AS"/*/*/Crashpad "$CA"/*/Crashpad; do
    for s in pending completed new; do [ -d "$c/$s" ] && echo "$c/$s"; done
  done
  # app Chromium: tem GPUCache ou Code Cache na raiz da pasta dele. Uma pasta "Cache" sozinha
  # pode ser dado de outro tipo de app, então não basta
  for a in "$AS"/*/; do
    a="${a%/}"
    [ -d "$a/GPUCache" ] || [ -d "$a/Code Cache" ] || continue
    printf '%s\n' "$CACHES_ELECTRON" | tr '|' '\n' | while read -r s; do [ -d "$a/$s" ] && echo "$a/$s"; done
  done
  for a in "$NPX"/*/; do [ -d "$a" ] && echo "${a%/}"; done
}

if [ "$MODO" != --apagar ]; then
  mkdir -p "$OUT"
  candidatos | while read -r p; do
    [ -L "$p" ] && continue
    kb=$(du -sk "$p" 2>/dev/null | cut -f1); kb=${kb:-0}
    [ "$kb" -ge "$MIN" ] || continue
    printf '%s\t%s\t%s\t%s\n' "$kb" "$(tipo_de "$p")" "$(uso_de "$p" "$(tipo_de "$p")")" "$p"
  done | sort -rn > "$OUT/lixo-apps.tsv"
  awk -F'\t' '{t[$2]+=$1; if ($3=="-") l[$2]+=$1} END{for (k in t) printf "lixo-apps %s: %.0f MB, %.0f MB livre para sair\n", k, t[k]/1000, l[k]/1000}' "$OUT/lixo-apps.tsv" >&2
  awk -F'\t' '$3!="-" {printf "  em uso por %s: %s\n", $3, $4}' "$OUT/lixo-apps.tsv" >&2
  exit 0
fi

[ -f "$OUT/lixo-apps.tsv" ] || { echo "sem $OUT/lixo-apps.tsv: rode a medição antes" >&2; exit 1; }
total=0
while IFS=$'\t' read -r kb tipo uso p; do
  [ "$uso" = - ] || continue
  t="$(tipo_de "$p")"
  if [ -z "$t" ] || [ "$t" != "$tipo" ] || [ -L "$p" ] || [ ! -d "$p" ]; then
    echo "fora do padrão, mantido: $p" >&2; continue
  fi
  agora="$(uso_de "$p" "$tipo")"
  [ "$agora" = - ] || { echo "em uso agora por $agora, mantido: $p" >&2; continue; }
  if [ "$DRY" = 1 ]; then echo "[dry] $kb KB $tipo $p"
  else
    find "$p" -mindepth 1 -delete 2>/dev/null
    # pacote sai inteiro: pasta de hash vazia em _npx parece instalada e não é baixada de novo
    [ "$tipo" = pacote-npx ] && rmdir "$p" 2>/dev/null
    echo "apagado: $kb KB $tipo $p"
  fi
  total=$((total + kb))
done < "$OUT/lixo-apps.tsv"
echo "lixo-apps: $((total / 1000)) MB$([ "$DRY" = 1 ] && echo ' sairiam (dry)' || echo ' liberados')"
