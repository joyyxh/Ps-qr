-- READ-ONLY. Run immediately BEFORE applying the 0026 proposal and keep the output: it is the rollback script.
-- Replaying these definitions (then `drop function public._flood_guard(text,text,integer,integer,integer,integer);`)
-- restores the functions the proposal replaces. It changes no table and no row.
select string_agg(pg_get_functiondef(p.oid) || ';', E'\n\n' order by p.proname)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('request_client_key', 'place_order', '_place_order_core', 'quote_order');
