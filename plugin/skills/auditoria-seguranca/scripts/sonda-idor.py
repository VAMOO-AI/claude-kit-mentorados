#!/usr/bin/env python3
"""sonda-idor.py: IDOR diferencial só de leitura, com recibo só de metadados.

Faz três GET iguais mudando só o id (o do próprio ator, o da vítima e um inexistente), com o
Bearer do mesmo ator, mede cada resposta, grava o recibo e mostra o veredito que o
gerar-relatorio.py (irmão desta pasta) calcula. A regra de prova mora só no gerador.

Uso (a mesma sintaxe que o reference corroborar-dinamico.md traz):
  python3 -I sonda-idor.py --env "$HOME/.matriz-auditoria.conf" --url "$BASE/api/pedidos/{id}" \\
    --proprio "$ID_PROPRIO" --vitima "$ID_VITIMA" --inexistente "$ID_INEXISTENTE" \\
    --recibo docs/security-audit/recibos/F3.json

  --env FILE        arquivo NOME=valor com a credencial (lido, nunca executado)
  --chave NOME      variável do arquivo que tem o JWT (padrão MATRIZ_JWT_A)
  --url URL         com {id} no caminho ou no valor de um parâmetro de query
  --proprio/--vitima/--inexistente ID   ASCII imprimível, distintos, sem / ? # < > " \\
  --recibo FILE     obrigatório, termina em .json, nome só [A-Za-z0-9._/-]; só dentro de
                    <diretório atual>/docs/security-audit/recibos/ (ela ou subpasta, sem symlink
                    no caminho); é o único arquivo que a sonda escreve
  --timeout S       por operação de socket, 1 a 60 (padrão 20); o prazo total por leitura é S+10
  --teto-bytes N    1024 a 16777216 (padrão 2097152); acima disso a leitura sai truncada

Exit: 0 três leituras com resposta e recibo gravado (qualquer veredito); 3 alguma leitura sem
resposta, próprio fora de 2xx ou erro interno; 2 uso inválido (nada enviado, nada gravado).

Só GET. Sem redirect, sem proxy, TLS com verificação padrão (não há flag para desligar). O token
vem só do arquivo --env: nunca de argv nem do ambiente, e nunca é impresso. O corpo fica só em
memória; a saída e o recibo não têm corpo, cabeçalho, token nem id.
"""
import argparse
import hashlib
import http.client
import json
import os
import re
import shlex
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse

UA = "kit-auditoria-sonda-idor/1"
CHAVE_RE = re.compile(r"^[A-Z][A-Z0-9_]{0,63}$")
HOST_RE = re.compile(r"^[a-z0-9._:-]{1,253}$")
ROTULOS = ("proprio", "vitima", "inexistente")
SEGMENTOS_SEGREDO = {"key", "apikey", "sig", "auth", "jwt", "authorization"}
FINAIS_SEGREDO = ("token", "secret", "password", "passwd", "senha", "apikey", "signature")


class Uso(Exception):
    """Uso inválido: mensagem fixa, nunca o valor que causou."""


def msg_uso(texto):
    sys.stderr.write("sonda-idor: " + texto + "\n")
    sys.exit(2)


class Parser(argparse.ArgumentParser):
    def error(self, message):  # a mensagem do argparse ecoa o argumento: não usa
        msg_uso("uso inválido (rode com --help)")


def ascii_imprimivel(s):
    return bool(s) and all(0x21 <= ord(c) <= 0x7E for c in s)


# ---- credencial ---------------------------------------------------------------------------------
def ler_credencial(arquivo, chave):
    """O valor de CHAVE no arquivo, no formato do carrega_env da matriz: NOME=valor, `export `
    e aspas opcionais, CRLF tolerado, comentário e linha sem `=` ignorados. Nunca executa."""
    if not os.path.isfile(arquivo):
        raise Uso("--env: arquivo não encontrado")
    try:
        with open(arquivo, "rb") as f:
            texto = f.read(1 << 20).decode("latin-1")
    except OSError:
        raise Uso("--env: arquivo ilegível")
    valor = None
    for linha in texto.split("\n"):
        linha = linha.rstrip("\r").lstrip(" \t")
        if linha.startswith("export "):
            linha = linha[len("export "):]
        if not linha or linha.startswith("#") or "=" not in linha:
            continue
        nome, v = linha.split("=", 1)
        if nome != chave:
            continue
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        if v and valor is None:  # como a matriz: vale o primeiro valor não vazio
            valor = v
    if not valor:
        raise Uso("--env: %s ausente ou vazio no arquivo; nada foi enviado" % chave)
    if not ascii_imprimivel(valor) or '"' in valor or "\\" in valor:
        raise Uso("--env: o valor de %s tem espaço, controle, aspa, barra invertida ou byte "
                  "fora de ASCII imprimível; nada foi enviado" % chave)
    return valor


