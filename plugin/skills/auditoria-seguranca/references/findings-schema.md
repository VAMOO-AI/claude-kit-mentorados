# Schema do `findings.json`

Entrada única do `scripts/gerar-relatorio.py`. Todo número do PDF (resumo,
rosca, barras) é derivado daqui — não existe contagem escrita à mão.

Obrigatórios: `projeto`, `data`, `categorias`. O resto é opcional e some do PDF
quando ausente (seção vazia sai com aviso explícito, nunca em silêncio).

```jsonc
{
  "projeto": "acme-crm",
  "data": "01/09/2026",
  "commit_auditado": "9b1d4e7a2c5f8036b1d4e7a2c5f80369b1d4e7a2",
  "versao_kit": "0.119.0",
  "escopo": ["src/", "api/routes/", "docker-compose.yml"],
  "stack": { "Linguagem": "TypeScript (Node 20)", "ORM": "Prisma 5", "Auth": "JWT próprio" },
  "nota_metodologica": "Como cada categoria foi mapeada para esta stack.",
  "resumo": "Uma ou duas frases: o que foi percorrido e onde o risco se concentra.",
  "auditoria_anterior": { "data": "01/06/2026", "arquivo": "docs/security-audit/findings.json@abc123",
                          "nota": "3 achados reverificados no código atual; F2 corrigido, F4 ainda aberto." },

  "categorias": [
    { "id": "A1", "nome": "Isolamento de inquilino", "aplicavel": true,
      "nota": "O projeto não usa RLS; o isolamento é filtro manual por organizationId." },
    { "id": "A5", "nome": "Inputs sem tratamento (XSS)", "aplicavel": false,
      "nota": "Projeto sem frontend e sem HTML gerado no servidor." },
    { "id": "A6", "nome": "Agente de IA com ferramentas", "aplicavel": false,
      "nota": "Nenhum LLM decide ação neste projeto." }
  ],

  "ferramentas": [
    { "nome": "gitleaks", "versao": "8.18.4", "estado": "executado",
      "escopo": "HEAD + 412 commits" },
    { "nome": "trivy", "versao": "—", "estado": "nao_instalado",
      "nota": "imagem do projeto não foi varrida" }
  ],

  "denominador": { "versao": 1, "commit": "9b1d…", "arquivos": 412, "categorias": {"A1": 96, …}, "superficie": {"pages-api": 0, …}, "avisos": [] },
  "cobertura": [
    { "categoria": "A3", "estado": "medido", "lidos": 34, "triados": 0, "total": 34,
      "medido": "34/34 handlers percorridos, não amostra" }
  ],

  "pontos_fortes": [
    { "categoria": "A3", "titulo": "Router de faturas valida posse em todos os handlers",
      "descricao": "Os 7 handlers cruzam id com organizationId.",
      "evidencia": "api/routes/invoices.ts:22,48,71,95,118,140,166" }
  ],

  "pontos_fracos": [
    { "titulo": "O isolamento depende de disciplina, não de mecanismo",
      "descricao": "Sem RLS nem middleware: cada query precisa lembrar do filtro." }
  ],

  "hardening": [
    { "titulo": "Cookie de sessão sem SameSite explícito",
      "descricao": "Camada B ausente com a camada A funcionando: não é achado, não pesa no veredito.",
      "arquivo": "api/plugins/session.ts:18" }
  ],

  "achados": [
    { "id": "F1", "categoria": "A1", "severidade": "critica",
      "evidencia": "lido", "confianca": 0.85,
      "fonte": "leitura de api/routes/reports.ts:88-96 e do middleware de auth",
      "status": "aberto",
      "desde": "01/06/2026",
      "titulo": "Relatório de vendas agrega todas as organizações",
      "arquivo": "api/routes/reports.ts", "linhas": "88-96",
      "caminho": [
        { "tipo": "entrada",    "arquivo": "api/routes/reports.ts", "linha": "80",
          "descricao": "GET /reports/sales aberto a qualquer usuário autenticado" },
        { "tipo": "propagacao", "arquivo": "api/plugins/auth.ts",   "linha": "31",
          "descricao": "requireAuth valida assinatura; não carrega a organização" },
        { "tipo": "sink",       "arquivo": "api/routes/reports.ts", "linha": "91",
          "descricao": "groupBy sem organizationId no where" }
      ],
      "trecho": "where: { createdAt: { gte: from, lte: to } },   // sem organizationId",
      "por_que": "Por que é explorável, em uma frase concreta.",
      "impacto": "O que o atacante consegue.",
      "condicoes": [
        { "tipo": "autenticacao", "descricao": "conta válida de qualquer plano" }
      ],
      "correcao": "O fix, específico o bastante para virar PR.",
      "contraevidencia": "requireAuth carrega req.user.orgId, o que sugeriria filtro global. Não derruba: nenhuma extensão do Prisma injeta o orgId e esta query não o lê.",
      "muda_severidade_se": ["Cai para alta se o endpoint exigir papel de admin da plataforma."],
      "cwe": "CWE-863" },

    { "id": "F2", "categoria": "A3", "severidade": "critica",
      "evidencia": "corroborado", "confianca": 0.95,
      "fonte_tipo": "requisicao",
      "recibo": "docs/security-audit/recibos/F2.json",
      "fonte": "GET /contacts/{id} como usuário B (tenant 2): próprio 200 412 bytes; vítima (tenant 1) 200 398 bytes, mesma forma do próprio, cita o id dela, sha diferente; id inexistente 404, outra forma",
      "titulo": "Contato de outra organização alcançável pelo id",
      "arquivo": "api/routes/contacts.ts", "linhas": "142-149",
      "por_que": "...", "impacto": "...", "correcao": "...",
      "contraevidencia": "Os IDs são UUID v4, difíceis de adivinhar. Não derruba: a listagem compartilhada expõe UUID de outra organização." },

    { "id": "F5", "categoria": "A4", "severidade": "alta",
      "status": "corrigido", "evidencia": "lido",
      "motivo": "Default removido e boot validado em api/config.ts:14 (PR #41, commit 3f9c2ab).",
      "titulo": "JWT_SECRET com default público",
      "arquivo": "docker-compose.yml", "linhas": "31" },

    { "id": "F7", "categoria": "A2", "severidade": "critica",
      "status": "a_validar", "evidencia": "lido",
      "titulo": "CORS reflete qualquer Origin com credentials — se o proxy não sobrescrever",
      "arquivo": "api/plugins/cors.ts", "linhas": "9-14",
      "por_que": "A hipótese, com o caminho no código.",
      "bloqueio": "O nginx de produção não está no repositório e pode reescrever o header.",
      "plano_validacao": {
        "local": "Subir com docker-compose e fazer fetch com credentials de origem dummy.",
        "dono":  "Abrir a config do nginx e conferir add_header Access-Control-Allow-Origin." } },

    { "id": "F8", "categoria": "A3", "severidade": "alta",
      "status": "falso_positivo", "evidencia": "lido",
      "motivo": "Juiz independente em 19/09: o middleware tenantScope (api/plugins/tenant.ts:12) injeta organizationId em todo delete. Fica registrado para a próxima auditoria não repetir.",
      "titulo": "DELETE /invoices/:id sem posse",
      "arquivo": "api/routes/invoices.ts", "linhas": "140" }
  ],

  "recomendacoes": [
    { "prioridade": "P1", "texto": "Fechar os dois furos de isolamento", "achados": ["F1", "F2"] }
  ],

  "issues": [
    { "titulo": "Relatório de vendas agrega dados de todas as organizações",
      "severidade": "critica", "achados": ["F1"],
      "problema": "...", "impacto": "...", "correcao": "...",
      "criterios_aceite": ["A query filtra por organizationId",
                           "Teste com dois tenants prova o isolamento",
                           "O teste falha no commit anterior ao fix"] }
  ]
}
```

