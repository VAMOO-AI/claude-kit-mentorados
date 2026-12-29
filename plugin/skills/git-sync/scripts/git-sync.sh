#!/usr/bin/env bash
# git-sync.sh — fetch + report + optional ff-only sync of main clone + worktrees.
# Safe by default. Never force-push, never commit, never hard-reset.
# Sync target per checkout: the branch's own upstream (@{u}) when it exists,
# otherwise origin/<default>.
set -euo pipefail

STATUS_ONLY=0
NO_PR=0
NO_GH=0            # --no-gh ou `git config git-sync.noGh true`: o gh nunca é chamado
CLEANUP_DRY=0
CLEANUP_APPLY=0
DEFAULT_BRANCH=""
CWD=""
TEAM=-1          # -1 auto | 0 off | 1 on
TEAM_SINCE_DAYS=14
VOLTAR_MAIN=0      # --voltar-main: devolve o checkout à default no fim (opt-in)

usage() {
  cat <<'EOF'
Usage: git-sync.sh [options]

  (default)           fetch --prune, report, ff-only eligible checkouts
  --status-only       fetch + report only (no HEAD moves)
  --no-pr             skip gh pr list
  --no-gh             nunca chama o gh (PR e prova de merge pela API REST, com o
                      token que `git config git-sync.tokenVar` nomeia); o mesmo
                      que `git config git-sync.noGh true` no repo
  --team              force team mode (shared repo: who changed what, PR detail,
                      conflict risk vs origin/default)
  --no-team           force team mode off (default is auto-detect: >=2 authors
                      in origin/<default> over the last 30 days)
  --since DAYS        activity window for team mode (default 14)
  --voltar-main       no fim, devolve o checkout deste clone à branch default
                      (ff-only; aborta em dirty, detached, rebase/merge em
                      andamento, worktree locked ou default divergente)
  --cleanup-dry-run   list gone branches / removable worktree candidates /
                      remote-only branches of yours (prints the delete command)
  --cleanup-apply     delete gone branches provadas (-d; -D só com PR merged cujo
                      head é o tip ou o contém, pelo gh ou pela API) + remove worktrees clean,
                      mergeados e sem ignorado de valor (nunca --force; lock de
                      sessão morta é destravado; worktree que é cwd de processo
                      vivo fica). Remoto nunca é apagado.
  --default-branch B  override default branch (else origin/HEAD, main, master)
  --cwd PATH          run from PATH
  -h, --help          this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --status-only) STATUS_ONLY=1; shift ;;
    --no-pr) NO_PR=1; shift ;;
    --no-gh) NO_GH=1; shift ;;
    --team) TEAM=1; shift ;;
    --no-team) TEAM=0; shift ;;
    --voltar-main) VOLTAR_MAIN=1; shift ;;
    --since) TEAM_SINCE_DAYS="${2:-14}"; shift 2 ;;
    --cleanup-dry-run) CLEANUP_DRY=1; shift ;;
    --cleanup-apply) CLEANUP_APPLY=1; CLEANUP_DRY=1; shift ;;
    --default-branch) DEFAULT_BRANCH="${2:-}"; shift 2 ;;
    --cwd) CWD="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

case "$TEAM_SINCE_DAYS" in
  ''|*[!0-9]*) echo "ERROR: --since espera um número de dias (recebi '$TEAM_SINCE_DAYS')" >&2; exit 2 ;;
esac

if [[ -n "$CWD" ]]; then
  cd "$CWD"
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "ERROR: not a git repository ($(pwd))"
  exit 1
