# Print safety: the order-to-printer lifecycle, as the code is today

Local analysis only. Evidence is the migration text on this branch (0001 to 0025) and **executed** local tests on a scratch
database with synthetic data (no printer, no real order, nothing connected). Results are in
`supabase/tests/print_safety/` (`CHARACTERISATION_BEFORE.txt`, `RESULTS_current_branch.txt`, `RESULTS_with_0027_proposal.txt`).

## 1. The path an order takes

| Step | Where | What it checks today |
|---|---|---|
| Customer places order | `place_order` / `_place_order_core` (0020) | Prices on the server; payment choice cash/UPI written at insert; order starts `pending` / `unpaid` |
| Owner accepts | direct update of `orders.status` (guard `guard_order_changes`, 0001): `pending → approved/rejected/cancelled` | Transition table only; payment is **not** required before accepting |
| Owner confirms payment | `set_order_payment` (0006): `set_paid`, `set_pending`, `set_unpaid`, `refund` | Reads the order **without a lock**; refund requires `paid`; refunded is terminal |
| Job creation, manual | `approve_order_for_print` (0018): locks the order, needs `approved/printing` and `paid`, then `_queue_order_for_print` | Good: checks at the moment of creation |
| Job creation, automatic | trigger `orders_auto_print` (0018): fires when an order becomes approved **and** paid and the shop enabled auto print | Good: same condition |
| Order moves on | `_queue_order_for_print` sets `approved → printing` in the same transaction | |
| Agent claims | `agent_claim_next_job` (0010): picks `queued` jobs of the agent's shop, `FOR UPDATE SKIP LOCKED`, sets `claimed` with a 2 minute lease | **Never reads the order.** Not payment, not status |
| Agent starts | `agent_mark_printing` (0010): locks the job, needs `claimed`, own agent, matching attempt, lease valid | **Never reads the order** |
| Agent finishes | `agent_finish_job` (0010): `sent` or `failed` | Records an outcome; no order check needed |
| Lease expiry | `recover_expired_print_jobs` (0010): expired `claimed → queued` (or `failed` after 5 claims); expired `printing → needs_check` | A job requeued here is claimed again with no order check |
| Owner prints again | `retry_print_job` (0010): locks the **job**, needs `failed/needs_check`, then reads the order and requires `printing` + `paid` | Checks the order, but in the opposite lock order to a refund and with no lock on the order |
| Refund | `set_order_payment('refund')` | **Does not touch print jobs** |
| Cancel / reject | transition table | Cancelling a `printing` order is not allowed by the table; `approved → cancelled` is, but an approved order has no job in normal flow |
| Owner marks `ready` / `completed` | transition table (`printing → ready/completed`) | **Does not touch queued jobs** |

Duplicate protection that already works: a unique index allows one active job (`queued/claimed/printing`) per item;
`SKIP LOCKED` plus the lease means two agents cannot take the same job; the agent worker treats HTTP 409 `lease_lost` as "do not print".

## 2. Gaps (each one executed locally)

| # | Gap | Evidence |
|---|---|---|
| G1 | Refund after the job is queued and before the agent claims it: the agent still gets the job | case 1: claim returned a job, `mark_printing` returned ok, job ended `printing` on a refunded order |
| G2 | Refund after claim and before `mark_printing`: the agent can still start printing | case 2: `mark_printing` ok on a refunded order |
| G3 | Owner marks the order `ready`/`completed` while a job still waits: the job still prints later | T4 |
| G4 | Refund in flight while the owner presses "Print again": a **new job is created for a refunded order** (retry reads the order without a lock and takes the job lock first) | T11: 2 jobs where 1 was expected |
| G5 | An expired claim goes back to `queued` and is claimed again without any order check | by code (covered once G1 is closed, because the order check sits in the claim) |
| G6 | `set_order_payment` reads the order before locking it (stale read for two simultaneous owner actions) | by code; hardening item H1 in the plan, not needed for the refund-before-claim guarantee |

Not a gap: the sequential "retry on a refunded order" case is already refused (case 3 / T5).

## 3. What cannot be fixed by any database rule

A job already `printing` when a refund commits has been handed to the printer. Nothing can recall paper. The proposal leaves such
a job alone (it may have printed) and the plan asks for the owner to be told. This is decision D1.

## 4. Fix proposal and proof

`supabase/proposals/0027_print_eligibility_PROPOSAL.sql` (not a migration, applied nowhere): one rule
(`order_is_printable`: status `approved/printing` and payment `paid`), a trigger that cancels `queued`/`claimed` jobs when the
order stops being printable, order-first locking in claim, mark-printing and retry, and a guard in `_queue_order_for_print`.
Rollback `0027_print_eligibility_ROLLBACK.sql` restores the exact schema (all seven fingerprint roll-ups identical, verified).

| Run | Result |
|---|---|
| Current branch, 21 checks (the "refund waits for the claim" check applies only with 0027) | 6 pass, 15 fail (the gaps above) |
| With 0027 applied, 22 checks | 22 pass, three consecutive runs, no deadlock or error output |
| Existing suites with 0027 applied: print 48, UPI 12, orders 23, features 42, statistics 54 | all pass, same counts as without it |

The tests use real second database sessions (an advisory-lock barrier releases two claims at the same instant; sleeping
transactions hold a refund or a claim open while the other side arrives). A defect found by this run: the trigger's `WHEN` clause
needs `EXECUTE` for the owner's role, otherwise every owner refund fails; the proposal now grants it.

Re-run: `supabase/tests/print_safety/run_print_safety.sh <socket-dir> <port> <template-db> current|proposal`.
CI runs the proposal mode inside `supabase/tests/base/run_base_suites.sh`.
