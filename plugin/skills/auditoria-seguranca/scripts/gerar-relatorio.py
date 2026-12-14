#!/usr/bin/env python3
"""Gera o PDF da auditoria de seguranca a partir de um findings.json.

Sem dependencia externa: stdlib + um navegador Chromium ja instalado.
HTML -> servidor HTTP local efemero -> Chrome headless --print-to-pdf.

O servidor existe por um motivo unico: o rodape nativo do Chrome (o unico que
sabe numerar "3/12") imprime a URL do documento. Servindo por HTTP o rodape
mostra o nome do relatorio; abrindo file:// ele mostraria o caminho absoluto da
maquina de quem gerou -- vazamento gratuito num PDF que vai pro cliente.

  python3 gerar-relatorio.py findings.json --out docs/security-audit/relatorio.pdf
  python3 gerar-relatorio.py findings.json --out ... --html-only   # so o HTML
  python3 gerar-relatorio.py findings.json --verificar --raiz .    # confere contra o repo
  python3 gerar-relatorio.py findings.json --verificar --raiz . --anterior antigo.json
  python3 gerar-relatorio.py antigo.json --listar                  # um achado por linha

O --verificar cobra o que o schema promete em prosa e ninguem confere sozinho:
arquivo existe, linhas cabem nele, trecho foi copiado (nao reescrito de memoria),
corroborado tem fonte e fonte_tipo, falso positivo tem motivo, corrigido cita onde esta'
o fix, lead a validar tem bloqueio e plano, alta/critica acionavel lida tem
contraevidencia, issue cita achado que existe. Sem --raiz ele confere so' o JSON e avisa
que o codigo NAO foi conferido. O que merece olho sem reprovar (caractere invisivel,
requisicao de escrita sem host local, codigo alterado depois do commit auditado) sai
como "AVISO:".

Ele tambem cobra a memoria entre auditorias: commit_auditado e versao_kit preenchidos e,
com --anterior, destino para cada achado do findings.json antigo (nada some calado, id
antigo nao e' reaproveitado), 'desde' no que continua aberto ou a validar e 'revisto_em'
em todo aceite ou descarte, mantido ou decidido nesta rodada. Com --raiz, findings.json
que ja' existia no commit auditado pede --anterior, declare o JSON a auditoria anterior
ou nao.
"""

import sys   # builtin: nao sai do disco, entao nao da' para plantar um por cima

# Este arquivo e' copiado para docs/security-audit/ do repo auditado e roda de la'. Em
# "python3 arquivo.py" o diretorio do script e' o primeiro do sys.path: um json.py ou
# argparse.py commitado pelo alvo naquela pasta executaria no lugar do modulo de verdade,
# ja' na Fase 0. Sai do caminho antes de qualquer outro import. Com -I (ou -P) o Python ja'
# nao o colocou la', e sys.path[0] e' da stdlib.
if (__name__ == "__main__" and sys.path and not sys.flags.isolated
        and not getattr(sys.flags, "safe_path", False)):
    del sys.path[0]

import argparse
import datetime
import functools
import html
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import unicodedata
from http.server import HTTPServer, SimpleHTTPRequestHandler
from pathlib import Path

SEV = {
    "critica": ("Crítica", "#B91C1C"),
    "alta":    ("Alta",    "#EA580C"),
    "media":   ("Média",   "#D97706"),
    "baixa":   ("Baixa",   "#2563EB"),
    "informativa": ("Informativa", "#64748B"),
}
ORDEM_SEV = ["critica", "alta", "media", "baixa", "informativa"]
VERDE = "#059669"

# --------------------------------------------------------------------------- evidencia
# O nivel de evidencia e' a distancia entre "o padrao casou" e "eu abri o arquivo
# e o caminho e' explorave". Sem esse eixo, o PDF trata um grep e uma leitura com
# o mesmo peso, e a issue volta como "nao reproduz".
EVIDENCIA = {
    "padrao":      ("Padrão casou", "#94A3B8"),
    "lido":        ("Lido",         "#2563EB"),
    "corroborado": ("Corroborado",  "#059669"),
}
ORDEM_EVID = ["corroborado", "lido", "padrao"]
CONF_BASE = {"padrao": 0.45, "lido": 0.70, "corroborado": 0.90}
# Teto por nivel: confianca declarada nunca ultrapassa o que a evidencia sustenta.
# "O grep casou" com confianca 0,95 e' exatamente o erro que o teto existe para
# impedir -- inclusive quando quem declarou foi um modelo.
CONF_TETO = {"padrao": 0.60, "lido": 0.85, "corroborado": 1.00}
CONF_PISO = 0.10

STATUS_NAO_ACIONAVEL = {"corrigido", "falso_positivo", "risco_aceito", "aceito_por_design",
                        "a_validar"}
STATUS_ROTULO = {
    "aberto": "Aberto",
    "corrigido": "Corrigido",
    "falso_positivo": "Falso positivo",
    "risco_aceito": "Risco aceito",
    "aceito_por_design": "Aceito por design",
    "a_validar": "A validar",
}
# Tirar um achado do veredito e' decisao, e decisao sem justificativa escrita e'
# a mesma discussao voltando na auditoria seguinte. 'corrigido' entrou em 12/2026:
# trocar o status tirava o achado do veredito sem ninguem dizer onde estava o fix.
STATUS_COM_MOTIVO = {"corrigido", "falso_positivo", "risco_aceito", "aceito_por_design"}

# De onde veio a segunda fonte do 'corroborado'. Texto livre em 'fonte' aceitava
# "confirmei"; com o tipo declarado, cada um tem o que o --verificar conferir.
FONTE_TIPO = ("requisicao", "matriz_local", "personificacao", "ferramenta", "log")
# Verbo e rota com ao menos um caractere depois da barra: "GET / POST nao rodei" nao e' rota.
_REQ_HTTP = re.compile(r"(?i)\b(GET|HEAD|OPTIONS|POST|PUT|PATCH|DELETE)\s+(https?://\S+|/[^\s/:;,]\S*)")
# Requisicao que rodou tem resultado: status HTTP de 3 digitos (fora de IP, porta e caminho) ou
# a contagem em linhas ou bytes.
_REQ_RESULTADO = re.compile(r"(?i)(?<![\w./:-])[1-5][0-9]{2}(?![\w/-]|\.\w)|\b(?:linhas?|bytes?)\b")
# Ler pode, escrever nunca em producao. Em prosa o verbo so' conta em maiuscula ("o delete
# nao foi testado"); seguido de rota conta nas duas caixas. POST so' entra nas rotas do
# Supabase que escrevem: fora delas pode ser RPC de leitura.
_REQ_ESCRITA = re.compile(r"\b(DELETE|PUT|PATCH)\b|(?i:\b(DELETE|PUT|PATCH)\s+(?:https?://|/)\S)"
                          r"|(?i:\b(POST)\s+\S*?(?:/auth/v1/admin|/storage/v1|/rest/v1/(?!rpc/)\w))")
_HOST_LOCAL = re.compile(r"(?i)\blocalhost\b|127\.0\.0\.1|\[::1\]|0\.0\.0\.0|\blocal\b")
# "no local indicado pelo dono, em producao" tem a palavra local e nao e' host local.
_PRODUCAO = re.compile(r"(?i)\bprod(?:u[cç][aã]o)?\b")
# O minimo que cada tipo sem verbo HTTP nomeia: sem ele, "confirmei" passava por esses tres.
_FONTE_MINIMO = {
    "matriz_local": (re.compile(r"(?i)\bmatriz"), "não nomeia a matriz"),
    "personificacao": (re.compile(r"(?i)\b(?:anon|authenticated|service_role|papel|role)\b|\bcomo\s+\S"),
                       "não nomeia o papel personificado (anon, authenticated, service_role, "
                       "\"papel <nome>\" ou \"como <papel>\")"),
    "log": (re.compile(r"(?i)\blogs?\b|[\w.-]+/[\w.-]+"),
            "não diz de onde o log veio (a palavra \"log\" ou o caminho do arquivo)"),
}
# Entrada de ferramentas[] que e' a leitura do proprio auditor: nao e' segunda fonte. O termo
# vale em qualquer palavra do nome ("git grep", "code review"), nunca dentro de outra ("semgrep").
_LEITURA_PROPRIA = re.compile(
    r"\b(?:leitura|releitura|grep|rg|ripgrep|revisao|review|inspecao|manual|analise)\b")

# Onde esta' o fix, no 'motivo' de um corrigido: PR, commit ou arquivo:linha. O sha solto
# pede letra e digito: so' digito e' data ("03092026"), so' letra e' palavra ("cabeada").
_REF_PR = re.compile(r"(?<![\w&])#[0-9]+\b|/pull/[0-9]+\b|/merge_requests/[0-9]+\b|(?i:\bPR\s+[0-9]+\b|\bMR\s*![0-9]+\b)")
_REF_SHA = re.compile(r"(?i:\bcommit)\s+[0-9a-f]{7,40}\b"
                      r"|\b(?=[0-9a-f]*[0-9])(?=[0-9a-f]*[a-f])[0-9a-f]{7,40}\b")
# "arquivo:14", "arquivo#L14" e "arquivo linha 14".
_REF_LINHA = re.compile(r"([^\s:`'\",;#]+)(?::|#L|\s+linhas?\s+)([0-9]+)\b")
# Nome sem extensao nem barra so' vale como arquivo se existe na raiz; sem --raiz, estes.
_SEM_EXTENSAO = ("Dockerfile", "Makefile", "Procfile")
_URL = re.compile(r"\b\w+://\S+")

# 'a_validar' e' hipotese bloqueada por fato que o codigo nao mostra (header do
# proxy, config do provedor, policy do deploy). Nao recebe severidade no calculo:
# a 'severidade' declarada e' potencial, e so' serve para impedir que uma critica
# pendente saia LIBERADO.
CONDICAO_TIPO = {
    "autenticacao": "Nível de autenticação",
    "papel": "Papel ou permissão",
    "interacao": "Interação do usuário",
    "configuracao": "Configuração do sistema",
    "rede": "Rota ou rede",
    "dependencia": "Dependência externa",
    "estado": "Estado do dado",
    "tempo": "Janela de tempo",
}
CAMINHO_TIPO = {"entrada": "Entrada", "propagacao": "Propagação", "sink": "Sink"}

# --------------------------------------------------------------------------- compliance
# Rastreabilidade: cada achado aponta para quais controles de framework ele viola.
# Etiqueta sobre o achado ja' provado -- nao muda severidade nem veredito. Mapa e
# justificativa de cada controle em references/compliance-map.md. Controle que nao
# casa com o formato da norma vigente aborta o gerador, com ou sem --verificar:
# control ID inventado ou de versao aposentada nao vai para PDF de cliente.
COMPLIANCE_FRAMEWORKS = {
    "OWASP":     "OWASP Top 10:2025",
    "OWASP-API": "OWASP API Security Top 10:2023",
    "OWASP-LLM": "OWASP Top 10 for LLM Applications 2025",
    "ISO27001":  "ISO/IEC 27001:2022 (Anexo A)",
    "NIST-CSF":  "NIST CSF 2.0",
    "SOC2":      "SOC 2 (Trust Services Criteria)",
    "PCI-DSS":   "PCI DSS v4.0.1",
    "LGPD":      "LGPD (Lei 13.709/2018)",
}
ORDEM_FRAMEWORK = list(COMPLIANCE_FRAMEWORKS.keys())
# Formato de controle por framework, na versao vigente. Fecha o intervalo onde a
# norma fecha (ISO para em A.8.34, CSF 2.0 tem 22 categorias, LGPD tem 65 artigos).
COMPLIANCE_FORMATO = {
    "OWASP":     re.compile(r"A(0[1-9]|10):2025"),
    "OWASP-API": re.compile(r"API([1-9]|10):2023"),
    "OWASP-LLM": re.compile(r"LLM(0[1-9]|10):2025"),
    "ISO27001":  re.compile(r"A\.(5\.([1-9]|[12]\d|3[0-7])|6\.[1-8]|7\.([1-9]|1[0-4])"
                            r"|8\.([1-9]|[12]\d|3[0-4]))"),
    "NIST-CSF":  re.compile(r"(GV\.(OC|RM|RR|PO|OV|SC)|ID\.(AM|RA|IM)|PR\.(AA|AT|DS|PS|IR)"
                            r"|DE\.(CM|AE)|RS\.(MA|AN|CO|MI)|RC\.(RP|CO))(-\d{2})?"),
    "SOC2":      re.compile(r"CC(1\.[1-5]|2\.[1-3]|3\.[1-4]|4\.[12]|5\.[1-3]|6\.[1-8]"
                            r"|7\.[1-5]|8\.1|9\.[12])|A1\.[1-3]|C1\.[12]|PI1\.[1-5]"
                            r"|P[1-8]\.[1-7]"),
    "PCI-DSS":   re.compile(r"([1-9]|1[0-2])(\.\d{1,2}){0,3}"),
    "LGPD":      re.compile(r"Art\.([1-9]|[1-5]\d|6[0-5])"),
}
# Default por categoria: todo achado herda estes controles quando nao declara
# 'compliance' proprio. Subtipos (SSRF, chave de assinatura, deputado confuso) e
# dado pessoal (LGPD) entram por override no achado -- tabela no compliance-map.md.
COMPLIANCE_CATEGORIA = {
    "A1": ["OWASP:A01:2025", "OWASP-API:API1:2023", "ISO27001:A.8.3",
           "NIST-CSF:PR.AA", "SOC2:CC6.1", "PCI-DSS:7.2"],
    "A2": ["OWASP:A01:2025", "OWASP-API:API5:2023", "ISO27001:A.8.2",
           "NIST-CSF:PR.AA", "SOC2:CC6.3", "PCI-DSS:7.2"],
    "A3": ["OWASP:A01:2025", "OWASP-API:API1:2023", "ISO27001:A.8.3",
           "NIST-CSF:PR.AA", "SOC2:CC6.1", "PCI-DSS:7.2"],
    "A4": ["OWASP:A07:2025", "ISO27001:A.5.17", "NIST-CSF:PR.AA",
           "SOC2:CC6.1", "PCI-DSS:8.6.2"],
    "A5": ["OWASP:A05:2025", "ISO27001:A.8.28", "NIST-CSF:PR.PS", "PCI-DSS:6.2.4"],
    "A6": ["OWASP-LLM:LLM01:2025", "OWASP-LLM:LLM06:2025", "OWASP:A01:2025",
           "ISO27001:A.8.2", "NIST-CSF:PR.AA", "SOC2:CC6.3"],
}

# CWE: so' o formato, sem catalogo. Errar o numero e' possivel; inventar "CWE-XSS" ou
# escrever "cwe79" nao, porque o PDF vai para o cliente e a issue para o GitHub.
# [0-9], nao \d: o \d do Python casa digito de qualquer escrita, e "CWE-7٩" passava.
CWE_FORMATO = re.compile(r"CWE-[1-9][0-9]{0,4}")
# Contraevidencia que nao diz nada ("nenhuma", "n/a", "-") preenche o campo sem fazer o
# contraditorio. Abaixo deste tamanho nao cabe "o que pesa contra" e "por que nao derruba".
CONTRA_MINIMO = 15
CONTRA_VAZIAS = {"nenhuma", "nenhum", "nada", "n/a", "na", "nao", "não", "-", "--", "—",
                 "none", "nil", "null", "ok", "sem", "sem contraevidencia",
                 "sem contraevidência", "nao ha", "não há", "nao se aplica", "não se aplica"}

# Onde o juiz da Fase 5 tem que ter escrito a contraevidencia: nota que bloqueia ou
# pede revisao, sobre achado que alguem leu. Em 'padrao' ninguem abriu o arquivo, e
# nao ha leitura para contestar ainda.
SEV_COM_CONTRAEVIDENCIA = {"alta", "critica"}
EVID_COM_CONTRAEVIDENCIA = {"lido", "corroborado"}

VEREDITO = {
    "BLOQUEADO": ("Bloqueado", "#B91C1C"),
    "REVISAR":   ("Revisar",   "#D97706"),
    "LIBERADO":  ("Liberado",  "#059669"),
}

