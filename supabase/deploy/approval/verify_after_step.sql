-- READ-ONLY. Run after every approved step. Pass condition for steps that add structure only (every migration in the
-- plan): the row counts and the digests (owner_catch_up/digests.sql) are IDENTICAL to the values recorded in preflight,
-- and the schema roll-up equals the expected value for that step (see the approval document).
select 'auth.users' as t, count(*) as n from auth.users
union all select 'shops', count(*) from public.shops
union all select 'shop_memberships', count(*) from public.shop_memberships
union all select 'services', count(*) from public.services
union all select 'orders', count(*) from public.orders
union all select 'order_items', count(*) from public.order_items
union all select 'order_events', count(*) from public.order_events
union all select 'customer_files', count(*) from public.customer_files
order by 1;
-- advisor-style quick checks
select count(*) as definer_functions_without_search_path
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%');
select count(*) as public_tables_without_rls
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