## Regras dos campos

- **`severidade`**: `critica` · `alta` · `media` · `baixa` · `informativa`. Sem
  acento e sem maiúscula, exatamente assim: `"Alta"` ou `"alta "` **aborta** o
  gerador, porque o veredito compara o valor cru. **Âncoras**, para a nota não
  sair do que o achado parece:

  | nível | o que precisa estar demonstrado |
  |---|---|
  | `critica` | ator **não autenticado** ganha execução de código, o banco inteiro ou qualquer conta |
  | `alta` | derrota **por completo** um controle explícito com consequência real: bypass de auth, leitura ou escrita cross-tenant, XSS armazenado que atinge outros usuários, execução autenticada |
  | `media` | violação real de fronteira com raio pequeno, pré-condição incomum ou recurso restrito |
  | `baixa` | disclosure de interno não secreto, ou efeito que exige esforço sustentado por ganho mínimo |
  | `informativa` | observação confirmada de impacto mínimo, útil como pré-requisito de outro achado |

  `alta` ou `media`: o resultado demonstrado **derrota** o controle ou só o
  **enfraquece**? **A severidade nunca passa do impacto demonstrado**: se você não
  consegue escrever o dano concreto em `impacto`, a nota é menor do que parece.
- **`evidencia`**: como o achado foi obtido. Default `padrao` (quem não declarou
  não confirmou).

  | valor | significa | confiança base | teto |
  |---|---|---|---|
  | `padrao` | grep/ferramenta casou, ninguém abriu o arquivo | 0,45 | **0,60** |
  | `lido` | arquivo aberto, caminho conferido linha a linha | 0,70 | 0,85 |
  | `corroborado` | segunda fonte **independente** confirma (outra ferramenta, ou requisição real) | 0,90 | 1,00 |