FERRAMENTA_ESTADO = {
    "executado":     ("Executado",     VERDE),
    "nao_aplicavel": ("Não aplicável", "#64748B"),
    "nao_instalado": ("Não instalado", "#B91C1C"),
    "falhou":        ("Falhou",        "#B91C1C"),
}
# Ferramenta que nao rodou deixa superficie sem medida: ausencia de achado ali nao
# e' evidencia de nada, e o PDF precisa dizer isso em vez de deixar o leitor supor.
ESTADO_SEM_MEDIDA = {"nao_instalado", "falhou"}

# --------------------------------------------------------------------------- invisiveis
# Zero-width e bidi (U+200B-200F, U+202A-202E, U+2060-2069, U+FEFF, U+061C) em campo copiado
# do alvo escondem ou reordenam texto no PDF e na issue (Trojan Source), e no meio de
# "password" tiram o valor da mascara de segredo. Saem de tudo o que vai para o
# entregavel, na entrada do montar_html; o --verificar le o dado cru e avisa.
# Mesma classe: hifen suave (U+00AD), juntor de grafema (U+034F), separador mongol (U+180E),
# preenchedores hangul (U+115F, U+1160, U+3164, U+FFA0) e o bloco de tags (U+E0000-E007F),
# que carrega uma instrucao inteira escondida para agente. Os seletores de variacao
# (U+FE00-FE0F) ficam: tira-los desfaz a apresentacao de emoji.
_INVISIVEL = re.compile("[\u00ad\u034f\u061c\u115f\u1160\u180e\u200b-\u200f\u202a-\u202e"
                        "\u2060-\u2069\u3164\ufeff\uffa0\U000e0000-\U000e007f]")


def _sem_invisiveis(obj):
    if isinstance(obj, str):
        return _INVISIVEL.sub("", obj)
    if isinstance(obj, list):
        return [_sem_invisiveis(x) for x in obj]
    if isinstance(obj, dict):
        return {_sem_invisiveis(k): _sem_invisiveis(v) for k, v in obj.items()}
    return obj


def _codigos_invisiveis(texto):
    return ", ".join(sorted({f"U+{ord(c):04X}" for c in _INVISIVEL.findall(texto)}))


def _invisiveis_em(obj, campo=""):
    """Pares (campo, codigos) de cada texto com caractere invisivel, descendo em listas e objetos."""
    if isinstance(obj, str):
        if _INVISIVEL.search(obj):
            yield campo, _codigos_invisiveis(obj)
    elif isinstance(obj, list):
        for i, x in enumerate(obj):
            yield from _invisiveis_em(x, f"{campo}[{i}]")
    elif isinstance(obj, dict):
        for k, v in obj.items():
            k = _sem_invisiveis(str(k))
            yield from _invisiveis_em(v, f"{campo}.{k}" if campo else k)


# --------------------------------------------------------------------------- redacao
# O relatorio copia trecho literal do codigo e a categoria A4 e' sobre segredo
# exposto: sem isto, o PDF entregue ao cliente vira o vazamento que ele denuncia.
def _mascarar_chave(m):
    """Chave de API com a mascara da A4 (ate' 12 caracteres so' "…", acima 4 + "…") e o
    tipo num rotulo, para o leitor saber o que rotacionar sem ver o valor."""
    v = m.group(0)
    if v.startswith("sk-proj-"):
        tipo = "chave de projeto OpenAI"
    elif v.startswith("sk-svcacct-"):
        tipo = "chave de conta de serviço OpenAI"
    elif v.startswith("sk-admin-"):
        tipo = "chave admin OpenAI"
    elif v.startswith("sk-ant-"):
        tipo = "chave Anthropic"
    elif v.startswith("whsec_"):
        tipo = "chave de webhook Stripe"
    elif v.startswith("AIza"):
        tipo = "chave de API do Google"
    elif v.startswith("SG."):
        tipo = "chave SendGrid"
    elif v[2] == "_":
        tipo = "chave Stripe " + v[:v.index("_", 3) + 1]
    else:
        tipo = "chave " + v[:3]
    return ("…" if len(v) <= 12 else v[:4] + "…") + f" [{tipo} redigida]"


_TIPO_TOKEN = (("gh", "GitHub"), ("github_pat_", "GitHub"), ("xox", "Slack"), ("xapp-", "Slack"),
               ("glpat-", "GitLab"), ("sb", "Supabase"), ("shpat_", "Shopify"), ("npm_", "npm"),
               ("hf_", "Hugging Face"))


def _mascarar_token(m):
    """Token de servico com a mesma mascara da chave e o servico no rotulo."""
    v = m.group(0)
    servico = next(s for p, s in _TIPO_TOKEN if v.startswith(p))
    return ("…" if len(v) <= 12 else v[:4] + "…") + f" [token do {servico} redigido]"


# Os prefixos sem \b (sb[ps]_, sb_secret_, shpat_, github_pat_, glpat-, xapp-, xox?-) aparecem
# dentro de nome comum: fetch_sbp_connection_pool, validate_github_pat_format_before_saving,
# slack-xapp-socket, taskxoxb-queue-handler.
# Corpo so' de palavras minusculas ligadas por _ ou - e' identificador, nao token. Token real
# (hex, base62 misto, ou comeca com digito) nao tem essa forma.
_NAO_PALAVRAS = r"(?![a-z]+(?:[_-][a-z0-9]+)+(?![A-Za-z0-9_-]))"


# Referencia a variavel e' ${...} ou $NOME no formato de env (maiusculas, digito e _). O resto
# que comeca com $ e' literal: "postgres://u:$ecret@h" tem senha, "postgres://u:$DB_PASS@h" nao.
_REF_ENV = r"\$[A-Z_][A-Z0-9_]*(?![A-Za-z0-9_])"

PADROES_SEGREDO = [
    # senha em URL (postgres://u:senha@h): ${VAR} ou $VAR no lugar da senha e' referencia
    (re.compile(r"([A-Za-z][A-Za-z0-9+.-]*://[^:/\s@]*:)(?!\$\{|" + _REF_ENV + r"@)[^\s@/{][^\s@/]*(@)"),
     r"\1[SEGREDO REDIGIDO]\2"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----",
                re.S), "[CHAVE PRIVADA REDIGIDA]"),
    # A forma da Fase 6 (eyJ + 20, com ou sem ponto) cobre o JWT de tres segmentos. Sem \b,
    # que deixava passar "Bearer%20eyJ..."; o lookbehind so' barra letra, para "keyJson..."
    # nao virar JWT.
    (re.compile(r"(?<![A-Za-z])eyJ[A-Za-z0-9._-]{20,}"), "[JWT REDIGIDO]"),
    # Prefixo especifico nao leva \b: em "Bearer%20sk_live_" e "x_ghp_" o caractere antes e'
    # de palavra, e a fronteira deixava o valor inteiro passar. A classe de cada um e' a da
    # Fase 6 ou mais larga; gh*_ fica sem _ no corpo, senao "laughs_counter" vira token.
    (re.compile(r"(?:[sr]k_(?:live|test)_[A-Za-z0-9]{16,}|sk-(?:proj|ant|svcacct|admin)-[A-Za-z0-9_-]{16,}"
                r"|whsec_[A-Za-z0-9+/=]{16,}|AIza[0-9A-Za-z_-]{35}"
                r"|SG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{40,})"), _mascarar_chave),
    (re.compile(r"(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_" + _NAO_PALAVRAS + r"[A-Za-z0-9_]{20,}"
                r"|xox[abprs]-" + _NAO_PALAVRAS + r"[A-Za-z0-9-]{10,}"
                r"|xapp-" + _NAO_PALAVRAS + r"[A-Za-z0-9-]{10,}"
                r"|glpat-" + _NAO_PALAVRAS + r"[A-Za-z0-9_-]{20,}"
                r"|sb[ps]_" + _NAO_PALAVRAS + r"[A-Za-z0-9_-]{12,}"
                r"|sb_secret_" + _NAO_PALAVRAS + r"[A-Za-z0-9_-]{16,}"
                r"|shpat_" + _NAO_PALAVRAS + r"[A-Za-z0-9_-]{12,}"
                r"|npm_[A-Za-z0-9]{36,}|hf_[A-Za-z0-9]{30,})"), _mascarar_token),
    # O sk-/rk- generico mantem a fronteira, senao "risk-..." vira chave.
    (re.compile(r"\b(?:sk|rk)-[A-Za-z0-9_-]{16,}"), _mascarar_chave),
    (re.compile(r"AKIA[0-9A-Z]{16}"), "[CHAVE AWS REDIGIDA]"),
]


def _mascara_a4(v):
    return "…" if len(v) <= 12 else v[:4] + "…"


# Default do compose e do shell (${var:-valor}, ${var-valor}): a evidencia e' o arquivo:linha, e
# todo literal do corpo sai com a mascara da A4 -- tambem o que vem depois de uma referencia
# interna, ${A:-${B}literal}, que uma regex parada na primeira } deixava cru. Referencia pura
# (${A:-${B}}, ${A:-${B:-${C}}}, ${A:-$HOME}) fica inteira. As chaves aninhadas se resolvem de
# dentro para fora: cada ${...} sem chave dentro vira um marcador, ate' nao sobrar nenhum.
# atalho: ${x-1} de template do JS sai como ${x-…} no PDF (cosmetico, o --verificar le o trecho cru); rever se o falso positivo atrapalhar a leitura de achado em JS
_NOME_DEFAULT = r"[A-Za-z_][A-Za-z0-9_]*:?-"
_DEFAULT = re.compile(r"\$\{" + _NOME_DEFAULT)
_INTERNA = re.compile(r"\$\{(?:(" + _NOME_DEFAULT + r")([^{}\n]*)|[^{}\n]*)\}")
_PEDACO = re.compile(r"(\0\d+\0|" + _REF_ENV + r")|(?:(?!" + _REF_ENV + r")[^\0])+")


def _redigir_defaults(texto):
    if not _DEFAULT.search(texto):
        return texto, 0
    guardados, n = [], [0]

    def literal(m):
        if m.group(1) or not re.search(r"[A-Za-z0-9]", m.group(0)):
            return m.group(0)
        n[0] += 1
        return _mascara_a4(m.group(0))

    def guardar(m):
        txt = m.group(0) if m.group(1) is None else "${" + m.group(1) + _PEDACO.sub(literal, m.group(2)) + "}"
        guardados.append(txt)
        return f"\0{len(guardados) - 1}\0"

    while True:
        novo = _INTERNA.sub(guardar, texto)
        if novo == texto:
            break
        texto = novo

    def restaurar(t):
        return re.sub(r"\0(\d+)\0", lambda m: restaurar(guardados[int(m.group(1))]), t)

    return restaurar(texto), n[0]


# O prefixo opcional cobre POSTGRES_PASSWORD, DB_PASSWORD, JWT_SECRET e afins:
# sem ele o \b encosta no _ do meio do nome e a chave escapa da redacao. O sufixo cobre
# AWS_SECRET_ACCESS_KEY e secretAccessKey, em que o [:=] nao vem logo depois da palavra.
_CHAVE = (r"(?:[A-Za-z0-9]+[_-])?"
          r"(?:api[_-]?key|secret|token|passwd|password|pwd|senha|private[_-]?key)[A-Za-z0-9_]*")
# Atribuicao com literal entre aspas: alta precisao, redige sempre. O lookahead pula
# o valor que ja' e' a chave mascarada acima, para nao apagar o rotulo do tipo.
_ATRIB_ASPAS = re.compile(r"(?i)\b(" + _CHAVE + r"[\"']?\s*[:=>]{1,2}\s*)([\"'])"
                          r"(?!(?:[^\"'\n]{4})?… \[[^\]\n]+ redigid[ao]\]\2)([^\"'\n]{8,})\2")
# Mesma atribuicao sem aspas. O valor pode ter ., (, $ e { no meio (DB_PASSWORD=minha.senha.x);
# o que fica de fora e' o valor que COMECA como referencia: req.body.password,
# process.env.TOKEN, ${VAR}, this.x, env.X, os.environ. O default do compose ja' saiu
# mascarado acima, e a chave logo depois de "${" e' o nome da variavel do compose, nao
# atribuicao: ${API_TOKEN:-${VAULT_TOKEN}} fica inteiro. Colchete e "…" ficam fora da classe
# para nao remascarar um rotulo.
_ATRIB_NUA = re.compile(
    r"(?i)(?<!\$\{)\b(" + _CHAVE + r"\s*[:=]\s*)"
    r"(?!req\.|process\.|this\.|env\.|os\.environ|[${(])"
    r"([^\s\"'`,;\[\]…]{8,})(?=\s|$|[,;])")


# Credencial em PROSA: a que o auditor usou, criou ou restaurou ("senha restaurada para X",
# "Senha temporaria das contas: X"). Nao tem `chave = valor`, entao os padroes acima nao pegam,
# e foi assim que a senha de conta real ficou em dois relatorios de pentest (11/2026). Depois
# da palavra, na mesma frase (ate' 60 caracteres), sai o primeiro termo com cara de senha:
# 8+ caracteres, com letra, digito e mais simbolo ou caixa mista. Caminho de arquivo (tem "/")
# e identificador (password_min_length) ficam de fora.
# atalho: senha so' de letras ou so' de digitos em prosa nao e' reconhecida; rever se um relatorio trouxer uma
_PROSA_CHAVE = re.compile(r"(?i)(?<![\w-])(?:senhas?|passwords?|passwd|credencia(?:l|is))(?![\w-])")
_PROSA_VALOR = re.compile(r"(?<![\w/.\[])(?=[^\s/()]*[A-Za-z])(?=[^\s/()]*\d)"
                          r"(?=[^\s/()]*(?:[^\w\s/()`\"',;:.]|[a-z][^\s/()]*[A-Z]|[A-Z][^\s/()]*[a-z]))"
                          r"[^\s/()`\"',;…\[\]]{8,}(?![/(\w])")


def _redigir_prosa(texto):
    n, partes, pos = 0, [], 0
    for m in _PROSA_CHAVE.finditer(texto):
        if m.end() < pos:
            continue
        fim = m.end() + 60
        corte = re.search(r"\n|\.\s", texto[m.end():fim])
        if corte:
            fim = m.end() + corte.start()
        v = _PROSA_VALOR.search(texto, m.end(), min(fim, len(texto)))
        if v and "REDIGID" not in v.group(0).upper():
            partes.append(texto[pos:v.start()] + "[SEGREDO REDIGIDO]")
            pos = v.end()
            n += 1
    return "".join(partes) + texto[pos:], n


def redigir_segredos(texto):
    """Mascara segredo em trecho de codigo. Devolve (texto, quantidade_mascarada)."""
    if not texto:
        return texto, 0
    total = 0
    for padrao, marca in PADROES_SEGREDO:
        texto, n = padrao.subn(marca, texto)
        total += n
    texto, n = _redigir_defaults(texto)
    total += n
    texto, n = _ATRIB_ASPAS.subn(r"\1\2[SEGREDO REDIGIDO]\2", texto)
    total += n
    texto, n = _ATRIB_NUA.subn(r"\1[SEGREDO REDIGIDO]", texto)
    total += n
    texto, n = _redigir_prosa(texto)
    total += n
    return texto, total


# Todo campo de texto do achado e da issue passa pela mascara, sem escotilha: o auditor cola o
# valor no titulo, no por_que ou na correcao tanto quanto no trecho, e dali ele ia cru para o PDF
# e para o GitHub. Ficam como estao os campos que o --verificar e o calculo leem, o trecho (que
# tem a escotilha propria) e o markdown da issue (mascarado em montar_corpo_issue).
_CAMPOS_ESTRUTURAIS = frozenset({
    "id", "arquivo", "linhas", "linha", "categoria", "severidade", "evidencia", "status", "tipo",
    "confianca", "compliance", "cwe", "desde", "redacao", "achados", "trecho", "markdown",
    "fonte_tipo", "revisto_em"})


