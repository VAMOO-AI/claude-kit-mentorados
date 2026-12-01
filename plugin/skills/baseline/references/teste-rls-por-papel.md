# Teste de RLS por papel, com denominador

A `matriz-rls.sql` (pilar 03) mede uma vez, à mão. Este é o mesmo princípio virado teste do
projeto: um arquivo `*.test.sql` por tabela ou por papel, versionado, que roda toda semana e
fica vermelho quando a policy, ou o helper que ela chama, muda de sentido.

Nasceu de um pentest de 11/2026 em que o relatório errou nos dois sentidos: deu como bug um
caso em que a conta de teste simplesmente não tinha dado (falso positivo, "0 linhas" sem
denominador) e não viu o helper que liberava tudo para a conta sem carteira (fail-open).

## O formato

Modelos em `templates/teste-rls/` do kit:

- `papel.test.sql`: o papel restrito vê exatamente as linhas dele; a conta sem vínculo vê 0
  de N que existem.
- `paridade.test.sql`: a RPC chamada pelo servidor (`service_role`) com o escopo do ator
  devolve o mesmo que a RPC com o JWT do ator, e escopo vazio devolve 0. É o teste do C2.5 do
  secscan (cliente `service_role` chamando RPC invoker).

Cada arquivo é um ou mais blocos `do $$ … $$` que terminam em `raise exception 'FALHOU: …'`
ou passam. Regras:

1. **O ator é um usuário que já existe**, achado por consulta de perfil. Nada de uuid fixo no
   arquivo nem no relatório, nada de criar conta em produção.
2. **Sem dado, o teste falha em SETUP** (`raise exception 'SETUP: …'`). "0 de 0" não é verde:
   o runner conta SETUP como não medido (exit 2), nunca como passou.
3. **O denominador é contado como o dono**, antes do `set local role`. O teste compara o que o
   papel lê com o que deveria ler, não só com zero.
4. **Prove a personificação**: `auth.uid()` tem de devolver o ator depois do `set_config`.
   Preencha os dois formatos de claim (`request.jwt.claims` e `request.jwt.claim.sub`).
5. **Matriz mínima**: o papel mais restrito, um intermediário com subordinado, o papel lateral
   (atendimento, suporte), o admin e uma conta **sem vínculo**. É a sem vínculo que pega o
   helper que trata lista vazia como "sem filtro".
6. **Nada de escrita.** O runner embrulha cada arquivo em `begin transaction read only; …
   rollback;`. Não escreva `begin`, `commit` nem DDL no arquivo.

## Rodar

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/testes-rls.sh" <pasta dos .test.sql>
```

Usa `$SUPABASE_DB_URL_RO` (ou `$SUPABASE_DB_URL`). Saída `PASSOU`, `FALHOU` ou `SETUP` por
arquivo; exit 0, 1 ou 2.

**O CI de PR não tem banco.** Esses testes rodam no job agendado de medição viva
(`templates/medicao-viva/`), contra produção, só leitura. No PR, o que roda é o gate de
migration.

## Prova de mordida: o teste precisa ficar vermelho

Teste que passa com a policy certa e com a policy aberta não testa nada. Antes de confiar num
teste novo, abra a policy e veja o vermelho:

```bash
SUPABASE_DB_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres \
  bash "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/testes-rls.sh" \
  --mordida "alter policy <policy> on public.<tabela> using (true)" <arquivo>.test.sql
```

`MORDEU` é o esperado. `NAO_MORDEU` quer dizer que o teste não olha o que você acha que olha.

**Só em banco local ou branch descartável.** `ALTER POLICY` dentro de transação pega lock
`ACCESS EXCLUSIVE` na tabela até o rollback: em produção, trava todo o tráfego dela enquanto o
teste roda. O script recusa host que não seja local sem `MORDIDA_BANCO_DESCARTAVEL=1`.
