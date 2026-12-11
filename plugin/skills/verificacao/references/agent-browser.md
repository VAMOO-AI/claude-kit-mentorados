# agent-browser: QA de URL pelo shell

[agent-browser](https://github.com/vercel-labs/agent-browser) é uma CLI (Vercel Labs, Apache-2.0)
que abre um Chrome próprio e responde em texto. Use quando não há MCP de navegador, quando o QA
vai para um subagente ou quando a prova precisa sair como output de comando colado no relatório.
Sessão logada da pessoa continua sendo trabalho do navegador dela (Claude in Chrome).

## Instalar (uma vez por máquina)

```bash
npm install -g agent-browser@0.45.0   # versão testada; ou brew install agent-browser
agent-browser install                 # baixa o Chrome for Testing (~190 MB)
agent-browser skills get core         # o loop e os comandos da versão instalada
```

## O loop

```bash
agent-browser open http://localhost:3000
agent-browser snapshot -i            # árvore de acessibilidade com refs (@e1); poucos KB
agent-browser click @e3              # age no ref; ref vale até a próxima mudança de DOM
agent-browser snapshot -i            # confira o resultado lendo de novo
agent-browser close
```

O que já substitui um screenshot (é texto, cabe no relatório):

| Pergunta | Comando |
|---|---|
| Quebrou no console? | `agent-browser errors`, `agent-browser console` |
| E no mobile? | `agent-browser set viewport 375 812`, depois `snapshot -i` |
| Está rápido? | `agent-browser vitals` (TTFB, FCP, LCP, CLS, INP) |
| O que mudou? | `diff snapshot` (contra o anterior), `diff url <a> <b>` (prod contra preview), `diff screenshot --baseline antes.png` |
| Para onde vai o link? | `get attr @e5 href` ou `eval` com `querySelectorAll` |
| Evidência de repro | `record start x.webm` … `record stop`, `screenshot --annotate` |

## QA exploratório: skill `dogfood` em subagente

`agent-browser skills get dogfood --full` traz um workflow de QA exploratório com repro por
achado. Rode num subagente (regra de imagem do CLAUDE.md) e cole no prompt dele:

- a URL e o escopo (páginas, viewports, componentes interativos) e um teto de comandos;
- **só leitura**: não submeter form, não clicar em `wa.me`/`mailto`/pagamento (ler o `href`),
  não fazer login sem credencial de teste;
- `--session <nome>` em todo comando e `close` no fim;
- o formato de saída de [`qa-taxonomia.md`](qa-taxonomia.md), com caminho de cada evidência;
- confirmado ou suspeita em cada achado.

A skill não traz checagem de teclado e ARIA: peça no prompt (setas em `role=tab`, Escape em
menu e modal, `aria-controls`) se a UI tiver esses componentes. O `report.md` dela pode voltar
como modelo vazio quando o subagente não escreve arquivo: o veredito vem no texto. Confira um
achado por comando antes de repassar; a nota do subagente não é prova.

## Pegadinhas

- **Shell zsh:** `AB="agent-browser --session x"` seguido de `$AB open …` falha com
  `command not found` (o zsh não separa a variável em palavras). Escreva o comando inteiro.
- **`find`** só aceita `click`, `fill`, `check`, `hover`, `text`. Para focar, use `focus @ref`
  depois de um `snapshot -i`.
- **`snapshot -i`** imprime os refs duas vezes (lista e árvore). Com `-s '<seletor>'` a saída
  fica restrita a uma região.
- Agente navegando sozinho em site de terceiro: `--allowed-domains`, `--action-policy` e
  `--content-boundaries` (doc Security do projeto) fecham exfiltração e injeção pela página.
