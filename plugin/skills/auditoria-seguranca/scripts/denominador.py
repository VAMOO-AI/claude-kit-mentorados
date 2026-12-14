#!/usr/bin/env python3
"""denominador.py: o que cada grep da auditoria-seguranca vai varrer, e quantos handlers o repo expõe.

"Nenhum achado" só vale com a conta do que foi olhado. Este script faz duas contas que o
modelo não deve fazer de cabeça, e as faz num só passe, read-only e sem rede:

  1. arquivos por grupo de extensão, por categoria (A1 a A6): o universo de cada grep. Zero
     sai escrito como zero ("ZERO: nada a varrer"), nunca calado;
  2. a superfície, um tipo por arquivo: rota do App Router, pages/api, Server Action, Edge
     Function do Supabase e nó de entrada (webhook, formTrigger, chatTrigger, mcpTrigger) de
     workflow n8n exportado no repo. A soma dos tipos é o piso do total da A3.

Uso (python3 -I, a partir da raiz do app; nunca copiado para o repo do cliente):

  denominador.py [--root DIR] [--json] [--handlers] [--lista ARQ]
                 [--varridos CAT.GRUPO] [--grupos] [--gravar FINDINGS]

  sem modo         pré-voo em texto (TSV)
  --json           o objeto que a chave `denominador` do findings.json leva
  --handlers       a lista `tipo<TAB>arquivo[<TAB>obs]`, depois `tipo<TAB>N` por tipo
  --lista ARQ      grava só as linhas da lista em ARQ (fora do repo auditado, ex.: /tmp)
  --varridos C.G   imprime `arquivos varridos: N` do grupo (ex.: A5.sinks), sem ler conteúdo
  --grupos         os grupos de extensão por categoria, sem tocar o disco
  --gravar ARQ     recalcula e grava a chave `denominador` em docs/security-audit/ do --root

Exit 0 sempre que varreu (zero é dado); 2 para uso errado ou recusa; 3 para erro interno
inesperado (sem traceback).

Fora da contagem (a auditoria não se audita): `docs/security-audit/` do --root e do toplevel do
git do --root, e `docs/security-audit/` em qualquer profundidade que tenha cara de pasta da
auditoria (findings.json, gerar-relatorio.py ou recibos/); o cwd não entra na conta. Também fora:
as pastas de build (dist, build, out, coverage, .turbo, .open-next) na raiz do --root e na de
cada sub-app (pai com package.json). A poda de sub-app nunca é calada: pasta podada com arquivo
de código sai como `AVISO podado: <pasta> (N arquivo(s) de código)` no pré-voo e no --handlers
(N para de contar em 10000).

Teto da saída: `--handlers` imprime até 2.000 linhas de lista (as contagens por tipo seguem
exatas) e o arquivo da `--lista` leva até 20.000; passou, uma linha AVISO diz quantas ficaram de fora.

Segurança: arquivo `*.env*` nunca é aberto; symlink não conta nem é lido; do repo auditado só
saem caminho relativo, contagem e, no n8n, o nome do nó saneado (nunca `parameters.path`).
Todo texto do alvo sai sem controle, bidi nem invisível, e cortado em 400 caracteres.
O único subprocess é o `git rev-parse` (HEAD e --show-toplevel).
"""
import fnmatch
import json
import os
import re
import stat
import subprocess
import sys
import tempfile

VERSAO = 1
TIPOS = ("rota-app-router", "pages-api", "server-action", "edge-function", "n8n-webhook")

# Poda: PODA_SEMPRE em qualquer profundidade; PODA_NA_RAIZ só quando o pai é o --root (saída de
# build e cópia de worktree); as pastas de build também na raiz de cada sub-app (pai com package.json).
PODA_SEMPRE = frozenset(["node_modules", ".next", ".git", ".vercel", "venv", ".venv", "__pycache__"])
PODA_NA_RAIZ = frozenset(["dist", "build", "coverage", "out", ".turbo", ".open-next", ".claude"])
PODA_NO_SUBAPP = PODA_NA_RAIZ - frozenset([".claude"])

