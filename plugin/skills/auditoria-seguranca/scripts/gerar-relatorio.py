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
  python3 gerar-relatorio.py --recibo docs/security-audit/recibos/F3.json   # recalcula o veredito

O --verificar cobra o que o schema promete em prosa e ninguem confere sozinho:
arquivo existe, linhas cabem nele, trecho foi copiado (nao reescrito de memoria),
corroborado tem fonte e fonte_tipo, falso positivo tem motivo, corrigido cita onde esta'
o fix, lead a validar tem bloqueio e plano, alta/critica acionavel lida tem
contraevidencia, issue cita achado que existe, e corroborado de requisicao leva 'recibo' (com
--raiz ele abre o arquivo, recalcula o veredito e so' aceita o que o recibo sustenta). Sem --raiz ele confere so' o JSON e avisa
que o codigo NAO foi conferido. O que merece olho sem reprovar (caractere invisivel,
requisicao de escrita sem host local, codigo alterado depois do commit auditado) sai
como "AVISO:".

O findings.json leva o 'denominador' (denominador.py --gravar) e a cobertura[] com estado
medido, parcial ou nao_medido: sem eles um zero achado nao se distingue de nada varrido.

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
    "fonte_tipo", "revisto_em", "recibo"})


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
        raise SystemExit(f"--anterior: não consegui ler {_limpo(caminho, 200)}: {_limpo(exc, 200)}")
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
            raise SystemExit(f"{onde}: status inválido {_limpo(repr(st), 60)} (use: {', '.join(STATUS_ROTULO)}) "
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


def _limpo(x, n=80):
    """Texto do alvo (repo ou findings.json) dentro de uma mensagem: sem invisivel, sem controle
    (C0, C1, ESC), sem U+2028/2029, em uma linha e cortado em n caracteres."""
    s = _CONTROLE.sub(" ", _INVISIVEL.sub("", str(x))).replace("\u2028", " ").replace("\u2029", " ")
    return s if len(s) <= n else s[:max(n - 3, 1)] + "..."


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
    cobertura = [c for c in cobertura if isinstance(c, dict)] if isinstance(cobertura, list) else []
    den = d.get("denominador")
    den_ok = not forma_denominador(den)
    p.append("<h3>Cobertura da auditoria</h3>")
    if cobertura:
        cont = any(k in c for c in cobertura for k in ("lidos", "triados", "total"))
        p.append("<table><tr><th>Categoria</th><th>Estado</th>"
                 + ("<th>Lidos</th><th>Triados</th><th>Total</th>" if cont else "")
                 + "<th>Como foi medido</th></tr>")
        for c in cobertura:
            nums = "".join(f"<td>{e(c.get(k, ''))}</td>" for k in ("lidos", "triados", "total")) \
                if cont else ""
            cat_c = c.get("categoria")
            nome_c = cats.get(cat_c, cat_c) if isinstance(cat_c, str) else cat_c
            p.append(f"<tr><td>{e(nome_c)}</td>"
                     f"<td>{e(c.get('estado',''))}</td>{nums}<td>{e(c.get('medido',''))}</td></tr>")
        p.append("</table>")
    if den_ok:
        p.append("<h4>Contado por script (denominador)</h4>")
        p.append("<table><tr><th>Item</th><th>Arquivos</th></tr>")
        for cid in _CATEGORIAS_DEN:
            p.append(f"<tr><td>{e(cats.get(cid, cid))}</td><td>{den['categorias'][cid]}</td></tr>")
        p.append("</table>")
        p.append("<table><tr><th>Superfície de handlers</th><th>Itens</th></tr>")
        for k in SUPERFICIE:
            p.append(f"<tr><td>{e(k)}</td><td>{den['superficie'][k]}</td></tr>")
        p.append("</table>")
    else:
        p.append('<div class="nota">Denominador não medido: a contagem de arquivos e de '
                 'handlers não foi feita por script nesta auditoria.</div>')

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
    # Verbo HTTP e rota e' requisicao: com outro tipo ela fugia do recibo que a requisicao cobra.
    if tipo in ("personificacao", "log") and _REQ_HTTP.search(fonte):
        if tipo == "log":
            # Log de verdade nao tem recibo: a mensagem diz como escrever a linha, nao pede um.
            return [f"achado {ident}: fonte_tipo log, mas 'fonte' cita verbo HTTP e rota na "
                    f"forma VERBO /rota, que o gate lê como requisição; descreva a linha do log "
                    f"sem essa forma (ex.: \"rota /api/x, método POST: 500\"). Requisição que "
                    f"você mesmo fez é fonte_tipo requisicao"]
        return [f"achado {ident}: fonte_tipo {tipo}, mas 'fonte' cita verbo HTTP e rota: isto é "
                f"requisicao; use fonte_tipo requisicao, com recibo"]
    if tipo in _FONTE_MINIMO and not _FONTE_MINIMO[tipo][0].search(fonte):
        return [f"achado {ident}: fonte_tipo {tipo}, mas 'fonte' {_FONTE_MINIMO[tipo][1]}"]
    if tipo == "ferramenta" and not any(
            re.search(r"(?<!\w)" + re.escape(n) + r"(?!\w)", fonte.lower()) for n in executadas):
        return [f"achado {ident}: fonte_tipo ferramenta, mas 'fonte' não nomeia ferramenta de "
                f"ferramentas[] com estado executado (a leitura do próprio auditor não conta)"]
    return []


# --------------------------------------------------------------------------- recibo
# O 'corroborado' de requisicao leva um recibo: o que o script mediu, em numeros, gravado em
# docs/security-audit/recibos/. O gerador recalcula o veredito a partir dele (a regra de prova
# mora so' aqui) e o --verificar cobra que o achado diga o que o recibo sustenta. O recibo e'
# dado nao confiavel (vem do repo auditado): validado antes do uso, e nada dele e' impresso
# sem passar pelo formato. Ele nao e' assinatura: dar para escrever um a mao e' o limite
# declarado; a regra roda por maquina sobre numeros, e quem tem a conta de teste mede de novo.
RECIBO_PASTA = PASTA_AUDITORIA + "recibos/"
RECIBO_TETO = 256 * 1024
RECIBO_VERSAO = 1
RECIBO_A4_MAX = 200
VEREDITOS_IDOR = ("PROVA", "PROVA_FRACA", "INCONCLUSIVO", "NAO_PROVA", "NADA_MEDIDO",
                  "ROTA_SEM_ID")
# Host local e' igualdade com estes tres literais: o _HOST_LOCAL de texto livre aceita
# "0.0.0.0" e a palavra "local", que num recibo nao provam que a escrita foi numa maquina de teste.
HOSTS_LOCAIS = ("localhost", "127.0.0.1", "::1")
OP_METODO = {"SELECT": "HEAD", "INSERT": "POST", "UPDATE": "PATCH", "DELETE": "DELETE"}
_OPS_ESCRITA = ("INSERT", "UPDATE", "DELETE")
_A = re.ASCII
_RC_QUANDO = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", _A)
_RC_HOST = re.compile(r"[a-z0-9._:-]{1,253}", _A)
_RC_ROTA = re.compile(r"/[\x21-\x7e]{0,299}", _A)
_RC_CHAVE = re.compile(r"[A-Z][A-Z0-9_]{0,63}", _A)
_RC_HEX = re.compile(r"[0-9a-f]{12}", _A)
_RC_TABELA = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,62}", _A)
_RC_MOTIVO = re.compile(r"[A-Za-z0-9_]{1,40}", _A)
_RC_CONTROLE = re.compile(r"ok|indisponivel|rede|apikey_invalida|borda|controle_status_[0-9]{3}", _A)
_RC_RESULTADO = re.compile(r"[0-9]{1,12}|negado|aceito|nao_medido", _A)
_RC_CHAVES_COMUNS = ("versao", "tipo", "quando", "esquema", "host", "porta")
_RC_CHAVES_IDOR = _RC_CHAVES_COMUNS + ("metodo", "rota", "chave", "leituras")
_RC_CHAVES_MATRIZ = _RC_CHAVES_COMUNS + ("modo", "controle", "celulas")
_RC_CHAVES_MEDIDA = ("http", "bytes", "cita_id", "forma", "nulos", "sha", "sha_norm", "truncado")
_RC_ERROS_LEITURA = ("rede", "timeout", "tls", "nao_enviada")

