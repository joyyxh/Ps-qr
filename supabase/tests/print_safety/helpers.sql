-- LOCAL OR CI THROWAWAY DATABASE ONLY. Test helpers for the print-safety tests.
-- Everything here is synthetic: a development-seed shop, a fixture file row, a fake agent token.
-- No real printer, no real customer order and no connected environment is involved.
-- Loaded into a scratch copy of the base template (see run_print_safety.sh).
create schema if not exists pt;
grant usage on schema pt to public;

create or replace function pt.owner() returns uuid language sql immutable as $$ select 'aaaaaaaa-0000-0000-0000-000000000001'::uuid $$;
create or replace function pt.token() returns text language sql immutable as $$ select repeat('ab', 32) $$;

create or replace function pt.agent_ready() returns void language plpgsql as $$
begin
  insert into public.print_agents (shop_id, name, platform, token_hash, chosen_printer)
  select 'bbbbbbbb-0000-0000-0000-000000000001', 'synthetic-agent', 'linux', pt.token(), 'SYNTHETIC-PRINTER'
   where not exists (select 1 from public.print_agents where token_hash = pt.token());
end $$;

-- A customer places an order for one fixture file; the owner marks it paid (cash) and approves it.
-- Returns the order id. No job exists yet.
create or replace function pt.new_paid_approved_order(p_tag text) returns uuid language plpgsql as $$
declare
  v_file uuid := gen_random_uuid();
  v_res jsonb; v_order uuid;
begin
  insert into public.customer_files (id, shop_id, storage_path, mime_type, size_bytes, page_count, original_name)
  values (v_file, 'bbbbbbbb-0000-0000-0000-000000000001',
          'bbbbbbbb-0000-0000-0000-000000000001/' || v_file || '.pdf', 'application/pdf', 1024, 2, p_tag || '.pdf');
  perform set_config('request.jwt.claims', '', true);
  execute 'set role anon';
  v_res := public.place_order('demo-xerox',
    jsonb_build_array(jsonb_build_object('service_id', 'cccccccc-0000-0000-0000-000000000001',
      'file_id', v_file, 'copies', 1, 'colour', false, 'duplex', false)), 'pt-' || p_tag);
  execute 'reset role';
  select id into v_order from public.orders where tracking_code = v_res->>'tracking_code';
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.set_order_payment(v_order, 'set_paid', 'cash');
  update public.orders set status = 'approved' where id = v_order;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return v_order;
end $$;

-- Owner presses "Send to printer": creates the job and moves the order to printing.
create or replace function pt.send_to_printer(p_order uuid) returns uuid language plpgsql as $$
declare v_job uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.approve_order_for_print(p_order);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  select id into v_job from public.print_jobs where order_id = p_order order by attempt desc limit 1;
  return v_job;
end $$;

create or replace function pt.refund(p_order uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.set_order_payment(p_order, 'refund');
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end $$;

create or replace function pt.claim() returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  execute 'set role service_role';
  v := public.agent_claim_next_job(pt.token());
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- Returns 'ok' or the error message ('lease_lost' is what the agent worker treats as "do not print").
create or replace function pt.mark_printing(p_job uuid, p_attempt integer default 1) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  execute 'set role service_role';
  perform public.agent_mark_printing(pt.token(), p_job, p_attempt);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
exception when others then
  execute 'reset role';
  return sqlerrm;
end $$;

create or replace function pt.retry(p_job uuid, p_confirm boolean default true) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.retry_print_job(p_job, p_confirm);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
exception when others then
  execute 'reset role';
  return sqlerrm;
end $$;

create or replace function pt.job_status(p_job uuid) returns text language sql stable as
$$ select status from public.print_jobs where id = p_job $$;

create or replace function pt.refund_msg(p_order uuid) returns text language plpgsql as $$
begin
  perform pt.refund(p_order);
  return 'ok';
exception when others then
  execute 'reset role';
  return sqlerrm;
end $$;

create or replace function pt.set_auto(p_on boolean) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.set_auto_print('bbbbbbbb-0000-0000-0000-000000000001', p_on);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end $$;

create or replace function pt.finish(p_job uuid, p_outcome text, p_attempt integer default 1) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  execute 'set role service_role';
  perform public.agent_finish_job(pt.token(), p_job, p_attempt, p_outcome);
  execute 'reset role';
  return 'ok';
exception when others then
  execute 'reset role';
  return sqlerrm;
end $$;

create or replace function pt.revoke_agent() returns void language plpgsql as $$
declare v uuid;
begin
  select id into v from public.print_agents where token_hash = pt.token();
  perform set_config('request.jwt.claims', json_build_object('sub', pt.owner(), 'role', 'authenticated')::text, true);
  execute 'set role authenticated';
  perform public.revoke_print_agent(v);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  update public.print_agents set revoked_at = null where id = v;
end $$;

-- As the service role (the edge functions' role), set an order's status directly.
create or replace function pt.service_set_status(p_order uuid, p_status text) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  execute 'set role service_role';
  update public.orders set status = p_status where id = p_order;
  execute 'reset role';
  return 'ok';
exception when others then
  execute 'reset role';
  return sqlerrm;
end $$;
