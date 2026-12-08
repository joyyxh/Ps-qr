-- ROLLBACK of the 0026 PROPOSAL. NOT APPROVED, NOT A MIGRATION. Restores place_order (2 overloads), quote_order and
-- request_client_key to their definitions at the end of the chain through 0025 (identical to what rehearse_chain.sh and
-- the staging catch-up produce), then drops _flood_guard. Changes no table and no row; privileges are kept because
-- CREATE OR REPLACE preserves them. Rate-limit counter rows already written stay in public.rate_limits (they expire;
-- purge_old_rate_limits() removes them). Tested by supabase/tests/flood/run_flood.sh (exact schema equality after rollback).
-- If the hosted definitions differ from the chain (check with supabase/proposals/capture_before_0026.sql, run read-only
-- just before applying), use the captured output instead of this file.
begin;
CREATE OR REPLACE FUNCTION public.place_order(p_shop_slug text, p_items jsonb, p_customer_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  return public._place_order_core(p_shop_slug, p_items, p_customer_note, 'cash');
end;
$function$
;
CREATE OR REPLACE FUNCTION public.place_order(p_shop_slug text, p_items jsonb, p_customer_note text, p_payment_method text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_result jsonb;
  v_order  public.orders%rowtype;
  v_shop   public.shops%rowtype;
begin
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
$function$
;
CREATE OR REPLACE FUNCTION public.quote_order(p_shop_slug text, p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_shop   public.shops%rowtype;
  v_priced jsonb;
begin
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
$function$
;
CREATE OR REPLACE FUNCTION public.request_client_key()
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  v_raw     text;
  v_headers json := null;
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
  v_ip := btrim(split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1));
  if v_ip = '' then
    v_ip := btrim(coalesce(v_headers->>'x-real-ip', v_headers->>'cf-connecting-ip', ''));
  end if;
  if v_ip = '' then
    return 'client:unknown';
  end if;
  -- Hash the address so the table never holds raw IP addresses.
  return 'ip:' || encode(sha256(convert_to(v_ip, 'UTF8')), 'hex');
end;
$function$
;

drop function if exists public._flood_guard(text, text, integer, integer, integer, integer);
commit;
