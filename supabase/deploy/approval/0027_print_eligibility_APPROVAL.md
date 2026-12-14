# Migration 0027 — print eligibility (approval package)

**Status: PREPARED ONLY. Not applied to staging or production. Each environment needs its own written approval.**

| File | SHA-256 |
|---|---|
| `supabase/migrations/0027_print_eligibility.sql` | `b7977a9c9e26075f13499b72dbc6512a4a64801c70d7269279c9f3e91c0f1919` |
| `supabase/deploy/full_chain/rollback_0027.sql` | `c214bbe5bce4d5e6d6297a4713b6dcf24f63621b8b4d9f233889ef2b43af982f` |

## What it guarantees
A job can be claimed or printed only while `orders.status in ('approved','printing') AND payment_status = 'paid'`. Refunded, cancelled, rejected, unpaid, pending, ready and completed orders are not eligible for new claims. A trigger cancels queued and claimed jobs the moment an order stops being printable; claim, mark-printing, retry, recovery and agent revocation re-check the order (lock order: order, then job); `set_order_payment` locks the order row. A job already **printing** when a refund commits is left alone (it may have printed) and the owner is told; no database rule can remove that residual risk. "Sent" in the owner app means the operating-system print queue accepted the job; it never claims the paper was printed, and an unknown state becomes `needs_check`.
It **changes no existing row** (DDL and function bodies only). Existing jobs keep their status; ineligible queued jobs are cancelled only when their order next changes.

## Dependencies (hard order)
Needs 0010 (print agents), 0018 (auto print) and 0025 (pinned search paths). **Staging** (ledger 16, has 0010 and 0018–0022) therefore needs the owner catch-up steps (0023–0025, via S1–S7) first. **Production** (ledger 11, no 0010) needs the whole catch-up chain first. It is independent of 0011–0014 and of the unapproved rate-limit proposal 0026. Do not apply 0027 before those are approved and verified.

## Read-only preflight (owner or approved operator; not run by Claude)
```sql
select version, name from supabase_migrations.schema_migrations order by version;      -- must show 0010/0018/0025 equivalents first
select pg_get_constraintdef(oid) from pg_constraint where conname = 'print_jobs_status_check';  -- expect the 6-status list WITHOUT 'cancelled'
select proname from pg_proc where pronamespace='public'::regnamespace and proname in ('order_is_printable','orders_cancel_unprintable_jobs'); -- expect 0 rows
select status, count(*) from public.print_jobs group by 1 order by 1;                    -- record for the data-preservation check
select count(*) as queued_or_claimed_for_unprintable_orders
  from public.print_jobs j join public.orders o on o.id = j.order_id
 where j.status in ('queued','claimed') and not (o.status in ('approved','printing') and o.payment_status = 'paid'); -- informational: these will be cancelled when the order next changes
```

## Expected fingerprints
Schema roll-up on a database already at the end of S1–S7 (all of 0010, 0015–0025), then 0027 applied (local PG16 build, also executed by CI on PostgreSQL 17):
```
columns|26|83b32730a8d92e568d66293a77df7689
constraints|156|24c7f8824b6739c717dcfe408db5cd01
functions|104|8d977d299fb74dc4950a099032d60e0b
indexes|76|39ab5ff5588b2765f52a1bb3321ac883
policies|20|acae938473f658365d090954583db12a
rls|26|616e92c3a1debdaacc52e9a50b2c8886
triggers|22|eeb79597d3834b33ad329d75c92e0d54
```
(Roll-up = `supabase/deploy/approval/schema_fingerprint_rollup.sql`. Compare read-only after apply.) Triggers +1 (`orders_cancel_unprintable_jobs`), functions +2 (`order_is_printable`, `orders_cancel_unprintable_jobs`).

## Data-preservation checks (counts and digests identical before and after)
`orders`, `print_jobs` (by status), `print_agents`, `customer_files`, `shops`, `shop_memberships`, and `auth.users` row counts; `deploy/owner_catch_up/gen_digests.sql` digests unchanged.

## Rollback
`full_chain/rollback_0027.sql` (own transaction): drops the trigger, converts any `cancelled` jobs to `failed` (error code `order_not_printable` kept), restores the previous constraint and the verbatim 0010/0018 function bodies. Verified: restores the exact previous roll-up and every function definition (local PG16 and the PostgreSQL 17 CI rehearsal job). Remove the ledger row with the owner-approved ledger-aware procedure, never by hand or via `apply_migration`.

## Evidence
`supabase/tests/print_safety/run_print_safety.sh` 43/43 with real second sessions (claim, mark-printing, retry, recovery, revoke, refund races, no deadlock); agent unit tests; full base harness green; PG17 chain rehearsal green on the current head.

## Owner decisions (assumptions D1–D5 in the migration header are mine, not yours)
D1 refund is not blocked when a job is already printing; D2 ready/completed orders are not printable; D3/D4 UPI-pending/unpaid unchanged; D5 cash timing unchanged. Confirm or change each before approval.