# Texto fixo de cada passo da regra de prova (o que ele diz quando e' ele que decide).
_MOTIVO_PASSO = {
    "1a": "alguma leitura ficou sem resposta; erro de sonda nunca refuta",
    "1b": "o próprio não respondeu 2xx (token vencido ou rota errada)",
    "1c": "uma leitura passou do teto de bytes ou de estrutura da sonda (o de bytes se aumenta "
          "com --teto-bytes; o de estrutura não)",
    "1d": "o corpo do próprio não cita o id: a rota não devolve o que ela recebe",
    "2a": "a vítima devolveu o mesmo corpo do próprio",
    "2b": "a vítima devolveu o mesmo corpo normalizado do id inexistente",
    "2c": "a vítima tem outra forma que a do próprio e não respondeu 2xx",
    "2d": "o inexistente tem a forma do próprio: a forma não separa registro de negativa",
    "2e": "corpo que não é JSON, igual em forma ao do próprio, com status que não confirma registro",
    "3": "a vítima tem a forma do próprio, cita o id dela, corpo diferente e sem nulos a mais",
    "4": "corpo que não é JSON: duas páginas diferentes, não dois registros",
    "5a": "a vítima tem outra forma que a do próprio, mesmo com 2xx",
    "5b": "o corpo da vítima não cita o id dela",
    "5c": "o corpo da vítima só difere do próprio no id",
    "5d": "a vítima tem mais campos nulos que o próprio: pode ser negativa mascarada",
    "5e": "o corpo do próprio não se separa do inexistente",
}


def _rc_int(v, lo=None, hi=None):
    return (isinstance(v, int) and not isinstance(v, bool)
            and (lo is None or v >= lo) and (hi is None or v <= hi))


def _rc_txt(v, rx):
    return isinstance(v, str) and rx.fullmatch(v) is not None


def _rc_chaves(obj, esperadas, onde, erros, opcionais=()):
    """Lista fechada de chaves. O nome da chave desconhecida nao e' ecoado (e' dado do alvo)."""
    if not isinstance(obj, dict):
        erros.append(f"{onde}: não é objeto")
        return False
    if any(k not in esperadas and k not in opcionais for k in obj):
        erros.append(f"{onde}: tem chave fora da lista do formato")
    for k in esperadas:
        if k not in obj:
            erros.append(f"{onde}: falta {k}")
    return True


def _rc_leitura(nome, lei, erros):
    """Valida uma leitura do recibo de IDOR. Devolve True quando e' uma medida coerente."""
    onde = f"leituras.{nome}"
    if not isinstance(lei, dict):
        erros.append(f"{onde}: não é objeto")
        return False
    if _rc_int(lei.get("http")) and lei["http"] == 0:
        if set(lei) != {"http", "erro"} or lei.get("erro") not in _RC_ERROS_LEITURA:
            erros.append(f"{onde}: leitura sem resposta é {{http 0, erro rede|timeout|tls|"
                         f"nao_enviada}} e nada mais")
        return False
    antes = len(erros)
    _rc_chaves(lei, _RC_CHAVES_MEDIDA, onde, erros)
    if not _rc_int(lei.get("http"), 100, 599):
        erros.append(f"{onde}.http: tem de ser inteiro de 100 a 599")
    for campo in ("bytes", "cita_id"):
        if not _rc_int(lei.get(campo), 0):
            erros.append(f"{onde}.{campo}: tem de ser inteiro maior ou igual a 0")
    forma = lei.get("forma")
    if not (_rc_txt(forma, _RC_HEX) or (isinstance(forma, str) and forma in ("nao_json", "sem_chaves"))):
        erros.append(f"{onde}.forma: tem de ser 12 hex, nao_json ou sem_chaves")
    nulos = lei.get("nulos")
    if not (nulos is None or _rc_int(nulos, 0)):
        erros.append(f"{onde}.nulos: tem de ser inteiro maior ou igual a 0, ou null")
    for campo in ("sha", "sha_norm"):
        if not _rc_txt(lei.get(campo), _RC_HEX):
            erros.append(f"{onde}.{campo}: tem de ser 12 hex minúsculo")
    if not isinstance(lei.get("truncado"), bool):
        erros.append(f"{onde}.truncado: tem de ser verdadeiro ou falso")
    if len(erros) > antes:
        return False
    # Coerencia interna: o que a sonda grava nunca contradiz a si mesmo.
    if (nulos is None) != (forma == "nao_json"):
        erros.append(f"{onde}.nulos: é null se e só se a forma é nao_json")
    if lei["cita_id"] == 0 and lei["sha_norm"] != lei["sha"]:
        erros.append(f"{onde}: não cita o id, então sha_norm tem de ser igual ao sha")
    if lei["cita_id"] > 0 and lei["sha_norm"] == lei["sha"]:
        erros.append(f"{onde}: cita o id, então sha_norm tem de diferir do sha")
    if lei["bytes"] == 0 and not (forma == "nao_json" and lei["cita_id"] == 0):
        erros.append(f"{onde}: corpo vazio não tem forma nem cita o id")
    if lei["cita_id"] > lei["bytes"]:
        erros.append(f"{onde}: cita o id mais vezes do que tem bytes")
    if _rc_txt(forma, _RC_HEX) and lei["bytes"] < 2:
        erros.append(f"{onde}: forma de JSON pede ao menos 2 bytes")
    return True


