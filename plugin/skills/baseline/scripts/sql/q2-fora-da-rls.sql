-- baseline · Q2 — o que anon e authenticated podem num objeto de public e a RLS não segura.
-- Fragmento: incluído pelo estado-do-banco.sql (\ir) e rodado pelo allowlist-banco.py
-- (--privilegios), sempre dentro de transação read only. Mude a consulta só aqui.
-- Colunas: objeto, tipo, rls, papel, fora_da_rls, todos.
select c.relname as objeto,
       case c.relkind when 'r' then 'tabela' when 'v' then 'view' when 'm' then 'mat. view'
            when 'p' then 'particionada' end as tipo,
       c.relrowsecurity as rls,
       r.rolname as papel,
       string_agg(p.priv, ', ' order by p.ord)
         filter (where not (c.relkind in ('r', 'p') and c.relrowsecurity) or p.ord >= 5) as fora_da_rls,
       string_agg(p.priv, ', ' order by p.ord) as todos
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
 cross join (values ('anon'), ('authenticated')) r(rolname)
 cross join (values ('SELECT', 1), ('INSERT', 2), ('UPDATE', 3), ('DELETE', 4),
                    ('TRUNCATE', 5), ('REFERENCES', 6), ('TRIGGER', 7)) p(priv, ord)
 where c.relkind in ('r', 'v', 'm', 'p')
   and has_table_privilege(r.rolname, c.oid, p.priv)
 group by c.relname, c.relkind, c.relrowsecurity, r.rolname
having count(*) filter (where not (c.relkind in ('r', 'p') and c.relrowsecurity) or p.ord >= 5) > 0
 order by (c.relkind in ('r', 'p') and c.relrowsecurity), c.relkind, (r.rolname = 'anon') desc, 1;