- **`confianca`**: 0,0–1,0, opcional. **O teto do nível de evidência sempre vence**
  a declaração: `padrao` com `"confianca": 0.95` sai 0,60 no relatório.
- **`corroborado` não é autodeclaração.** Só marque com uma segunda fonte que
  exista fora da sua leitura, nomeada em `fonte` (uma frase de onde veio a
  evidência; obrigatória em `corroborado`, útil sempre). Um modelo dizendo
  "confirmei" continua sendo fonte única.
- **`fonte_tipo`**: obrigatório em `corroborado`, exatamente um destes valores;
  o `--verificar` confere a `fonte` contra o tipo:

  | valor | segunda fonte | o que o `--verificar` cobra da `fonte` |
  |---|---|---|
  | `requisicao` | requisição real de leitura | verbo HTTP seguido de rota (`GET /api/pedidos/{id} ...`, maiúscula ou minúscula, com algo depois da barra) **e** o resultado: um status HTTP de 3 dígitos ou a contagem em `linhas` ou `bytes` |
  | `matriz_local` | matriz contra as migrations, em ambiente local | a palavra `matriz` |
  | `personificacao` | papel personificado em transação read only | o papel: `anon`, `authenticated`, `service_role`, `papel <nome>`, `role <nome>` ou `como <papel>` |
  | `ferramenta` | outra ferramenta apontou o mesmo ponto | o nome de uma ferramenta de `ferramentas[]` com `estado: executado` |
  | `log` | log do sistema mostra o caminho acontecendo | de onde veio: a palavra `log` ou o caminho do arquivo |

  `personificacao` e `log` com verbo HTTP e rota na `fonte` reprovam: é `requisicao`.
  Em `ferramenta`, a comparação usa a primeira palavra do `nome` (`gitleaks
  8.18.4` casa com `gitleaks`) e **não conta** a entrada que é a leitura do
  próprio auditor: nome com a palavra `leitura`, `releitura`, `grep`, `rg`,
  `ripgrep`, `revisão`, `review`, `inspeção`, `manual` ou `análise` em qualquer
  posição (`git grep`, `code review`; `semgrep` é outra palavra e conta). Ela
  fica em `ferramentas[]` como registro, mas não é segunda fonte.

  `fonte` de **qualquer tipo** que cita `DELETE`, `PUT` ou `PATCH` sem dizer que
  o host é local (`localhost`, `127.0.0.1`, `[::1]`, `0.0.0.0` ou a palavra
  "local") sai como **aviso**: ler pode, escrever nunca em produção. "local" não
  cala o aviso se a mesma frase cita `produção` ou `prod`. `POST` entra só nas
  rotas que escrevem (`/auth/v1/admin`, `/storage/v1` e `/rest/v1/<tabela>` fora
  de `/rpc/`); fora delas pode ser RPC de leitura.
