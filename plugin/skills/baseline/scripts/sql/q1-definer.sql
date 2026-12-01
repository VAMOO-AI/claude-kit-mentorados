-- baseline · Q1 — função SECURITY DEFINER de public que anon ou authenticated executam.
-- Fragmento: incluído pelo estado-do-banco.sql (\ir) e rodado pelo allowlist-banco.py
-- (--definer), sempre dentro de transação read only. Mude a consulta só aqui.
-- Colunas: funcao, dono, anon, autenticado, cita_chamador, usada_em_policy.
select p.oid::regprocedure                                    as funcao,
       pg_get_userbyid(p.proowner)                            as dono,
       has_function_privilege('anon', p.oid, 'execute')       as anon,
       has_function_privilege('authenticated', p.oid, 'execute') as autenticado,
       pg_get_functiondef(p.oid) ~* 'auth\.(uid|jwt|role)\(\)|request\.jwt' as cita_chamador,
       exists (select 1 from pg_policies x
                where coalesce(x.qual, '') || ' ' || coalesce(x.with_check, '')
                      ~ ('\m' || p.proname || '\M'))           as usada_em_policy
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prosecdef and p.prokind = 'f'
   and (has_function_privilege('anon', p.oid, 'execute')
        or has_function_privilege('authenticated', p.oid, 'execute'))
 order by 3 desc, 5, 1::text;
