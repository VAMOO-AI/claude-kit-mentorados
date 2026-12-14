# auditoria-seguranca — Fase 0, detectar a stack

Lido antes do primeiro comando da auditoria.

## Fase 0 — Detectar a stack (antes de qualquer grep)

Sem isto, a auditoria vira busca por `dangerouslySetInnerHTML` num projeto Vue.

```bash
ls package.json requirements.txt pyproject.toml go.mod Gemfile composer.json Cargo.toml 2>/dev/null
[ -f package.json ] && cat package.json | head -60
ls -d supabase/ prisma/ drizzle/ migrations/ app/ pages/ src/ api/ 2>/dev/null
ls docker-compose*.yml docker-compose*.yaml compose.yaml compose.yml Dockerfile* .github/workflows/ helm/ terraform/ vercel.json 2>/dev/null
bash "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/raizes.sh"   # APP <pasta> · MIGRATIONS <pasta> <n .sql>
```

**Raízes antes de tudo.** O `raizes.sh` lista toda pasta com `package.json` (`APP`) e toda
pasta `migrations/`, `sql/` ou `schemas/` com `.sql` (`MIGRATIONS`), onde quer que estejam.
App em subpasta: os greps das categorias rodam de dentro dela, e a nota metodológica diz
quais raízes foram varridas. Migrations fora de `supabase/migrations` (por exemplo
`src/db/migrations`): o `familias-rpc.py` e o `quem-entra.py` já as leem; nos greps escritos
com `supabase/migrations`, troque pela pasta listada.

Preencha, e **escreva na nota metodológica do PDF**:

| Dimensão | O que descobrir | Por que muda a auditoria |
|---|---|---|
| Linguagem / framework | Next, Fastify, Express, Django, Rails, Laravel, Go | define onde moram os handlers |
| ORM / query builder | Prisma, Drizzle, Supabase JS, SQLAlchemy, ActiveRecord, SQL cru | define como se lê o filtro de tenant |
| Auth | Supabase Auth, JWT próprio, NextAuth, Devise, sessão de servidor | define quem é `req.user` |
| **Mecanismo de isolamento** | RLS, middleware de tenant, filtro manual, nenhum | **é a pergunta central da A1** |
| Frontend | React, Vue, Angular, Svelte, template de servidor, nenhum | define o sink de XSS |
| Deploy | Docker, CI, Helm, Terraform, Vercel | onde os segredos default se escondem |

**Anote também o que você tem para rodar, e o que não tem.** Cada ferramenta vira
uma linha em `ferramentas[]` com estado `executado`, `nao_aplicavel`,
`nao_instalado` ou `falhou`:

```bash
for t in gitleaks semgrep trivy npm pip-audit; do
  printf '%-12s %s\n' "$t" "$(command -v $t >/dev/null && $t --version 2>&1 | head -1 || echo AUSENTE)"
done
```

`gitleaks` ausente não é detalhe de máquina: é a categoria A4 sem a varredura de
histórico. O relatório imprime um aviso de superfície não medida para cada
ferramenta que não rodou — sem isso, quem lê entende ausência de achado como
ausência de problema, e a auditoria vira um carimbo.

A pergunta que ordena a A1 inteira: **qual é o mecanismo de isolamento deste
projeto?** Descubra antes de procurar o furo — "não tem RLS" é achado só onde
RLS era o mecanismo escolhido. Onde o isolamento é filtro manual, o achado é a
query que esqueceu o filtro; onde não existe mecanismo nenhum, o achado é
**estrutural** e vale mais que qualquer linha individual.

**Existe auditoria anterior?** Uma rodada acha metade do que rodadas repetidas
acham (medição da Cloudflare no harness delas, e bate com a nossa experiência).
Se `docs/security-audit/findings.json` já existe no repo, ele é insumo, não
histórico:

```bash
git log -1 --format='%h %ad' --date=short -- docs/security-audit/findings.json
# extraia o antigo ANTES de a rodada sobrescrever o arquivo; <ref> é o commit da linha acima.
# Troque <nome-do-projeto> pelo nome da pasta do repo, à mão, e use o mesmo caminho na Fase 6.
git show <ref>:docs/security-audit/findings.json > "${TMPDIR:-/tmp}/auditoria-anterior-<nome-do-projeto>.json"
cp "${CLAUDE_PLUGIN_ROOT}/skills/auditoria-seguranca/scripts/gerar-relatorio.py" docs/security-audit/
python3 docs/security-audit/gerar-relatorio.py "${TMPDIR:-/tmp}/auditoria-anterior-<nome-do-projeto>.json" --listar
```