- **`recibo`**: caminho relativo, em `docs/security-audit/recibos/`, de um `.json` que
  `sonda-idor.py` ou `matriz-supabase.sh --recibo` gravam. `requisicao` corroborada sem ele
  reprova; com `--raiz`, o gerador abre o recibo, recalcula e só aceita IDOR com veredito
  `PROVA`, ou matriz com dois papéis medidos e um lendo linha (ou anon lendo linha, com o
  controle da apikey ok); a linha do admin é controle e não conta. Matriz sustenta só
  `/rest/v1/<tabela>`, nunca rota do app. Aviso: `matriz_local` sem recibo, recibo em achado de outro tipo
  (com `NAO_PROVA`, o juiz precisa vê-lo), requisição que a `fonte` cita e o recibo não
  registra, e recibo na pasta que nenhum achado cita. Sem `--raiz` ele não é aberto.
- **`status`**: `aberto` (default) · `corrigido` · `falso_positivo` ·
  `risco_aceito` · `aceito_por_design` · `a_validar`. Todos menos `aberto` saem
  do cálculo do veredito e aparecem com selo. Valor desconhecido em `evidencia`
  ou `status` **aborta** o gerador em vez de virar default em silêncio.
- **`motivo`**: obrigatório em `corrigido`, `falso_positivo`, `risco_aceito` e
  `aceito_por_design` (o gerador aborta sem ele): quem tirou do veredito, por quê
  e quando. O falso positivo **fica no JSON** para a auditoria seguinte não
  repetir a discussão. Em `corrigido`, o motivo cita **onde está o fix**: um
  `arquivo:linha` (também `arquivo#L14` e `arquivo linha 14`), um commit (sha de 7
  ou mais hex, com letra e dígito, ou precedido de "commit") ou um PR (`#123`,
  `PR 41`, `MR !12`, ou a URL do PR, do MR ou do commit). Fix que apagou o
  arquivo: cite o commit ou o PR (`git log --diff-filter=D -1 -- <arquivo>` mostra
  o commit). Nome sem extensão nem barra só vale como arquivo se existe na raiz
  (sem `--raiz`: `Dockerfile`, `Makefile`, `Procfile`). O `--verificar` reprova o
  motivo sem nenhum dos três e, com `--raiz`, confere que o `arquivo:linha` existe
  dentro do repositório e, se a raiz é git, que o sha existe nele. Arquivo ou sha
  inexistente só reprova quando é o único lastro do motivo; ao lado de um que
  confere, vira aviso. Arquivo fora da raiz e linha além do fim do arquivo
  reprovam sempre. O `corrigido` carrega `arquivo`, `linhas` e `trecho` **de
  quando foi achado**: o `--verificar --raiz` não os confere contra o código de
  hoje (só recusa caminho fora da raiz). O lastro é o `motivo`.
- **`a_validar`**: hipótese com caminho real no código cuja confirmação depende
  de um fato que o repositório **não mostra** (header do proxy, config do
  provedor, policy do deploy, comportamento do browser). É achado **bloqueado**,
  não achado com confiança baixa. Exige `bloqueio` (o fato exato que falta) e
  `plano_validacao` com pelo menos um de `local` (fixture ou serviço local com
  tenant dummy) ou `dono` (o que o dono do deploy abre e confere). Sai da rosca,
  das barras e da tabela; ganha seção própria, sem severidade. A `severidade`
  declarada é **potencial**: só serve para uma crítica pendente nunca sair
  `LIBERADO`. Nunca escreva ali instrução para testar contra produção.
- **`caminho[]`** (opcional, recomendado em A1/A3): a trilha `entrada` →
  `propagacao`* → `sink`, cada passo com `arquivo`, `linha` e `descricao`. A
  entrada é de **menor confiança** de verdade (rota, mensagem, arquivo recebido);
  o sink é a query, o `innerHTML`, o `exec`. O `--verificar` recusa caminho que
  não começa em `entrada` ou não termina em `sink`.
- **`condicoes`**: texto livre é aceito; a forma tipada é uma lista de
  `{ "tipo", "descricao" }` com `tipo` em `autenticacao` · `papel` · `interacao`
  · `configuracao` · `rede` · `dependencia` · `estado` · `tempo`. Evita a issue
  devolvida como "não reproduz".