# (categoria, grupo, globs, include|extra). `include` tem de bater com os --include do grep do
# reference (teste de paridade); `extra` é só do script. A4 conta pelo NOME do arquivo.
GRUPOS = (
    ("A1", "codigo", ("*.ts", "*.js", "*.py", "*.rb", "*.go"), "include"),
    ("A1", "sql", ("*.sql",), "extra"),
    ("A2", "front", ("*.tsx", "*.jsx", "*.vue", "*.svelte"), "include"),
    ("A2", "servidor", ("*.ts", "*.js", "*.py", "*.rb"), "include"),
    ("A2", "papel", ("*.ts", "*.tsx", "*.js", "*.jsx", "*.mjs", "*.cjs"), "include"),
    ("A3", "handlers", ("*.ts", "*.js", "*.py", "*.rb", "*.go"), "include"),
    ("A3", "gateway", ("*.ts", "*.tsx", "*.js", "*.mjs"), "include"),
    ("A3", "ssrf", ("*.ts", "*.tsx", "*.js", "*.mjs", "*.py"), "include"),
    ("A3", "sql", ("*.sql",), "extra"),
    ("A4", "config", ("*.yml", "*.yaml", "*.env*", "*.md"), "include"),
    ("A5", "sinks", ("*.tsx", "*.jsx", "*.vue", "*.svelte", "*.html", "*.erb", "*.py"), "include"),
    ("A5", "html-servidor", ("*.ts", "*.js"), "include"),
    ("A6", "codigo", ("*.ts", "*.js", "*.py", "*.json"), "include"),
)
CATEGORIAS = ("A1", "A2", "A3", "A4", "A5", "A6")

MAX_CODIGO = 2 * 1024 * 1024
MAX_JSON = 20 * 1024 * 1024
ESPIA_JSON = 1024 * 1024
MAX_LINHAS = 2000            # linhas de lista no stdout do --handlers
MAX_LINHAS_LISTA = 20000     # linhas no arquivo da --lista
MAX_ANINHAMENTO = 100        # JSON mais fundo que isto é ilegível, igual em toda versão do Python
MAX_CAMPO = 400              # texto do alvo impresso é cortado aqui
MAX_PODADO = 10000           # arquivos de código contados dentro de uma pasta de build podada
MAX_VISTOS_PODADO = 100000   # entradas lidas dentro dela (a conta não custa a árvore inteira)
MAX_AVISOS_PODADO = 100      # linhas AVISO podado: no texto (o resumo conta todas)
MARCAS_AUDITORIA = ("findings.json", "gerar-relatorio.py", "recibos")

EXT_CODIGO = (".ts", ".tsx", ".js", ".jsx", ".mjs")
EXT_EDGE = (".ts", ".tsx", ".js", ".mjs", ".mts")
ROTAS = frozenset(["route." + e for e in ("ts", "tsx", "js", "jsx", "mjs")])
GATILHOS_N8N = ("webhook", "formTrigger", "chatTrigger", "mcpTrigger")
AUTH_N8N = frozenset(["none", "basicAuth", "headerAuth", "jwtAuth", "n8nUserAuth"])
MARCAS_N8N = ("n8n-nodes-base.", "n8n-nodes-langchain.")
FRAMEWORKS = ("@remix-run/", "@sveltejs/kit", "nuxt", "astro", "@trpc/server", "graphql",
              "@apollo/server", "graphql-yoga", "flask")

RE_TESTE = re.compile(r"\.(test|spec)\.|__tests__")
RE_USE_SERVER = re.compile(r"""['"]use server['"]""")
RE_VERBO = re.compile(r"(?<![A-Za-z0-9_])(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)(?![A-Za-z0-9_])")
# `[^\S\n]*` é "espaço sem quebra de linha": com `\s*` e re.M cada linha em branco relia o resto do
# arquivo e 80 mil linhas custavam ~35 s.
RE_EXPORT = re.compile(r"^[^\S\n]*export\s+(async\s+)?(function|const)\b", re.M)
RE_N8N = re.compile(r"\bn8n\b", re.I)
# C0, DEL e C1; U+00AD, U+034F, U+180E; invisíveis e marcas de direção (U+200B-200F, 2028-202E,
# 2060-2064, 2066-2069, FEFF, FFF9-FFFB); surrogate solto (nome de arquivo fora de UTF-8); bloco Tags.
RE_CONTROLE = re.compile("[\x00-\x1f\x7f-\x9f­͏᠎​-‏ -‮"
                         "⁠-⁤⁦-⁩﻿￹-￻\ud800-\udfff\U000e0000-\U000e007f]")