Arquivo antigo que nunca foi commitado: copie-o para o mesmo caminho antes da
rodada, no lugar do `git show`. O arquivo fica fora do repo e leva o nome do
projeto porque é a lista de vulnerabilidades de um cliente: não pode sobrar na
máquina nem ser reaproveitada como antiga na auditoria de outro (a Fase 6 apaga
no fim). O `--listar` imprime um achado por linha (id, status, severidade, desde,
local, título), com segredo mascarado e sem caractere de controle; `?` no lugar
de status, severidade ou data é valor que o JSON antigo trouxe fora do formato.

O JSON antigo e a pasta `docs/security-audit/` vêm do repo auditado. O Python
importa primeiro do diretório do script (em `python3 arquivo.py`) ou do
diretório atual (em `python3 -c`), então um `json.py` plantado pelo alvo num dos
dois executaria no lugar do módulo de verdade. O `gerar-relatorio.py` se protege
sozinho: tira o próprio diretório do caminho de importação antes do primeiro
import. A forma suportada é `python3 <caminho do gerador>`: `python3 -m` e
`import` do script não passam por essa defesa. `python3 -c` na raiz do repo
auditado também não tem e continua proibido sem `-I`.

Cada achado antigo recebe um destino **relendo o código atual**, não o texto
antigo: `corrigido` (cite no `motivo` a linha do fix, ou o commit ou o PR quando
o fix apagou o arquivo: `git log --diff-filter=D -1 -- <arquivo>`), `aberto` (carregue com
`desde`), `falso_positivo` (mantenha com o `motivo` de quem refutou). Um
`falso_positivo` antigo suprime só aquela alegação exata — se o código mudou,
vira trabalho de novo. `risco_aceito` e `aceito_por_design` antigos também
recebem destino: o aceite valia para o código daquela data, então releia o de
hoje. Todo achado antigo que fica em `risco_aceito`, `aceito_por_design` ou
`falso_positivo` leva `revisto_em` com a data desta auditoria, tanto o que já
tinha o status quanto o que virou agora: aceitar ou descartar é decisão desta
rodada. `a_validar` antigo que segue `a_validar` leva `desde`, como o aberto.
Nenhum achado antigo sai do JSON, em status nenhum, e id antigo não é
reaproveitado para outro achado: achado novo ganha id novo. Preencha
`auditoria_anterior` com a `data` do arquivo antigo e a contagem, e a cobertura
declara "N da auditoria anterior reverificados". Quem confere tudo isso é o
`--verificar --anterior <arquivo antigo>` da Fase 6: ele reprova achado antigo
que sumiu, id reutilizado, aberto ou a validar sem `desde` e aceite ou descarte
sem `revisto_em`. Com `--raiz`, ele também reprova a rodada sem `--anterior`
quando o commit auditado já tinha um `findings.json`.
Sem arquivo anterior, a capa diz que é a primeira: uma rodada não esgota o alvo.

**As coisas óbvias, antes de qualquer categoria** (cinco minutos, e é onde o
achado barato mora porque todo mundo supõe que outro conferiu):

```bash
grep -rnE "(TODO|FIXME|HACK|XXX).*(auth|permiss|valid|tenant|secur|token)" --include='*.ts' --include='*.tsx' --include='*.py' --include='*.sql' . | grep -v node_modules
grep -rnE "(redirect|returnTo|return_url|next|callback|goto|continue)\b.*(req\.(query|body)|searchParams|params)" --include='*.ts' --include='*.tsx' . | grep -v node_modules   # open redirect
git log --oneline -i --grep='revert' --grep='auth' --grep='rls' --grep='permiss' --all | head -20   # fix de segurança revertido
ls e2e/ src/**/__tests__/ 2>/dev/null   # o que os testes NÃO testam é a lista de lugares sem rede
```

O `git log` é o que separa esta lista de um checklist: check de auth comentado,
policy dropada "temporariamente" e segredo commitado-e-removido só aparecem no
histórico, e o histórico é o único lugar onde ninguém procura.
