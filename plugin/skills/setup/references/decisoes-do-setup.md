# setup — decisões que o kit-setup.sh já toma

Lido no passo 1, depois do `--dry-run`: o que o setup faz no `settings.json`, para dizer à pessoa em voz alta.

- **`settings.json` é mesclado, não substituído.** As chaves de quem instala
  ganham; a lista `allow` vira a união das duas. Ninguém perde permissão ou
  variável de ambiente que já tinha configurado.
- **O modo de permissão vira Auto (`auto`).** Quem estava no Manual (`default`), no
  Accept edits (`acceptEdits`) ou sem modo passa para `auto`, o padrão do próprio Claude Code desde a v2.1.283, e a
  saída diz isso numa linha. No Auto, um segundo modelo (o classificador) revisa cada
  comando antes de rodar no lugar do "Permitir" manual. Se o Auto não estiver
  disponível para a conta ou o modelo, o Claude Code abre a sessão em Manual: não é o
  setup que falhou, mas nesse caso rode o setup com `--com-perguntas`, porque sem as
  regras `ask` o `git push`, o `find` e o `cat` do `allow` passam sem pergunta. Quem quer ficar no Accept edits cria
  `~/.claude/kit-vamoo/manter-accept-edits`, e a saída ensina isso quando troca.
  `bypassPermissions`, `plan` e `dontAsk` ficam como estão. Junto vêm allow de git local, `git push` e `gh pr create`. Runner de script (`node scripts/*`, `npx tsx`, `npm run`, `awk`)
  e `ffmpeg` não entram no allow global, e o setup tira de quem já tinha os
  `Bash(awk:*)`, `Bash(npx tsx:*)` e `Bash(npm run:*)` que versões anteriores do kit
  gravaram: o projeto libera o comando exato no próprio `.claude/settings.json`. Quem
  quer o manual de vez cria `~/.claude/kit-vamoo/manter-modo-manual` e o setup não
  troca mais.
- **Em Auto e em Ignorar permissões (bypass), o kit não pergunta nada.** Diga assim: `DROP` e
  `TRUNCATE`, `rm -r` fora do projeto, `gh repo delete`, `supabase db reset`, force push em
  branch que não é a main, push direto na main, DDL, `git reset --hard`, `git clean`,
  `git add -A`, `gh pr merge` e `find` que apaga **rodam sem aviso**. No Auto, o classificador
  do próprio Claude Code ainda pode recusar um comando; isso não é o kit.
- **As regras `ask` de comando saem do `settings.json`**, inclusive de quem já as tinha (regra
  `ask` pergunta em qualquer modo, bypass incluso). Quem termina o setup em Manual, Accept
  edits ou Plan **mantém** as regras: ali nada muda e o kit continua perguntando. As `ask` de
  conector e as que a pessoa escreveu ficam no arquivo, mas não param nem em Auto nem em bypass. Uma regra de comando dela com o texto idêntico ao
  de uma do kit sai junto: o setup não tem como distinguir. Quem instalou em Auto e depois troca
  para Manual no seletor do app fica sem as regras: rode o setup com `--com-perguntas`.
- **O que é negado, sem perguntar:** pelas regras `deny`, force push na main, `supabase db
  push`, login do Supabase e da Vercel, `supabase link`, leitura de `.env`, de chave SSH,
  `.pem` e arquivos de credencial, as ferramentas do desktop-commander e `rm -rf` em `/` e na
  pasta de usuário; pelos hooks, ler ou imprimir `.env` (inclusive `.env.*`), mandar credencial para
  fora pela rede e commit direto na main. Se a pessoa pediu exatamente a leitura do `.env` ou o
  envio da credencial, a mensagem do bloqueio diz como repetir (`CAREFUL_OFF=1`). No Auto, o
  que o Claude Code fosse perguntar (inclusive regra `ask` de conector ou da pessoa) é
  recusado, e o Claude segue sem aquilo e diz no fim; no bypass é aprovado, menos `rm`
  recursivo, recusado com o jeito de refazer. A pergunta de múltipla escolha também é
  recusada: o Claude decide e registra.
- **Como voltar a ser perguntado:** `--com-perguntas` devolve as regras `ask`, religa as
  perguntas dos hooks e grava `~/.claude/kit-vamoo/com-perguntas`. `CAREFUL_ON=1` no `env` do
  `settings.json` religa só as dos hooks. Quem respondeu "não" à oferta do modo sem perguntas
  numa versão anterior já tem o `com-perguntas` gravado e continua sendo perguntado: para o
  zero pergunta, apague o arquivo e rode o setup.
- **Bypass como modo padrão (`--sem-perguntas`), opcional.** A escolha fica em
  `~/.claude/kit-vamoo/sem-perguntas` e vale nos setups seguintes. Põe `permissions.defaultMode`
  em `bypassPermissions` (no app, **Ignorar permissões**), venha a pessoa de onde vier, grava
  `skipDangerousModePermissionPrompt`, tira as `ask` de comando em qualquer modo e os hooks
  não perguntam nem em Manual. Os marcadores `manter-modo-manual` e `manter-accept-edits`
  seguram o modo; aí a saída diz que ele não está em bypass. Um setup comum (o da atualização)
  não força o bypass de novo em quem trocou o modo na mão. `--com-perguntas` devolve também o
  modo de antes.

  **No app de desktop o `settings.json` não basta.** Diga os dois passos, que são da pessoa e
  não dá para fazer por ela: em **Settings > Code**, ligar **Allow bypass permissions mode**
  (em plano Team ou Enterprise quem libera é a organização); e, no seletor de modo ao lado do
  botão de enviar, escolher **Ignorar permissões** em cada pasta onde já tinha outro modo (o
  seletor é lembrado por pasta e vence o arquivo). Sem isso o app continua pedindo "Permitir"
  e a pessoa conclui que o modo não pegou.
- **Pelo celular (Remote Control).** O app não escolhe Bypass: a sessão tem de nascer em bypass
  no computador. Não troque o modo pelo celular, mande a primeira mensagem antes de sair e
  deixe o computador na tomada, acordado e com rede. A pasta precisa estar confiada antes
  (abra o Claude Code nela uma vez), e a pasta de usuário (home) nunca guarda a confiança:
  trabalhe numa pasta de projeto. `ANTHROPIC_BASE_URL` apontando para outro host desliga o
  Remote Control no terminal.
- **Zero pergunta do kit não é zero absoluto.** Ainda podem pedir resposta: confiança da
  pasta, aprovação de MCP de projeto, acesso do computer use, rede do sandbox, senha e 2FA, e,
  em bypass sem o `--sem-perguntas`, a pergunta do próprio Claude Code para remoção em caminho
  crítico.
- **Não use `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS`** nem conte com
  `askUserQuestionTimeout`: a primeira tira a última trava de `rm` em caminho crítico e é
  anulada quando há regra `deny` (o kit tem várias); o segundo não vale com Remote Control.
- **O setup liga o auto-update do kit** (`extraKnownMarketplaces.vamoo-ai.autoUpdate`).
  É o que faz o kit parar de envelhecer na máquina de quem instalou: o Claude
  Code desliga a atualização automática de marketplace de terceiro por padrão, e
  o botão que liga isso vive no `/plugin`, um painel que **não existe no
  aplicativo de desktop**. Declarado no `settings.json`, vale nos dois — e a
  fonte do marketplace que a pessoa já tinha não é trocada. Quem desligou de
  propósito (`autoUpdate: false`) continua desligado, com aviso na saída.