def _rc_rota_ok(rota):
    """Rota do recibo: ASCII sem espaco, com {id}, e '=' so' em nome={id} na query (o que a
    sonda grava): 'veredito=...' na rota imprimiria um segundo veredito na linha do --recibo."""
    if not (_rc_txt(rota, _RC_ROTA) and "{id}" in rota):
        return False
    caminho, _, query = rota.partition("?")
    if "=" in caminho:
        return False
    for par in query.split("&") if query else []:
        nome, igual, valor = par.partition("=")
        if "{id}" in nome or (igual and (not nome or valor != "{id}")):
            return False
    return True


def _rc_quando_ok(q):
    if not _rc_txt(q, _RC_QUANDO):
        return False
    try:
        datetime.datetime(int(q[0:4]), int(q[5:7]), int(q[8:10]), int(q[11:13]), int(q[14:16]),
                          int(q[17:19]))
    except ValueError:
        return False
    return True


def _rc_formato_idor(r, erros):
    if not _rc_chaves(r, _RC_CHAVES_IDOR, "recibo", erros):
        return
    if r.get("metodo") != "GET":
        erros.append("metodo: idor_diferencial só mede GET")
    rota = r.get("rota")
    if not _rc_rota_ok(rota):
        erros.append("rota: tem de começar em /, ser ASCII sem espaço, ter até 300 caracteres e "
                     "conter {id}; '=' só em nome={id} na query")
    if not _rc_txt(r.get("chave"), _RC_CHAVE):
        erros.append("chave: tem de ser o NOME da variável (A-Z, 0-9 e _), nunca o valor")
    lei = r.get("leituras")
    if not _rc_chaves(lei, ("proprio", "vitima", "inexistente"), "leituras", erros):
        return
    medidas = [(n, lei[n]) for n in ("proprio", "vitima", "inexistente")
               if n in lei and _rc_leitura(n, lei[n], erros)]
    vistos = {}
    for nome, m in medidas:
        antigo = vistos.setdefault(m["sha"], (nome, m))
        if antigo[1] is not m and any(antigo[1][c] != m[c] for c in ("bytes", "forma", "nulos")):
            erros.append(f"leituras.{nome}: mesmo sha de leituras.{antigo[0]} com bytes, forma "
                         f"ou nulos diferentes")


def _rc_formato_matriz(r, erros):
    if not _rc_chaves(r, _RC_CHAVES_MATRIZ, "recibo", erros):
        return
    if r.get("modo") not in ("leitura", "escrita"):
        erros.append("modo: tem de ser leitura ou escrita")
    ctl = r.get("controle")
    if _rc_chaves(ctl, ("resultado", "http"), "controle", erros):
        if not _rc_txt(ctl.get("resultado"), _RC_CONTROLE):
            erros.append("controle.resultado: fora da lista do formato")
        if not _rc_int(ctl.get("http"), 0, 599):
            erros.append("controle.http: tem de ser inteiro de 0 a 599")
    cels = r.get("celulas")
    if not isinstance(cels, list) or not 1 <= len(cels) <= 2000:
        erros.append("celulas: tem de ser lista de 1 a 2000 itens")
        return
    chaves_vistas = set()
    for i, c in enumerate(cels):
        onde = f"celulas[{i}]"
        if not _rc_chaves(c, ("papel", "tabela", "op", "resultado", "http"), onde, erros,
                          opcionais=("motivo",)):
            continue
        papel, op = c.get("papel"), c.get("op")
        papel_ok = isinstance(papel, str) and papel in ("anon", "A", "B", "admin")
        tabela_ok = _rc_txt(c.get("tabela"), _RC_TABELA)
        op_ok = isinstance(op, str) and op in OP_METODO
        if not papel_ok:
            erros.append(f"{onde}.papel: tem de ser anon, A, B ou admin")
        if not tabela_ok:
            erros.append(f"{onde}.tabela: tem de ser identificador (letras, dígitos e _)")
        if not op_ok:
            erros.append(f"{onde}.op: tem de ser SELECT, INSERT, UPDATE ou DELETE")
        if papel_ok and tabela_ok and op_ok:
            if (papel, c["tabela"], op) in chaves_vistas:
                erros.append(f"{onde}: papel, tabela e op já medidos em outra célula")
            chaves_vistas.add((papel, c["tabela"], op))
        if not _rc_txt(c.get("resultado"), _RC_RESULTADO):
            erros.append(f"{onde}.resultado: tem de ser número, negado, aceito ou nao_medido")
        elif op == "SELECT" and c["resultado"] == "aceito":
            erros.append(f"{onde}.resultado: aceito é resultado de escrita, não de SELECT")
        if not _rc_int(c.get("http"), 0, 599):
            erros.append(f"{onde}.http: tem de ser inteiro de 0 a 599")
        if "motivo" in c and not _rc_txt(c["motivo"], _RC_MOTIVO):
            erros.append(f"{onde}.motivo: tem de ser identificador de até 40 caracteres")


def erros_formato_recibo(r):
    """Problemas do recibo (campo e problema, nunca o valor). Lista vazia: formato valido."""
    erros = []
    if not isinstance(r, dict):
        return ["recibo: não é objeto JSON"]
    if r.get("tipo") not in ("idor_diferencial", "matriz_supabase"):
        return ["tipo: tem de ser idor_diferencial ou matriz_supabase"]
    if not (_rc_int(r.get("versao")) and r["versao"] == RECIBO_VERSAO):
        erros.append(f"versao: só a versão {RECIBO_VERSAO} é conhecida")
    if not _rc_quando_ok(r.get("quando")):
        erros.append("quando: tem de ser data e hora válidas, AAAA-MM-DDTHH:MM:SSZ")
    if r.get("esquema") not in ("http", "https"):
        erros.append("esquema: tem de ser http ou https")
    if not (_rc_txt(r.get("host"), _RC_HOST) and re.search(r"[a-z0-9]", r["host"])):
        erros.append("host: tem de ser ASCII minúsculo, com letra ou dígito, sem barra, @, "
                     "espaço nem colchete")
    if not _rc_int(r.get("porta"), 1, 65535):
        erros.append("porta: tem de ser inteiro de 1 a 65535")
    if r["tipo"] == "idor_diferencial":
        _rc_formato_idor(r, erros)
    else:
        _rc_formato_matriz(r, erros)
    # A regra de escrita so' vale com o resto do formato em ordem: ela imprime host e op.
    if not erros and r["tipo"] == "matriz_supabase":
        escritas = [c["op"] for c in r["celulas"] if c["op"] != "SELECT"]
        if (r["modo"] == "escrita" or escritas) and r["host"] not in HOSTS_LOCAIS:
            op = escritas[0] if escritas else "modo escrita"
            erros.append(f"recibo registra escrita ({op}) em host não local ({r['host']}): ler "
                         f"pode, escrever nunca; a medição não corrobora, e a escrita no "
                         f"ambiente do cliente precisa ser reportada ao dono")
    return erros


def _rc_sem_constante(_):
    raise ValueError("constante")


def _rc_int_curto(txt):
    if len(txt) > 18:
        raise ValueError("inteiro longo")
    return int(txt)