# ---- URL ----------------------------------------------------------------------------------------
def nome_de_segredo(nome):
    n = urllib.parse.unquote(nome).lower()
    if any(seg in SEGMENTOS_SEGREDO for seg in re.split(r"[_.\-]", n)):
        return True
    return n.endswith(FINAIS_SEGREDO)


ROTA_RECIBO_RE = re.compile(r"/[\x21-\x7e]{0,299}", re.ASCII)


def rota_aceita_pelo_gerador(rota):
    """Espelho da regra mínima de `rota` do recibo em gerar-relatorio.py (`_rc_rota_ok`, com
    `_RC_ROTA`): começa em /, ASCII sem espaço, até 300 caracteres, tem {id}, e `=` só em nome={id}
    na query (nenhum `=` no caminho). Duplicada de propósito (a sonda não importa o gerador); o
    teste de paridade cobra que as duas fiquem iguais."""
    if not (ROTA_RECIBO_RE.fullmatch(rota) and "{id}" in rota):
        return False
    caminho, _, query = rota.partition("?")
    if "=" in caminho:
        return False
    for par in query.split("&") if query else []:
        nome, igual, valor = par.partition("=")
        if "{id}" in nome or (igual and (not nome or valor != "{id}")):
            return False
    return True


def preparar_url(url, checar_gerador=True):
    """(esquema, host, porta, modelo do caminho com query, rota para o recibo). checar_gerador=False
    só existe para o teste de paridade: devolve a rota que o recibo levaria, sem a recusa final."""
    if not ascii_imprimivel(url):
        raise Uso("--url: só ASCII imprimível, sem espaço (IDN em punycode, resto em %XX)")
    try:
        u = urllib.parse.urlsplit(url)
    except ValueError:
        raise Uso("--url: URL malformada")
    if u.scheme not in ("http", "https"):
        raise Uso("--url: o esquema tem de ser http ou https")
    if "@" in u.netloc or u.username is not None or u.password is not None:
        raise Uso("--url: sem usuário e senha na URL; a credencial vem de --env")
    if u.fragment or "#" in url:
        raise Uso("--url: sem fragmento (#)")
    try:
        porta = u.port
    except ValueError:
        raise Uso("--url: porta inválida")
    host = (u.hostname or "").lower()
    if not HOST_RE.match(host):
        raise Uso("--url: host inválido (ASCII; IDN em punycode)")
    if porta is None:
        porta = 443 if u.scheme == "https" else 80
    if not 1 <= porta <= 65535:
        raise Uso("--url: porta inválida")
    caminho = u.path or "/"
    query = u.query
    if "{id}" not in caminho and "{id}" not in query:
        raise Uso("--url: falta {id} no caminho ou no valor de um parâmetro")
    partes_rota = []
    if query:
        for par in query.split("&"):
            nome, igual, valor = par.partition("=")
            if "{id}" in nome:
                raise Uso("--url: {id} vai no caminho ou no valor de um parâmetro, não no nome")
            if nome and nome_de_segredo(nome):
                raise Uso("--url: parâmetro de query com nome de segredo; segredo não vai em argv "
                          "(a credencial vem de --env)")
            if not nome and "{id}" in valor:
                raise Uso("--url: parâmetro sem nome")
            if "{id}" in valor:
                partes_rota.append(nome + "={id}")
            elif nome:
                partes_rota.append(nome)
    rota = caminho + ("?" + "&".join(partes_rota) if partes_rota else "")
    if not ascii_imprimivel(rota) or len(rota) > 300 or "{id}" not in rota:
        raise Uso("--url: a rota (caminho mais nomes de parâmetro) tem de ter até 300 caracteres "
                  "ASCII e conter {id}")
    if checar_gerador and not rota_aceita_pelo_gerador(rota):
        raise Uso("--url: o caminho tem '=' (por exemplo ;v=1 ou (id={id})); o recibo com essa rota "
                  "seria recusado pelo gerador, então nada foi enviado. '=' só vale em nome={id} "
                  "na query")
    modelo = caminho + ("?" + query if query else "")
    return u.scheme, host, porta, modelo, rota


