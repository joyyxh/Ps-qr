-- =========================================================
-- 0025: security hardening found while reviewing the Supabase security advisor. NOT APPLIED anywhere.
-- Run AFTER 0001 to 0024. Safe to re-run. Changes no table, no column, no policy and no order logic.
--
--   1. (Removed from this migration.) A rate limit on place_order is NOT part of 0025. Testing on staging showed the
--      client key used by the existing limiter can be set by the caller, so a per-connection limit would not hold.
--      The replacement design is in supabase/proposals/0026_order_flood_protection_PROPOSAL.sql and waits for the
--      owner's decisions (docs/DECISIONS.md).
--   2. Every SECURITY DEFINER function that pins search_path to "public" now pins "public, pg_temp".
--      With pg_temp first (the default when it is not listed), a signed-in user could create a temporary
--      table with the same name as a real one. Every table in these functions is already schema-qualified,
--      so this is not exploitable today. It makes the guarantee hold if someone forgets a qualifier later.
--   3. Four trigger functions were executable through the REST API by anon and signed-in users. Calling
--      one directly always fails ("trigger functions can only be called as triggers"), so this is not a
--      risk, but there is no reason to expose them. EXECUTE is revoked. Triggers still fire: PostgreSQL
--      checks EXECUTE when a trigger is created, not when it fires.
--
-- Deliberately NOT changed (see docs/SECURITY_ADVISOR_REVIEW.md for each reason):
--   * place_order, quote_order and track_order stay public and unchanged here. Abuse protection for them is the
--     0026 proposal. quote_order is a read-only price lookup (STABLE); limiting it needs it to become VOLATILE,
--     which does not change how the app calls it (the app already calls every RPC with POST).
--   * is_shop_member, is_shop_owner and shop_folder_is_mine stay executable by signed-in users. Row level
--     security policies call them as the signed-in user, and they only ever answer about that user.
-- =========================================================

-- pg_temp last in the search_path of every SECURITY DEFINER function that pins exactly "public".
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as fn
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prosecdef
       and p.proconfig @> array['search_path=public']
       and not (p.proconfig @> array['search_path=public, pg_temp'])
  loop
    execute format('alter function %s set search_path = public, pg_temp', r.fn);
  end loop;
end $$;

-- Trigger functions are not part of the API.
revoke execute on function public.enforce_qrquick_minimum_order() from public, anon, authenticated;
revoke execute on function public.forbid_order_item_changes() from public, anon, authenticated;
revoke execute on function public.guard_order_changes() from public, anon, authenticated;
revoke execute on function public.guard_qrquick_payment_intent() from public, anon, authenticated;