def ler_recibo(caminho):
    """(recibo, None) ou (None, problema). Nao confia no arquivo: teto de tamanho, UTF-8,
    sem NaN, sem inteiro gigante, sem aninhamento que estoura a pilha."""
    try:
        if not os.path.isfile(caminho):   # FIFO e dispositivo travam o open()
            return None, "arquivo ilegível"
        with open(caminho, "rb") as f:
            bruto = f.read(RECIBO_TETO + 1)
    except (OSError, ValueError):
        return None, "arquivo ilegível"
    if len(bruto) > RECIBO_TETO:
        return None, f"arquivo acima de {RECIBO_TETO // 1024} KiB"
    try:
        r = json.loads(bruto.decode("utf-8"), parse_constant=_rc_sem_constante,
                       parse_int=_rc_int_curto)
    except (ValueError, RecursionError):
        return None, "não é JSON em UTF-8"
    if not isinstance(r, dict):
        return None, "recibo: não é objeto JSON"
    return r, None


def veredito_idor(r):
    """(veredito, passo, motivo) do recibo de IDOR. Unica implementacao da regra de prova: a
    sonda mede, o gerador decide. A primeira condicao que casa decide. Espera recibo que
    passou em erros_formato_recibo."""
    lei = r["leituras"]
    p, v, x = lei["proprio"], lei["vitima"], lei["inexistente"]

    def res(veredito, passo):
        return veredito, passo, _MOTIVO_PASSO[passo]
    if any(l["http"] == 0 for l in (p, v, x)):
        return res("NADA_MEDIDO", "1a")
    if not 200 <= p["http"] < 300:
        return res("NADA_MEDIDO", "1b")
    if any(l["truncado"] for l in (p, v, x)):
        return res("INCONCLUSIVO", "1c")
    if p["cita_id"] == 0:
        return res("ROTA_SEM_ID", "1d")
    json_ = p["forma"] not in ("nao_json", "sem_chaves")
    v2xx = 200 <= v["http"] < 300
    # 2. nao e' prova
    if v["sha"] == p["sha"]:
        return res("NAO_PROVA", "2a")
    if v["sha_norm"] == x["sha_norm"]:
        return res("NAO_PROVA", "2b")
    if v["forma"] != p["forma"] and not v2xx:
        return res("NAO_PROVA", "2c")
    if json_ and x["forma"] == p["forma"]:
        return res("NAO_PROVA", "2d")
    if (not json_ and v["forma"] == p["forma"]
            and (not v2xx or v["http"] != p["http"])):
        return res("NAO_PROVA", "2e")
    # 5. o que nao separa registro de negativa
    if v["forma"] != p["forma"]:
        return res("INCONCLUSIVO", "5a")
    if v["cita_id"] == 0:
        return res("INCONCLUSIVO", "5b")
    if v["sha_norm"] == p["sha_norm"]:
        return res("INCONCLUSIVO", "5c")
    # 3 e 4. e' prova (JSON) ou prova mais fraca (nao JSON)
    if json_:
        if v["nulos"] <= p["nulos"]:
            return res("PROVA", "3")
        return res("INCONCLUSIVO", "5d")
    if p["sha_norm"] != x["sha_norm"]:
        return res("PROVA_FRACA", "4")
    return res("INCONCLUSIVO", "5e")


def _rc_positivo(resultado):
    return resultado == "aceito" or (resultado.isdigit() and int(resultado) > 0)


def _rc_medidas(r, tabela, op):
    """(papeis medidos, papeis com linha, anon leu linha) da tabela e op."""
    medidos, positivos, anon = set(), set(), False
    for c in r["celulas"]:
        if c["tabela"] == tabela and c["op"] == op and c["resultado"] != "nao_medido":
            medidos.add(c["papel"])
            if _rc_positivo(c["resultado"]):
                positivos.add(c["papel"])
                anon = anon or (c["papel"] == "anon" and c["resultado"].isdigit())
    return medidos, positivos, anon


def _rc_tabelas(r):
    vistas = []
    for c in r["celulas"]:
        if c["tabela"] not in vistas:
            vistas.append(c["tabela"])
    return vistas


def sustenta_matriz(r, tabelas, ops, anon_basta=False):
    """(bool, motivo): o recibo da matriz sustenta o corroborado para alguma das tabelas
    citadas e das ops. Sustenta com dois papeis medidos (o teste e o controle) e ao menos um
    com linha. Com anon_basta (requisicao), o papel anon com linha e o controle da apikey
    'ok' bastam: o controle e' o da apikey, e o vazamento so' para anon e' o achado classico
    que nao pede conta de teste. Controle fora de ok e indisponivel nunca sustenta."""
    ctl = r["controle"]["resultado"]
    if ctl not in ("ok", "indisponivel"):
        return False, f"controle da apikey {ctl}"
    candidatos = []
    for t in tabelas:
        for op in ops:
            medidos, positivos, anon = _rc_medidas(r, t, op)
            # O admin e' o controle (service role le tudo): a linha dele nunca e' o teste.
            if len(medidos) >= 2 and positivos - {"admin"}:
                return True, ""
            if anon_basta and ctl == "ok" and anon:
                return True, ""
            candidatos.append((len(medidos), len(positivos), t, op))
    if not candidatos:
        return False, "nenhuma tabela do recibo é citada em 'fonte'"
    n, _, t, op = max(candidatos, key=lambda c: c[0])
    if n < 2:
        return False, (f"tabela {t} op {op}: {n} papel(is) medido(s), precisa de dois (o teste "
                       f"e o controle)")
    return False, (f"tabela {t} op {op}: nenhum papel leu ou escreveu linha (só 0, negado ou não "
                   f"medido; a linha do admin é o controle e não conta)")


def _rota_sem_query(rota):
    return rota.split("?", 1)[0]


def saida_recibo(caminho):
    """Modo --recibo: imprime o que o recibo sustenta. Exit 0 para recibo valido (qualquer
    veredito), 2 para invalido. Host e rota so' saem depois da validacao de formato."""
    r, erro = ler_recibo(caminho)
    if erro is None:
        erros = erros_formato_recibo(r)
        erro = erros[0] if erros else None
    if erro is not None:
        print(f"recibo: veredito=RECIBO_INVALIDO motivo={erro}")
        return 2
    if r["tipo"] == "idor_diferencial":
        v, passo, motivo = veredito_idor(r)
        print(f"recibo: tipo=idor_diferencial metodo=GET host={r['host']} rota={r['rota']} "
              f"veredito={v} passo={passo} motivo={motivo}")
        return 0
    ctl = r["controle"]["resultado"]
    print(f"recibo: tipo=matriz_supabase modo={r['modo']} host={r['host']} controle={ctl}")
    vistos = []
    for c in r["celulas"]:
        if (c["tabela"], c["op"]) not in vistos:
            vistos.append((c["tabela"], c["op"]))
    for t, op in vistos:
        medidos, positivos, _ = _rc_medidas(r, t, op)
        if sustenta_matriz(r, [t], (op,))[0]:
            sustenta = "sim"
        elif op == "SELECT" and sustenta_matriz(r, [t], (op,), anon_basta=True)[0]:
            sustenta = "sim (anon; vale para requisicao)"
        else:
            sustenta = "nao"
        print(f"  tabela={t} op={op} medidos={len(medidos)} positivos={len(positivos)} "
              f"sustenta={sustenta}")
    return 0


