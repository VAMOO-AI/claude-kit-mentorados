#!/usr/bin/env bash
# O plugin/scripts/espera-ci.sh só diz "verde" com tudo verde, e só refaz o que o GitHub cancelou sem máquina?
#
# Sem rede: o gh é um stub que devolve, a cada leitura dos runs, a próxima foto de uma cena, e aplica
# o --jq do script com o jq de verdade. Refazer um run cancelado por push novo derruba o run do push,
# e dizer verde cedo demais libera merge de commit vermelho: são os dois erros que esta suíte segura.
#
# Uso: bash tests/test-espera-ci.sh   (precisa de jq)
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
S="$RAIZ/plugin/scripts/espera-ci.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/espera-ci-teste.XXXXXX")"; trap 'rm -rf "$T"' EXIT
falhas=0
check() { if [ "$2" = ok ]; then printf '  ok    %s\n' "$1"; else printf '  FALHA %s\n' "$1"; falhas=$((falhas+1)); fi; }
[ -f "$S" ] || { echo "  FALHA $S não existe"; exit 1; }
command -v jq >/dev/null || { echo "  FALHA precisa de jq"; exit 1; }
export FIX="$T/fix" ESPERA_CI_PAUSA=0 ESPERA_CI_LEITURAS=25
A="$(printf 'a%.0s' 1 2 3 4 5 6 7 8 9 10)"
mkdir -p "$T/bin"

cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
# gh api <caminho> --jq <filtro>   |   gh run rerun <id> --repo <r> --failed
ulimit -S -f "$(ulimit -H -f)"   # o disco cheio de mentira (cheio, lá embaixo) é só para o script
echo "$*" >> "$FIX/gh.log"
n="$(cat "$FIX/n")"
case "$1 $2" in
  "run rerun") echo "$3" >> "$FIX/refeitos"; exit 0 ;;
  "api repos/org/x/actions/runs?"*) [ -d "$FIX/$((n+1))" ] && n=$((n+1)); echo "$n" > "$FIX/n"; echo . >> "$FIX/leituras"; a=runs ;;
  "api repos/org/x/actions/runs/"*) a="${2#*runs/}"; a="jobs-${a%%/*}" ;;
  "api repos/org/x/check-runs/"*) a="${2#*check-runs/}"; a="anot-${a%%/*}" ;;
  "api repos/org/x/commits/"*"/check-runs"*) a=checks ;;
  "api repos/org/x/commits/"*"/status") a=status ;;
  "api repos/org/x/commits/"*|"api repos/org/x/pulls/"*) a=head; [ "$n" = 0 ] && n=1 ;;
  *) echo "stub: $*" >&2; exit 9 ;;
esac
# Foto sem o arquivo é erro do GitHub: como no gh real, o corpo do erro sai no stdout, com rc 1.
[ -f "$FIX/$n/$a.json" ] || { echo '{"message":"Server Error","status":"502"}'; exit 1; }
jq -r "$4" "$FIX/$n/$a.json"
GH
chmod +x "$T/bin/gh"; export PATH="$T/bin:$PATH"