def validar_ids(ids):
    for rot, v in zip(ROTULOS, ids):
        if not v:
            raise Uso("--%s: id vazio; nada foi pedido" % rot)
        if not v.isascii() or not ascii_imprimivel(v):
            raise Uso("--%s: o id tem de ser ASCII imprimível; para outro caractere use a forma "
                      "%%XX" % rot)
        if len(v) > 200:
            raise Uso("--%s: id com mais de 200 caracteres" % rot)
        if any(c in v for c in '/?#<>"\\'):
            raise Uso("--%s: o id não pode ter / ? # < > \" nem barra invertida" % rot)
    if len(set(ids)) != 3:
        raise Uso("os três ids têm de ser distintos")


# ---- recibo: caminho e escrita atômica ----------------------------------------------------------
PASTA_RECIBOS = ("docs", "security-audit", "recibos")
NOME_RECIBO_RE = re.compile(r"^[A-Za-z0-9._/-]{1,300}$")


def preparar_destino(recibo):
    """(caminho absoluto do recibo, pasta-pai, pasta-base), ou Uso. A única escrita da sonda é
    <diretório atual>/docs/security-audit/recibos/ (ela ou subpasta), sem symlink no caminho: o
    repo auditado é dado não confiável, e o valor recusado nunca é ecoado."""
    if not NOME_RECIBO_RE.match(recibo):
        raise Uso("--recibo: o nome só pode ter letras, dígitos, ponto, sublinhado, hífen e barra")
    if not recibo.endswith(".json") or recibo.endswith("/.json"):
        raise Uso("--recibo: tem de terminar em .json")
    cwd = os.path.realpath(os.getcwd())
    base = os.path.join(cwd, *PASTA_RECIBOS)
    alvo = os.path.normpath(os.path.join(cwd, recibo))  # absoluto no recibo vence o cwd
    pai = os.path.dirname(alvo)
    if not _pai_ok(pai, base):
        raise Uso("--recibo: só dentro de docs/security-audit/recibos/ do diretório atual, sem "
                  "symlink no caminho")
    if os.path.islink(alvo) or os.path.isdir(alvo):
        raise Uso("--recibo: o caminho é diretório ou symlink")
    if os.path.lexists(alvo) and not os.path.isfile(alvo):
        raise Uso("--recibo: o caminho existe e não é arquivo comum")
    return alvo, pai, base


def _pai_ok(pai, base):
    real = os.path.realpath(pai)
    return real == pai and (real == base or real.startswith(base + os.sep))


def gravar_recibo(alvo, pai, base, recibo):
    os.makedirs(pai, exist_ok=True)
    if not _pai_ok(pai, base):
        raise OSError("pasta do recibo mudou")
    tmp = os.path.join(pai, os.path.basename(alvo) + ".tmp-%d" % os.getpid())
    dados = (json.dumps(recibo, ensure_ascii=True, indent=2) + "\n").encode("ascii")
    # O O_EXCL falhou: o temporário é de outro processo e fica como está. Só apaga o que este
    # processo criou.
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(dados)
        os.replace(tmp, alvo)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


# ---- medida -------------------------------------------------------------------------------------
# Limites da leitura da estrutura do JSON. Corpo de servidor hostil e pequeno pode custar muito
# (uma chave de 100 KB com 4 mil filhos faz 400 MB de caminhos): passou de um limite, a leitura
# sai forma=nao_json e truncado=sim (passo 1c do gerador: INCONCLUSIVO, nunca PROVA).
MAX_PROFUNDIDADE = 64
MAX_CAMINHO = 512
MAX_CAMINHOS = 20000
MAX_NOS = 2000000
MAX_DIGITOS = 4000  # literal numérico maior que isto: o int() do 3.9 leva minutos


class Limite(Exception):
    """A estrutura do JSON passou de um limite da leitura (nunca carrega texto do alvo)."""


def _numero_curto(parse):
    def f(texto):
        if len(texto) > MAX_DIGITOS:
            raise Limite()
        return parse(texto)
    return f