- **`compliance`** (opcional): lista de `"FRAMEWORK:CONTROLE"` para etiquetar o
  achado nos controles de compliance (`["OWASP:A01:2025", "OWASP-API:API7:2023"]`).
  Omitido, o achado herda o **default da categoria** e o PDF imprime a seção
  "Rastreabilidade de compliance". Declare quando o subtipo pede precisão (SSRF,
  chave de assinatura, deputado confuso) ou o dado alcançado é pessoal
  (`LGPD:Art.46`). O campo **substitui** o default, não soma. Frameworks aceitos:
  `OWASP` (Top 10:2025) · `OWASP-API` · `OWASP-LLM` · `ISO27001` · `NIST-CSF` ·
  `SOC2` · `PCI-DSS` · `LGPD`. Prefixo fora da lista, controle fora do formato da
  norma vigente (ex.: `OWASP:A03:2021`) ou valor que não é lista **abortam** o
  gerador, com ou sem `--verificar`. Mapa e formatos em
  `references/compliance-map.md`. Não altera severidade nem veredito.
- **`contraevidencia`** (texto): a evidência mais forte **contra** o achado e
  por que ela não o derruba (o guard que parecia cobrir a rota, o middleware que
  parecia injetar o tenant, a policy que parecia fechar a tabela). É o registro
  do contraditório: o juiz da Fase 5 confere esse campo. **Obrigatória para o
  `--verificar`** em achado `alta` ou `critica`, acionável (status `aberto`), com
  evidência `lido` ou `corroborado`: ausente, vazia ou só com espaço, o
  `--verificar` falha dizendo o que escrever. Em `padrao` ninguém abriu o arquivo
  ainda, e nas severidades menores o campo é opcional. Valor vazio de sentido
  (`"nenhuma"`, `"n/a"`, `"-"`) ou com menos de 15 caracteres também reprova: se
  nada pesa contra, diga o que você procurou e não achou.
- **`muda_severidade_se`** (lista de frases, opcional): as condições que
  subiriam ou baixariam a nota (`"Cai para média se existir soft delete com
  restauração pelo dono"`, `"Sobe para crítica se produção roda com o
  default"`). Valor que não é lista de texto aborta o gerador.
- **`cwe`** (opcional): `"CWE-<número>"` ou lista deles (`["CWE-798",
  "CWE-1188"]`). Sai no achado, na linha **Classificação** junto dos controles de
  compliance, e na issue. O gerador confere só o formato, não o catálogo: valor
  fora de `CWE-<número>` (`"cwe-79"`, `"CWE-XSS"`, lista vazia) **aborta**, com ou
  sem `--verificar`, como no `compliance`. Como ele, é etiqueta: não muda
  severidade nem veredito.
- **`commit_auditado`** e **`versao_kit`** (topo do JSON): o sha do HEAD do repo
  auditado no momento da leitura (`git rev-parse HEAD`, 7 a 40 hex) e a versão do
  plugin que rodou a auditoria (`version` de
  `${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json`). Dizem que código e que
  régua o relatório descreve. **Obrigatórios para o `--verificar`**; a geração
  continua aceitando JSON antigo sem os dois. Saem na capa do PDF.
- **`denominador`** (topo): o que o `denominador.py --gravar` contou, não se escreve
  à mão. Falta reprova o `--verificar`; commit diferente do `commit_auditado` avisa.
- **`cobertura[]`**: `estado` é `medido`, `nao_medido` (nada varrido) ou `parcial`
  (parte, dizendo qual). `lidos` + `triados` = `total`, juntos, obrigatórios na A3
  `medido`, que com `total` 0 e sem achado reprova. O `total` é o universo e não fica abaixo do que o script contou; item do
  inventário que não é handler conta como triado. Toda categoria aplicável tem linha.
- **`data`** (`dd/mm/aaaa`) (topo do JSON): a data da auditoria, sempre neste
  formato. O `--verificar` reprova qualquer outro (`2026-09-01`, `1 de setembro
  de 2026`), com ou sem `--anterior`: a auditoria seguinte confere contra ela a
  idade dos achados e o `revisto_em`. Campo inválido (`data`, `desde`, `status`)
  num arquivo antigo se corrige na cópia passada em `--anterior`, não no
  histórico do repositório.
