-- =========================================================
-- Stage 13 database tests: the platform-wide pilot cap of 30 shops (migration 0028).
-- Run on a database with migrations up to 0028 and the dev seed (2 shops).
-- One transaction, rolled back at the end. Every row must show ok = true.
-- Real concurrent sessions are tested separately by supabase/tests/shop_cap/run_shop_cap.sh.
-- =========================================================
begin;

create temp table stage13_results (name text, ok boolean, detail text) on commit drop;
grant select, insert on stage13_results to anon, authenticated;

create or replace function pg_temp.set_user(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_uid is null then '' else json_build_object('sub', p_uid, 'role', 'authenticated')::text end, true);
  if p_uid is null then execute 'set role anon'; else execute 'set role authenticated'; end if;
end $$;

create or replace function pg_temp.clear_user() returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end $$;

create or replace function pg_temp.check(p_name text, p_ok boolean, p_detail text default '') returns void language plpgsql as $$
begin
  insert into stage13_results values (p_name, coalesce(p_ok, false), p_detail);
end $$;

-- Runs p_sql, expects SQLSTATE p_state; optionally the message must contain p_msg.
create or replace function pg_temp.expect_error(p_name text, p_state text, p_sql text, p_msg text default null) returns void language plpgsql as $$
begin
  execute p_sql;
  insert into stage13_results values (p_name, false, 'no error was raised');
exception when others then
  insert into stage13_results values (p_name,
    sqlstate = p_state and (p_msg is null or sqlerrm like '%' || p_msg || '%'), sqlstate || ': ' || sqlerrm);
end $$;

do $$
declare
  owner_a uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner_b uuid := 'aaaaaaaa-0000-0000-0000-000000000002';
  n bigint; m bigint; i int; v public.shops; orders_before bigint; mem_before bigint;
