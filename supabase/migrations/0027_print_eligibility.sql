-- =========================================================
-- 0027: print eligibility, enforced in the database.   STATUS: written and tested locally; NOT applied to any database.
-- Not part of staging steps S1 to S7 and not in any approval until you approve it separately.
--
-- Requirement: the print agent must not claim or print an order that is refunded or otherwise ineligible, and this
-- is enforced here, not only in the interface. Written fresh; the historical Chain A 0012 was a requirements reference only.
--
-- Rule (the single definition, in order_is_printable): an order may be printed only while
--     orders.status in ('approved', 'printing')  AND  orders.payment_status = 'paid'
-- Anything else (refunded, unpaid, pending, cancelled, rejected, ready, completed) is not printable.
-- Implementation assumptions, NOT decisions you confirmed: D1 a job already printing when a refund is recorded is left
-- alone and the owner is told (refund is not blocked); D2 ready/completed orders are not printable, so waiting jobs are
-- cancelled; D3/D4 UPI-pending and unpaid behaviour unchanged; D5 cash timing unchanged.
--
-- What it does
--   1. print_jobs gets a terminal status 'cancelled'.
--   2. A trigger on orders cancels queued and claimed jobs the moment the order stops being printable.
--   3. agent_claim_next_job, agent_mark_printing and retry_print_job lock the ORDER first and re-check it, then the job.
--   4. _queue_order_for_print refuses an unprintable order and takes the order row itself.
--   5. recover_expired_print_jobs and revoke_print_agent never requeue a job of an unprintable order.
--   6. set_order_payment reads the order FOR UPDATE (two simultaneous owner actions no longer decide from a stale row).
-- Lock order everywhere: order row, then job row. The refund path (set_order_payment -> UPDATE orders -> trigger ->
-- UPDATE print_jobs) takes them in that order, so no two paths can deadlock.
--
-- Residual risk no database rule can remove: a job already 'printing' when a refund commits has been handed to the
-- printer. The trigger leaves it alone (it may have printed); the owner app shows a notice.
-- Tests: supabase/tests/print_safety/run_print_safety.sh (43 checks, real second sessions).
-- Rollback: supabase/deploy/full_chain/rollback_0027.sql (restores the exact previous schema fingerprint).
-- Needs: 0001 to 0010 and 0018 (0025 for the pinned search paths). Independent of 0011, 0013, 0014 and of the
-- unapproved rate-limit proposal 0026.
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
  -- Callers already hold the order row (approve_order_for_print: FOR UPDATE; the auto-print trigger: the row it
  -- is firing on). Taking FOR SHARE here makes the function safe for any future caller as well.
  select * into v_order from public.orders where id = p_order_id for share;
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

-- ---------- 6. the two other places that put a claimed job back in the queue ----------
-- Lease expiry and removing a computer both requeue a claimed job. The trigger already cancels claimed jobs when an
-- order stops being printable, so these cannot normally meet an unprintable order; the check makes that explicit
-- instead of relying on the trigger alone.
create or replace function public.recover_expired_print_jobs(p_shop_id uuid)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_total integer := 0;
  v_rows  integer;
begin
  -- Expired claim on an order that is no longer printable: stop, do not requeue.
  update public.print_jobs j
     set status = 'cancelled', lease_until = null, error_code = 'order_not_printable',
         error_message = 'The order was refunded, unpaid, cancelled or finished before this job was printed.',
         finished_at = now(), updated_at = now()
   where j.shop_id = p_shop_id and j.status = 'claimed' and j.lease_until <= now()
     and not exists (select 1 from public.orders o
                      where o.id = j.order_id and public.order_is_printable(o.status, o.payment_status));
  get diagnostics v_rows = row_count;
  v_total := v_total + v_rows;

  -- Claimed but never started: nothing reached a printer, so the job goes back in the queue.
  update public.print_jobs
     set status = 'queued', agent_id = null, lease_until = null, updated_at = now()
   where shop_id = p_shop_id and status = 'claimed' and lease_until <= now() and claim_count < 5;
  get diagnostics v_rows = row_count;
  v_total := v_total + v_rows;

  -- Claimed again and again without starting: stop and say why.
  update public.print_jobs
     set status = 'failed', error_code = 'too_many_claims', lease_until = null,
         error_message = 'The shop computer did not start this job after several tries.',
         finished_at = now(), updated_at = now()
   where shop_id = p_shop_id and status = 'claimed' and lease_until <= now() and claim_count >= 5;
  get diagnostics v_rows = row_count;
  v_total := v_total + v_rows;

  -- Started printing, then went quiet: it may have printed, so the owner must check.
  update public.print_jobs
     set status = 'needs_check', lease_until = null,
         error_code = 'lease_expired',
         error_message = 'The shop computer stopped responding during printing. Check the printer before printing again.',
         updated_at = now()
   where shop_id = p_shop_id and status = 'printing' and lease_until <= now();
  get diagnostics v_rows = row_count;
  v_total := v_total + v_rows;

  return v_total;
