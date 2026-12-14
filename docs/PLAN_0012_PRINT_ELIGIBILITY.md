# Implementation plan 0012 (priority 1): print eligibility and refunded-order protection

Status: **implemented on this branch, applied nowhere.** Migration `0027_print_eligibility.sql`, rollback, tests, owner wording and the print-agent trust fix are committed. Proof: `PRINT_SAFETY_LIFECYCLE.md`. Nothing applied, nothing deployed. Requirement: "the print agent must not claim or print an order that is refunded or otherwise ineligible; enforce it on the
backend, not only in the interface." Written fresh; the historical Chain A 0012 is a requirements reference only.

## Existing behaviour
See `PRINT_SAFETY_LIFECYCLE.md` sections 1 and 2 (gaps G1 to G6).

## Design (already written as a proposal)
`supabase/migrations/0027_print_eligibility.sql` and `supabase/deploy/full_chain/rollback_0027.sql`.
- Rule: printable = `status in ('approved','printing') and payment_status = 'paid'`, one SQL function, used everywhere.
- Trigger `orders_cancel_unprintable_jobs` (after update of status, payment_status, only when not printable) cancels `queued` and `claimed` jobs.
- Claim, mark-printing and retry lock the order first and re-check, then the job (same order as the refund path, so no deadlock).
- New terminal job status `cancelled` with `error_code = 'order_not_printable'`.

## Exact files

| Area | File | Change |
|---|---|---|
| Database | `supabase/migrations/0027_print_eligibility.sql` (**done**) | Rule, trigger, order-first locking, requeue guards, `set_order_payment` lock |
| Database rollback | `supabase/deploy/full_chain/rollback_0027.sql` (**done**) | Verified exact |
| Approval package | `MIGRATIONS_0027_NOT_APPROVED.sha256`, `ROLLBACKS_0027_NOT_APPROVED.sha256`, last block of `EXPECTED_ROLLUPS.txt`, `docs/MIGRATION_LEDGER_MAP.md` (**done**) | Kept separate so the approved S1 to S7 hashes do not change |
| Rehearsal | `supabase/deploy/full_chain/rehearse_chain.sh` (**done**) | Step 7: apply, rollback to exact fingerprint, re-apply |
| Test harness | `supabase/tests/base/run_base_suites.sh` (**done**) | Base template stays pre-0027; a third pass applies the migration, reruns five suites and the 43 race checks |
| Web labels | `web/src/logic.js`, `web/src/owner.js` (**done**) | `cancelled` wording; refunded-after-printing notice. `mobile/www` is generated from `web/` by `mobile/scripts/copy-web.mjs` at build (git-ignored), so Android picks the change up on the next build |
| Web tests | `web/tests/print-logic.test.js` (**done**) | Label, notice, and a check that every status allowed by 0027 has a label |
| Edge function | `supabase/functions/print-agent/index.ts` (**done**) | `lease_lost` already maps to 409 (tested). Trust-boundary fix: no forwarded-address header is read; see below |
| Agent | `agent/test/worker.test.mjs` (**done**) | No code change needed; new test: 409 `lease_lost` at the start prints nothing and reports nothing |
| Owner UI (D1 notice) | `web/src/owner.js` (**done**) | Notice when a refunded order has a printing/sent/needs-check job |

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
Added since: lease expiry and computer removal (T13, T13b, T14), auto print then refund (T15), simultaneous refunds (T16), roles and privileges (T17), cancelled job versus the agent (T18), printing-then-refunded (T19). 43 checks.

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
- Hardening H1 is **done** in 0027: `set_order_payment` now selects the order `FOR UPDATE` (two simultaneous refunds were both accepted before; T16).

## Print-agent trust boundary (fixed in code, not deployed)
The function used the first `X-Forwarded-For` entry as the caller's address for two limits. A caller could rotate it to get a fresh allowance every request, and no deployed-gateway behaviour has been proven that would make any such header trustworthy. Now: no request header is read for identity. The only limits left are the existing ones, unchanged: 240 per agent token per minute, and one shared pairing counter of 10 per 10 minutes (a pairing code is 32^8 possibilities and expires). Costs, stated plainly: (1) someone can use up the shared pairing counter and delay a real pairing by up to ten minutes; (2) a flood of random tokens is no longer slowed per address, and each distinct bad token creates one counter row (cleared by `purge_old_rate_limits()`, which is not scheduled in production today). Both are accepted until a gateway-verified address is proven on staging, which needs your approval. Tests: `supabase/tests/print_agent_api_checks.test.js`. Deploy of this function is a separate approval (S5 package); nothing was deployed.
**Same flaw, not changed:** `supabase/functions/upload-file/index.ts` (customer uploads) also keys a limit on the first `X-Forwarded-For` entry. Removing it would leave anonymous uploads unlimited and a shared bucket would let one caller block every customer, so it needs your decision before any change.
