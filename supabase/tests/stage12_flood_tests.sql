-- =========================================================
-- Stage 12 database tests: the order flood protection PROPOSAL (supabase/proposals/0026_order_flood_protection_PROPOSAL.sql).
-- Run by the base harness on a copy of the template with the proposal applied. One transaction, rolled back.
-- =========================================================
begin;

create temp table stage12_results (name text, ok boolean, detail text) on commit drop;
grant select, insert on stage12_results to anon, authenticated;

create or replace function pg_temp.check(p_name text, p_ok boolean, p_detail text default '') returns void language plpgsql as $$
begin insert into stage12_results values (p_name, coalesce(p_ok, false), p_detail); end $$;

create or replace function pg_temp.sqlstate_of(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'none';
exception when others then return sqlstate; end $$;
grant execute on function pg_temp.sqlstate_of(text) to anon, authenticated;

create or replace function pg_temp.as_anon(p_xff text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.headers', case when p_xff is null then '{}' else json_build_object('x-forwarded-for', p_xff)::text end, true);
  perform set_config('request.jwt.claims', '', true);
  execute 'set local role anon';
  r := pg_temp.sqlstate_of(p_sql);
  execute 'reset role';
  return r;
end $$;

create or replace function pg_temp.key_for(p_xff text) returns text language plpgsql as $$
begin
  perform set_config('request.headers', case when p_xff is null then '{}' else json_build_object('x-forwarded-for', p_xff)::text end, true);
  return public.request_client_key();
end $$;

create or replace function pg_temp.hash_key(p_ip text) returns text language sql as $$
  select 'ip:' || encode(sha256(convert_to(p_ip, 'UTF8')), 'hex') $$;

do $$
declare
  shop_a public.shops%rowtype;
  shop_b public.shops%rowtype;
begin
  select * into shop_a from public.shops order by created_at limit 1;
  select * into shop_b from public.shops where id <> shop_a.id order by created_at limit 1;

  -- ----- the client key -----
  perform pg_temp.check('F01 the key is the right-most address, not the one the caller wrote first',
    pg_temp.key_for('1.1.1.1, 9.9.9.9') = pg_temp.hash_key('9.9.9.9')
    and pg_temp.key_for('spoof-a, 9.9.9.9') = pg_temp.key_for('spoof-b, 9.9.9.9'));
  perform pg_temp.check('F02 a different real address gives a different key', pg_temp.key_for('spoof-a, 9.9.9.9') <> pg_temp.key_for('spoof-a, 8.8.8.8'));
  perform pg_temp.check('F03 no header gives the unknown key, an empty entry is skipped',
    pg_temp.key_for(null) = 'client:unknown' and pg_temp.key_for('7.7.7.7, ') = pg_temp.hash_key('7.7.7.7'));
  perform pg_temp.check('F04 the raw address is never stored in the key', pg_temp.key_for('9.9.9.9') not like '%9.9.9.9%');

  -- ----- place_order: per address -----
  insert into public.rate_limits (key, window_start, hits) values ('order:' || pg_temp.hash_key('9.9.9.9'), now(), 60);
  perform pg_temp.check('F05 an address over 60 orders an hour is refused (4-argument)',
    pg_temp.as_anon('spoof-1, 9.9.9.9', format($q$select public.place_order(%L, '[]'::jsonb, null, 'cash')$q$, shop_a.slug)) = '54000');
  perform pg_temp.check('F06 changing the first X-Forwarded-For entry does not escape the limit',
    pg_temp.as_anon('totally-different, 9.9.9.9', format($q$select public.place_order(%L, '[]'::jsonb, null)$q$, shop_a.slug)) = '54000');
  perform pg_temp.check('F07 another real address is not limited',
    pg_temp.as_anon('spoof-1, 8.8.8.8', format($q$select public.place_order(%L, '[]'::jsonb, null, 'cash')$q$, shop_a.slug)) <> '54000');

  -- ----- place_order: per shop -----
  insert into public.rate_limits (key, window_start, hits) values ('order-shop:' || shop_a.id::text, now(), 200);
  perform pg_temp.check('F08 a shop over 200 order attempts an hour refuses everyone, whatever the address',
    pg_temp.as_anon('1.2.3.4, 5.6.7.8', format($q$select public.place_order(%L, '[]'::jsonb, null, 'cash')$q$, shop_a.slug)) = '54000'
    and pg_temp.as_anon(null, format($q$select public.place_order(%L, '[]'::jsonb, null, 'cash')$q$, shop_a.slug)) = '54000');
  perform pg_temp.check('F09 other shops are not affected by one shop being flooded',
    shop_b.id is null or pg_temp.as_anon('1.2.3.4, 5.6.7.8', format($q$select public.place_order(%L, '[]'::jsonb, null, 'cash')$q$, shop_b.slug)) <> '54000');
  perform pg_temp.check('F10 an unknown shop still reaches the shop lookup',
    pg_temp.as_anon('1.2.3.4, 4.4.4.4', $q$select public.place_order('no-such-shop', '[]'::jsonb, null, 'cash')$q$) = 'P0002');

  -- ----- quote_order -----
  perform pg_temp.check('F11 quote_order is VOLATILE and still public',
    (select provolatile = 'v' from pg_proc where oid = 'public.quote_order(text,jsonb)'::regprocedure)
    and has_function_privilege('anon', 'public.quote_order(text,jsonb)', 'execute'));
  perform pg_temp.check('F12 an unknown shop still gives the same error as before',
    pg_temp.as_anon('1.2.3.4, 3.3.3.3', $q$select public.quote_order('no-such-shop', '[]'::jsonb)$q$) = 'P0002');
  insert into public.rate_limits (key, window_start, hits) values ('quote:' || pg_temp.hash_key('2.2.2.2'), now(), 120);
  perform pg_temp.check('F13 an address over 120 quotes a minute is refused, whatever it writes first',
    pg_temp.as_anon('x, 2.2.2.2', format($q$select public.quote_order(%L, '[]'::jsonb)$q$, shop_b.slug)) = '54000');
  insert into public.rate_limits (key, window_start, hits) values ('quote-shop:' || shop_b.id::text, now(), 600);
  perform pg_temp.check('F14 a shop over 600 quotes a minute refuses quotes from any address',
    pg_temp.as_anon('x, 6.6.6.6', format($q$select public.quote_order(%L, '[]'::jsonb)$q$, shop_b.slug)) = '54000');

  -- ----- closed to the outside -----
  perform pg_temp.check('F15 the guard is not callable by app roles',
    not has_function_privilege('anon', 'public._flood_guard(text,text,integer,integer,integer,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public._flood_guard(text,text,integer,integer,integer,integer)', 'execute'));
  perform pg_temp.check('F16 both place_order overloads stay public',
    has_function_privilege('anon', 'public.place_order(text,jsonb,text,text)', 'execute')
    and has_function_privilege('anon', 'public.place_order(text,jsonb,text)', 'execute'));
  perform pg_temp.check('F17 the new definer functions pin their search_path',
    (select bool_and(p.proconfig @> array['search_path=public, pg_temp']) from pg_proc p
      where p.oid in ('public._flood_guard(text,text,integer,integer,integer,integer)'::regprocedure, 'public.quote_order(text,jsonb)'::regprocedure)));
end $$;

select name, ok, detail from stage12_results order by name;

rollback;
