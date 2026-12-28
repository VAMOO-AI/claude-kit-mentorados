---
name: grilling
description: >-
  Fecha cada ramo de decisão de um plano antes de codar: pergunta à pessoa ou,
  no modo sem perguntas, decide e declara. Acione em implementação GRANDE (multi-sistema, schema/auth/infra,
  irreversível); não em tarefa pequena e vaga. Também em "me interroga",
  "fecha o plano".
---

# Grilling — interrogatório de plano

Loop ativo que **não deixa começar** enquanto houver ramo de decisão em aberto.

## Modo sem perguntas: decida e declare

Vale quando a sessão está em Auto, em Ignorar permissões ou em `dontAsk`, e em
qualquer modo quando existe `~/.claude/kit-vamoo/sem-perguntas`. Com o marcador
`~/.claude/kit-vamoo/com-perguntas`, não vale em modo nenhum: siga o loop abaixo.
Aqui não chame `AskUserQuestion`, não peça "go" e não termine o turno esperando
resposta.

1. Levante os mesmos ramos de decisão do loop abaixo e busque no código e na doc
   tudo que for fato.
2. Em cada ramo que sobrar, adote a sua recomendação e grave no plano a tabela
   `decisão | escolhi | por quê | como desfazer`.
3. Execute o que tem volta e o irreversível que o pedido nomeou (ação e alvo). O
   resto do que não tem volta (schema, RLS, auth, dado de produção, dinheiro,
   mensagem que chega em alguém) fica preparado e não executado: SQL ou comando
   pronto em `PENDENTE:`, no fim, com a recomendação.
4. O relatório final abre com a tabela de decisões, para a pessoa corrigir.

Se a pessoa pediu nesta conversa para ser interrogada ("me interroga", "fecha o
plano"), faça as perguntas em texto numerado, numa mensagem só, cada uma com a
recomendação, e espere a resposta.

Adaptado de [obra/superpowers](https://github.com/obra/superpowers)
(`brainstorming`, MIT).

## Antes de começar: projeto com `.context/`?

Se o projeto tem `.context/` e o plano toca regra de negócio, automação
(n8n/Pipedrive) ou dado sensível, **ancore o loop na doc**:

1. **Leia antes de perguntar:** `AGENTS.md` da raiz, `.context/docs/` e a memória
   do projeto. Não pergunte o que a doc já responde; traga como fato.
2. **Respeite estado intencional.** Nó n8n desabilitado, flag, decisão de negócio
   registrada no projeto: não desfaça sem autorização explícita. Acordo verbal não
   basta; vale o que está escrito no `AGENTS.md` ou no `.context/`.

## O loop

Fora do modo sem perguntas. Interrogue o usuário até chegarem a entendimento compartilhado sobre cada
decisão que muda o que vai ser tocado (arquivo, tabela, endpoint,
comportamento), resolvendo as dependências entre elas uma a uma. Ramo que não
muda isso não vira pergunta: o limite é o de "Quando parar".

Regras do loop:

1. **Pergunta dependente vai sozinha; independentes vão juntas, até 3.** Se a resposta
   muda a próxima pergunta ("que banco usar?"), espere por ela. Perguntas em que nenhuma
   resposta altera as outras (nome da tabela, quem pode ler, o que acontece no erro) vão
   numa rodada pelo `AskUserQuestion`, uma por bloco, cada uma com a sua recomendação.
   Na dúvida, trate como dependente.
2. **Para cada pergunta, dê a sua recomendação.** Nunca pergunte "aberto" —
   pergunte com um default proposto ("eu faria X porque Y — concorda?").
   **Exceção única: o porquê.** Se o pedido não diz *por que* a pessoa quer
   aquilo e nada no projeto responde, essa é a primeira pergunta, sozinha e
   aberta, sem opções prontas. O motivo muda todos os ramos seguintes, e
   uma lista de opções faz a pessoa escolher a mais parecida em vez de dizer
   o motivo real. Com o porquê na mão, volte ao default proposto.
3. **Fato → busque; decisão → pergunte.** Se dá pra descobrir explorando o
   código (qual arquivo de rota, que tipo, existe tal função), NÃO pergunte:
   faça grep/read e traga o fato. As *decisões* são do usuário — ponha cada
   uma e espere a resposta.
4. **Não execute o plano até o usuário confirmar** que chegaram a
   entendimento compartilhado.

## Quando parar

Pare de interrogar quando não restar ramo de decisão que mude o que você vai
tocar (arquivo, tabela, endpoint, comportamento). Aí feche com o plano em
passos curtos, cada um com o check que o prova: o comando, o teste que falha
antes e passa depois, ou o comportamento que se observa (na tela, no log, no
banco). Passo sem check está vago demais; quebre até ter um. Fora do modo sem
perguntas, peça "go".

O plano fechado leva três coisas além dos passos:

- **Premissas com recibo.** Todo fato em que o plano se apoia (a função existe,
  a coluna tem esse tipo, a rota já checa sessão, o número de linhas) vem com o
  `arquivo:linha` ou o comando que o mostrou agora. Premissa sem recibo volta a
  ser busca; se a busca não resolve, vira pergunta.
- **Foco do review: até 5 entradas ou modos de falha** que as decisões implicam
  e nenhum passo testa (lista vazia, valor duplicado, usuário sem permissão,
  chamada repetida, campo nulo). Cada um vira um teste no passo que toca aquele
  código. É o input que ninguém nomeou que passa por todos os gates.
- **Decisão, não código.** Cada passo diz o arquivo, a assinatura, os valores
  combinados, as asserções do teste e o comando com a saída esperada. Corpo de
  código só entra para um algoritmo que isso não determina. Plano várias vezes
  maior que o pedido virou transcrição: troque os corpos por assinatura e teste.

Fechado o entendimento, grave cada decisão no lugar dela: regra dura do projeto →
`AGENTS.md` da raiz (o `CLAUDE.md` do projeto só importa `@AGENTS.md`); decisão e
conhecimento do projeto → `.context/docs/`; fato durável → memória. O histórico da
conversa não vai para o `AGENTS.md`: ele cresce com regra, não com changelog.

## Modo EXECUTE (atalho)

Se o usuário responder "sim/faz/manda" a um plano já claro, NÃO reabra o
grilling — execute. O grilling é pra quando há ambiguidade real, não pra
carimbar decisão já tomada.
