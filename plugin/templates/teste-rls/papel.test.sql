-- teste-rls · o que um papel lê de <tabela>, com o denominador ao lado.
--
-- Modelo para o projeto copiar (um arquivo por tabela ou por papel, em <pasta>/*.test.sql).
-- Roda pelo testes-rls.sh da baseline, que embrulha cada arquivo em
-- `begin transaction read only; … rollback;`: não escreva begin, commit nem DDL aqui.
--
-- Regras (baseline/references/teste-rls-por-papel.md):
--   · O ator é um usuário EXISTENTE do papel, achado por consulta. O id não vai para o
--     relatório nem para o arquivo.
--   · Sem dado, o teste falha em SETUP: "0 de 0" não prova nada, e foi assim que um pentest
--     deu falso positivo (a conta de teste não tinha linha nenhuma).
--   · O denominador é contado como o dono, ANTES de trocar de papel.
--   · Matriz mínima: o papel mais restrito, um intermediário com subordinado, o atendimento
--     (ou papel lateral), o admin e uma conta SEM vínculo. É a conta sem vínculo que pega o
--     helper que falha aberto (lista vazia tratada como "sem filtro").
--   · Troque os <marcadores>. O esperado de cada papel é decisão do produto: escreva-o.

-- 1. Papel restrito: vê exatamente as linhas dele.
do $$
declare
  v_ator uuid;
  v_dele bigint;
  v_ve   bigint;
begin
  select p.<coluna_usuario> into v_ator
    from public.<tabela_de_perfis> p
   where p.<coluna_papel> = '<PAPEL_RESTRITO>' and p.<coluna_ativo>
     and exists (select 1 from public.<tabela> t where t.<coluna_dono> = p.<coluna_usuario>)
   limit 1;
  if v_ator is null then
    raise exception 'SETUP: nenhum <PAPEL_RESTRITO> ativo com linha em <tabela>; sem denominador, não mede';
  end if;

  select count(*) into v_dele from public.<tabela> where <coluna_dono> = v_ator;

  -- os dois formatos de claim: auth.uid() atual lê request.jwt.claims, o antigo lê .claim.sub
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_ator, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  perform set_config('request.jwt.claim.sub', v_ator::text, true);
  set local role authenticated;
  if auth.uid() is distinct from v_ator then
    raise exception 'SETUP: auth.uid() não virou o ator; a personificação falhou';
  end if;
  select count(*) into v_ve from public.<tabela>;
  reset role;

  if v_ve <> v_dele then
    raise exception 'FALHOU: <PAPEL_RESTRITO> vê % linhas de <tabela>, e são % dele', v_ve, v_dele;
  end if;
  raise notice 'PASSOU: <PAPEL_RESTRITO> vê % de % dele em <tabela>', v_ve, v_dele;
end $$;

-- 2. Conta sem vínculo (sem carteira, sem organização): vê 0 de N que existem.
do $$
declare
  v_ator  uuid;
  v_total bigint;
  v_ve    bigint;
begin
  select count(*) into v_total from public.<tabela>;
  if v_total = 0 then
    raise exception 'SETUP: <tabela> está vazia; 0 lido não prova nada';
  end if;
  select p.<coluna_usuario> into v_ator
    from public.<tabela_de_perfis> p
   where p.<coluna_ativo>
     and not exists (select 1 from public.<tabela_de_vinculo> v where v.<coluna_usuario> = p.<coluna_usuario>)
   limit 1;
  if v_ator is null then
    raise exception 'SETUP: nenhuma conta ativa sem vínculo; crie uma no banco local, não em produção';
  end if;

  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_ator, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  perform set_config('request.jwt.claim.sub', v_ator::text, true);
  set local role authenticated;
  select count(*) into v_ve from public.<tabela>;
  reset role;

  if v_ve <> 0 then
    raise exception 'FALHOU: conta sem vínculo vê % de % linhas de <tabela> (fail-open)', v_ve, v_total;
  end if;
  raise notice 'PASSOU: conta sem vínculo vê 0 de % em <tabela>', v_total;
end $$;
