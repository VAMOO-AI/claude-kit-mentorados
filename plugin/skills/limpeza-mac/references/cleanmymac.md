# limpeza-mac: o CLI do CleanMyMac

Lido nos passos 1 e 3 quando `command -v cleanmymac` acha o CLI (cask `cleanmymac-cli`).

## O que a medição grava

O `cleanmymac.sh` roda `clean dev|ai|junk|trash` sem TTY e sem `--force`, lê o review e sai
sem confirmar nada. Sem o CLI, avisa e sai sem escrever.

- `cleanmymac.tsv`: a coluna `x` marca o pré-selecionado, que é o que o `--force` apagaria.
- `cleanmymac-total.tsv`: `lista-cortada` quer dizer que a lista sem TTY não mostrou tudo. A
  pessoa revê com `cleanmymac clean <categoria>` no terminal dela antes de qualquer `--force`.
- `cleanmymac-ignore-faltando.txt`: caminhos das Regras duras que o ignore list do CLI não
  cobre.

## Passo 3 com o CLI

Antes do primeiro `--force`, todo caminho de `cleanmymac-ignore-faltando.txt` entra no ignore
list com `cleanmymac ignore add <caminho>`. É config que fica na máquina e só entra com o OK da
pessoa. Sem esse OK, vale o bloco manual da SKILL.md. No modo sem perguntas não rode
`cleanmymac ignore add`: com caminho em `cleanmymac-ignore-faltando.txt`, use o bloco manual e
ponha o CLI em `PENDENTE:`. Mostre à pessoa as linhas `x` de
`cleanmymac.tsv` e, com o OK dela, rode:

```bash
cleanmymac clean dev --force    # caches de npm, yarn, pnpm, pip, uv, bun, go, cargo…
cleanmymac clean junk --force   # logs do usuário, DerivedData e simuladores do Xcode
brew cleanup -s --prune=all     # o CLI não cobre o cache do Homebrew por inteiro
```

O item `npm` do `clean dev` inclui `~/.npm/_npx`, a pasta de onde roda o servidor MCP
baixado sob demanda. Antes do `clean dev --force`, rode o `lixo-apps.sh`: com algum pacote
dessa pasta em uso, o
`--force` fica para quando esses processos estiverem fechados, ou a pessoa desmarca o npm no
terminal dela e o `_npx` sai pelo `lixo-apps.sh --apagar`.

O `--force` escaneia de novo e apaga sem review o que estiver pré-selecionado nessa hora, até
item que apareceu depois da medição. Para tirar um item, a pessoa roda sem `--force` no
terminal dela e desmarca.

Estes nunca rodam com `--force`:
- **`clean ai`**: nada vem pré-selecionado, e o item "Claude" pode ser o app em que a sessão
  roda. A pessoa revê item a item com `cleanmymac clean ai` no terminal dela.
- **`clean trash`**: esvaziar a lixeira é apagar para sempre. Roda só com o OK explícito,
  dizendo quanto sai.
- **`purge`**: não roda nas raízes dos repos. Ele não tem as travas do `aplicar.sh`
  (`DIAS_NM`, worktree `ativa`, `--verificar`), e os builds são do passo 2.

No relatório, o bloco `PENDENTE:` também traz a revisão de `clean ai`, a lixeira e as
categorias `lista-cortada`.
