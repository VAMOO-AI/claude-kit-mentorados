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
# (CREATE/ALTER TABLE), `git add` amplo e `rm -r` de pasta de dentro do projeto. CAREFUL_ON=1 traz o hook inteiro de volta também aqui. A suíte liga e desliga o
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
#   24/12/2026 — os 2.251 comandos de 30 dias de uma máquina que citam `.env`, `rm -r`, rede
#   ou SQL. Só no modo, o comando passa a ser lido como o shell o lê (aspas, `$( )`, heredoc,
#   `bash -c`, `eval`, `ssh`), em vez de cortado em `;` e `|`:
#     • dois terços das negações do `.env` eram padrão de grep, texto, `find` que só lista ou
#       `env-tem-chave.sh` com o caminho em variável. Agora passam; ler o arquivo segue negado;
#     • `bash -c "cat .env"`, `eval`, `ssh host "cat .env"`, `echo "$(cat .env)"`, código que
#       abre o `.env`, `find -exec cat`, `cat "/pasta com espaço/.env"`, `bash -c "rm -rf ~/x"`,
#       `find -exec rm -rf` e `/bin/rm -rf` passavam calados. Agora são negados ou perguntam;
#     • `$F` que guarda um `.env` vale como o caminho dele;
#     • se o awk da máquina não rodar o leitor, o hook pergunta em vez de se calar.
#   O que continua fora do alcance: comando montado em tempo de execução (`echo … | bash`),
#   script em arquivo e alvo em variável que o comando não resolve.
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
SEGREDO='(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*(\.[*?[{]|$|[^A-Za-z0-9_.-])|[A-Za-z0-9_-]\.env($|[^A-Za-z0-9_.-])'

