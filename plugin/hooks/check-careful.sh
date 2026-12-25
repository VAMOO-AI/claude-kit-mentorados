#!/usr/bin/env bash
# PreToolUse(Bash): pede CONFIRMAÇÃO ("ask") antes de comandos irreversíveis.
# Mecaniza a regra "ops destrutivas exigem confirmação" — que como prosa pode ser
# ignorada no meio de um fluxo. Lê o JSON via node (sem jq). Fail-open: sem node /
# sem match => não interfere.
#
# O QUE FICA AQUI (decisão D5 de 09/11/2026): só o que nenhuma regra declarativa expressa,
# porque depende de contexto que um glob não vê.
#   • `rm -rf` — o alvo decide (pasta descartável passa, o resto pergunta);
#   • SQL destrutivo/DDL — só quando há executor no comando, não em quem cita;
#   • `supabase db reset` — só o remoto;
#   • `git push` sem destino explícito — a branch ATUAL do repo-alvo decide; e o push que
#     apaga por refspec (`:branch`), que nenhum glob escreve: regra terminada em `:*` é lida
#     pelo Claude Code como o sufixo legado ` *`;
#   • `git add` amplo — só em clone, não em worktree;
#   • `.env` citado — quem imprime pergunta, quem só carrega ou escreve passa;
#   • rede + credencial no mesmo segmento (exfiltração).
# O QUE SAIU, e quem cobre: push --force/--delete/-d/--mirror/--all e destino main explícito,
# checkout/switch -f, restore ., stash drop/clear, listar o ambiente (env, printenv…) e
# chave/credencial fora do .env (.ssh, .pem, .aws, .netrc, .npmrc, gh, .claude.json) são das
# regras `ask`/`deny` de templates/settings.json. O hook as repetia, e pior: perguntava de
# novo o que a regra já tinha perguntado. Cada caso retirado tem asserção de regra em
# tests/test-merge-settings.sh ("o que saiu do check-careful").
#
# ATENÇÃO ao mexer: um "ask" daqui ATRAVESSA o modo bypass. Cada falso positivo vira
# uma interrupção real no meio do trabalho — e interrupção demais faz a pessoa desligar
# o hook inteiro, que é o pior desfecho possível. Duas recalibrações por medição:
#
#   29/08/2026 — 261 comandos reais, 139 interrupções indevidas eliminadas (o -F do
#   heredoc casava com o -f do force porque as duas metades da regra eram testadas no
#   comando inteiro, não no trecho do push).
#
#   30/08/2026 — corpus de 75.184 comandos Bash de 30 dias replayados contra o hook.
#   O que sobrava era quase todo operação COM undo. Por regra:
#     • --force-with-lease (48 de 56 disparos de push) recusa o push se o remoto andou:
#       é a variante segura, e é a que a skill ship manda usar. Isento.
#     • `git rm -r` é versionado — volta com git restore. Isento.
#     • `rm -rf` de path RELATIVO dentro de repo git tem o git como undo. Só pergunta
#       em path absoluto/~ ou fora de repo, que é onde a perda é definitiva.
#     • SQL destrutivo casava em quem CITA (`cat > x.sql <<SQL`, `grep "drop table"`,
#       `--dry-run`) e não em quem EXECUTA. Agora exige executor no comando.
#     • `supabase db reset` local é rotina de migration; só o remoto apaga dado real.
#     • `git add -A` só é risco em clone compartilhado — worktree tem index próprio.
#   (as duas primeiras regras, de push, hoje são das regras `ask` do template.)
#
# ESCOTILHA: prefixe o comando com CAREFUL_OFF=1 para o hook não opinar nele (mesmo
# idioma do HOTFIX_MAIN=1 do block-main-commit.sh).
# BYPASS: em permission_mode=bypassPermissions o hook se cala. Em bypass o `ask` não
# freia subagent nem workflow, então ele não é controle — é interrupção. Quem protege
# em bypass é `permissions.deny`, que a doc garante valer em TODO modo
# (https://code.claude.com/docs/en/permission-modes). CAREFUL_ON=1 traz o hook de volta.
# MODO SEM PERGUNTAS (11/11/2026): quem rodou o setup com --sem-perguntas tem o marcador
# ~/.claude/kit-vamoo/sem-perguntas, trabalha em bypass por padrão e pediu para não ser
# parado no que é rotina ou tem volta. Com o marcador o hook pergunta só o gravíssimo, e
# pergunta em QUALQUER modo, bypass incluso (aí o `ask` atravessar o bypass é o que se quer):
#   • `rm -r` cujo alvo sai do projeto, é o projeto inteiro ou o `.git` dele (cache e
#     temporário não contam como "fora": ver a recalibração de 22/11 abaixo);
#   • DROP/TRUNCATE sendo executado;
#   • `supabase db reset` no banco remoto;
#   • `gh repo delete` (a regra `ask` que cobria saiu junto com as outras de comando);
#   • rede + credencial para destino de terceiro.
# Comando que lê um `.env` e traria o valor para a conversa é negado, sem pergunta.
# Deixam de perguntar: push na main sem destino, push que apaga branch por refspec, DDL
# (CREATE/ALTER TABLE), `git add` amplo e `rm -r` de pasta de dentro do projeto.
# CAREFUL_ON=1 traz o hook inteiro de volta também aqui. A suíte liga e desliga o
# modo por CHECK_CAREFUL_SEM_PERGUNTAS (1/0), sem depender do ~/.claude de quem roda.
#
#   22/11/2026 — recalibração do modo pelo decisoes.tsv de uma máquina: de 12/11 a 21/11
#   foram 11 perguntas em bypass e 10 eram falso positivo. Só no modo, o resto não mudou:
#     • `rm -r` em `$HOME/.cache/…`, em `~/.bun/install/cache` e em pasta temporária
#       (`/tmp`, `/var/folders`, o valor de `$TMPDIR`) passa, também quando o alvo é relativo
#       e o `cd` do próprio comando levou para lá (5 dos 10, com o caso abaixo). 23/11: a
#       medição (9 dos 10 comandos do replay passaram na 0.99.0, o que sobrou era isto) somou
#       `~/.yarn/berry/cache` (a pasta e o que tem dentro) e `~/Library/Caches/<algo>` (só
#       o que está dentro; a pasta `~/Library/Caches` inteira segue perguntando);
#     • cwd sem git: o projeto é a pasta em que a sessão abriu (`CLAUDE_PROJECT_DIR`), e
#       não a subpasta em que o shell está. `cd <pai> && rm -rf <subpasta>` era lido como
#       "apagar o projeto inteiro";
#     • rede + credencial só conta com o comando de rede em POSIÇÃO DE COMANDO (5 dos 10):
#       `curl -d @.env` citado numa lista de casos de teste (`for cmd in '…'`), em corpo de
#       PR ou de commit por heredoc e em mensagem entre aspas não manda nada. Continua
#       valendo dentro de `$( )`, depois de `if`/`do`/`then`, com variável ou caminho na
#       frente, e em qualquer ponto do trecho quando quem roda é `bash -c`, `sh`, `eval`,
#       `xargs`, `ssh`, `sudo`, `env`. Aspa sem par volta para a regra antiga (o comando inteiro).
#
#   24/12/2026 — 2.251 comandos de 30 dias de uma máquina que citam `.env`, `rm -r`, rede ou SQL: 373 negados e
#   44 perguntados, e 286 desses eram falso positivo. A regra continua decidindo primeiro, igual; só quando ela
#   barraria entra uma lista fechada, que só absolve. O que a lista não reconhece segue barrado. Ela resolve 213 dos 286:
#     • `do`, `then`, `if`, `!`, `(` na frente de um comando já isento;
#     • `env-tem-chave.sh` em variável ou dentro de `$( )`;
#     • `F=.env.local` e `for f in .env*`, quando `$F` só vai para env-tem-chave.sh, test, ls, echo ou source;
#     • `;` e `|` dentro das aspas de grep, rg, jq, git grep, git commit e gh pr|issue;
#     • `open` e `cmp -s`;
#     • TRUNCATE como nome de privilégio, a chave com que o scp/rsync se conecta, e
#       `find … -name __pycache__ -exec rm -r {}`.
#   Antes disto foi testado um leitor completo do shell: resolvia mais, e o que ele não reconhecia passava (13 classes
#   de furo na revisão). Ficaram de fora a captura entre aspas (`X="$(grep ^X= .env …)"`) e o DROP citado num grep: 5
#   comandos no mês, e as duas abriam furo. Forma nova entra na lista com medição e com o caso vizinho que tem que
#   continuar barrado.
#
#   24/12/2026, segunda rodada — três formas que a regra soltava: `.env.*` lido por curinga, valor do .env guardado e
#   impresso, e `find` que apaga fora do projeto. Ficam nos blocos do fim do arquivo. Nos mesmos 2.251 comandos nenhuma
#   decisão mudou.
#
# Todo caso tem teste em tests/test-check-careful.sh — rode antes de commitar.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" 2>/dev/null && pwd)/hookjson.js"
# Caminho do env-tem-chave.sh do próprio plugin, para a mensagem do segredo apontar o
# comando pronto (o `grep -c` de antes é negado pelo deny desde a 0.53.2).
ETC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" 2>/dev/null && pwd)/env-tem-chave.sh"
[ -f "$H" ] || H="$HOME/.claude/scripts/hookjson.js"
command -v node >/dev/null 2>&1 || exit 0
[ -f "$H" ] || exit 0
# Dentro do pre-bash os campos já foram lidos (kit_campos, leitura única); fora dele,
# o próprio guard abre o node.
if [ "${KIT_CAMPOS_LIDOS:-}" = 1 ]; then info="$(kit_campos permission_mode cwd session_id tool_input.command)"; else info="$(cat | node "$H" permission_mode cwd session_id tool_input.command)"; fi
# Por expansão de parâmetro, sem `sed`: este hook roda em todo Bash, e cada processo a
# menos conta (F4 do núcleo único, #241: a cadeia tem teto de 120 ms).
modo="${info%%$'\n'*}"; info="${info#*$'\n'}"
cwd="${info%%$'\n'*}";  info="${info#*$'\n'}"
sid="${info%%$'\n'*}";  c="${info#*$'\n'}"
[ -z "$c" ] && exit 0
# A escotilha é lida do comando SEM o corpo de heredoc. Medido em 03/09/2026: um doc que
# apenas MENCIONA `CAREFUL_OFF=1` desligava o hook inteiro para o `rm -rf` real escrito
# depois do terminador. Mesmo parser do bloco SQL lá embaixo (duplicado porque lá ele tem
# a leniência do executor `ex`, que aqui não faz sentido).
c_hd=$(printf '%s\n' "$c" | awk '
    BEGIN { inhd=0; dash=0 }
    inhd {
      l=$0; if (dash) sub(/^\t+/, "", l)
      if (l == tag || l == tag";" || l == tag")" || l == tag")\"" || l == tag"\"") { inhd=0 }
      next
    }
    {
      print
      l=$0; gsub(/<<</, "", l)
      if (match(l, /<<-?[ \t]*[\047"]?[A-Za-z_][A-Za-z0-9_.-]*[\047"]?/)) {
        t = substr(l, RSTART, RLENGTH); dash = (t ~ /^<<-/)
        gsub(/^<<-?[ \t]*|[\047"]/, "", t); tag=t; inhd=1
      }
    }')
case "$c_hd" in *CAREFUL_OFF=1*) exit 0 ;; esac
# Modo sem perguntas (cabeçalho): `sem_perg` é o marcador; `so_grave` é o hook reduzido ao
# gravíssimo, que CAREFUL_ON=1 desfaz.
sem_perg=0
case "${CHECK_CAREFUL_SEM_PERGUNTAS-}" in
  1) sem_perg=1 ;;
  0) ;;
  *) [ -f "$HOME/.claude/kit-vamoo/sem-perguntas" ] && sem_perg=1 ;;