RE_NOME_PY = re.compile(r"[A-Za-z0-9_.\-]+")
RE_STR_JSON = re.compile(r'"[^"\\]*(?:\\.[^"\\]*)*"', re.S)
RE_COLCHETE = re.compile(r"[\[\]{}]")
RE_DIGITOS = re.compile(r"(?<![0-9])[0-9]{4000}")

MSG_GRAVAR = "--gravar: só escreve em docs/security-audit/ do --root"
MSG_GRAVAR_AUSENTE = "--gravar: arquivo não existe: escreva o findings.json antes"
MSG_GRAVAR_LEITURA = "--gravar: o arquivo não é um objeto JSON legível (inválido, grande ou aninhado demais)"
MSG_LISTA = "--lista: grave fora do repo auditado (ex.: /tmp)"


def sai(msg):
    print(msg, file=sys.stderr)
    sys.exit(2)


def limpa(s):
    """todo texto impresso: controle, bidi e invisível viram espaço, e o campo é cortado (nome de arquivo e de nó é dado do alvo)."""
    return RE_CONTROLE.sub(" ", str(s)[:MAX_CAMPO])


def eh_env(nome):
    return fnmatch.fnmatchcase(nome, "*.env*")


def git(pasta, *args):
    """saída do `git -C pasta ...` ou None (sem git, fora de repo, erro)."""
    try:
        r = subprocess.run(["git", "-C", pasta] + list(args), stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", errors="surrogateescape").strip()


def toplevel(pasta):
    t = git(pasta, "rev-parse", "--show-toplevel")
    return os.path.realpath(t) if t else None


def dentro(a, base):
    return a == base or a.startswith(base.rstrip(os.sep) + os.sep)


# ───────────────────────────── caminhada

def pastas_da_auditoria(raiz):
    """docs/security-audit/ do --root e do toplevel do git do --root (o cwd não entra: o número não muda com ele)."""
    bases = set([raiz])
    top = toplevel(raiz)
    if top:
        bases.add(top)
    return set(os.path.join(b, "docs", "security-audit") for b in bases)


def tem_cara_de_auditoria(cam):
    """pasta de auditoria: findings.json, gerar-relatorio.py (arquivos) ou recibos/ (pasta) dentro dela."""
    for m in MARCAS_AUDITORIA:
        try:
            st = os.lstat(os.path.join(cam, m))
        except OSError:
            continue
        if stat.S_ISDIR(st.st_mode) if m == "recibos" else stat.S_ISREG(st.st_mode):
            return True
    return False


_EXT_CODIGO_PODA = None


def eh_codigo(nome):
    """arquivo de código para o aviso de poda: extensões dos grupos, sem a config da A4 e sem *.json."""
    global _EXT_CODIGO_PODA
    if _EXT_CODIGO_PODA is None:
        _EXT_CODIGO_PODA = tuple(sorted(set(p for g in GRUPOS if g[0] != "A4" for p in g[2] if p != "*.json")))
    return any(fnmatch.fnmatchcase(nome, p) for p in _EXT_CODIGO_PODA)


def codigo_na_pasta(pasta):
    """(n, truncado): arquivos de código sob a pasta podada. Para em MAX_PODADO e em MAX_VISTOS_PODADO entradas;
    sem symlink e sem as pastas de PODA_SEMPRE."""
    n = vistos = 0
    pilha = [pasta]
    while pilha:
        atual = pilha.pop()
        try:
            nomes = os.listdir(atual)
        except OSError:
            continue
        for nome in nomes:
            vistos += 1
            if vistos > MAX_VISTOS_PODADO:
                return n, True
            cam = os.path.join(atual, nome)
            try:
                st = os.lstat(cam)
            except OSError:
                continue
            if stat.S_ISREG(st.st_mode):
                if eh_codigo(nome):
                    n += 1
                    if n >= MAX_PODADO:
                        return n, True
            elif stat.S_ISDIR(st.st_mode) and nome not in PODA_SEMPRE:
                pilha.append(cam)
    return n, False


def caminhar(root, podados=None):
    """[(rel, caminho, tamanho)] dos arquivos regulares, sem symlink, com a poda de 1.1.

    Iterativa (os.walk recursa no Python <= 3.11 e estoura em árvore funda), em pré-ordem: arquivos
    do diretório e depois os subdiretórios, tudo em ordem alfabética. `podados`, se dado, recebe
    (rel, n, truncado) de cada pasta de build podada fora da raiz do --root que tem código dentro.
    """
    raiz = os.path.realpath(root)
    auditoria = pastas_da_auditoria(raiz)
    arqs = []
    pilha = [raiz]
    while pilha:
        dirpath = pilha.pop()
        try:
            nomes = sorted(os.listdir(dirpath))
        except OSError:
            continue
        arquivos, dirs = [], []
        for n in nomes:
            cam = os.path.join(dirpath, n)
            try:
                st = os.lstat(cam)
            except OSError:
                continue
            if stat.S_ISREG(st.st_mode):
                arquivos.append((n, cam, st.st_size))
            elif stat.S_ISDIR(st.st_mode):
                dirs.append(n)
        na_raiz = dirpath == raiz
        subapp = na_raiz or any(n == "package.json" for n, _c, _t in arquivos)
        for n, cam, tam in arquivos:
            arqs.append((os.path.relpath(cam, raiz).replace(os.sep, "/"), cam, tam))
        filhos = []
        for d in dirs:
            cam = os.path.join(dirpath, d)
            if d in PODA_SEMPRE or cam in auditoria:
                continue
            if na_raiz and d in PODA_NA_RAIZ:
                continue
            if subapp and d in PODA_NO_SUBAPP:
                if podados is not None:
                    n, trunc = codigo_na_pasta(cam)
                    if n:
                        podados.append((os.path.relpath(cam, raiz).replace(os.sep, "/"), n, trunc))
                continue
            if d == "security-audit" and os.path.basename(dirpath) == "docs" and tem_cara_de_auditoria(cam):
                continue
            filhos.append(cam)
        pilha.extend(reversed(filhos))
    return arqs


def contar_grupos(arqs):
    """(por_grupo[i], uniao{cat: n}): a categoria é a UNIÃO dos grupos (arquivo contado uma vez)."""
    por_grupo = [0] * len(GRUPOS)
    uniao = dict((c, 0) for c in CATEGORIAS)
    cache = {}
    for rel, _cam, _tam in arqs:
        nome = rel.rsplit("/", 1)[-1]
        if nome not in cache:
            cache[nome] = tuple(i for i, g in enumerate(GRUPOS)
                                if any(fnmatch.fnmatchcase(nome, p) for p in g[2]))
        idx = cache[nome]
        for i in idx:
            por_grupo[i] += 1
        for c in set(GRUPOS[i][0] for i in idx):
            uniao[c] += 1
    return por_grupo, uniao


# ───────────────────────────── leitura de conteúdo

def ler(cam):
    try:
        with open(cam, "rb") as f:
            return f.read().decode("utf-8", errors="ignore")
    except OSError:
        return None


def diretiva_no_topo(t):
    """'use server' é a primeira instrução do arquivo, depois de espaço e comentário (laço, não regex)."""
    i, n = 0, len(t)
    if t.startswith("﻿"):
        i = 1
    while i < n:
        if t[i].isspace():
            i += 1
        elif t.startswith("//", i):
            j = t.find("\n", i)
            i = n if j < 0 else j + 1
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            if j < 0:
                return False
            i = j + 2
        else:
            break
    return t.startswith(('"use server"', "'use server'"), i)


def nome_no(nome):
    """nome de nó do n8n é texto do alvo: 40 caracteres, e só letra, dígito, espaço, _, - e . passam."""
    s = str(nome)[:40]
    return "".join(c if (c.isalnum() or c in " _-.") else "?" for c in s)


def workflows_de(obj):
    def com_nos(w):
        return isinstance(w, dict) and isinstance(w.get("nodes"), list)
    if isinstance(obj, dict):
        if com_nos(obj):
            return [obj]
        dados = obj.get("data")
        return [w for w in dados if com_nos(w)] if isinstance(dados, list) else []
    if isinstance(obj, list):
        return [w for w in obj if com_nos(w)]
    return []


def nos_de_entrada(wf):
    """[(nome, sufixo, auth)] dos nós de entrada do workflow. Nunca lê `parameters.path`."""
    saida = []
    for no in wf["nodes"]:
        if not isinstance(no, dict) or not isinstance(no.get("type"), str):
            continue
        tipo = no["type"]
        suf = tipo.rsplit(".", 1)[-1] if "." in tipo else ""
        if suf not in GATILHOS_N8N:
            continue
        params = no.get("parameters")
        auth = params.get("authentication") if isinstance(params, dict) else None
        if auth is None:
            auth = "none"
        elif not isinstance(auth, str) or auth not in AUTH_N8N:
            auth = "outro"
        saida.append((nome_no(no.get("name", "")), suf, auth))
    return saida


def json_seguro(texto):
    """json.loads com o mesmo resultado em toda versão do Python: ValueError para o que é torto, número
    de 4.000 dígitos ou mais (3.11+ recusa, 3.9 parseia em tempo quadrático) e aninhamento acima de
    MAX_ANINHAMENTO (3.9 estoura a recursão em ~1.000 níveis, 3.14 lê bem mais fundo)."""
    if RE_DIGITOS.search(texto):
        raise ValueError("número grande demais")
    try:
        obj = json.loads(texto)
    except RecursionError:
        raise ValueError("aninhado demais")
    # JSON válido: as strings são bem formadas, então tirá-las e contar colchetes é linear.
    brutos = RE_COLCHETE.findall(RE_STR_JSON.sub('""', texto))
    if len(brutos) > MAX_ANINHAMENTO:
        fundo = 0
        for c in brutos:
            if c in "[{":
                fundo += 1
                if fundo > MAX_ANINHAMENTO:
                    raise ValueError("aninhado demais")
            else:
                fundo -= 1
    return obj


def nomes_de_dependencia(texto):
    try:
        d = json_seguro(texto)
    except Exception:
        return []
    nomes = []
    if isinstance(d, dict):
        for k in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
            v = d.get(k)
            if isinstance(v, dict):
                nomes += [str(n) for n in v]
    return nomes


def nomes_python(nome_arq, texto):
    nomes = []
    for linha in texto.splitlines():
        linha = linha.split("#", 1)[0]
        if nome_arq == "pyproject.toml":
            nomes += [t.lower() for t in RE_NOME_PY.findall(linha)]
        else:
            m = RE_NOME_PY.match(linha.strip())
            if m:
                nomes.append(m.group(0).lower())
    return nomes


def inventariar(arqs):
    """Um passe de leitura: superfície (um tipo por arquivo), menções ao n8n, dependências, avisos de leitura."""
    lista = []            # (tipo, rel, obs)
    leitura = []          # avisos por arquivo (texto fixo + caminho)
    st = {"sem_verbo": 0, "topo": 0, "inline": 0, "exports": 0, "workflows": 0, "sem_auth": 0,
          "mencoes_n8n": 0}
    deps = set()
    for rel, cam, tam in arqs:
        nome = rel.rsplit("/", 1)[-1]
        ext = os.path.splitext(nome)[1]
        env = eh_env(nome)
        teste = RE_TESTE.search(rel) is not None
        partes = rel.split("/")
        pastas = partes[:-1]
        na_raiz = len(partes) == 1

        texto = None
        if not env:
            if ext in EXT_CODIGO:
                if tam <= MAX_CODIGO:
                    texto = ler(cam)
                elif not teste:
                    leitura.append("arquivo grande demais, diretiva e verbo não lidos: " + rel)
            elif ext in (".yml", ".yaml"):
                if tam <= MAX_CODIGO:
                    texto = ler(cam)
            elif ext == ".json":
                if tam <= MAX_JSON:
                    texto = ler(cam)
                else:
                    try:
                        with open(cam, "rb") as f:
                            espia = f.read(ESPIA_JSON).decode("utf-8", errors="ignore")
                    except OSError:
                        espia = ""
                    if any(m in espia for m in MARCAS_N8N) and not teste:
                        leitura.append("json grande demais, sem varrer: " + rel)
            elif na_raiz and ((nome.startswith("requirements") and nome.endswith(".txt")) or nome == "pyproject.toml"):
                if tam <= MAX_CODIGO:
                    t = ler(cam)
                    if t is not None:
                        deps.update(nomes_python(nome, t))

        if texto is not None:
            if nome == "package.json":
                deps.update(nomes_de_dependencia(texto))
            if ext != ".json" and RE_N8N.search(texto):
                st["mencoes_n8n"] += 1

        if teste:
            continue

        # Classificação exclusiva: o primeiro tipo que casa.
        if nome in ROTAS and "app" in pastas:
            obs = ""
            if texto is not None and not RE_VERBO.search(texto):
                obs = "(sem verbo exportado: confira)"
                st["sem_verbo"] += 1
            lista.append(("rota-app-router", rel, obs))
        elif ext in EXT_CODIGO and any(pastas[i] == "pages" and pastas[i + 1] == "api"
                                       for i in range(len(pastas) - 1)):
            lista.append(("pages-api", rel, ""))
        elif (ext in EXT_EDGE and nome == "index" + ext and len(partes) >= 4 and partes[-3] == "functions"
              and partes[-4] == "supabase" and "_shared" not in partes):
            lista.append(("edge-function", rel, ""))
        elif ext in EXT_CODIGO and texto is not None and RE_USE_SERVER.search(texto):
            if diretiva_no_topo(texto):
                n = len(RE_EXPORT.findall(texto))
                st["topo"] += 1
                st["exports"] += n
                lista.append(("server-action", rel, "(topo: %d export)" % n))
            else:
                st["inline"] += 1
                lista.append(("server-action", rel, "(inline)"))
        elif ext == ".json" and texto is not None and any(m in texto for m in MARCAS_N8N):
            try:
                obj = json_seguro(texto)
            except Exception:
                leitura.append("json ilegível, sem varrer: " + rel)
                continue
            for wf in workflows_de(obj):
                nos = nos_de_entrada(wf)
                if nos:
                    st["workflows"] += 1
                for nome_no_, suf, auth in nos:
                    if auth == "none":
                        st["sem_auth"] += 1
                    lista.append(("n8n-webhook", rel,
                                  "(nó '%s' · %s · auth=%s)" % (nome_no_, suf, auth)))
    ordem = dict((t, i) for i, t in enumerate(TIPOS))
    lista.sort(key=lambda x: (ordem[x[0]], x[1]))
    return lista, leitura, st, deps


def avisos_estruturais(deps, st, n_n8n, n_leitura, n_podados=0):
    avisos = []
    for fw in FRAMEWORKS:
        achou = any(d.startswith(fw) for d in deps) if fw.endswith("/") else fw in deps
        if achou:
            avisos.append("superfície não medida: %s: rotas fora do inventário e do grep de handlers da A3; "
                          "conte à mão e declare na cobertura[]" % fw)
    if n_n8n == 0 and st["mencoes_n8n"] > 0:
        avisos.append("n8n citado em %d arquivo(s) e nenhum workflow exportado no repo: os webhooks do n8n "
                      "estão fora do denominador (não é zero)" % st["mencoes_n8n"])
    if n_leitura:
        avisos.append("%d arquivo(s) sem leitura (grande demais ou JSON ilegível): veja o pré-voo" % n_leitura)
    if n_podados:
        avisos.append("%d pasta(s) de build de sub-app podada(s) com código: veja o pré-voo" % n_podados)
    return avisos


def commit_de(root):
    sha = (git(root, "rev-parse", "HEAD") or "").lower()
    return sha if re.fullmatch(r"[0-9a-f]{40}", sha) else None


# ───────────────────────────── saídas

def zero(n):
    return "\tZERO: nada a varrer" if n == 0 else ""


def calcular(root):
    podados = []
    arqs = caminhar(root, podados)
    por_grupo, uniao = contar_grupos(arqs)
    lista, leitura, st, deps = inventariar(arqs)
    contagem = dict((t, 0) for t in TIPOS)
    for t, _r, _o in lista:
        contagem[t] += 1
    return {"total": len(arqs), "por_grupo": por_grupo, "uniao": uniao, "lista": lista,
            "leitura": leitura, "st": st, "contagem": contagem, "podados": podados,
            "avisos": avisos_estruturais(deps, st, contagem["n8n-webhook"], len(leitura), len(podados)),
            "commit": commit_de(root)}


def linhas_lista(res):
    out = []
    for tipo, rel, obs in res["lista"]:
        out.append("\t".join([tipo, limpa(rel)] + ([limpa(obs)] if obs else [])))
    return out


def linhas_contagem(res):
    return ["%s\t%d" % (t, res["contagem"][t]) for t in TIPOS]


def linhas_aviso_leitura(res):
    return ["AVISO\t" + limpa(a) for a in res["leitura"]]


def linhas_aviso_podados(res):
    out = []
    for rel, n, trunc in res["podados"][:MAX_AVISOS_PODADO]:
        out.append("AVISO\tpodado: %s (%s arquivo(s) de código): se for código-fonte, leia à mão"
                   % (limpa(rel), ("%d+" % n) if trunc else n))
    if len(res["podados"]) > MAX_AVISOS_PODADO:
        out.append("AVISO\t%d pasta(s) podada(s) a mais não listadas" % (len(res["podados"]) - MAX_AVISOS_PODADO))
    return out


def previo(res, root_arg):
    c, st = res["contagem"], res["st"]
    out = ["\t".join(["denominador", "v1", "commit=" + (res["commit"] or "sem-git"), "root=" + limpa(root_arg)]),
           "arquivos\ttotal\t%d%s" % (res["total"], zero(res["total"]))]
    for cat in CATEGORIAS:
        for i, g in enumerate(GRUPOS):
            if g[0] == cat:
                n = res["por_grupo"][i]
                out.append("arquivos\t%s\t%s\t%d\t%s%s" % (cat, g[1], n, " ".join(g[2]), zero(n)))
        out.append("arquivos\t%s\t=\t%d%s" % (cat, res["uniao"][cat], zero(res["uniao"][cat])))
    soma = sum(c.values())
    out.append("superficie\trota-app-router\t%d\tsem_verbo=%d%s" % (c["rota-app-router"], st["sem_verbo"],
                                                                    zero(c["rota-app-router"])))
    out.append("superficie\tpages-api\t%d%s" % (c["pages-api"], zero(c["pages-api"])))
    out.append("superficie\tserver-action\t%d\ttopo=%d inline=%d exports=%d%s" % (
        c["server-action"], st["topo"], st["inline"], st["exports"], zero(c["server-action"])))
    out.append("superficie\tedge-function\t%d%s" % (c["edge-function"], zero(c["edge-function"])))
    out.append("superficie\tn8n-webhook\t%d\tworkflows=%d sem_auth=%d%s" % (
        c["n8n-webhook"], st["workflows"], st["sem_auth"], zero(c["n8n-webhook"])))
    out.append("superficie\tsoma\t%d%s" % (soma, zero(soma)))
    out.append("superficie\toutros-frameworks\tnao_medido\tExpress, Fastify, Nest, Django, Rails, Go: "
               "o grep de handlers da A3 conta as linhas")
    out += linhas_aviso_leitura(res)
    out += linhas_aviso_podados(res)
    out += ["AVISO\t" + limpa(a) for a in res["avisos"]]
    return out


def objeto_json(res):
    return {"versao": VERSAO, "commit": res["commit"], "arquivos": res["total"],
            "categorias": dict((c, res["uniao"][c]) for c in CATEGORIAS),
            "superficie": dict((t, res["contagem"][t]) for t in TIPOS),
            "avisos": [limpa(a) for a in res["avisos"]]}


# ───────────────────────────── gravação (só o que a spec permite)

def validar_lista(arq, root):
    """A lista não cai no repo auditado: nem no --root, nem no toplevel do git do --root ou do cwd,
    nem no cwd quando o cwd contém o --root (rodar de uma pasta acima do app é o caso de monorepo)."""
    if os.path.islink(arq):
        sai(MSG_LISTA)
    r = os.path.realpath(root)
    a = os.path.realpath(arq)
    cwd = os.path.realpath(os.getcwd())
    protegidos = [r]
    for t in (toplevel(root), toplevel(cwd)):
        if t:
            protegidos.append(t)
    if dentro(r, cwd):
        protegidos.append(cwd)
    if any(dentro(a, p) for p in protegidos):
        sai(MSG_LISTA)


def gravar_lista(arq, linhas):
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0)
    try:
        fd = os.open(arq, flags, 0o644)
        with os.fdopen(fd, "w", encoding="utf-8", errors="replace") as f:
            f.write("".join(l + "\n" for l in linhas))
    except Exception:
        sai("--lista: não consegui gravar em " + limpa(arq))


