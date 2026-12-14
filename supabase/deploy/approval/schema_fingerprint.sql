-- READ-ONLY. One SELECT. Safe to run on staging or production (it changes nothing and reads no personal data).
-- Produces one row per object: class | object | md5 of its definition. Run it on the live project and on a local
-- database built from the migration files, then compare with compare_fingerprint.py. Same migrations, same rows.
-- Covers: tables and columns, constraints, indexes, row level security flag, policies (public and storage.objects),
-- functions (body without comments, security, volatility, settings, whether anon and signed-in users may execute), triggers on public tables, and row counts.
with
cols as (
  select 'columns' as class, c.table_name::text as object,
         md5(string_agg(c.column_name || ':' || c.data_type || ':' || c.is_nullable || ':' || coalesce(regexp_replace(c.column_default, 'nextval\([^)]*\)', 'nextval', 'g'), ''), ',' order by c.column_name)) as h
    from information_schema.columns c
    join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
   where c.table_schema = 'public'
   group by c.table_name
),
cons as (
  select 'constraints', cl.relname::text || '.' || co.conname::text, md5(pg_get_constraintdef(co.oid))
    from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_namespace n on n.oid = cl.relnamespace
   where n.nspname = 'public'
),
idx as (
  select 'indexes', i.indexname::text, md5(regexp_replace(i.indexdef, '^CREATE (UNIQUE )?INDEX \S+ ON ', 'CREATE \1INDEX ON '))
    from pg_indexes i where i.schemaname = 'public'
),
rls as (
  select 'rls', c.relname::text, md5(c.relrowsecurity::text || c.relforcerowsecurity::text)
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
),
pol as (
  select 'policies', p.schemaname::text || '.' || p.tablename::text || '.' || p.policyname::text,
         md5(p.cmd || ':' || p.permissive || ':' || array_to_string(p.roles, ',') || ':' || coalesce(p.qual, '') || ':' || coalesce(p.with_check, ''))
    from pg_policies p where p.schemaname = 'public' or (p.schemaname = 'storage' and p.tablename = 'objects')
),
fn as (
  select 'functions', p.oid::regprocedure::text,
         md5(p.prosecdef::text || ':' || p.provolatile::text || ':' || coalesce(array_to_string(p.proconfig, ','), '') || ':' ||
             regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g') || ':' ||
             has_function_privilege('anon', p.oid, 'execute')::text || has_function_privilege('authenticated', p.oid, 'execute')::text)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prokind = 'f'
),
trg as (
  select 'triggers', c.relname::text || '.' || t.tgname::text, md5(regexp_replace(pg_get_triggerdef(t.oid), 'ON \S+ ', 'ON x ', 'g'))
    from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
   where not t.tgisinternal and n.nspname = 'public'
),
rows_ as (
  select 'rowcount', c.relname::text,
         (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', c.relname), false, true, '')))[1]::text
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
)
select class || '|' || object || '|' || h as line from (
  select * from cols union all select * from cons union all select * from idx union all select * from rls
  union all select * from pol union all select * from fn union all select * from trg union all select * from rows_
) x
order by line collate "C";