# cena <lista de fotos, em Python>. Jobs: "nome=conclusão:motivo; ...", com "-" para o que ainda roda.
cena() {
  rm -rf "$FIX"; mkdir -p "$FIX"; echo 0 > "$FIX/n"; : > "$FIX/refeitos"; : > "$FIX/leituras"
  python3 - "$FIX" "$1" <<'PY'
import json, os, sys
MOTIVO = {
    "fila": ["The job was not acquired by Runner of type hosted even after multiple attempts",
             "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."],
    "push": ["Canceling since a higher priority waiting request for ci-7 exists"],
    "mao": ["The run was canceled by @fulano."],
    "teto": ["The job running on runner X has exceeded the maximum execution time of 20 minutes."],
    "": []}
A, B = "a" * 40, "b" * 40

def run(status, conclusao, jobs, tent=1, id=10, wf=1, evento="pull_request", path=".github/workflows/ci.yml"):
    js = []
    for k, j in enumerate(x for x in jobs.split(";") if x.strip()):
        nome, c = j.strip().rsplit("=", 1)
        c, _, motivo = c.partition(":")
        js.append({"id": id * 1000 + tent * 100 + k, "name": nome, "conclusion": None if c == "-" else c, "motivo": motivo})
    return {"id": id, "workflow_id": wf, "event": evento, "path": path, "run_attempt": tent,
            "status": status, "conclusion": conclusao, "jobs": js}
def anda(jobs, **k): return run("in_progress", None, jobs, **k)
def cai(jobs, **k): return run("completed", "failure", jobs, **k)
def passa(**k): return run("completed", "success", "validate=success; macos (1)=success", **k)
def fila(tent=1): return cai("validate=success; macos (1)=cancelled:fila", tent=tent)
def codeql(): return run("completed", "success", "Analyze=success", id=20, wf=2, evento="dynamic", path="dynamic/github-code-scanning/codeql")

def foto(*runs, check="success", vercel=None, head=A, erro=""):
    arqs = {"runs": {"workflow_runs": [{k: v for k, v in r.items() if k != "jobs"} for r in runs]},
            "checks": {"check_runs": [
                {"app": {"slug": "github-advanced-security"}, "name": "CodeQL", "conclusion": check},
                {"app": {"slug": "github-actions"}, "name": "noturno", "conclusion": "failure"}]},
            "status": {"statuses": [{"state": vercel, "context": "Vercel"}] if vercel else []},
            "head": {"sha": head, "head": {"sha": head}}}
    for r in runs:
        arqs[f"jobs-{r['id']}"] = {"jobs": r["jobs"]}
        for j in r["jobs"]: arqs[f"anot-{j['id']}"] = [{"message": m} for m in MOTIVO[j["motivo"]]]
    return {n: x for n, x in arqs.items() if n.split("-")[0] != erro}

for n, arqs in enumerate(eval(sys.argv[2]), 1):
    os.mkdir(f"{sys.argv[1]}/{n}")
    for nome, x in arqs.items():
        with open(f"{sys.argv[1]}/{n}/{nome}.json", "w") as f: json.dump(x, f)
PY
}
linhas() { wc -l < "$FIX/$1" | tr -d ' '; }
roda() { out="$(bash "$S" "$@" 2>&1)"; rc=$?; refeitos="$(linhas refeitos)"; leituras="$(linhas leituras)"; }
# Disco cheio: com o limite de arquivo em 0, o script não consegue gravar nada em disco.
cheio() { out="$(trap '' XFSZ; ulimit -S -f 0; bash "$S" "$@" 2>&1)"; rc=$?; refeitos="$(linhas refeitos)"; }
espera() { # espera <nome> <rc> <refeitos> [texto na saída]
  if [ "$rc" = "$2" ] && [ "$refeitos" = "$3" ] && grep -qF -- "${4:-}" <<< "$out"; then check "$1" ok
  else check "$1" fail; printf '        queria rc=%s refeitos=%s "%s"; veio rc=%s refeitos=%s: %s\n' "$2" "$3" "${4:-}" "$rc" "$refeitos" "$out"; fi
}

echo "== verde =="
cena '[foto(passa(), codeql())]'; roda 7 org/x
espera "tudo verde sai 0, sem refazer nada" 0 0 "verde: aaaaaaa"
cena '[foto(passa())]'; roda "$A" org/x
espera "aceita commit no lugar do PR" 0 0 "verde: aaaaaaa"
check "com commit, não lê PR nenhum" "$(grep -q 'pulls/' "$FIX/gh.log" && echo fail || echo ok)"
cena '[foto(passa()), foto(passa(), anda("outro=-", id=30, wf=3)), foto(passa(), cai("outro=failure", id=30, wf=3))]'; roda 7 org/x
espera "workflow que só aparece na segunda leitura conta" 1 0 "outro=failure"
cena '[foto(anda("validate=success; windows-parte (0)=success")), foto(cai("validate=success; windows=failure"))]'; roda 7 org/x
espera "jobs verdes com o run em andamento ainda não é verde" 1 0 "windows=failure"
cena '[foto(cai("validate=failure"), passa(id=11))]'; roda 7 org/x
espera "vale o run mais novo do mesmo workflow" 0 0
cena '[foto(passa(), cai("noturno=failure", id=40, wf=4, evento="schedule"))]'; roda 7 org/x
espera "run agendado não é o CI do commit" 0 0

echo "== sem máquina: refaz =="
cena '[foto(fila()), foto(fila()), foto(anda("macos (1)=-", tent=2)), foto(passa(tent=2))]'; roda 7 org/x
espera "refaz uma vez só, mesmo com a lista ainda na tentativa velha" 0 1 "macos (1)"
check "refaz só o que falhou, no run certo" "$(grep -qx 'run rerun 10 --repo org/x --failed' "$FIX/gh.log" && echo ok || echo fail)"
cena '[foto(fila()), foto(passa(tent=2))]'; roda "$A" org/x
espera "com commit também refaz (é o caso da promoção)" 0 1
cena '[foto(fila(t)) for t in range(1, 9)]'; roda 7 org/x
espera "seis vezes sem máquina: para e sai 2" 2 6 "macos (1)"

