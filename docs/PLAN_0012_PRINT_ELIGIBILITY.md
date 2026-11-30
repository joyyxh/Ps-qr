# Implementation plan 0012 (priority 1): print eligibility and refunded-order protection

Status: **plan only.** Proof exists locally (`PRINT_SAFETY_LIFECYCLE.md`). Nothing applied, nothing deployed, no migration file
added. Requirement: "the print agent must not claim or print an order that is refunded or otherwise ineligible; enforce it on the
backend, not only in the interface." Written fresh; the historical Chain A 0012 is a requirements reference only.

## Existing behaviour
See `PRINT_SAFETY_LIFECYCLE.md` sections 1 and 2 (gaps G1 to G6).

## Design (already written as a proposal)
`supabase/proposals/0027_print_eligibility_PROPOSAL.sql` and `..._ROLLBACK.sql`.
- Rule: printable = `status in ('approved','printing') and payment_status = 'paid'`, one SQL function, used everywhere.
- Trigger `orders_cancel_unprintable_jobs` (after update of status, payment_status, only when not printable) cancels `queued` and `claimed` jobs.
- Claim, mark-printing and retry lock the order first and re-check, then the job (same order as the refund path, so no deadlock).
- New terminal job status `cancelled` with `error_code = 'order_not_printable'`.

## Exact files

| Area | File | Change |
|---|---|---|
| Database | `supabase/migrations/0027_print_eligibility.sql` (new, created only after approval) | Content of the proposal |
| Database rollback | `supabase/deploy/full_chain/rollback_0027.sql` (new) | Content of `0027_..._ROLLBACK.sql` |
| Approval package | `supabase/deploy/approval/MIGRATIONS.sha256`, `ROLLBACKS.sha256`, `EXPECTED_ROLLUPS.txt`, `docs/MIGRATION_LEDGER_MAP.md`, `docs/MIGRATION_REFERENCE.md` | New step and expected roll-ups (computed from the local rehearsal) |
| Rehearsal | `supabase/deploy/full_chain/rehearse_chain.sh` | Add 0027 and its rollback to the chain |
| Test harness | `supabase/tests/base/run_base_suites.sh` | Add 0026 and 0027 to the allowed migration list (today any file beyond 0025 is refused); move 0027 from the proposal pass into the template |
| Web labels | `web/src/logic.js` (job status labels ~line 300, `needs_check` handling ~326/361) and the mirrored `mobile/www/src/logic.js` | Add `cancelled`: "Not printed: order refunded or stopped" |
| Web tests | `web/tests/print-logic.test.js`, `web/tests/owner-schema-contract.test.js` | Label test; contract test lists the new status |
| Edge function | `supabase/functions/print-agent/index.ts` (`mapDatabaseError`) | No change expected: `lease_lost` already maps to 409. Add an explicit test only |
| Agent | `agent/src/worker.mjs`, `agent/test/worker.test.mjs` | No code change: 409 `lease_lost` already means "do not print". Add a test with a cancelled job (claim returns none; mark-printing returns 409) |
| Owner UI (optional, D1) | `web/src/owner.js` | Show a notice when a refunded order has a `printing/sent` job ("this may already have printed") |

## Database requirements
- `print_jobs_status_check` replaced (needs a brief table lock; the table is empty on production today, small on staging).
- No new columns. No data change to existing rows. Existing jobs keep their status.
- Functions replaced: `agent_claim_next_job`, `agent_mark_printing`, `retry_print_job`, `_queue_order_for_print`; new `order_is_printable`, `orders_cancel_unprintable_jobs`.
- `order_is_printable` needs `EXECUTE` for `authenticated` and `service_role` (trigger `WHEN` runs as the updating role). Found by testing.
- Search path: keep `public, pg_temp` as migration 0025 sets on these functions (the rollback proves it).

## Tests (all exist now, run locally and in CI base job)
`supabase/tests/print_safety/run_print_safety.sh` T1 to T12 (22 checks): refund between creation and claim (T1), between claim and
mark-printing (T2), after printing started (T3), order marked ready (T4), retry on refunded (T5), two simultaneous claims (T6), claim
against an uncommitted refund (T7), refund against an uncommitted claim (T8), mark-printing against refund both ways (T9, T10), retry
against refund (T11), unrelated order unaffected (T12). Plus the five existing suites rerun with 0027 applied.
Still to add when implementing: a lease-expiry requeue test (G5) and an auto-print test (order becomes approved+paid, then refunded, job cancelled).

## Migration requirements
- Needs the schema at 0001 to 0010 and 0018 (present on staging and, after the approved steps, production). It does not depend on 0011, 0013 or 0014.
- Numbering: after 0025 (0026 is the unapproved rate-limit proposal, 0027 here). The order between 0026 and 0027 does not matter; they touch different functions.
- No data migration. Apply in one transaction.

## Rollback implications
- `rollback_0027.sql` restores the exact previous schema (verified: identical fingerprint roll-ups).
- Jobs cancelled by the trigger become `failed` on rollback (old constraint has no `cancelled`) with their reason kept. No order data changes either way.
- After rollback the gaps G1 to G5 return. Rolling back is a safety regression and should only be done if the migration itself misbehaves.

## Residual risk and decisions
- D1 (needs you): a job already `printing` when a refund commits. The plan: leave it, show a notice. Alternative: also block refunds of orders with a `printing` job (stricter, changes owner workflow).
- D2 (needs you): `ready/completed` treated as not printable. If you want a job to still print after the owner marks the order ready, the rule must include them.
- Hardening H1 (optional): `set_order_payment` should select the order `FOR UPDATE` to remove its stale read (G6). Not needed for the guarantee.