def _caminho_recibo_ok(rec):
    if not isinstance(rec, str) or not rec or len(rec) > 300 or "\0" in rec or "\\" in rec:
        return False
    if ".." in rec.split("/"):
        return False
    return rec.startswith(RECIBO_PASTA) and rec.endswith(".json")


def _tabela_citada(tabela, fonte):
    """A tabela e' citada como token inteiro: depois de /rest/v1/, entre crases ou aspas, ou
    logo depois da palavra tabela/em. Palavra solta da prosa ("id", "como") nao conta."""
    t = re.escape(tabela)
    fim = r"(?![A-Za-z0-9_])"
    return re.search(r"/rest/v1/" + t + fim + r"|[`'\"]" + t + r"[`'\"]|(?i:\b(?:tabela|em)\s+)"
                     + t + fim, fonte) is not None


def _caminho_da_rota(g):
    """Caminho de uma rota de 'fonte': sem esquema e host, sem query nem fragmento, sem a
    pontuacao que a prosa cola no fim."""
    g = re.sub(r"^https?://[^/?#]*", "", g)
    g = re.split(r"[?#]", g, maxsplit=1)[0].rstrip(".,:;)'\"`]") or "/"
    return g


def _formas_da_rota(g):
    """As duas formas de uma rota citada na 'fonte': crua (como escrita, sem host nem query) e
    limpa da pontuacao que a prosa cola no fim. Sem barra final, para comparar."""
    cru = re.split(r"[?#]", re.sub(r"^https?://[^/?#]*", "", g), maxsplit=1)[0]
    limpa = cru.rstrip(".,:;)'\"`]")
    return {(f.rstrip("/") or "/") for f in (cru, limpa)}


def _host_da_fonte(g):
    """Host de uma URL com esquema citada na 'fonte' (minusculo, sem porta, sem ponto final)."""
    m = re.match(r"https?://(\[[^\]/]*\]|[^/?#:]*)", g, re.I)
    return m.group(1).strip("[]").lower().rstrip(".") if m else None


def _resumo_recibo(r):
    """Veredito (idor) ou contagem de celulas (matriz) para o aviso do achado que o carrega."""
    if r["tipo"] == "idor_diferencial":
        return f"veredito {veredito_idor(r)[0]}"
    return f"{len(r['celulas'])} célula(s)"


def erros_recibo(a, raiz, avisos, citados):
    """O que o --verificar cobra do campo 'recibo' do achado (R1 a R8, avisos A1 a A3).

    Sem raiz so' confere o caminho; com raiz abre o recibo, valida o formato e recalcula. O
    recibo de requisicao corroborada tem de sustentar a alegacao: IDOR com veredito PROVA ou
    matriz com papeis medidos e linha. Nao e' assinatura: a regra roda sobre numeros, e nao
    sobre prosa, mas quem escreve o recibo e' quem audita."""
    ident = a.get("id", "?")
    pre = f"achado {ident}: "
    rec = a.get("recibo")
    corrob = nivel_evidencia(a) == "corroborado"
    tipo = a.get("fonte_tipo") if corrob else None
    if rec is None:
        if tipo == "requisicao":
            return [pre + "fonte_tipo requisicao sem 'recibo'; a requisição sai pela "
                    "sonda-idor.py ou pela matriz-supabase.sh --recibo, que gravam o arquivo "
                    f"em {RECIBO_PASTA}; requisição de outro formato ainda não tem recibo e o "
                    "achado fica lido"]
        if tipo == "matriz_local":
            avisos.append(pre + "fonte_tipo matriz_local sem 'recibo'; a prova não foi "
                          "conferida (matriz-supabase.sh --recibo grava; o bloco do ator C "
                          "ainda não)")
        return []
    if not _caminho_recibo_ok(rec):
        return [pre + f"'recibo' não é caminho relativo dentro de {RECIBO_PASTA} terminado "
                "em .json"]
    recs = _limpo(rec, 120)
    chave = os.path.normpath(rec)
    if chave in citados:
        avisos.append(pre + f"recibo {recs} já é citado pelo achado {_limpo(citados[chave], 40)}; "
                      f"um recibo é de uma medição só")
    else:
        citados[chave] = ident
    if not raiz:
        return []
    base_recibos = _dentro_da_raiz(raiz, RECIBO_PASTA)
    alvo = _dentro_da_raiz(raiz, rec)
    if alvo is not None and base_recibos is not None:
        try:
            alvo.relative_to(base_recibos)
        except ValueError:
            alvo = None
    if alvo is None or not _e_arquivo(alvo):
        return [pre + f"recibo fora da raiz auditada ou inexistente: {recs}"]
    r, erro = ler_recibo(alvo)
    if erro is None:
        erros = erros_formato_recibo(r)
        erro = erros[0] if erros else None
    if erro is not None:
        return [pre + f"recibo ilegível ou fora do formato ({recs}): {erro}"]

    if tipo not in ("requisicao", "matriz_local"):
        msg = pre + f"carrega recibo {recs} com {_resumo_recibo(r)}"
        if r["tipo"] == "idor_diferencial" and veredito_idor(r)[0] == "NAO_PROVA":
            msg += ("; a medição refuta por este caminho, o juiz precisa ver e "
                    "'contraevidencia' deve dizer por que não derruba")
        avisos.append(msg)
        return []

    esperado = ("idor_diferencial ou matriz_supabase" if tipo == "requisicao"
                else "matriz_supabase")
    if r["tipo"] not in esperado.split(" ou "):
        return [pre + f"recibo é de {r['tipo']}, e fonte_tipo {tipo} pede {esperado}"]
    fonte = str(a.get("fonte", ""))
    erros = []
    if r["tipo"] == "idor_diferencial":
        metodos = {"GET"}
        if tipo == "requisicao" and r["host"] in HOSTS_LOCAIS:
            avisos.append(pre + f"recibo medido em host local ({r['host']}): prova o commit, não "
                          f"o deploy")
        v, passo, motivo = veredito_idor(r)
        if v != "PROVA":
            erros.append(pre + f"recibo não sustenta corroborado: veredito {v} (passo {passo}: "
                         f"{motivo}); o achado fica lido")
        else:
            rota = _rota_sem_query(r["rota"])
            rotas_fonte = set()
            for m in _REQ_HTTP.finditer(fonte):
                rotas_fonte |= _formas_da_rota(m.group(2))
            if not (_formas_da_rota(rota) & rotas_fonte):
                erros.append(pre + f"'fonte' não cita a rota do recibo ({rota}); escreva a rota "
                             f"como no recibo, com {{id}}: {rota}; o recibo é de outra medição")
    else:
        if tipo == "requisicao":
            ops = ("SELECT",)
        else:
            ops = _OPS_ESCRITA if r["modo"] == "escrita" else ("SELECT",)
        presentes = {c["op"] for c in r["celulas"]}
        metodos = {OP_METODO[o] for o in presentes}
        tabelas = [t for t in _rc_tabelas(r) if _tabela_citada(t, fonte)]
        if tipo == "matriz_local" and r["host"] not in HOSTS_LOCAIS:
            ok_, motivo = False, f"fonte_tipo matriz_local com recibo de host não local ({r['host']})"
        else:
            ok_, motivo = sustenta_matriz(r, tabelas, ops, anon_basta=tipo == "requisicao")
        if not ok_:
            erros.append(pre + f"recibo da matriz não sustenta corroborado: {motivo}; o achado "
                         f"fica lido")
    for h in sorted({_host_da_fonte(m.group(2)) for m in _REQ_HTTP.finditer(fonte)} - {None}):
        if h != r["host"]:
            avisos.append(pre + f"'fonte' cita o host {_limpo(h, 80)}, mas o recibo é de "
                          f"{r['host']}: confira que o recibo é desta medição")
    # O controle da apikey e' a primeira linha que a matriz imprime: a fonte honesta o cita.
    controle = set()
    if r["tipo"] == "matriz_supabase":
        controle = {m.start() for m in _REQ_HTTP.finditer(fonte)
                    if _caminho_da_rota(m.group(2)).rstrip("/") == "/auth/v1/settings"}
    fora_da_matriz = set()
    if tipo == "requisicao" and r["tipo"] == "matriz_supabase":
        # O recibo da matriz prova que um papel leu linha de /rest/v1/<tabela>; rota do app
        # (GET /contacts/{id}) e' outra medicao, que so' o recibo de IDOR sustenta.
        for m in _REQ_HTTP.finditer(fonte):
            if m.start() in controle:
                continue
            mt = re.fullmatch(r"/rest/v1/([A-Za-z_][A-Za-z0-9_]*)",
                              _caminho_da_rota(m.group(2)).rstrip("/"))
            if not (mt and mt.group(1) in tabelas):
                fora_da_matriz.add(m.start())
        if fora_da_matriz:
            m = min((m for m in _REQ_HTTP.finditer(fonte) if m.start() in fora_da_matriz),
                    key=lambda m: m.start())
            erros.append(pre + f"'fonte' cita {m.group(1).upper()} "
                         f"{_limpo(_caminho_da_rota(m.group(2)), 80)}, rota que não é "
                         f"/rest/v1/<tabela do recibo>: recibo de matriz não sustenta alegação "
                         f"sobre rota do app; o achado fica lido")
    for m in _REQ_HTTP.finditer(fonte):
        if (m.start() not in fora_da_matriz and m.start() not in controle
                and m.group(1).upper() not in metodos):
            rota = _limpo(m.group(2).rstrip(".,:;)'\""), 80)
            avisos.append(pre + f"'fonte' cita {m.group(1).upper()} {rota}, que o recibo não "
                          f"registra (só {', '.join(sorted(metodos))})")
    return erros