def validar_gravar(arq, root):
    alvo = os.path.join(os.path.realpath(root), "docs", "security-audit")
    if os.path.islink(arq):
        sai(MSG_GRAVAR)
    if os.path.realpath(os.path.dirname(os.path.abspath(arq))) != alvo:
        sai(MSG_GRAVAR)
    if not os.path.lexists(arq):
        sai(MSG_GRAVAR_AUSENTE)
    if not os.path.isfile(arq):
        sai(MSG_GRAVAR)
    try:
        with open(arq, "rb") as f:
            bruto = f.read(MAX_JSON + 1)
        if len(bruto) > MAX_JSON:
            raise ValueError("grande demais")
        dados = json_seguro(bruto.decode("utf-8"))
    except Exception:
        sai(MSG_GRAVAR_LEITURA)
    if not isinstance(dados, dict):
        sai(MSG_GRAVAR_LEITURA)
    return dados


def gravar_findings(arq, dados):
    """Grava em temporário e troca. Nunca traceback e nunca sobra .denominador-*.tmp."""
    try:
        corpo = (json.dumps(dados, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    except Exception:
        sai("--gravar: o findings.json tem texto que não cabe em UTF-8: não gravei")
    pasta = os.path.dirname(os.path.abspath(arq))
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(prefix=".denominador-", suffix=".tmp", dir=pasta)
        with os.fdopen(fd, "wb") as f:
            f.write(corpo)
        os.chmod(tmp, stat.S_IMODE(os.stat(arq).st_mode))
        os.replace(tmp, arq)
        tmp = None
    except Exception:
        sai("--gravar: não consegui gravar em " + limpa(arq))
    finally:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except OSError:
                pass


# ───────────────────────────── CLI

def main(argv):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    opt = {"root": ".", "json": False, "handlers": False, "lista": None, "varridos": None,
           "grupos": False, "gravar": None}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("-h", "--help"):
            print(__doc__)
            return 0
        if a in ("--json", "--handlers", "--grupos"):
            opt[a[2:]] = True
        elif a in ("--root", "--lista", "--varridos", "--gravar"):
            i += 1
            if i >= len(argv):
                sai("falta o valor de " + a)
            opt[a[2:]] = argv[i]
        else:
            sai("argumento desconhecido: " + limpa(a))
        i += 1

    modos = [m for m in ("json", "handlers", "grupos", "varridos", "gravar") if opt[m] not in (False, None)]
    if len(modos) > 1:
        sai("modos exclusivos: use só um entre --json, --handlers, --grupos, --varridos e --gravar")
    if opt["lista"] is not None and modos and modos != ["handlers"]:
        sai("--lista só vale com --handlers ou no pré-voo")

    if opt["grupos"]:
        for cat, grupo, globs, tipo in GRUPOS:
            print("%s\t%s\t%s\t%s" % (cat, grupo, " ".join(globs), tipo))
        return 0

    root = opt["root"]
    if not os.path.isdir(root):
        sai("root inválido: " + limpa(root))

    if opt["varridos"] is not None:
        cat, _, grupo = opt["varridos"].partition(".")
        idx = [i for i, g in enumerate(GRUPOS) if g[0] == cat and g[1] == grupo]
        if not idx:
            sai("grupo inexistente: " + limpa(opt["varridos"]))
        por_grupo, _ = contar_grupos(caminhar(root))
        print("arquivos varridos: %d" % por_grupo[idx[0]])
        return 0

    if opt["lista"] is not None:
        validar_lista(opt["lista"], root)
    dados = validar_gravar(opt["gravar"], root) if opt["gravar"] is not None else None

    res = calcular(root)
    todas = linhas_lista(res)
    corte_arquivo = []
    if opt["lista"] is not None:
        gravar_lista(opt["lista"], todas[:MAX_LINHAS_LISTA])
        if len(todas) > MAX_LINHAS_LISTA:
            corte_arquivo = ["AVISO\t--lista cortada em %d linhas: %d ficaram de fora do arquivo"
                             % (MAX_LINHAS_LISTA, len(todas) - MAX_LINHAS_LISTA)]

    if opt["handlers"]:
        saida = todas[:MAX_LINHAS] + linhas_contagem(res) + linhas_aviso_leitura(res) \
            + linhas_aviso_podados(res)
        if len(todas) > MAX_LINHAS:
            saida.append("AVISO\tlista cortada em %d linhas: %d ficaram de fora (as contagens por tipo seguem exatas)"
                         % (MAX_LINHAS, len(todas) - MAX_LINHAS))
        saida += corte_arquivo
    elif opt["json"]:
        saida = [json.dumps(objeto_json(res), ensure_ascii=False)]
    else:
        saida = previo(res, root) + corte_arquivo
    print("\n".join(saida))

    if dados is not None:
        dados["denominador"] = objeto_json(res)
        gravar_findings(opt["gravar"], dados)
        print("gravado: denominador em docs/security-audit/" + limpa(os.path.basename(opt["gravar"])))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # nunca traceback: o tipo do erro basta, o texto pode vir do alvo
        print("denominador: erro interno (%s)" % type(e).__name__, file=sys.stderr)
        sys.exit(3)
