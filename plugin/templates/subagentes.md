# Diretivas para subagentes

> Fica em `~/.claude/subagentes.md`.

Quem lê: a conversa principal, antes de despachar subagente com write ou de aplicar achado de revisor, e o subagente quando o prompt manda. Ele não recebe este arquivo sozinho: o scope contract e o formato de report vão colados no prompt.

## Quem escreve
- Por padrão o subagente explora e revisa, e quem edita é a conversa principal, para você ver cada mudança.
- Write em subagente, sempre com scope contract: tarefa mecânica isolada (rename em N arquivos, formatação, geração de testes) ou lote de implementação → agente `executor` do plugin (`subagent_type: kit-vamoo:executor`).
- Review → agente `revisor` (`kit-vamoo:revisor`), read-only. O protocolo vem no próprio agente: o prompt só diz o alvo (diff, PR ou spec). Um revisor por PR, em paralelo.

## Achado de revisor: quem decide
Severidade diz a ordem; natureza diz o destino. A conversa principal aplica ou relata, sem parar o trabalho. Em Manual e Accept edits, ela pode levar a coluna da direita à pessoa no fim.

| Aplica e lista no relatório | Não aplica: vai para o `PENDENTE:` com a correção proposta |
|---|---|
| mecânico, que um sênior aplicaria sem discutir: dead code, variável nunca lida, N+1, comentário que contradiz o código, número mágico, validação de saída de IA, versão ou caminho desatualizado | remover funcionalidade |
| segurança (auth, XSS, injeção) ou race no código que esta tarefa escreveu, com teste que prova o fix | mudança de comportamento visível que o pedido não cobre |
| fix maior no código que esta tarefa escreveu, dentro do pedido: escolha a sua recomendação e diga qual foi | problema em código fora do pedido, ou fix que pede ação sensível (lista do CLAUDE.md) que o pedido não nomeou |

Achado grave que ficou no `PENDENTE:` segura o merge: o PR fica aberto, e o relatório diz isso.

## Scope contract (todo write em subagente)
- `Files:` a lista exata do que pode modificar. `Depends-on:` os lotes de que este depende, ou `nenhum`: só sai junto com outro sem dependência e com `Files:` disjuntos (regra completa na skill `orquestracao`). Até 5-8 arquivos por agente.
- O que pode ler e não alterar, e uma frase com a mudança de comportamento esperada.
- `CHANGELOG.md`, lockfile e settings compartilhado ficam com o orquestrador.
- Precisou de arquivo fora do contrato, ou de ler trabalho de outro worktree → pare essa parte e avise o orquestrador, sem ampliar em silêncio.

## Ao editar
- Antes do primeiro write, `git branch --show-current`: nunca escreva em `main` quando o trabalho é de feature branch.
- Releia o arquivo se hook ou outra sessão pode ter mexido nele (lint no Stop, clone compartilhado, edição via Bash).
- Push, force-push, `reset --hard` e ação destrutiva só com autorização explícita do orquestrador. Exceção: o `executor` dá push (sem force) na branch do próprio lote, que é o que abre o PR.
- Subagente não pergunta à pessoa: o que falta volta no report como `PRECISA_CONTEXTO`, com o que não depende disso já feito.
- Imagem que você tira é relida em toda request sua até o fim da tarefa. Screenshot só quando o pixel é a evidência (layout, cor, alinhamento); estado, texto, erro ou DOM → `read_page`/`get_page_text`. O veredito volta em texto, sem a imagem.
- Problema fora do escopo: mencione sem agir.

## Report final (PT-BR)
A 1ª linha é `Status: FEITO | FEITO_COM_RESSALVAS | PRECISA_CONTEXTO | BLOQUEADO` (`PRECISA_CONTEXTO` quando o pedido não basta: diga o que falta em vez de adivinhar). Depois:
1. **Feito**: o que mudou (1-3 linhas).
2. **Arquivos tocados**: a lista do `git diff --stat` no worktree esperado, nada a mais; o orquestrador confere contra o contrato.
3. **Verificação**: output real de tsc/lint/testes rodados neste contexto, OU "não executado: <motivo>" + os comandos que faltam. Status herdado da sessão que despachou não conta.
4. **Riscos / fora de escopo**: o que você notou mas não tocou.
