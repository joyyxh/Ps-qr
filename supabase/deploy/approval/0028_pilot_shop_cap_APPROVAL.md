# Migration 0028 — platform-wide pilot cap of 30 shops (approval package)

**Status: PREPARED ONLY. Not applied to staging or production. Do not apply without the owner's written approval for each environment.**

| File | SHA-256 |
|---|---|
| `supabase/migrations/0028_pilot_shop_cap.sql` | `faf3976f3f68136c86a61aa49eeaef293187fc2ccb2a9867da63be6bd9c3b48c` |
| `supabase/deploy/full_chain/rollback_0028.sql` | `0e4997d22c283375d95f6d902a57796d6b0cb4835ce2fdf6fdb27ac46a63f019` |

## What it does
- Adds `public.pilot_shop_limit()` (returns 30) and a BEFORE INSERT trigger `shops_pilot_cap` on `public.shops`.
- The trigger takes a transaction-scoped advisory lock, counts the shops, and refuses shop 31 with SQLSTATE `QR001` and a friendly message. Two simultaneous requests can never both create shop 30/31.
- Inside a repeatable-read/serializable transaction it refuses with `QR002` (a stale snapshot could miss a concurrent commit). Normal API requests are read committed.
- It changes **no existing row**. Existing shops, memberships, orders, payments and files are untouched. If more than 30 shops already exist, nothing is deleted or disabled; only new creation is refused.
- Adds no table, no column, no policy, no grant. Both functions are revoked from public/anon/authenticated.

## Hosted read-only reconciliation (2026-12-06, two SELECTs run with the owner's authorisation; no write)
| Environment | Project | shops | cap trigger present |
|---|---|---|---|
| Staging | `nbzojqlqkrydcjtogwrb` | 3 | no |
| Production | `qvnwqrevgyootaaunrto` | 4 | no |

Both are far below 30: **no over-cap conflict**. These counts are point-in-time; repeat the Step 0 query immediately before any approved apply.

## Step 0 — read-only preflight (run by the owner or an approved operator; NOT run by Claude)
```sql
select count(*) as shops from public.shops;                 -- must be <= 30 to proceed with no conflict
select count(*) as shops_with_orders from public.shops s where exists (select 1 from public.orders o where o.shop_id = s.id);
select tgname from pg_trigger where tgrelid = 'public.shops'::regclass and not tgisinternal;  -- expect no shops_pilot_cap yet
select proname from pg_proc where pronamespace = 'public'::regnamespace and proname in ('pilot_shop_limit','enforce_pilot_shop_cap'); -- expect 0 rows
select version, name from supabase_migrations.schema_migrations order by version;  -- confirm ledger vs docs
```
**If `shops` is greater than 30: STOP.** Do not modify data. The migration is still safe to apply (it only blocks new shops) but the owner must decide whether to raise the limit constant or accept the over-cap state first.
If `shops` is exactly 30, new shops are refused immediately after applying; confirm that is intended.

## Expected state after applying
- `pilot_shop_limit()` returns 30; trigger `shops_pilot_cap` present and enabled (tgenabled = 'O') on `public.shops`.
- Shop count, membership count, order count and file count identical before and after (compare the Step 0 counts).
- A ledger row for `0028` exists after the normal apply path.

## Data-preservation checks (before and after; counts must match)
`select count(*) from public.shops`, `shop_memberships`, `orders`, `customer_files`, `order_items`, and `md5(string_agg(id::text, ',' order by id))` of `public.shops`.

## Rollback
Run `supabase/deploy/full_chain/rollback_0028.sql` (drops the trigger and two functions; touches no data). Its ledger row must be removed with the owner-approved ledger-aware procedure, never by hand and never via `apply_migration`. Verified locally on PostgreSQL 16 only: rollback restores the exact pre-0028 fingerprint, repeats safely, and a 31st shop can be created again afterwards. **PostgreSQL 17 is not verified locally** (CI rehearsal job covers PG17).

## Local evidence (PostgreSQL 16.15, local throwaway databases only)
- `stage13_shop_cap_tests.sql`: 20/20.
- `shop_cap/run_shop_cap.sh`: 32/32 — 3 rounds of 12 simultaneous `create_shop` calls at 29 shops each produce exactly one shop 30 and 11 friendly refusals; a slow transaction holding slot 30 makes the next request wait then refuse; a holder that rolls back frees the slot; repeatable-read/serializable refused; re-apply harmless; rollback exact.
- Existing suites (isolation, owner, orders, features, hardening) still pass with 0028 applied; complete base harness green (all ten suites, proposal, 0027, 0028, print-safety).
- Chain rehearsal (`deploy/full_chain/rehearse_chain.sh`, step 8): apply after 0027 on a legacy-data copy (rows and users byte-identical), exact rollback fingerprint, re-apply identical. Passed locally on PG16; the PG17 run is the CI job "Owner catch-up rehearsal (PostgreSQL 17)" (see FINAL_HANDOVER.md for the run on the final SHA).
- Licence suites 125/125 (cap switched off in that disposable DB only, because those tests create >30 shops).

## Owner decisions
1. Is 30 the right number? (Change only `pilot_shop_limit()` via a new migration.)
2. Approval to apply to staging, then to production, as a separate decision each.