fi

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
COMMON="$(git rev-parse --git-common-dir)"
if [[ "$COMMON" != /* ]]; then
  COMMON="$ROOT/$COMMON"
fi
COMMON="$(cd "$COMMON" && pwd)"
[[ "$(git config --get --type=bool git-sync.noGh 2>/dev/null || true)" == "true" ]] && NO_GH=1

# Sem `gh repo set-default`, o gh escolhe o repo base pelo NOME do remote e prefere
# `upstream` a `origin`. Em 07/10/2026, no linkbio-vamoo (upstream = o template, push
# DISABLE), todo gh deste script consultou o template: "nenhum PR aberto" com o #15 aberto,
# mergeados do template e o cleanup casando branch com PR do outro repo. O GH_REPO
# exportado aqui, antes do primeiro gh, vale para todas as chamadas — inclusive a sondagem
# de contas, que senão aprovaria a conta ativa por ela enxergar o template público.
# Exceção: `gh repo view` sem argumento ignora o GH_REPO (gh 2.102) — toda sondagem passa
# ${GH_REPO:+"$GH_REPO"} explícito.
# Precedência: GH_REPO do ambiente > `git config git-sync.repo dono/nome` > slug do origin.
# Origin fora do github.com dá slug vazio: nada é exportado e o gh resolve como sempre.
REPO_SLUG="${GH_REPO:-}"
[[ -n "$REPO_SLUG" ]] || REPO_SLUG="$(git config --get git-sync.repo 2>/dev/null || true)"
[[ -n "$REPO_SLUG" ]] || REPO_SLUG="$(git remote get-url origin 2>/dev/null \
  | sed -nE 's#^.*github\.com[:/]([^/]+/[^/]+)$#\1#p' | sed 's/\.git$//' || true)"
if [[ -z "${GH_REPO:-}" && -n "$REPO_SLUG" ]]; then
  export GH_REPO="$REPO_SLUG"
fi

hr() { printf '%s\n' "------------------------------------------------------------"; }

echo "## git-sync"
echo "cwd:      $(pwd)"
echo "root:     $ROOT"
echo "git-dir:  $COMMON"
echo "remote:   $(git remote get-url origin 2>/dev/null || echo '(no origin)')"
echo "time:     $(date -u +%Y-%m-%dT%H:%M:%SZ)"
hr

echo "### fetch --prune origin"
FETCH_OK=1
if ! git fetch --prune origin 2>&1; then
  FETCH_OK=0
  echo "WARN: fetch failed — continuing with last-known remote refs"
fi
# Refspec estreito (clone --single-branch, ou fetch só da main): o fetch não traz as outras
# branches e o --prune não limpa as cópias delas. origin/<b> local pode ser uma branch que o
# GitHub apagou há semanas, e o relatório mandava `git push origin --delete` numa ref que não
# existe (25/11/2026, no clone do kit). Com refspec estreito, a lista viva vem do ls-remote.
REFSPEC_TODAS=0
git config --get-all remote.origin.fetch 2>/dev/null | grep -qxF '+refs/heads/*:refs/remotes/origin/*' && REFSPEC_TODAS=1
VIVAS=""; VIVAS_OK=1
if [[ "$REFSPEC_TODAS" -eq 0 ]]; then
  VIVAS="$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads origin 2>/dev/null | sed -n 's#^[0-9a-f]*[[:space:]]*refs/heads/##p')" || VIVAS_OK=0
  [[ "$FETCH_OK" -eq 1 ]] || VIVAS_OK=0
  echo "refspec:  $(git config --get-all remote.origin.fetch 2>/dev/null | tr '\n' ' ')— o fetch não atualiza as outras origin/*; a lista de branches vivas vem do ls-remote$([[ "$VIVAS_OK" -eq 1 ]] || printf ' (falhou: nenhuma confirmada)')"
fi
# 0 = existe no GitHub (ou o refspec mantém a cópia em dia) · 1 = cópia local velha · 2 = não deu para conferir
remota_viva() {
  [[ "$REFSPEC_TODAS" -eq 1 ]] && return 0
  [[ "$VIVAS_OK" -eq 1 ]] || return 2
  printf '%s\n' "$VIVAS" | grep -qxF -- "$1" && return 0
  return 1
}
hr

# Precedência: --default-branch > git config git-sync.defaultBranch > origin/HEAD > main/master.
#
# A default do GitHub nem sempre é onde o trabalho entra. No kit, o origin/HEAD é o `stable`,
# o canal que o marketplace do mentorado segue e que só anda por promoção, e todo PR vai para a
# `main`. Medido contra o stable, o relatório errava tudo: branch mergeada na main saía "não
# mergeado em origin/stable", branch atrás da main não avisava e o --voltar-main levava o clone
# para o canal. Com o origin/HEAD = X ancestral de origin/main (ou master), a base passa a ser a
# main e X vira CANAL: protegido como a default (nunca candidato a cleanup nem a --delete,
# nunca "atrás de origin/main"). X à frente da main (git flow, develop) continua a default.
# atalho: "canal" = ancestral da main no momento do fetch; se o stable um dia divergir, a base volta a ser ele, e o cabeçalho mostra o motivo; rever se aparecer repo com canal que diverge de propósito
CANAL_BRANCH=""
DEFAULT_NOTA=""
[[ -n "$DEFAULT_BRANCH" ]] || DEFAULT_BRANCH="$(git config --get git-sync.defaultBranch 2>/dev/null || true)"
if [[ -z "$DEFAULT_BRANCH" ]]; then
  DEFAULT_BRANCH="$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@' || true)"
  if [[ -n "$DEFAULT_BRANCH" ]]; then
    for _w in main master; do
      [[ "$DEFAULT_BRANCH" == "$_w" ]] && break
      if git rev-parse --verify -q "refs/remotes/origin/$_w" >/dev/null 2>&1 \
         && git merge-base --is-ancestor "origin/$DEFAULT_BRANCH" "origin/$_w" 2>/dev/null; then
        CANAL_BRANCH="$DEFAULT_BRANCH"; DEFAULT_BRANCH="$_w"
        DEFAULT_NOTA=" — origin/HEAD = $CANAL_BRANCH, ancestral de origin/$_w: o trabalho entra na $_w e $CANAL_BRANCH fica protegida (outra base: git config git-sync.defaultBranch <branch>)"
        break
      fi
    done
    unset _w
  fi
fi
# base ou canal: as duas ficam fora de cleanup, de --delete e do aviso "atrás de"
eh_base_ou_canal() { [[ "$1" == "$DEFAULT_BRANCH" || ( -n "$CANAL_BRANCH" && "$1" == "$CANAL_BRANCH" ) ]]; }
if [[ -z "$DEFAULT_BRANCH" ]]; then
  if git rev-parse --verify origin/main >/dev/null 2>&1; then
    DEFAULT_BRANCH=main
  elif git rev-parse --verify origin/master >/dev/null 2>&1; then
    DEFAULT_BRANCH=master
  else
    DEFAULT_BRANCH=main
  fi
fi
ORIGIN_DEFAULT="origin/$DEFAULT_BRANCH"
if ! git rev-parse --verify "$ORIGIN_DEFAULT" >/dev/null 2>&1; then
  echo "ERROR: missing $ORIGIN_DEFAULT after fetch"
  exit 1
fi
DEFAULT_SHA="$(git rev-parse --short "$ORIGIN_DEFAULT")"
echo "default:  $DEFAULT_BRANCH ($DEFAULT_SHA = $ORIGIN_DEFAULT)$DEFAULT_NOTA"

# Team auto-detect: >=2 autores distintos em origin/<default> nos últimos 30 dias.
# Conta por NOME, não por e-mail: uma pessoa só que commita ora do e-mail pessoal, ora do
# noreply do GitHub, não é um time. A lista impressa no modo time continua com o e-mail.
TEAM_AUTHORS="$(git log "$ORIGIN_DEFAULT" --since='30 days ago' --format='%an <%ae>' 2>/dev/null | sort -u || true)"
TEAM_AUTHOR_N="$(git log "$ORIGIN_DEFAULT" --since='30 days ago' --format='%an' 2>/dev/null | sort -u | grep -c . || true)"
TEAM_AUTHOR_N="${TEAM_AUTHOR_N:-0}"
if [[ "$TEAM" -eq -1 ]]; then
  if [[ "$TEAM_AUTHOR_N" -ge 2 ]]; then TEAM=1; else TEAM=0; fi
  echo "team:     $([[ $TEAM -eq 1 ]] && echo 'ON (auto)' || echo 'off (auto)') — $TEAM_AUTHOR_N autor(es) em $ORIGIN_DEFAULT nos últimos 30d"
else
  echo "team:     $([[ $TEAM -eq 1 ]] && echo 'ON (forçado)' || echo 'off (forçado)')"
fi
hr

# Collect worktree paths (absolute) — bash 3.2 compatible (no mapfile).
# First entry is always the main worktree.
WT_PATHS=()
while IFS= read -r _wt; do
  [[ -n "$_wt" ]] && WT_PATHS+=("$_wt")
done < <(git worktree list --porcelain | awk '/^worktree /{print substr($0,10)}')
if [[ ${#WT_PATHS[@]} -eq 0 ]]; then
  WT_PATHS=("$ROOT")
fi
MAIN_WT="${WT_PATHS[0]}"

# Locked worktrees — single porcelain pass.
# Guardamos "path<TAB>motivo" porque o lock do Claude traz o pid da sessão que travou:
# quando esse processo morre o lock fica pra trás e imunizaria o worktree pra sempre.
LOCKED_INFO="$(git worktree list --porcelain \
  | awk '/^worktree /{p=substr($0,10)} /^locked/{r=(length($0)>6)?substr($0,8):""; print p "\t" r}')"
is_locked() { printf '%s\n' "$LOCKED_INFO" | cut -f1 | grep -qxF "$1"; }
lock_reason() { printf '%s\n' "$LOCKED_INFO" | awk -F'\t' -v w="$1" '$1==w{print $2; exit}'; }

# Lock morto = tem "pid N" no motivo e o processo N não existe mais.
# Sem pid extraível assumimos vivo (conservador: nunca destrave lock de terceiro).
lock_is_stale() {
  local _r _pid
  _r="$(lock_reason "$1")"
  _pid="$(printf '%s' "$_r" | sed -n -E 's/.*[Pp]id[[:space:]]+([0-9]+).*/\1/p')"
  [[ -n "$_pid" ]] || return 1
  kill -0 "$_pid" 2>/dev/null && return 1
  STALE_PID="$_pid"
  return 0
}

# Quem está dentro de cada worktree. O app desktop não trava o worktree da sessão, então o
# "não locked" não protege: em 20/10/2026 o dry-run marcou como CANDIDATO o worktree onde uma
# sessão rodava. Uma foto só, de todos os processos: no Linux o /proc (um find), no macOS um
# `lsof -d cwd` global (~0,1-0,3 s; o `+D` por worktree custa uma varredura por candidato).
# Sem nenhum dos dois, CWD_OK fica 0 e todo worktree fica (fail-safe). O exit do lsof não
# decide nada: no Mac ele sai 1 com aviso de stat e saída válida, e o find do /proc sai 1 com
# pid de outro usuário ou que morreu no meio — sob `set -eo pipefail` isso matava o script.
# atalho: foto única por execução, tirada antes da lista; revisitar se o apply passar a demorar
CWD_INFO=""; CWD_OK=0; CWD_PROC=""
coleta_cwds() {
  local _proc="${GIT_SYNC_PROC_DIR:-/proc}" _lsof="${GIT_SYNC_LSOF:-lsof}"
  if [[ -r "$_proc/self/cwd" || -L "$_proc/self/cwd" ]]; then
    CWD_INFO="$(find "$_proc" -mindepth 2 -maxdepth 2 -name cwd -printf '%h\t%l\n' 2>/dev/null \
      | awk -F'\t' '$2!=""{c=""; f=$1 "/comm"; if ((getline c < f) <= 0) c=""; close(f); print $2 "\t" c}' || true)"
  elif command -v "$_lsof" >/dev/null 2>&1; then
    CWD_INFO="$("$_lsof" -w +c 0 -d cwd -Fpcn 2>/dev/null \
      | awk '/^p/{c=""} /^c/{c=substr($0,2)} /^n/{print substr($0,2) "\t" c}' || true)"
  fi
  [[ -n "$CWD_INFO" ]] && CWD_OK=1
  return 0
}
# Caminho físico dos dois lados (no Mac o TMPDIR é symlink para /private/var) e fronteira de
# barra no prefixo: o processo em wt-ab/src não pode segurar o wt-a.
cwd_vivo() {   # <worktree> → CWD_PROC = nome do processo
  local _fis
  _fis="$(cd "$1" 2>/dev/null && pwd -P)" || _fis="$1"
  CWD_PROC="$(printf '%s\n' "$CWD_INFO" | awk -F'\t' -v w="$_fis" \
    '$1==w || index($1, w "/")==1 {print ($2=="" ? "?" : $2); exit}')"
  [[ -n "$CWD_PROC" ]]
}

# Branch recém-criada de origin/main é ancestral trivial dele: sem esta checagem o
# is-ancestor chama de "mergeado" o worktree limpo de uma sessão que acabou de abrir, e
# sessão do app desktop não trava o worktree. Mesma regra do plugin/scripts/worktree-gc.sh.
# Sem commit próprio = tip não passou do ponto de criação da branch, ou é o tip de
# $ORIGIN_DEFAULT, ou é commit da linha first-parent dele.
sem_commit_proprio() {   # <tip> [branch]
  local tip="$1" br="${2:-}" criacao ultimo
  [[ -n "$tip" ]] || return 1
  if [[ -n "$br" ]]; then
    criacao="$(git reflog show --format='%H %gs' "refs/heads/$br" 2>/dev/null | tail -n 1)"
    if [[ "$criacao" == *" branch: Created from "* ]] \
       && [[ "$(git rev-list --count "${criacao%% *}..$tip" 2>/dev/null)" == 0 ]]; then
      return 0
    fi
  fi
  # atalho: branch mergeada por fast-forward na main nunca é candidata (parece base puxada); rever se o time mergear por ff fora do PR
  [[ "$tip" == "$(git rev-parse --verify -q "$ORIGIN_DEFAULT")" ]] && return 0
  ultimo="$(git rev-list --first-parent "$ORIGIN_DEFAULT" "^$tip" 2>/dev/null | tail -n 1)"
  [[ -n "$ultimo" && "$(git rev-parse --verify -q "$ultimo^1")" == "$tip" ]]
}

# Cache e build que qualquer instalação ou build recria. Casa por segmento de caminho, para
# apps/web/node_modules/ valer igual a node_modules/. Lista fechada: o que não está aqui é
# trabalho até prova em contrário. Fora de propósito: *.log (log de sessão pode ser a prova
# de um incidente, e nenhum build o recria) e out/ (ferramenta de render, como o Remotion,
# grava ali o arquivo final). A mesma lista do plugin/scripts/worktree-gc.sh.
eh_regeneravel() {   # <caminho relativo; diretório termina em />
  case "/$1" in
    */node_modules/*|*/.next/*|*/dist/*|*/build/*|*/.turbo/*|*/.cache/*|*/coverage/*) return 0 ;;
    */__pycache__/*|*.pyc|*/.pytest_cache/*|*/.mypy_cache/*|*/.ruff_cache/*|*/.venv/*) return 0 ;;  # .venv: só diretório
    */.DS_Store|*/.vercel/*|*/target/*|*/.gradle/*) return 0 ;;
    */.parcel-cache/*|*/.svelte-kit/*|*/.nuxt/*|*/.expo/*|*.tsbuildinfo) return 0 ;;
  esac
  return 1
}

# Ignorado não aparece no `status --porcelain`, e o `git worktree remove` sem --force o apaga
# sem recusar: até 28/09/2026 só env era conferido, e um outputs/video.mp4 sumia com o
# worktree "limpo". Lista os ignorados no nível em que o padrão casa (`--ignored=matching`:
# node_modules/ sai inteiro, sem os pais não ignorados que o `ls-files --directory` mistura):
#   - ENV_DIF: .env*, .npmrc, bunfig.toml e .bunfig.toml que diferem do clone principal ou
#     só existem no worktree;
#   - ENV_REPO: repositórios aninhados (um .git dentro do ignorado), que o remove apagaria
#     com .git e tudo;
#   - IGN_OUTROS: qualquer outro ignorado que não seja symlink (remover o link não apaga o
#     alvo) nem cache da lista acima — os primeiros IGN_MAX e a contagem.
# A trava da "Limpeza no fim" da skill worktrees e do plugin/scripts/worktree-gc.sh.
# Fail-closed.
IGN_MAX=5
ignorado_de_valor() {   # <worktree> — 0 = achou algum
  local wt="$1" e f r n=0
  ENV_DIF=""; ENV_REPO=""; IGN_OUTROS=""
  while IFS= read -r -d '' e; do
    [[ "$e" == '!! '* ]] || continue
    f="${e#!! }"
    [[ -L "$wt/${f%/}" ]] && continue
    eh_regeneravel "$f" && continue
    if [[ "$f" == */ ]]; then
      r="$(cd "$wt" && find "${f%/}" -name .git -prune 2>/dev/null | sed 's|\.git$||' | tr '\n' ' ')"
      r="${r% }"
      if [[ -n "$r" ]]; then ENV_REPO="${ENV_REPO:+$ENV_REPO }$r"; continue; fi
    else
      case "${f##*/}" in
        .env*|.npmrc|bunfig.toml|.bunfig.toml)
          cmp -s "$wt/$f" "$MAIN_WT/$f" || ENV_DIF="${ENV_DIF:+$ENV_DIF }$f"; continue ;;
      esac
    fi
    n=$((n+1)); [[ "$n" -le "$IGN_MAX" ]] && IGN_OUTROS="${IGN_OUTROS:+$IGN_OUTROS }$f"
  done < <(git -C "$wt" status --porcelain -z --ignored=matching --untracked-files=all 2>/dev/null)
  if [[ "$n" -gt 0 ]]; then
    [[ "$n" -gt "$IGN_MAX" ]] && IGN_OUTROS="$IGN_OUTROS (+$((n-IGN_MAX)))"
    if [[ "$n" -eq 1 ]]; then IGN_OUTROS="ignorado que o remove apagaria: $IGN_OUTROS"
    else IGN_OUTROS="$n ignorados que o remove apagaria: $IGN_OUTROS"; fi
  fi
  [[ -n "$ENV_DIF$ENV_REPO$IGN_OUTROS" ]]
}

UPDATED=()
SKIPPED=()
UNTRACKED_LINES=()
WARNINGS=()

is_dirty_tracked() {
  # returns 0 if there are tracked modifications (staged or unstaged), ignoring untracked
  local path="$1"
  git -C "$path" status --porcelain 2>/dev/null | grep -v '^??' | grep -q .
}

count_untracked() {
  local path="$1"
  git -C "$path" status --porcelain 2>/dev/null | grep -c '^??' || true
}

counts_vs() {
  # path ref -> "ahead behind" ("? ?" if not comparable)
  local out
  out="$(git -C "$1" rev-list --left-right --count "HEAD...$2" 2>/dev/null | tr '\t' ' ')" || out=""
  if [[ -n "$out" ]]; then printf '%s\n' "$out"; else printf '? ?\n'; fi
}

fmt_vs() {
  local a="$1" b="$2"
  if [[ "$a" == "?" || "$b" == "?" ]]; then echo "?"
  elif [[ "$a" == "0" && "$b" == "0" ]]; then echo "even"
  elif [[ "$b" == "0" ]]; then echo "ahead $a"
  elif [[ "$a" == "0" ]]; then echo "behind $b"
  else echo "diverged a$a/b$b"
  fi
}

echo "### checkouts"
printf '%-60s %-22s %-10s %-16s %-16s %-12s %s\n' "PATH" "BRANCH" "HEAD" "vs $ORIGIN_DEFAULT" "vs upstream" "DIRTY" "ACTION"
printf '%-60s %-22s %-10s %-16s %-16s %-12s %s\n' "----" "------" "----" "----------------" "-----------" "-----" "------"