_NOME_RECIBO = re.compile(r"[A-Za-z0-9._-]+", _A)
_DESTINO_A4 = ("recibo de medição descartada se apaga; medição que refuta vai em 'recibo' do "
               "achado lido")


def _recibo_citado(raiz, completo, rel, citados):
    """O arquivo e' o de algum 'recibo' de achado? Igualdade de caminho e, quando falha, o mesmo
    arquivo no disco (samefile): em filesystem sem caixa f2.json e F2.json sao um so'."""
    if os.path.normpath(rel) in citados:
        return True
    for k in citados:
        try:
            if os.path.samefile(completo, os.path.join(str(raiz), k)):
                return True
        except (OSError, ValueError):
            pass
    return False


def avisos_recibos_sem_achado(raiz, citados, avisos):
    """A4: .json regular (nao symlink) em recibos/ que nenhum achado cita. A medicao que nao
    subiu vai no achado; recibo antigo de achado que sumiu aparece aqui ate alguem apagar. O
    nome do arquivo e' do repo auditado: fora de [A-Za-z0-9._-] ele nao e' impresso."""
    pasta = _dentro_da_raiz(raiz, RECIBO_PASTA)
    if pasta is None or not pasta.is_dir() or (Path(raiz) / RECIBO_PASTA).is_symlink():
        return
    n = 0
    for dp, dirs, nomes in os.walk(str(pasta), followlinks=False):
        dirs.sort()
        for nome in sorted(nomes):
            completo = os.path.join(dp, nome)
            if not nome.endswith(".json") or os.path.islink(completo) \
                    or not os.path.isfile(completo):
                continue
            n += 1
            if n > RECIBO_A4_MAX:
                return
            rel = os.path.relpath(completo, str(raiz)).replace(os.sep, "/")
            if _recibo_citado(raiz, completo, rel, citados):
                continue
            r, erro = ler_recibo(completo)
            erros = erros_formato_recibo(r) if erro is None else []
            if erro is not None or erros:
                desc = "inválido"
                if any(x.startswith("recibo registra escrita") for x in erros):
                    desc = ("inválido: escrita em host não local; a escrita no ambiente do "
                            "cliente precisa ser reportada ao dono")
            elif r["tipo"] == "idor_diferencial":
                desc = f"veredito {veredito_idor(r)[0]}"
            else:
                desc = "matriz"
            if all(_NOME_RECIBO.fullmatch(p) for p in rel.split("/")):
                avisos.append(f"recibo sem achado: {rel} ({desc}); {_DESTINO_A4}")
            else:
                avisos.append(f"recibo sem achado: arquivo com nome fora de [A-Za-z0-9._-] em "
                              f"{RECIBO_PASTA} ({desc}); {_DESTINO_A4}")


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


COBERTURA_ESTADO = ("medido", "parcial", "nao_medido")
SUPERFICIE = ("rota-app-router", "pages-api", "server-action", "edge-function", "n8n-webhook")
_CATEGORIAS_DEN = ("A1", "A2", "A3", "A4", "A5", "A6")
_SHA40 = re.compile(r"[0-9a-fA-F]{40}")


def _inteiro(x):
    return isinstance(x, int) and not isinstance(x, bool) and x >= 0


def _cat_id(x):
    return str(x).strip().upper()


def _curto(x):
    r = repr(x)
    return r if len(r) <= 40 else r[:37] + "..."