def _caminhos(j):
    """Conjunto dos caminhos de chave de j (nunca dos valores), com os limites acima."""
    vistos, nos = set(), [0]
    pilha = [(j, "", 0)]
    while pilha:
        v, p, d = pilha.pop()
        nos[0] += 1
        if nos[0] > MAX_NOS or d > MAX_PROFUNDIDADE:
            raise Limite()
        if isinstance(v, dict):
            for k, filho in v.items():
                if len(p) + 1 + len(k) > MAX_CAMINHO:
                    raise Limite()
                caminho = p + "/" + k
                vistos.add(caminho)
                if len(vistos) > MAX_CAMINHOS:
                    raise Limite()
                pilha.append((filho, caminho, d + 1))
        elif isinstance(v, list):
            if len(p) + 2 > MAX_CAMINHO:
                raise Limite()
            for filho in v:
                pilha.append((filho, p + "[]", d + 1))
    return vistos


def _nulos(j):
    """Folhas null, "", [] e {} (iterativo: profundidade nunca estoura a pilha)."""
    total, pilha = 0, [j]
    while pilha:
        v = pilha.pop()
        if isinstance(v, (dict, list)) and v:
            pilha.extend(v.values() if isinstance(v, dict) else v)
        else:
            total += int(v is None or v in ("", [], {}))
    return total


def medir(corpo, ident):
    """Medidas de um corpo (bytes) para o id (str): a lógica do antigo medir() do reference.
    cita_id conta o id como token literal (7 não casa em 10:17:00 nem em 17); forma é o hash dos
    caminhos de chave do JSON, nunca dos valores; nulos conta as folhas null, "", [] e {}; sha_norm
    é o hash do corpo com o id trocado por um marcador (o eco do id não faz duas páginas iguais
    diferirem). Corpo hostil nunca derruba a sonda: passou de um limite de estrutura ou de
    literal numérico, a leitura sai forma=nao_json e limite=True (quem chama marca truncado)."""
    h = lambda b: hashlib.sha256(b).hexdigest()[:12]
    tok = re.compile(rb"(?<![0-9A-Za-z_-])" + re.escape(ident.encode()) + rb"(?![0-9A-Za-z_-])")
    limite = False
    try:
        j = json.loads(corpo, parse_int=_numero_curto(int), parse_float=_numero_curto(float))
        ks = sorted(_caminhos(j))
        forma = h("\n".join(ks).encode()) if ks else "sem_chaves"
        n = _nulos(j)
    except Limite:
        forma, n, limite = "nao_json", None, True
    except (ValueError, RecursionError, MemoryError):
        forma, n = "nao_json", None
    return {"cita_id": len(tok.findall(corpo)), "forma": forma, "nulos": n,
            "sha": h(corpo), "sha_norm": h(tok.sub(b"<ID>", corpo)), "limite": limite}


# ---- transporte ---------------------------------------------------------------------------------
def classe_erro(e):
    """tls | timeout | rede. A mensagem da exceção nunca é usada: pode trazer texto do alvo."""
    if isinstance(e, (ssl.SSLError, ssl.CertificateError)):
        return "tls"
    if isinstance(e, socket.timeout):
        return "timeout"
    return "rede"


def _ler_uma(estado, esquema, host, porta, caminho, token, timeout, teto, ident):
    try:
        if esquema == "https":
            conn = http.client.HTTPSConnection(host, porta, timeout=timeout,
                                               context=ssl.create_default_context())
        else:
            conn = http.client.HTTPConnection(host, porta, timeout=timeout)
        estado["conn"] = conn
        conn.putrequest("GET", caminho, skip_accept_encoding=True)
        conn.putheader("Authorization", "Bearer " + token)
        conn.putheader("Accept", "application/json, */*")
        conn.putheader("Accept-Encoding", "identity")
        conn.putheader("User-Agent", UA)
        conn.endheaders()
        resp = conn.getresponse()
        status = resp.status
        if not 100 <= status <= 599:
            raise http.client.HTTPException("status")
        blocos, total = [], 0
        while total <= teto:
            b = resp.read(min(65536, teto + 1 - total))
            if not b:
                break
            blocos.append(b)
            total += len(b)
        corpo = b"".join(blocos)
        truncado = len(corpo) > teto
        if truncado:
            corpo = corpo[:teto]
        elif resp.length:  # Content-Length prometeu mais do que chegou: conexão cortada
            raise http.client.IncompleteRead(corpo)
        med = medir(corpo, ident)
        limite = med.pop("limite")
        med.update({"http": status, "bytes": len(corpo), "truncado": truncado or limite,
                    "estrutura": limite and not truncado})
        estado["res"] = med
    except (OSError, http.client.HTTPException, ValueError) as e:
        estado["res"] = {"http": 0, "erro": classe_erro(e)}
    except Exception:  # corpo ou transporte inesperado: não derruba, e não imprime texto do alvo
        estado["res"] = {"http": 0, "erro": "rede"}
    finally:
        try:
            estado["conn"].close()
        except Exception:
            pass


