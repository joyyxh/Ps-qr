-- LOCAL ONLY. Characterises today's behaviour (migrations 0001-0025 as on this branch, 0012 NOT present).
-- Each line prints what happens, so the gap is on record before any fix. Nothing here is a pass/fail
-- assertion about desired behaviour: any job that ends 'printing' on a refunded order is the gap the 0027 proposal removes.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
select pt.agent_ready();

-- Case 1: refund AFTER the job is queued, BEFORE the agent claims it.
select set_config('pt.o1', pt.new_paid_approved_order('c1')::text, false) \gset
select set_config('pt.j1', pt.send_to_printer(current_setting('pt.o1')::uuid)::text, false) \gset
select pt.refund(current_setting('pt.o1')::uuid);
select 'case1 order after refund: ' || status || '/' || payment_status from public.orders where id = current_setting('pt.o1')::uuid;
select 'case1 job after refund: ' || pt.job_status(current_setting('pt.j1')::uuid);
select 'case1 agent claim returns a job: ' || (pt.claim() is not null)::text;
select 'case1 job after claim: ' || pt.job_status(current_setting('pt.j1')::uuid);
select 'case1 mark_printing on refunded order: ' || pt.mark_printing(current_setting('pt.j1')::uuid);
select 'case1 job finally: ' || pt.job_status(current_setting('pt.j1')::uuid) || ' on an order that is ' || (select payment_status from public.orders where id = current_setting('pt.o1')::uuid);

-- Case 2: refund after claim, before mark_printing.
select set_config('pt.o2', pt.new_paid_approved_order('c2')::text, false) \gset
select set_config('pt.j2', pt.send_to_printer(current_setting('pt.o2')::uuid)::text, false) \gset
select 'case2 claimed before refund: ' || (pt.claim() is not null)::text;
select pt.refund(current_setting('pt.o2')::uuid);
select 'case2 mark_printing after refund: ' || pt.mark_printing(current_setting('pt.j2')::uuid);
select 'case2 job finally: ' || pt.job_status(current_setting('pt.j2')::uuid);

-- Case 3: retry after failure while the order is refunded (this path already checks payment).
select set_config('pt.o3', pt.new_paid_approved_order('c3')::text, false) \gset
select set_config('pt.j3', pt.send_to_printer(current_setting('pt.o3')::uuid)::text, false) \gset
update public.print_jobs set status='failed', finished_at=now() where id = current_setting('pt.j3')::uuid;
select pt.refund(current_setting('pt.o3')::uuid);
select 'case3 retry on refunded order: ' || pt.retry(current_setting('pt.j3')::uuid);
