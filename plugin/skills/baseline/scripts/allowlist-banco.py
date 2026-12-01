#!/usr/bin/env python3
"""baseline · allowlist-banco — o banco vivo contra a allowlist versionada do projeto.

Duas perguntas, cada uma com a consulta que o estado-do-banco.sql já faz (Q1 e Q2, em sql/):

  --definer     função SECURITY DEFINER de public que anon ou authenticated executam
                × scripts/definer-allowlist.json
  --privilegios o que anon e authenticated podem num objeto de public e a RLS não segura
                (tudo em tabela sem RLS e em view; TRUNCATE, REFERENCES e TRIGGER sempre)
                × scripts/privilegios-allowlist.json

Por que existe (pentest de 26/11/2026): o lint 0029 virou ruído aceito em bloco (120
ocorrências) e o baseline do projeto aceitava views "fechadas por GRANT" que tinham INSERT,
UPDATE, DELETE e TRUNCATE para anon. Ninguém reconferia o motivo. Aqui, cada grant vivo que
o navegador tem e a RLS não segura precisa de uma linha na allowlist, com motivo e data.

Formato da allowlist (JSON, versionado no repo do projeto):

  {"itens": [
    {"funcao": "public.aprova(integer)", "papeis": ["authenticated"],
     "motivo": "chama eh_gestor() no corpo", "dono": "<quem decidiu>", "revisar_em": "2027-05-30"},
    {"objeto": "public.vitrine", "papel": "anon", "privilegios": ["SELECT"],
     "motivo": "catálogo público, sem dado de usuário", "dono": "...", "revisar_em": "2027-05-30"}
  ]}

  · funcao sem parênteses ("public.aprova") vale para todas as sobrecargas.
  · Mesma regra do contrato da baseline (contrato-template.md): item sem motivo ou sem
    revisar_em não é exceção, e revisar_em vencido volta como achado até alguém revalidar.
  · Item da allowlist que o banco não tem mais sai como SOBRA: limpe, ou o próximo grant
    com o mesmo nome entra já aceito.

Uso (só leitura: begin transaction read only … rollback, com psql):
  allowlist-banco.py --definer scripts/definer-allowlist.json
  allowlist-banco.py --privilegios scripts/privilegios-allowlist.json
  allowlist-banco.py --definer <arquivo> --gerar   # esqueleto a partir do banco, motivo vazio
  allowlist-banco.py --definer <arquivo> --tsv q1.tsv   # sem banco: saída de psql -At -F '<TAB>'
Banco: $SUPABASE_DB_URL_RO, senão $SUPABASE_DB_URL. --hoje AAAA-MM-DD fixa a data (testes).

Saída: uma linha por fato (OK, NAO_LISTADA, VENCIDA, SEM_MOTIVO, SOBRA) e o resumo.
Exit: 0 bate · 1 diferença · 2 não mediu (sem banco, psql falhou, allowlist inválida).
"""
import datetime
import json
import os
import re
import subprocess
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
SQL = {"definer": os.path.join(AQUI, "sql", "q1-definer.sql"),
       "privilegios": os.path.join(AQUI, "sql", "q2-fora-da-rls.sql")}


def nao_medido(msg):
    print(f"NAO_MEDIDO {msg}")
    sys.exit(2)


def sem_public(nome):
    nome = re.sub(r"\s+", "", nome.strip().lower())
    return nome[len("public."):] if nome.startswith("public.") else nome


def linhas_vivas(tipo, tsv):
    if tsv:
        try:
            with open(tsv, encoding="utf-8") as f:
                texto = f.read()
        except OSError as e:
            nao_medido(f"não li {tsv}: {e}")
    else:
        url = os.environ.get("SUPABASE_DB_URL_RO") or os.environ.get("SUPABASE_DB_URL")
        if not url:
            nao_medido("sem $SUPABASE_DB_URL_RO nem $SUPABASE_DB_URL (ou passe --tsv)")
        r = subprocess.run(["psql", url, "-X", "-q", "-At", "-F", "\t", "-v", "ON_ERROR_STOP=1",
                            "-c", "begin transaction read only", "-f", SQL[tipo], "-c", "rollback"],
                           capture_output=True, text=True)
        if r.returncode != 0:
            nao_medido(f"psql saiu {r.returncode}: {r.stderr.strip()[:300]}")
        texto = r.stdout
    out = []
    for l in texto.splitlines():
        c = l.split("\t")
        if l.strip() and c[0] not in ("BEGIN", "ROLLBACK"):
            out.append(c)
    return out


def vivo(tipo, linhas):
    """{chave: set(permissões)}. definer: chave = 'f(args)', permissões = papéis que executam.
    privilegios: chave = (objeto, papel), permissões = o que a RLS não segura."""
    res = {}
    for c in linhas:
        if tipo == "definer":
            if len(c) < 4:
                continue
            papeis = {p for p, v in (("anon", c[2]), ("authenticated", c[3])) if v == "t"}
            if papeis:
                res[sem_public(c[0])] = papeis
        else:
            if len(c) < 5 or not c[4].strip():
                continue
            res[(sem_public(c[0]), c[3].strip())] = {p.strip().upper() for p in c[4].split(",")}
    return res


