-- teste-rls · paridade: a RPC chamada pelo servidor (service_role) com o escopo do ator
-- devolve o mesmo que a RPC chamada com o JWT do ator.
--
-- Para quê: edge function, MCP ou job com cliente service_role que chama uma RPC SECURITY
-- INVOKER. Com service_role não há auth.uid(), e helper que devolve true para
-- "role = service_role" ou "jwt is null" FALHA ABERTO: o servidor lê tudo. O escopo tem de
-- ir por parâmetro, e este teste prova que o parâmetro reproduz o que o ator vê.
-- (secscan/references/checklist-incidentes.md, C2.5)
--
-- Roda pelo testes-rls.sh (begin transaction read only … rollback). Troque os <marcadores>;
-- se a RPC tem outros argumentos, passe os mesmos valores nas três chamadas.
-- Semântica do parâmetro de escopo: NULL = sem filtro (só para quem pode tudo); lista vazia =
-- nada. Tratar cardinality(p) = 0 como "sem filtro" é o achado que o bloco 2 pega.

-- 1. Paridade: service_role com o escopo do ator == JWT do ator.
do $$
declare
  v_ator   uuid;
  v_escopo text[];
  v_app    bigint;
  v_srv    bigint;
begin
  select p.<coluna_usuario> into v_ator
    from public.<tabela_de_perfis> p
   where p.<coluna_papel> = '<PAPEL_RESTRITO>' and p.<coluna_ativo>
   limit 1;
  if v_ator is null then
    raise exception 'SETUP: nenhum <PAPEL_RESTRITO> ativo';
  end if;
  -- o escopo que o servidor manda para este ator, calculado como o servidor calcula
  select array_agg(<codigo>) into v_escopo from public.<tabela_de_escopo> where <coluna_usuario> = v_ator;

  -- como o app: JWT do ator, sem parâmetro de escopo
  perform set_config('request.jwt.claims', json_build_object('sub', v_ator, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_ator::text, true);
  set local role authenticated;
  select count(*) into v_app from public.<rpc>();
  reset role;
  if v_app = 0 then
    raise exception 'SETUP: o ator não vê nada por <rpc>; sem denominador, paridade 0 = 0 não prova nada';
  end if;

  -- como o servidor: service_role, escopo por parâmetro
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  perform set_config('request.jwt.claim.sub', '', true);
  set local role service_role;
  select count(*) into v_srv from public.<rpc>(<parametro_escopo> => v_escopo);
  reset role;

  if v_srv <> v_app then
    raise exception 'FALHOU: <rpc> com service_role e o escopo do ator devolve %, o ator vê %', v_srv, v_app;
  end if;
  raise notice 'PASSOU: paridade de <rpc> (% linhas)', v_app;
end $$;

-- 2. Lista vazia é nada, não "sem filtro".
do $$
declare
  v_srv bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  set local role service_role;
  select count(*) into v_srv from public.<rpc>(<parametro_escopo> => '{}'::text[]);
  reset role;
  if v_srv <> 0 then
    raise exception 'FALHOU: <rpc> com escopo vazio devolve % linhas (lista vazia virou "sem filtro")', v_srv;
  end if;
  raise notice 'PASSOU: escopo vazio devolve 0 em <rpc>';
end $$;