echo "== o que parece falta de máquina e não é: não refaz =="
cena '[foto(run("completed", "cancelled", "macos (0)=cancelled:push; validate=cancelled:push"))]'; roda 7 org/x
espera "push novo cancelou: sai 2" 2 0 "macos (0)"
cena '[foto(run("completed", "cancelled", "macos (0)=cancelled:mao"))]'; roda 7 org/x
espera "cancelado à mão: sai 2" 2 0 "macos (0)"
cena '[foto(run("completed", "cancelled", ""))]'; roda 7 org/x
espera "run cancelado antes de criar job: sai 2" 2 0 "ci.yml"
cena '[foto(anda("macos (1)=-")), foto(fila(), head=B)]'; roda 7 org/x
espera "o PR recebeu push novo antes de refazer: sai 2" 2 0 "bbbbbbb"
cena '[foto(cai("macos (1)=cancelled")), foto(cai("macos (1)=cancelled:push"))]'; roda 7 org/x
espera "sem a anotação ainda, espera o motivo" 2 0 "cancelado por push"
cena '[foto(anda("macos (1)=cancelled:fila; validate=-")), foto(cai("macos (1)=cancelled:fila; validate=failure"))]'; roda 7 org/x
espera "com o resto rodando, não refaz ainda" 1 0 "validate=failure"
cena '[foto(cai("windows=cancelled:teto"))]'; roda 7 org/x
espera "job que rodou e passou do limite é vermelho" 1 0 "windows=cancelled"

echo "== vermelho: para na hora =="
cena '[foto(anda("validate=failure; macos (1)=-")), foto(passa())]'; roda 7 org/x
espera "teste vermelho com o resto rodando sai 1" 1 0 "validate=failure"
check "já na primeira leitura" "$([ "$leituras" = 1 ] && echo ok || echo fail)"
cena '[foto(passa(), check=None)] * 3 + [foto(passa(), check="failure")]'; roda 7 org/x
espera "check de fora do Actions (CodeQL) conta, e pendente não é verde" 1 0 "CodeQL=failure"
cena '[foto(passa(), vercel="pending")] * 3 + [foto(passa(), vercel="failure")]'; roda 7 org/x
espera "commit status (Vercel) conta, e pendente não é verde" 1 0 "Vercel=failure"
cena '[foto(cai(""))]'; roda 7 org/x
espera "workflow inválido, sem job nenhum, é vermelho" 1 0 "ci.yml=failure"

echo "== sem veredito =="
cena '[foto()]'; roda 7 org/x
espera "commit sem run nenhum: sai 2" 2 0 "nenhum CI"
cena '[foto(codeql())]'; roda 7 org/x
espera "só o CodeQL não é CI: sai 2" 2 0 "nenhum CI"
cena '[foto(passa()), foto(passa(), head=B)]'; roda 7 org/x
espera "verde de commit que não é mais o do PR: sai 2" 2 0 "bbbbbbb"
cena '[foto(passa(), erro="runs"), foto(cai("validate=failure"), erro="jobs"), foto(fila(), erro="anot"), foto(passa(), erro="checks"),
       foto(passa(), erro="status"), foto(passa(), erro="head"), foto(passa())]'; roda 7 org/x
espera "erro do GitHub em qualquer leitura pede outra, nunca veredito" 0 0
cena '[foto(erro="runs")]'; roda 7 org/x
espera "GitHub fora do ar o tempo todo: sai 2, sem dizer que não há CI" 2 0 "não respondeu"
cena '[foto(erro="head")]'; roda 7 org/x
espera "PR que não existe: sai 2" 2 0 "não achei 7"
check "sem esperar CI nenhum" "$([ "$leituras" = 0 ] && echo ok || echo fail)"
cena '[f for _ in range(11) for f in (foto(anda("validate=-")), foto())] + [foto(passa())]'; roda 7 org/x
espera "run que some da lista de vez em quando não vira falta de CI" 0 0 "verde"
# O bash 3.2 do macOS grava todo <<< em arquivo temporário: com o disco cheio a leitura sairia vazia e o
# script seguiria como se não houvesse nada. No bash novo, do CI, o <<< curto usa pipe: lá estes três
# passam também com o defeito.
cena '[foto(cai("validate=failure"))]'; cheio 7 org/x
espera "disco cheio: vermelho continua vermelho" 1 0 "validate=failure"
cena '[foto(passa(), check="failure")]'; cheio 7 org/x
espera "disco cheio: check de fora vermelho continua vermelho" 1 0 "CodeQL=failure"
cena '[foto(fila()), foto(passa(tent=2))]'; cheio 7 org/x
espera "disco cheio: refaz o que ficou sem máquina e fecha verde" 0 1 "verde"
cena '[foto(anda("validate=-"))]'; ESPERA_CI_LEITURAS=3 roda 7 org/x
espera "não terminou no prazo: sai 2 e diz o que faltava" 2 0 "faltava: ci.yml"
roda; check "sem argumento: uso, sai 2" "$([ "$rc" = 2 ] && grep -q '^uso:' <<< "$out" && echo ok || echo fail)"
roda main org/x; check "nome de branch: uso, sai 2" "$([ "$rc" = 2 ] && grep -q '^uso:' <<< "$out" && echo ok || echo fail)"

echo
if [ "$falhas" -eq 0 ]; then echo "tudo verde"; else echo "$falhas falha(s)"; exit 1; fi