def _redigir_campos(obj, redacoes):
    if isinstance(obj, str):
        texto, n = redigir_segredos(obj)
        redacoes[0] += n
        return texto
    if isinstance(obj, list):
        return [_redigir_campos(x, redacoes) for x in obj]
    if isinstance(obj, dict):
        return {k: v if k in _CAMPOS_ESTRUTURAIS else _redigir_campos(v, redacoes)
                for k, v in obj.items()}
    return obj


# As listas de texto livre fora de achados e issues. Em pontos_fortes a evidencia e' texto
# ("api/x.ts:22" e o que mais o auditor colar), nao o nivel do achado, e passa pela mascara.
# O --verificar le recomendacoes[].achados do dado cru: a redacao so' entra no montar_html.
def _redigir_livres(d, redacoes):
    livres = {k: [_redigir_campos(x, redacoes) for x in d[k]]
              for k in ("pontos_fortes", "pontos_fracos", "hardening", "recomendacoes")
              if isinstance(d.get(k), list)}
    for f in livres.get("pontos_fortes", []):
        if isinstance(f, dict) and isinstance(f.get("evidencia"), str):
            f["evidencia"] = _redigir_campos(f["evidencia"], redacoes)
    return livres

CHROMES = [
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
]


def achar_chrome():
    for nome in ("google-chrome", "chromium", "chromium-browser", "brave-browser",
                 "microsoft-edge", "google-chrome-stable"):
        p = shutil.which(nome)
        if p:
            return p
    for p in CHROMES:
        if os.path.exists(p):
            return p
    return None


def e(txt):
    return html.escape(str(txt if txt is not None else ""))


def num(valor):
    """Numero com virgula decimal, que e' como o leitor do relatorio escreve."""
    return f"{valor:.2f}".replace(".", ",")


# --------------------------------------------------------------------------- evidencia

def nivel_evidencia(a):
    """Nivel declarado, com 'padrao' como default deliberado.

    Quem nao declarou nao confirmou: o default conservador forca a declaracao em
    vez de presumir leitura que ninguem fez.
    """
    nivel = str(a.get("evidencia", "padrao")).strip().lower()
    return nivel if nivel in EVIDENCIA else "padrao"


def confianca(a):
    """Confianca efetiva do achado, limitada pelo teto do nivel de evidencia."""
    nivel = nivel_evidencia(a)
    bruta = a.get("confianca")
    if bruta is None:
        return CONF_BASE[nivel]
    try:
        bruta = float(bruta)
    except (TypeError, ValueError):
        return CONF_BASE[nivel]
    return round(max(CONF_PISO, min(CONF_TETO[nivel], bruta)), 2)


def status_achado(a):
    st = str(a.get("status", "aberto")).strip().lower()
    return st if st in STATUS_ROTULO else "aberto"


def acionavel(a):
    return status_achado(a) not in STATUS_NAO_ACIONAVEL


def framework_de(controle):
    """Prefixo de framework de um control ID ('OWASP:A01:2025' -> 'OWASP')."""
    return str(controle).split(":", 1)[0].strip()


def erros_compliance(a):
    """Problemas do campo 'compliance' de um achado: nao-lista, framework fora da
    lista ou controle fora do formato da norma vigente. Lista vazia = ok."""
    ident = a.get("id", "?")
    comp = a.get("compliance")
    if comp is None:
        return []
    if not isinstance(comp, list):
        return [f"achado {ident}: 'compliance' deve ser lista de \"FRAMEWORK:CONTROLE\", "
                f"veio {type(comp).__name__}"]
    erros = []
    for c in comp:
        fw, _, ctrl = str(c).partition(":")
        fw, ctrl = fw.strip(), ctrl.strip()
        if fw not in COMPLIANCE_FRAMEWORKS:
            erros.append(f"achado {ident}: controle {c!r} com framework desconhecido "
                         f"— use {', '.join(COMPLIANCE_FRAMEWORKS)}")
        elif not COMPLIANCE_FORMATO[fw].fullmatch(ctrl):
            dica = (" — o OWASP Top 10 vigente e' o 2025; remapeie pelo compliance-map.md"
                    if fw == "OWASP" and ctrl.endswith(":2021") else "")
            erros.append(f"achado {ident}: controle {c!r} nao existe em "
                         f"{COMPLIANCE_FRAMEWORKS[fw]}{dica}")
    return erros


def erros_campos_juiz(a):
    """Forma de 'cwe' e 'muda_severidade_se'. Aborta o gerador como o compliance: valor
    fora do formato nao vira etiqueta no PDF. A presenca da contraevidencia e' regra do
    --verificar (erros_contraevidencia), nao daqui."""
    ident = a.get("id", "?")
    erros = []
    if "cwe" in a:
        cwe = a["cwe"]
        lista = [cwe] if isinstance(cwe, str) else cwe
        if (not isinstance(lista, list) or not lista
                or not all(isinstance(c, str) and CWE_FORMATO.fullmatch(c.strip()) for c in lista)):
            erros.append(f"achado {ident}: 'cwe' deve ser \"CWE-<número>\" ou lista deles "
                         f"(ex.: \"CWE-639\"), veio {cwe!r}")
    if "muda_severidade_se" in a:
        muda = a["muda_severidade_se"]
        if not (isinstance(muda, list) and all(isinstance(m, str) for m in muda)):
            erros.append(f"achado {ident}: 'muda_severidade_se' deve ser lista de frases, "
                         f"veio {type(muda).__name__}")
    if "contraevidencia" in a and not isinstance(a["contraevidencia"], str):
        erros.append(f"achado {ident}: 'contraevidencia' deve ser texto, "
                     f"veio {type(a['contraevidencia']).__name__}")
    return erros


def erros_contraevidencia(a):
    """Alta ou critica acionavel, lida ou corroborada, sem contraevidencia escrita: o juiz
    nao registrou o que tentou derrubar, e o veredito fica sem o contraditorio."""
    # Mesma leitura crua do calcular_veredito: a severidade ja' foi validada contra o enum
    # exato no main, e nenhum dos dois normaliza o que o outro nao normaliza.
    sev = a.get("severidade")
    if (sev not in SEV_COM_CONTRAEVIDENCIA or not acionavel(a)
            or nivel_evidencia(a) not in EVID_COM_CONTRAEVIDENCIA):
        return []
    o_que = ("escreva a evidência mais forte contra o achado (o guard, o middleware, a policy "
             "que pareceria proteger) e por que ela não o derruba")
    texto = a.get("contraevidencia")
    texto = texto.strip() if isinstance(texto, str) else ""
    if not texto:
        return [f"achado {a.get('id', '?')}: {sev} {nivel_evidencia(a)} sem 'contraevidencia' — "
                f"{o_que}"]
    nucleo = texto.lower().strip(" .;:!")
    if nucleo in CONTRA_VAZIAS or len(texto) < CONTRA_MINIMO:
        return [f"achado {a.get('id', '?')}: 'contraevidencia' {texto!r} não diz nada — {o_que}. "
                f"Se nada pesa contra, diga o que você procurou e não achou"]
    return []


def cwes_do_achado(a):
    cwe = a.get("cwe")
    lista = [cwe] if isinstance(cwe, str) else (cwe if isinstance(cwe, list) else [])
    return [str(c).strip() for c in lista if str(c).strip()]


def compliance_do_achado(a):
    """Controles do achado: os declarados em 'compliance', senao o default da
    categoria. Lista vazia quando nem um nem outro existe (categoria fora do mapa)."""
    decl = a.get("compliance")
    if isinstance(decl, list) and decl:
        return [str(c).strip() for c in decl if str(c).strip()]
    return list(COMPLIANCE_CATEGORIA.get(str(a.get("categoria", "")).strip().upper(), []))


def cobertura_compliance(achados):
    """Agrega controles -> ids de achado acionavel, agrupado por framework.

    Devolve OrderedDict {framework: {controle: [ids]}} na ordem de ORDEM_FRAMEWORK,
    controles ordenados. So conta achado acionavel: falso positivo e risco aceito
    nao 'violam' controle."""
    from collections import OrderedDict
    bruto = {}
    for a in achados:
        if not acionavel(a):
            continue
        aid = a.get("id", "?")
        for c in compliance_do_achado(a):
            bruto.setdefault(c, [])
            if aid not in bruto[c]:
                bruto[c].append(aid)
    por_fw = OrderedDict()
    for fw in ORDEM_FRAMEWORK:
        controles = {c: ids for c, ids in bruto.items() if framework_de(c) == fw}
        if controles:
            por_fw[fw] = OrderedDict(sorted(controles.items()))
    return por_fw


def calcular_veredito(achados):
    """Veredito deterministico da auditoria. Devolve (chave, motivo).

    Regra, na ordem: critica com confianca >= 0,50 bloqueia; alta corroborada ou
    com confianca >= 0,70 bloqueia; critica ainda nao confirmada, alta restante e
    media pedem revisao. Achado nao acionavel (corrigido, falso positivo, risco
    aceito) nao pesa.

    Severidade sozinha nao decide: 'alta' que so' bateu num grep vai para revisao,
    nao para bloqueio. E' o que separa o veredito de uma contagem de chips. O
    inverso tambem vale: critica sem confirmacao nunca sai LIBERADO -- confianca
    baixa e' motivo para ir confirmar, nao para dar o assunto por encerrado.
    """
    gate, motivo = "LIBERADO", "Nenhum achado acionável acima do limiar de política."
    for a in achados:
        if status_achado(a) == "a_validar":
            # Hipotese, nao achado: nao bloqueia. Mas critica potencial pendente
            # nunca deixa o veredito sair LIBERADO -- o bloqueio e' para resolver.
            if a.get("severidade") == "critica" and gate == "LIBERADO":
                gate, motivo = "REVISAR", (f"{a.get('id', '?')}: crítica potencial a validar — "
                                           f"resolva o bloqueio antes de liberar.")
            continue
        if not acionavel(a):
            continue
        sev = a.get("severidade", "informativa")
        nivel, cf = nivel_evidencia(a), confianca(a)
        rotulo = f"{a.get('id', '?')} ({SEV.get(sev, ('?',))[0].lower()}, confiança {num(cf)})"
        if sev == "critica":
            if cf >= 0.50:
                return "BLOQUEADO", f"{rotulo}: crítica com confiança suficiente."
            if gate == "LIBERADO":
                gate, motivo = "REVISAR", f"{rotulo}: crítica ainda não confirmada — confirme antes de liberar."
        elif sev == "alta":
            if nivel == "corroborado":
                return "BLOQUEADO", f"{rotulo}: alta corroborada por segunda fonte."
            if cf >= 0.70:
                return "BLOQUEADO", f"{rotulo}: alta com confiança ≥ 0,70."
            if gate == "LIBERADO":
                gate, motivo = "REVISAR", f"{rotulo}: alta ainda não confirmada por leitura."
        elif sev == "media" and gate == "LIBERADO":
            gate, motivo = "REVISAR", f"{rotulo}: média aberta."
    return gate, motivo


def trecho_redigido(a):
    """Trecho do achado ja' mascarado. 'redacao': false desliga, para o caso em que
    o valor literal E' a evidencia (default publico versionado, por exemplo)."""
    trecho = a.get("trecho")
    if not trecho or a.get("redacao") is False:
        return trecho, 0
    return redigir_segredos(trecho)


# --------------------------------------------------------------------------- memoria
# A auditoria anterior e' insumo, e cada achado dela tem de reaparecer com destino. Em
# pentests de 2026, achado que a propria skill tinha registrado seguia aberto dois meses
# depois e um aceite antigo foi explorado: a Fase 0 pedia o destino em prosa e nada
# falhava sem ele.
STATUS_REVISAVEL = {"falso_positivo", "risco_aceito", "aceito_por_design"}
# Sem solucao ainda: o aberto e a hipotese a validar. Os dois envelhecem entre rodadas, e
# lead pendente que ninguem data fica invisivel no quadro.
STATUS_PENDENTE = {"aberto", "a_validar"}
PASTA_AUDITORIA = "docs/security-audit/"
_SHA = re.compile(r"[0-9a-fA-F]{7,40}")


def _data(txt):
    """dd/mm/aaaa -> date, ou None quando nao e' data."""
    try:
        return datetime.datetime.strptime(str(txt).strip(), "%d/%m/%Y").date()
    except ValueError:
        return None


def _br(data):
    return data.strftime("%d/%m/%Y")


def _categoria(a):
    return str(a.get("categoria") or "").strip().upper()


def _arquivo(a):
    return str(a.get("arquivo") or "").strip()


def _titulo(a):
    """Titulo sem caixa, acento nem espaco sobrando."""
    titulo = unicodedata.normalize("NFKD", _INVISIVEL.sub("", str(a.get("titulo") or "")))
    return " ".join("".join(c for c in titulo if not unicodedata.combining(c)).lower().split())


def impressao(a):
    """Identidade do achado quando o id mudou entre rodadas: categoria + arquivo + titulo
    sem caixa, acento nem espaco sobrando. Faltou um eixo, devolve None: achado sem
    arquivo ou sem titulo nao casa com outro por acaso."""
    cat, arq, titulo = _categoria(a), _arquivo(a), _titulo(a)
    return (cat, arq, titulo) if cat and arq and titulo else None


def _mesmo_achado(ant, a):
    """O id so' fecha o par se o conteudo acompanha: mesma categoria e mesmo arquivo ou
    mesmo titulo. JSON novo numerado do zero repete F1..Fn em achados que sao outros."""
    return _categoria(ant) == _categoria(a) and bool(
        (_arquivo(ant) and _arquivo(ant) == _arquivo(a))
        or (_titulo(ant) and _titulo(ant) == _titulo(a)))


def parear(antigos, atuais):
    """Par de cada achado antigo no JSON atual: lista de (antigo, indice do atual ou None,
    indice do atual que reutilizou o id dele ou None).

    Primeiro por id, se o conteudo acompanha; o que sobrar, pela impressao, entre os atuais
    ainda sem par. Id reutilizado em outro achado nao cai para a impressao: quem chama
    acusa. Cada atual fecha par com um antigo so'. Arquivo renomeado quebra o par e o antigo
    sai como sumido: falha para o lado que pede decisao."""
    por_id = {}
    for i, a in enumerate(atuais):
        if a.get("id") is not None:
            por_id.setdefault(str(a.get("id")), i)
    pares, usados = [], set()
    for ant in antigos:
        i = por_id.get(str(ant.get("id"))) if ant.get("id") is not None else None
        reuso = None
        if i is not None and not _mesmo_achado(ant, atuais[i]):
            i, reuso = None, i
        elif i in usados:
            i = None
        if i is not None:
            usados.add(i)
        pares.append([ant, i, reuso])
    por_impressao = {}
    for i, a in enumerate(atuais):
        if i not in usados and impressao(a):
            por_impressao.setdefault(impressao(a), i)
    for par in pares:
        i = por_impressao.get(impressao(par[0])) if par[1] is None and par[2] is None else None
        if i is not None and i not in usados:
            usados.add(i)
            par[1] = i
    return [tuple(par) for par in pares]


def _desde_antigo(ant, data_antiga):
    """Desde quando o achado antigo existe: o 'desde' dele ou, sem ele, a data da auditoria
    em que apareceu."""
    return _data(ant.get("desde")) or data_antiga


# O arquivo antigo commitado e' historico: quem corrige campo invalido dele corrige a copia.
_SAIDA_ANTIGO = ("corrija o campo na cópia extraída (a que foi passada em --anterior), não no "
                 "histórico do repositório")