def ler(esquema, host, porta, caminho, token, timeout, teto, ident):
    """Uma leitura com prazo total (timeout + 10 s): o timeout por operação de socket sozinho não
    segura servidor que goteja um byte por vez. Estourou: fecha o socket e erro=timeout."""
    estado = {}
    t = threading.Thread(target=_ler_uma, daemon=True,
                         args=(estado, esquema, host, porta, caminho, token, timeout, teto, ident))
    t.start()
    t.join(timeout + 10)
    if t.is_alive():
        conn = estado.get("conn")
        sock = getattr(conn, "sock", None)
        for fecha in (lambda: sock.shutdown(socket.SHUT_RDWR), lambda: sock.close()):
            try:
                fecha()
            except Exception:
                pass
        t.join(2)
        return {"http": 0, "erro": "timeout"}
    return estado.get("res") or {"http": 0, "erro": "rede"}


# ---- saída --------------------------------------------------------------------------------------
def linha_leitura(rot, r):
    if r["http"] == 0:
        return "%s http=000 erro=%s" % (rot, r["erro"])
    nulos = "-" if r["nulos"] is None else r["nulos"]
    s = "%s http=%d bytes=%d cita_id=%d forma=%s nulos=%s sha=%s sha_norm=%s" % (
        rot, r["http"], r["bytes"], r["cita_id"], r["forma"], nulos, r["sha"], r["sha_norm"])
    if r["truncado"]:
        # limite=estrutura: o corpo coube no teto de bytes, mas passou de um limite da estrutura
        # (profundidade, caminhos, chave longa, número gigante); aumentar o teto não resolve.
        s += " truncado=sim" + (" limite=estrutura" if r.get("estrutura") else "")
    return s


def aviso_subpasta():
    """Uma linha no stderr se o diretório atual está dentro de um repo git mas não é a raiz dele: o
    --verificar só aceita o recibo gravado a partir da raiz. Só avisa, nunca recusa; sem git, sem
    repo ou qualquer falha, segue calada. Ambiente mínimo e fixo: a sonda não repassa o seu."""
    try:
        p = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, timeout=5,
                           stdin=subprocess.DEVNULL,
                           env={"PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin",
                                "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"})
        if p.returncode != 0:
            return
        raiz = os.path.realpath(p.stdout.decode("utf-8", "replace").strip())
        if raiz and raiz != os.path.realpath(os.getcwd()):
            sys.stderr.write("sonda-idor: aviso: o diretório atual não é a raiz do repositório git; "
                             "o --verificar só aceita este recibo gravado a partir da raiz do repo\n")
    except Exception:
        pass


def veredito_do_gerador(caminho):
    """stdout do gerador irmão para o recibo, ou a linha NAO_CALCULADO."""
    irmao = os.path.join(os.path.dirname(os.path.realpath(__file__)), "gerar-relatorio.py")
    if not os.path.isfile(irmao):
        return ("veredito=NAO_CALCULADO (gerar-relatorio.py não está ao lado da sonda; sem ele o "
                "recibo fica gravado e o veredito não sai)")
    if all(0x20 <= ord(c) <= 0x7E for c in irmao):  # caminho nosso, mas nunca cru com controle
        reserva = ("veredito=NAO_CALCULADO (o gerador falhou; rode: python3 %s --recibo %s)" % (
            shlex.quote(irmao), shlex.quote(caminho)))
    else:
        reserva = "veredito=NAO_CALCULADO (o gerador ao lado da sonda falhou)"
    try:
        p = subprocess.run([sys.executable, "-I", irmao, "--recibo", caminho],
                           capture_output=True, timeout=30)
    except Exception:
        return reserva
    saida = p.stdout.decode("utf-8", "replace").rstrip("\n")
    if p.returncode != 0 or not saida.strip():
        return reserva
    return saida[:4000]


