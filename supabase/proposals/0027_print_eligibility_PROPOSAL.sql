-- =========================================================
-- 0027 PROPOSAL (NOT a migration, NOT applied anywhere): print eligibility, enforced in the database.
--
-- Written fresh from the requirement in the Chain A migration 0012 ("the print agent must not claim or
-- print an order that is refunded or otherwise ineligible"). It does not reuse or reconstruct the
-- historical Chain A files. It sits in supabase/proposals/ so no migration runner picks it up.
--
-- Rule (the single definition, in order_is_printable): an order may be printed only while
--     orders.status in ('approved', 'printing')  AND  orders.payment_status = 'paid'
-- Anything else (refunded, unpaid, pending, cancelled, rejected, ready, completed) is not printable.
-- DECISION D2 (user): 'ready'/'completed' count as "not printable" here. See docs/PRINT_SAFETY_0012_PLAN.md.
--
-- What it does
--   1. print_jobs gets a terminal status 'cancelled'.
--   2. A trigger on orders cancels queued and claimed jobs the moment the order stops being printable.
--   3. agent_claim_next_job locks the ORDER first (FOR SHARE, SKIP LOCKED) and re-checks it, then the job.
--   4. agent_mark_printing does the same, so a job claimed before a refund cannot start printing after it.
--   5. retry_print_job and _queue_order_for_print use the same rule and the same lock order.
--
-- Lock order everywhere: order row, then job row. The refund path (set_order_payment -> UPDATE orders ->
-- trigger -> UPDATE print_jobs) already takes them in that order, so no two paths can deadlock.
--
-- Residual risk that no database rule can remove: a job already in 'printing' when a refund commits has been
-- handed to the printer. The trigger leaves it alone (it may have printed) and the owner sees the refund
-- on a printing/sent job. Decision D1 in the plan.
-- Rollback: supabase/proposals/0027_print_eligibility_ROLLBACK.sql
-- =========================================================

-- ---------- 1. status ----------
alter table public.print_jobs drop constraint print_jobs_status_check;
alter table public.print_jobs add constraint print_jobs_status_check
  check (status in ('queued', 'claimed', 'printing', 'sent', 'failed', 'needs_check', 'cancelled'));

-- ---------- the one rule ----------
create or replace function public.order_is_printable(p_status text, p_payment_status text)
returns boolean
language sql
immutable
as $$
  select p_status in ('approved', 'printing') and p_payment_status = 'paid'
$$;
-- A trigger WHEN clause runs with the privileges of the role that updates the order (the owner's
-- 'authenticated' role), so that role needs EXECUTE. The function reads no table: it is a pure rule.
-- (Found by the local test run: with EXECUTE limited to service_role every owner refund failed.)
revoke execute on function public.order_is_printable(text, text) from public, anon;
grant execute on function public.order_is_printable(text, text) to authenticated, service_role;

-- ---------- 2. cancel waiting jobs when the order stops being printable ----------
create or replace function public.orders_cancel_unprintable_jobs()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  -- Queued and claimed jobs have not reached a printer. A job already 'printing' is left alone on purpose.
  update public.print_jobs
     set status = 'cancelled', lease_until = null,
         error_code = 'order_not_printable',
         error_message = 'The order was refunded, unpaid, cancelled or finished before this job was printed.',
         finished_at = now(), updated_at = now()
   where order_id = new.id and status in ('queued', 'claimed');
  return null;
end;
$$;
revoke execute on function public.orders_cancel_unprintable_jobs() from public, anon, authenticated;

drop trigger if exists orders_cancel_unprintable_jobs on public.orders;
create trigger orders_cancel_unprintable_jobs
  after update of status, payment_status on public.orders
  for each row
  when (not public.order_is_printable(new.status, new.payment_status))
  execute function public.orders_cancel_unprintable_jobs();

-- ---------- queueing: refuse an unprintable order (defence in depth; callers already check) ----------
create or replace function public._queue_order_for_print(p_order_id uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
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
  if not public.order_is_printable(v_order.status, v_order.payment_status) then
    raise exception 'this order cannot be printed in its current state' using errcode = '22023';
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
        'copies', v_item.copies, 'colour', v_item.colour, 'duplex', v_item.duplex,
        'paper', 'A4', 'pages', v_item.page_count, 'file_name', v_item.file_name),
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
revoke all on function public._queue_order_for_print(uuid, uuid) from public, anon, authenticated;

-- ---------- 3. claim: order first, then job ----------
create or replace function public.agent_claim_next_job(p_token_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_agent public.print_agents%rowtype;
  v_job   public.print_jobs%rowtype;
  v_file  public.customer_files%rowtype;
  v_name  text;
  v_cand  record;
  v_lock  uuid;
begin
  v_agent := public.agent_for_token(p_token_hash);
  update public.print_agents set last_seen_at = now() where id = v_agent.id;
  perform public.recover_expired_print_jobs(v_agent.shop_id);

  for v_cand in
    select j.id as job_id, j.order_id
      from public.print_jobs j
     where j.shop_id = v_agent.shop_id
       and j.status = 'queued'
       and exists (select 1 from public.customer_files f where f.id = j.file_id and f.storage_deleted_at is null)
     order by j.created_at
     limit 20
  loop
    -- Order first. SHARE blocks a concurrent refund/cancel until this transaction ends; SKIP LOCKED means an
    -- order that is being changed right now is not offered to the agent this round.
    select o.id into v_lock
      from public.orders o
     where o.id = v_cand.order_id and public.order_is_printable(o.status, o.payment_status)
       for share skip locked;
    if not found then
      continue;
    end if;
    -- Then the job. Another agent may have taken it meanwhile.
    select j.* into v_job
      from public.print_jobs j
     where j.id = v_cand.job_id and j.status = 'queued'
       for update skip locked;
    if not found then
      continue;
    end if;

    update public.print_jobs
       set status = 'claimed', agent_id = v_agent.id, claim_count = claim_count + 1,
           lease_until = now() + interval '2 minutes', updated_at = now()
     where id = v_job.id
    returning * into v_job;

    select * into v_file from public.customer_files where id = v_job.file_id;
    select file_name into v_name from public.order_items where id = v_job.order_item_id;

    return jsonb_build_object(
      'job_id', v_job.id, 'attempt', v_job.attempt, 'lease_until', v_job.lease_until,
      'storage_path', v_file.storage_path, 'mime_type', v_file.mime_type, 'size_bytes', v_file.size_bytes,
      'file_name', coalesce(v_name, 'QRquick job'), 'settings', v_job.settings,
      'printer', v_agent.chosen_printer);
  end loop;
  return null;
end;
$$;

-- ---------- 4. mark printing: order first, then job, re-check ----------
create or replace function public.agent_mark_printing(p_token_hash text, p_job_id uuid, p_attempt integer)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_agent    public.print_agents%rowtype;
  v_job      public.print_jobs%rowtype;
  v_order_id uuid;
  v_lock     uuid;
begin
  v_agent := public.agent_for_token(p_token_hash);
  select order_id into v_order_id from public.print_jobs where id = p_job_id;
  if not found then
    raise exception 'lease_lost' using errcode = 'P0001';
  end if;
  -- Order first (no SKIP LOCKED: wait for a refund in progress and then see its result).
  select o.id into v_lock from public.orders o
   where o.id = v_order_id and public.order_is_printable(o.status, o.payment_status)
     for share;
  if not found then
    raise exception 'lease_lost' using errcode = 'P0001';
  end if;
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

-- ---------- 5. retry: same rule, same lock order ----------
create or replace function public.retry_print_job(p_job_id uuid, p_confirm_may_have_printed boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_job      public.print_jobs%rowtype;
  v_order    public.orders%rowtype;
  v_attempt  integer;
  v_new_id   uuid;
begin
  select * into v_job from public.print_jobs where id = p_job_id;
  if not found then
    raise exception 'print job not found' using errcode = 'P0002';
  end if;
  -- Order first, then the job.
  select * into v_order from public.orders where id = v_job.order_id for share;
  select * into v_job from public.print_jobs where id = p_job_id for update;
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
  if not public.order_is_printable(v_order.status, v_order.payment_status) then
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
