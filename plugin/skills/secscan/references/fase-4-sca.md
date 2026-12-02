<!-- secscan: lido na Fase 4 (C5) -->

## Fase 4 — Dependências (SCA)

```bash
f=$(ls package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock bun.lock bun.lockb 2>/dev/null | head -1)
[ -n "$f" ] && echo "lockfile: $f" \
  || echo "SEM LOCKFILE → C5 é 'não medido (lockfile ausente)', nunca 'nenhum problema identificado'"
test -f bun.lock && bun audit || true
test -f package-lock.json && { npm audit --omit=dev; echo "produção: exit $?"; npm audit; echo "total: exit $?"; } || true
test -f pnpm-lock.yaml && { pnpm audit --prod; echo "produção: exit $?"; pnpm audit; echo "total: exit $?"; } || true
```
**Reporte primeiro o que vai para produção** (`--omit=dev`, `--prod`), e as duas contagens.
CVE só em devDependency não chega ao bundle nem ao servidor: `LOW`/`INFO`. A mesma CVE na
lista de produção vale a severidade do advisory. Três leituras que o número cru esconde:
- Pacote direto sem correção (`fixAvailable: false` no `npm audit --json`) é finding próprio:
  não se resolve com upgrade, pede troca ou mitigação.
- "Precisa de `--force`" com a dependência fixada em versão exata não quer dizer major: confira
  `fixAvailable.isSemVerMajor` antes de chamar o conserto de arriscado.
- Pacote só de build em `dependencies` (CLI de scaffold, gerador) puxa CVE para a lista de
  produção sem rodar lá: a nota é "mover para devDependencies".
Com `yarn.lock` ou `bun.lockb`, o `npm audit` não serve: rode `yarn npm audit` (Yarn 2+) ou
`yarn audit` (Yarn 1), ou leia o `osv-scanner` da Fase 0.5, que entende `yarn.lock` (o
`bun.lockb` é binário e ele não lê: C5 fica `não medido` sem outro scanner).
O teste do lockfile é o resultado do `ls`, não o exit do pipe: o `head` sai 0 mesmo sem
nada para ler, e aí o aviso nunca saía. E ele não é decoração: os `|| true` são exatamente
o modo de falha que esta skill acusa nos outros — sem lockfile, tudo falha em silêncio e
C5 sairia limpa sem ter lido uma linha. `osv-scanner` tem o mesmo defeito: não lê `package.json` puro, roda, sai 0
e não mede nada (medido em 31/08/2026: zero achado, e as vulnerabilidades estavam lá).

Sinalize versão com CVE conhecido e **pacote alucinado** (importado mas não existe no registry — comum em código gerado por IA).
Pra achar o alucinado, `npm install --package-lock-only --ignore-scripts` falha com E404
nomeando o fantasma — rode numa **cópia** do `package.json` fora do repo (o comando escreve
lockfile, e você é read-only aqui). Efeito colateral que vai no relatório: essa mesma falha
impede gerar o lockfile, então um repo com dependência inventada deixa C5 cega também para
as CVEs reais. Reporte os dois fatos juntos. Complemento: liste os imports sem entrada no
lockfile e triague à mão (alias de caminho, módulo nativo e módulo virtual do bundler são
ruído).