for wt in "${WT_PATHS[@]}"; do
  [[ -d "$wt" ]] || continue
  branch="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
  head_s="$(git -C "$wt" rev-parse --short HEAD 2>/dev/null || echo '?')"

  read -r d_ahead d_behind <<<"$(counts_vs "$wt" "$ORIGIN_DEFAULT")"
  vs_def="$(fmt_vs "$d_ahead" "$d_behind")"

  upstream="$(git -C "$wt" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
  upstream_gone=0
  track="-"
  u_ahead="?"
  u_behind="?"
  if [[ -n "$upstream" ]] && ! git -C "$wt" rev-parse --verify --quiet "$upstream" >/dev/null 2>&1; then
    # upstream configurado mas a ref não existe mais (pruned) — branch gone
    upstream=""
    upstream_gone=1
    track="gone"
  fi
  if [[ -n "$upstream" ]]; then
    read -r u_ahead u_behind <<<"$(counts_vs "$wt" "$upstream")"
    track="$(fmt_vs "$u_ahead" "$u_behind")"
  fi

  dirty_flag="clean"
  ut_n="$(count_untracked "$wt")"
  if is_dirty_tracked "$wt"; then
    dirty_flag="DIRTY"
  elif [[ "${ut_n:-0}" -gt 0 ]]; then
    dirty_flag="${ut_n} untracked"
  fi

  locked=""
  if is_locked "$wt"; then
    locked=" locked"
  fi

  # Sync target: the branch's own upstream when it has one, else origin/default
  target="$ORIGIN_DEFAULT"
  t_ahead="$d_ahead"
  t_behind="$d_behind"
  if [[ -n "$upstream" && "$upstream" != "$ORIGIN_DEFAULT" ]]; then
    target="$upstream"
    t_ahead="$u_ahead"
    t_behind="$u_behind"
  fi

  action="none"
  if [[ "$STATUS_ONLY" -eq 1 ]]; then
    action="status-only"
  elif [[ "$branch" == "HEAD" ]]; then
    action="skip:detached"
    SKIPPED+=("$wt: detached HEAD — não movo HEAD solto")
  elif [[ "$dirty_flag" == "DIRTY" ]]; then
    action="skip:dirty"
    SKIPPED+=("$wt ($branch): dirty tracked changes")
  elif [[ "$upstream_gone" -eq 1 ]]; then
    # branch morta esperando cleanup — não mexer
    action="none (upstream gone — candidata a cleanup)"
  elif [[ "$t_ahead" == "?" || "$t_behind" == "?" ]]; then
    action="skip:no-compare"
    SKIPPED+=("$wt ($branch): sem base de comparação com $target")
  elif [[ "$t_ahead" == "0" && "$t_behind" == "0" ]]; then
    action="even"
  elif [[ "$t_behind" == "0" ]]; then
    # only local commits — nothing to pull; not a problem, don't list as skipped
    if [[ "$target" == "$ORIGIN_DEFAULT" && -z "$upstream" ]]; then
      action="none (ahead $t_ahead, sem upstream)"
    else
      action="none (ahead $t_ahead — push pendente)"
    fi
  elif [[ "$t_ahead" == "0" ]]; then
    old_sha="$head_s"
    merge_err=""
    if merge_err="$(git -C "$wt" merge --ff-only "$target" 2>&1 >/dev/null)"; then
      new_sha="$(git -C "$wt" rev-parse --short HEAD)"
      action="ff ${old_sha}→${new_sha} ($target)"
      UPDATED+=("$wt ($branch): $old_sha → $new_sha (de $target)")
      head_s="$new_sha"
      read -r d_ahead d_behind <<<"$(counts_vs "$wt" "$ORIGIN_DEFAULT")"
      vs_def="$(fmt_vs "$d_ahead" "$d_behind")"
      if [[ -n "$upstream" ]]; then
        read -r u_ahead u_behind <<<"$(counts_vs "$wt" "$upstream")"
        track="$(fmt_vs "$u_ahead" "$u_behind")"
      fi
    else
      action="skip:ff-failed"
      SKIPPED+=("$wt ($branch): ff-only para $target falhou — ${merge_err:-sem detalhe}")
    fi
  else
    action="skip:diverged"
    SKIPPED+=("$wt ($branch): diverged a$t_ahead/b$t_behind vs $target — resolver manualmente (sem rebase automático)")
  fi

  # --- avisos acionáveis (o que a IDE não mostra) ---
  if [[ "$branch" != "HEAD" ]]; then
    # 1) feature branch ficou para trás da default → conflito futuro no PR
    # O 'risco de conflito' só sai no modo time e só para o checkout de onde o script
    # roda; para os outros, o aviso diz como ver o risco daquela branch.
    if ! eh_base_ou_canal "$branch" && [[ "$d_behind" != "?" && "${d_behind:-0}" -gt 0 ]]; then
      if [[ "$TEAM" -eq 1 && "$wt" == "$ROOT" ]]; then
        _risco="o 'risco de conflito' abaixo"
      else
        _risco="o 'risco de conflito' desta branch (--cwd '$wt' --team)"
      fi
      WARNINGS+=("$branch ($wt): $d_behind commit(s) atrás de $ORIGIN_DEFAULT — atualize se $_risco listar arquivo seu: git -C '$wt' merge $ORIGIN_DEFAULT; sem sobreposição, siga.")
    fi
    # 2) commits locais que o colega não enxerga
    if [[ -n "$upstream" && "$u_ahead" != "?" && "${u_ahead:-0}" -gt 0 && "${u_behind:-0}" -eq 0 ]]; then
      WARNINGS+=("$branch ($wt): $u_ahead commit(s) local(is) sem push — o time não enxerga seu trabalho: git -C '$wt' push")
    fi
    # 3) os dois commitaram na mesma branch
    if [[ -n "$upstream" && "$u_ahead" != "?" && "${u_ahead:-0}" -gt 0 && "${u_behind:-0}" -gt 0 ]]; then
      WARNINGS+=("$branch ($wt): DIVERGED do $upstream (a$u_ahead/b$u_behind) — outra pessoa commitou na MESMA branch. Com working tree limpa: git -C '$wt' pull --rebase (ou merge). Nunca force-push.")
    fi
    # 4) sujo e atrás ao mesmo tempo: não dá pra puxar
    if [[ "$dirty_flag" == "DIRTY" && "$t_behind" != "?" && "${t_behind:-0}" -gt 0 ]]; then
      WARNINGS+=("$branch ($wt): dirty E $t_behind atrás de $target — commite ou 'git stash' antes de sincronizar")
    fi
    # 5) a branch remota sumiu (PR mergeado e apagado) — continuar aqui é trabalho perdido
    if [[ "$upstream_gone" -eq 1 ]]; then
      WARNINGS+=("$branch ($wt): upstream sumiu do remoto (branch gone) — candidata a cleanup (--cleanup-dry-run), não continue trabalhando nela.")
    fi
    # 6) editando direto na default compartilhada
    if eh_base_ou_canal "$branch" && [[ "$dirty_flag" == "DIRTY" ]]; then
      WARNINGS+=("$branch ($wt): alterações não commitadas direto na branch compartilhada — mova para 'feat/<escopo>' antes de continuar.")
    fi
  fi

  printf '%-60s %-22s %-10s %-16s %-16s %-12s %s%s\n' \
    "$wt" "$branch" "$head_s" "$vs_def" "$track" "$dirty_flag" "$action" "$locked"

  # collect untracked paths (relative to that worktree)
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    file="${line#?? }"
    UNTRACKED_LINES+=("$wt :: $file")
  done < <(git -C "$wt" status --porcelain 2>/dev/null | grep '^??' || true)
done
hr

