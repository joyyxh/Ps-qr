-- Rollback for the 0027 print-eligibility PROPOSAL. Scratch/local use only until a migration is approved.
-- Restores the 0010 + 0018 behaviour: the four function bodies below are copied verbatim from those files.
-- Jobs the new trigger cancelled are converted to 'failed' first (the old check rejects 'cancelled');
-- error_code 'order_not_printable' is kept so the owner can still see why.
begin;
drop trigger if exists orders_cancel_unprintable_jobs on public.orders;
update public.print_jobs set status = 'failed' where status = 'cancelled';
alter table public.print_jobs drop constraint print_jobs_status_check;
alter table public.print_jobs add constraint print_jobs_status_check
  check (status in ('queued', 'claimed', 'printing', 'sent', 'failed', 'needs_check'));

create or replace function public.agent_claim_next_job(p_token_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_agent public.print_agents%rowtype;
  v_job   public.print_jobs%rowtype;
  v_file  public.customer_files%rowtype;
  v_name  text;
begin
  v_agent := public.agent_for_token(p_token_hash);
  update public.print_agents set last_seen_at = now() where id = v_agent.id;
  perform public.recover_expired_print_jobs(v_agent.shop_id);

  select j.* into v_job
    from public.print_jobs j
   where j.shop_id = v_agent.shop_id
     and j.status = 'queued'
     and exists (
       select 1 from public.customer_files f
        where f.id = j.file_id and f.storage_deleted_at is null
     )
   order by j.created_at
   for update skip locked
   limit 1;
  if not found then
    return null;
  end if;

  update public.print_jobs
     set status = 'claimed',
         agent_id = v_agent.id,
         claim_count = claim_count + 1,
         lease_until = now() + interval '2 minutes',
         updated_at = now()
   where id = v_job.id
  returning * into v_job;

  select * into v_file from public.customer_files where id = v_job.file_id;
  select file_name into v_name from public.order_items where id = v_job.order_item_id;

  return jsonb_build_object(
    'job_id', v_job.id,
    'attempt', v_job.attempt,
    'lease_until', v_job.lease_until,
    'storage_path', v_file.storage_path,
    'mime_type', v_file.mime_type,
    'size_bytes', v_file.size_bytes,
    'file_name', coalesce(v_name, 'QRquick job'),
    'settings', v_job.settings,
    'printer', v_agent.chosen_printer
  );
end;
$$;

create or replace function public.agent_mark_printing(p_token_hash text, p_job_id uuid, p_attempt integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_agent public.print_agents%rowtype;
  v_job   public.print_jobs%rowtype;
begin
  v_agent := public.agent_for_token(p_token_hash);
  select * into v_job from public.print_jobs where id = p_job_id for update;
  if not found or v_job.agent_id is distinct from v_agent.id or v_job.attempt <> p_attempt
     or v_job.status <> 'claimed' or v_job.lease_until <= now() then
    raise exception 'lease_lost' using errcode = 'P0001';
  end if;
  update public.print_jobs
     set status = 'printing', lease_until = now() + interval '3 minutes', updated_at = now()
   where id = p_job_id;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.retry_print_job(p_job_id uuid, p_confirm_may_have_printed boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job     public.print_jobs%rowtype;
  v_status  text;
  v_payment text;
  v_attempt integer;
  v_new_id  uuid;
begin
  select * into v_job from public.print_jobs where id = p_job_id for update;
  if not found then
    raise exception 'print job not found' using errcode = 'P0002';
  end if;
  if auth.uid() is null or not public.is_shop_owner(v_job.shop_id) then
    raise exception 'only the shop owner can print again' using errcode = '42501';
  end if;
  if v_job.status not in ('failed', 'needs_check') then
    raise exception 'only a failed or unclear print job can be printed again' using errcode = '22023';
  end if;
  if v_job.status = 'needs_check' and not coalesce(p_confirm_may_have_printed, false) then
    raise exception 'this job may already have printed. Check the printer, then confirm to print again'
      using errcode = '22023';
  end if;

  select status, payment_status into v_status, v_payment from public.orders where id = v_job.order_id;
  if v_status <> 'printing' or v_payment <> 'paid' then
    raise exception 'the order must be printing and paid' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.print_jobs
     where order_item_id = v_job.order_item_id and status in ('queued', 'claimed', 'printing')
  ) then
    raise exception 'this file is already waiting to print' using errcode = '22023';
  end if;
  select coalesce(max(attempt), 0) + 1 into v_attempt
    from public.print_jobs where order_item_id = v_job.order_item_id;

  insert into public.print_jobs (shop_id, order_id, order_item_id, file_id, attempt, settings, created_by)
  values (v_job.shop_id, v_job.order_id, v_job.order_item_id, v_job.file_id, v_attempt, v_job.settings, auth.uid())
  returning id into v_new_id;

  return jsonb_build_object('job_id', v_new_id, 'attempt', v_attempt);
end;
$$;

create or replace function public._queue_order_for_print(p_order_id uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order   public.orders%rowtype;
  v_item    public.order_items%rowtype;
  v_queued  integer := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  select * into v_order from public.orders where id = p_order_id;
  if not found then
    raise exception 'order not found' using errcode = 'P0002';
  end if;

  for v_item in
    select * from public.order_items where order_id = p_order_id order by id
  loop
    if v_item.file_id is null then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object(
        'order_item_id', v_item.id, 'name', v_item.service_name, 'reason', 'no_file'));
      continue;
    end if;
    if exists (select 1 from public.print_jobs j where j.order_item_id = v_item.id) then
      continue;
    end if;
    insert into public.print_jobs (shop_id, order_id, order_item_id, file_id, settings, created_by)
    values (
      v_order.shop_id, p_order_id, v_item.id, v_item.file_id,
      jsonb_build_object(
        'copies', v_item.copies,
        'colour', v_item.colour,
        'duplex', v_item.duplex,
        'paper', 'A4',
        'pages', v_item.page_count,
        'file_name', v_item.file_name
      ),
      p_actor
    );
    v_queued := v_queued + 1;
  end loop;

  if v_order.status = 'approved' then
    update public.orders set status = 'printing' where id = p_order_id and status = 'approved';
  end if;

  return jsonb_build_object('queued', v_queued, 'skipped', v_skipped);
end;
$$;

-- the 0015-0025 chain pins these functions to search_path = public, pg_temp; keep that
alter function public.agent_claim_next_job(text) set search_path = public, pg_temp;
alter function public.agent_mark_printing(text, uuid, integer) set search_path = public, pg_temp;
alter function public.retry_print_job(uuid, boolean) set search_path = public, pg_temp;
alter function public._queue_order_for_print(uuid, uuid) set search_path = public, pg_temp;
drop function if exists public.orders_cancel_unprintable_jobs();
drop function if exists public.order_is_printable(text, text);
commit;