def carregar_anterior(caminho, dados):
    """findings.json da auditoria anterior, extraido ANTES de a rodada atual sobrescrever.

    Arquivo errado ou truncado e' recusado aqui: aceito, viraria "0 achados com destino
    conferido", ou um traceback mais adiante."""
    try:
        ant = json.loads(Path(caminho).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise SystemExit(f"--anterior: não consegui ler {caminho}: {exc}")
    if not isinstance(ant, dict) or not isinstance(ant.get("achados"), list):
        raise SystemExit(f"--anterior: {caminho} não é um findings.json (objeto com a lista "
                         f"'achados')")
    for n, a in enumerate(ant["achados"]):
        onde = f"--anterior: achados[{n}]"
        if not isinstance(a, dict):
            raise SystemExit(f"{onde} não é objeto: {caminho} está truncado ou não é o "
                             f"findings.json da auditoria anterior")
        if a.get("id") is not None and not isinstance(a["id"], (str, int)):
            raise SystemExit(f"{onde}: 'id' tem de ser texto ou número")
        st = a.get("status")
        if st is not None and str(st).strip().lower() not in STATUS_ROTULO:
            raise SystemExit(f"{onde}: status inválido {st!r} (use: {', '.join(STATUS_ROTULO)}) "
                             f"— {_SAIDA_ANTIGO}")
    # O arquivo atual passado como antigo casa tudo consigo mesmo e a conferencia vira teatro.
    if ant == dados:
        raise SystemExit("--anterior é o próprio findings.json desta auditoria: extraia o antigo "
                         "antes de sobrescrever (git show <ref>:docs/security-audit/findings.json)")
    return ant


def erros_anterior(dados, anterior):
    """Destino de cada achado antigo: nada some, id antigo nao vira outro achado, o que segue
    aberto ou a validar carrega a data de quando apareceu, e todo aceite ou descarte foi
    relido nesta rodada."""
    data_antiga = _data(anterior.get("data"))
    if data_antiga is None:
        return [f"--anterior: o findings.json antigo não tem 'data' em dd/mm/aaaa — "
                f"{_SAIDA_ANTIGO}"]
    hoje = _data(dados.get("data"))
    if hoje is None:  # verificar() ja' cobrou a 'data' do topo
        return []
    if data_antiga > hoje:
        return [f"--anterior: a auditoria anterior ({_br(data_antiga)}) é posterior a esta "
                f"({_br(hoje)}) — os arquivos estão trocados, ou a 'data' de um deles está errada"]
    erros = []
    # A capa e a cobertura saem deste campo: sem ele o PDF chamava de primeira uma auditoria
    # que tinha quadro "Desde a auditoria anterior".
    declarada = dados.get("auditoria_anterior")
    if not isinstance(declarada, dict) or not declarada:
        erros.append("findings.json sem 'auditoria_anterior' (data, arquivo, nota): com "
                     "--anterior, declare a auditoria anterior que foi reverificada")
    elif _data(declarada.get("data")) != data_antiga:
        erros.append(f"auditoria_anterior.data {str(declarada.get('data', ''))!r} difere da "
                     f"'data' do findings.json antigo ({_br(data_antiga)})")
    atuais = dados.get("achados", [])
    for a in atuais:
        desde = _data(a.get("desde"))
        if desde and desde > hoje:
            erros.append(f"achado {a.get('id', '?')}: 'desde' {_br(desde)} é posterior à data "
                         f"desta auditoria ({_br(hoje)})")
    for ant, i, reuso in parear(anterior["achados"], atuais):
        st_ant, ant_id = status_achado(ant), ant.get("id", "?")
        de_onde = f"{_categoria(ant) or '?'} {_arquivo(ant) or '?'}"
        ref = data_antiga
        if ant.get("desde") not in (None, ""):
            ref = _data(ant.get("desde"))
            if ref is None:
                erros.append(f"achado antigo {ant_id}: 'desde' {str(ant.get('desde'))!r} não é "
                             f"dd/mm/aaaa — a idade dele não pode ser conferida; "
                             f"{_SAIDA_ANTIGO}")
                continue
            if ref > hoje:
                erros.append(f"achado antigo {ant_id}: 'desde' {_br(ref)} é posterior à data "
                             f"desta auditoria ({_br(hoje)})")
                continue
        if reuso is not None:
            erros.append(f"id {ant_id} reutilizado para outro achado (antes: {de_onde}): dê id "
                         f"novo a este e destino ao antigo; se é o mesmo achado, mantenha o "
                         f"'arquivo' ou o 'titulo' de antes")
            continue
        if i is None:
            quando = (f"{st_ant} desde {_br(ref)}" if st_ant in STATUS_PENDENTE
                      else f"{st_ant} em {_br(data_antiga)}")
            erros.append(f"achado antigo {ant_id} ({ant.get('severidade', '?')}, "
                         f"{quando}) sumiu sem destino: carregue-o como corrigido, aberto, "
                         f"falso_positivo, risco_aceito ou aceito_por_design")
            continue
        a = atuais[i]
        ident, st = a.get("id", "?"), status_achado(a)
        if st_ant in STATUS_PENDENTE and st in STATUS_PENDENTE:
            # Formato do 'desde' e' erro do verificar(), com ou sem --anterior.
            desde = _data(a.get("desde"))
            if a.get("desde") in (None, ""):
                erros.append(f"achado {ident}: segue {st} desde a auditoria anterior e está "
                             f"sem 'desde' — se é o mesmo achado do antigo {ant_id} ({de_onde}), "
                             f"use {_br(ref)}")
            elif desde and desde > ref:
                erros.append(f"achado {ident}: 'desde' {_br(desde)} é posterior ao da auditoria "
                             f"anterior ({_br(ref)}) — a idade do achado não recomeça a cada rodada")
        # Aceitar ou descartar um achado antigo e' decisao desta rodada, viesse ele aberto ou
        # ja' aceito: a regra so' para status mantido deixava a troca de status de saida.
        if st in STATUS_REVISAVEL and _data(a.get("revisto_em")) != hoje:
            if st == st_ant:
                erros.append(f"achado {ident}: {st} carregado da auditoria anterior sem "
                             f"'revisto_em' igual à data desta auditoria ({_br(hoje)}) — "
                             f"releia o código de hoje antes de manter o status")
            else:
                erros.append(f"achado {ident}: virou {st} nesta auditoria sem 'revisto_em' "
                             f"igual à data desta auditoria ({_br(hoje)}) — o antigo "
                             f"{ant_id} era {st_ant}; releia o código de hoje e grave a data")
    return erros


def resumo_memoria(atuais, data_atual, anterior):
    """O que mudou desde a auditoria anterior, para o quadro do PDF. 'persistem' leva, por
    indice do achado atual, (desde, idade em dias na data desta auditoria)."""
    data_antiga, hoje = _data(anterior.get("data")), _data(data_atual)
    pares = parear(anterior["achados"], atuais)
    m = {"novos": len(atuais) - len({i for _, i, _ in pares if i is not None}),
         "persistem": {}, "a_validar": 0, "corrigidos": 0, "reclassificados": 0,
         "sumidos": [str(ant.get("id", "?")) for ant, i, _ in pares if i is None]}
    for ant, i, _ in pares:
        if i is None:
            continue
        st, st_ant = status_achado(atuais[i]), status_achado(ant)
        if st_ant in STATUS_PENDENTE and st in STATUS_PENDENTE:
            # A mais antiga das duas: um 'desde' encurtado no JSON atual nao rejuvenesce o achado.
            datas = [x for x in (_data(atuais[i].get("desde")), _desde_antigo(ant, data_antiga)) if x]
            desde = min(datas) if datas else None
            m["persistem"][i] = (desde, (hoje - desde).days if hoje and desde else None)
            m["a_validar"] += st == "a_validar"
        elif st == "corrigido" and st_ant != "corrigido":
            m["corrigidos"] += 1
        elif st_ant in STATUS_PENDENTE and st in STATUS_REVISAVEL:
            m["reclassificados"] += 1
    return m


def _idade(dias):
    return "" if dias is None else f" ({dias} dia{'' if dias == 1 else 's'})"


def bloco_memoria(m):
    """Quadro 'Desde a auditoria anterior' e os avisos do que segue aberto ou ficou sem destino."""
    itens = "".join(f"<li>{rotulo} <b>{n}</b></li>" for rotulo, n in (
        ("Novos", m["novos"]), ("Persistem", len(m["persistem"])),
        ("Corrigidos", m["corrigidos"]), ("Reclassificados", m["reclassificados"])))
    p = ['<div class="nota evitar-quebra"><b>Desde a auditoria anterior</b>'
         f'<ul class="legenda">{itens}</ul>'
         '<div style="color:#64748B;font-size:9pt">Persistem: abertos ou a validar antes e '
         'agora. Reclassificados: eram abertos ou a validar e viraram falso positivo, risco '
         'aceito ou aceito por design.</div></div>']
    validar = m["a_validar"]
    abertos = len(m["persistem"]) - validar
    if abertos or validar:
        partes = []
        if abertos:
            partes.append("1 achado da auditoria anterior continua aberto" if abertos == 1
                          else f"{abertos} achados da auditoria anterior continuam abertos")
        if validar and abertos:
            partes.append(f"{validar} segue a validar" if validar == 1
                          else f"{validar} seguem a validar")
        elif validar:
            partes.append("1 achado da auditoria anterior segue a validar" if validar == 1
                          else f"{validar} achados da auditoria anterior seguem a validar")
        texto = " e ".join(partes)
        datados = [x for x in m["persistem"].values() if x[0]]
        if datados:
            velho = min(datados, key=lambda x: x[0])
            texto += f"; o mais antigo desde {_br(velho[0])}{_idade(velho[1])}"
        p.append(f'<div class="aviso"><b>{e(texto)}.</b></div>')
    if m["sumidos"]:
        n = len(m["sumidos"])
        texto = ("1 achado da auditoria anterior sem destino" if n == 1
                 else f"{n} achados da auditoria anterior sem destino")
        p.append(f'<div class="aviso"><b>{e(texto)} neste relatório ({e(", ".join(m["sumidos"]))}).'
                 '</b> Rode o --verificar --anterior e dê destino a cada um antes de entregar.</div>')
    return "".join(p)


# C0, DEL, C1 e substituto solto: ESC e companhia reescrevem a tela e o titulo do terminal.
_CONTROLE = re.compile("[\x00-\x1f\x7f-\x9f\ud800-\udfff]")


def _campo_lista(valor):
    """Um campo de texto livre do --listar. Vem do repo auditado e vai para o terminal e para
    a conversa: sai sem invisivel nem caractere de controle, com segredo mascarado (a regra
    de ferro vale para todo campo, nao so' para o titulo) e sem o '|' que forjaria coluna."""
    txt = _CONTROLE.sub("", _INVISIVEL.sub("", " ".join(str(valor).split())))
    return redigir_segredos(txt)[0].replace("|", "/").strip() or "?"


def listar(dados):
    """Um achado por linha. E' como a Fase 0 rele a auditoria anterior. O JSON antigo vem do
    repo auditado e e' entrada nao confiavel: status, severidade e data so' saem se forem do
    formato (senao '?'), e o texto livre passa por _campo_lista."""
    achados = dados.get("achados")
    achados = [a for a in achados if isinstance(a, dict)] if isinstance(achados, list) else []
    data = _data(dados.get("data"))
    print(f"auditoria de {_br(data) if data else '?'} · {len(achados)} achado(s)")
    for a in achados:
        st = str(a.get("status", "aberto")).strip().lower()
        sev = a.get("severidade")
        desde = _data(a.get("desde")) if a.get("desde") not in (None, "") else data
        local = _campo_lista(a.get("arquivo", "?"))
        if a.get("linhas"):
            local += ":" + _campo_lista(a["linhas"])
        print(" | ".join((_campo_lista(a.get("id", "?")), st if st in STATUS_ROTULO else "?",
                          sev if isinstance(sev, str) and sev in SEV else "?",
                          f"desde {_br(desde) if desde else '?'}", local,
                          _campo_lista(a.get("titulo", "")))))


# --------------------------------------------------------------------------- SVG

def donut(contagem, raio=78, espessura=30):
    """Rosca por severidade. Sem lib: um circle por fatia com stroke-dasharray."""
    total = sum(contagem.values())
    cx = cy = raio + espessura / 2 + 2
    circ = 2 * 3.14159265 * raio
    if total == 0:
        return (f'<svg viewBox="0 0 {cx*2} {cy*2}" width="200" height="200">'
                f'<circle cx="{cx}" cy="{cy}" r="{raio}" fill="none" stroke="#E2E8F0" '
                f'stroke-width="{espessura}"/>'
                f'<text x="{cx}" y="{cy+6}" text-anchor="middle" font-size="20" '
                f'fill="#0F172A">0</text></svg>')
    partes, offset = [], 0.0
    for chave in ORDEM_SEV:
        n = contagem.get(chave, 0)
        if not n:
            continue
        frac = n / total
        dash = circ * frac
        partes.append(
            f'<circle cx="{cx}" cy="{cy}" r="{raio}" fill="none" stroke="{SEV[chave][1]}" '
            f'stroke-width="{espessura}" stroke-dasharray="{dash:.2f} {circ - dash:.2f}" '
            f'stroke-dashoffset="{-offset:.2f}" transform="rotate(-90 {cx} {cy})"/>')
        offset += dash
    return (f'<svg viewBox="0 0 {cx*2} {cy*2}" width="200" height="200">' + "".join(partes) +
            f'<text x="{cx}" y="{cy-2}" text-anchor="middle" font-size="34" font-weight="700" '
            f'fill="#0F172A">{total}</text>'
            f'<text x="{cx}" y="{cy+20}" text-anchor="middle" font-size="12" '
            f'fill="#64748B">achados</text></svg>')


def barras(por_categoria, cats):
    """Barras horizontais por categoria, empilhadas por severidade."""
    if not por_categoria:
        return '<p class="vazio">Sem achados para plotar.</p>'
    largura, alt_barra, gap, pad_esq = 500, 26, 14, 168
    maximo = max(sum(v.values()) for v in por_categoria.values()) or 1
    altura = len(por_categoria) * (alt_barra + gap) + 22
    linhas = []
    for i, (cat, sevs) in enumerate(por_categoria.items()):
        y = i * (alt_barra + gap)
        rotulo = cats.get(cat, cat)
        if len(rotulo) > 27:
            rotulo = rotulo[:26] + "…"
        linhas.append(f'<text x="0" y="{y+18}" font-size="10.5" fill="#334155">{e(rotulo)}</text>')
        x = pad_esq
        for chave in ORDEM_SEV:
            n = sevs.get(chave, 0)
            if not n:
                continue
            w = (largura - pad_esq) * n / maximo
            linhas.append(f'<rect x="{x:.1f}" y="{y}" width="{w:.1f}" height="{alt_barra}" '
                          f'fill="{SEV[chave][1]}" rx="2"/>')
            if w > 16:
                linhas.append(f'<text x="{x+w/2:.1f}" y="{y+17}" text-anchor="middle" '
                              f'font-size="11" fill="#fff" font-weight="600">{n}</text>')
            x += w + 1.5
        total = sum(sevs.values())
        linhas.append(f'<text x="{x+6:.1f}" y="{y+18}" font-size="11" fill="#64748B">{total}</text>')
    return (f'<svg viewBox="0 0 {largura+30} {altura}" width="100%" '
            f'style="max-width:{largura+30}px">' + "".join(linhas) + "</svg>")


def legenda(contagem):
    itens = []
    for chave in ORDEM_SEV:
        n = contagem.get(chave, 0)
        if not n:
            continue
        itens.append(f'<li><span class="ponto" style="background:{SEV[chave][1]}"></span>'
                     f'{SEV[chave][0]} <b>{n}</b></li>')
    return '<ul class="legenda">' + "".join(itens) + "</ul>" if itens else ""


# --------------------------------------------------------------------------- HTML

def chip(sev):
    rotulo, cor = SEV.get(sev, ("?", "#64748B"))
    return f'<span class="chip" style="background:{cor}">{rotulo}</span>'


def chip_evidencia(a):
    nivel = nivel_evidencia(a)
    rotulo, cor = EVIDENCIA[nivel]
    return (f'<span class="chip chip-ev" style="border-color:{cor};color:{cor}">'
            f'{rotulo}</span>')


def selo_status(a):
    st = status_achado(a)
    if st == "aberto":
        return ""
    return f'<span class="selo">{e(STATUS_ROTULO[st])}</span>'


def bloco_veredito(chave, motivo, suprimidos=0):
    rotulo, cor = VEREDITO[chave]
    extra = ""
    if suprimidos:
        plural = "s" if suprimidos > 1 else ""
        extra = (f'<div class="vd-extra">{suprimidos} achado{plural} não acionável'
                 f'{plural} (corrigido, falso positivo ou risco aceito) fora do cálculo.</div>')
    return (f'<div class="veredito" style="border-color:{cor}">'
            f'<div class="vd-sel" style="background:{cor}">{rotulo}</div>'
            f'<div class="vd-txt"><b>Veredito da auditoria</b>'
            f'<div>{e(motivo)}</div>{extra}</div></div>')


def local_html(a):
    """arquivo:linha com o intervalo indivisivel — quebrar "88-96" em duas linhas
    torna a referencia inutil para quem vai abrir o arquivo."""
    arq = e(a.get("arquivo", ""))
    if not a.get("linhas"):
        return arq
    return f'{arq}<span style="white-space:nowrap">:{e(a["linhas"])}</span>'


def bloco_codigo(trecho):
    if not trecho:
        return ""
    return f'<pre class="codigo">{e(trecho)}</pre>'


def bloco_caminho(caminho):
    """Entrada -> propagacao -> sink, cada passo com arquivo:linha.

    Um achado que nao comeca numa entrada de menor confianca e nao termina no
    sink e' um trecho suspeito, nao um caminho explorave -- e e' o caminho que
    quem corrige precisa refazer."""
    itens = []
    for passo in caminho or []:
        tipo = CAMINHO_TIPO.get(str(passo.get("tipo", "")).lower(), passo.get("tipo", "?"))
        local = e(passo.get("arquivo", ""))
        if passo.get("linha"):
            local += f'<span style="white-space:nowrap">:{e(passo["linha"])}</span>'
        itens.append(f'<li><b>{e(tipo)}</b> <code class="arq">{local}</code>'
                     f' — {e(passo.get("descricao", ""))}</li>')
    if not itens:
        return ""
    return '<div class="campo"><b>Caminho:</b><ol class="caminho">' + "".join(itens) + "</ol></div>"


def condicoes_html(cond):
    """Aceita texto livre (formato antigo) ou lista de {tipo, descricao}."""
    if not cond:
        return ""
    if isinstance(cond, str):
        return e(cond)
    partes = []
    for c in cond:
        if isinstance(c, str):
            partes.append(e(c))
            continue
        tipo = CONDICAO_TIPO.get(str(c.get("tipo", "")).lower(), c.get("tipo", ""))
        partes.append((f"<b>{e(tipo)}:</b> " if tipo else "") + e(c.get("descricao", "")))
    return "; ".join(partes)


def etiquetas_html(a):
    """CWE e controles de compliance do achado numa linha so': as duas sao etiqueta
    sobre o achado provado, nao mudam a nota."""
    tags = cwes_do_achado(a) + compliance_do_achado(a)
    if not tags:
        return ""
    return ('<div class="campo arq"><b>Classificação:</b> '
            + " · ".join(f"<code>{e(t)}</code>" for t in tags) + "</div>")


def bloco_juiz(a):
    """O contraditorio que o juiz da Fase 5 registrou: o que pesa contra o achado e o
    que mudaria a nota. Fica perto das condicoes porque responde a mesma pergunta."""
    p = []
    if str(a.get("contraevidencia") or "").strip():
        p.append(f'<div class="campo"><b>Contraevidência:</b> {e(a["contraevidencia"])}</div>')
    muda = [m for m in (a.get("muda_severidade_se") or []) if str(m).strip()]
    if muda:
        p.append('<div class="campo"><b>Muda a severidade se:</b><ul class="caminho">'
                 + "".join(f"<li>{e(m)}</li>" for m in muda) + "</ul></div>")
    return "".join(p)


def bloco_a_validar(a):
    plano = a.get("plano_validacao") or {}
    p = ['<div class="achado">']
    sev = a.get("severidade")
    p.append(f'<div class="cab">{chip(sev) if sev else ""}'
             f'<span class="id">{e(a.get("id", ""))}</span>'
             f'<b>{e(a.get("titulo", ""))}</b><span class="selo">A validar</span></div>')
    if sev:
        p.append('<div class="campo" style="color:#64748B;font-size:9pt">Severidade '
                 'potencial: só vale depois que o bloqueio for resolvido.</div>')
    p.append(f'<div class="campo arq"><b>Local:</b> <code>{local_html(a)}</code></div>')
    p.append(bloco_caminho(a.get("caminho")))
    if a.get("trecho"):
        texto, _ = trecho_redigido(a)
        p.append(bloco_codigo(texto))
    if a.get("por_que"):
        p.append(f'<div class="campo"><b>Hipótese:</b> {e(a["por_que"])}</div>')
    p.append(f'<div class="campo"><b>O que falta saber:</b> {e(a.get("bloqueio", ""))}</div>')
    if plano.get("local"):
        p.append(f'<div class="campo"><b>Como resolver localmente:</b> {e(plano["local"])}</div>')
    if plano.get("dono"):
        p.append(f'<div class="campo"><b>O que o dono do deploy confere:</b> {e(plano["dono"])}</div>')
    p.append("</div>")
    return "".join(p)


def montar_html(d, redacoes=None, anterior=None):
    # lista de um elemento para servir de contador compartilhado com as issues
    redacoes = redacoes if redacoes is not None else [0]
    # Antes da mascara de segredo: invisivel no meio da chave tirava o valor dela.
    d = _sem_invisiveis(d)
    # O par antigo -> novo sai do dado cru: a mascara mexe no titulo, que entra na impressao.
    memoria = (resumo_memoria(d.get("achados", []), d.get("data", ""), _sem_invisiveis(anterior))
               if anterior else None)
    # A issue recebe o dado cru: montar_corpo_issue redige o que imprime e conta la'.
    # Redigir aqui tambem contaria o mesmo segredo duas vezes no mesmo destino.
    achados_crus = d.get("achados", [])
    d = dict(d, achados=[_redigir_campos(a, redacoes) for a in achados_crus],
             **_redigir_livres(d, redacoes))
    projeto = d.get("projeto", "projeto")
    titulo = f"Relatório de Auditoria de Segurança — {projeto}"
    todos = d.get("achados", [])
    indice = {id(a): i for i, a in enumerate(todos)}
    # Lead a validar nao e' achado: sai da rosca, das barras e da tabela, e ganha
    # secao propria. Mistura-lo com os confirmados e' contar hipotese como falha.
    a_validar = [a for a in todos if status_achado(a) == "a_validar"]
    achados = [a for a in todos if status_achado(a) != "a_validar"]
    cats = {c["id"]: c.get("nome", c["id"]) for c in d.get("categorias", [])}

    contagem = {}
    # semeado na ordem declarada das categorias: sem isto a barra sai na ordem em
    # que o primeiro achado de cada categoria aparece, e discorda do resto do PDF.
    por_categoria = {c["id"]: {} for c in d.get("categorias", [])}
    for a in achados:
        s = a.get("severidade", "informativa")
        contagem[s] = contagem.get(s, 0) + 1
        cat = a.get("categoria", "?")
        por_categoria.setdefault(cat, {})
        por_categoria[cat][s] = por_categoria[cat].get(s, 0) + 1

    ordem = {k: i for i, k in enumerate(ORDEM_SEV)}
    achados_ord = sorted(achados, key=lambda a: (ordem.get(a.get("severidade"), 9),
                                                 a.get("categoria", ""), a.get("arquivo", "")))

    gate, motivo_gate = calcular_veredito(todos)
    suprimidos = sum(1 for a in achados if not acionavel(a))
    ferramentas = d.get("ferramentas", [])
    sem_medida = [f for f in ferramentas
                  if str(f.get("estado", "")).strip().lower() in ESTADO_SEM_MEDIDA]

    p = []
    p.append(f"""<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8">
<title>{e(titulo)}</title><style>
@page {{ size: A4; margin: 2cm 1.8cm; }}
* {{ box-sizing: border-box; }}
body {{ font-family: -apple-system, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
       color: #0F172A; font-size: 10.5pt; line-height: 1.5; margin: 0; }}
h1 {{ font-size: 22pt; margin: 0 0 6px; letter-spacing: -.4px; }}
h2 {{ font-size: 15pt; margin: 26px 0 10px; padding-bottom: 6px;
     border-bottom: 2px solid #0F172A; letter-spacing: -.2px; }}
h3 {{ font-size: 11.5pt; margin: 18px 0 6px; color: #1E293B; }}
p, li {{ margin: 6px 0; }}
.quebra {{ page-break-before: always; }}
.evitar-quebra {{ page-break-inside: avoid; }}
.capa {{ page-break-after: always; padding-top: 3.2cm; }}
.capa .faixa {{ height: 8px; background: linear-gradient(90deg,#B91C1C,#EA580C,#D97706,#2563EB);
               margin-bottom: 28px; }}
.capa .sub {{ color: #475569; font-size: 12pt; margin-top: 10px; }}
.meta {{ margin-top: 34px; border-top: 1px solid #CBD5E1; padding-top: 14px; }}
.meta dt {{ font-weight: 700; font-size: 9.5pt; text-transform: uppercase;
           letter-spacing: .5px; color: #64748B; margin-top: 12px; }}
.meta dd {{ margin: 3px 0 0; }}
.painel {{ display: flex; gap: 26px; align-items: center; flex-wrap: wrap; }}
.legenda {{ list-style: none; padding: 0; margin: 0; }}
.legenda li {{ font-size: 10pt; margin: 4px 0; }}
.ponto {{ display: inline-block; width: 10px; height: 10px; border-radius: 50%;
         margin-right: 7px; vertical-align: middle; }}
table {{ width: 100%; border-collapse: collapse; margin: 10px 0 18px; font-size: 9.5pt; }}
th {{ text-align: left; background: #F1F5F9; padding: 7px 8px; border-bottom: 2px solid #CBD5E1;
     font-size: 9pt; text-transform: uppercase; letter-spacing: .4px; color: #475569; }}
td {{ padding: 7px 8px; border-bottom: 1px solid #E2E8F0; vertical-align: top; }}
td.arq {{ font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 8.8pt;
         word-break: normal; overflow-wrap: anywhere; }}
.chip {{ color: #fff; font-size: 8.5pt; font-weight: 700; padding: 2px 8px; border-radius: 10px;
        display: inline-block; white-space: nowrap; }}
.chip-ev {{ background: #fff; border: 1px solid #94A3B8; font-weight: 600; font-size: 8pt; }}
.selo {{ background: #E2E8F0; color: #334155; font-size: 8pt; font-weight: 700; padding: 2px 7px;
        border-radius: 4px; text-transform: uppercase; letter-spacing: .3px; }}
.veredito {{ display: flex; gap: 14px; align-items: center; border: 2px solid #64748B;
            border-radius: 7px; padding: 12px 14px; margin: 12px 0 18px; page-break-inside: avoid; }}
.vd-sel {{ color: #fff; font-weight: 700; font-size: 13pt; letter-spacing: .5px; padding: 8px 16px;
          border-radius: 5px; white-space: nowrap; text-transform: uppercase; }}
.vd-txt {{ font-size: 9.8pt; }}
.vd-txt b {{ font-size: 10.5pt; }}
.vd-extra {{ color: #64748B; font-size: 9pt; margin-top: 3px; }}
.aviso {{ border-left: 4px solid #B91C1C; background: #FEF2F2; padding: 9px 13px; margin: 8px 0;
         border-radius: 0 4px 4px 0; font-size: 9.8pt; }}
.conf {{ font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 9pt; }}
.codigo {{ background: #0F172A; color: #E2E8F0; padding: 9px 11px; border-radius: 5px;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 8.5pt;
          line-height: 1.45; overflow-wrap: break-word; white-space: pre-wrap; margin: 7px 0; }}
.forte {{ border-left: 4px solid {VERDE}; background: #ECFDF5; padding: 9px 13px; margin: 8px 0;
         border-radius: 0 4px 4px 0; }}
.fraco {{ border-left: 4px solid #B91C1C; background: #FEF2F2; padding: 9px 13px; margin: 8px 0;
         border-radius: 0 4px 4px 0; }}
.achado {{ page-break-inside: avoid; border: 1px solid #E2E8F0; border-radius: 6px;
          padding: 12px 14px; margin: 12px 0; }}
.achado .cab {{ display: flex; gap: 10px; align-items: baseline; margin-bottom: 4px; }}
.achado .cab .id {{ font-weight: 700; color: #64748B; font-size: 9pt; }}
.achado .campo {{ margin: 6px 0; font-size: 9.8pt; }}
.achado .campo b {{ color: #475569; }}
.issue {{ background: #F8FAFC; border: 1px dashed #94A3B8; border-radius: 5px; padding: 10px 13px;
         margin: 12px 0; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
         font-size: 8.6pt; white-space: pre-wrap; word-wrap: break-word; page-break-inside: avoid; }}
.vazio {{ color: #64748B; font-style: italic; }}
.nota {{ background: #F8FAFC; border: 1px solid #E2E8F0; padding: 10px 13px; border-radius: 5px;
        font-size: 9.8pt; }}
.prio {{ font-weight: 700; color: #0F172A; }}
.caminho {{ margin: 4px 0 0; padding-left: 18px; font-size: 9.4pt; }}
.caminho li {{ margin: 2px 0; }}
.hard {{ border-left: 4px solid #64748B; background: #F8FAFC; padding: 9px 13px; margin: 8px 0;
        border-radius: 0 4px 4px 0; }}
</style></head><body>""")

    # ---- capa
    p.append('<div class="capa"><div class="faixa"></div>')
    p.append(f"<h1>Relatório de Auditoria de Segurança</h1>")
    p.append(f'<div class="sub">{e(projeto)}</div>')
    p.append('<dl class="meta">')
    p.append(f"<dt>Data</dt><dd>{e(d.get('data',''))}</dd>")
    p.append(f"<dt>Veredito</dt><dd><b style=\"color:{VEREDITO[gate][1]}\">"
             f"{VEREDITO[gate][0]}</b> — {e(motivo_gate)}</dd>")
    escopo = d.get("escopo", [])
    p.append("<dt>Escopo auditado</dt><dd>" +
             (e(", ".join(escopo)) if isinstance(escopo, list) else e(escopo)) + "</dd>")
    stack = d.get("stack", {})
    if stack:
        linhas = "".join(f"<div><b>{e(k)}:</b> {e(v)}</div>" for k, v in stack.items())
        p.append(f"<dt>Stack detectada</dt><dd>{linhas}</dd>")
    if d.get("nota_metodologica"):
        p.append(f"<dt>Nota metodológica</dt><dd>{e(d['nota_metodologica'])}</dd>")
    # Que codigo e que regua: sem os dois, o PDF nao diz a que commit se refere nem se o
    # kit que rodou ja' tinha o check que pegaria a falha seguinte.
    if d.get("commit_auditado"):
        p.append(f"<dt>Commit auditado</dt><dd><code>{e(d['commit_auditado'])}</code></dd>")
    if d.get("versao_kit"):
        p.append(f"<dt>Versão do kit</dt><dd>{e(d['versao_kit'])}</dd>")
    declarada = d.get("auditoria_anterior")
    declarada = declarada if isinstance(declarada, dict) else {}
    # Com --anterior a data e' a do arquivo antigo: a declarada e' texto de quem escreveu o
    # JSON, e a capa nao pode dizer "primeira auditoria" ao lado do quadro do que mudou.
    data_antiga = _data(anterior.get("data")) if anterior else None
    if declarada or anterior:
        partes = [str(x) for x in (_br(data_antiga) if data_antiga else declarada.get("data"),
                                   declarada.get("arquivo"), declarada.get("nota")) if x]
        p.append(f"<dt>Auditoria anterior</dt><dd>{e(' · '.join(partes))}</dd>")
    else:
        p.append("<dt>Auditoria anterior</dt><dd>Nenhuma: esta é a primeira auditoria registrada "
                 "no repositório. Uma rodada não esgota o alvo.</dd>")
    p.append("</dl></div>")

    # ---- resumo executivo
    p.append("<h2>Resumo executivo</h2>")
    p.append(bloco_veredito(gate, motivo_gate, suprimidos))
    if memoria:
        p.append(bloco_memoria(memoria))
    if d.get("resumo"):
        p.append(f"<p>{e(d['resumo'])}</p>")
    p.append('<div class="painel"><div>' + donut(contagem) + "</div><div>" +
             (legenda(contagem) or '<p class="vazio">Nenhum achado registrado.</p>') +
             (f'<p style="color:#64748B;font-size:9.5pt">+ {len(a_validar)} hipótese(s) a validar, '
              f'sem severidade, fora da contagem.</p>' if a_validar else "") +
             "</div></div>")
    p.append("<h3>Achados por categoria</h3>")
    p.append(barras(por_categoria, cats))

    # ---- cobertura
    cobertura = d.get("cobertura", [])
    if cobertura:
        p.append("<h3>Cobertura da auditoria</h3>")
        p.append("<table><tr><th>Categoria</th><th>Estado</th><th>Como foi medido</th></tr>")
        for c in cobertura:
            p.append(f"<tr><td>{e(cats.get(c.get('categoria'), c.get('categoria')))}</td>"
                     f"<td>{e(c.get('estado',''))}</td><td>{e(c.get('medido',''))}</td></tr>")
        p.append("</table>")

    # ---- ferramentas
    if ferramentas:
        p.append("<h3>Ferramentas da auditoria</h3>")
        p.append("<table><tr><th style='width:118px'>Ferramenta</th><th style='width:76px'>Versão</th>"
                 "<th style='width:96px'>Estado</th><th>Escopo / observação</th></tr>")
        for f in ferramentas:
            estado = str(f.get("estado", "")).strip().lower()
            rot, cor = FERRAMENTA_ESTADO.get(estado, (f.get("estado", "?"), "#64748B"))
            detalhe = " · ".join(x for x in (f.get("escopo"), f.get("nota")) if x)
            p.append(f"<tr><td><b>{e(f.get('nome',''))}</b></td>"
                     f"<td class='arq'>{e(f.get('versao','—'))}</td>"
                     f"<td style='color:{cor};font-weight:700'>{e(rot)}</td>"
                     f"<td>{e(detalhe)}</td></tr>")
        p.append("</table>")
        if sem_medida:
            nomes = ", ".join(str(f.get("nome", "?")) for f in sem_medida)
            p.append(f'<div class="aviso"><b>Superfície não medida:</b> {e(nomes)} não '
                     f'chegou a rodar. Ausência de achado nessas superfícies não é '
                     f'evidência de ausência de falha — rode e reavalie antes de tratar '
                     f'este relatório como completo.</div>')

    # ---- fortes e fracos
    p.append('<h2 class="quebra">Pontos fortes</h2>')
    fortes = d.get("pontos_fortes", [])
    if not fortes:
        p.append('<p class="vazio">Nenhum controle verificado como correto foi registrado.</p>')
    for f in fortes:
        p.append(f'<div class="forte evitar-quebra"><b>{e(f.get("titulo") or cats.get(f.get("categoria"), ""))}</b>'
                 f'<div>{e(f.get("descricao",""))}</div>'
                 + (f'<div class="arq" style="color:#475569;font-size:9pt">Evidência: '
                    f'<code>{e(f.get("evidencia"))}</code></div>' if f.get("evidencia") else "")
                 + "</div>")

    p.append("<h2>Pontos fracos</h2>")
    fracos = d.get("pontos_fracos", [])
    if not fracos:
        p.append('<p class="vazio">Nenhum risco central registrado.</p>')
    for f in fracos:
        p.append(f'<div class="fraco evitar-quebra"><b>{e(f.get("titulo",""))}</b>'
                 f'<div>{e(f.get("descricao",""))}</div></div>')

    # ---- hardening: camada B ausente com a camada A funcionando. Nao e' achado,
    # nao pesa no veredito, mas some do relatorio se nao tiver lugar proprio.
    hardening = d.get("hardening", [])
    if hardening:
        p.append("<h2>Notas de hardening</h2>")
        p.append('<div class="nota">Melhorias de defesa em profundidade sem violação de fronteira '
                 'alcançável hoje. Não entram no veredito nem viram issue de segurança.</div>')
        for h in hardening:
            if isinstance(h, str):
                p.append(f'<div class="hard evitar-quebra">{e(h)}</div>')
                continue
            p.append(f'<div class="hard evitar-quebra"><b>{e(h.get("titulo",""))}</b>'
                     f'<div>{e(h.get("descricao",""))}</div>'
                     + (f'<div class="arq" style="color:#475569;font-size:9pt">'
                        f'<code>{e(h.get("arquivo"))}</code></div>' if h.get("arquivo") else "")
                     + "</div>")

    # ---- tabela de achados
    p.append('<h2 class="quebra">Achados</h2>')
    if not achados_ord:
        p.append('<p class="vazio">Nenhum achado.</p>')
    else:
        p.append('<div class="nota">O nível de evidência diz como o achado foi obtido: '
                 '<b>padrão casou</b> é busca automática ainda não confirmada, '
                 '<b>lido</b> é o arquivo aberto e o caminho conferido, e '
                 '<b>corroborado</b> exige uma segunda fonte independente (outra ferramenta '
                 'ou reprodução real). A confiança é limitada pelo nível: um padrão que casou '
                 'não passa de 0,60 por mais convincente que pareça.</div>')
        p.append("<table><tr><th style='width:74px'>Severidade</th>"
                 "<th style='width:88px'>Evidência</th><th style='width:52px'>Conf.</th>"
                 "<th style='width:168px'>Arquivo:linha</th><th>Descrição</th></tr>")
        for a in achados_ord:
            p.append(f"<tr><td>{chip(a.get('severidade'))}</td>"
                     f"<td>{chip_evidencia(a)}</td>"
                     f"<td class='conf'>{num(confianca(a))}</td>"
                     f"<td class='arq'>{local_html(a)}</td>"
                     f"<td><b>{e(a.get('id',''))}</b> — {e(a.get('titulo',''))} "
                     f"{selo_status(a)}</td></tr>")
        p.append("</table>")

        # ---- detalhe por categoria
        for c in d.get("categorias", []):
            do_cat = [a for a in achados_ord if a.get("categoria") == c["id"]]
            p.append(f'<h3>{e(c["id"])} · {e(c.get("nome",""))}</h3>')
            if c.get("aplicavel") is False:
                p.append(f'<div class="nota">Categoria não aplicável a esta stack. '
                         f'{e(c.get("nota",""))}</div>')
                continue
            if c.get("nota"):
                p.append(f'<div class="nota">{e(c["nota"])}</div>')
            if not do_cat:
                p.append('<p class="vazio">Nenhum achado nesta categoria.</p>')
            for a in do_cat:
                p.append('<div class="achado">')
                desde = (f'<span class="id">desde {e(a["desde"])}</span>'
                         if a.get("desde") else "")
                persiste = memoria["persistem"].get(indice[id(a)]) if memoria else None
                if persiste and persiste[0]:
                    desde = (f'<span class="id">desde {_br(persiste[0])}'
                             f'{_idade(persiste[1])}</span>')
                p.append(f'<div class="cab">{chip(a.get("severidade"))}'
                         f'{chip_evidencia(a)}'
                         f'<span class="id">{e(a.get("id",""))}</span>'
                         f'<b>{e(a.get("titulo",""))}</b>{selo_status(a)}{desde}</div>')
                if status_achado(a) != "aberto" and a.get("motivo"):
                    p.append(f'<div class="campo"><b>Motivo do status:</b> {e(a["motivo"])}</div>')
                fonte = a.get("fonte")
                p.append(f'<div class="campo"><b>Evidência:</b> '
                         f'{e(EVIDENCIA[nivel_evidencia(a)][0].lower())} · confiança '
                         f'<span class="conf">{num(confianca(a))}</span>'
                         + (f' · {e(fonte)}' if fonte else "") + '</div>')
                p.append(etiquetas_html(a))
                p.append(f'<div class="campo arq"><b>Local:</b> <code>{local_html(a)}</code></div>')
                p.append(bloco_caminho(a.get("caminho")))
                texto, n_red = trecho_redigido(a)
                redacoes[0] += n_red
                p.append(bloco_codigo(texto))
                if n_red:
                    p.append('<div class="campo" style="color:#64748B;font-size:9pt">'
                             'Segredo mascarado no trecho acima.</div>')
                if a.get("por_que"):
                    p.append(f'<div class="campo"><b>Por que é explorável:</b> {e(a["por_que"])}</div>')
                if a.get("impacto"):
                    p.append(f'<div class="campo"><b>Impacto:</b> {e(a["impacto"])}</div>')
                if a.get("condicoes"):
                    p.append(f'<div class="campo"><b>Condições de explorabilidade:</b> '
                             f'{condicoes_html(a["condicoes"])}</div>')
                p.append(bloco_juiz(a))
                if a.get("correcao"):
                    p.append(f'<div class="campo"><b>Correção sugerida:</b> {e(a["correcao"])}</div>')
                p.append("</div>")

    # ---- a validar
    p.append('<h2 class="quebra">A validar</h2>')
    if not a_validar:
        p.append('<p class="vazio">Nenhuma hipótese ficou bloqueada por fato fora do código.</p>')
    else:
        p.append('<div class="nota">Hipóteses com caminho real no código cuja confirmação depende '
                 'de um fato que o repositório não mostra (configuração do provedor, header do '
                 'proxy, policy do deploy). Não têm severidade e não são falhas confirmadas: '
                 'cada uma diz exatamente o que falta saber e como resolver. Nenhuma é '
                 'instrução para testar contra produção.</div>')
        for a in a_validar:
            p.append(bloco_a_validar(a))

    # ---- rastreabilidade de compliance: etiqueta os achados provados nos
    # controles de framework. Nao muda severidade nem veredito; so responde
    # "qual controle isto viola". Achado a_validar/nao acionavel nao entra.
    cobertura = cobertura_compliance(achados)
    p.append('<h2 class="quebra">Rastreabilidade de compliance</h2>')
    if not cobertura:
        p.append('<p class="vazio">Nenhum achado acionável para mapear a controles '
                 'de framework.</p>')
    else:
        p.append('<div class="nota">Cada achado confirmado é etiquetado nos controles '
                 'que ele viola. Isto é rastreabilidade técnica sobre achados já provados '
                 '— não sobe nem desce a severidade, e não substitui auditoria de '
                 'certificação (ISO/SOC 2 exigem evidência de processo que esta análise '
                 'estática não mede). Controle sem achado nesta lista não significa '
                 'conformidade: significa que esta auditoria não encontrou violação ali.</div>')
        p.append("<table><tr><th style='width:34%'>Framework</th><th>Controle</th>"
                 "<th style='width:130px'>Achados</th></tr>")
        for fw, controles in cobertura.items():
            linhas_fw = list(controles.items())
            for j, (ctrl, ids) in enumerate(linhas_fw):
                nome_fw = (f"{e(COMPLIANCE_FRAMEWORKS[fw])}" if j == 0 else "")
                ctrl_txt = ctrl.split(":", 1)[1] if ":" in ctrl else ctrl
                p.append(f"<tr><td>{nome_fw}</td>"
                         f"<td class='arq'>{e(ctrl_txt)}</td>"
                         f"<td class='arq'>{e(', '.join(ids))}</td></tr>")
        p.append("</table>")

    # ---- recomendacoes
    p.append('<h2 class="quebra">Recomendações priorizadas</h2>')
    recs = d.get("recomendacoes", [])
    if not recs:
        p.append('<p class="vazio">Nenhuma recomendação registrada.</p>')
    else:
        p.append("<table><tr><th style='width:52px'>Prio</th><th>Ação</th>"
                 "<th style='width:120px'>Achados</th></tr>")
        for r in recs:
            p.append(f"<tr><td class='prio'>{e(r.get('prioridade',''))}</td>"
                     f"<td>{e(r.get('texto',''))}</td>"
                     f"<td class='arq'>{e(', '.join(r.get('achados', [])))}</td></tr>")
        p.append("</table>")

    # ---- issues
    p.append('<h2 class="quebra">Issues para o GitHub</h2>')
    issues = d.get("issues", [])
    if not issues:
        p.append('<p class="vazio">Nenhuma issue gerada.</p>')
    for i, iss in enumerate(issues, 1):
        corpo = montar_corpo_issue(iss, achados_crus, redacoes)
        p.append(f'<div class="issue">--- ISSUE {i} ---\n{e(corpo)}\n--- FIM ISSUE {i} ---</div>')

    p.append("</body></html>")
    return "\n".join(p)


# Marcador de bloco do markdown no comeco de um paragrafo: heading, citacao, item de lista,
# bloco HTML ("<!--", "<details>") e cerca de codigo. O campo achatado sai na coluna zero, e
# uma abertura dessas engolia o resto do corpo (a correcao escrita com "~~~ts" pelo modelo,
# achatada, abre a cerca e nao fecha).
_BLOCO_MD = re.compile(r"^(#{1,6}|>|<|~~~|```|[-*+](?=\s)|[0-9]+[.)](?=\s))")


def _achatar(txt):
    return re.sub(r"\s*[\r\n\u2028\u2029]+\s*", " ", str(txt if txt is not None else "")).strip()


def _uma_linha(txt):
    """Texto livre achatado numa linha so', para nao virar markdown na issue.

    Uma quebra no meio da contraevidencia (ou do problema, do criterio) abria um
    '## Criterios de aceite' falso ou um '- [x]' marcado que o GitHub mostra como parte
    do corpo. Achatada, a quebra vira espaco; e o comeco do paragrafo leva escape quando
    seria marcador de bloco ("## x", "- x", "1. x"). Entidade numerica ("&#x202E;") o
    GitHub decodifica fora de bloco de codigo: o "&" dela sai escapado."""
    return _BLOCO_MD.sub(r"\\\1", _achatar(txt).replace("&#", "&amp;#"))


def _span(txt):
    """Codigo inline com uma crase a mais que a maior sequencia do valor, como o _cercar.

    Com a crase fixa, uma crase no 'arquivo' ou na severidade fechava o span e o resto do
    valor virava markdown vivo (imagem, link)."""
    t = _achatar(txt)
    maior = max((len(s) for s in re.findall(r"`+", t)), default=0)
    if not maior:
        return f"`{t}`"
    cerca = "`" * (maior + 1)
    return f"{cerca} {t} {cerca}"


def _cercar(codigo):
    """Bloco de codigo cuja cerca tem uma crase a mais que a maior sequencia do conteudo.

    O trecho vem do codigo auditado. Com a cerca fixa de tres crases, uma linha de tres
    crases dentro dele fechava o bloco e o resto virava markdown vivo na issue."""
    maior = max((len(s) for s in re.findall(r"`+", codigo)), default=0)
    cerca = "`" * max(3, maior + 1)
    return [cerca, codigo, cerca]


def montar_corpo_issue(iss, achados, redacoes=None):
    """Monta o markdown da issue. Aceita corpo pronto ou monta dos achados citados.

    A issue vai para o GitHub, que e' mais publico que o PDF. Esta funcao redige sozinha
    tudo o que imprime -- campos da issue, titulo, contraevidencia e muda_severidade_se
    do achado, o trecho e o markdown -- e nao confia em quem chama: um caller novo que
    passe o achado cru nao vaza nada. Cada segredo conta aqui, como o trecho ja' contava
    (o mesmo valor no bloco do achado conta de novo la').
    """
    redacoes = redacoes if redacoes is not None else [0]

    def red(txt):
        texto, n = redigir_segredos(str(txt if txt is not None else ""))
        redacoes[0] += n
        return texto

    def linha(txt):
        return _uma_linha(red(txt))

    if iss.get("markdown"):
        # Corpo escrito a mao tambem passa pela mascara: e' o mesmo GitHub, e quem
        # escreve markdown custom e' justamente quem colou o trecho na unha. Aqui o
        # markdown e' a intencao, entao as quebras ficam.
        return red(iss["markdown"].strip())
    idx = {a.get("id"): a for a in achados}
    refs = [idx[i] for i in iss.get("achados", []) if i in idx]
    sev = iss.get("severidade") or (refs[0].get("severidade") if refs else "media")
    ctrls = []
    for a in refs:
        for c in compliance_do_achado(a):
            if c not in ctrls:
                ctrls.append(c)
    linhas = [f"**Título:** [Segurança] {linha(iss.get('titulo', ''))}",
              f"**Labels:** `security`, {_span(sev)}"]
    if ctrls:
        linhas.append(f"**Compliance:** {', '.join('`' + c + '`' for c in ctrls)}")
    cwes = []
    for a in refs:
        cwes += [c for c in cwes_do_achado(a) if c not in cwes]
    if cwes:
        linhas.append(f"**CWE:** {', '.join('`' + c + '`' for c in cwes)}")
    linhas += ["", "## Problema", "", linha(iss.get("problema", "")), "", "## Evidência", ""]
    for a in refs:
        local = str(a.get("arquivo", ""))
        if a.get("linhas"):
            local += f":{a['linhas']}"
        nivel = EVIDENCIA[nivel_evidencia(a)][0].lower()
        linhas.append(f"- {_span(local)} — {linha(a.get('titulo', ''))} "
                      f"({nivel}, confiança {num(confianca(a))})")
        # sem escotilha: o "redacao": false vale para o trecho do PDF, nao para o GitHub.
        # O trecho fica com as quebras: dentro da cerca de codigo elas nao viram markdown.
        if a.get("trecho"):
            linhas += [""] + _cercar(red(a["trecho"]).strip()) + [""]
    contra = [(a.get("id", "?"), a["contraevidencia"]) for a in refs
              if isinstance(a.get("contraevidencia"), str) and a["contraevidencia"].strip()]
    if contra:
        linhas += ["", "## Contraevidência", ""] + [f"- {i}: {linha(t)}" for i, t in contra]
    muda = [(a.get("id", "?"), m) for a in refs
            for m in (a.get("muda_severidade_se") or []) if str(m).strip()]
    if muda:
        linhas += ["", "## O que muda a severidade", ""] + [f"- {i}: {linha(t)}" for i, t in muda]
    linhas += ["", "## Impacto", "", linha(iss.get("impacto", "")), "",
               "## Correção sugerida", "", linha(iss.get("correcao", "")), "",
               "## Critérios de aceite", ""]
    for c in iss.get("criterios_aceite", []):
        linhas.append(f"- [ ] {linha(c)}")
    return "\n".join(linhas)


# --------------------------------------------------------------------------- verificacao

def _normalizar(s):
    # Sem os invisiveis dos dois lados: a copia fiel de um arquivo que os tem e a copia
    # que o editor do auditor limpou batem as duas.
    return re.sub(r"\s+", " ", _INVISIVEL.sub("", s)).strip()


_ANOTACAO = re.compile(r"\s+(//|#)[^\"']*$")   # anotacao do auditor no fim da linha


def _intervalo(linhas):
    m = re.fullmatch(r"\s*(\d+)\s*(?:-\s*(\d+))?\s*", str(linhas))
    if not m:
        return None
    return int(m.group(1)), int(m.group(2) or m.group(1))


def _dentro_da_raiz(raiz, arquivo):
    """Caminho resolvido de 'arquivo' sob a raiz, ou None quando ele sai dela.

    Absoluto ("/etc/hosts"), com ".." ou por symlink: Path(raiz, arquivo) aceitava os
    tres, e o --verificar dava por conferido um arquivo que nao e' do repositorio."""
    if os.path.isabs(str(arquivo)):
        return None
    # No Python 3.9 o resolve() levanta RuntimeError em laco de symlink e ValueError em byte
    # nulo, e o laco e' plantavel no repositorio auditado: vira recusa, nao traceback.
    try:
        base = Path(raiz).resolve()
        alvo = (base / str(arquivo)).resolve()
        alvo.relative_to(base)
    except (OSError, RuntimeError, ValueError):
        return None
    return alvo


def _e_arquivo(caminho):
    try:
        return caminho.is_file()
    except (OSError, ValueError):
        return False


def verificar_local(raiz, rotulo, arquivo, linhas, trecho, avisos=None, so_raiz=False):
    """Arquivo existe dentro da raiz, linhas cabem nele e cada linha do trecho esta' la'.

    A comparacao ignora espacos e aceita anotacao do auditor no fim da linha
    ("// sem organizationId"); o que ela nao aceita e' codigo reescrito de
    memoria, que e' o que a issue devolvida como "nao reproduz" costuma ter.

    so_raiz: so' a recusa de caminho fora da raiz. E' o caso do 'corrigido', que carrega
    arquivo, linhas e trecho de quando foi achado -- o fix mudou ou apagou aquilo.
    """
    if not arquivo:
        return [] if so_raiz else [f"{rotulo}: sem 'arquivo'"]
    if os.path.isabs(str(arquivo)):
        return [f"{rotulo}: 'arquivo' é caminho absoluto — use o caminho relativo à raiz "
                f"auditada ({raiz}): {arquivo}"]
    caminho = _dentro_da_raiz(raiz, arquivo)
    if caminho is None:
        return [f"{rotulo}: arquivo fora da raiz auditada ({raiz}): {arquivo}"]
    if so_raiz:
        return []
    if not _e_arquivo(caminho):
        return [f"{rotulo}: arquivo não existe em {raiz}: {arquivo}"]
    # utf-8-sig: o BOM no comeco do arquivo e' do editor, nao e' invisivel plantado.
    conteudo = caminho.read_text(encoding="utf-8-sig", errors="replace").splitlines()
    ini = fim = None
    if linhas is not None and str(linhas).strip():
        faixa = _intervalo(linhas)
        if not faixa:
            return [f"{rotulo}: 'linhas' {linhas!r} não é N nem N-M"]
        ini, fim = faixa
        if ini < 1 or ini > fim or fim > len(conteudo):
            return [f"{rotulo}: linhas {linhas} fora de {arquivo} ({len(conteudo)} linhas)"]
        citado = "\n".join(conteudo[ini - 1:fim])
        if avisos is not None and _INVISIVEL.search(citado):
            avisos.append(f"{rotulo}: {arquivo}:{linhas} tem caractere invisível "
                          f"({_codigos_invisiveis(citado)}) no código auditado — candidato a "
                          f"achado (Trojan Source), não ruído")
    if not trecho:
        return []
    # Sem 'linhas' o trecho e' comparado com o arquivo inteiro, e os invisiveis saem dos
    # dois lados na comparacao: sem este aviso o do arquivo passava calado.
    inteiro = "\n".join(conteudo)
    if ini is None and avisos is not None and _INVISIVEL.search(inteiro):
        avisos.append(f"{rotulo}: {arquivo} tem caractere invisível "
                      f"({_codigos_invisiveis(inteiro)}) no código auditado — "
                      f"candidato a achado (Trojan Source), não ruído")
    alvo = " ".join(_normalizar(l) for l in (conteudo[ini - 1:fim] if ini else conteudo))
    for linha in str(trecho).splitlines():
        candidatos = {_normalizar(linha), _normalizar(_ANOTACAO.sub("", linha))}
        candidatos.discard("")
        if candidatos and not any(c in alvo for c in candidatos):
            return [f"{rotulo}: linha do trecho não está em {arquivo}"
                    f"{':' + str(linhas) if linhas else ''}: {linha.strip()[:70]!r}"]
    return []


def _sem_acento(s):
    return "".join(c for c in unicodedata.normalize("NFKD", str(s)) if not unicodedata.combining(c))


def erros_fonte(a, executadas, avisos):
    """'corroborado' nomeia a segunda fonte e diz de que tipo ela e'."""
    ident = a.get("id", "?")
    fonte = str(a.get("fonte", "")).strip()
    if not fonte:
        return [f"achado {ident}: corroborado sem 'fonte' nomeada — segunda fonte que "
                f"não se nomeia é autodeclaração"]
    tipo = a.get("fonte_tipo")
    if tipo is None:
        return [f"achado {ident}: corroborado sem 'fonte_tipo' (use: {', '.join(FONTE_TIPO)})"]
    if tipo not in FONTE_TIPO:
        return [f"achado {ident}: 'fonte_tipo' inválido {tipo!r} (use: {', '.join(FONTE_TIPO)})"]
    # Vale para qualquer tipo: a mesma frase com fonte_tipo 'log' ficava sem aviso.
    escrita = _REQ_ESCRITA.search(fonte)
    em_producao = _PRODUCAO.search(fonte)
    if escrita and (em_producao or not _HOST_LOCAL.search(fonte)):
        verbo = next(g for g in escrita.groups() if g).upper()
        onde = "e produção" if em_producao else "sem dizer que o host é local"
        avisos.append(f"achado {ident}: 'fonte' cita {verbo} {onde} — ler pode, escrever nunca "
                      f"em produção")
    if tipo == "requisicao":
        if not _REQ_HTTP.search(fonte):
            return [f"achado {ident}: fonte_tipo requisicao, mas 'fonte' não nomeia verbo HTTP "
                    f"seguido de rota (ex.: \"GET /api/pedidos/{{id}} como usuário A: ...\")"]
        if not _REQ_RESULTADO.search(fonte):
            return [f"achado {ident}: fonte_tipo requisicao, mas 'fonte' não traz o resultado da "
                    f"requisição (o status HTTP, ou a contagem em linhas ou bytes)"]
    if tipo in _FONTE_MINIMO and not _FONTE_MINIMO[tipo][0].search(fonte):
        return [f"achado {ident}: fonte_tipo {tipo}, mas 'fonte' {_FONTE_MINIMO[tipo][1]}"]
    if tipo == "ferramenta" and not any(
            re.search(r"(?<!\w)" + re.escape(n) + r"(?!\w)", fonte.lower()) for n in executadas):
        return [f"achado {ident}: fonte_tipo ferramenta, mas 'fonte' não nomeia ferramenta de "
                f"ferramentas[] com estado executado (a leitura do próprio auditor não conta)"]
    return []


def _git(raiz, *args):
    """Saida do git na raiz, ou None quando ele falha ou nao esta' instalado. Lista de argv,
    sem shell: o que entra aqui vem do findings.json."""
    try:
        r = subprocess.run(["git", "-C", str(raiz), *args], capture_output=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    return r.stdout.decode("utf-8", errors="replace") if r.returncode == 0 else None


def _sem_borda(arq):
    """Tira da borda o colchete, o asterisco e o parentese de quem citou o caminho em prosa
    ("[api/a.ts:1]", "**api/a.ts:1**"), sem mexer em rota que fecha o que abre
    ("[id]/page.tsx", "(auth)/page.tsx")."""
    while arq and (arq[0] == "*" or (arq[0] == "(" and arq.count("(") > arq.count(")"))
                   or (arq[0] == "[" and arq.count("[") > arq.count("]"))):
        arq = arq[1:]
    return arq


def erros_corrigido(a, raiz, avisos):
    """O 'motivo' de um corrigido cita onde esta' o fix: arquivo:linha, commit ou PR."""
    ident = a.get("id", "?")
    motivo = str(a.get("motivo", ""))
    # PR e sha saem do motivo inteiro: a URL do PR ou do commit e' a forma mais comum de
    # citar o fix. So' o arquivo:linha sai do texto sem URL, que "host:porta" confundiria.
    refs = []
    for arq, linha in _REF_LINHA.findall(_URL.sub(" ", motivo)):
        arq = _sem_borda(arq)
        na_raiz = raiz and _dentro_da_raiz(raiz, arq)
        if ("/" in arq or re.search(r"\.[A-Za-z]\w*$", arq) or arq in _SEM_EXTENSAO
                or (na_raiz and _e_arquivo(na_raiz))):
            refs.append((arq, int(linha)))
    shas = [re.search(r"[0-9a-fA-F]{7,40}$", s).group(0) for s in _REF_SHA.findall(motivo)]
    validos = 1 if _REF_PR.search(motivo) else 0
    if not (refs or shas or validos):
        return [f"achado {ident}: corrigido sem dizer onde está o fix — cite no 'motivo' o "
                f"arquivo:linha, o commit (sha de 7+ hex) ou o PR (#123)"]
    if not raiz:
        return []
    cita = f"achado {ident}: 'motivo' de corrigido cita "
    erros, nao_confere = [], []
    for arq, linha in refs:
        caminho = _dentro_da_raiz(raiz, arq)
        if caminho is None:
            erros.append(f"{cita}arquivo fora da raiz auditada: {arq}")
        elif not _e_arquivo(caminho):
            nao_confere.append(f"{cita}arquivo que não existe em {raiz}: {arq}")
        else:
            total = len(caminho.read_text(encoding="utf-8", errors="replace").splitlines())
            if not 1 <= linha <= total:
                erros.append(f"{cita}{arq}:{linha}, e o arquivo tem {total} linhas")
            else:
                validos += 1
    if shas and (_git(raiz, "rev-parse", "--is-inside-work-tree") or "").strip() != "true":
        avisos.append(f"{cita}commit que não foi conferido: {raiz} não é repositório git, ou o "
                      f"git não rodou")
        validos += 1
    elif shas:
        for sha in shas:
            if _git(raiz, "cat-file", "-e", sha + "^{commit}") is None:
                nao_confere.append(f"{cita}commit {sha}, que não existe no repositório em {raiz}")
            else:
                validos += 1
    # A regex do lastro e' frouxa de proposito ("db.host.com:5432" parece arquivo, 8 hex de um
    # uuid parecem sha): citacao que nao confere so' reprova quando e' o unico lastro. Ao lado
    # de um que confere, vira aviso.
    (avisos if validos else erros).extend(nao_confere)
    return erros


def _findings_no_commit(raiz, caminho):
    """Como o git chama o findings.json: o caminho dele a partir do topo do repositorio,
    quando o arquivo esta' la' dentro; senao, o lugar padrao a partir da raiz ("./")."""
    topo = (_git(raiz, "rev-parse", "--show-toplevel") or "").strip()
    if topo and caminho:
        try:
            return Path(caminho).resolve().relative_to(Path(topo).resolve()).as_posix()
        except (ValueError, OSError, RuntimeError):
            pass
    return "./" + PASTA_AUDITORIA + "findings.json"


def conferir_commit(dados, raiz, avisos, caminho=None, tem_anterior=False):
    """commit_auditado e versao_kit preenchidos e, com raiz num repositorio git, o commit
    existe, o codigo nao mudou depois dele e ele nao trazia um findings.json que esta rodada
    ignorou. Um relatorio de 2026 citou codigo de um clone desatualizado, e outro rodou com
    kit anterior ao check que pegaria a falha.

    O gerador e' copiado para o repo do cliente: sem git, fora de repositorio ou com o git
    falhando, vira aviso, nunca crash."""
    erros = []
    bruto = dados.get("commit_auditado")
    commit = bruto.strip() if isinstance(bruto, str) else ""
    if not bruto or (isinstance(bruto, str) and not commit):
        erros.append("findings.json sem 'commit_auditado' — o sha do HEAD do repositório "
                     "auditado no momento da leitura (git rev-parse HEAD)")
    elif not _SHA.fullmatch(commit):
        erros.append(f"'commit_auditado' {bruto!r} não é sha de commit (texto de 7 a 40 hex)")
        commit = ""
    if not str(dados.get("versao_kit") or "").strip():
        erros.append("findings.json sem 'versao_kit' — a versão do plugin que rodou a auditoria "
                     "(campo version de .claude-plugin/plugin.json)")
    if not (raiz and commit):
        return erros

    if (_git(raiz, "rev-parse", "--is-inside-work-tree") or "").strip() != "true":
        avisos.append(f"commit não conferido: {raiz} não é repositório git, ou o git não rodou "
                      f"— o commit_auditado {commit[:12]} ficou sem conferência")
        return erros
    sha = (_git(raiz, "rev-parse", "--verify", "--quiet", commit + "^{commit}") or "").strip()
    if not sha:
        # Em clone raso o commit pode existir no remoto e so' nao ter vindo: afirmar "outro
        # clone" seria falso.
        if (_git(raiz, "rev-parse", "--is-shallow-repository") or "").strip() == "true":
            avisos.append(f"clone raso: o commit_auditado {commit[:12]} não foi conferido — o "
                          f"histórico deste clone não chega nele (git fetch --unshallow e rode "
                          f"de novo)")
        else:
            erros.append(f"commit_auditado {commit[:12]} não existe no repositório em {raiz} — a "
                         f"auditoria leu outro clone, ou o sha foi digitado")
        return erros
    # O git resolve nome de ref antes de sha abreviado: branch ou tag chamada "deadbeef"
    # passaria por commit e apontaria para um alvo que anda.
    if not sha.startswith(commit.lower()):
        erros.append(f"commit_auditado {commit} é nome de branch ou tag neste repositório, não "
                     f"sha — grave a saída de git rev-parse HEAD")
        return erros
    # A memoria nao pode depender de o JSON declarar a auditoria anterior: findings.json que
    # ja' estava no commit auditado e' ela, e sem --anterior ninguem conferiu o destino.
    if not tem_anterior:
        rel = _findings_no_commit(raiz, caminho)
        if _git(raiz, "cat-file", "-e", f"{sha}:{rel}") is not None:
            nome = rel[2:] if rel.startswith("./") else rel
            erros.append(f"já existe auditoria no commit auditado ({nome} em {sha[:12]}): "
                         f"passe --anterior com esse arquivo extraído (Fase 0), "
                         f"senão o destino dos achados antigos não foi conferido")
    # A auditoria e' commitada no proprio repo: HEAD diferente sozinho e' normal. O que
    # importa e' codigo alterado fora da pasta dela depois da leitura. Contra a arvore de
    # trabalho, nao contra o HEAD: o verificar_local le o arquivo do disco, entao alteracao
    # sem commit e arquivo nao rastreado tambem sao "nao e' o que a auditoria leu".
    mudou = _git(raiz, "diff", "--name-only", "-z", "--relative", sha)
    novos = _git(raiz, "ls-files", "--others", "--exclude-standard", "-z")
    if mudou is None or novos is None:
        avisos.append(f"commit não conferido: o git não listou o que mudou desde {commit[:12]}")
        return erros
    fora = {n for n in (mudou + "\0" + novos).split("\0")
            if n and not n.startswith(PASTA_AUDITORIA)}
    if fora:
        avisos.append(f"{len(fora)} arquivo(s) fora de {PASTA_AUDITORIA} mudaram entre o commit "
                      f"auditado ({commit[:12]}) e a árvore de trabalho (commit posterior, "
                      f"alteração sem commit ou arquivo novo) — o código conferido agora não é "
                      f"o que a auditoria leu; releia o que mudou")
    return erros


def verificar(dados, raiz=None, avisos=None, anterior=None, caminho=None):
    """Confere o que o schema promete em prosa. Devolve a lista de problemas.

    Com raiz, confere tambem arquivo/linhas/trecho contra o codigo. Com anterior (o
    findings.json da rodada passada), confere o destino de cada achado antigo. 'caminho' e' o
    do findings.json atual: com raiz, serve para ver se ele ja' existia no commit auditado.
    O que merece olho sem reprovar (caractere invisivel, requisicao de escrita sem host
    local, codigo alterado depois do commit auditado) entra em 'avisos', quando quem chama
    passa a lista.
    """
    avisos = avisos if avisos is not None else []
    erros, ids = conferir_commit(dados, raiz, avisos, caminho, anterior is not None), {}
    # A 'data' do topo vira historico no commit: fora do formato, trava a auditoria seguinte.
    if _data(dados.get("data")) is None:
        erros.append(f"'data' {str(dados.get('data', '')).strip()!r} não é dd/mm/aaaa "
                     f"(ex.: 01/09/2026)")
    # Lastro de fonte_tipo 'ferramenta': o primeiro token do nome ("gitleaks 8.18.4" casa a
    # fonte "gitleaks apontou..."), fora a leitura do proprio auditor, que nao e' segunda fonte.
    executadas = []
    for f in dados.get("ferramentas") or []:
        nome = str(f.get("nome", "")).strip().lower() if isinstance(f, dict) else ""
        if (nome and str(f.get("estado", "")).strip().lower() == "executado"
                and not _LEITURA_PROPRIA.search(_sem_acento(nome))):
            executadas.append(nome.split()[0])
    invisivel = "tem caractere invisível ({}) — no código auditado é candidato a achado " \
                "(Trojan Source), não ruído"
    for secao, valor in dados.items():
        if secao != "achados":
            avisos += [f"{campo}: {invisivel.format(cods)}"
                       for campo, cods in _invisiveis_em(valor, str(secao))]
    for a in dados.get("achados", []):
        ident = a.get("id", "?")
        if ident in ids:
            erros.append(f"achado {ident}: id repetido")
        ids[ident] = a
        st = status_achado(a)
        avisos += [f"achado {ident}: '{campo}' {invisivel.format(cods)}"
                   for campo, cods in _invisiveis_em(a)]
        if nivel_evidencia(a) == "corroborado":
            erros.extend(erros_fonte(a, executadas, avisos))
        # Data fora do formato caia na comparacao de texto ou passava sem ninguem ler.
        for campo in ("desde", "revisto_em"):
            valor = a.get(campo)
            if valor not in (None, "") and _data(valor) is None:
                erros.append(f"achado {ident}: '{campo}' {str(valor)!r} não é dd/mm/aaaa")
        if st in STATUS_COM_MOTIVO and not str(a.get("motivo", "")).strip():
            erros.append(f"achado {ident}: status {st} sem 'motivo'")
        elif st == "corrigido":
            erros.extend(erros_corrigido(a, raiz, avisos))
        if st == "a_validar":
            plano = a.get("plano_validacao") or {}
            if not str(a.get("bloqueio", "")).strip():
                erros.append(f"achado {ident}: a_validar sem 'bloqueio' (o fato exato que falta)")
            if not (isinstance(plano, dict) and (plano.get("local") or plano.get("dono"))):
                erros.append(f"achado {ident}: a_validar sem plano_validacao.local nem .dono")
        erros.extend(erros_compliance(a))
        erros.extend(erros_campos_juiz(a))
        erros.extend(erros_contraevidencia(a))
        caminho = a.get("caminho") or []
        if caminho:
            tipos = [str(x.get("tipo", "")).lower() for x in caminho]
            if tipos[0] != "entrada":
                erros.append(f"achado {ident}: caminho não começa em 'entrada'")
            if tipos[-1] != "sink":
                erros.append(f"achado {ident}: caminho não termina em 'sink'")
            if any(t != "propagacao" for t in tipos[1:-1]):
                erros.append(f"achado {ident}: passo intermediário do caminho não é 'propagacao'")
        if raiz:
            # O corrigido descreve o codigo de antes do fix: o lastro dele e' o motivo.
            antigo = st == "corrigido"
            erros += verificar_local(raiz, f"achado {ident}", a.get("arquivo"), a.get("linhas"),
                                     a.get("trecho"), avisos, antigo)
            for i, passo in enumerate(caminho):
                erros += verificar_local(raiz, f"achado {ident} caminho[{i}]",
                                         passo.get("arquivo"), passo.get("linha"), None, avisos,
                                         antigo)
    for iss in dados.get("issues", []):
        for ref in iss.get("achados", []):
            if ref not in ids:
                erros.append(f"issue {iss.get('titulo', '?')!r}: cita achado inexistente {ref}")
    for r in dados.get("recomendacoes", []):
        for ref in r.get("achados", []):
            if ref not in ids:
                erros.append(f"recomendação {r.get('prioridade', '?')}: cita achado inexistente {ref}")
    if anterior is not None:
        erros.extend(erros_anterior(dados, anterior))
    elif dados.get("auditoria_anterior"):
        erros.append("auditoria_anterior declarada: passe --anterior com o findings.json antigo, "
                     "senão o destino dos achados antigos não foi conferido")
    return erros


# --------------------------------------------------------------------------- PDF

def servir_e_imprimir(html_txt, saida_pdf, chrome):
    """Serve o HTML por HTTP efemero e imprime. O nome do arquivo servido vira o
    rodape do PDF (o Chrome imprime a URL), por isso ele e' legivel, nao um hash."""
    tmp = tempfile.mkdtemp(prefix="auditoria-")
    nome = "Relatorio-de-Auditoria-de-Seguranca.html"
    Path(tmp, nome).write_text(html_txt, encoding="utf-8")

    class Silencioso(SimpleHTTPRequestHandler):
        def log_message(self, *a, **k):
            pass

    handler = functools.partial(Silencioso, directory=tmp)
    srv = HTTPServer(("127.0.0.1", 0), handler)
    porta = srv.server_address[1]
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    try:
        cmd = [chrome, "--headless", "--disable-gpu", "--no-sandbox",
               "--virtual-time-budget=6000",
               f"--print-to-pdf={saida_pdf}", f"http://localhost:{porta}/{nome}"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
        if not os.path.exists(saida_pdf):
            print(r.stderr[-2000:], file=sys.stderr)
            raise SystemExit("Chrome nao gerou o PDF (saida acima).")
    finally:
        srv.shutdown()
        shutil.rmtree(tmp, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description="Gera o PDF da auditoria de seguranca.")
    ap.add_argument("findings", help="caminho do findings.json")
    ap.add_argument("--out", help="caminho do PDF de saida")
    ap.add_argument("--html-only", action="store_true", help="so escreve o HTML")
    ap.add_argument("--verificar", action="store_true",
                    help="confere referencias cruzadas e, com --raiz, arquivo/linhas/trecho "
                         "contra o codigo; falha alto")
    ap.add_argument("--raiz", help="raiz do repositorio auditado, para o --verificar")
    ap.add_argument("--anterior", metavar="FINDINGS_ANTIGO",
                    help="findings.json da auditoria anterior: o --verificar cobra o destino de "
                         "cada achado antigo, e o relatorio ganha o quadro do que mudou")
    ap.add_argument("--listar", action="store_true",
                    help="imprime um achado por linha (id, status, severidade, desde, local, "
                         "titulo) e sai")
    args = ap.parse_args()
    if not args.out and not args.verificar and not args.listar:
        ap.error("--out e' obrigatorio (ou rode so' com --verificar ou --listar)")

    # No --listar o arquivo e' o JSON antigo, que vem do repo auditado: erro limpo, sem traceback.
    try:
        dados = json.loads(Path(args.findings).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise SystemExit(f"não consegui ler {args.findings}: {exc}")
    if not isinstance(dados, dict):
        raise SystemExit(f"{args.findings} não é um findings.json (objeto JSON)")
    if args.listar:
        listar(dados)
        return
    for campo in ("projeto", "data", "categorias"):
        if campo not in dados:
            raise SystemExit(f"findings.json sem o campo obrigatorio: {campo}")
    achados = dados.get("achados", [])
    if not isinstance(achados, list) or not all(isinstance(a, dict) for a in achados):
        raise SystemExit("findings.json: 'achados' tem de ser uma lista de objetos")

    # Valor invalido em evidencia/status seria rebaixado em silencio para o default
    # e mudaria o veredito sem ninguem notar. Falha alto.
    for a in achados:
        ident = a.get("id", "?")
        # Id vira chave de dicionario no --verificar e no par com a auditoria anterior.
        if ident is not None and not isinstance(ident, (str, int)):
            raise SystemExit(f"achado com 'id' {ident!r}: tem de ser texto ou número")
        ev = a.get("evidencia")
        if ev is not None and str(ev).strip().lower() not in EVIDENCIA:
            raise SystemExit(f"achado {ident}: evidencia invalida {ev!r} "
                             f"(use: {', '.join(EVIDENCIA)})")
        # Severidade e' comparada crua no veredito, na cor e no gate da contraevidencia:
        # "Alta" ou "alta " sairia do calculo sem aviso. Enum exato, como o schema escreve.
        sev = a.get("severidade")
        if sev is not None and sev not in SEV:
            raise SystemExit(f"achado {ident}: severidade invalida {sev!r} "
                             f"(use, sem acento e minuscula: {', '.join(SEV)})")
        st = a.get("status")
        if st is not None and str(st).strip().lower() not in STATUS_ROTULO:
            raise SystemExit(f"achado {ident}: status invalido {st!r} "
                             f"(use: {', '.join(STATUS_ROTULO)})")
        # Sem isso a secao "A validar" sai vazia e o falso positivo vira opiniao.
        st = status_achado(a)
        if st == "a_validar" and not str(a.get("bloqueio", "")).strip():
            raise SystemExit(f"achado {ident}: a_validar exige 'bloqueio' (o fato exato que falta)")
        if st in STATUS_COM_MOTIVO and not str(a.get("motivo", "")).strip():
            raise SystemExit(f"achado {ident}: status {st} exige 'motivo'")
        # Sem isso o PDF sai com control ID inventado etiquetado num achado provado;
        # o --verificar e' opcional, esta checagem nao pode ser.
        comp_erros = erros_compliance(a) + erros_campos_juiz(a)
        if comp_erros:
            raise SystemExit("\n".join(comp_erros))

    anterior = carregar_anterior(args.anterior, dados) if args.anterior else None
    if args.verificar:
        raiz = Path(args.raiz).resolve() if args.raiz else None
        if raiz and not raiz.is_dir():
            raise SystemExit(f"--raiz nao e' um diretorio: {raiz}")
        avisos = []
        problemas = verificar(dados, raiz, avisos, anterior, args.findings)
        for x in avisos:
            print(f"AVISO: {x}", file=sys.stderr)
        for x in problemas:
            print(f"VERIFICAR: {x}", file=sys.stderr)
        if problemas:
            raise SystemExit(f"{len(problemas)} problema(s) no findings.json - corrija antes de gerar.")
        if raiz:
            print(f"Verificacao: ok - arquivo, linhas e trecho conferidos contra {raiz}.")
        else:
            print("Verificacao: referencias ok. Codigo NAO conferido (passe --raiz <repo>).")
        if anterior is not None and not anterior["achados"]:
            print("Auditoria anterior: o findings.json antigo não tinha achados, nada a carregar.")
        elif anterior is not None:
            print(f"Auditoria anterior: {len(anterior['achados'])} achado(s) antigo(s) com "
                  f"destino conferido.")
        if not args.out:
            return

    out = Path(args.out).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    redacoes = [0]
    html_txt = montar_html(dados, redacoes, anterior)
    html_path = out.with_suffix(".html")
    html_path.write_text(html_txt, encoding="utf-8")

    gate, motivo = calcular_veredito(dados.get("achados", []))
    print(f"Veredito: {gate} — {motivo}")
    pendentes = sum(1 for a in dados.get("achados", []) if status_achado(a) == "a_validar")
    if pendentes:
        print(f"A validar: {pendentes} hipotese(s) bloqueada(s) por fato fora do codigo.")
    if redacoes[0]:
        print(f"Redacao: {redacoes[0]} segredo(s) mascarado(s) no relatorio.")
    sem_medida = [f.get("nome", "?") for f in dados.get("ferramentas", [])
                  if str(f.get("estado", "")).strip().lower() in ESTADO_SEM_MEDIDA]
    if sem_medida:
        print(f"ATENCAO: superficie nao medida - {', '.join(sem_medida)} nao rodou.")
    print(f"HTML: {html_path}")
    if args.html_only:
        return

    chrome = achar_chrome()
    if not chrome:
        raise SystemExit("Nenhum Chromium encontrado. Instale o Chrome ou rode com --html-only "
                         "e converta com a ferramenta que voce tiver.")
    servir_e_imprimir(html_txt, str(out), chrome)
    print(f"PDF:  {out}")

    if shutil.which("pdfinfo"):
        info = subprocess.run(["pdfinfo", str(out)], capture_output=True, text=True).stdout
        for linha in info.splitlines():
            if linha.startswith(("Pages:", "Page size:")):
                print(linha)
    else:
        print("pdfinfo ausente - numero de paginas NAO verificado.")


if __name__ == "__main__":
    main()