esac
so_grave=0
[ "$sem_perg" = 1 ] && [ "${CAREFUL_ON:-}" != "1" ] && so_grave=1
if [ "${CAREFUL_ON:-}" != "1" ] && [ "$sem_perg" = 0 ] && [ "$modo" = "bypassPermissions" ]; then
  # Este hook é a rede de proteção do kit, e em bypass ele fica MUDO. Quem liga o
  # bypass sem saber disso acha que continua protegido — então avisa uma vez por
  # sessão (marker), com o caminho pra ligar de volta. Silêncio virando falsa
  # sensação de segurança é o pior desfecho de um kit de ensino.
  aviso="${TMPDIR:-/tmp}/.careful-bypass-${sid:-sem-id}"
  if [ -n "$sid" ] && [ ! -f "$aviso" ]; then
    : > "$aviso" 2>/dev/null
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"modo bypassPermissions: o check-careful está DESLIGADO nesta sessão (ele não freia subagent em bypass, então vira só interrupção). O que ainda protege é o permissions.deny do settings.json. Para trazer as confirmações de volta nesta sessão, rode o Claude Code com CAREFUL_ON=1."}}'
  fi
  exit 0
fi

# Cada `ask` e cada `deny` fica registrado: data, sessão, modo, decisão e regra — nunca o comando, que pode
# carregar segredo. Aprovação concedida não deixa rastro no transcript (medido em
# 03/09/2026), então "por que está pedindo aprovação?" só se responde com este arquivo.
# CHECK_CAREFUL_LOG aponta outro arquivo; vazio desliga (é o que a suíte usa).
LOG="${CHECK_CAREFUL_LOG-$HOME/.claude/.cache/check-careful/decisoes.tsv}"
registra() { # <ask|deny> <regra>
  [ -n "$LOG" ] || return 0
  mkdir -p "${LOG%/*}" 2>/dev/null || return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "${sid:-?}" "${modo:-?}" "$1" "$2" >> "$LOG" 2>/dev/null || true
}

# Toda pergunta e toda negação terminam pedindo para não refazer o efeito por outra via
# (auditoria de 13/12/2026: bloqueado, o modelo repetia o mesmo efeito por outro comando).
NAO_CONTORNE="Não refaça o mesmo efeito por outra via (update-ref, commit-tree, branch -f, sed/printf no caminho recusado): use o override só se o usuário pediu, ou pergunte em 1 linha."
decisao() { # <ask|deny> <razão>
  registra "$1" "$2"
  # JSON em bash, sem um segundo node: a razão só tem texto nosso e o caminho do ETC.
  local r="$2 $NAO_CONTORNE"
  r="${r//\\/\\\\}"; r="${r//\"/\\\"}"; r="${r//$'\n'/\\n}"; r="${r//$'\t'/\\t}"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}' "$1" "$r"
  exit 0
}
ask()  { decisao ask "$1"; }
nega() { decisao deny "$1"; }
m()  { printf '%s' "$c" | grep -qiE "$1"; }   # case-insensitive: SQL, nomes de comando
ms() { printf '%s' "$c" | grep -qE  "$1"; }   # case-sensitive: flags (-f do force ≠ -F do heredoc)

# Segmentos do comando, sem o corpo de heredoc: `&&`, `||`, `;`, `|` e quebra de linha
# separam. Os blocos de rm, push e segredo decidem por segmento — testar no comando inteiro foi o defeito de 29/08 (o -F do heredoc
# casando com o -f do force). Vale para Bash e PowerShell: o pre-bash.sh entrega os dois.
segs=$(printf '%s\n' "$c_hd" | awk '{ gsub(/&&|\|\||;|\|/, "\n"); print }')
desaspa() { local a="$1"; a="${a#[\"\']}"; a="${a%[\"\']}"; printf '%s' "$a"; }

# rm recursivo (0.48.0): o `acceptEdits` aprova `rm` dentro do projeto sem perguntar, e o
# git não é undo de pasta ignorada — `rm -rf outputs` apagava mídia fora do git calado. Só
# passa sem pergunta quando TODO alvo é pasta descartável (regenerável) ou temporária.
# Vale para `rm -r` e para `Remove-Item -Recurse` (e os aliases ri/del/rd/rmdir/erase).
alvo_descartavel() {
  local a; a="$(desaspa "$1")"
  case "$a" in /tmp/*|/private/tmp/*|/var/folders/*|'$TMPDIR'*|'${TMPDIR'*) return 0 ;; esac
  if [ "$tem_mktemp" = 1 ]; then case "$a" in '$'*) return 0 ;; esac; fi
  a="${a%/\*}"; a="${a%\\\*}"; a="${a%/}"; a="${a%\\}"
  local b="${a##*/}"; b="${b##*\\}"
  case "$b" in
    node_modules|.next|dist|build|out|coverage|.turbo|.cache|.parcel-cache|__pycache__|.pytest_cache|tmp|.venv) return 0 ;;
    tmp[-_]*|temp|temp[-_]*) return 0 ;;
  esac
  return 1
}
tem_mktemp=0; [[ $c_hd == *mktemp* ]] && tem_mktemp=1
# find que só apaga cache do Python, de ponta a ponta: caminhos, -maxdepth/-mindepth, -type d, um -name da lista,
# -prune, -not -path e o `-exec rm -r {}`. Qualquer outra coisa (outro -name, negação, -o, parêntese) não casa e
# pergunta. O node_modules fica de fora: `find ~ -name node_modules` leva junto o de extensão e de programa instalado.
A="[\"']?"; E='[[:space:]]+'
ACHA_GERADA="^[[:space:]]*find($E$A[A-Za-z0-9_.~/\$][^[:space:]&]*)*($E-(max|min)depth$E[0-9]+)*($E-type${E}d)?$E-name$E$A(__pycache__|\.pytest_cache)$A($E-type${E}d)?($E-prune)?($E-not$E-path$E[^[:space:]]+)*($E-prune)?$E-exec${E}rm($E-[rRf]+)+$E$A\{\}$A[[:space:]]*(\+|\\\\)?[[:space:]]*(2>[[:space:]]*/dev/null|2>&1)?[[:space:]]*\$"