def principal(argv):
    ap = Parser(prog="sonda-idor.py", description="IDOR diferencial só de leitura, com recibo.",
                allow_abbrev=False)
    ap.add_argument("--env", required=True)
    ap.add_argument("--url", required=True)
    ap.add_argument("--proprio", required=True)
    ap.add_argument("--vitima", required=True)
    ap.add_argument("--inexistente", required=True)
    ap.add_argument("--recibo", required=True)
    ap.add_argument("--chave", default="MATRIZ_JWT_A")
    ap.add_argument("--timeout", default="20")
    ap.add_argument("--teto-bytes", dest="teto", default="2097152")
    a = ap.parse_args(argv)
    try:
        if not CHAVE_RE.match(a.chave):
            raise Uso("--chave: nome de variável em maiúsculas, dígitos e sublinhado")
        if not re.match(r"^[0-9]{1,3}(\.[0-9]{1,3})?$", a.timeout) or not 1 <= float(a.timeout) <= 60:
            raise Uso("--timeout: de 1 a 60 segundos")
        if not re.match(r"^[0-9]{1,9}$", a.teto) or not 1024 <= int(a.teto) <= 16777216:
            raise Uso("--teto-bytes: de 1024 a 16777216")
        timeout, teto = float(a.timeout), int(a.teto)
        ids = (a.proprio, a.vitima, a.inexistente)
        validar_ids(ids)
        esquema, host, porta, modelo, rota = preparar_url(a.url)
        token = ler_credencial(a.env, a.chave)
        alvo, pai, base = preparar_destino(a.recibo)
    except Uso as e:
        msg_uso(str(e))

    aviso_subpasta()
    quando = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    padrao = 443 if esquema == "https" else 80
    host_url = "[%s]" % host if ":" in host else host
    print("# sonda-idor GET %s://%s%s%s chave=%s em %s" % (
        esquema, host_url, "" if porta == padrao else ":%d" % porta, rota, a.chave, quando))

    leituras, parou = {}, False
    for rot, ident in zip(ROTULOS, ids):
        if parou:
            leituras[rot] = {"http": 0, "erro": "nao_enviada"}
        else:
            caminho = modelo.replace("{id}", ident)
            leituras[rot] = ler(esquema, host, porta, caminho, token, timeout, teto, ident)
            if rot == "proprio" and not 200 <= leituras[rot]["http"] < 300:
                parou = True
        print(linha_leitura(rot, leituras[rot]))
        sys.stdout.flush()

    recibo = {"versao": 1, "tipo": "idor_diferencial", "quando": quando, "esquema": esquema,
              "host": host, "porta": porta, "metodo": "GET", "rota": rota, "chave": a.chave,
              "leituras": {r: _no_recibo(leituras[r]) for r in ROTULOS}}
    try:
        gravar_recibo(alvo, pai, base, recibo)
    except OSError:
        sys.stderr.write("sonda-idor: não consegui gravar o recibo\n")
        return 3
    caminho_recibo = os.path.relpath(alvo)
    print("recibo=" + caminho_recibo)
    print(veredito_do_gerador(caminho_recibo))
    sys.stdout.flush()
    completo = all(leituras[r]["http"] != 0 for r in ROTULOS)
    proprio_ok = 200 <= leituras["proprio"]["http"] < 300
    return 0 if completo and proprio_ok else 3


def _no_recibo(r):
    if r["http"] == 0:
        return {"http": 0, "erro": r["erro"]}
    return {k: r[k] for k in ("http", "bytes", "cita_id", "forma", "nulos", "sha", "sha_norm",
                              "truncado")}


if __name__ == "__main__":
    for _s in (sys.stdout, sys.stderr):  # PYTHONIOENCODING=ascii: escrita tolerante, nunca erro
        try:                              # interno depois de o recibo já estar gravado
            _s.reconfigure(errors="backslashreplace")
        except Exception:
            pass
    try:
        sys.exit(principal(sys.argv[1:]))
    except SystemExit:
        raise
    except Exception as e:  # nunca traceback: pode trazer texto do alvo
        sys.stderr.write("sonda-idor: erro interno (%s)\n" % type(e).__name__)
        sys.exit(3)