- **`desde`** (`dd/mm/aaaa`): data da auditoria em que o achado apareceu pela
  primeira vez, quando carregado de um `findings.json` anterior. Achado que era
  `aberto` ou `a_validar` na anterior e segue `aberto` ou `a_validar` **tem de**
  trazer `desde`, nunca mais novo que o do antigo (sem `desde` no antigo, vale a
  `data` daquela auditoria) e nunca posterior à `data` da auditoria atual: a idade
  não recomeça a cada rodada.
- **`revisto_em`** (`dd/mm/aaaa`): em **todo achado vindo da auditoria anterior**
  que está em `risco_aceito`, `aceito_por_design` ou `falso_positivo`, a `data`
  da auditoria atual, inclusive no que era aberto e virou aceite ou descarte
  agora. Registra que a decisão releu o código de hoje, não foi copiada. Ausente
  ou diferente da `data` atual, é erro; presente, tem de ser data válida, em
  qualquer achado.
- **`hardening[]`**: melhoria de defesa em profundidade **sem violação de
  fronteira alcançável hoje** (cookie sem `SameSite` numa API que usa header,
  rate limit ausente onde não há oráculo). Seção própria, fora do veredito e das
  issues de segurança: vai aqui o que não é achado, em vez de inflar `achados[]`
  com `baixa`.
- **`auditoria_anterior`**: quando existe `findings.json` de uma rodada passada,
  `data`, `arquivo` (com o ref do commit) e `nota` dizendo quantos achados foram
  reverificados e o destino de cada um. Sem o campo e sem `--anterior`, a capa
  diz que é a primeira auditoria registrada. Declarou o campo, o `--verificar`
  exige `--anterior <findings.json antigo>` (extraído antes de a rodada
  sobrescrever o arquivo) e confere o destino de cada achado antigo. Passou
  `--anterior`, o campo é obrigatório e a `data` dele tem de ser a do arquivo
  antigo (na capa sai a do arquivo). Mesmo sem declarar: com `--raiz`, se o
  `commit_auditado` já tinha o `findings.json` (no mesmo caminho do atual dentro
  do repo ou, fora dele, em `docs/security-audit/findings.json`), rodar sem
  `--anterior` é erro.
- **Pareamento antigo → novo** (`--anterior`): cada achado antigo casa com um do
  atual **primeiro pelo `id`**, que só fecha o par se a `categoria` é a mesma e o
  `arquivo` ou o `titulo` normalizado também. `id` antigo em achado de outro
  conteúdo é erro próprio ("id reutilizado"). Não casando pelo `id`, vale a
  **impressão**: `categoria` + `arquivo` + `titulo` normalizado (minúsculas, sem
  acento, espaços colapsados), entre os atuais ainda sem par. Cada atual fecha
  par com um antigo só. Renumerar não quebra o par; renomear o arquivo quebra, e
  o antigo sai como "sumiu sem destino", de propósito: falha para o lado que pede
  decisão. Mantenha o `id` antigo, ou `arquivo` e `titulo`, para o par fechar.
- **Redação de segredo**: o gerador mascara **todo campo de texto** do relatório,
  não só o `trecho`: os de `achados[]` e `issues[]` (título, `por_que`, `motivo`,
  `fonte`, `bloqueio`, `condicoes`, `plano_validacao`, `caminho`,
  `contraevidencia`, `muda_severidade_se`, `criterios_aceite`, o `markdown` da
  issue e o resto) e os das listas livres: `pontos_fortes[]` (inclusive a
  `evidencia`, que ali é texto), `pontos_fracos[]`, `hardening[]` (string solta ou
  objeto) e o `texto` de `recomendacoes[]`. Ficam de fora só os campos que o
  `--verificar` e o cálculo leem (`id`, `arquivo`, `linhas`, `categoria`,
  `severidade`, `status`, `cwe`, os `achados` citados e afins). Os formatos são os
  da lista `pads` da Fase 6 do `SKILL.md`, a fonte única: chaves e tokens saem com
  o tipo num rótulo, mais a senha em URL, o default `${var:-valor}`/`${var-valor}`
  (4 caracteres + `…` acima de 12, só `…` até 12) e a atribuição a chave de senha
  ou segredo, com ou sem aspas. Referência (`req.body.password`,
  `process.env.TOKEN`, `${OUTRA}`, `${A:-${B}}`) fica intacta. Duas paridades
  travam as pontas: `pads` → gerador (`tests/test-auditoria-relatorio.sh`, caso
  12d) e gerador → Fase 6 (`tests/test-auditoria-a4-mascara.sh`).