def le_allowlist(caminho, tipo):
    try:
        with open(caminho, encoding="utf-8") as f:
            dados = json.load(f)
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as e:
        nao_medido(f"allowlist {caminho} inválida: {e}")
    itens = dados.get("itens") if isinstance(dados, dict) else None
    if not isinstance(itens, list):
        nao_medido(f"allowlist {caminho} sem a lista 'itens'")
    campo = "funcao" if tipo == "definer" else "objeto"
    return [i for i in itens if isinstance(i, dict) and i.get(campo)]


def chave_item(tipo, i):
    if tipo == "definer":
        return sem_public(i["funcao"])
    return (sem_public(i["objeto"]), str(i.get("papel", "")).strip())


def perm_item(tipo, i):
    if tipo == "definer":
        return {str(p).strip() for p in i.get("papeis", [])}
    return {str(p).strip().upper() for p in i.get("privilegios", [])}


def casa(tipo, chave_viva, chave_lista):
    if tipo == "definer" and "(" not in chave_lista:
        return chave_viva.split("(")[0] == chave_lista
    return chave_viva == chave_lista


def validade(i, hoje):
    """None se o item vale; senão o motivo de não valer."""
    if not str(i.get("motivo", "")).strip():
        return "SEM_MOTIVO", "item sem motivo não é exceção"
    rv = str(i.get("revisar_em", "")).strip()
    try:
        data = datetime.date.fromisoformat(rv)
    except ValueError:
        return "SEM_MOTIVO", f"revisar_em ausente ou fora de AAAA-MM-DD ('{rv}')"
    if data < hoje:
        return "VENCIDA", f"revisar_em {rv} passou: rode a prova de novo, confira o motivo e grave data nova"
    return None


def rotulo(tipo, chave):
    return chave if tipo == "definer" else f"{chave[0]} ({chave[1]})"


def main(argv):
    tipo, caminho, tsv, gerar, hoje = None, None, None, False, datetime.date.today()
    it = iter(argv)
    for a in it:
        if a in ("--definer", "--privilegios"):
            tipo, caminho = a[2:], next(it, None)
        elif a == "--tsv":
            tsv = next(it, None)
        elif a == "--gerar":
            gerar = True
        elif a == "--hoje":
            hoje = datetime.date.fromisoformat(next(it, ""))
        elif a in ("-h", "--help"):
            print(__doc__); return 0
        else:
            print(f"argumento desconhecido: {a}", file=sys.stderr); return 2
    if not tipo or not caminho:
        print("uso: allowlist-banco.py --definer|--privilegios <allowlist.json> [--tsv f] [--gerar]", file=sys.stderr)
        return 2

    atual = vivo(tipo, linhas_vivas(tipo, tsv))
    if gerar:
        itens = []
        for k, perms in sorted(atual.items()):
            base = {"funcao": "public." + k, "papeis": sorted(perms)} if tipo == "definer" else \
                   {"objeto": "public." + k[0], "papel": k[1], "privilegios": sorted(perms)}
            itens.append({**base, "motivo": "", "dono": "", "revisar_em": ""})
        print(json.dumps({"itens": itens}, ensure_ascii=False, indent=2))
        return 0

    lista = le_allowlist(caminho, tipo)
    if lista is None:
        nao_medido(f"allowlist {caminho} não existe: gere o esqueleto com --gerar e escreva o motivo de cada item")

    problemas, usados = 0, set()
    for k, perms in sorted(atual.items(), key=lambda kv: str(kv[0])):
        listados, invalido = set(), False
        for n, i in enumerate(lista):
            if casa(tipo, k, chave_item(tipo, i)):
                usados.add(n)
                listados |= perm_item(tipo, i)
                v = validade(i, hoje)
                if v:
                    invalido = True; problemas += 1
                    print(f"{v[0]} {rotulo(tipo, k)}: {v[1]}")
        sobra = perms - listados
        if sobra:
            problemas += 1
            quem = "executam" if tipo == "definer" else "podem, fora da RLS,"
            print(f"NAO_LISTADA {rotulo(tipo, k)}: {', '.join(sorted(sobra))} {quem} sem item na allowlist")
        elif not invalido:
            print(f"OK {rotulo(tipo, k)}: {', '.join(sorted(perms))}")
    for n, i in enumerate(lista):
        if n not in usados:
            problemas += 1
            print(f"SOBRA {rotulo(tipo, chave_item(tipo, i))}: está na allowlist e o banco não tem; tire o item")
    print(f"{'diferença' if problemas else 'ok'}: {len(atual)} no banco, {len(lista)} na allowlist, {problemas} problema(s)")
    return 1 if problemas else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
