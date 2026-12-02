# limpeza-mac: lixo de app que só sai sem processo usando

Lido nos passos 1 e 3. O `lixo-apps.sh` cobre o que o bloco manual não pega:

- **crash**: `Crashpad/{pending,completed,new}` de qualquer app, em `Application Support` e
  em `Caches`. Relatório de crash é lixo puro e passa de 100 MB no Chrome.
- **electron**: `Cache`, `Code Cache`, `GPUCache`, `DawnGraphiteCache`, `DawnWebGPUCache`,
  `GrShaderCache` e `ShaderCache` na raiz da pasta de um app Chromium em `Application
  Support` (Slack, Discord, VS Code, Figma, apps de IA). Só conta como Chromium a pasta que
  tem `GPUCache` ou `Code Cache`: uma `Cache` sozinha pode ser dado de outro tipo de app.
  `Local Storage`, `IndexedDB` e afins são dado do app e nunca entram.
- **pacote-npx**: cada pacote em `~/.npm/_npx`. O `npm cache clean --force` não limpa essa pasta,
  e ela passa de 1 GB numa máquina com vários MCPs.
- **shipit**: atualização de app já baixada e esquecida em `~/Library/Caches/*ShipIt`.
- **logs-antigos**: arquivos de `~/Library/Logs` (inclusive `DiagnosticReports`) sem mudar
  há `LOG_DIAS` dias (padrão 30). A linha é a pasta e o tamanho é só o dos velhos; as
  subpastas ficam.

## Em uso

Uma linha só sai com `em-uso` igual a `-`. Duas provas, e qualquer uma segura a pasta (o
`logs-antigos` não passa por elas: log que alguém escreve mudou hoje):

- processo com a pasta na linha de comando (`ps -axo args=`). É a que pega o servidor MCP
  baixado sob demanda: o node lê o script em `_npx/<hash>/node_modules/.bin/` e fecha o arquivo,
  e aí o `lsof` diz que a pasta está livre;
- arquivo aberto ali (`lsof +D`). Pega o app Electron aberto (`Claude Helper`, `Slack
  Helper`). No electron vale o app inteiro: ele segura um cache e larga outro, então um
  em uso segura todos os irmãos. Um `lsof` que não volta em `LSOF_TIMEOUT` vira `timeout` e
  conta como em uso.

Mostre à pessoa as linhas em uso com o nome do processo: fechar o app e medir de novo é
decisão dela. Se a sessão roda dentro do app da linha (o Claude Desktop), ele fica.

## Passo 3

```bash
DRY=1 bash "${CLAUDE_PLUGIN_ROOT}/skills/limpeza-mac/scripts/lixo-apps.sh" <ledger>/plano --apagar   # mostre à pessoa
bash "${CLAUDE_PLUGIN_ROOT}/skills/limpeza-mac/scripts/lixo-apps.sh" <ledger>/plano --apagar         # só com o OK dela
```

O `--apagar` não confia no TSV: refaz as duas provas na hora, recusa caminho fora dos padrões
e symlink, e diz o que manteve e por quê. A pasta de cache fica e sai o conteúdo; o
pacote de `_npx` sai inteiro e é baixado de novo no próximo uso.