def forma_denominador(den):
    """O que falta para 'denominador' ser a saida do denominador.py (lista vazia = bem formado).
    O campo vem do findings.json, dado nao confiavel: so' a forma e' conferida, e a unica
    mensagem que repete texto dele (os avisos) passa por _limpo. O gerador nao importa o script (e' copiado sozinho)."""
    if not isinstance(den, dict):
        return ["não é um objeto"]
    falta = []
    if den.get("versao") != 1 or isinstance(den.get("versao"), bool):
        falta.append("'versao' não é 1")
    commit = den.get("commit")
    if commit is not None and not (isinstance(commit, str) and _SHA40.fullmatch(commit)):
        falta.append("'commit' não é null nem sha de 40 hex")
    if not _inteiro(den.get("arquivos")):
        falta.append("'arquivos' não é inteiro maior ou igual a 0")
    cats = den.get("categorias")
    if not (isinstance(cats, dict) and all(_inteiro(cats.get(c)) for c in _CATEGORIAS_DEN)):
        falta.append("'categorias' sem A1 a A6 como inteiros")
    sup = den.get("superficie")
    if not (isinstance(sup, dict) and all(_inteiro(sup.get(k)) for k in SUPERFICIE)):
        falta.append("'superficie' sem os 5 tipos como inteiros")
    avs = den.get("avisos")
    if not (isinstance(avs, list) and all(isinstance(x, str) and len(x) <= 300
                                          and not _CONTROLE.search(x) for x in avs)):
        falta.append("'avisos' não é lista de texto de uma linha até 300 caracteres")
    return falta


def _commit_do_denominador(den, dados, raiz, avisos):
    """D8: o bloco herdado da auditoria anterior carrega o commit de meses atras. So' aviso:
    quem commita a auditoria antes do --gravar nao teria como obedecer."""
    bruto = dados.get("commit_auditado")
    aud = bruto.strip().lower() if isinstance(bruto, str) else ""
    if not _SHA.fullmatch(aud):
        return
    comm = den.get("commit")
    if comm is None:
        avisos.append("denominador contado fora de repositório git: não dá para saber de que "
                      "código ele é")
        return
    comm = comm.lower()
    if comm.startswith(aud) or aud.startswith(comm):
        return
    a12, b12 = comm[:12], aud[:12]
    if not raiz:
        avisos.append(f"denominador contado no commit {a12} e o commit_auditado é {b12}: sem "
                      f"--raiz a diferença não foi conferida")
        return
    saida = _git(raiz, "diff", "--name-only", "-z", "--relative", comm, aud)
    if saida is None:
        avisos.append(f"denominador contado no commit {a12}: o git não comparou com o commit "
                      f"auditado {b12}")
        return
    fora = [n for n in saida.split("\0") if n and not n.startswith(PASTA_AUDITORIA)]
    if fora:
        avisos.append(f"denominador contado no commit {a12}, e {len(fora)} arquivo(s) fora de "
                      f"{PASTA_AUDITORIA} diferem do commit auditado {b12} — rode o "
                      f"denominador.py --gravar de novo (bloco herdado da auditoria anterior "
                      f"não vale para esta)")


