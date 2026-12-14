-- =========================================================
-- 0028: pilot shop cap. A platform-wide maximum of 30 shops, enforced inside the database transaction that creates
-- a shop.   STATUS: written and tested locally; NOT applied to any database. Not in any staging step until you approve it.
--
-- Meaning of the limit: 30 shops in total across the platform (not 30 per owner).
--
-- How it works
--   * A BEFORE INSERT row trigger on public.shops covers every way a shop can be created (create_shop, any future
--     function, service-role inserts). It takes one transaction-scoped advisory lock, counts the shops, and refuses
--     the insert when the count has already reached the limit. The lock makes two simultaneous creations take
--     turns; the second one counts the first one's committed shop (read committed).
--   * The trigger refuses to run under REPEATABLE READ or SERIALIZABLE, because a transaction snapshot taken before
--     the lock could miss a shop committed meanwhile. PostgREST uses read committed, so the app is unaffected.
--   * The limit is the constant returned by public.pilot_shop_limit(). Changing it later is a new migration.
--   * Existing shops, memberships, orders and files are not touched. If more than 30 shops already exist, nothing is
--     deleted or disabled: the trigger only refuses NEW shops until the count falls below the limit.
--   * Updates and deletes of shops are not affected (the trigger is INSERT only).
-- Error: SQLSTATE QR001, a friendly message the owner app shows as it is. QR002 for the isolation level refusal.
-- Rollback: supabase/deploy/full_chain/rollback_0028.sql. Tests: supabase/tests/stage13_shop_cap_tests.sql and
-- supabase/tests/shop_cap/run_shop_cap.sh (real concurrent sessions).
-- =========================================================

create or replace function public.pilot_shop_limit()
returns integer
language sql
immutable
set search_path = public, pg_temp
as $$ select 30 $$;

create or replace function public.enforce_pilot_shop_cap()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_limit   integer := public.pilot_shop_limit();
  v_current bigint;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'Shops can only be created in a read committed transaction.' using errcode = 'QR002';
  end if;

  -- One lock for the whole platform. Held until this transaction ends, so a second creation waits here and then
  -- counts the shop the first one committed.
  perform pg_advisory_xact_lock(hashtextextended('qrquick.pilot_shop_cap', 0));

  select count(*) into v_current from public.shops;
  if v_current >= v_limit then
    raise exception 'QRquick is in a limited pilot and has reached its maximum of % shops. New shops cannot be created right now.', v_limit
      using errcode = 'QR001',
            hint = 'Existing shops are not affected.';
  end if;
  return new;
end;
$$;

revoke all on function public.pilot_shop_limit() from public, anon, authenticated;
revoke all on function public.enforce_pilot_shop_cap() from public, anon, authenticated;

drop trigger if exists shops_pilot_cap on public.shops;
create trigger shops_pilot_cap
  before insert on public.shops
  for each row execute function public.enforce_pilot_shop_cap();