# ── Só no modo sem perguntas: o `rm -r` pergunta quando o alvo PROVADAMENTE sai do projeto,
# é o projeto inteiro ou o `.git` dele. Pasta de dentro do projeto passa: é o caso de rotina,
# e quem ligou o modo dispensou essa pergunta. Variável que o comando não resolve e pasta
# desconhecida (cd com variável) não provam nada e passam: `rm -rf /` e `rm -rf ~` são do
# `deny` do template e do freio do próprio Claude Code.
# Barra do Windows vira `/`; com letra de unidade a comparação é em caixa baixa, e no Git
# Bash `/c/x` vira `c:/x` (o cwd chega como `C:\x`).
norm_caminho() {
  local p="${1//\\//}"
  if [ -n "${WINDIR:-}${MSYSTEM:-}" ] && [[ $p =~ ^/([A-Za-z])/(.*)$ ]]; then p="${BASH_REMATCH[1]}:/${BASH_REMATCH[2]}"; fi
  if [[ $p == [A-Za-z]:/* ]]; then p="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"; fi
  while [ "${p%/}" != "$p" ] && [ "$p" != "/" ]; do p="${p%/}"; done
  printf '%s' "$p"
}
# Raízes do projeto, calculadas uma vez: o toplevel do git do cwd e, em worktree, a raiz do
# clone principal (o worktree irmão mora lá dentro). O git devolve o toplevel RESOLVIDO e o
# cwd chega como a pessoa abriu a pasta: atrás de symlink (no macOS, /var e /tmp são links
# para /private) os dois diferem, e o alvo relativo, montado em cima do cwd, cairia "fora".
# Por isso entra também a raiz lógica, o cwd sem o `--show-prefix`. Fora de repo git a raiz
# é o cwd, menos quando ele é o HOME ou `/`: aí nada conta como "dentro".
RAIZES_OK=""; RAIZES=""
raizes_projeto() {
  [ -n "$RAIZES_OK" ] && return 0
  RAIZES_OK=1
  [ -n "$cwd" ] || return 0
  local top pre logico comum proj
  top="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "$top" ]; then
    RAIZES="$(norm_caminho "$top")"
    pre="$(git -C "$cwd" rev-parse --show-prefix 2>/dev/null)"; pre="${pre%/}"
    logico="$(norm_caminho "$cwd")"
    [ -n "$pre" ] && logico="${logico%/"$pre"}"
    RAIZES="$RAIZES"$'\n'"$logico"
    comum="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    case "$comum" in */.git) RAIZES="$RAIZES"$'\n'"$(norm_caminho "${comum%/.git}")" ;; esac
  else
    top="$(norm_caminho "$cwd")"
    # Sem git, o shell pode estar numa subpasta da pasta em que a sessão abriu
    # (CLAUDE_PROJECT_DIR). O projeto é ela: a subpasta é pasta de dentro, e apagá-la não é
    # "apagar o projeto inteiro". Sessão aberta no HOME ou em `/` não entra.
    proj="$(norm_caminho "${CLAUDE_PROJECT_DIR:-}")"
    if [ -n "$proj" ] && [ "$proj" != "/" ] && [ "$proj" != "$(norm_caminho "$HOME")" ]; then
      case "$top" in "$proj"/*) top="$proj" ;; esac
    fi
    [ "$top" != "$(norm_caminho "$HOME")" ] && [ "$top" != "/" ] && RAIZES="$top"
  fi
}
# Cache e temporário (22/11/2026): regenerável ou descartável por definição, então sair do
# projeto para lá não pergunta. Recebe o caminho absoluto já normalizado e sem `..`. A lista
# é curta de propósito: `~/.cache` e `~/Library/Caches` (só o que está dentro, a pasta inteira
# pergunta), o cache do bun e o do yarn berry (a pasta e o que está dentro) e as pastas
# temporárias. Outro cache segue perguntando até ter medição.
alvo_cache_ou_tmp() {
  local a="$1" h t
  case "$a" in /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) return 0 ;; esac
  h="$(norm_caminho "${HOME:-}")"
  if [ -n "$h" ] && [ "$h" != "/" ]; then
    case "$a" in
      # [Ll]/[Cc]: no Windows o norm_caminho põe o caminho em minúsculas, e o Library/Caches é o
      # único nome da lista com maiúscula (o macOS também casa as duas grafias).
      "$h"/.cache/*|"$h"/[Ll]ibrary/[Cc]aches/*) return 0 ;;
      "$h"/.bun/install/cache|"$h"/.bun/install/cache/*) return 0 ;;
      "$h"/.yarn/berry/cache|"$h"/.yarn/berry/cache/*) return 0 ;;
    esac
  fi
  t="$(norm_caminho "${TMPDIR:-}")"
  if [ -n "$t" ] && [ "$t" != "/" ] && [ "$t" != "$h" ]; then
    case "$a" in "$t"/*) return 0 ;; esac
  fi
  return 1
}
alvo_fora_do_projeto() { # 0 = pergunta; 1 = dentro do projeto, cache/temporário (ou não dá para provar)
  local a r dentro=0
  a="$(desaspa "$1")"; a="${a//\\//}"
  case "$a" in
    '$HOME'|'${HOME}') a="$HOME" ;;
    '$HOME/'*)   a="$HOME/${a#*/}" ;;
    '${HOME}/'*) a="$HOME/${a#*/}" ;;
    '~')    a="$HOME" ;;
    '~/'*)  a="$HOME/${a#*/}" ;;
  esac
  case "$a" in *'$'*|*'`'*) return 1 ;; esac
  case "$a" in
    /*|[A-Za-z]:/*) ;;
    *) [ -n "$rm_here" ] || return 1; a="${rm_here%/}/$a" ;;
  esac
  # `..` em qualquer ponto sobe de pasta, e o hook não resolve link nem normaliza: pergunta.
  case "/$a/" in */../*) return 0 ;; esac
  a="${a%/\*}"; a="${a//\/.\//\/}"
  while [ "${a%/.}" != "$a" ]; do a="${a%/.}"; done
  a="$(norm_caminho "$a")"
  alvo_cache_ou_tmp "$a" && return 1
  case "$a" in */.git) return 0 ;; esac
  raizes_projeto
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    [ "$a" = "$r" ] && return 0
    case "$a" in "$r"/*) dentro=1 ;; esac
  done <<< "$RAIZES"
  [ "$dentro" = 1 ] && return 1
  return 0
}
# Quebra os argumentos do rm por espaço respeitando aspas (um por linha, sem as aspas). O
# `for w in $resto` do modo normal corta "meu projeto/saida" em dois, e lá tanto faz, porque
# qualquer pedaço fora das descartáveis já pergunta. Aqui o caminho inteiro decide.
tokens() {
  local s="$1" t pedaco
  while [ -n "$s" ]; do
    s="${s#"${s%%[![:space:]]*}"}"; [ -n "$s" ] || break
    t=""
    while [ -n "$s" ]; do
      case "$s" in
        [[:space:]]*) break ;;
        \"*) s="${s#\"}"; t="$t${s%%\"*}"; case "$s" in *\"*) s="${s#*\"}" ;; *) s="" ;; esac ;;
        \'*) s="${s#\'}"; t="$t${s%%\'*}"; case "$s" in *\'*) s="${s#*\'}" ;; *) s="" ;; esac ;;
        *) pedaco="${s%%[[:space:]\"\']*}"; t="$t$pedaco"; s="${s#"$pedaco"}" ;;
      esac
    done
    printf '%s\n' "$t"
  done
}
# Pasta em que o segmento roda, seguindo o `cd` do próprio comando ("" = desconhecida).
segue_cd() { # segue_cd <segmento sem espaço à esquerda> <pasta atual>
  local seg="$1" here="$2" alvo
  case "$seg" in
    cd|'cd '|cd$'\t') printf '%s' "$HOME"; return ;;
    'cd '*')'*) printf '%s' "$here"; return ;;
  esac
  alvo="${seg#cd }"; alvo="${alvo#"${alvo%%[![:space:]]*}"}"
  case "$alvo" in
    \"*) alvo="${alvo#\"}"; alvo="${alvo%%\"*}" ;;
    \'*) alvo="${alvo#\'}"; alvo="${alvo%%\'*}" ;;
    *)   alvo="${alvo%%[[:space:]]*}" ;;
  esac
  case "$alvo" in
    *'$'*|*'`'*|-*) here="" ;;
    '~'|'~/'*) here="$HOME${alvo#\~}" ;;
    /*|[A-Za-z]:[/\\]*) here="$alvo" ;;
    *) [ -n "$here" ] && here="${here%/}/$alvo" ;;
  esac
  printf '%s' "$here"
}
# Um argumento do rm por vez. Devolve 1 quando achou alvo que pede confirmação (em $ruim).
rm_passo() {
  local w="$1"
  if [ "$pula" = 1 ]; then pula=0; return 0; fi
  if [ "$fim_opcoes" = 0 ]; then
    case "$w" in
      --) fim_opcoes=1; return 0 ;;
      -[Ee]rror[Aa]ction|-ea|-[Ff]ilter|-[Ii]nclude|-[Ee]xclude|-[Cc]redential) [ "$ps" = 1 ] && pula=1; return 0 ;;
      -*) return 0 ;;
    esac
  fi
  alvos=$((alvos+1))
  alvo_descartavel "$w" && return 0
  if [ "$so_grave" = 1 ] && ! alvo_fora_do_projeto "$w"; then return 0; fi
  ruim="$w"; return 1
}
rm_here="${cwd:-}"
# Pré-filtro sem processo: sem um dos comandos de apagar, o laço nem abre.
APAGA='(^|[^A-Za-z0-9_-])(rm|remove-item|ri|del|erase|rd|rmdir)([[:space:]]|$)'
shopt -s nocasematch
if [[ $c_hd =~ $APAGA ]]; then
shopt -u nocasematch
while IFS= read -r seg; do
  [ -z "$seg" ] && continue
  case "$seg" in *[![:space:]]*) ;; *) continue ;; esac
  if [ "$so_grave" = 1 ]; then
    seg_cd="${seg#"${seg%%[![:space:]]*}"}"
    case "$seg_cd" in cd|'cd '*|cd$'\t'*) rm_here="$(segue_cd "$seg_cd" "$rm_here")"; continue ;; esac
  fi
  shopt -s nocasematch; [[ $seg =~ $APAGA ]]; k=$?; shopt -u nocasematch; [ "$k" = 0 ] || continue
  printf '%s' "$seg" | grep -qE '^[[:space:]]*trap[[:space:]]' && continue
  [[ $seg =~ $ACHA_GERADA ]] && continue
  printf '%s' "$seg" | grep -qE '\bgit[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?rm\b' && continue
  resto=""
  if printf '%s' "$seg" | grep -qE '(^|[[:space:]])rm[[:space:]]+(-[^[:space:]]*[[:space:]]+)*-[a-zA-Z]*[rR]|(^|[[:space:]])rm[[:space:]].*--recursive' \
     && ! printf '%s' "$seg" | grep -qiE '(^|[[:space:]])(remove-item)'; then
    resto=$(printf '%s' "$seg" | sed -E 's/^(.*[[:space:]])?rm[[:space:]]+//')
    ps=0
  elif printf '%s' "$seg" | grep -qiE '(^|[[:space:]])(remove-item|ri|rm|del|erase|rd|rmdir)[[:space:]](.*[[:space:]])?-(recurse|r)([[:space:]]|$)'; then
    resto=$(printf '%s' "$seg" | sed -E 's/^(.*[[:space:]])?([Rr][Ee][Mm][Oo][Vv][Ee]-[Ii][Tt][Ee][Mm]|ri|rm|del|erase|rd|rmdir)[[:space:]]+//')
    ps=1
  else
    continue
  fi
  pula=0; fim_opcoes=0; alvos=0; ruim=""
  if [ "$so_grave" = 1 ]; then
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      rm_passo "$w" || break
    done <<< "$(tokens "$resto")"
  else
    for w in $resto; do rm_passo "$w" || break; done
  fi
  if [ -n "$ruim" ] && [ "$so_grave" = 1 ]; then
    ask "[cuidado] apagar pasta inteira (rm -r / Remove-Item -Recurse) fora do projeto, o projeto inteiro ou o .git dele: $ruim. Aí não tem git que devolva. Confirme o alvo."
  elif [ -n "$ruim" ]; then
    ask "[cuidado] apagar pasta inteira (rm -r / Remove-Item -Recurse) fora das descartáveis (node_modules, .next, dist, build…): $ruim. O git não devolve arquivo ignorado. Confirme o alvo."
  fi
done <<< "$segs"
fi
shopt -u nocasematch

# git push sem destino explícito, estando na main/master. É o único caso de push que glob
# nenhum expressa: `git push`, `git push origin` e `git push -u origin HEAD` são o push de
# rotina numa feature branch e vão direto na main quando a branch atual é ela. Force,
# --delete, --mirror/--all e o destino main ESCRITO no comando são das regras `ask` do
# template (e o force na main, do `deny`). O refspec `:branch`, que apaga a branch remota,
# fica aqui pelo motivo do cabeçalho; pergunta sempre, como a regra do `--delete`.
# Só conta o push em posição de comando: o corpo de heredoc já saiu, e "git push" citado
# numa string do python, num doc ou num caso de teste não começa segmento. O branch é o do
# repo-alvo, seguindo o `cd` do próprio comando e o `git -C <dir>`; `cd` com variável deixa o
# branch desconhecido, e aí o hook não pergunta. HOTFIX_MAIN=1 (a escotilha do
# block-main-commit) cala a regra. Medido no time em 15/10/2026 (30 dias): 98 disparos sem a
# posição, a maioria texto; 48 com ela e sem seguir o `cd`.
[ "$so_grave" = 0 ] && case "$c_hd" in *push*)
alvo_main() { local d="${1#refs/heads/}"; [ "$d" = main ] || [ "$d" = master ]; }
branch_de() { [ -n "$1" ] && git -C "$1" symbolic-ref --short -q HEAD 2>/dev/null; }
hotfix=0
[[ $c_hd =~ (^|[[:space:]\;\&\|\(])HOTFIX_MAIN=1([[:space:]]|\;|$) ]] && hotfix=1
# O começo de cada segmento sem `(`/`$(`, atribuição de variável e lançador (rtk, sudo,
# command, nice, time, timeout N): é o que fica antes do `git` sem mudar o que ele faz.
segs_cmd=$(printf '%s\n' "$segs" | sed -E 's/^[[:space:]]*(\(|\$\()?[[:space:]]*//; s/^([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+|(rtk|sudo|command|nice|time)[[:space:]]+|timeout[[:space:]]+[0-9]+[smhd]?[[:space:]]+)*//')
here="${cwd:-.}"
while IFS= read -r seg; do
  case "$seg" in
    cd|'cd '|cd$'\t') here="$HOME"; continue ;;
    'cd '*')'*) continue ;;   # `(cd x)`: o cd morre com o subshell
    'cd '*)
      alvo="${seg#cd }"; alvo="${alvo#"${alvo%%[![:space:]]*}"}"; alvo="${alvo%%[[:space:]]*}"
      alvo="$(desaspa "$alvo")"
      case "$alvo" in
        *'$'*|*'`'*|-*) here="" ;;
        '~'|'~/'*) here="$HOME${alvo#\~}" ;;
        /*) here="$alvo" ;;
        *) [ -n "$here" ] && here="$here/$alvo" ;;
      esac
      continue ;;
  esac
  [[ $seg =~ ^git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|$) ]] || continue
  dir="$here"
  if [[ $seg =~ ^git[[:space:]]+-[Cc][[:space:]]+(\"[^\"]*\"|\'[^\']*\'|[^[:space:]]+) ]]; then
    dir_c="$(desaspa "${BASH_REMATCH[1]}")"
    case "$dir_c" in *'$'*|*'`'*) dir="" ;; /*) dir="$dir_c" ;; '~'*) dir="$HOME${dir_c#\~}" ;; *) [ -n "$dir" ] && dir="$dir/$dir_c" ;; esac
  fi
  args="${seg#*push}"
  pos=(); pula=0; fim=0
  for w in $args; do
    if [ "$pula" = 1 ]; then pula=0; continue; fi
    if [ "$fim" = 0 ]; then
      case "$w" in
        --) fim=1; continue ;;
        --push-option|--repo|--receive-pack|--exec) pula=1; continue ;;
        --*) continue ;;
        -[a-zA-Z]*) case "$w" in *o) pula=1 ;; esac; continue ;;
      esac
    fi
    pos+=("$(desaspa "$w")")
  done
  refs=(${pos[@]+"${pos[@]:1}"})
  main=0; apaga=""
  for r in ${refs[@]+"${refs[@]}"}; do
    r="${r#+}"
    case "$r" in :?*) apaga="$r" ;; esac
    if [ "${r##*:}" = HEAD ] || [ "$r" = HEAD ]; then alvo_main "$(branch_de "$dir")" && main=1; fi
  done
  [ -n "$apaga" ] && ask "[cuidado] git push apagando branch remota por refspec ($apaga). Confirme."
  if [ "${#refs[@]}" = 0 ]; then alvo_main "$(branch_de "$dir")" && main=1; fi
  [ "$hotfix" = 1 ] && main=0
  [ "$main" = 1 ] && ask "[cuidado] git push sem destino explícito com a branch atual na main/master: vai direto na main. O fluxo do kit é branch + PR. Confirme."
done <<< "$segs_cmd"
;; esac

# SQL destrutivo: só quando há EXECUTOR. Corpo de heredoc cuja linha de abertura não tem
# executor (`cat > x.sql <<SQL`, `python3 - <<PY`) é conteúdo sendo escrito, não comando.
# Tag que o parser não fecha engole o resto do comando — e aí o SQL destrutivo escrito
# DEPOIS do terminador some junto e o ask nunca dispara. Medido em 03/09/2026: um
# `cat > x.sql <<'END-OF-SQL' … END-OF-SQL` seguido de `psql -c "DROP TABLE users"`
# passava calado. Por isso o parser aceita tag com hífen/ponto, terminador indentado
# por tab do `<<-`, `EOF)` do `$(cat <<EOF` e ignora `<<<` (here-string, não heredoc).
shopt -s nocasematch; tem_sql=0; [[ $c =~ (psql|db-query\.sh|supabase[[:space:]]+db|PGPASSWORD|pgcli) ]] && tem_sql=1; shopt -u nocasematch
if [ "$tem_sql" = 1 ] && m '(psql|db-query\.sh|supabase[[:space:]]+db|PGPASSWORD|pgcli)' \
   && ! m '(--check|--dry-run)' && ! m 'docker[[:space:]]+exec'; then
  c_exec=$(printf '%s\n' "$c" | awk -v ex='psql|db-query\\.sh|supabase[ \t]+db|PGPASSWORD|pgcli' '
    BEGIN { inhd=0; dash=0 }
    inhd {
      l=$0; if (dash) sub(/^\t+/, "", l)
      if (l == tag || l == tag";" || l == tag")" || l == tag")\"" || l == tag"\"") { inhd=0 }
      next
    }
    {
      print
      l=$0; gsub(/<<</, "", l)
      if (match(l, /<<-?[ \t]*[\047"]?[A-Za-z_][A-Za-z0-9_.-]*[\047"]?/)) {
        t = substr(l, RSTART, RLENGTH); dash = (t ~ /^<<-/)
        gsub(/^<<-?[ \t]*|[\047"]/, "", t)
        if ($0 !~ ex) { tag=t; inhd=1 }
      }
    }')
  # TRUNCATE como nome de privilégio não apaga nada: `has_table_privilege(r, t, 'TRUNCATE')`, `GRANT … TRUNCATE … ON`.
  printf '%s' "$c_exec" | tr '[:upper:]' '[:lower:]' | sed -E 's/has_[a-z_]*privilege[[:space:]]*\([^()]*\)/ /g
      s/(grant|revoke)[[:space:]]+([a-z]+[[:space:]]*,[[:space:]]*)*truncate([[:space:]]*,[[:space:]]*[a-z]+)*[[:space:]]+on[[:space:]]/ /g' \
    | grep -qE '\b(drop[[:space:]]+(table|database|schema)|truncate([[:space:]]+table)?)\b' \
    && ask "[cuidado] SQL destrutivo (DROP/TRUNCATE) sendo EXECUTADO. É produção? Confirme."
  # DDL também (do kit do time): CREATE/ALTER TABLE direto no banco muda o schema de quem
  # usa o banco, e em produção não tem desfazer simples.
  [ "$so_grave" = 0 ] && printf '%s' "$c_exec" | grep -qiE '\b(CREATE|ALTER)[[:space:]]+TABLE\b' \
    && ask "[cuidado] DDL (CREATE/ALTER TABLE) direto no banco. É produção? Confirme."
fi

# gh repo delete: fora do modo sem perguntas é da regra `ask` do template (e o hook não
# pergunta de novo). No modo, as regras de comando saíram, e apagar o repositório no GitHub
# não tem volta: o hook assume. Só em posição de comando, sem o corpo de heredoc.
if [ "$sem_perg" = 1 ] && [[ $c_hd == *repo*delete* ]] \
   && printf '%s\n' "$segs" | grep -qE '^[[:space:]]*((sudo|command|rtk)[[:space:]]+)*gh[[:space:]]+repo[[:space:]]+delete([[:space:]]|$)'; then
  ask "[cuidado] gh repo delete apaga o repositório no GitHub, com issues e PRs. Confirme."
fi

# supabase db reset: o local é rotina de migration; só o remoto apaga dado que importa.
if [[ $c == *supabase* ]] && m 'supabase[[:space:]]+db[[:space:]]+reset' && m '(--linked|--db-url)' \
   && ! m '(localhost|127\.0\.0\.1|:54322|host\.docker\.internal)'; then
  ask "[cuidado] supabase db reset em banco REMOTO apaga o banco. Confirme."
fi

# git add amplo — o risco é o index compartilhado entre sessões no mesmo clone.
# Worktree tem index próprio, então lá não pergunta.
if [ "$so_grave" = 0 ] && [[ $c == *add* ]] && ms '(^|[;&|][[:space:]]*)git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?add[[:space:]]+(-[a-zA-Z]*[Au]\b|--all\b|\.)[[:space:]]*($|[;&|])'; then
  em_worktree=0
  case "$cwd" in *worktree*|*.worktrees*) em_worktree=1;; esac
  case "$c" in *worktree*) em_worktree=1;; esac
  [ -f "${cwd:-.}/.git" ] && em_worktree=1
  [ "$em_worktree" = 0 ] && ask "[cuidado] git add amplo (-A/-u/--all/.) em clone compartilhado. Prefira paths explícitos pra não commitar arquivo errado."
fi

# `.env` citado por QUALQUER comando (0.48.0). O deny de Read só cobre os comandos de
# arquivo que o Claude Code reconhece no Bash; `grep '' .env`, `awk 1 .env`, `git show
# HEAD:.env`, `ffmpeg -i .env` e os cmdlets do PowerShell passavam calados. Agora o texto do
# segmento basta. Fica no hook porque a decisão depende do que o comando FAZ com o arquivo, e
# um `ask` por glob (`*.env*`) perguntaria em `source .env.local`, `cp .env.example .env` e
# `grep -rn process.env src`. Chave SSH, .pem e credencial de nuvem/gh/npm saíram daqui em
# 09/11/2026: são das regras `ask` do template (`Bash(*.ssh/*)`, `Bash(*.pem*)`…). Isentos: .env.example/.sample/.template/.1password (públicos), escrita por
# redirecionamento (`>> .env.local`) e o que não imprime conteúdo (`grep -c/-q/-l`, test, ls,
# stat, echo/printf, mensagem de commit/PR — sem substituição de comando).
SEGREDO='(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*($|[^A-Za-z0-9_.-])|[A-Za-z0-9_-]\.env($|[^A-Za-z0-9_.-])'
#
# Auditoria de 13/12/2026 (SEC-deny-env-caminho-absoluto): a deny do settings pega `cat .env`
# e deixa passar `/bin/cat .env` e `/usr/bin/grep X .env`, e no modo sem perguntas este bloco
# estava desligado. Agora ele roda nos dois modos: no sem perguntas, o que sobra depois das
# isenções é negado (deny) em vez de perguntado. Isentos também o env-tem-chave.sh (a receita
# que a própria mensagem ensina, que perguntava) e as formas já isentas por caminho absoluto
# (`/usr/bin/grep -c`, `/bin/ls`, `/usr/bin/test`).
PUBLICO='\.env(\.[A-Za-z0-9_-]+)*\.(example|sample|template|1password)|(process|import\.meta|Deno)\.env|>'
CONTA='^[[:space:]]*([^[:space:]]*/)?(grep|rg)[[:space:]]+(.*[[:space:]])?-[a-zA-Z]*[cqlL][a-zA-Z]*([[:space:]]|$)'
NAO_MOSTRA='^[[:space:]]*(/[^[:space:]]*/(test|\[|ls|stat)|test|\[|\[\[|ls|stat|echo|printf|touch|chmod|git[[:space:]]+(check-ignore|ls-files|commit|rm[[:space:]]+--cached)|gh[[:space:]]+(pr|issue)[[:space:]]+(create|comment|edit))([[:space:]]|$)'
barra_env() { # barra_env <trecho> [y]: 0 = o trecho lê ou manda um .env. y: comando de texto que o leitor já separou
  local limpo="$1" sem_aspas
  [[ $limpo =~ $SEGREDO ]] || return 1   # sem processo: comando de mil linhas abria milhares
  [[ $limpo =~ $PUBLICO ]] && limpo=$(printf '%s' "$limpo" | sed -E 's/\.env(\.[A-Za-z0-9_-]+)*\.(example|sample|template|1password)//g; s/(process|import\.meta|Deno)\.env//g; s/>>?[[:space:]]*[^[:space:]]+//g')
  [[ $limpo =~ $SEGREDO ]] || return 1
  # No modo sem perguntas (que nega), `.env` entre aspas que não é caminho não conta (0.120.1):
  # filtro do jq/yq ou do `--jq` (`.env.X` é a chave env do JSON) e texto entre aspas com
  # espaço ou metacaractere de regex (padrão do grep). Caminho de arquivo raramente vem entre
  # aspas, e `jq . .env.local` / `grep 'X Y' .env.local` continuam negados pelo caminho solto.
  # atalho: caminho de .env entre aspas com espaço passa no sem perguntas; revisitar se aparecer no ledger de ask.
  if [ "$so_grave" = 1 ] && [ "${2:-}" != y ] && [[ $limpo == *[\"\']* ]]; then
    sem_aspas=$(printf '%s' "$limpo" | sed -E "s/'[^']*[][[:space:]^\$*|\\\\(){}+?][^']*'//g; s/\"[^\"]*[][[:space:]^*|\\\\(){}+?][^\"]*\"//g")
    if [[ $sem_aspas =~ ^[[:space:]]*([^[:space:]]*/)?(jq|yq)[[:space:]] ]] || [[ $sem_aspas == *--jq* ]]; then
      sem_aspas=$(printf '%s' "$sem_aspas" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g")
    fi
    [[ $sem_aspas =~ $SEGREDO ]] || return 1
  fi
  # No modo sem perguntas, comando de rede com .env fica com o bloco de rede lá embaixo (que
  # pergunta se a credencial vai para terceiro e cala na cópia local e no --exclude).
  [ "$so_grave" = 1 ] && [ "${2:-}" != y ] && [[ $limpo =~ (^|[^A-Za-z0-9_])(curl|wget|ncat|nc|scp|rsync)([^A-Za-z0-9_]|$) ]] && return 1
  [[ $limpo =~ ^[[:space:]]*((bash|sh)[[:space:]]+)?[\"\']?[^[:space:]]*env-tem-chave\.sh[\"\']?([[:space:]]|$) ]] && return 1
  # Meio-termo (decisão do Ruan na F4 do núcleo único): quem só CARREGA o segredo no ambiente,
  # sem ele chegar ao contexto, passa. `source`/`.`, `--env-file`, a captura numa variável
  # (`export X=$(grep ^X= .env | cut …)`) e `env $(cat x.env) cmd`. O que imprime ou manda
  # continua perguntando: `echo $(cat .env)`, `cat`, `grep` sem -c, rede com credencial.
  [[ $limpo =~ ^[[:space:]]*(source|\.)[[:space:]] ]] && return 1
  [[ $limpo == *--env-file* ]] && return 1
  [[ $limpo =~ ^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=\$\( ]] && return 1
  [[ $limpo =~ ^[[:space:]]*env[[:space:]]+\$\( ]] && return 1
  # Operação de arquivo (copiar, mover, apagar, ligar) não imprime o conteúdo.
  [[ $limpo =~ ^[[:space:]]*(cp|mv|rm|ln|install|unlink)[[:space:]] ]] && return 1
  case "$limpo" in *'$('*|*'`'*) return 0 ;; esac
  [[ $limpo =~ $CONTA || $limpo =~ $NAO_MOSTRA ]] && return 1
  shopt -s nocasematch; [[ $limpo =~ ^[[:space:]]*test-path([[:space:]]|$) ]]; local k=$?; shopt -u nocasematch
  [ "$k" != 0 ]
}
if [[ $c_hd =~ $SEGREDO ]]; then
barra=0
while IFS= read -r seg; do barra_env "$seg" && { barra=1; break; }; done <<< "$segs"
if [ "$barra" = 1 ] && [ "${#c_hd}" -le 20000 ]; then   # o leitor relê o resto da linha a cada aspa: 40 KB custavam 7 s
# A lista fechada (cabeçalho, 24/12/2026). Só chega aqui o que a regra barraria. O awk devolve os trechos que ainda têm
# que passar pela regra, com `-` ou `y` na frente, já sem os que a lista absolve; ou V, que mantém a regra.
# O corte de `segs` não vê aspas: em `grep "a|\.env" x`, o pedaço ` \.env" x` parece ler o arquivo. Aqui, nos programas
# que só procuram ou guardam texto (so_texto), o trecho entre aspas que tem `;`, `|` ou quebra de linha sai vazio, e só
# ele: em `grep -E "A|B" --include=".env*" .` o `.env*` continua à vista. \004 marca esse comando (`y`), \003 o trecho que
# começa dentro de aspas e \002 o que segue por pipe. Aspa sem par ou `$'…'` liga `torto`, e aí ninguém é absolvido.
# `$( )` entre aspas com outra aspa dentro liga `turvo`: dali em diante não há como saber o que está entre aspas.
# Nome que guarda um .env (`F=.env.local`, `for f in .env*`): cada `$F` do comando tem que cair em `livre`, e nada no
# comando inteiro pode levar o nome adiante (xargs, read, export, eval, função, heredoc, arquivo, pipe que não filtra).
lista=$(printf '%s\n\034\n%s\n' "${c_hd//$'\034'/}" "${c//$'\034'/}" | LC_ALL=C awk '
  function programa(s,   a) {
    do {
      a = s; sub(/^[ \t]+/, "", s)
      sub(/^(then|do|else|elif|if|while|until|!|[{(])[ \t]+/, "", s)
      sub(/^[A-Za-z_][A-Za-z0-9_]*=[^ \t"\047]*[ \t]+/, "", s)
      sub(/^(timeout[ \t]+[0-9]+[smh]?|xargs([ \t]+-[A-Za-z0-9]+)*)[ \t]+/, "", s)
    } while (s != a)
    return s
  }
  function so_texto(s) {
    if (s ~ /^([^ \t"\047]*\/)?(gh|git([ \t]+-C[ \t]+[^ \t]+)?[ \t]+commit)[ \t]/ && s ~ /[ \t](-[A-Za-z]*F|--body-file|--file)/) return 0
    return s ~ /^([^ \t"\047]*\/)?([ef]?grep|rg|jq|git([ \t]+-C[ \t]+[^ \t]+)?[ \t]+(grep|commit)|gh[ \t]+(pr|issue))[ \t]/
  }
  function junta(s) { liso = liso s; if (q != "" && gsub(/&&|\|\||[;|]/, "&\003", s)) cortou = 1; cru = cru s }
  function solta() {
    if (mudou && !subst && !turvo && so_texto(programa(cru))) saida = saida "\004" liso; else saida = saida cru
    cru = ""; liso = ""; subst = 0; mudou = 0
  }
  function varre(l,   k, ch) {
    while (l != "") {
      k = (q == "\047") ? index(l, "\047") : (q == "\"") ? match(l, /["\\$`]/) : match(l, /["\047\\$`;&|()#]/)
      if (!k) { junta(l); break }
      if (k > 1) { junta(substr(l, 1, k - 1)); l = substr(l, k) }
      ch = substr(l, 1, 1)
      if (ch == "\\") { if (length(l) == 1) emenda = 1; junta(substr(l, 1, 2)); l = substr(l, 3); continue }
      if (ch == "`") { subst = 1; if (q != "") turvo = 1 }
      if (ch == "$" && q == "" && substr(l, 2, 1) == "\047") torto = 1
      if (ch == "$" && q == "" && match(l, /^[$][{][^}]*[}]/)) { junta(substr(l, 1, RLENGTH)); l = substr(l, RLENGTH + 1); continue }
      if (ch == "$" && q != "" && substr(l, 2, 1) == "(") {
        subst = 1
        if (match(l, /^[$][(][^()"`]*[)]/)) { junta(substr(l, 1, RLENGTH)); l = substr(l, RLENGTH + 1); continue }
        turvo = 1
      }
      l = substr(l, 2)
      if (q == "" && ch ~ /["\047]/) { q = ch; abre = length(liso); cortou = 0; junta(ch) }
      else if (q != "" && ch == q) { q = ""; junta(ch); if (cortou) { liso = substr(liso, 1, abre) ch ch; mudou = 1 } }
      else if (ch == "#" && cru ~ /(^|[ \t])$/) { junta(ch l); break }
      else if (q == "" && ch == "&" && (cru ~ /[<>]$/ || l ~ /^>/)) junta(ch)   # 2>&1 e &> não separam
      else if (q == "" && ch ~ /[;&|()]/) {
        if (ch ~ /[&|]/ && substr(l, 1, 1) == ch) { ch = ch ch; l = substr(l, 2) }
        else if (ch == "&") ch = "\n"   # em segundo plano: separa como o ;
        if (ch == "(") subst = 1        # com ( colado, `<(…)` ou `$(…)`, o comando não é só texto
        solta(); saida = saida ch (turvo ? "\003" : "")
      }
      else junta(ch)
    }
  }
  $0 == "\034" { fim = 1; next }
  fim { inteiro = inteiro $0 "\n"; next }
  { todo = todo $0 "\n"; varre($0)
    if (q != "") { cru = cru "\n\003"; cortou = 1 }
    else if (emenda) { cru = cru "\n"; liso = liso " " }
    else { solta(); saida = saida "\n" (turvo ? "\003" : "") }
    emenda = 0 }
  function sem_aspas(s) { gsub(/"[^"]*"|\047[^\047]*\047/, "", s); return s }
  # Sem o que vem antes do comando (`do`, `if`, `(`). No PowerShell `if (Test-Path .env) { Get-Content .env }` é um
  # trecho só: sobrou parêntese ou chave aberta fora de aspas, o trecho fica como veio.
  function sem_palavra(s,   a, o, t) {
    o = s
    do { a = s; sub(/^[ \t(]+/, "", s); sub(/^(then|do|else|elif|if|while|until|!|[{])[ \t]+/, "", s) } while (s != a)
    t = sem_aspas(s); gsub(/[$][({]/, "", t)
    return (t ~ /[({]/) ? o : s
  }
  # Corta o texto lido nos mesmos pontos de `segs`, e também no `&`: S[1..n], com a marca de texto em y[i].
  function corta(   t, i) {
    solta(); if (q != "") torto = 1
    t = saida; gsub(/&&|\|\||;/, "\n", t); gsub(/\|/, "\002\n", t); n = split(t, S, "\n")
    for (i = 1; i <= n; i++) { y[i] = gsub(/\004/, "", S[i]); S[i] = sem_palavra(S[i]) }
  }
  function grava(s) { s = sem_aspas(s); gsub(/[0-9&]?>>?[ \t]*(\/dev\/null|&[0-9-])/, "", s); return s ~ />/ }
  function seguinte(i) { do i++; while (i < n && S[i] !~ /[^ \t\002\003]/); return i }
  function filtro(s) { return s ~ /^(head|tail|wc|sort|uniq|[ef]?grep|rg|sed|awk|tr|cut|column|nl|cat|jq)([ \t\002)]|$)/ && s !~ /getline|system|files0-from|[$][(]|`/ }
  # O que sai do trecho i vai para arquivo, ou por pipe para quem não é filtro de texto.
  function longe(i) {
    for (;;) { if (grava(S[i])) return 1; if (S[i] !~ /\002$/) return 0; i = seguinte(i); if (!filtro(S[i])) return 1 }
  }
  function cita(x) {
    gsub(/\.env(\.[A-Za-z0-9_-]+)*\.(example|sample|template|1password)|(process|import\.meta|Deno)\.env/, "", x)
    return x ~ /(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*($|[^A-Za-z0-9_.-])|[A-Za-z0-9_-]\.env($|[^A-Za-z0-9_.-])/
  }
  # Nome da variável, quando s só guarda o caminho de um .env.
  function guarda(s,   nome, v) {
    if (s ~ /^\003|[`<>\002]|[$][(]/) return ""
    nome = s; sub(/^(for|local)[ \t]+/, "", nome); v = nome; sub(/[^A-Za-z0-9_].*$/, "", nome)
    if (s ~ /^for[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in[ \t]/) sub(/^[^ \t]+[ \t]+in/, "", v)
    else if (s ~ /^(local[ \t]+)?[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|\047[^\047]*\047|[^ \t"\047])*[ \t]*$/) sub(/^[^=]*=/, "", v)
    else return ""
    return (cita(v) && v !~ /[()]/) ? nome : ""
  }
  function usos(t, nome) { return gsub("[$][{]?" nome "([^A-Za-z0-9_]|$)", "&", t) }
  function veta() { print "V"; exit }
  # Põe o valor no lugar de cada $nome que está em eh; em ACHOU, se algum era de .env. Só `$F`, `${F}`, `${F##*/}` e
  # `${F%.x}`: `${F:+$(…)}` e `${F/a/b}` fazem outra coisa com o nome.
  function troca(s,   r, k, nome) {
    r = ""; ACHOU = 0
    while ((k = index(s, "$")) > 0) {
      r = r substr(s, 1, k - 1); s = substr(s, k); nome = ""
      if (match(s, /^[$][{]?[A-Za-z_][A-Za-z0-9_]*/)) { nome = substr(s, 1, RLENGTH); sub(/^[$][{]?/, "", nome) }
      if (nome != "" && (nome in eh)) {
        if (!match(s, /^[$][{][A-Za-z_][A-Za-z0-9_]*([#%][^}$`(]*)?[}]/) && !match(s, /^[$][A-Za-z_][A-Za-z0-9_]*/)) veta()
        if (eh[nome] == ".env") ACHOU = 1
        s = substr(s, RLENGTH + 1); r = r eh[nome]
      } else { r = r "$"; s = substr(s, 2) }
    }
    return r s
  }
  # O que sai destes não é conteúdo: `echo "$(basename $f): $(env-tem-chave.sh $f CHAVE)"`.
  function sem_nomes(s) {
    gsub(/[$][(]((bash|sh)[ \t]+)?"?([^ \t()"]*\/)?env-tem-chave\.sh"?[ \t]([^()&`]|&1)*([)]|$)/, " ", s)
    if (s ~ /^(echo|printf)[ \t]/) gsub(/[$][(](basename|dirname)[ \t][^()&|`]*[)]/, " ", s)
    return s
  }
  # Usos de $F que não mostram o arquivo.
  function livre(s,   t) {
    gsub(/[\002\003]/, "", s); s = sem_nomes(s)
    t = sem_aspas(s); gsub(/[0-9]?>&[0-9-]/, "", t)
    if (s ~ /[$][(]|`|[<>][(]/ || t ~ /&[ \t]*[^ \t]/) return 0
    if (s ~ /^((bash|sh)[ \t]+)?["\047]?[^ \t]*env-tem-chave\.sh["\047]?[ \t]/ || s ~ /^(\[|\[\[|test|ls|echo|printf)[ \t]/) return s !~ /^printf[ \t]+-v/
    return s ~ /^(source|\.)[ \t]+["\047]?[^ \t"\047]*\.env["\047]?[ \t]*(>[ \t]*\/dev\/null)?[ \t]*(2>(&1|[ \t]*\/dev\/null))?[ \t]*$/
  }
  END {
    corta(); if (torto) veta()
    # S=…/env-tem-chave.sh, com S citado uma vez só no comando inteiro: `bash "$S" .env CHAVE` é o próprio script.
    for (i = 1; i <= n; i++) if (S[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=["\047]?[^ \t"\047(`]*\/env-tem-chave\.sh["\047]?[ \t]*$/) {
      nome = S[i]; sub(/=.*$/, "", nome); t = inteiro
      if (gsub("(^|[^A-Za-z0-9_${/.-])" nome "([^A-Za-z0-9_]|$)", "&", t) == 1) eh[nome] = "env-tem-chave.sh"
    }
    for (i = 1; i <= n; i++) if ((nome = guarda(S[i])) != "") { eh[nome] = ".env"; fora[i] = 1; ult = i }
    for (i = 1; i <= n; i++) if (!fora[i]) { S[i] = troca(S[i]); if (ACHOU) { if (y[i] || !livre(S[i])) veta(); fora[i] = 1 } }
    if (ult) {
      if (todo ~ /(^|[^A-Za-z0-9_])(xargs|while|until|read|mapfile|readarray|parallel|eval|export|declare|typeset|setopt|allexport|alias|exec)([^A-Za-z0-9_]|$)/) veta()
      if (todo ~ /[$][{]?_([^A-Za-z0-9_]|$)|[$][{][!=~^(]|[$][=~^]|[(][ \t]*[)]|(^|[^A-Za-z0-9_])function[ \t]/) veta()
      for (nome in eh) if (usos(inteiro, nome) > usos(todo, nome)) veta()
      for (i = 1; i <= n; i++) {
        if (grava(S[i]) || (S[i] ~ /\002$/ && !filtro(S[seguinte(i)]))) veta()
        if (S[i] ~ /^(source|\.)[ \t]/ && !cita(S[i])) veta()
        if (i < ult && S[i] ~ /^set[ \t]+-[a-z]*a/) veta()
      }
    }
    for (i = 1; i <= n; i++) if (!fora[i]) {
      if (S[i] ~ /^(open|cmp[ \t]+-s)[ \t]/ && S[i] !~ /[$][(]|`/) continue   # \003 na frente (perl, ruby) não casa
      s = S[i]; gsub(/[\002\003]/, "", s)
      if (y[i] && cita(s) && longe(i)) veta()
      o = o (y[i] ? "y" : "-") sem_nomes(s) "\n"
    }
    print o "-"
  }' 2>/dev/null)
case "$lista" in ''|V*) ;; *)
  barra=0
  while IFS= read -r seg; do
    if [ "${seg:0:1}" = y ]; then barra_env "${seg:1}" y; else barra_env "${seg:1}"; fi && { barra=1; break; }
  done <<< "$lista" ;;
esac
fi
if [ "$barra" = 1 ]; then
  if [ "$so_grave" = 1 ]; then
    nega "[segredo] o comando lê um arquivo .env e traria a credencial pro contexto. Pra saber só se a chave existe, sem ver o valor: bash \"$ETC\" arquivo CHAVE"
  fi
  ask "[cuidado] o comando cita um arquivo .env e pode trazer a credencial pro contexto ou mandá-la pra fora. Pra saber só se a chave existe, sem ver o valor: bash \"$ETC\" arquivo CHAVE"
fi
fi

# Exfiltração de credencial pra fora da máquina. Regra declarativa não expressa "comando de
# rede E credencial no mesmo segmento, para um destino que não é o dono dela"; o `ask` de
# hook não freia subagent, mas na sessão interativa esta é a última chance antes do segredo sair.
# A credencial tem que estar DENTRO do segmento do comando de rede: testar as duas
# metades no comando inteiro dispara em `source .env.tokens; ...; curl`, que é o padrão
# mais comum aqui — 3.407 disparos no corpus de 30 dias contra 118 da versão por
# segmento. E o destino "dono" da credencial (a própria API do Supabase/n8n/GitHub) é
# isento: mandar a service_role PRO Supabase é o uso correto dela. Sobram 13 em 30 dias.
net_seg=""
if [ "$so_grave" = 1 ]; then
  # Modo sem perguntas (22/11/2026): só o comando de rede em posição de comando. O awk tira o
  # corpo de heredoc (fica quando quem o lê é um shell: `bash <<EOF`, `<<EOF | sh`), corta os
  # trechos em `;`, `&`, `|`, quebra de linha, `( )`, `$(` e crase FORA de aspas, e devolve o
  # trecho a partir do comando de rede. Lançador que roda o que vem depois (bash -c, eval,
  # xargs, ssh, sudo, env…) é procurado em qualquer ponto do trecho. Aspa sem par no fim quer
  # dizer que o recorte pode ter errado: aí vale a regra antiga, no texto inteiro.
  [[ $c =~ (curl|wget|nc|ncat|scp|rsync) ]] && net_seg=$(printf '%s\n' "$c" | awk '
    function em_qualquer_ponto(s,   ini, r, k) {
      while (match(s, /(^|[^A-Za-z0-9_])(curl|wget|ncat|nc|scp|rsync)([^A-Za-z0-9_]|$)/)) {
        ini = RSTART; if (substr(s, ini, 1) !~ /[a-z]/) ini++
        r = substr(s, ini); k = match(r, /[;&|]/); if (k) r = substr(r, 1, k - 1)
        print r
        s = substr(s, ini + 2)
      }
    }
    function avalia(s,   ant, w) {
      do {
        ant = s
        sub(/^[ \t]+/, "", s)
        sub(/^[{!][ \t]+/, "", s)
        sub(/^(then|do|else|elif|if|while|until|time|rtk|command|nohup|exec)[ \t]+/, "", s)
        sub(/^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|\047[^\047]*\047|[^ \t]*)[ \t]+/, "", s)
      } while (s != ant)
      w = s; sub(/[ \t].*$/, "", w); sub(/^.*\//, "", w)
      if (w ~ /^(curl|wget|ncat|nc|scp|rsync)$/) { sub(/^[^ \t]*\//, "", s); print s }
      else if (w ~ /^(bash|sh|zsh|dash|eval|xargs|ssh|sudo|env|nice|timeout|watch|parallel|find|docker|su)$/) em_qualquer_ponto(s)
    }
    function fecha() { if (seg ~ /[^ \t]/) avalia(seg); seg = "" }
    function varre(linha,   i, n, ch, px) {
      n = length(linha)
      for (i = 1; i <= n; i++) {
        ch = substr(linha, i, 1); px = substr(linha, i + 1, 1)
        if (q == "s") { if (ch == "\047") q = ""; seg = seg (ch == "\n" ? " " : ch); continue }
        if (ch == "\\") { seg = seg (px == "\n" ? " " : ch px); i++; continue }
        if (ch == "`" || (ch == "$" && px == "(")) { fecha(); if (ch == "$") i++; continue }
        if (q == "d") { if (ch == "\"") q = ""; seg = seg (ch == "\n" ? " " : ch); continue }
        if (ch == "\047") { q = "s"; seg = seg ch; continue }
        if (ch == "\"") { q = "d"; seg = seg ch; continue }
        if (ch == ";" || ch == "|" || ch == "&" || ch == "\n" || ch == "(" || ch == ")") { fecha(); continue }
        seg = seg ch
      }
    }
    BEGIN { inhd = 0; dash = 0; q = ""; seg = ""; nl = 0 }
    inhd && !fica {
      l = $0; if (dash) sub(/^\t+/, "", l)
      if (l == tag || l == tag";" || l == tag")" || l == tag")\"" || l == tag"\"") { inhd = 0; varre(substr(l, length(tag) + 1) "\n") }
      next
    }
    {
      if (inhd) { l = $0; if (dash) sub(/^\t+/, "", l); if (l == tag) { inhd = 0; fica = 0; next } }
      todo[++nl] = $0
      varre($0 "\n")
      if (inhd) next
      l = $0; gsub(/<<</, "", l)
      if (match(l, /<<-?[ \t]*[\047"]?[A-Za-z_][A-Za-z0-9_.-]*[\047"]?/)) {
        t = substr(l, RSTART, RLENGTH); dash = (t ~ /^<<-/)
        gsub(/^<<-?[ \t]*|[\047"]/, "", t); tag = t; inhd = 1
        fica = (l ~ /(^|[;&|(][ \t]*)(sudo[ \t]+)?(bash|sh|zsh|dash|ssh)([ \t][^;&|]*)?<</ || l ~ /<<[^|]*\|[ \t]*(sudo[ \t]+)?(bash|sh|zsh|dash|ssh)([ \t]|$)/)
      }
    }
    END { fecha(); if (q != "") for (i = 1; i <= nl; i++) em_qualquer_ponto(todo[i]) }' 2>/dev/null)
else
shopt -s nocasematch; [[ $c =~ (curl|wget|nc|ncat|scp|rsync) ]] && net_seg=$(printf '%s' "$c" | grep -oE '\b(curl|wget|nc|ncat|scp|rsync)\b[^;&|]*' 2>/dev/null); shopt -u nocasematch
fi
# rsync/scp só é rede com destino remoto (`host:caminho`, `user@host:` ou `rsync://`); sem
# isso é cópia local. E `--exclude[=| ]X` / `--exclude-from` diz o que NÃO vai: o
# `--exclude .env.local` de cópia de template perguntava em bypass (18/11/2026).
if [ -n "$net_seg" ]; then
  net_seg=$(printf '%s\n' "$net_seg" | awk '
    /^(rsync|scp)([[:space:]]|$)/ && !/rsync:\/\// && !/(^|[[:space:]])[^[:space:]-][^[:space:]:\/]*:/ { next }
    { print }' | sed -E 's/--exclude-from(=|[[:space:]]+)[^[:space:]]+//g; s/--exclude(=|[[:space:]]+)[^[:space:]]+//g
      # Configuração e chave com que o scp/rsync se conecta não são o que ele manda.
      /^scp[[:space:]]/ s/[[:space:]]-[A-Za-z0-9]*[Fio][[:space:]]+[^[:space:]]+//g
      /^rsync[[:space:]]/ s/[[:space:]](-[A-Za-z0-9]*e[[:space:]]*|--rsh[= ])("[^"]*"|'"'"'[^'"'"']*'"'"')//g')
fi
if [ -n "$net_seg" ] \
   && printf '%s' "$net_seg" | grep -qiE '(\.env\b|\.env\.|id_rsa|id_ed25519|\.ssh/|SERVICE_ROLE|SERVICE_KEY|ANTHROPIC_API_KEY)' \
   && ! printf '%s' "$net_seg" | grep -qiE '\.env\.(example|sample|template)' \
   && ! printf '%s' "$net_seg" | grep -qiE '(supabase\.(co|com)|SUPABASE_URL|api\.github\.com|githubusercontent|api\.anthropic\.com|/rest/v1/|/auth/v1/|/functions/v1/|n8n|localhost|127\.0\.0\.1)'; then
  ask "[cuidado] comando de rede junto com arquivo/variável de credencial: isso pode estar MANDANDO segredo pra fora. Confirme o destino."
fi

# ── Formas que as regras de cima soltam (24/12/2026). Ficam no fim de propósito: só decidem sobre quem passou por tudo,
# e assim nada que já era negado vira pergunta.
#
# .env lido por curinga: em `cat .env.*`, `cat .env.$AMB` e `cat .env.{a,b}` o ponto antes do curinga escondia o arquivo.
# Ao contrário da lista do bloco de segredo, que só absolve, esta diz o que BARRA: quem lê e cada filtro até a tela têm
# que passar o texto adiante. Comando que ela não conhece passa, como antes.
#
# Valor guardado e impresso: `T=$(grep ^API_KEY= .env | cut -d= -f2-); echo "$T"`. Guardar segue livre e usar também
# (cabeçalho do curl, psql, stdin de um login, arquivo); a resposta de quem usou não conta como valor. Só barra com as
# três coisas juntas: captura do arquivo inteiro ou de chave com nome de segredo, echo/printf com a variável inteira e
# saída na tela. Ficam de fora, de propósito, o valor que passa por outra variável, laço, função, `<<<`, `${T:0:20}` e
# `source .env; echo "$T"`: um leitor que seguia tudo isso barrou 98 de 368 comandos legítimos na revisão de 24/12.
# atalho: comando de mais de 20 KB não é olhado (o leitor anda letra a letra); revisitar se aparecer vazamento num assim.
ENV_CURINGA='\.env(\.[A-Za-z0-9_-]+)*\.[*?{$[]'; ENV_CAPTURA='=["]?([$][(]|`).*\.env.*(echo|print)'
if [ "${#c_hd}" -le 20000 ] && [[ $c_hd =~ $ENV_CURINGA || $c_hd =~ $ENV_CAPTURA ]]; then
vaza=$(printf '%s\n' "$c_hd" | LC_ALL=C awk '
  # Comandos simples de t em C[1..n]; P[i] = 1 quando a saída do i vai por pipe. Fora de aspas o espaço vira \004, que
  # separa as palavras. O `$` que o shell não expande vira \001, e o `>` de dentro de aspas ou de $( ) vira \003.
  function corta(t, C, P,   N, n, i, m, ch, nx, pilha) {
    N = length(t); n = 1; C[1] = ""; pilha = ""
    for (i = 1; i <= N; i++) {
      ch = substr(t, i, 1); nx = substr(t, i + 1, 1); m = substr(pilha, length(pilha), 1)
      if (m == "\047") {
        if (ch == "\047") pilha = substr(pilha, 1, length(pilha) - 1)
        C[n] = C[n] (ch == "$" ? "\001" : ch == ">" ? "\003" : ch); continue
      }
      if (ch == "\\") { i++; C[n] = C[n] (nx == "\n" ? (m == "" ? "\004" : " ") : "\\" (nx == "$" ? "\001" : nx)); continue }
      if (ch == "$" && nx ~ /[({]/ || ch == "<" && nx == "(" && m != "\"") { pilha = pilha nx; C[n] = C[n] ch nx; i++; continue }
      if ((ch == "\"" || ch == "`") && m == ch || ch == ")" && m == "(" || ch == "}" && m == "{") pilha = substr(pilha, 1, length(pilha) - 1)
      else if (ch == "\"" || ch == "`" || ch == "\047" && m != "\"" || ch == "(" && m == "(") pilha = pilha ch
      else if (m != "") { if (ch == ">") ch = "\003" }
      else if (ch == "#" && C[n] ~ /(^|\004)$/) { while (i < N && substr(t, i + 1, 1) != "\n") i++; continue }
      else if (ch ~ /[ \t]/) ch = "\004"
      else if (ch ~ /[;&|()\n]/ && !(ch == "&" && (nx == ">" || C[n] ~ /[<>]$/))) {
        if (ch == "|" && nx != "|") { P[n] = 1; if (nx == "&") i++ } else if (ch ~ /[;&|]/ && nx == ch) i++
        if (C[n] ~ /[^\004]/ || ch !~ /[(\n]/) C[++n] = ""   # quebra de linha depois do pipe não separa
        if (ch ~ /[()]/) C[n] = C[n] ch
        continue
      }
      C[n] = C[n] ch
    }
    return n
  }
  # O comando sem o que vem antes dele: `do`, `if`, `(`, sudo, `>&2`.
  function comando(s,   a) {
    do { a = s; sub(/^[\004()]+/, "", s); sub(/^(then|do|else|elif|if|while|until|!|[{]|time|command|builtin|sudo|rtk|1?>&2)\004+/, "", s) } while (s != a)
    return s
  }
  # s em programa (PG), opções (OP) e as outras palavras (A[1..NA]), sem redirecionamento nem valor de opção.
  function separa(s,   W, k, i, pega) {
    gsub(/\004[0-9&]*>+\004*[^\004]*/, "", s); k = split(s, W, /\004+/); split("", A); NA = 0; OP = " "
    PG = W[1]; gsub(/["\047\\]/, "", PG); sub(/^.*\//, "", PG)
    pega = PG ~ /^([ef]?grep|rg)$/ ? "^-[mABC]$" : PG ~ /^(head|tail)$/ ? "^-[nc]$" : "^-[Fvdfc]$"
    for (i = 2; i <= k; i++) {
      if (W[i] ~ /^-/) { OP = OP W[i] " "; gsub(/["\047]/, "", OP) }
      else if (W[i] !~ /^<?$/ && W[i - 1] !~ pega) A[++NA] = W[i]
    }
  }
  # O padrão pega o arquivo inteiro ou uma chave com nome de segredo. Nome que não diz isso (PORT, DOMAIN) e chave que o
  # próprio app publica não contam.
  function chave(p,   B, n, i, nome) {
    while (match(p, /[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?/)) {   # `for k in API_KEY PORT; do grep "^$k=" .env`
      nome = substr(p, RSTART, RLENGTH); gsub(/[${}]/, "", nome)   # valor que não se conhece vira 0: não é segredo
      p = substr(p, 1, RSTART - 1) (val[nome] == "" ? 0 : val[nome]) substr(p, RSTART + RLENGTH)
    }
    gsub(/["\047]/, "", p); p = toupper(p); gsub(/PUBLIC_[(][^()]*[)]/, "PUBLIC_", p); gsub(/\[[^]]*\][*+]?/, "", p)
    if (p ~ /^\^#/) return 0
    if (p !~ /[A-Z0-9$]/) return 1
    n = split(p, B, "|")
    for (i = 1; i <= n; i++) if (B[i] !~ /PUBLIC|PUBLISHABLE|ANON|VITE_|REACT_APP_/ && (B[i] ~ SECRETA || B[i] ~ SERVICO)) return 1
    return 0
  }
  # O comando passa adiante, inteiro, o texto que lê. `cut -f1`, `grep -o`, `cut -c1-6`, `wc` e máscara ficam de fora.
  function repassa(s,   r, x) {
    separa(s); x = A[1]; r = s "\004"; gsub(/["\047]/, "", x); gsub(/["\047]/, "", r)
    if (PG ~ /^(cat|tac|nl|less|more|bat|batcat)$/) return 1
    if (PG ~ /^(strings|xxd|od|base64)$/) return OP !~ / (-[dDr]|--decode) /
    if (PG ~ /^(head|tail)$/) return r !~ /\004-c/ || r ~ /\004-c\004*([3-9][0-9]|[1-9][0-9][0-9])/
    if (PG ~ /^([ef]?grep|rg)$/) {
      if (OP ~ / (-[A-Za-z]*[cqlLo]|--(count|quiet|silent|files|only))/) return 0
      if (OP ~ / (-[A-Za-z]*v|--invert)/) return toupper(x) !~ SECRETA
      return OP ~ / (-[A-Za-z]*[ABC]|--(context|after|before))/ || chave(x)
    }
    if (PG == "cut") return r ~ /\004-d\004*=\004/ && r ~ /\004-f\004*[2-9]/ || r ~ /\004-c\004*1?-([3-9][0-9]|[1-9][0-9][0-9])/
    if (PG == "tr") return OP == " -d " && x ~ /^(\\[nrt]?|\[:space:\]|[ ;,])*$/
    if (PG == "xargs") return s ~ /^[^\004]*\004*$/   # sozinho só tira espaço
    # sed e awk só na forma que tira o nome e deixa o valor: s/^X=//, s/"//g, /^X=/{print $2}
    if (PG == "sed") return x ~ /^(s[\/|#,]\^?([A-Za-z0-9_${}\001]*=?|\[\^=\][*+]=|\.\*=)[$\001]?[\/|#,][\/|#,][gp]*;? *)+$/ && (OP !~ / -[A-Za-z]*n/ || chave(x))
    if (PG ~ /^[gmn]?awk$/) { gsub(/\\/, "", x); return x ~ /^(\/\^?[A-Za-z0-9_${}]+=?\/|\0011 *== *[A-Za-z0-9_${}]+)? *[{] *print *\001[02-9] *;? *[}]$/ && (x ~ /^ *[{]/ || chave(x)) }
    return 0
  }
  # A palavra é um .env por curinga, ou a variável de um `for f in .env.*`. Entre aspas só o `$` expande. Dentro de uma
  # captura vale também o nome escrito; fora dela, quem julga o nome escrito é o bloco de segredo.
  function envs(w, dentro,   u) {
    sub(/\004+$/, "", w); if (w ~ /\.(example|exemplo|sample|template|1password)["\047]?$/) return 0
    if (dentro) { u = w; gsub(/["\047]/, "", u); if (u ~ /(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*[*]?$|[A-Za-z0-9_-]\.env$/) return 1 }
    u = w; if (u ~ /^"?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?"?$/) { gsub(/["${}]/, "", u); return (u in cam) && cam[u] }
    gsub(/\047[^\047]*\047/, "\047\047", u); if (u ~ /(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*\.[$]/) return 1
    gsub(/"[^"]*"/, "\"\"", u); return u ~ /(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*\.[*?{[]/
  }
  function le(s, dentro,   i) {
    if (dentro && s ~ /^<\004*[^<&(]/) { sub(/^<\004*/, "", s); sub(/\004.*$/, "", s); return envs(s, 1) }   # $(<.env)
    if (!repassa(s)) return 0
    for (i = PG ~ /grep$|^(rg|sed|[gmn]?awk)$/ ? 2 : 1; i <= NA; i++) if (envs(A[i], dentro)) return 1
    return 0
  }
  function arquivo(s) {   # a saída vai para um arquivo (ou para /dev/null)
    gsub(/[2-9]>>?\004*(&[0-9-]|[^\004]+)|1?>&2|1?>\004*["\047]?\/dev\/(stderr|stdout|tty)["\047]?/, "", s)
    return s ~ />/
  }
  # O que o comando i escreve chega à tela. Grupo ou laço que fecha com `>` ou pipe não dá certeza.
  function tela(C, P, n, i) {
    for (; ; i++) { if (arquivo(C[i])) return 0; if (!P[i]) break; if (!repassa(comando(C[i + 1]))) return 0 }
    for (i++; i <= n; i++) if (C[i] ~ /^\004*([)}]|(done|fi|esac)(\004|$))/ && (P[i] || arquivo(C[i]))) return 0
    return 1
  }
  # v é uma captura só, e o que ela guarda é o valor.
  function captura(v,   D, Q, m, j) {
    sub(/\004+$/, "", v); sub(/^"/, "", v); sub(/"$/, "", v)
    if (v ~ /^[$][(].*[)]$/) v = substr(v, 3, length(v) - 3); else if (v ~ /^`[^`]*`$/) v = substr(v, 2, length(v) - 2); else return 0
    gsub(/\003/, ">", v); m = corta(v, D, Q); if (!le(comando(D[1]), 1) || !tela(D, Q, m, 1)) return 0
    for (j = 1; Q[j]; j++); for (j++; j <= m; j++) if (D[j] !~ /^\004*(true|:)?\004*$/) return 0   # `… || true`
    return 1
  }
  # Um valor guardado aparece inteiro no texto: $T, ${T} ou ${T:-…}, fora de $( ) e de crase.
  function mostra(r,   nome) {
    if (r ~ /^\004+-v|%[-0-9]*[.]/) return 0   # printf -v e printf %.6s
    while (match(r, /[$<][(][^()]*[)]|`[^`]*`/)) r = substr(r, 1, RSTART - 1) " " substr(r, RSTART + RLENGTH)
    if (r ~ /[$][(]|`/) return 0
    for (nome in sujo) if (sujo[nome] && r ~ ("[$](" nome "([^A-Za-z0-9_]|$)|[{]" nome "([}]|:?-))")) return 1
    return 0
  }
  function guarda(s,   nome, v) {   # NOME=valor
    nome = s; sub(/=.*$/, "", nome); v = substr(s, length(nome) + 2); sub(/\004+$/, "", v)
    cam[nome] = envs(v); sujo[nome] = captura(v); gsub(/["\047]/, "", v); val[nome] = v ~ /^[A-Za-z0-9_]+$/ ? v : ""
  }
  BEGIN {
    SECRETA ="(KEYS?|TOKEN|SECRETS?|PASS(WORD|WD|PHRASE)?|PWD|SENHA|CHAVE|CREDENTIALS?|PRIVATE|SERVICE_ROLE|CONNECTION_STRING|(DATABASE|DB|DIRECT|REDIS|MONGO|MONGODB|POSTGRES|POSTGRESQL|AMQP|RABBITMQ)_UR[IL])([^A-Z]|$)"
    SERVICO = "SERVICE$|^\\^?(SUPABASE|OPENAI|ANTHROPIC|STRIPE|RESEND|AWS|N8N|UAZAPI|PIPEDRIVE|CHATWOOT)_?$"
  }
  { todo = todo $0 "\n" }
  END {
    n = corta(todo, C, P)
    for (i = 1; i <= n; i++) {
      s = comando(C[i])
      if (s ~ /^for\004/) {
        k = split(s, W, /\004+/); f = W[2]; cam[f] = sujo[f] = 0; val[f] = ""
        for (j = 4; j <= k; j++) { if (envs(W[j])) cam[f] = 1; if (W[j] ~ /^[A-Za-z0-9_]+$/) val[f] = val[f] "|" W[j] }
        continue
      }
      if (s ~ /^(unset|read)\004/) { k = split(s, W, /\004+/); for (j = 2; j <= k; j++) sujo[W[j]] = cam[W[j]] = 0; continue }
      t = s; sub(/^(export|local|readonly|declare|typeset)\004+(-[A-Za-z]+\004+)*/, "", t); k = 0
      while (match(t, /^[A-Za-z_][A-Za-z0-9_]*=[^\004]*(\004+|$)/)) { V[++k] = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1) }
      if (t == "") { for (j = 1; j <= k; j++) guarda(V[j]); continue }
      if (k) s = comando(t)   # `X=1 cmd`: a atribuição é só do cmd
      if (le(s) && tela(C, P, n, i)) { print "lê um .env pelo curinga"; exit }
      separa(s)
      if (PG ~ /^(echo|printf|print)$/ && mostra(substr(s, index(s, "\004"))) && tela(C, P, n, i)) { print "guarda o valor de um .env numa variável e imprime"; exit }
    }
  }' 2>/dev/null)
if [ -n "$vaza" ]; then
  vaza="o comando $vaza, e a credencial viria pro contexto. Pra saber só se a chave existe, sem ver o valor: bash \"$ETC\" arquivo CHAVE"
  [ "$so_grave" = 1 ] && nega "[segredo] $vaza"
  ask "[cuidado] $vaza"
fi
fi

# `find` que apaga o que acha: o alvo está embaixo da raiz do find. O bloco do rm lê o `{}` como pasta do projeto e não vê
# alvo nenhum no `xargs rm -rf`, então `find ~ -name x -exec rm -rf {} +` passava calado de dentro de um projeto. Cada
# raiz segue a régua do rm (projeto, cache, temporário, variável que não prova nada). Só conta o find que é o próprio
# comando (`docker exec app find …` apaga no contêiner) e o rm que é o próprio programa do -exec ou do xargs
# (`xargs grep 'rm -rf'` só procura texto).
raiz_fora() { # raiz_fora <o que vem depois do find>: imprime a primeira raiz de fora do projeto
  local w
  while IFS= read -r w; do
    case "$w" in ''|-[HLPEXdsx]) continue ;; -*|'('|'!'|\\*) return 1 ;; esac   # acabaram as raízes
    alvo_descartavel "$w" && continue
    alvo_fora_do_projeto "${w%/}/_" && { printf '%s' "$w"; return 0; }
  done <<< "$(tokens "${1:0:2000}")"
  return 1
}
RM_R="(sudo$E)?([^[:space:]\"']*/)?rm($E-[^[:space:]]+)*$E(-[A-Za-z]*[rR][A-Za-z]*|--recursive)([^A-Za-z-]|\$)"
ACHA_APAGA="$E(-exec(dir)?|-ok(dir)?|xargs($E(-[^[:space:]]+|[0-9]+|\{\}|%))*)$E($RM_R|([^[:space:]\"']*/)?(ba|z|da)?sh$E-c$E[\"']$RM_R)"
E_FIND="^[({[:space:]]*((then|do|else|if|!|time|sudo|command)$E)*([^[:space:]\"']*/)?find$E(.*)\$"
if [[ $c_hd == *find* && " $c_hd" =~ $ACHA_APAGA ]]; then
  rm_here="${cwd:-}"; acha=""; raizes_projeto   # aqui fora: dentro do $( ) do laço o git rodaria de novo a cada find
  while IFS= read -r seg; do
    case "$seg" in $'\002'*) seg="${seg#?}" ;; *) acha="" ;; esac   # \002: veio por pipe do trecho anterior
    seg="${seg#"${seg%%[![:space:]]*}"}"
    case "$seg" in cd|'cd '*|cd$'\t'*) rm_here="$(segue_cd "$seg" "$rm_here")"; continue ;; esac
    [[ $seg =~ $E_FIND ]] && acha="${BASH_REMATCH[4]}"
    [ -n "$acha" ] && [[ " $seg" =~ $ACHA_APAGA ]] && ! [[ $seg =~ $ACHA_GERADA ]] || continue
    ruim="$(raiz_fora "$acha")" && ask "[cuidado] find que apaga o que acha (rm -r) a partir de uma pasta de fora do projeto: $ruim. Aí não tem git que devolva. Confirme o alvo."
  done <<< "$(printf '%s\n' "$c_hd" | awk '{
    segue = /\\$/ || (/\|[ \t]*$/ && !/\|\|[ \t]*$/)
    sub(/\\$/, " "); gsub(/\\;|\047;\047|";"/, " "); gsub(/&&|\|\||;/, "\n"); gsub(/\|/, "\n\002")
    printf "%s%s", $0, segue ? "" : "\n" }')"
fi
exit 0
