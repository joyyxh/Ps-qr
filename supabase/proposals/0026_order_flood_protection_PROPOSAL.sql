-- =========================================================
-- 0026 PROPOSAL: abuse protection for place_order and quote_order. NOT a migration. NOT in the approval packages.
-- It lives in supabase/proposals/ so that no migration runner picks it up. It is tested by the base harness
-- (suite stage12_flood) and waits for the owner's decisions in docs/DECISIONS.md.
--
-- Why a new design. On staging (workflow "Rate-limit identity probe", run 46146012770) the existing per-connection
-- limiter on track_order was bypassed completely by sending a different X-Forwarded-For (0 of 40 refused, against 10
-- of 40 for a plain caller) and by sending a different CF-Connecting-IP. The first X-Forwarded-For entry is chosen by
-- the caller, so a limit keyed on it is only a speed bump.
--
-- Three layers, strongest first:
--   1. PER SHOP (cannot be bypassed): at most c_shop_orders_per_hour order attempts per shop per hour. The key is the
--      shop, which the server looks up itself. A flood can fill this and block customers of that one shop for the
--      rest of the hour, but it cannot create unlimited orders, files or work for the shop owner.
--   2. PER ADDRESS (defence in depth): request_client_key() now uses the address that Supabase's own proxy
--      appended (the right-most X-Forwarded-For entry) instead of the one the caller wrote. THIS MUST BE PROVEN ON
--      STAGING BEFORE IT IS TRUSTED: see docs/STAGING_APPROVAL.md step S7. If the proof fails, drop layer 2 and keep layer 1.
--   3. quote_order becomes VOLATILE so it can count calls, with generous per-address and per-shop ceilings.
--
-- The numbers below are PROPOSED DEFAULTS, not decisions.
-- =========================================================

-- Layer 2: the client key. Right-most entry = the one added by the platform's proxy, not by the caller.
create or replace function public.request_client_key()
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_raw     text;
  v_headers json := null;
  v_chain   text;
  v_ip      text;
begin
  v_raw := current_setting('request.headers', true);
  if v_raw is not null and v_raw <> '' then
    begin
      v_headers := v_raw::json;
    exception when others then
      v_headers := null;
    end;
  end if;
  v_chain := coalesce(v_headers->>'x-forwarded-for', '');
  -- right-most non-empty entry
  select btrim(e) into v_ip
    from unnest(string_to_array(v_chain, ',')) with ordinality as t(e, n)
   where btrim(e) <> ''
   order by n desc
   limit 1;
  if v_ip is null or v_ip = '' then
    return 'client:unknown';
  end if;
  return 'ip:' || encode(sha256(convert_to(v_ip, 'UTF8')), 'hex');
end;
$$;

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
  if not public.consume_rate_limit(p_scope || ':' || public.request_client_key(), p_ip_limit, p_ip_window) then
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

-- Layer 1 and 2 on place_order. PROPOSED: 60 per address per hour, 200 per shop per hour.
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
  perform public._flood_guard('order', p_shop_slug, 60, 3600, 200, 3600);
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
  perform public._flood_guard('order', p_shop_slug, 60, 3600, 200, 3600);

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
  perform public._flood_guard('quote', p_shop_slug, 120, 60, 600, 60);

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