echo "### updated (ff-only)"
if [[ ${#UPDATED[@]} -eq 0 ]]; then
  echo "(none)"
else
  for u in "${UPDATED[@]}"; do echo "- $u"; done
fi
hr

echo "### skipped"
if [[ ${#SKIPPED[@]} -eq 0 ]]; then
  echo "(none)"
else
  for s in "${SKIPPED[@]}"; do echo "- $s"; done
fi
hr

# Máquina com 2+ contas no keyring do gh (pessoal + trabalho/cliente): a conta ativa
# responde "Could not resolve to a Repository" para o repo da outra, e isso lê como
# repositório inexistente, não como conta errada — o relatório saía cego para PR sem
# dizer o motivo. Testa as demais contas já logadas e usa a que enxerga. O token vale
# só neste processo: não troca a conta ativa nem vai para o keyring. GH_TOKEN já
# exportado pelo usuário tem precedência e desliga a busca.
#
# Roda ANTES da varredura de branches abaixo: o aviso "NUNCA foi ao GitHub" consulta PR
# mergeado, e pela conta cega cairia no "sem gh" num repo onde a prova estava a um token
# de distância. A nota só é impressa lá embaixo, na seção de PRs. Com --no-pr a
# resolução fica para o aviso, que a chama só quando precisa da prova (é idempotente).
#
# Antes das contas, o PAT do próprio repo. Em repositório de outra org o git autentica por
# outro credential store, nenhuma conta do keyring enxerga o repo, e o token de acesso mora
# num .env da raiz (.env.tokens, .env.local ou .env). Só entra quando há token lá E o gh de
# fato não enxerga o repo: onde o keyring resolve, nada muda. Lê só a linha do GH_TOKEN ou
# GITHUB_TOKEN (`source` executaria o arquivo inteiro), vale só para este processo e nunca
# é impresso; a saída diz de qual arquivo veio. Não vai para o keyring: `gh auth login
# --with-token` com esse token passaria a valer nos outros repositórios da máquina.
GH_TOKEN_ORIGEM=""
GH_CONTA_NOTA=""
GH_CONTA_RESOLVIDA=0
resolver_conta_gh() {
  [[ "$GH_CONTA_RESOLVIDA" -eq 1 ]] && return 0
  GH_CONTA_RESOLVIDA=1
  [[ "$NO_GH" -eq 1 ]] && return 0
  if command -v gh >/dev/null 2>&1 && [[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
    _tok=""; _src=""
    for _envf in "$ROOT/.env.tokens" "$ROOT/.env.local" "$ROOT/.env"; do
      [[ -r "$_envf" ]] || continue
      _tok="$(sed -n -E 's/^[[:space:]]*(export[[:space:]]+)?(GH_TOKEN|GITHUB_TOKEN)=["'"'"']?([^"'"'"'[:space:]#]+).*/\3/p' "$_envf" | head -1)"
      [[ -n "$_tok" ]] && { _src="${_envf#"$ROOT"/}"; break; }
    done
    if [[ -n "$_tok" ]] && ! gh repo view ${GH_REPO:+"$GH_REPO"} --json name >/dev/null 2>&1; then
      if GH_TOKEN="$_tok" gh repo view ${GH_REPO:+"$GH_REPO"} --json name >/dev/null 2>&1; then
        export GH_TOKEN="$_tok"
        GH_TOKEN_ORIGEM="$_src"
      fi
    fi
    unset _tok _src _envf
  fi
  if command -v gh >/dev/null 2>&1 \
     && [[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]] && ! gh repo view ${GH_REPO:+"$GH_REPO"} --json name >/dev/null 2>&1; then
    _status="$(gh auth status 2>&1 || true)"
    _contas="$(printf '%s\n' "$_status" | sed -n 's/.*account \([A-Za-z0-9_-]*\).*/\1/p' | sort -u || true)"
    _ativa="$(printf '%s\n' "$_status" | awk '/account /{match($0,/account [A-Za-z0-9_-]+/); c=substr($0,RSTART+8,RLENGTH-8)} /Active account: true/{print c; exit}' || true)"
    for _c in $_contas; do
      _t="$(gh auth token -u "$_c" 2>/dev/null || true)"
      [[ -n "$_t" ]] || continue
      if GH_TOKEN="$_t" gh repo view ${GH_REPO:+"$GH_REPO"} --json name >/dev/null 2>&1; then
        # A ativa passando no retry quer dizer que a 1ª consulta caiu por rede/API, não por
        # conta: mandar `gh auth switch` para a conta que já está ativa é instrução vazia.
        if [[ "$_c" == "$_ativa" ]]; then
          GH_CONTA_NOTA="(gh: a 1ª consulta pela conta ativa ($_c) falhou e a 2ª passou — instabilidade de rede/API, não conta errada)"
        else
          export GH_TOKEN="$_t"
          GH_CONTA_NOTA="(conta gh: $_c — a ativa não enxerga este repositório; gh na mão: GH_TOKEN=\$(gh auth token -u $_c) gh ...)"
        fi
        break
      fi
    done
    if [[ -z "$GH_CONTA_NOTA" ]]; then
      GH_CONTA_NOTA="(nenhuma conta do gh enxerga ${REPO_SLUG:-este repositório} — 'gh auth login' na conta que tem acesso; 'gh auth status' mostra as logadas)"
    fi
    unset _status _contas _ativa _c _t
  fi
  return 0
}
# A prova tem dois caminhos: o gh e, onde ele não pode rodar (o AGENTS.md do repo proíbe) ou
# não enxerga o repo, a API REST do GitHub. Sem nenhum dos dois, branches com PR mergeado e
# head == tip saem "sem prova", um worktree com lock de pid morto fica "keep" e a limpeza
# tem de ser provada à mão, PR a PR.
#
# O token da API vem da variável que `git config git-sync.tokenVar` nomeia — do ambiente ou,
# lida só a linha dela, de ~/.claude/.env.tokens (GIT_SYNC_TOKENS_FILE) —, senão de
# GH_TOKEN/GITHUB_TOKEN. Nunca é impresso e vai ao curl pelo stdin: em argv apareceria no ps.
# O repo é o mesmo do gh (REPO_SLUG, lá em cima), sem o HOST/ que o GH_REPO aceita.
REST_SLUG="$REPO_SLUG"
[[ "$REST_SLUG" == */*/* ]] && REST_SLUG="${REST_SLUG#*/}"
rest_token() {
  local var tok="" f
  var="$(git config --get git-sync.tokenVar 2>/dev/null || true)"
  if [[ -n "$var" && "$var" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    tok="${!var:-}"
    f="${GIT_SYNC_TOKENS_FILE:-$HOME/.claude/.env.tokens}"
    if [[ -z "$tok" && -r "$f" ]]; then
      tok="$(sed -n -E "s/^[[:space:]]*(export[[:space:]]+)?${var}=[\"']?([^\"'[:space:]#]+).*/\2/p" "$f" | head -1)"
    fi
  fi
  [[ -n "$tok" ]] || tok="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
  printf '%s' "$tok"
}
JSON_TOOL=""
if command -v jq >/dev/null 2>&1; then JSON_TOOL=jq
elif command -v python3 >/dev/null 2>&1; then JSON_TOOL=python3
fi
REST_OK=0
if command -v curl >/dev/null 2>&1 && [[ -n "$REST_SLUG" && -n "$JSON_TOOL" && -n "$(rest_token)" ]]; then
  REST_OK=1
fi
rest_get() {   # <caminho> [chave=valor ...] — corpo JSON no stdout; falha = status != 0
  local p="$1" a; shift
  local args=()
  for a in "$@"; do args+=(--data-urlencode "$a"); done
  printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$(rest_token)" \
    | curl -fsS -G -H @- ${args[@]+"${args[@]}"} "https://api.github.com/repos/$REST_SLUG/$p" 2>/dev/null
}
# Resposta que não é lista (erro, credencial ruim) não vira "sem PR": sai vazio com status 1.
json_pr_mergeado() {   # stdin: lista de pulls → "número<TAB>head.sha<TAB>base" do primeiro mergeado
  if [[ "$JSON_TOOL" == jq ]]; then
    jq -er 'if type=="array" then ([.[]|select(.merged_at!=null)][0] // {}) | "\(.number // "")\t\(.head.sha // "")\t\(.base.ref // "")" else error end' 2>/dev/null
  else
    python3 -c 'import json,sys
d=json.load(sys.stdin)
if not isinstance(d,list): sys.exit(1)
m=[p for p in d if p.get("merged_at")]
print("%s\t%s\t%s"%(m[0]["number"],m[0]["head"]["sha"],(m[0].get("base") or {}).get("ref","")) if m else "\t\t")' 2>/dev/null
  fi
}
json_pr_fechado() {   # stdin: lista de pulls → "número<TAB>head.sha<TAB>base" do primeiro fechado sem merge
  if [[ "$JSON_TOOL" == jq ]]; then
    jq -er 'if type=="array" then ([.[]|select(.merged_at==null and .state=="closed")][0] // {}) | "\(.number // "")\t\(.head.sha // "")\t\(.base.ref // "")" else error end' 2>/dev/null
  else
    python3 -c 'import json,sys
d=json.load(sys.stdin)
if not isinstance(d,list): sys.exit(1)
m=[p for p in d if not p.get("merged_at") and p.get("state")=="closed"]
print("%s\t%s\t%s"%(m[0]["number"],m[0]["head"]["sha"],(m[0].get("base") or {}).get("ref","")) if m else "\t\t")' 2>/dev/null
  fi
}
json_pr_release() {   # <base>; stdin: commits/<sha>/pulls → "número<TAB>head.sha" do primeiro mergeado nessa base
  if [[ "$JSON_TOOL" == jq ]]; then
    jq -er --arg b "$1" 'if type=="array" then ([.[]|select(.merged_at!=null and .base.ref==$b)][0] // {}) | "\(.number // "")\t\(.head.sha // "")" else error end' 2>/dev/null
  else
    python3 -c 'import json,sys
d=json.load(sys.stdin)
if not isinstance(d,list): sys.exit(1)
m=[p for p in d if p.get("merged_at") and (p.get("base") or {}).get("ref")==sys.argv[1]]
print("%s\t%s"%(m[0]["number"],m[0]["head"]["sha"]) if m else "\t")' "$1" 2>/dev/null
  fi
}
json_prs_abertos() {   # stdin: lista de pulls → "  #n título (branch, autor)"
  if [[ "$JSON_TOOL" == jq ]]; then
    jq -er 'if type=="array" then (if length==0 then "  (nenhum PR aberto)" else .[] | "  #\(.number) \(.title) (\(.head.ref), \(.user.login))" end) else error end' 2>/dev/null
  else
    python3 -c 'import json,sys
d=json.load(sys.stdin)
if not isinstance(d,list): sys.exit(1)
print("\n".join("  #%s %s (%s, %s)"%(p["number"],p["title"],p["head"]["ref"],p["user"]["login"]) for p in d) or "  (nenhum PR aberto)")' 2>/dev/null
  fi
}

# gh | rest | none. A sondagem do gh (`gh repo view`) é rede: só roda quando a prova é
# pedida, e uma vez. Chame no shell de cima, nunca dentro de $(…) — o subshell perderia o valor.
PR_BACKEND=""
detectar_backend_pr() {
  [[ -n "$PR_BACKEND" ]] && return 0
  PR_BACKEND=none
  if [[ "$NO_GH" -eq 0 ]] && command -v gh >/dev/null 2>&1; then
    resolver_conta_gh
    gh repo view ${GH_REPO:+"$GH_REPO"} --json name >/dev/null 2>&1 && { PR_BACKEND=gh; return 0; }
  fi
  [[ "$REST_OK" -eq 1 ]] && PR_BACKEND=rest
  return 0
}

# gh que ignore o template do --jq (fake de teste, versão antiga) devolve campos por espaço.
tab_de_espaco() { if [[ "$1" != *$'\t'* ]]; then printf '%s' "${1// /$'\t'}"; else printf '%s' "$1"; fi; }
campo() { printf '%s\n' "$1" | awk -F'\t' -v k="$2" '{print $k}'; }   # <linha TAB> <n>

# PR com esta head que entregou o trabalho → "número<TAB>headRefOid<TAB>release<TAB>base", sempre
# 4 campos: release vazio = PR mergeado; preenchido = PR fechado que entrou nesse release (abaixo).
# Número vazio quando o backend respondeu e não há; status 1 quando não há como perguntar ou a
# consulta falhou.
pr_mergeado_consulta() {   # <branch>
  local b="$1" line corpo=""
  case "$PR_BACKEND" in
    gh)
      line="$(gh pr list --state merged --head "$b" --limit 1 --json number,headRefOid,baseRefName \
           --jq '.[0] | "\(.number // "")\t\(.headRefOid // "")\t\(.baseRefName // "")"' 2>/dev/null)" || return 1
      line="$(tab_de_espaco "$line")" ;;
    rest)
      corpo="$(rest_get pulls state=closed "head=${REST_SLUG%%/*}:$b" per_page=10)" || return 1
      line="$(printf '%s' "$corpo" | json_pr_mergeado)" || return 1 ;;
    *) return 1 ;;
  esac
  if [[ -n "$(campo "$line" 1)" ]]; then
    printf '%s\t%s\t\t%s' "$(campo "$line" 1)" "$(campo "$line" 2)" "$(campo "$line" 3)"
    return 0
  fi
  pr_trem_consulta "$b" "$corpo"
}

# Trem de release (o scripts/release-trem.sh do kit-vamoo, ou qualquer fluxo igual): o PR de
# feature nunca é mergeado. O release junta pull/<n>/head com merge --no-ff num branch próprio,
# o PR do release entra por squash e um workflow FECHA o PR de feature e apaga a remota. Em
# 25/11/2026, no kit, 4 branches nesse estado saíram "NUNCA foi ao GitHub — publique", e o push
# recriaria as remotas que o workflow apaga de propósito.
# A prova são três fatos juntos, nunca o texto do PR (o comentário "Entrou no release" e a lista
# do corpo são texto livre): (1) PR fechado sem merge com esta head; (2) PR MERGED na mesma base
# que contém o head dele, pelo commits/<sha>/pulls do GitHub (o endpoint do workflow do kit);
# (3) no git, o head do fechado é ancestral do head do release, buscado em refs/pull/<r>/head
# sem gravar ref. Fechado sem release (PR abandonado) continua "sem PR". Quem chama ainda
# confere o tip contra o head do PR fechado (relacao_head_pr): commit depois do release é trabalho.
pr_trem_consulta() {   # <branch> [corpo REST da lista de pulls desta head]
  local b="$1" corpo="${2:-}" line p h base rel r rsha
  case "$PR_BACKEND" in
    gh)
      line="$(gh pr list --state closed --head "$b" --limit 5 --json number,headRefOid,baseRefName,mergedAt \
           --jq '[.[]|select((.mergedAt // "") == "")][0] // {} | "\(.number // "")\t\(.headRefOid // "")\t\(.baseRefName // "")"' 2>/dev/null)" || return 1
      line="$(tab_de_espaco "$line")" ;;
    rest) line="$(printf '%s' "$corpo" | json_pr_fechado)" || return 1 ;;
    *) return 1 ;;
  esac
  p="$(campo "$line" 1)"; h="$(campo "$line" 2)"; base="$(campo "$line" 3)"
  # base vai para um filtro do jq: só nome de branch comum
  if ! [[ "$p" =~ ^[0-9]+$ && "$h" =~ ^[0-9a-f]{40,64}$ && "$base" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    printf '\t\t\t'; return 0
  fi
  local slug="$REST_SLUG"
  [[ -n "$slug" ]] || slug='{owner}/{repo}'   # placeholder do gh api: o repo que o gh resolve
  case "$PR_BACKEND" in
    gh)
      rel="$(gh api "repos/$slug/commits/$h/pulls" \
           --jq "[.[]|select(.merged_at != null and .base.ref == \"$base\")][0] // {} | \"\(.number // \"\")\t\(.head.sha // \"\")\"" 2>/dev/null)" || return 1
      rel="$(tab_de_espaco "$rel")" ;;
    rest) rel="$(rest_get "commits/$h/pulls" | json_pr_release "$base")" || return 1 ;;
  esac
  r="$(campo "$rel" 1)"; rsha="$(campo "$rel" 2)"
  if [[ "$r" =~ ^[0-9]+$ && "$rsha" =~ ^[0-9a-f]{40,64}$ ]]; then
    git cat-file -e "$rsha^{commit}" 2>/dev/null || GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags \
      --no-write-fetch-head origin "refs/pull/$r/head" >/dev/null 2>&1 || true
    if git cat-file -e "$h^{commit}" 2>/dev/null && git merge-base --is-ancestor "$h" "$rsha" 2>/dev/null; then
      printf '%s\t%s\t%s\t%s' "$p" "$h" "$r" "$base"; return 0
    fi
  fi
  printf '\t\t\t'
}

# O head do PR contra o tip local — a única decisão de "o PR levou tudo?" do script.
# Igual não é o único caso seguro: os últimos commits do PR (merge da main, correção de
# review) feitos noutro clone deixam o tip local ATRÁS do head, e o objeto do head nem
# existe aqui. Em 23/10/2026, num projeto de cliente, 9 branches [gone] assim saíram "o tip
# avançou: preservada", e as 9 estavam contidas no head. Avançar é só o head ser ancestral
# do tip: commit local depois do PR. Head ausente é buscado em refs/pull/<n>/head sem
# gravar ref nem FETCH_HEAD; não veio, fica "indisponivel", que nunca prova nada.
# Devolve: igual | contido | avancou | divergiu | indisponivel | semhead.
relacao_head_pr() {   # <tip> <head-do-PR> <número-do-PR>
  local tip="$1" oid="$2" pr="$3"
  # head vazia (gh antigo, API sem o campo) ou que não é sha nunca prova nada
  [[ "$oid" =~ ^[0-9a-f]{40,64}$ ]] || { printf semhead; return 0; }
  [[ "$oid" == "$tip" ]] && { printf igual; return 0; }
  if ! git cat-file -e "$oid^{commit}" 2>/dev/null; then
    [[ "$pr" =~ ^[0-9]+$ ]] && GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags --no-write-fetch-head \
      origin "refs/pull/$pr/head" >/dev/null 2>&1 || true
    git cat-file -e "$oid^{commit}" 2>/dev/null || { printf indisponivel; return 0; }
  fi
  if [[ -n "$tip" ]] && git merge-base --is-ancestor "$tip" "$oid" 2>/dev/null; then printf contido
  elif [[ -n "$tip" ]] && git merge-base --is-ancestor "$oid" "$tip" 2>/dev/null; then printf avancou
  else printf divergiu; fi
}
# Texto da relação: prova (igual|contido) e motivo de preservar (o resto), sem o "!".
prova_head_pr() { if [[ "$1" == contido ]]; then printf 'tip contido no head do PR'; else printf 'head == tip'; fi; }
# Como o PR entregou: "PR #n merged" ou, pelo trem de release, o fechado e o release que o levou.
rotulo_pr() {   # <número-do-PR> [número-do-release]
  if [[ -n "${2:-}" ]]; then printf 'PR #%s fechado pelo trem e entregue no release #%s' "$1" "$2"
  else printf 'PR #%s merged' "$1"; fi
}
motivo_head_pr() {   # <relação> <número-do-PR> [número-do-release]
  local rot; rot="$(rotulo_pr "$2" "${3:-}")"
  case "$1" in
    avancou)      printf '%s, mas o tip avançou depois do head do PR' "$rot" ;;
    divergiu)     printf '%s, mas o tip divergiu do head do PR' "$rot" ;;
    indisponivel) printf '%s, mas o head do PR está indisponível (refs/pull/%s/head não veio do origin)' "$rot" "$2" ;;
    *)            printf '%s sem head para conferir' "$rot" ;;
  esac
}

if [[ "$NO_PR" -eq 0 ]] || [[ "$CLEANUP_DRY" -eq 1 ]]; then resolver_conta_gh; fi

# Varredura de TODAS as branches locais (inclusive as não checkoutadas em worktree).
# Pega o caso clássico de time: os dois criam a mesma branch, ou alguém trabalha
# dias numa branch que nunca foi ao GitHub.
#
# Só que "sem upstream e sem origin/<branch>" é exatamente o estado que o squash merge
# deixa: o PR mergeia, o GitHub apaga a remota, e o clone fica sem rastro. Em 17/09/2026
# o relatório mandou 'git push -u' numa branch que já era o PR #91 mergeado; seguir o
# conselho recriaria a remota e abriria PR vazio. A prova é a mesma do --cleanup-apply
# (PR mergeado cuja head bate com o tip), com consulta própria: o cache daquele decide
# -D e não deve servir a um aviso. Só dispara nesse ramo, uma vez por branch.
#
# Devolve no stdout: "<numero-do-PR><TAB><release><TAB><base>" quando provado (release vazio =
# PR mergeado); "" quando o backend (gh ou API) respondeu e não há PR; "?" quando não há como
# perguntar. Vazio e "?" são coisas diferentes — o terceiro não autoriza afirmar nem que foi
# nem que não foi.
pr_merged_desta_head() {   # <branch> <tip>
  local b="$1" tip="$2" line n oid
  line="$(pr_mergeado_consulta "$b")" || { printf '?'; return; }
  n="$(campo "$line" 1)"; oid="$(campo "$line" 2)"
  # tip à frente ou divergente = continuou commitando depois do merge, e aí o trabalho novo
  # de fato não subiu
  if [[ -n "$n" ]]; then
    case "$(relacao_head_pr "$tip" "$oid" "$n")" in
      igual|contido) printf '%s\t%s\t%s' "$n" "$(campo "$line" 3)" "$(campo "$line" 4)"; return ;;
    esac
  fi
  printf ''
}

CHECKED_OUT_BR="$(git worktree list --porcelain | awk '/^branch /{sub(/^branch refs\/heads\//,""); print}')"
while IFS='|' read -r lb lup ltrack; do
  [[ -z "$lb" ]] && continue
  if [[ -z "$lup" ]]; then
    # sem upstream — o loop de checkouts não avalia isso, então vale para toda branch local
    if git rev-parse --verify --quiet "refs/remotes/origin/$lb" >/dev/null 2>&1 \
       && { remota_viva "$lb"; [[ $? -ne 1 ]]; }; then
      WARNINGS+=("branch local '$lb' NÃO trackeia origin/$lb, que já existe no GitHub — outra pessoa pode estar nela. Ligue o upstream antes de commitar: git branch --set-upstream-to=origin/$lb $lb")
    else
      # Commits que nenhuma ref do origin tem, e não "à frente da default": a default do
      # GitHub pode ser um canal que anda atrás de onde o trabalho entra (no kit, origin/HEAD é
      # o stable e os PRs vão para a main), e aí branch nova sem commit próprio virava "N
      # commits que NUNCA foram ao GitHub". Squash merge ainda deixa os commits da branch fora
      # de todo origin/*: a prova do PR abaixo continua valendo.
      lb_ahead="$(git rev-list --count "$lb" --not --remotes=origin 2>/dev/null || echo 0)"
      if [[ "${lb_ahead:-0}" -gt 0 ]]; then
        # Com --no-pr a conta não foi resolvida lá em cima; a prova precisa dela.
        resolver_conta_gh; detectar_backend_pr
        _pr="$(pr_merged_desta_head "$lb" "$(git rev-parse "refs/heads/$lb" 2>/dev/null || true)")"
        if [[ -n "$_pr" && "$_pr" != "?" ]]; then
          _rel_n="$(campo "$_pr" 2)"; _base="$(campo "$_pr" 3)"; _pr="$(campo "$_pr" 1)"
          _onde="${_base:+origin/$_base}"; _onde="${_onde:-$ORIGIN_DEFAULT}"
          if [[ -n "$_rel_n" ]]; then
            WARNINGS+=("branch local '$lb': os $lb_ahead commit(s) já estão em $_onde pelo release #$_rel_n (o PR #$_pr desta head foi fechado pelo trem de release, que apagou a remota) — é sobra, NÃO é trabalho perdido; não pushe de volta.")
          else
            WARNINGS+=("branch local '$lb': os $lb_ahead commit(s) já estão em $_onde pelo PR #$_pr (o squash apagou a remota) — é sobra, NÃO é trabalho perdido; não pushe de volta.")
          fi
        elif [[ "$_pr" == "?" ]]; then
          WARNINGS+=("branch local '$lb' tem $lb_ahead commit(s), sem upstream e sem origin/$lb. Sem gh nem token da API que enxerguem o repo não dá para saber se já mergeou — squash apaga a remota e deixa este mesmo estado. Confira o PR antes de pushar.")
        else
          WARNINGS+=("branch local '$lb' tem $lb_ahead commit(s) e NUNCA foi ao GitHub (nenhum PR mergeado com esta head) — publique: git push -u origin $lb")
        fi
      fi
    fi
    continue
  fi
  # com upstream: só as NÃO checkoutadas (as checkoutadas já foram avaliadas acima)
  printf '%s\n' "$CHECKED_OUT_BR" | grep -qxF "$lb" && continue
  [[ "$ltrack" == "[gone]" ]] && continue   # branch morta — assunto do cleanup
  lb_cnt="$(git rev-list --left-right --count "$lb...$lup" 2>/dev/null | tr '\t' ' ' || true)"
  read -r lb_a lb_b <<<"${lb_cnt:-0 0}"
  if [[ "${lb_a:-0}" -gt 0 && "${lb_b:-0}" -gt 0 ]]; then
    WARNINGS+=("branch '$lb' (não checkoutada) DIVERGED de $lup (a$lb_a/b$lb_b) — alguém commitou nela pelo GitHub. Resolva ao entrar nela: git checkout $lb && git pull --rebase")
  elif [[ "${lb_a:-0}" -gt 0 ]]; then
    WARNINGS+=("branch '$lb' (não checkoutada) tem $lb_a commit(s) sem push — o time não enxerga: git push origin $lb")
  elif [[ "${lb_b:-0}" -gt 0 ]]; then
    WARNINGS+=("branch '$lb' (não checkoutada) está $lb_b atrás de $lup — atualize ao entrar nela")
  fi
done < <(git for-each-ref --format='%(refname:short)|%(upstream:short)|%(upstream:track)' refs/heads)

# Mural da equipe: o que uma pessoa precisa dizer para a outra e que nenhum comando
# de git sabe ("não mexa nesse arquivo ainda", "esse PR morreu"). Se o repo tem o
# mural, as entradas ativas entram aqui e um aviso aponta para ele; senão a seção some.
MURAL=""
for _m in .context/docs/avisos-da-equipe.md .context/avisos-da-equipe.md AVISOS.md; do
  if [[ -f "$ROOT/$_m" ]]; then MURAL="$_m"; break; fi
done
MURAL_LINHAS=()
if [[ -n "$MURAL" ]]; then
  # Só o trecho entre '## Ativos' e o próximo '## '. Sem '## Ativos' o arquivo inteiro
  # é o mural — repo que ainda não adotou a seção não fica mudo.
  if grep -q '^## Ativos' "$ROOT/$MURAL"; then
    _corpo="$(awk '/^## Ativos/{f=1;next} f&&/^## /{exit} f' "$ROOT/$MURAL")"
  else
    _corpo="$(cat "$ROOT/$MURAL")"
  fi
  # Só espaço em branco não é conteúdo, nem um "(nenhum)" sozinho (com ou sem parênteses,
  # ênfase, marcador de lista ou ponto): mural vazio não vira aviso.
  _resto="$(printf '%s' "$_corpo" | tr -d '[:space:]()*_.-' | tr '[:upper:]' '[:lower:]')"
  if [[ -n "$_resto" && "$_resto" != "nenhum" ]]; then
    while IFS= read -r _l; do MURAL_LINHAS+=("$_l"); done <<< "$_corpo"
    WARNINGS+=("mural da equipe em $MURAL tem aviso ativo — leia antes de codar (seção '### mural da equipe').")
  fi
fi

if [[ ${#MURAL_LINHAS[@]} -gt 0 ]]; then
  echo "### mural da equipe ($MURAL)"
  _n=0
  for _l in "${MURAL_LINHAS[@]}"; do
    _n=$((_n + 1))
    if [[ $_n -gt 80 ]]; then
      echo "  ... (cortado em 80 linhas — leia $MURAL inteiro)"
      break
    fi
    echo "  $_l"
  done
  hr
fi

# --- retorno à branch principal (opt-in: --voltar-main) ----------------------
# Numa versão anterior do script (10/09), voltar para a branch principal no fim era
# comportamento PADRÃO, e é por isso que volta como flag: trocar a branch do
# checkout de alguém no fim de um comando que a pessoa chamou para LER estado é ação que
# ninguém pediu — e, com duas sessões no mesmo clone, a que roda por último decide em que
# branch a outra está. Como opt-in, quem termina o dia e quer o clone de volta em main
# pede; quem só quer o relatório não paga.
#
# Nenhuma guarda força nada: dirty, detached, operação git em andamento, worktree locked,
# default divergente da remota e ff-only que falha ABORTAM o retorno e explicam o motivo.
# Trabalho local à frente é preservado e vira aviso de push pendente, nunca reset.
RETURN_ACTION="off"
RETURN_BLOCK_REASON=""
return_to_default() {
  local current marker marker_path main_ahead main_behind detail old_sha new_sha
  current="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD || true)"
  if [[ "$STATUS_ONLY" -eq 1 ]]; then
    RETURN_ACTION="status-only"
    echo "--status-only: checkout preservado em ${current:-detached HEAD}"
    return 0
  fi
  if [[ "${FETCH_OK:-1}" -eq 0 ]]; then
    RETURN_BLOCK_REASON="fetch falhou; não é possível confirmar $ORIGIN_DEFAULT"
    return 1
  fi
  if [[ -z "$current" ]]; then
    RETURN_BLOCK_REASON="detached HEAD em $ROOT — preservado"
    return 1
  fi
  if is_dirty_tracked "$ROOT"; then
    RETURN_BLOCK_REASON="alterações tracked pendentes em $ROOT ($current) — sem stash ou descarte automático"
    return 1
  fi
  for marker in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD sequencer BISECT_START; do
    # `--git-path` devolve caminho RELATIVO ao cwd (".git/MERGE_HEAD"), mesmo com -C: no
    # kit do time a guarda testava no diretório da sessão e nunca disparava. Aqui o script
    # já fez `cd "$ROOT"`, mas o caminho absoluto não depende disso. --path-format=absolute
    # existe desde o git 2.31; onde não existir, o prefixo com o git-dir resolve.
    marker_path="$(git -C "$ROOT" rev-parse --path-format=absolute --git-path "$marker" 2>/dev/null || true)"
    [[ -z "$marker_path" ]] && marker_path="$(git -C "$ROOT" rev-parse --absolute-git-dir 2>/dev/null)/$marker"
    if [[ -e "$marker_path" ]]; then
      RETURN_BLOCK_REASON="operação Git em andamento ($marker) em $ROOT"
      return 1
    fi
  done
  if [[ "$current" != "$DEFAULT_BRANCH" ]] && is_locked "$ROOT"; then
    RETURN_BLOCK_REASON="worktree locked em $ROOT — não troco sua branch"
    return 1
  fi
  if git -C "$ROOT" show-ref --verify --quiet "refs/heads/$DEFAULT_BRANCH"; then
    if ! read -r main_ahead main_behind <<<"$(git -C "$ROOT" rev-list --left-right --count "refs/heads/$DEFAULT_BRANCH...$ORIGIN_DEFAULT" 2>/dev/null)" \
        || [[ -z "$main_ahead" || -z "$main_behind" ]]; then
      RETURN_BLOCK_REASON="sem base de comparação entre $DEFAULT_BRANCH e $ORIGIN_DEFAULT"
      return 1
    fi
    if [[ "$main_ahead" != "0" && "$main_behind" != "0" ]]; then
      RETURN_BLOCK_REASON="$DEFAULT_BRANCH divergiu de $ORIGIN_DEFAULT (a$main_ahead/b$main_behind) — sem reset ou rebase automático"
      return 1
    fi
  fi
  if [[ "$current" != "$DEFAULT_BRANCH" ]]; then
    if git -C "$ROOT" show-ref --verify --quiet "refs/heads/$DEFAULT_BRANCH"; then
      if ! detail="$(git -C "$ROOT" switch --no-overwrite-ignore "$DEFAULT_BRANCH" 2>&1)"; then
        RETURN_BLOCK_REASON="troca de $current para $DEFAULT_BRANCH recusada: $detail"
        return 1
      fi
    elif ! detail="$(git -C "$ROOT" switch --no-overwrite-ignore --create "$DEFAULT_BRANCH" --track "$ORIGIN_DEFAULT" 2>&1)"; then
      RETURN_BLOCK_REASON="criação de $DEFAULT_BRANCH recusada: $detail"
      return 1
    fi
    echo "$ROOT: $current → $DEFAULT_BRANCH"
  fi
  old_sha="$(git -C "$ROOT" rev-parse --short HEAD)"
  if ! detail="$(git -C "$ROOT" -c merge.autoStash=false merge --ff-only --no-overwrite-ignore "$ORIGIN_DEFAULT" 2>&1)"; then
    RETURN_BLOCK_REASON="checkout em $DEFAULT_BRANCH, mas ff-only de $ORIGIN_DEFAULT falhou: $detail"
    return 1
  fi
  new_sha="$(git -C "$ROOT" rev-parse --short HEAD)"
  if [[ "$old_sha" != "$new_sha" ]]; then
    UPDATED+=("$ROOT ($DEFAULT_BRANCH): $old_sha → $new_sha (de $ORIGIN_DEFAULT)")
  fi
  read -r main_ahead main_behind <<<"$(counts_vs "$ROOT" "$ORIGIN_DEFAULT")"
  if [[ "$current" != "$DEFAULT_BRANCH" && "$main_ahead" != "0" ]]; then
    WARNINGS+=("$DEFAULT_BRANCH ($ROOT): $main_ahead commit(s) locais à frente de $ORIGIN_DEFAULT — preservados, push pendente.")
  fi
  RETURN_ACTION="ready"
  echo "branch final: $DEFAULT_BRANCH ($new_sha), $(fmt_vs "$main_ahead" "$main_behind") vs $ORIGIN_DEFAULT"
}

if [[ "$VOLTAR_MAIN" -eq 1 ]]; then
  echo "### retorno à branch principal"
  if ! return_to_default; then
    RETURN_ACTION="blocked"
    WARNINGS+=("Retorno a $DEFAULT_BRANCH bloqueado: $RETURN_BLOCK_REASON")
    echo "BLOQUEADO: $RETURN_BLOCK_REASON"
  fi
  hr
fi

echo "### avisos (ação sua)"
if [[ ${#WARNINGS[@]} -eq 0 ]]; then
  echo "(nenhum — pode trabalhar)"
else
  for w in "${WARNINGS[@]}"; do echo "! $w"; done
fi
hr

echo "### untracked / local-only (not committed)"
if [[ ${#UNTRACKED_LINES[@]} -eq 0 ]]; then
  echo "(none)"
else
  for u in "${UNTRACKED_LINES[@]}"; do echo "- $u"; done
fi
hr

echo "### stashes (compartilhados entre os worktrees)"
STASH_LIST="$(git stash list 2>/dev/null || true)"
if [[ -z "$STASH_LIST" ]]; then
  echo "(none)"
else
  printf '%s\n' "$STASH_LIST"
fi
hr

if [[ "$NO_PR" -eq 0 ]] && { [[ "$NO_GH" -eq 1 ]] || ! command -v gh >/dev/null 2>&1; }; then
  echo "### PRs abertos (API do GitHub)"
  if [[ "$REST_OK" -eq 1 ]]; then
    rest_get pulls state=open per_page=30 | json_prs_abertos \
      || echo "  (a API recusou a consulta — confira o token de 'git config git-sync.tokenVar' e o slug $REST_SLUG)"
  elif [[ "$NO_GH" -eq 1 ]]; then
    echo "  (--no-gh e sem token da API — 'git config git-sync.tokenVar <VAR>' com a VAR em ~/.claude/.env.tokens)"
  else
    echo "  (gh não instalado — sem visibilidade de PR. Instale: brew install gh && gh auth login; ou 'git config git-sync.tokenVar <VAR>' para a API)"
  fi
  hr
elif [[ "$NO_PR" -eq 0 ]]; then
  echo "### PRs abertos (gh)"
  [[ -n "$GH_CONTA_NOTA" ]] && echo "$GH_CONTA_NOTA"
  [[ -n "$GH_TOKEN_ORIGEM" ]] && echo "(autenticado pelo $GH_TOKEN_ORIGEM do repo: nenhuma conta do keyring do gh enxerga este repositório)"
  if command -v gh >/dev/null 2>&1; then
    if [[ "$TEAM" -eq 1 ]]; then
      PR_FIELDS='number,title,author,headRefName,baseRefName,isDraft,mergeable,reviewDecision,updatedAt'
      PR_JQ='.[] | "  #\(.number) \(if .isDraft then "[DRAFT] " else "" end)\(.title)\n        \(.headRefName) → \(.baseRefName) | autor=\(.author.login) | mergeable=\(.mergeable) | review=\(.reviewDecision // "—") | atualizado=\(.updatedAt)"'
      if PR_OUT="$(gh pr list --state open --limit 30 --json "$PR_FIELDS" --jq "$PR_JQ" 2>&1)"; then
        if [[ -n "$PR_OUT" ]]; then printf '%s\n' "$PR_OUT"; else echo "  (nenhum PR aberto)"; fi
      else
        echo "  (gh pr list falhou — 'gh auth status' mostra a conta ativa; o repo pode estar noutra)"
        printf '  %s\n' "$PR_OUT"
      fi
    else
      if PR_OUT="$(gh pr list --limit 20 2>&1)"; then
        if [[ -n "$PR_OUT" ]]; then printf '%s\n' "$PR_OUT"; else echo "  (nenhum PR aberto)"; fi
      else
        echo "  (gh pr list falhou — 'gh auth status' mostra a conta ativa; o repo pode estar noutra)"
        printf '  %s\n' "$PR_OUT"
      fi
    fi
  else
    echo "(gh não instalado — sem visibilidade de PR. Instale: brew install gh && gh auth login)"
  fi
  hr
fi

if [[ "$TEAM" -eq 1 ]]; then
  echo "### time (repo compartilhado)"

  ME_NAME="$(git config user.name 2>/dev/null || echo '?')"
  ME_MAIL="$(git config user.email 2>/dev/null || echo '?')"
  GH_LOGIN=""
  if [[ "$NO_GH" -eq 0 ]] && command -v gh >/dev/null 2>&1; then
    GH_LOGIN="$(gh api user -q .login 2>/dev/null || true)"
  fi
  echo "eu:       $ME_NAME <$ME_MAIL>${GH_LOGIN:+ | gh: $GH_LOGIN}"
  echo "autores em $ORIGIN_DEFAULT (30d): $TEAM_AUTHOR_N"
  printf '%s\n' "$TEAM_AUTHORS" | sed 's/^/  - /'
  echo

  CUR_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
  BASE="$(git merge-base HEAD "$ORIGIN_DEFAULT" 2>/dev/null || true)"

  echo "--- novidades em $ORIGIN_DEFAULT desde a base de '$CUR_BRANCH' ---"
  if [[ -z "$BASE" ]]; then
    echo "  (sem base comum — não dá pra comparar)"
  else
    NEW_LOG="$(git log --format='  %h  %<(18,trunc)%an %<(15,trunc)%ar %s' "$BASE..$ORIGIN_DEFAULT" 2>/dev/null | awk 'NR<=25' || true)"
    if [[ -n "$NEW_LOG" ]]; then
      printf '%s\n' "$NEW_LOG"
    else
      echo "  (nenhum — você está na ponta da $DEFAULT_BRANCH)"
    fi
  fi
  echo

  echo "--- branches remotas ativas (últimos ${TEAM_SINCE_DAYS}d) ---"
  CUTOFF="$(date -u -v-"${TEAM_SINCE_DAYS}"d +%s 2>/dev/null || date -u -d "${TEAM_SINCE_DAYS} days ago" +%s 2>/dev/null || echo 0)"
  ACTIVE_BR="$(git for-each-ref --sort=-committerdate refs/remotes/origin \
      --format='%(refname:short)|%(committerdate:unix)|%(committerdate:relative)|%(authorname)|%(subject)' 2>/dev/null \
    | awk -F'|' -v cutoff="${CUTOFF:-0}" '
        $1 != "origin/HEAD" && $1 != "origin" && ($2+0) >= cutoff {
          rest = $5; for (i = 6; i <= NF; i++) rest = rest "|" $i
          printf "  %-34s %-17s %-20s %s\n", $1, $3, $4, rest
        }' \
    | awk 'NR<=25' || true)"
  # refspec estreito: origin/<b> que o GitHub apagou não é branch ativa
  if [[ "$REFSPEC_TODAS" -eq 0 && "$VIVAS_OK" -eq 1 && -n "$ACTIVE_BR" ]]; then
    ACTIVE_BR="$(printf '%s\n' "$ACTIVE_BR" | while IFS= read -r _l; do
      _rb="$(printf '%s' "$_l" | awk '{print $1}')"
      if remota_viva "${_rb#origin/}"; then printf '%s\n' "$_l"; fi
    done)"
  fi
  if [[ -n "$ACTIVE_BR" ]]; then printf '%s\n' "$ACTIVE_BR"; else echo "  (nenhuma)"; fi
  echo

  if [[ "$NO_PR" -eq 0 && "$NO_GH" -eq 0 ]] && command -v gh >/dev/null 2>&1; then
    echo "--- PRs mergeados nos últimos ${TEAM_SINCE_DAYS}d (explicam por que a $DEFAULT_BRANCH mudou) ---"
    MERGED_JQ=".[] | select((.mergedAt // \"\") != \"\") | select((.mergedAt|fromdateiso8601) >= ${CUTOFF:-0}) | \"  #\(.number) \(.title) — \(.author.login) | \(.headRefName) | merged \(.mergedAt[0:10])\""
    # --search filtra no servidor: sem ele o --limit devolve os 30 mais recentes de qualquer
    # época, e num repo movimentado o filtro de data do jq perde o que passou dos 30.
    MERGED_SINCE="$(date -u -v-"${TEAM_SINCE_DAYS}"d +%Y-%m-%d 2>/dev/null || date -u -d "${TEAM_SINCE_DAYS} days ago" +%Y-%m-%d 2>/dev/null || true)"
    if MERGED_OUT="$(gh pr list --state merged --limit 30 ${MERGED_SINCE:+--search "merged:>=$MERGED_SINCE"} \
        --json number,title,author,headRefName,mergedAt \
        --jq "$MERGED_JQ" 2>&1)"; then
      if [[ -n "$MERGED_OUT" ]]; then printf '%s\n' "$MERGED_OUT"; else echo "  (nenhum)"; fi
    else
      echo "  (gh indisponível para PRs mergeados)"
    fi
    echo
  fi

  echo "--- risco de conflito: arquivos tocados dos DOIS lados ---"
  if [[ -z "$BASE" ]]; then
    echo "  (sem base comum — não avaliado)"
  elif [[ "$BASE" == "$(git rev-parse "$ORIGIN_DEFAULT" 2>/dev/null)" ]]; then
    # Base no tip: o que a default tem já está nos seus arquivos, e nenhum conflito é
    # possível. Dizer "nada" com todas as letras evita o conselho de sincronizar o que já
    # está sincronizado (falso positivo medido em 17/09/2026 num script que caía na janela
    # de atividade quando o lado deles vinha vazio).
    echo "  (em dia com $ORIGIN_DEFAULT — nada a sincronizar)"
  else
    THEIRS_F="$(git diff --name-only "$BASE" "$ORIGIN_DEFAULT" 2>/dev/null | sort -u || true)"
    MINE_F="$( { git diff --name-only "$BASE" HEAD 2>/dev/null || true
                 git diff --name-only 2>/dev/null || true
                 git diff --cached --name-only 2>/dev/null || true
                 git ls-files --others --exclude-standard 2>/dev/null || true
               } | grep -v '^$' | sort -u || true)"
    if [[ -z "$THEIRS_F" || -z "$MINE_F" ]]; then
      echo "  (nenhum)"
    else
      OVERLAP="$(comm -12 <(printf '%s\n' "$MINE_F") <(printf '%s\n' "$THEIRS_F") || true)"
      if [[ -n "$OVERLAP" ]]; then
        printf '%s\n' "$OVERLAP" | sed 's/^/  ⚠ /'
        echo "  → sincronize com $ORIGIN_DEFAULT ANTES de mexer nesses arquivos"
      else
        echo "  (nenhum)"
      fi
    fi
  fi
  hr
fi

# Squash merge nunca faz o commit da branch virar ancestral de origin/<default>:
# `branch -d` e `merge-base --is-ancestor` recusam trabalho que JÁ está inteiro em main.
# A prova real é o PR.
#
# Cache em arquivo, não em array associativo: o bash do macOS é 3.2 e lá
# `declare -A` degrada CALADO para array indexado — toda chave vira índice 0 e
# uma branch sem PR herdaria o número da última consultada (= -D em trabalho vivo).
MERGED_PR_CACHE=""
trap '[[ -n "$MERGED_PR_CACHE" ]] && rm -f "$MERGED_PR_CACHE"' EXIT
# Uma consulta por branch devolve número E head do PR. O head é o que separa "tudo que
# está aqui foi mergeado" de "continuou commitando depois do merge": fora do caso [gone],
# o -D só acontece com os dois iguais. Um gh que responda só o número (fake de teste
# antigo, API sem o campo) deixa o head vazio, e vazio nunca prova nada.
merged_pr_lookup() {
  # template com XXXXXX: `mktemp -t <prefixo>` é forma do macOS e o GNU coreutils recusa
  [[ -n "$MERGED_PR_CACHE" ]] || MERGED_PR_CACHE="$(mktemp "${TMPDIR:-/tmp}/gitsync-pr.XXXXXX")"
  local b="$1" hit line="" n="" oid="" rel=""
  hit="$(awk -F'\t' -v k="$b" '$1==k{print $2 "\t" $3 "\t" $4; found=1; exit} END{if(!found) exit 1}' \
         "$MERGED_PR_CACHE" 2>/dev/null)" && { printf '%s' "$hit"; return; }
  if [[ "$GH_CLEANUP_OK" -eq 1 ]] && line="$(pr_mergeado_consulta "$b")"; then
    n="$(campo "$line" 1)"; oid="$(campo "$line" 2)"; rel="$(campo "$line" 3)"
  fi
  printf '%s\t%s\t%s\t%s\n' "$b" "$n" "$oid" "$rel" >> "$MERGED_PR_CACHE"
  printf '%s\t%s\t%s' "$n" "$oid" "$rel"
}
merged_pr_num() { merged_pr_lookup "$1" | cut -f1; }
merged_pr_oid() { merged_pr_lookup "$1" | cut -f2; }
merged_pr_rel() { merged_pr_lookup "$1" | cut -f3; }   # release do trem; vazio = PR mergeado

GH_CLEANUP_OK=0
if [[ "$CLEANUP_DRY" -eq 1 ]]; then
  detectar_backend_pr
  [[ "$PR_BACKEND" != none ]] && GH_CLEANUP_OK=1
fi

if [[ "$CLEANUP_DRY" -eq 1 ]]; then
  echo "### cleanup candidates"
  [[ "$NO_PR" -eq 1 && -n "$GH_CONTA_NOTA" ]] && echo "$GH_CONTA_NOTA"
  [[ "$NO_PR" -eq 1 && -n "$GH_TOKEN_ORIGEM" ]] && echo "(autenticado pelo $GH_TOKEN_ORIGEM do repo: nenhuma conta do keyring do gh enxerga este repositório)"

  echo "--- branches com upstream gone ---"
  GONE_BRANCHES=()
  while IFS= read -r b; do
    [[ -n "$b" ]] && GONE_BRANCHES+=("$b")
  done < <(git for-each-ref --format='%(refname:short)|%(upstream:track)' refs/heads | awk -F'|' '$2=="[gone]"{print $1}')
  if [[ ${#GONE_BRANCHES[@]} -eq 0 ]]; then
    echo "  (none)"
  else
    for b in "${GONE_BRANCHES[@]}"; do
      if git merge-base --is-ancestor "$b" "$ORIGIN_DEFAULT" 2>/dev/null; then
        echo "  $b — mergeada (branch -d resolve)"
      else
        # O PR achado pelo nome não prova que levou tudo: commit feito depois do merge,
        # sem push, só existe nesta branch. Mesma prova do passo (3): tip igual ao head do
        # PR ou contido nele (relacao_head_pr).
        _pr="$(merged_pr_num "$b")"
        _r="$(merged_pr_rel "$b")"
        if [[ -n "$_pr" ]]; then
          _rel="$(relacao_head_pr "$(git rev-parse "$b" 2>/dev/null || true)" "$(merged_pr_oid "$b")" "$_pr")"
          case "$_rel" in
            igual|contido) echo "  $b — SQUASH de $(rotulo_pr "$_pr" "$_r"), $(prova_head_pr "$_rel") → candidata a -D" ;;
            *)             echo "  $b — ! $(motivo_head_pr "$_rel" "$_pr" "$_r"): preservada" ;;
          esac
        elif [[ "$GH_CLEANUP_OK" -eq 1 ]]; then
          echo "  $b — ! sem PR merged: pode ter trabalho exclusivo, confira antes"
        else
          echo "  $b — (sem prova de PR — nem gh nem token da API: será só skipada)"
        fi
      fi
    done
  fi

  # [gone] depende de a ref remota ter sido apagada no merge. Branch mergeada por PR cujo
  # remoto sobreviveu (o `gh pr merge --delete-branch` quebra depois do merge quando roda de
  # dentro de um worktree) ou que nunca teve upstream fica com track vazio e não aparecia
  # aqui — 10 no kit mentorados e 5 num projeto de cliente em 03/09/2026, todas resíduo. A
  # prova continua sendo o PR; aqui exige-se também o tip igual ao head do PR ou contido
  # nele, porque commit depois do merge é trabalho, não resíduo. Uma chamada ao gh por
  # branch, cacheada.
  echo "--- branches com PR mergeado e remoto vivo ou sem upstream ---"
  MERGED_ALIVE=()
  if [[ "$GH_CLEANUP_OK" -eq 1 ]]; then
    _listadas=0
    _checked="$(git worktree list --porcelain | awk '/^branch /{sub(/^branch refs\/heads\//,""); print}')"
    while IFS='|' read -r b track; do
      { [[ -z "$b" || "$track" == "[gone]" ]] || eh_base_ou_canal "$b"; } && continue
      printf '%s\n' "$_checked" | grep -qxF "$b" && continue
      _pr="$(merged_pr_num "$b")"
      _r="$(merged_pr_rel "$b")"
      [[ -n "$_pr" ]] || continue
      _listadas=1
      _rel="$(relacao_head_pr "$(git rev-parse "$b" 2>/dev/null || true)" "$(merged_pr_oid "$b")" "$_pr")"
      _remoto=""
      if git rev-parse --verify --quiet "refs/remotes/origin/$b" >/dev/null 2>&1; then
        _viva=0; remota_viva "$b" || _viva=$?
        case "$_viva" in
          0) _remoto=" (remoto ainda existe: git push origin --delete $b)" ;;
          2) _remoto=" (origin/$b local, sem confirmar no GitHub: git push origin --delete $b)" ;;
        esac
      fi
      case "$_rel" in
        igual|contido)
          echo "  $b — $(rotulo_pr "$_pr" "$_r"), $(prova_head_pr "$_rel") → candidata a -D$_remoto"
          MERGED_ALIVE+=("$b") ;;
        *) echo "  $b — ! $(motivo_head_pr "$_rel" "$_pr" "$_r"): preservada$_remoto" ;;
      esac
    done < <(git for-each-ref --format='%(refname:short)|%(upstream:track)' refs/heads)
    [[ "$_listadas" -eq 0 ]] && echo "  (none)"
  else
    echo "  (sem prova de PR — nem gh nem token da API: nada a listar)"
  fi

  # Branch que só existe no remoto — a local foi apagada, o remoto sobreviveu ao merge — não
  # tinha seção, e uma dessas, com os commits já no squash, só aparecia numa auditoria manual.
  # "Sua" é nome + e-mail do autor iguais aos do clone: dois autores podem commitar com o
  # mesmo e-mail. Só lista — apagar remoto é decisão da pessoa, então sai o comando, nunca a
  # execução.
  echo "--- branches remotas suas sem cópia local ---"
  _eu="$(git config user.name 2>/dev/null || true) <$(git config user.email 2>/dev/null || true)>"
  _listadas=0
  while IFS= read -r rb; do
    b="${rb#origin/}"
    { [[ -z "$b" || "$rb" == "origin" || "$b" == "HEAD" ]] || eh_base_ou_canal "$b"; } && continue
    git show-ref --verify --quiet "refs/heads/$b" && continue
    _autores="$(git log --no-merges --format='%an <%ae>' "$ORIGIN_DEFAULT..$rb" 2>/dev/null | sort -u)"
    [[ -n "$_autores" ]] || _autores="$(git log -1 --format='%an <%ae>' "$rb" 2>/dev/null)"
    [[ "$_autores" == "$_eu" ]] || continue
    _listadas=1
    _viva=0; remota_viva "$b" || _viva=$?   # set -e: o status sai pelo ||
    if [[ "$_viva" -eq 1 ]]; then
      echo "  $b — origin/$b é cópia local velha: o GitHub já não tem essa branch, e o fetch deste clone não a atualiza → git branch -rd origin/$b"
      continue
    fi
    _nc=""; [[ "$_viva" -eq 2 ]] && _nc=" (sem confirmar no GitHub que ela ainda existe)"
    _tip="$(git rev-parse "$rb" 2>/dev/null || true)"
    if git merge-base --is-ancestor "$rb" "$ORIGIN_DEFAULT" 2>/dev/null; then
      echo "  $b — já contida em $ORIGIN_DEFAULT → git push origin --delete $b$_nc"
    elif [[ "$GH_CLEANUP_OK" -ne 1 ]]; then
      echo "  $b — (sem prova de PR — nem gh nem token da API)"
    else
      _pr="$(merged_pr_num "$b")"
      _r="$(merged_pr_rel "$b")"
      if [[ -n "$_pr" ]]; then
        _rel="$(relacao_head_pr "$_tip" "$(merged_pr_oid "$b")" "$_pr")"
        case "$_rel" in
          igual)    echo "  $b — $(rotulo_pr "$_pr" "$_r"), head == tip → git push origin --delete $b$_nc" ;;
          contido)  echo "  $b — $(rotulo_pr "$_pr" "$_r"), remota contida no head do PR → git push origin --delete $b$_nc" ;;
          avancou)  echo "  $b — ! $(rotulo_pr "$_pr" "$_r"), mas a remota avançou depois do head do PR: preservada" ;;
          divergiu) echo "  $b — ! $(rotulo_pr "$_pr" "$_r"), mas a remota divergiu do head do PR: preservada" ;;
          *)        echo "  $b — ! $(motivo_head_pr "$_rel" "$_pr" "$_r"): preservada" ;;
        esac
      else
        echo "  $b — ! sem PR merged (aberto, fechado ou nunca aberto): confira antes de apagar"
      fi
    fi
  done < <(git for-each-ref --format='%(refname:short)' refs/remotes/origin)
  [[ "$_listadas" -eq 0 ]] && echo "  (none)"

  echo "--- worktrees candidatos a remoção (clean + merged em $ORIGIN_DEFAULT + não locked + sem processo dentro) ---"
  WT_REMOVE=()
  if [[ ${#WT_PATHS[@]} -le 1 ]]; then
    echo "  (só o clone principal — nada a avaliar)"
  else
    coleta_cwds
    for wt in "${WT_PATHS[@]}"; do
      [[ "$wt" == "$MAIN_WT" ]] && continue
      [[ -d "$wt" ]] || continue
      wt_branch="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
      reason=""; nota=""; STALE_PID=""
      if [[ "$wt_branch" == "HEAD" ]]; then
        reason="detached HEAD — avaliar manualmente"
      elif eh_base_ou_canal "$wt_branch"; then
        reason="$wt_branch é a base ou o canal do repo — nunca candidata"
      elif is_locked "$wt" && ! lock_is_stale "$wt"; then
        reason="locked (sessão viva)"
      elif [[ "$CWD_OK" -ne 1 ]]; then
        reason="sem lsof nem /proc para ver se há processo dentro (fail-safe)"
      elif cwd_vivo "$wt"; then
        reason="cwd de processo vivo ($CWD_PROC)"
      elif [[ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]]; then
        reason="não-clean (dirty ou untracked)"
      elif ignorado_de_valor "$wt"; then
        if [[ -n "$ENV_DIF" ]]; then
          [[ "$ENV_DIF" == *" "* ]] && _v=diferem || _v=difere
          reason="$ENV_DIF $_v do clone principal (env ignorado: o remove o apagaria)"
        fi
        [[ -n "$ENV_REPO" ]] && reason="${reason:+$reason; }repo aninhado ignorado: $ENV_REPO (o remove o apagaria)"
        [[ -n "$IGN_OUTROS" ]] && reason="${reason:+$reason; }$IGN_OUTROS"
      elif sem_commit_proprio "$(git -C "$wt" rev-parse --verify -q HEAD 2>/dev/null)" "$wt_branch"; then
        reason="sem commit próprio (branch recém-criada ou só puxou a base)"
      elif ! git -C "$wt" merge-base --is-ancestor HEAD "$ORIGIN_DEFAULT" 2>/dev/null; then
        _pr="$(merged_pr_num "$wt_branch")"
        _r="$(merged_pr_rel "$wt_branch")"
        if [[ -n "$_pr" ]]; then
          _rel="$(relacao_head_pr "$(git -C "$wt" rev-parse HEAD 2>/dev/null || true)" "$(merged_pr_oid "$wt_branch")" "$_pr")"
          case "$_rel" in
            igual|contido) nota=" [squash: $(rotulo_pr "$_pr" "$_r"), $(prova_head_pr "$_rel")]" ;;
            *)             reason="$(motivo_head_pr "$_rel" "$_pr" "$_r")" ;;
          esac
        elif [[ "$GH_CLEANUP_OK" -eq 1 ]]; then
          reason="não mergeado em $ORIGIN_DEFAULT (e nenhum PR merged para '"'"'$wt_branch'"'"')"
        else
          reason="não mergeado em $ORIGIN_DEFAULT (sem prova de PR — nem gh nem token da API)"
        fi
      fi
      if [[ -z "$reason" ]]; then
        _stale_nota=""
        is_locked "$wt" && _stale_nota=" [lock stale — pid ${STALE_PID:-?} morto, será destravado]"
        echo "  CANDIDATO: $wt ($wt_branch)${nota:-}${_stale_nota}"
        WT_REMOVE+=("$wt")
      else
        echo "  keep: $wt ($wt_branch) — $reason"
      fi
    done
  fi

  echo "--- branches locais atrás / gone (info) ---"
  git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads \
    | grep -E 'behind|gone' || echo "  (none with track info)"

  if [[ "$CLEANUP_APPLY" -eq 1 ]]; then
    echo
    echo "### cleanup APPLY"
    # 1) worktrees primeiro (libera as branches deles para o -d abaixo)
    if [[ ${#WT_REMOVE[@]} -eq 0 ]]; then
      echo "  (nenhum worktree candidato)"
    else
      for wt in "${WT_REMOVE[@]}"; do
        # lock stale só é destravado aqui, no apply — nunca no dry-run
        if is_locked "$wt" && lock_is_stale "$wt"; then
          git worktree unlock "$wt" >/dev/null 2>&1 \
            && echo "  unlocked $wt (lock stale — pid $STALE_PID morto)"
        fi
        if git worktree remove "$wt" >/dev/null 2>&1; then
          echo "  removed worktree $wt"
        else
          echo "  skip worktree $wt (git worktree remove recusou — não forço)"
        fi
      done
    fi
    git worktree prune
    echo "  worktree prune done"

    # 2) branches gone não checkoutadas em nenhum worktree restante
    CHECKED_OUT="$(git worktree list --porcelain | awk '/^branch /{sub(/^branch refs\/heads\//,""); print}')"
    if [[ ${#GONE_BRANCHES[@]} -gt 0 ]]; then
      for b in "${GONE_BRANCHES[@]}"; do
        [[ -z "$b" ]] && continue
        if printf '%s\n' "$CHECKED_OUT" | grep -qxF "$b"; then
          echo "  keep $b (checked out em worktree)"
          continue
        fi
        if git branch -d "$b" >/dev/null 2>&1; then
          echo "  deleted branch $b (-d)"
          continue
        fi
        # -d recusou: só o PR distingue squash-merge de trabalho de verdade — e só quando o
        # tip é o head dele ou está contido nele, senão o -D leva junto o commit feito depois
        # do merge. A decisão é a mesma do dry-run (relacao_head_pr).
        _pr="$(merged_pr_num "$b")"
        _r="$(merged_pr_rel "$b")"
        if [[ -n "$_pr" ]]; then
          _rel="$(relacao_head_pr "$(git rev-parse "$b" 2>/dev/null || true)" "$(merged_pr_oid "$b")" "$_pr")"
          case "$_rel" in
            igual|contido)
              if git branch -D "$b" >/dev/null 2>&1; then
                echo "  deleted branch $b (-D — squash de $(rotulo_pr "$_pr" "$_r"), $(prova_head_pr "$_rel"))"
              else
                echo "  skip $b (-D falhou)"
              fi ;;
            avancou) echo "  skip $b ($(motivo_head_pr "$_rel" "$_pr" "$_r") — commit sem cópia no GitHub)" ;;
            *)       echo "  skip $b ($(motivo_head_pr "$_rel" "$_pr" "$_r") — não deleto no escuro)" ;;
          esac
        elif [[ "$GH_CLEANUP_OK" -eq 1 ]]; then
          echo "  skip $b (nenhum PR merged encontrado — pode ter trabalho exclusivo; confira antes de -D)"
        else
          echo "  skip $b (sem prova de merge — nem gh nem token da API; não deleto no escuro)"
        fi
      done
    fi

    # 3) branches com PR mergeado e tip igual ao head ou contido nele, sem [gone] (remoto vivo ou sem upstream).
    #    Só o local: apagar o remoto de outra pessoa não é cleanup, é decisão — fica o comando.
    if [[ ${#MERGED_ALIVE[@]} -gt 0 ]]; then
      for b in "${MERGED_ALIVE[@]}"; do
        [[ -z "$b" ]] && continue
        if printf '%s\n' "$CHECKED_OUT" | grep -qxF "$b"; then
          echo "  keep $b (checked out em worktree)"
          continue
        fi
        _pr="$(merged_pr_num "$b")"
        _r="$(merged_pr_rel "$b")"
        _rel="$(relacao_head_pr "$(git rev-parse "$b" 2>/dev/null || true)" "$(merged_pr_oid "$b")" "$_pr")"
        case "$_rel" in
          igual|contido) ;;
          *) echo "  skip $b ($(motivo_head_pr "$_rel" "$_pr" "$_r"))"; continue ;;
        esac
        if git branch -D "$b" >/dev/null 2>&1; then
          echo "  deleted branch $b (-D — $(rotulo_pr "$_pr" "$_r"), $(prova_head_pr "$_rel"))"
        else
          echo "  skip $b (-D falhou)"
        fi
      done
    fi
  else
    echo
    echo "(dry-run — rode com --cleanup-apply após aprovação do usuário)"
  fi
  hr
fi

echo "### summary"
if [[ "$CLEANUP_DRY" -eq 0 ]]; then
  _nb="$(git for-each-ref --format='%(refname:short)' refs/heads | grep -cvxF -e "$DEFAULT_BRANCH" ${CANAL_BRANCH:+-e "$CANAL_BRANCH"} || true)"
  _nw=$(( ${#WT_PATHS[@]} - 1 ))
  if [[ "${_nb:-0}" -gt 0 || "$_nw" -gt 0 ]]; then
    echo "cleanup: ${_nb:-0} branch(es) local(is) além da $DEFAULT_BRANCH${CANAL_BRANCH:+ e da $CANAL_BRANCH} e $_nw worktree(s) — rode --cleanup-dry-run para ver o que já mergeou"
  fi
fi
echo "default=$DEFAULT_BRANCH tip=$DEFAULT_SHA${CANAL_BRANCH:+ canal=$CANAL_BRANCH}"
echo "updated=${#UPDATED[@]} skipped=${#SKIPPED[@]} avisos=${#WARNINGS[@]} untracked_entries=${#UNTRACKED_LINES[@]}"
echo "voltar_main=$VOLTAR_MAIN retorno=$RETURN_ACTION"
echo "status_only=$STATUS_ONLY team=$TEAM cleanup_dry=$CLEANUP_DRY cleanup_apply=$CLEANUP_APPLY"
if [[ ${#WARNINGS[@]} -gt 0 ]]; then
  echo "ATENÇÃO: ${#WARNINGS[@]} aviso(s) em '### avisos (ação sua)' — resolva antes de começar a codar."
fi
echo "DONE"