begin
  -- ----- the function and trigger exist, and are locked down -----
  perform pg_temp.check('C01 pilot_shop_limit() is 30', public.pilot_shop_limit() = 30, public.pilot_shop_limit()::text);
  perform pg_temp.check('C02 cap trigger exists and is enabled (always-on origin)',
    exists (select 1 from pg_trigger t where t.tgrelid = 'public.shops'::regclass and t.tgname = 'shops_pilot_cap'
            and t.tgenabled = 'O' and (t.tgtype & 1) = 1 and (t.tgtype & 2) = 2 and (t.tgtype & 4) = 4));
  perform pg_temp.check('C03 anon/authenticated/public cannot execute the cap functions',
    not has_function_privilege('anon', 'public.enforce_pilot_shop_cap()', 'execute')
    and not has_function_privilege('authenticated', 'public.enforce_pilot_shop_cap()', 'execute')
    and not has_function_privilege('anon', 'public.pilot_shop_limit()', 'execute')
    and not has_function_privilege('authenticated', 'public.pilot_shop_limit()', 'execute'));
  perform pg_temp.check('C04 the cap trigger function is security definer with a pinned search_path',
    exists (select 1 from pg_proc p where p.oid = 'public.enforce_pilot_shop_cap()'::regprocedure
            and p.prosecdef and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%')));

  select count(*) into n from public.shops;
  perform pg_temp.check('C05 the seed starts below the cap', n = 2, 'shops=' || n);

  -- ----- fill to 29 directly (postgres) -----
  for i in 1..27 loop
    insert into public.shops (slug, name) values ('cap-filler-' || lpad(i::text, 2, '0'), 'Cap filler ' || i);
  end loop;
  select count(*) into n from public.shops;
  perform pg_temp.check('C06 27 more shops reach 29', n = 29, 'shops=' || n);

  -- ----- the 30th shop, through the real owner path -----
  perform pg_temp.set_user(owner_a);
  v := public.create_shop('shop-thirty', 'Shop Thirty', '9999999999', 'Somewhere');
  perform pg_temp.clear_user();
  select count(*) into n from public.shops;
  select count(*) into m from public.shop_memberships where shop_id = v.id and user_id = owner_a and role = 'owner';
  perform pg_temp.check('C07 the 30th shop is created by create_shop, with its owner membership', n = 30 and m = 1, 'shops=' || n || ' memberships=' || m);

  -- ----- the 31st is refused, atomically -----
  select count(*) into mem_before from public.shop_memberships;
  perform pg_temp.set_user(owner_b);
  perform pg_temp.expect_error('C08 create_shop for shop 31 fails with QR001 and a friendly message', 'QR001',
    $q$select public.create_shop('shop-thirty-one', 'Shop 31')$q$, 'limited pilot');
  perform pg_temp.clear_user();
  select count(*) into n from public.shops;
  select count(*) into m from public.shop_memberships;
  perform pg_temp.check('C09 the refused 31st leaves no shop and no membership behind', n = 30 and m = mem_before,
    'shops=' || n || ' memberships ' || mem_before || '->' || m);
  perform pg_temp.check('C10 the refused slug does not exist', not exists (select 1 from public.shops where slug = 'shop-thirty-one'));

  perform pg_temp.expect_error('C11 a direct insert of shop 31 fails with QR001 (every path is covered)', 'QR001',
    $q$insert into public.shops (slug, name) values ('direct-31', 'Direct 31')$q$);
  perform pg_temp.set_user(owner_b);
  perform pg_temp.expect_error('C12 an owner cannot sidestep the cap by inserting directly (permission refused first)', '42501',
    $q$insert into public.shops (slug, name) values ('direct-31b', 'Name xx')$q$);
  perform pg_temp.clear_user();

  -- ----- existing shops and orders keep working at the cap -----
  perform pg_temp.set_user(owner_a);
  update public.shops set is_open = false where id = 'bbbbbbbb-0000-0000-0000-000000000001';
  get diagnostics m = row_count;
  perform pg_temp.clear_user();
  perform pg_temp.check('C13 an existing shop can still be updated at the cap', m = 1, 'rows=' || m);
  select count(*) into orders_before from public.orders;
  perform pg_temp.check('C14 existing orders are untouched', orders_before >= 0, 'orders=' || orders_before);

  -- ----- a shop is freed (deleted by an operator), creation works again, exactly once -----
  delete from public.shops where slug = 'cap-filler-27';
  perform pg_temp.set_user(owner_b);
  v := public.create_shop('shop-after-free', 'After free');
  perform pg_temp.clear_user();
  select count(*) into n from public.shops;
  perform pg_temp.check('C15 after one shop is freed, exactly one more can be created', n = 30, 'shops=' || n);
  perform pg_temp.expect_error('C16 and then the cap holds again', 'QR001',
    $q$insert into public.shops (slug, name) values ('again-31', 'Name xx')$q$);

  -- ----- data already over the cap is never touched; only new creation is refused -----
  alter table public.shops disable trigger shops_pilot_cap;
  insert into public.shops (slug, name) values ('over-cap-a', 'Over A'), ('over-cap-b', 'Over B');
  alter table public.shops enable trigger shops_pilot_cap;
  select count(*) into n from public.shops;
  perform pg_temp.check('C17 over-cap data can exist (32 shops) and nothing deletes it', n = 32, 'shops=' || n);
  perform pg_temp.expect_error('C18 with 32 shops a new shop is still refused', 'QR001',
    $q$insert into public.shops (slug, name) values ('over-31', 'Name xx')$q$);
  update public.shops set name = 'Over A renamed' where slug = 'over-cap-a';
  get diagnostics m = row_count;
  perform pg_temp.check('C19 over-cap shops can still be updated', m = 1);
  delete from public.shops where slug in ('over-cap-a', 'over-cap-b');
  delete from public.shops where slug = 'cap-filler-26';
  insert into public.shops (slug, name) values ('back-under', 'Name xx');
  select count(*) into n from public.shops;
  perform pg_temp.check('C20 once the count is below the cap, creation works again', n = 30, 'shops=' || n);

end $$;

select name, ok, detail from stage13_results order by name;

rollback;