- **`redacao: false`**: desliga a máscara naquele `trecho`, e só no trecho do
  PDF. Use só quando o valor literal **é** a evidência. A issue e todos os demais
  campos acima saem sempre mascarados, sem escotilha.
- **`ferramentas[]`**: o que rodou e o que não rodou. `estado` é `executado` ·
  `nao_aplicavel` · `nao_instalado` · `falhou`. Os dois últimos imprimem um aviso
  de superfície não medida: ausência de achado onde nada rodou não é evidência.

## Veredito

Derivado, nunca escrito à mão. Sai na capa e abre o resumo executivo:

| Condição (achado acionável) | Veredito |
|---|---|
| `critica` com confiança ≥ 0,50 | **BLOQUEADO** |
| `alta` `corroborado`, ou confiança ≥ 0,70 | **BLOQUEADO** |
| `critica` com confiança < 0,50 | **REVISAR** |
| `alta` restante, ou qualquer `media` | **REVISAR** |
| `a_validar` com severidade potencial `critica` | **REVISAR** (nunca bloqueia, nunca libera) |
| só `baixa`/`informativa`, ou nada acionável | **LIBERADO** |

Crítica não confirmada nunca sai LIBERADO: confiança baixa é motivo para ir
confirmar. O mesmo vale para a crítica bloqueada por fato externo.
- **`aplicavel: false`** imprime a categoria com o motivo em vez de "nenhum
  achado". Use sempre que a stack não tiver a superfície; nunca deixe a
  categoria de fora do array.
- **`trecho`**: copiado do arquivo, com quebras de linha reais (`\n` no JSON).
  Não reescreva o código de memória.
- **`issues[].achados`** referencia `achados[].id`: o gerador monta a seção de
  evidência com o trecho de cada achado citado. Achado sem issue é decisão
  consciente (trivial ou já agrupado).
- **Quebra de linha na issue montada:** título, `problema`, `impacto`,
  `correcao`, `criterios_aceite`, `contraevidencia` e `muda_severidade_se` saem
  numa linha só, com marcador de bloco no começo escapado (heading, citação,
  item de lista, `<` de bloco HTML e cerca de `~~~` ou de três crases): uma
  quebra no meio do texto abria um `## Critérios de aceite` falso ou um `- [x]`
  marcado, e um `<!--` ou `~~~ts` no começo engolia o resto da issue. Entidade
  numérica (`&#x202E;`) sai com o `&` escapado. O `trecho` mantém as quebras
  dentro da cerca de código, que sai com uma crase a mais que a maior sequência
  de crases do trecho. O `arquivo:linhas` e a severidade saem em código inline
  com a mesma conta.
- **Caractere invisível:** zero-width e bidi (U+200B a U+200F, U+202A a U+202E,
  U+2060 a U+2069, U+FEFF, U+061C), hífen suave (U+00AD), juntor de grafema
  (U+034F), separador mongol (U+180E), preenchedores hangul (U+115F, U+1160,
  U+3164, U+FFA0) e o bloco de tags (U+E0000 a U+E007F) saem de todo texto antes
  de ir para o HTML, o PDF e a issue. Os seletores de variação (U+FE00 a U+FE0F)
  ficam (emoji). No `--verificar` viram aviso com o achado e o campo, e o trecho
  continua batendo com o arquivo que os tem. Invisível no código auditado é
  candidato a achado (Trojan Source): olhe a linha (sem `linhas` no achado, o
  aviso vale para o arquivo inteiro).
- **`issues[].markdown`** (opcional) sobrescreve a montagem automática. Passa
  pela máscara de segredo, sem escotilha: não há `redacao: false` aqui.