# ── Só no modo sem perguntas: o comando lido como o shell o lê (24/12/2026). O corte por `;`, `|`
# e quebra de linha acima não vê aspas: `grep "a|\.env" x` virava um segmento que lê o .env, e o
# `cat .env` de `echo "$(cat .env)"`, `bash -c "…"` e `eval "…"` passava como texto entre aspas.
# O awk devolve um evento por linha, na ordem em que o shell rodaria:
#   D-<cd …>     mudança de pasta
#   R-<args>     rm recursivo fora de aspas (o que vem depois do rm); P- o Remove-Item -Recurse; F- find -exec rm -r
#   C-<comando>  comando que cita .env, já sem do/then/VAR=/sudo na frente, e o mesmo texto sem as aspas que não
#                são caminho; Cv quando a saída vai para variável
#   N-<comando>  comando de rede;  G- gh repo delete
#   (  )  S      entra e sai de subshell; S é script que roda em outra máquina (ssh)
# Texto que outro shell vai rodar (bash -c, eval, ssh, heredoc de shell) é lido como comando; corpo
# de heredoc comum, só no que ele expande. Aspa sem par: tudo sai de novo pelo corte antigo.
cmds=""
if [ "$so_grave" = 1 ]; then
  le=0; [[ $c =~ $SEGREDO ]] && le=1
  shopt -s nocasematch
  [[ $c =~ (^|[^A-Za-z0-9_-])(rm|remove-item|ri|del|erase|rd|rmdir)([[:space:]]|$) || $c =~ (curl|wget|nc|scp|rsync) || $c =~ repo[[:space:]]+delete ]] && le=1
  shopt -u nocasematch
  [ "$le" = 1 ] && cmds=$'\n'"$(printf '%s\n' "$c" | LC_ALL=C awk '
    # pilha: d é o nível; q[d] a aspa aberta ("" s=simples a=$\047..\047 d=dupla h=corpo de heredoc);
    # seg[d] o comando em montagem e nu[d] a sombra dele, com o que está entre aspas trocado por \002 (duplas) ou \003 (simples).
    function sai(t, f, s) { gsub(/\001/, " ", s); print t f s }
    # Tira o que não é leitura: .env público, process.env e destino de redirecionamento.
    function limpa(x) {
      gsub(/\001/, " ", x); gsub(/\.env(\.[A-Za-z0-9_-]+)*\.(example|sample|template|1password)/, "", x)
      gsub(/(process|import\\?\.meta|Deno)\\?\.env/, "", x); gsub(/>>?[ \t]*[^ \t]+/, "", x)
      return x
    }
    # s sem o que, entre aspas, não é caminho: texto com espaço ou metacaractere (padrão do grep, mensagem,
    # filtro do jq). Caminho com espaço que termina em .env fica. tudo=1 tira todo trecho entre aspas.
    function sem_aspas(s, n, tudo,   r, t, k) {
      r = ""
      while ((k = match(n, /[\002\003]+/)) > 0) {
        t = substr(s, k, RLENGTH); r = r substr(s, 1, k - 1); s = substr(s, k + RLENGTH); n = substr(n, k + RLENGTH)
        if (!tudo && (t !~ (t ~ /^\047/ ? "[][ \t\001^$*|\\\\(){}+?]" : "[][ \t\001^*|\\\\(){}+?]") || (t ~ /^["\047](\/|~\/|\.\.?\/|\$[A-Za-z_{])[^|*^()\001\\]*[^ |*^()\001\\]\.env(\.[A-Za-z0-9_-]+)*["\047]$/ && t !~ /[ \t]([\/~.$]|-[A-Za-z])/))) r = r t
      }
      return r s
    }
    function empilha(t, c, m) { d++; tipo[d] = t; seg[d] = ""; nu[d] = ""; q[d] = ""; cap[d] = c; if (m != "") print m; marca[d] = m }
    function desempilha() { if (d > 0) { if (marca[d] != "") print ")"; d-- } }
    function sombra(n, m,   r) { r = m; while (length(r) < n) r = r r; return substr(r, 1, n) }
    function junta(s, aspas) { seg[d] = seg[d] s; nu[d] = nu[d] (aspas ? sombra(length(s), aspas) : s) }
    function em_teste(s) { return s ~ /(^|[ \t])\[\[[ \t]/ && s !~ /[ \t]\]\]/ }
    # A saída da substituição vai para variável ou ambiente, e não para a tela.
    function captura(s,   a) {
      do { a = s; sub(/^[ \t]+/, "", s); sub(/^[{!][ \t]+/, "", s); sub(/^(then|do|else|elif|if|while|until|command)[ \t]+/, "", s) } while (s != a)
      if (s ~ /^(env|export)[ \t]+$/) return 1
      return s ~ /^((export|local|declare|typeset|readonly)([ \t]+-[A-Za-z]+)*[ \t]+)?([A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+)*[A-Za-z_][A-Za-z0-9_]*\+?="?[^ \t"]*$/
    }
    # Primeira palavra de s, sem as aspas; o que sobra fica em RESTO.
    function palavra(s,   t, ch, k) {
      t = ""; sub(/^[ \t]+/, "", s)
      while (s != "") {
        ch = substr(s, 1, 1)
        if (ch == " " || ch == "\t") break
        if (ch == "\047") { s = substr(s, 2); k = index(s, "\047"); if (!k) { t = t s; s = ""; break } t = t substr(s, 1, k - 1); s = substr(s, k + 1); continue }
        if (ch == "\"") {
          s = substr(s, 2)
          while (s != "") {
            k = match(s, /["\\]/); if (!k) { t = t s; s = ""; break }
            t = t substr(s, 1, k - 1)
            if (substr(s, k, 1) == "\"") { s = substr(s, k + 1); break }
            ch = substr(s, k + 1, 1); t = t (ch ~ /["\\$`]/ ? "" : "\\") ch; s = substr(s, k + 2)
          }
          continue
        }
        if (ch == "\\") { t = t substr(s, 2, 1); s = substr(s, 3); continue }
        k = match(s, /[ \t\047"\\]/); if (!k) { t = t s; s = ""; break }
        t = t substr(s, 1, k - 1); s = substr(s, k)
      }
      sub(/^[ \t]+/, "", s); RESTO = s
      return t
    }
    # Texto que outro shell vai rodar (bash -c, eval, ssh): lido como comando, no mesmo ponto.
    function roteiro(txt, m,   d0, n, i, ls) {
      if (fundo >= 6 || txt !~ /[^ \t]/) return
      fundo++; d0 = d; empilha("R", cap[d], m)
      n = split(txt, ls, "\001")
      for (i = 1; i <= n; i++) varre(ls[i])
      if (d != d0 + 1 || q[d] != "") { while (d > d0 + 1) d--; cita("-", txt, txt, "") } else fecha()
      desempilha(); fundo--
    }
    function tira(k) { ES = substr(ES, k + 1); EN = substr(EN, k + 1) }
    function em_qualquer_ponto(s,   ini, r, k) {
      while (match(s, /(^|[^A-Za-z0-9_])(curl|wget|ncat|nc|scp|rsync)([^A-Za-z0-9_]|$)/)) {
        ini = RSTART; if (substr(s, ini, 1) !~ /[a-z]/) ini++
        r = substr(s, ini); k = match(r, /[;&|]/); if (k) r = substr(r, 1, k - 1)
        sai("N", "-", r)
        s = substr(s, ini + 2)
      }
    }
    function env_em(x) { x = limpa(x); return x ~ /(^|[^A-Za-z0-9_])\.env(\.[A-Za-z0-9_-]+)*(\.[*?[{]|$|[^A-Za-z0-9_.-])|[A-Za-z0-9_-]\.env($|[^A-Za-z0-9_.-])/ }
    # Variável que guarda um .env (F=.env.local, for f in .env*): a atribuição passa, e cada $F de depois é
    # lido como o caminho. Exportada, o filho a vê: aí a atribuição conta como leitura.
    function expande(   r, rn, k, t, L, nome, v) {
      if (!guarda || index(ES, "$") == 0) return
      r = ""; rn = ""
      while ((k = index(ES, "$")) > 0) {
        t = substr(ES, k); L = 0
        if (match(t, /^\$\{[A-Za-z_][A-Za-z0-9_]*[^}]*\}/)) { L = RLENGTH; nome = substr(t, 3); sub(/[^A-Za-z0-9_].*$/, "", nome) }
        else if (match(t, /^\$[A-Za-z_][A-Za-z0-9_]*/)) { L = RLENGTH; nome = substr(t, 2, L - 1) }
        if (L && (nome in cofre) && substr(EN, k, 1) != "\003") v = cofre[nome]; else { L = 1; v = "$" }
        r = r substr(ES, 1, k - 1) v; rn = rn substr(EN, 1, k - 1) (substr(EN, k, 1) ~ /[\002\003]/ ? sombra(length(v), substr(EN, k, 1)) : v)
        ES = substr(ES, k + L); EN = substr(EN, k + L)
      }
      ES = r ES; EN = rn EN
    }
    function anota(nome, v) { gsub(/["\047]/, "", v); if (match(v, /\.env(\.[A-Za-z0-9_-]+)*/)) v = substr(v, 1, RSTART + RLENGTH - 1); gsub(/[^A-Za-z0-9_.\/~$-]/, "_", v); cofre[nome] = v; guarda = 1 }
    # Comando que cita .env: o texto limpo e, depois do \037, o mesmo texto sem as aspas que não são caminho.
    function cita(f, s, n, w,   l) {
      if (s !~ /\.env/) return
      l = limpa(s); if (l ~ /\.env/) print "C" f l "\037" limpa(sem_aspas(s, n, w ~ /^(jq|yq|python[0-9.]*|node|ruby|perl|php|bun|deno)$/ || s ~ /--jq/))
    }
    function emite(s, n,   a, f, w, k, t, x, nome) {
      f = cap[d] ? "v" : "-"; ES = s; EN = n
      do {
        a = ES
        if (match(ES, /^[ \t]+/)) tira(RLENGTH)
        if (match(ES, /^[{!][ \t]+/)) tira(RLENGTH)
        if (match(ES, /^(then|do|else|elif|if|while|until|time|rtk|command|builtin|nohup|exec)[ \t]+/)) tira(RLENGTH)
        if (match(ES, /^sudo([ \t]+-[A-Za-z]+)*[ \t]+/)) tira(RLENGTH)
        # Atribuição antes do comando. A que cita .env vira comando próprio: F=.env bash -c ...
        if (match(EN, /^[A-Za-z_][A-Za-z0-9_]*\+?=[^ \t]*[ \t]+/)) { k = RLENGTH; x = substr(ES, 1, k); if (x ~ /\.env/) cita(f, x, x, ""); tira(k) }
      } while (ES != a)
      expande(); s = ES; n = EN
      if (s == "") return
      w = s; sub(/[ \t].*$/, "", w); sub(/^.*\//, "", w); gsub(/["\047\\]/, "", w)
      # S=.../env-tem-chave.sh e depois bash "$S" .env CHAVE: vale o caminho, se S só recebeu isso.
      if (n ~ /^((export|local|readonly|declare|typeset)[ \t]+)?[A-Za-z_][A-Za-z0-9_]*=[^ \t]*$/) {
        t = s; sub(/^(export|local|readonly|declare|typeset)[ \t]+/, "", t)
        nome = t; sub(/=.*$/, "", nome); sub(/^[^=]*=/, "", t); gsub(/["\047]/, "", t)
        etc[nome] = (!(nome in etc) && t ~ /(^|\/)env-tem-chave\.sh$/) ? 1 : 0
        delete cofre[nome]
        if (!tudo_sai && s !~ /^export/ && env_em(t)) { anota(nome, t); return }
      } else if (w == "for" && match(s, /^for[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in[ \t]/)) {
        nome = s; sub(/^for[ \t]+/, "", nome); sub(/[ \t].*$/, "", nome); if (nome in etc) etc[nome] = 0; delete cofre[nome]
        x = sem_aspas(substr(s, RLENGTH + 1), substr(n, RLENGTH + 1), 0)
        if (!tudo_sai && env_em(x)) { while (x != "") { t = palavra(x); x = RESTO; if (env_em(t)) { anota(nome, t); break } } return }
      } else if (w == "set") { if (s ~ /[ \t](-[A-Za-z]*a|-o[ \t]+allexport)/) tudo_sai = 1; else if (s ~ /[ \t](\+[A-Za-z]*a|\+o[ \t]+allexport)/) tudo_sai = 0
      } else if (w == "export" || w == "unset") { t = s; while (match(t, /[A-Za-z_][A-Za-z0-9_]*/)) { nome = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH); if (nome in cofre) { if (w == "export") cita("-", "export " cofre[nome], "export " cofre[nome], w); delete cofre[nome] } }
      } else if (w == "read") { t = s; while (match(t, /[A-Za-z_][A-Za-z0-9_]*/)) { nome = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH); if (nome in etc) etc[nome] = 0; delete cofre[nome] } }
      if (match(s, /^((bash|sh)[ \t]+)?"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?([ \t]|$)/)) {
        t = substr(s, 1, RLENGTH); x = substr(s, RLENGTH + 1); nome = t; sub(/^[^$]*\$\{?/, "", nome); sub(/[^A-Za-z0-9_].*$/, "", nome)
        if (etc[nome] == 1) { n = "env-tem-chave.sh " substr(n, RLENGTH + 1); s = "env-tem-chave.sh " x }
      }
      if (w == "cd") { sai("D", f, s); return }
      if (w == "gh" && s ~ /^[^ \t]+[ \t]+repo[ \t]+delete([ \t]|$)/) sai("G", f, s)
      cita(f, s, n, w)
      # rm recursivo fora de aspas, em qualquer ponto (xargs rm, docker exec x rm): sai o que vem depois do rm.
      if (w == "find") { if (n ~ /[ \t]-(exec|execdir|ok|okdir)[ \t]+([^ \t]*\/)?rm[ \t]+(-[^ \t]*[ \t]+)*(-[A-Za-z]*[rR]|--recursive)/) sai("F", f, s) }
      else if (w != "git") {
        if (match(n, /(^|[ \t\/\\])rm[ \t]+(-[^ \t]*[ \t]+)*-[A-Za-z]*[rR]/) || match(n, /(^|[ \t\/\\])rm[ \t].*--recursive/)) {
          k = RSTART + index(substr(n, RSTART), "rm") + 1; sai("R", f, substr(s, k))
        } else { t = tolower(n); if (match(t, /(^|[ \t])(remove-item|ri|rm|del|erase|rd|rmdir)[ \t](.*[ \t])?-(recurse|r)([ \t]|$)/)) {
          x = substr(s, RSTART); sub(/^[ \t]+/, "", x); sub(/^[^ \t]+/, "", x); sai("P", f, x) } }
      }
      # Rede: em posição de comando, ou em qualquer ponto do que um lançador roda.
      if (w ~ /^(curl|wget|ncat|nc|scp|rsync)$/) { t = s; sub(/^[^ \t]*/, w, t); sai("N", "-", t) }
      else if (w ~ /^(bash|sh|zsh|dash|eval|xargs|ssh|sudo|env|nice|timeout|watch|parallel|find|docker|su)$/) em_qualquer_ponto(s)
      if (match(n, /(^|[ \t\/])(bash|sh|zsh|dash|ksh)[ \t]+(-[^ \t]+[ \t]+|pipefail[ \t]+)*-[A-Za-z]*c[ \t]+/)) roteiro(palavra(substr(s, RSTART + RLENGTH)), "(")
      else if (w == "eval") { t = substr(s, 5); x = ""; do { x = x " " palavra(t); t = RESTO } while (t != ""); roteiro(x, "") }
      else if (match(n, /(^|[ \t\/])ssh[ \t]+/) && w ~ /^(ssh|sshpass|timeout|gtimeout|caffeinate)$/) {
        t = substr(s, RSTART + RLENGTH); x = ""
        while (t != "") { k = palavra(t); t = RESTO; if (k !~ /^-/) break; if (k ~ /^-[bcDEeFIiJLlmOoPpQRSWw]$/) { palavra(t); t = RESTO } }
        while (t != "") { x = x " " palavra(t); t = RESTO }
        roteiro(x, "S")
      }
    }
    function fecha(   s, n) { s = seg[d]; n = nu[d]; seg[d] = ""; nu[d] = ""; if (s ~ /[^ \t\001]/) emite(s, n) }
    # Lê a etiqueta do heredoc que começa em l (depois do <<) e devolve o resto da linha.
    function etiqueta(l,   t, lit, da) {
      da = 0; if (substr(l, 1, 1) == "-") { da = 1; l = substr(l, 2) }
      sub(/^[ \t]+/, "", l)
      if (match(l, /^("[^"]+"|\047[^\047]+\047|\\?[A-Za-z_][A-Za-z0-9_.-]*)/) == 0) return ""
      t = substr(l, 1, RLENGTH); l = substr(l, RLENGTH + 1); lit = t ~ /^["\047\\]/; gsub(/["\047\\]/, "", t)
      nh++; htag[nh] = t; hdash[nh] = da; hmodo[nh] = lit ? "" : "h"; hmarca[nh] = ""
      if (seg[d] ~ /^[ \t]*((then|do|else|if|sudo|command)[ \t]+)*([^ \t]*\/)?(bash|sh|zsh|dash|ksh)([ \t]|$)/ || l ~ /^[^|]*\|[ \t]*(sudo[ \t]+)?(bash|sh|zsh|dash|ssh)([ \t]|$)/) { hmodo[nh] = "s"; hmarca[nh] = "(" }
      if (seg[d] ~ /^[ \t]*((then|do|else|if|sudo|command)[ \t]+)*ssh([ \t]|$)/) { hmodo[nh] = "s"; hmarca[nh] = "S" }
      return l " "
    }
    function varre(l,   k, ch, px, r, ult, m) {
      while (l != "") {
        if (q[d] == "s" || q[d] == "a") {
          k = (q[d] == "s") ? index(l, "\047") : match(l, /[\047\\]/)
          if (!k) { junta(l, "\003"); break }
          if (substr(l, k, 1) == "\\") { junta(substr(l, 1, k + 1), "\003"); l = substr(l, k + 2); continue }
          junta(substr(l, 1, k), "\003"); l = substr(l, k + 1); q[d] = ""; continue
        }
        if (q[d] == "d") k = match(l, /["\\$`]/)
        else if (q[d] == "h") k = match(l, /[\\$`]/)
        else k = match(l, /["\047\\$`;&|()<#]/)
        m = (q[d] == "") ? "" : "\002"
        if (!k) { junta(l, m); break }
        if (k > 1) { junta(substr(l, 1, k - 1), m); l = substr(l, k) }
        ch = substr(l, 1, 1); px = substr(l, 2, 1)
        if (ch == "\\") { if (px == "") { continua = 1; break } junta(ch px, (px ~ /[A-Za-z0-9_.\/~-]/) ? m : "\002"); l = substr(l, 3); continue }
        if (ch == "$" && px == "(") { r = cap[d] || (q[d] != "h" && captura(seg[d])); junta("$_", m); l = substr(l, 3); empilha("$", r, "("); continue }
        if (ch == "`") {
          l = substr(l, 2)
          if (tipo[d] == "`" && q[d] == "") { fecha(); desempilha() }
          else { r = cap[d] || (q[d] != "h" && captura(seg[d])); junta("$_", m); empilha("`", r, "(") }
          continue
        }
        if (ch == "$" && px == "\047" && q[d] == "") { junta("\047", "\003"); q[d] = "a"; l = substr(l, 3); continue }
        if (ch == "\"") { junta(ch, "\002"); q[d] = (q[d] == "d") ? "" : "d"; l = substr(l, 2); continue }
        if (ch == "$") { junta(ch, m); l = substr(l, 2); continue }
        ult = substr(seg[d], length(seg[d]), 1)
        if (ch == "\047") { junta(ch, "\003"); q[d] = "s"; l = substr(l, 2); continue }
        if (ch == "#") { if (ult == "" || ult ~ /[ \t]/) break; junta(ch, ""); l = substr(l, 2); continue }
        if (ch == "<") {
          if (px == "<" && substr(l, 3, 1) != "<" && !fundo) { r = etiqueta(substr(l, 3)); if (r != "") { l = r; continue } }
          if (px == "<") { r = (substr(l, 3, 1) == "<") ? 3 : 2; junta(substr(l, 1, r), ""); l = substr(l, r + 1); continue }
          junta(ch, ""); l = substr(l, 2); continue
        }
        l = substr(l, 2)
        if (em_teste(seg[d])) { junta(ch, ""); continue }
        if (ch == "&" && (px == ">" || ult == ">" || ult == "<")) { junta(ch, ""); continue }
        if (ch == "(") { fecha(); empilha("(", cap[d], "("); continue }
        fecha()
        if (ch == ")" && (tipo[d] == "(" || tipo[d] == "$")) desempilha()
      }
      if (continua) { continua = 0; return }
      if (q[d] == "") fecha()
      else if (q[d] == "h") { seg[d] = ""; nu[d] = "" }
      else junta("\001", (q[d] == "d") ? "\002" : "\003")
    }
    function abre(i) { hn[i] = d; if (hmodo[i] != "") { empilha("H", cap[d], hmarca[i]); if (hmodo[i] == "h") q[d] = "h" } }
    function corpo(l,   t, r) {
      t = l; if (hdash[hi]) sub(/^\t+/, "", t)
      if (t == htag[hi] || (index(t, htag[hi]) == 1 && substr(t, length(htag[hi]) + 1, 1) ~ /[;)"`]/)) {
        r = substr(t, length(htag[hi]) + 1)
        if (hmodo[hi] == "s") fecha()
        while (d > hn[hi]) desempilha()
        if (hi < nh) { hi++; abre(hi) } else { hi = 0; nh = 0 }
        if (r != "") varre(r)
        return
      }
      if (hmodo[hi] != "") varre(l)
    }
    function antigo(l,   n, i, p) {   # aspa sem par: corta como antes, sem confiar nas aspas
      gsub(/&&|\|\||;|\|/, "\001", l); n = split(l, p, "\001")
      for (i = 1; i <= n; i++) if (p[i] ~ /[^ \t]/) emite(p[i], p[i])
    }
    BEGIN { d = 0; q[0] = ""; seg[0] = ""; nu[0] = ""; tipo[0] = ""; cap[0] = 0; hi = 0; nh = 0; fundo = 0; nl = 0; guarda = 0; tudo_sai = 0 }
    { todo[++nl] = $0
      if (hi) { corpo($0); next }
      varre($0)
      if (nh && q[d] != "s" && q[d] != "d" && q[d] != "a") { hi = 1; abre(1) } }
    END {
      if (hi) { if (hmodo[hi] == "s") fecha(); while (d > hn[hi]) desempilha() }
      if (d == 0 && q[0] == "") { print "Z"; exit }
      print "X"; d = 0; q[0] = ""; seg[0] = ""; nu[0] = ""; cap[0] = 0; tipo[0] = ""; fundo = 6
      for (i = 1; i <= nl; i++) antigo(todo[i])
      print "Z"
    }
  ' 2>/dev/null)"
  # Sem o Z do fim o awk desta máquina não rodou o leitor: pergunta, em vez de deixar passar calado.
  case "$cmds" in ''|*$'\nZ') ;; *) ask "[cuidado] não consegui ler o comando (o awk falhou), e ele cita .env, rm, rede ou gh repo delete. Confirme." ;; esac
  cmds="${cmds%$'\nZ'}"
  case "$cmds" in *$'\nX\n'*) cmds="${cmds##*$'\nX\n'}" ;; esac
fi

# rm recursivo (0.48.0): o `acceptEdits` aprova `rm` dentro do projeto sem perguntar, e o
# git não é undo de pasta ignorada — `rm -rf outputs` apagava mídia fora do git calado. Só
# passa sem pergunta quando TODO alvo é pasta descartável (regenerável) ou temporária.
# Vale para `rm -r` e para `Remove-Item -Recurse` (e os aliases ri/del/rd/rmdir/erase).
alvo_descartavel() {
  local a; a="$(desaspa "$1")"
  case "/$a/" in */../*) return 1 ;; esac
  case "$a" in /tmp/*|/private/tmp/*|/var/folders/*|'$TMPDIR'*|'${TMPDIR'*) return 0 ;; esac
  if [ "$tem_mktemp" = 1 ]; then case "$a" in '$'*) return 0 ;; esac; fi
  a="${a%/\*}"; a="${a%\\\*}"; a="${a%/}"; a="${a%\\}"
  local b="${a##*/}"; b="${b##*\\}"
  case "$b" in
    node_modules|.next|dist|build|out|coverage|.turbo|.cache|.parcel-cache|__pycache__|.pytest_cache|tmp|.venv) return 0 ;;
    tmp[-_]*|temp|temp[-_]*) return 0 ;;
  esac
  # Pasta de dentro de uma que só guarda coisa gerada (`.next/types`, `node_modules/.cache/x`).
  case "/${a//\\//}/" in */node_modules/*|*/.next/*|*/.turbo/*|*/.parcel-cache/*|*/__pycache__/*|*/.pytest_cache/*|*/.venv/*) return 0 ;; esac
  return 1
}
tem_mktemp=0; [[ $c_hd == *mktemp* ]] && tem_mktemp=1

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
    # Worktree irmão, fora da pasta do clone, é o mesmo projeto (apagar a raiz dele ainda pergunta).
    while IFS= read -r top; do case "$top" in 'worktree '*) RAIZES="$RAIZES"$'\n'"$(norm_caminho "${top#worktree }")" ;; esac
    done <<< "$(git -C "$cwd" worktree list --porcelain 2>/dev/null)"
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
  # No Git Bash o /tmp é montado pelo nome curto (RUNNER~1), e o `..` resolvido volta com o longo.
  if [ -n "${WINDIR:-}${MSYSTEM:-}" ]; then
    t="$(norm_caminho "$(CDPATH="" cd -P -- /tmp 2>/dev/null && pwd)")"
    case "$t" in ''|/|"$h") ;; *) case "$a" in "$t"/*) return 0 ;; esac ;; esac
  fi
  return 1
}
# Caminho absoluto sem `..`: cada pasta que existe é resolvida (link incluído) antes de subir.
sem_pontos() {
  local resto="$1/" atual="" p
  while [ -n "$resto" ]; do
    p="${resto%%/*}"; resto="${resto#*/}"
    case "$p" in
      ''|.) ;;
      ..) atual="${atual%/*}" ;;
      *) if [ -d "$atual/$p" ]; then atual="$(CDPATH="" cd -P -- "$atual/$p" 2>/dev/null && pwd)" || return 1; [ "$atual" = / ] && atual=""
         else atual="$atual/$p"; fi ;;
    esac
  done
  printf '%s' "${atual:-/}"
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
  case "/$a/" in */../*) case "$a" in /*) a="$(sem_pontos "$a")" || return 0 ;; *) return 0 ;; esac ;; esac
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
        \\[[:space:]]*) t="$t "; s="${s#??}" ;;
        \\*) t="$t\\"; s="${s#?}" ;;
        *) pedaco="${s%%[[:space:]\"\'\\]*}"; t="$t$pedaco"; s="${s#"$pedaco"}" ;;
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
  case "$w" in
    # `xargs rm -rf < lista`: os alvos vêm do arquivo, e fora do modo isso segue perguntando.
    '<'*) if [ "$so_grave" = 1 ]; then [ "$w" = '<' ] && pula=1; return 0; fi ;;
    '>'|'>>'|[0-9]'>'|[0-9]'>>'|'&>') pula=1; return 0 ;;
    '>'*|[0-9]'>'*|'&>'*|'{}'|'+'|'\'|'\;') return 0 ;;
  esac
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
# find <raízes> … -exec rm -r: o alvo é o que o filtro acha DENTRO das raízes. Quando todo -name é
# pasta descartável (`-name node_modules`), passa em qualquer lugar.
acha_ruim() {
  local w pega="" ini=1 nomes=0 ok=1 raizes="" r
  while IFS= read -r w; do
    if [ -n "$pega" ]; then pega=""; nomes=1; alvo_descartavel "$w" || ok=0; continue; fi
    case "$w" in
      find|*/find|'') ;;
      -name|-iname) pega=1; ini=0 ;;
      -[LHPxsdEX]) ;;
      -*|'('|'!'|'\('|'\!') ini=0 ;;
      *) [ "$ini" = 1 ] && raizes="$raizes$w"$'\n' ;;
    esac
  done <<< "$(tokens "$1")"
  [ "$nomes$ok" = 11 ] && return 0
  while IFS= read -r r; do
    alvo_descartavel "$r" && continue
    alvo_fora_do_projeto "${r%/}/_" && { ruim="$r"; return 0; }
  done <<< "${raizes:-.}"
}
if [ "$so_grave" = 1 ]; then
  pilha=()
  while IFS= read -r lin; do
    ruim=""
    case "$lin" in
      '('|S) pilha+=("$rm_here"); [ "$lin" = S ] && rm_here=""; continue ;;
      ')') n=${#pilha[@]}; [ "$n" -gt 0 ] && { rm_here="${pilha[$((n-1))]}"; unset "pilha[$((n-1))]"; }; continue ;;
      D*) rm_here="$(segue_cd "${lin:2}" "$rm_here")"; continue ;;
      F*) acha_ruim "${lin:2}" ;;
      R*|P*)
        ps=0; [ "${lin:0:1}" = P ] && ps=1
        pula=0; fim_opcoes=0; alvos=0
        while IFS= read -r w; do
          [ -n "$w" ] || continue
          rm_passo "$w" || break
        done <<< "$(tokens "${lin:2}")" ;;
      *) continue ;;
    esac
    [ -n "$ruim" ] && ask "[cuidado] apagar pasta inteira (rm -r / Remove-Item -Recurse) fora do projeto, o projeto inteiro ou o .git dele: $ruim. Aí não tem git que devolva. Confirme o alvo."
  done <<< "$cmds"
fi
# Pré-filtro sem processo: sem um dos comandos de apagar, o laço nem abre.
shopt -s nocasematch
if [ "$so_grave" = 0 ] && [[ $c_hd =~ (^|[^A-Za-z0-9_-])(rm|remove-item|ri|del|erase|rd|rmdir)([[:space:]]|$) ]]; then
shopt -u nocasematch
while IFS= read -r seg; do
  [ -z "$seg" ] && continue
  case "$seg" in *[![:space:]]*) ;; *) continue ;; esac
  printf '%s' "$seg" | grep -qE '^[[:space:]]*trap[[:space:]]' && continue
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
  for w in $resto; do rm_passo "$w" || break; done
  if [ -n "$ruim" ]; then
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
  # TRUNCATE conta com a tabela depois dele, ou no fim da linha (a tabela vem na seguinte). Nome de
  # privilégio (`has_table_privilege(r,'t','TRUNCATE')`, `GRANT TRUNCATE ON`) e padrão de grep não.
  printf '%s\n' "$c_exec" | LC_ALL=C awk '
    { l = tolower($0); gsub(/truncate[ \t]+(on|to|from|and|or|is|in|as)[^a-z0-9_]/, " ", l) }
    l ~ /(^|[^a-z0-9_])drop[ \t]+(table|database|schema)([^a-z0-9_]|$)/ { a = 1 }
    l ~ /(^|[^a-z0-9_])truncate[ \t]+["\\$`a-z_]/ || l ~ /(^|[^a-z0-9_])truncate[ \t]*$/ { a = 1 }
    END { exit !a }' \
    && ask "[cuidado] SQL destrutivo (DROP/TRUNCATE) sendo EXECUTADO. É produção? Confirme."
  # DDL também (do kit do time): CREATE/ALTER TABLE direto no banco muda o schema de quem
  # usa o banco, e em produção não tem desfazer simples.
  [ "$so_grave" = 0 ] && printf '%s' "$c_exec" | grep -qiE '\b(CREATE|ALTER)[[:space:]]+TABLE\b' \
    && ask "[cuidado] DDL (CREATE/ALTER TABLE) direto no banco. É produção? Confirme."
fi

# gh repo delete: fora do modo sem perguntas é da regra `ask` do template (e o hook não
# pergunta de novo). No modo, as regras de comando saíram, e apagar o repositório no GitHub
# não tem volta: o hook assume. Só em posição de comando, sem o corpo de heredoc.
if [ "$sem_perg" = 1 ] && [[ $c == *repo*delete* ]] \
   && printf '%s\n' "$segs" "$cmds" | grep -qE '^(G-|[[:space:]]*((sudo|command|rtk)[[:space:]]+)*)gh[[:space:]]+repo[[:space:]]+delete([[:space:]]|$)'; then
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
#
# Auditoria de 13/12/2026 (SEC-deny-env-caminho-absoluto): a deny do settings pega `cat .env`
# e deixa passar `/bin/cat .env` e `/usr/bin/grep X .env`, e no modo sem perguntas este bloco
# estava desligado. Agora ele roda nos dois modos: no sem perguntas, o que sobra depois das
# isenções é negado (deny) em vez de perguntado. Isentos também o env-tem-chave.sh (a receita
# que a própria mensagem ensina, que perguntava) e as formas já isentas por caminho absoluto
# (`/usr/bin/grep -c`, `/bin/ls`, `/usr/bin/test`).
fonte="$segs"; [ "$so_grave" = 1 ] && fonte="$cmds"
if [[ $fonte =~ $SEGREDO ]]; then
while IFS= read -r seg; do
  [ -z "$seg" ] && continue
  if [ "$so_grave" = 1 ]; then
    # Cv é saída capturada em variável: carrega o segredo sem mostrar (o meio-termo ali embaixo).
    case "$seg" in C-*) limpo="${seg:2}" ;; *) continue ;; esac
    # `.env` entre aspas que não é caminho não conta (0.120.1): filtro do jq, padrão do grep, mensagem de
    # commit. O leitor de comandos já devolveu o texto sem essas aspas.
    solto="${limpo#*$'\037'}"; limpo="${limpo%%$'\037'*}"
    [[ $limpo =~ $SEGREDO ]] || continue
    if [[ $limpo =~ ^([^[:space:]]*/)?find[[:space:]] ]]; then
      # find só lista nomes; o -exec de um leitor é que traz o conteúdo.
      [[ $limpo =~ -(exec|execdir|ok|okdir)[[:space:]]+([^[:space:]]*/)?(cat|head|tail|less|more|sed|awk|cut|strings|jq|grep|rg)[[:space:]] ]] || continue
      [[ $limpo =~ (grep|rg)[[:space:]]+(-[^[:space:]]*[[:space:]]+)*-[a-zA-Z]*[cqlL] ]] && continue
    elif ! [[ $solto =~ $SEGREDO ]]; then
      # Só sobra código entre aspas: `python3 -c "print(open('.env').read())"` lê igual ao cat. O que só
      # cita ".env" ou só o carrega (dotenv) não.
      [[ $limpo =~ ^([^[:space:]]*/)?(python[0-9.]*|node|ruby|perl|php|bun|deno)[[:space:]] && $limpo != *dotenv* ]] || continue
      ENV_LIDO='\.env(\.[A-Za-z0-9_-]+)*($|[^A-Za-z0-9_.-])'
      [[ $limpo =~ (open|read|load|Path|File|slurp|cat)[A-Za-z_.]*[^A-Za-z].*$ENV_LIDO || $limpo =~ $ENV_LIDO[^\;]*(open|read) ]] || continue
    fi
  else
    limpo=$(printf '%s' "$seg" | sed -E 's/\.env(\.[A-Za-z0-9_-]+)*\.(example|sample|template|1password)//g; s/(process|import\\?\.meta|Deno)\\?\.env//g; s/>>?[[:space:]]*[^[:space:]]+//g')
    printf '%s' "$limpo" | grep -qE "$SEGREDO" || continue
  fi
  # No modo sem perguntas, comando de rede com .env fica com o bloco de rede lá embaixo (que
  # pergunta se a credencial vai para terceiro e cala na cópia local e no --exclude).
  [ "$so_grave" = 1 ] && [[ $limpo =~ (^|[^A-Za-z0-9_])(curl|wget|ncat|nc|scp|rsync)([^A-Za-z0-9_]|$) ]] && continue
  [[ $limpo =~ ^[[:space:]]*((bash|sh)[[:space:]]+)?[\"\']?[^[:space:]]*env-tem-chave\.sh[\"\']?([[:space:]]|$) ]] && continue
  # Meio-termo (decisão do Ruan na F4 do núcleo único): quem só CARREGA o segredo no ambiente,
  # sem ele chegar ao contexto, passa. `source`/`.`, `--env-file`, a captura numa variável
  # (`export X=$(grep ^X= .env | cut …)`) e `env $(cat x.env) cmd`. O que imprime ou manda
  # continua perguntando: `echo $(cat .env)`, `cat`, `grep` sem -c, rede com credencial.
  [[ $limpo =~ ^[[:space:]]*(source|\.)[[:space:]] ]] && continue
  [[ $limpo == *--env-file* ]] && continue
  [[ $limpo =~ ^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=\$\( ]] && continue
  [[ $limpo =~ ^[[:space:]]*env[[:space:]]+\$\( ]] && continue
  # Operação de arquivo (copiar, mover, apagar, ligar) não imprime o conteúdo.
  [[ $limpo =~ ^[[:space:]]*(cp|mv|rm|ln|install|unlink)[[:space:]] ]] && continue
  case "$limpo" in *'$('*|*'`'*) ;; *)
    printf '%s' "$limpo" | grep -qE '^[[:space:]]*([^[:space:]]*/)?(grep|rg)[[:space:]]+(.*[[:space:]])?-[a-zA-Z]*[cqlL][a-zA-Z]*([[:space:]]|$)' && continue
    printf '%s' "$limpo" | grep -qE '^[[:space:]]*(/[^[:space:]]*/(test|\[|ls|stat)|test|\[|\[\[|ls|stat|echo|printf|touch|chmod|open|basename|dirname|realpath|readlink|file|wc|cmp[[:space:]]+-s|git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?(check-ignore|ls-files|commit|rm[[:space:]]+--cached)|gh[[:space:]]+(pr|issue)[[:space:]]+(create|comment|edit))([[:space:]]|$)' && continue
    printf '%s' "$limpo" | grep -qiE '^[[:space:]]*test-path([[:space:]]|$)' && continue
  ;; esac
  if [ "$so_grave" = 1 ]; then
    nega "[segredo] o comando lê um arquivo .env e traria a credencial pro contexto. Pra saber só se a chave existe, sem ver o valor: bash \"$ETC\" arquivo CHAVE1 CHAVE2. Pra um script usar a chave: set -a; . arquivo; set +a; e o script lê do ambiente."
  fi
  ask "[cuidado] o comando cita um arquivo .env e pode trazer a credencial pro contexto ou mandá-la pra fora. Pra saber só se a chave existe, sem ver o valor: bash \"$ETC\" arquivo CHAVE"
done <<< "$fonte"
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
  # Modo sem perguntas (22/11/2026): só o comando de rede em posição de comando, ou o que um
  # lançador roda (bash -c, eval, xargs, ssh, sudo, env…). São os eventos N do leitor de comandos.
  net_seg="$(printf '%s\n' "$cmds" | sed -n 's/^N-//p')"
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
      # Arquivo de configuração e chave com que o scp/rsync se conecta não são o que ele manda.
      /^scp[[:space:]]/ s/[[:space:]]-[A-Za-z0-9]*[Fio][[:space:]]+[^[:space:]]+//g
      /^rsync[[:space:]]/ s/[[:space:]](-[A-Za-z0-9]*e[[:space:]]*|--rsh[= ])("[^"]*"|'"'"'[^'"'"']*'"'"')//g')
fi
if [ -n "$net_seg" ] \
   && printf '%s' "$net_seg" | grep -qiE '(\.env\b|\.env\.|id_rsa|id_ed25519|\.ssh/|SERVICE_ROLE|SERVICE_KEY|ANTHROPIC_API_KEY)' \
   && ! printf '%s' "$net_seg" | grep -qiE '\.env\.(example|sample|template)' \
   && ! printf '%s' "$net_seg" | grep -qiE '(supabase\.(co|com)|SUPABASE_URL|api\.github\.com|githubusercontent|api\.anthropic\.com|/rest/v1/|/auth/v1/|/functions/v1/|n8n|localhost|127\.0\.0\.1)'; then
  ask "[cuidado] comando de rede junto com arquivo/variável de credencial: isso pode estar MANDANDO segredo pra fora. Confirme o destino."
fi
exit 0
