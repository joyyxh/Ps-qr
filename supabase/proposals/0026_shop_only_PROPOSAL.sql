-- =========================================================
-- 0026 SHOP-ONLY VARIANT (PROPOSAL). NOT a migration. NOT approved. NOT applied anywhere.
-- Derived from 0026_order_flood_protection_PROPOSAL.sql with the forwarded-address layer REMOVED:
--   * request_client_key() is NOT replaced, so track_order and every other caller keep today's behaviour.
--   * _flood_guard() skips the per-address check when its address limit is NULL (and this file always passes NULL).
--   * Only the per-shop caps remain: place_order 200 per shop per hour, quote_order 600 per shop per minute.
-- The per-shop key is the shop the server looks up itself, so no client-written header can change it.
-- Rollback: supabase/proposals/rollback_0026_PROPOSAL.sql (same script; it restores the originals exactly).
-- Tests: supabase/tests/flood/run_flood.sh (FL16 and later). Numbers are PROPOSED, see docs/OWNER_DECISIONS.md.
-- =========================================================

-- The guard used by place_order and quote_order. Raises SQLSTATE 54000 when a limit is hit. It counts attempts, not
-- successful orders, and a refused attempt still counts until the window ends.
create or replace function public._flood_guard(p_scope text, p_shop_slug text, p_ip_limit integer, p_ip_window integer, p_shop_limit integer, p_shop_window integer)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_shop_id uuid;
begin
  if p_ip_limit is not null
     and not public.consume_rate_limit(p_scope || ':' || public.request_client_key(), p_ip_limit, p_ip_window) then
    raise exception 'Too many requests from this connection. Wait a while and try again.' using errcode = '54000';
  end if;
  select id into v_shop_id from public.shops where slug = lower(trim(coalesce(p_shop_slug, '')));
  if v_shop_id is not null
     and not public.consume_rate_limit(p_scope || '-shop:' || v_shop_id::text, p_shop_limit, p_shop_window) then
    raise exception 'This shop is receiving a very high number of requests. Try again shortly.' using errcode = '54000';
  end if;
end;
$$;

revoke all on function public._flood_guard(text, text, integer, integer, integer, integer) from public, anon, authenticated;

-- Per-shop layer on place_order. PROPOSED: 200 per shop per hour.
create or replace function public.place_order(
  p_shop_slug text,
  p_items jsonb,
  p_customer_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._flood_guard('order', p_shop_slug, null, null, 200, 3600);
  return public._place_order_core(p_shop_slug, p_items, p_customer_note, 'cash');
end;
$$;

create or replace function public.place_order(
  p_shop_slug text,
  p_items jsonb,
  p_customer_note text,
  p_payment_method text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_result jsonb;
  v_order  public.orders%rowtype;
  v_shop   public.shops%rowtype;
begin
  perform public._flood_guard('order', p_shop_slug, null, null, 200, 3600);

  if p_payment_method not in ('cash', 'upi') then
    raise exception 'choose cash or upi payment' using errcode = '22023';
  end if;

  select * into v_shop from public.shops where slug = lower(trim(p_shop_slug));
  if not found then
    raise exception 'shop not found' using errcode = 'P0002';
  end if;
  if p_payment_method = 'upi' and v_shop.payment_qr_path is null then
    raise exception 'this shop has not configured UPI payment yet' using errcode = '22023';
  end if;

  v_result := public._place_order_core(p_shop_slug, p_items, p_customer_note, p_payment_method);

  select * into v_order from public.orders where tracking_code = v_result->>'tracking_code';

  return v_result || jsonb_build_object(
    'payment_method', v_order.customer_payment_method,
    'payment_status', v_order.payment_status,
    'cash_payment_timing', v_shop.cash_payment_timing
  );
end;
$$;

revoke execute on function public.place_order(text, jsonb, text) from public;
grant  execute on function public.place_order(text, jsonb, text) to anon, authenticated;
revoke execute on function public.place_order(text, jsonb, text, text) from public;
grant  execute on function public.place_order(text, jsonb, text, text) to anon, authenticated;

-- Layer 3: quote_order. Same body as 0001, now VOLATILE so it can count. PROPOSED: 120 per address per minute,
-- 600 per shop per minute. The app already calls every function with POST, so VOLATILE changes nothing for callers.
create or replace function public.quote_order(p_shop_slug text, p_items jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_shop   public.shops%rowtype;
  v_priced jsonb;
begin
  perform public._flood_guard('quote', p_shop_slug, null, null, 600, 60);

  select * into v_shop from public.shops where slug = lower(trim(p_shop_slug));
  if not found then
    raise exception 'shop not found' using errcode = 'P0002';
  end if;
  if not v_shop.is_open then
    raise exception 'shop is closed' using errcode = 'P0001';
  end if;

  v_priced := public._price_order_items(v_shop.id, p_items);
  return jsonb_build_object(
    'shop_name',   v_shop.name,
    'total_paise', (v_priced->>'total_paise')::bigint,
    'items',       v_priced->'items'
  );
end;
$$;

revoke execute on function public.quote_order(text, jsonb) from public;
grant  execute on function public.quote_order(text, jsonb) to anon, authenticated;