def erros_denominador(dados, raiz, avisos):
    """O zero que nao e' zero: categoria aplicavel sem o que varrer, cobertura sem as duas
    contagens e findings.json sem o numero que o denominador.py contou. Nunca traceback: o
    JSON e' do auditor."""
    erros = []
    den = dados.get("denominador")
    cobertura = dados.get("cobertura")
    if cobertura is None:
        cobertura = []
    if not isinstance(cobertura, list):
        erros.append("'cobertura' não é uma lista de linhas {categoria, estado, medido}")
        cobertura = []
    linhas = []
    for i, c in enumerate(cobertura):
        if not isinstance(c, dict):
            erros.append(f"cobertura[{i}]: não é um objeto {{categoria, estado, medido}}")
        else:
            linhas.append((i, c))
    por_cat = {}
    for a in dados.get("achados") or []:
        if isinstance(a, dict):
            por_cat[_cat_id(a.get("categoria"))] = True
    lista = dados.get("categorias")
    declaradas = {}
    for c in lista if isinstance(lista, list) else []:
        if isinstance(c, dict) and c.get("id") is not None:
            declaradas[_cat_id(c["id"])] = c
    for i, c in linhas:
        if c.get("estado") not in COBERTURA_ESTADO:
            erros.append(f"cobertura[{i}]: estado {_curto(c.get('estado'))} inválido (use: "
                         f"medido, parcial, nao_medido)")
        if _cat_id(c.get("categoria")) not in declaradas:
            erros.append(f"cobertura[{i}]: categoria {_curto(c.get('categoria'))} não está em "
                         f"categorias[]")
    com_linha = {_cat_id(c.get("categoria")) for _, c in linhas}
    for cid, cat in declaradas.items():
        if cat.get("aplicavel") is not False and cid not in com_linha:
            erros.append(f"categoria {_limpo(cid, 20)}: aplicável e sem linha em cobertura[] — declare "
                         f"medido, parcial ou nao_medido; calada, ela sai no PDF como 'nenhum "
                         f"achado'")
    for _, c in linhas:
        cid = _cat_id(c.get("categoria"))
        cidv = _limpo(cid, 20)
        tres = [k for k in ("lidos", "triados", "total") if k in c]
        if not tres:
            if cid == "A3" and c.get("estado") == "medido":
                erros.append("cobertura da A3 'medido' sem 'lidos', 'triados' e 'total' — a "
                             "regra de ferro pede as duas contagens somando o total")
            continue
        if len(tres) < 3 or not all(_inteiro(c[k]) for k in tres):
            erros.append(f"cobertura da {cidv}: 'lidos', 'triados' e 'total' vão juntos, como "
                         f"inteiros")
            continue
        soma = c["lidos"] + c["triados"]
        if soma > c["total"]:
            erros.append(f"cobertura da {cidv}: lidos {c['lidos']} + triados {c['triados']} "
                         f"passam do total {c['total']}")
        elif soma < c["total"] and c.get("estado") == "medido":
            erros.append(f"cobertura da {cidv}: lidos {c['lidos']} + triados {c['triados']} = "
                         f"{soma}, e o total declarado é {c['total']} — com item sem ler, o "
                         f"estado é parcial")
        if (cid == "A3" and c.get("estado") == "medido" and c["total"] == 0
                and "A3" not in por_cat):
            erros.append("cobertura da A3 'medido' com total 0 e sem achado: sem handler "
                         "nenhum a categoria não foi medida; use nao_medido ou parcial, "
                         "dizendo qual")
    if den is None:
        erros.append("findings.json sem 'denominador' — rode python3 -I "
                     "\"${CLAUDE_PLUGIN_ROOT}/skills/auditoria-seguranca/scripts/denominador.py\" "
                     "--root . --gravar docs/security-audit/findings.json: sem ele, zero achado "
                     "não se distingue de nada varrido")
        return erros
    falta = forma_denominador(den)
    if falta:
        erros.append("'denominador' não é a saída do denominador.py: " + "; ".join(falta))
        return erros
    for cid, cat in declaradas.items():
        if (cat.get("aplicavel") is not False and den["categorias"].get(cid) == 0
                and cid not in por_cat
                and any(c.get("estado") == "medido" and _cat_id(c.get("categoria")) == cid
                        for _, c in linhas)):
            erros.append(f"categoria {_limpo(cid, 20)}: cobertura 'medido' sem achado, e nenhum arquivo do "
                         f"repo entrou nos greps dela (denominador 0) — se a medição veio de "
                         f"outra via (banco vivo, ferramenta, leitura à mão), o estado é parcial "
                         f"dizendo qual; senão, nao_medido")
    sup = den["superficie"]
    piso = sum(sup[k] for k in SUPERFICIE)
    for _, c in linhas:
        if _cat_id(c.get("categoria")) == "A3" and _inteiro(c.get("total")) and c["total"] < piso:
            erros.append(f"cobertura da A3: total {c['total']} é menor que os {piso} itens que o "
                         f"denominador contou ({', '.join(f'{k} {sup[k]}' for k in SUPERFICIE)}) "
                         f"— o total é o universo: item do inventário que não é handler entra "
                         f"como triado, e função SQL exposta e ação de gateway somam por cima")
    _commit_do_denominador(den, dados, raiz, avisos)
    avisos.extend(f"denominador: {_limpo(x, 300)}" for x in den["avisos"])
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
    erros.extend(erros_denominador(dados, raiz, avisos))
    citados = {}   # recibo -> achado que o cita primeiro (o resto e' o aviso A4)
    if raiz and (Path(raiz) / RECIBO_PASTA).is_symlink():
        erros.append(f"{RECIBO_PASTA.rstrip('/')} é link simbólico: a pasta dos recibos tem de "
                     f"ser pasta de verdade dentro do repositório")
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
        erros.extend(erros_recibo(a, raiz, avisos, citados))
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
    if raiz:
        avisos_recibos_sem_achado(raiz, citados, avisos)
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
    ap.add_argument("findings", nargs="?", help="caminho do findings.json")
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
    ap.add_argument("--recibo", metavar="ARQUIVO",
                    help="recalcula o veredito de um recibo de medicao (docs/security-audit/"
                         "recibos/) e sai; exclusivo, nao le findings.json")
    args = ap.parse_args()
    if args.recibo is not None:
        if (args.findings or args.out or args.html_only or args.verificar or args.listar
                or args.raiz or args.anterior):
            ap.error("--recibo é exclusivo: não combina com findings, --out, --html-only, "
                     "--verificar, --listar, --raiz nem --anterior")
        raise SystemExit(saida_recibo(args.recibo))
    if not args.findings:
        ap.error("passe o findings.json ou --recibo <arquivo>")
    if not args.out and not args.verificar and not args.listar:
        ap.error("--out e' obrigatorio (ou rode so' com --verificar ou --listar)")

    # No --listar o arquivo e' o JSON antigo, que vem do repo auditado: erro limpo, sem traceback.
    try:
        dados = json.loads(Path(args.findings).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise SystemExit(f"não consegui ler {_limpo(args.findings, 200)}: {_limpo(exc, 200)}")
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
        idn = _limpo(ident if isinstance(ident, (str, int)) else repr(ident), 40)
        # Id vira chave de dicionario no --verificar e no par com a auditoria anterior.
        if ident is not None and not isinstance(ident, (str, int)):
            raise SystemExit(f"achado com 'id' {_limpo(repr(ident), 60)}: tem de ser texto ou número")
        ev = a.get("evidencia")
        if ev is not None and str(ev).strip().lower() not in EVIDENCIA:
            raise SystemExit(f"achado {idn}: evidencia invalida {_limpo(repr(ev), 60)} "
                             f"(use: {', '.join(EVIDENCIA)})")
        # Severidade e' comparada crua no veredito, na cor e no gate da contraevidencia:
        # "Alta" ou "alta " sairia do calculo sem aviso. Enum exato, como o schema escreve.
        sev = a.get("severidade")
        if sev is not None and sev not in SEV:
            raise SystemExit(f"achado {idn}: severidade invalida {_limpo(repr(sev), 60)} "
                             f"(use, sem acento e minuscula: {', '.join(SEV)})")
        st = a.get("status")
        if st is not None and str(st).strip().lower() not in STATUS_ROTULO:
            raise SystemExit(f"achado {idn}: status invalido {_limpo(repr(st), 60)} "
                             f"(use: {', '.join(STATUS_ROTULO)})")
        # Sem isso a secao "A validar" sai vazia e o falso positivo vira opiniao.
        st = status_achado(a)
        if st == "a_validar" and not str(a.get("bloqueio", "")).strip():
            raise SystemExit(f"achado {idn}: a_validar exige 'bloqueio' (o fato exato que falta)")
        if st in STATUS_COM_MOTIVO and not str(a.get("motivo", "")).strip():
            raise SystemExit(f"achado {idn}: status {st} exige 'motivo'")
        # Sem isso o PDF sai com control ID inventado etiquetado num achado provado;
        # o --verificar e' opcional, esta checagem nao pode ser.
        comp_erros = erros_compliance(a) + erros_campos_juiz(a)
        if comp_erros:
            raise SystemExit("\n".join(_limpo(x, 300) for x in comp_erros))

    anterior = carregar_anterior(args.anterior, dados) if args.anterior else None
    if args.verificar:
        raiz = Path(args.raiz).resolve() if args.raiz else None
        if raiz and not raiz.is_dir():
            raise SystemExit(f"--raiz nao e' um diretorio: {raiz}")
        avisos = []
        problemas = verificar(dados, raiz, avisos, anterior, args.findings)
        # Texto do alvo dentro de uma mensagem nunca abre linha nova nem muda o terminal.
        for x in avisos:
            print(f"AVISO: {_limpo(x, 1500)}", file=sys.stderr)
        for x in problemas:
            print(f"VERIFICAR: {_limpo(x, 1500)}", file=sys.stderr)
        if problemas:
            raise SystemExit(f"{len(problemas)} problema(s) no findings.json - corrija antes de gerar.")
        if raiz:
            print(f"Verificacao: ok - arquivo, linhas e trecho conferidos contra {raiz}.")
        else:
            nao_abertos = sum(1 for a in achados if a.get("recibo") is not None)
            print("Verificacao: referencias ok. Codigo NAO conferido (passe --raiz <repo>)."
                  + (f" Recibos NAO abertos: {nao_abertos}." if nao_abertos else ""))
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
    print(f"Veredito: {gate} — {_limpo(motivo, 300)}")
    pendentes = sum(1 for a in dados.get("achados", []) if status_achado(a) == "a_validar")
    if pendentes:
        print(f"A validar: {pendentes} hipotese(s) bloqueada(s) por fato fora do codigo.")
    if redacoes[0]:
        print(f"Redacao: {redacoes[0]} segredo(s) mascarado(s) no relatorio.")
    sem_medida = [_limpo(f.get("nome", "?"), 40) for f in dados.get("ferramentas", [])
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
