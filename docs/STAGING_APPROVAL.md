# Staging approval package (nothing here has been run)

**Start with the one-page `STAGING_DECISION_SHEET.md`** (S1 to S7 side by side). Ledger and numbering facts: `MIGRATION_LEDGER_MAP.md`. Limits: `RATE_LIMITS.md`.

Target: staging Supabase project `nbzojqlqkrydcjtogwrb` (test data only). **No step has been taken and none will be
until you approve it.** Production is a separate document: `PRODUCTION_APPROVAL.md`.

## 1. Verified state (read-only, 2026-11-28)

- Ledger: 16 entries, `20261120101324 stage1_foundation` to `20261124070712 owner_guard_at_commit`. Unchanged since 2026-11-27.
- Schema roll-up (`supabase/deploy/approval/schema_fingerprint_rollup.sql`) equals, in all seven classes, a local database
  built from migrations 0001 to 0010 and 0018 to 0022: columns 16, constraints 116, functions 53, indexes 51, policies 16,
  RLS 16, triggers 7 (roll-up hashes a043f988…, fbac92bc…, b5c949f4…, 11aa7c64…, 7556b3d3…, 27619732…, 9b3a95af…).
  So the repo files describe staging exactly; there is no hidden drift.
- Missing on staging: 0015, 0016, 0017, 0023, 0024, 0025. The deployed `owner-auth` function is the version without `/claim`.
- Data to be preserved: 3 shops, 3 memberships, 17 orders, 8 auth users.
- Ledger entry without a repo file: `owner_guard_revoke_execute` (its effect is inside the fingerprint match; no action).

## 2. Files and order (SHA-256 in `supabase/deploy/approval/MIGRATIONS.sha256`)

Apply the files unchanged, each as its own migration, in this order. 0010 and 0018 to 0022 are already applied.

| Step | File | Needs |
|---|---|---|
| S1a | `0015_licence_foundation.sql` | none (rollback: `full_chain/rollback_0015_0017.sql`) |
| S1b | `0016_licence_admin_rpcs.sql` | 0015 |
| S1c | `0017_licence_admin_read_rpcs.sql` | 0015, 0016 |
| S2 | `0023_owner_write_policies_and_indexes.sql` | 0022 |
| S3 | `0024_owner_legacy_claim.sql` | 0021, 0022 |
| S4 | `0025_security_hardening.sql` | 0020 |
| S5 | deploy Edge Function `owner-auth` (current, with `/claim`), `verify_jwt=false` | S3 |
| S6 | seed one legacy test owner, issue a code with verification, claim it | S1 to S5 |
| S7 | apply the **0026 proposal** (`supabase/proposals/`) and rerun the identity probe | S4, and your decision in `DECISIONS.md` items 2 and 3 |

Effect, data risk and rollback of each migration: `MIGRATION_REFERENCE.md`. 0025 no longer touches `place_order`
(the limiter moved to the 0026 proposal, see below).

## 3. Before S1 (no change to staging)

1. Backup: someone with dashboard access takes a Supabase backup (or `pg_dump -Fc` of `public` and `auth`) and records its
   id and time. Staging is the rehearsal for production, so test the restore once into a scratch project.
2. Run `preflight_readonly.sql`, `owner_catch_up/digests.sql` and the roll-up; save the output as the baseline.
3. Confirm the ledger equals section 1.

## 4. After every step

Run `verify_after_step.sql` and `digests.sql`. **Pass:** row counts and digests identical to the baseline (these migrations
add structure only), and the roll-up equals the value expected for that step (the rehearsal prints it:
`supabase/deploy/full_chain/rehearse_chain.sh`, results in `REHEARSAL_RESULTS.md`). Stop at the first difference and roll back.

| Step | Additional pass condition | Rollback |
|---|---|---|
| S1 | Licence tables present; `stage7-tests` workflow green; no existing row changed | restore backup (test data) |
| S2 | Two policies split; `owner-auth-staging` workflow still 21/21 | `full_chain/rollback_0023_0025.sql` |
| S3 | Claim functions exist and only `service_role` can execute them; `owner_claim_audit` exists and rejects update/delete | same script |
| S4 | Definer functions have a pinned `search_path`; four trigger helpers not executable by `anon`/`authenticated`; customer order flow (cash and UPI) still passes; advisor re-run, warning count recorded in `SECURITY_ADVISOR_REVIEW.md` | same script |
| S5 | `owner-auth-live` workflow 21/21 against staging | redeploy previous function version |
| S6 | Same user id, shop and order counts after the claim; a second use of the code is refused; audit rows exist for issue, consume and apply | delete the seeded rows |
| S7 | see section 5 | replay the output of `supabase/proposals/capture_before_0026.sql` (run just before S7) and drop `_flood_guard` |

Rollback of S2 to S4 returns the schema to the post-0022 fingerprint (tested locally and in CI). **Export the rows of
`owner_claim_audit` before running it**: the rollback drops that table.

## 5. S7: proving the order-limit design (needs your approval and your numbers)

The probe on 2026-11-28 (run 46146012770) showed the current limiter, which trusts the first `X-Forwarded-For` entry, is
bypassed completely by a caller who sends their own header (0 of 40 refused versus 10 of 40 for a plain caller).
`supabase/proposals/0026_order_flood_protection_PROPOSAL.sql` replaces it with a per-shop counter that cannot be bypassed,
a per-address counter on the entry the platform proxy appends, and a limited `quote_order`.

S7 applies the proposal to staging only, then runs `.github/workflows/rate-limit-identity-probe.yml`. **Pass:** spoofed
`X-Forwarded-For` and `CF-Connecting-IP` callers are refused like the plain caller; the `shared-edge` job (two runners,
same minute) has 0 refused; order creation for a normal customer still works. **If the per-address layer fails the
proof, it is dropped and only the per-shop layer ships.** Numbers (60 orders per address per hour, 200 per shop per hour,
quotes 120 per address and 600 per shop per minute) are proposals; see `DECISIONS.md`.
The probe writes only transient `rate_limits` counter rows on staging.

## 6. Not included

No production work, no dashboard changes. Leaked-password protection is a paid-plan setting and cannot be tested on this
free project.