- **Cuidado com o nome repetido:** em `achados[]`, `evidencia` é o **nível**
  (`padrao`/`lido`/`corroborado`); em `pontos_fortes[]`, é texto livre
  (`api/routes/invoices.ts:22,48`).
- **Agrupe achados do mesmo tema numa issue só** (ex.: todos os defaults de
  segredo do compose) para não gerar spam de issues.

## Rodar

```bash
python3 gerar-relatorio.py findings.json --verificar --raiz .    # antes de gerar: falha alto
python3 gerar-relatorio.py findings.json --out docs/security-audit/relatorio-auditoria-seguranca.pdf
python3 gerar-relatorio.py findings.json --out ... --html-only   # itera layout sem abrir o Chrome
# com auditoria anterior: o antigo entra nos dois, e --listar mostra o que ele tinha
python3 gerar-relatorio.py antigo.json --listar
python3 gerar-relatorio.py findings.json --verificar --raiz . --anterior antigo.json
python3 gerar-relatorio.py findings.json --anterior antigo.json --out docs/security-audit/relatorio-auditoria-seguranca.pdf
```

O `--verificar` cobra o que os campos acima prometem: `arquivo` existe **dentro
da raiz** (caminho absoluto, com `..` ou por symlink que sai dela é recusado, no
achado e em cada passo do `caminho`; use o caminho relativo à raiz), `linhas`
cabem nele, cada linha do `trecho` está lá (anotação `// ...` no fim da linha é
tolerada; código reescrito de memória não é), e toda issue ou recomendação cita
achado que existe. Sem `--raiz` ele confere só as referências e imprime que o
código **não** foi conferido: não deixe essa linha passar.

Memória entre auditorias, também no `--verificar`. As regras de `commit_auditado`,
`versao_kit`, `data`, `desde`, `revisto_em`, `auditoria_anterior` e do pareamento
estão nos campos acima, e quebrar qualquer uma é erro. Além delas, é erro:

- com `--raiz` num repositório git, `commit_auditado` que não existe nele ou que
  é nome de branch ou tag;
- com `--anterior`: auditoria antiga sem `data` em `dd/mm/aaaa` ou datada depois
  da atual; `desde` inválido no antigo; achado antigo sem par no JSON atual, em
  qualquer status ("sumiu sem destino"); o próprio `findings.json` atual passado
  como antigo; arquivo antigo sem a lista `achados`, com achado que não é objeto,
  com `id` que não é texto nem número ou com `status` fora do enum.

Com `--anterior` na geração, o PDF traz o quadro "Desde a auditoria anterior"
(novos, persistem, corrigidos, reclassificados), o aviso de quantos achados
antigos seguem abertos ou a validar com a idade do mais velho, a idade em dias ao
lado do `desde` e, se sobrar antigo sem par, o aviso com os ids. *Persistem* é
aberto ou a validar antes e agora; *reclassificados* é aberto ou a validar antes
que virou `falso_positivo`, `risco_aceito` ou `aceito_por_design`. A idade conta
até a `data` da auditoria, não até a geração do PDF.

O `--listar` (Fase 0) imprime o JSON antigo, um achado por linha, com segredo
mascarado, sem caractere de controle e sem `|` dentro do campo; status, severidade
ou data fora do formato saem como `?`.

Linha `AVISO:` não reprova, e pede leitura: caractere invisível em campo ou no
código citado, requisição de escrita sem host local numa `fonte`, arquivo ou
commit citado no `motivo` de um corrigido que não confere ao lado de outro que
confere, arquivo fora de `docs/security-audit/` diferente do `commit_auditado`
na árvore de trabalho (com a contagem; entram commit posterior, alteração sem
commit e arquivo não rastreado; HEAD diferente sozinho é normal), "clone raso",
quando o commit não está no clone raso, e "commit não conferido", quando a
`--raiz` não é repositório git ou o git não rodou.

Requisitos: Python 3.9+ (só stdlib) e um Chromium instalado (Chrome, Chromium,
Brave ou Edge — a busca cobre macOS e Linux). `pdfinfo`/`pdftoppm` (poppler) são
opcionais e servem à verificação; sem eles o script avisa que o número de
páginas **não** foi conferido.