end;
$$;

create or replace function public.revoke_print_agent(p_agent_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_shop uuid;
begin
  select shop_id into v_shop from public.print_agents
   where id = p_agent_id and revoked_at is null;
  if not found then
    raise exception 'computer not found' using errcode = 'P0002';
  end if;
  if auth.uid() is null or not public.is_shop_owner(v_shop) then
    raise exception 'only the shop owner can remove a computer' using errcode = '42501';
  end if;

  update public.print_agents set revoked_at = now() where id = p_agent_id;
  -- Jobs it had not started: back to the queue if the order is still printable, otherwise cancelled.
  update public.print_jobs j
     set status = 'cancelled', agent_id = null, lease_until = null, error_code = 'order_not_printable',
         error_message = 'The order was refunded, unpaid, cancelled or finished before this job was printed.',
         finished_at = now(), updated_at = now()
   where j.agent_id = p_agent_id and j.status = 'claimed'
     and not exists (select 1 from public.orders o
                      where o.id = j.order_id and public.order_is_printable(o.status, o.payment_status));
  update public.print_jobs
     set status = 'queued', agent_id = null, lease_until = null, updated_at = now()
   where agent_id = p_agent_id and status = 'claimed';
  -- Jobs it may have started need a check.
  update public.print_jobs
     set status = 'needs_check', lease_until = null, updated_at = now(),
         error_code = 'agent_removed',
         error_message = 'The computer was removed while printing. Check the printer before printing again.'
   where agent_id = p_agent_id and status = 'printing';

  return jsonb_build_object('id', p_agent_id, 'revoked', true);
end;
$$;

-- ---------- 7. payments: read the order under lock ----------
-- set_order_payment read the order, decided, then updated it. Two owner actions at the same moment (for example a
-- second device pressing Refund while the first presses Mark paid) both decided from the same stale row. It now takes the
-- order row first (FOR UPDATE), so the second action waits, re-reads the committed state and is judged on that.
-- Behaviour for a single action is unchanged; only the select gains FOR UPDATE.
create or replace function public.set_order_payment(
  p_order_id uuid,
  p_action   text,
  p_channel  text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_order       public.orders%rowtype;
  v_status      text;
  v_channel     text;
  v_paid_at     timestamptz;
  v_refunded_at timestamptz;
  v_refund      integer;
  v_row         public.orders%rowtype;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'order not found' using errcode = 'P0002';
  end if;
  if not public.is_shop_owner(v_order.shop_id) then
    raise exception 'you do not have permission to change this order' using errcode = '42501';
  end if;

  v_status      := v_order.payment_status;
  v_channel     := v_order.payment_channel;
  v_paid_at     := v_order.paid_at;
  v_refunded_at := v_order.refunded_at;
  v_refund      := v_order.refund_paise;

  if p_action = 'set_pending' then
    if v_status <> 'unpaid' then
      raise exception 'only an unpaid order can be marked as payment pending' using errcode = '22023';
    end if;
    if p_channel is distinct from 'online' then
      raise exception 'a pending payment has to be online' using errcode = '22023';
    end if;
    if v_order.status in ('cancelled', 'rejected') then
      raise exception 'a cancelled or rejected order cannot take a payment' using errcode = '22023';
    end if;
    v_status  := 'pending';
    v_channel := 'online';

  elsif p_action = 'set_paid' then
    if v_status not in ('unpaid', 'pending') then
      raise exception 'this order is already paid or refunded' using errcode = '22023';
    end if;
    if p_channel is null or p_channel not in ('cash', 'online') then
      raise exception 'choose cash or online' using errcode = '22023';
    end if;
    if v_order.status in ('cancelled', 'rejected') then
      raise exception 'a cancelled or rejected order cannot take a payment' using errcode = '22023';
    end if;
    v_status  := 'paid';
    v_channel := p_channel;
    v_paid_at := now();

  elsif p_action = 'set_unpaid' then
    if v_status <> 'pending' then
      raise exception 'only a pending payment can be cleared' using errcode = '22023';
    end if;
    v_status  := 'unpaid';
    v_channel := null;

  elsif p_action = 'refund' then
    if v_status <> 'paid' then
      raise exception 'only a paid order can be refunded' using errcode = '22023';
    end if;
    v_status      := 'refunded';
    v_refunded_at := now();
    v_refund      := v_order.total_paise;

  else
    raise exception 'unknown payment action' using errcode = '22023';
  end if;

  update public.orders
     set payment_status  = v_status,
         payment_channel = v_channel,
         paid_at         = v_paid_at,
         refunded_at     = v_refunded_at,
         refund_paise    = v_refund
   where id = p_order_id
  returning * into v_row;

  return jsonb_build_object(
    'id',              v_row.id,
    'payment_status',  v_row.payment_status,
    'payment_channel', v_row.payment_channel,
    'paid_at',         v_row.paid_at,
    'refund_paise',    v_row.refund_paise
  );
end;
$$;
