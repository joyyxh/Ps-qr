# Staging readiness package (QRquick, staging project `qrquick-staging`, ref `nbzojqlqkrydcjtogwrb`)

> **STATUS 2026-12-08: NOTHING IN THIS DOCUMENT HAS BEEN RUN AGAINST STAGING OR PRODUCTION.** It is the plan you approve, step by step.
> Each hosted step needs its own approval from you. Production is out of scope here. The detailed per-step file hashes live in
> `supabase/deploy/approval/` and the older `docs/STAGING_APPROVAL.md`; this document adds the full order, the tests and the evidence rules.

> **2026-12-11: step ids in this document are superseded.** The exact sequence, per-step approval sentences and expected results are now in `docs/STAGING_EXECUTION_PLAN.md`. Mapping: old S1a-c = S1a-c; S2 to S4 = S2 to S4; old S6b (0027) = **S5**; old S6c (0028) = **S6**; old S7 = **S7**; old S5 (owner-auth) = **F1**; old S8 (upload-file) = **F4**, now after the probes; old S9 = **P1 and P2**; old S6 and S10 = **T2 to T6**. Where the two documents differ, the execution plan wins.

## 0. Data marker used below
**[R]** read-only, creates nothing. **[S]** changes schema or deployed code, creates no business data. **[D]** **creates data on staging** (owners, shops, orders, files, jobs, counters). A [D] step runs only after you explicitly approve its test data.

Disclosure: the workflow `staging-owner-smoke` was push-triggered on `web/**`, so my commit 0a56a2a started it on 2026-12-06 03:43Z and it placed **one cash order on the staging QA shop** (run 47604707891, [D]). I did not intend that. On 2026-12-08 I changed it and `owner-auth-staging` to manual-only on this branch. Staging also has the earlier runs of both workflows from November.

## 1. Order and dependencies

| Step | What | Depends on | Kind | Rollback |
|---|---|---|---|---|
| 0 | Backup + baseline (section 2, 3) | none | R (backup is a dashboard or `pg_dump` action by you) | n/a |
| S1a to S1c | `0015`, `0016`, `0017` licence | none; ledger rows per the ledger map | S | `rollback_0015_0017.sql`; **or** ledger-aware template v5 (`full_chain/ledger_aware_rollback/`, tested 42 cases PG16 and PG17, unapproved) |
| S2 | `0023` owner write policies | 0022 | S | `rollback_0023_0025.sql` |
| S3 | `0024` legacy claim | 0021, 0022 | S | same |
| S4 | `0025` security hardening | 0020 | S | same (**export `owner_claim_audit` first**; the rollback drops it) |
| S5 | deploy Edge Function `owner-auth` (with `/claim`), `verify_jwt=false` | S3 | S | redeploy previous version |
| S6 | seed one legacy test owner, issue and use a claim code | S1 to S5 | **D** | delete seeded rows |
| S6b | `0027` print eligibility | 0001-0010, 0018, 0025; **needs your D1-D5 answers** (`docs/DECISIONS_0027.md`) | S | `rollback_0027.sql` |
| S6c | `0028` 30-shop cap | `public.shops` only; apply after all test shops exist | S | `rollback_0028.sql` |
| S7 | **Shop-only** order limits `supabase/proposals/0026_shop_only_PROPOSAL.sql` (**only with your approved numbers**, `docs/OWNER_DECISIONS.md` C1, C2). The full proposal with the per-address layer stays **off** until probes P1 and P2 prove the address assumption | 0010, 0025 | S | `supabase/proposals/rollback_0026_PROPOSAL.sql` (same script for both) |
| S8 | deploy `upload-file` with the forwarded-header fix | none | S | redeploy previous version |
| S9 (now **P1** order-tracking probe and **P2** upload probe; P2 does not exist yet) | identity probes (section 8) | S7, S8 | D (counters; uploads for the upload probe) | purge after a day |
| S10 | smoke tests (sections 5 to 7) | all above | **D** | cleanup (section 10) |

Why 0028 comes late: the cap counts shops; the licence and claim tests create several. Staging has 3 shops, far from 30, so the cap itself is proven only by the local and CI concurrency tests (32 checks), not by creating 28 staging shops.
Before and after every [S] step, run the read-only checks in section 2 and compare with section 3. Stop at the first difference.

## 2. Fresh read-only baseline (run immediately before step 0 and before each step) [R]
Run in the Supabase SQL editor by someone with dashboard access (these are the repository's own read-only files):
1. `supabase/deploy/approval/preflight_readonly.sql` (ledger list and row counts of every data table)
2. `supabase/deploy/approval/schema_fingerprint_rollup.sql` (schema roll-up) and `supabase/deploy/owner_catch_up/digests.sql` (data digests)
3. Advisor listings (security and performance) saved as text.
Record the timestamp, the project ref, and the output hash (`sha256sum`) of each file into the evidence folder (section 9).

## 3. Expected results
- **Before S1:** ledger 16 entries (the staging list in `docs/MIGRATION_LEDGER_MAP.md`), 3 shops, roll-up equals `## START` in `supabase/deploy/approval/EXPECTED_ROLLUPS.txt`. If staging has moved on since 2026-12-06, stop and ask me to refresh.
- **After each step:** roll-up equals the matching section of `EXPECTED_ROLLUPS.txt`; row counts and data digests identical to the baseline (these steps change structure only). For S6b and S6c, `0027_print_eligibility_APPROVAL.md` and `0028_pilot_shop_cap_APPROVAL.md` list the expected objects.
- **Ledger:** the apply path records each migration itself; after a rollback there must be no row for a rolled-back migration (tested by the v5 kit: S10 and ledger equality by rows, count and SHA-256).

## 4. Backup and rollback requirements
- Staging is on the **free plan: no platform backups exist**. Before S1 you take a dashboard backup if your plan allows, otherwise `pg_dump -Fc` of the `public` and `auth` schemas, record its time and checksum, and restore it once into a scratch project to prove it works. I cannot do this: it needs your database credentials.
- Every [S] step has a tested local rollback (table above). Rollbacks never touch order, shop or owner data.
- A failed step: run its rollback, rerun section 2, confirm the roll-up equals the previous step. If the rollback itself fails, restore the backup; do not edit the ledger by hand.

## 5. Owner sign-in verification [D if it creates an owner; R if it signs in an existing one]
Uses the **TEST** staging build of the Android app (debug-signed) or the Windows/Linux desktop TEST builds, or the staging web copy.
1. Sign in with an existing staging owner (username and password). Expect: lands on the dashboard, no email asked. [R]
2. Wrong password: clear refusal, no account detail leaked. [R]
3. Recovery code sign-in and password reset with a recovery code, then confirm the old password fails. [D: changes that owner's credentials; use a throwaway owner]
4. New owner sign-up (`owner-auth-live.mjs`, 21 checks, workflow `owner-auth-staging`) [D: creates auth users, shops and memberships].
5. S6: the legacy claim: second use of the code refused, same user id and counts after the claim. [D]
Expected: all checks pass, no existing owner or shop changed (row counts only grow by the test rows).

## 6. Customer ordering and tracking smoke [D]
On the QA shop only (staging website copy): upload a PDF; quote; place a cash order; place a UPI/online order; open the tracking page with the code; wrong code refused; owner sees both orders. Creates: 2 orders, items, files, storage objects, events. Automated version: workflow `staging-owner-smoke` (one cash order per run).

## 7. Upload security, print agent, print/refund races

### 7a. Upload security [D: each accepted upload stores a file; rejected ones store nothing]
Expected: a type that is not PDF, JPEG or PNG (judged from the bytes) → 415; empty file → 400; PDF with no pages or over the page limit → 422; nothing stored in any of these; over 10 MB → 413; encrypted PDF → `encrypted_pdf`; unreadable PDF → `unreadable_pdf`; unknown shop 404; closed shop 409; the bucket `customer-files` is private by migration 0003 (verify: an anonymous read of an object path is denied); file names and contents never appear in function logs. After S8, the 31st upload in 10 minutes from one address returns 429, **including when the caller sends different first `X-Forwarded-For` values** (section 8). The checks that need no staging are already automated (`supabase/tests/upload_checks.test.js`).

### 7b. Print agent [D: creates `print_agents`, pairing rows, jobs]
Pair a test agent (TEST Windows or Linux build) to the QA shop: pairing code single use; a wrong code is refused and rate limited; the agent sees only its own shop's jobs; revoking the agent stops claims; an expired lease requeues only a printable order's job. A **real printer is needed to claim any print output was physical**; without hardware the result is "agent protocol verified", nothing more.

### 7c. Print/refund races (after S6b) [D]
Real concurrent actions on the QA shop, mirroring the 43 local checks: (1) refund while the job is queued → job cancelled; (2) refund while claimed → cancelled; (3) refund while printing → job left, owner notified (D1); (4) two simultaneous owner payment actions → one wins, one is refused; (5) agent claim racing a refund → never both; (6) revoke agent mid-job → unprintable order not requeued. Expected results as stated; any "printed after refund before it started" is a failure.

## 8. Identity probes (the open assumption behind the per-address limits) [D: counters; uploads for the upload probe]
After S7, run `.github/workflows/rate-limit-identity-probe.yml` (spoofed headers refused like a plain caller; `shared-edge` job has 0 refused; a normal order still works). **The upload and `place_order` per-address probes do not exist yet**; they would be new workflows that I will write only if you approve test traffic against those two paths. Until proven, ship per-shop limits only.

## 9. Evidence collection
Create `evidence/staging-<date>/` (outside the repository, or in a private branch; no personal data) holding for every step: the step id, the repository commit SHA, the approval you gave (message and time), the before and after outputs of section 2, their `sha256sum`, the test output, and any screenshot. Summarise pass/fail per step in one table. Do not paste keys or passwords. I can assemble the table if you attach the outputs.

## 10. Failure recovery and test-data cleanup
Rollback table in section 1 and the exact procedures in section 12; stop at the first difference; never repeat a step that may have half-applied. Test data created in [D] steps is labelled by the QA shop and the seeded test owner; cleanup is a delete of those rows by id, run by you or approved by you in advance (see the incident record `docs/INCIDENT_2026-12-06_STAGING_ORDER.md` for the exact dependency order of an order delete: event, then order, then file row, plus the storage object through the storage API).
**Customer-file cleanup stays OFF.** It was switched off on purpose (2026-11-14) until legal item 9 (retention) is decided. Do **not** add the repository secrets `QRQUICK_CLEANUP_URL` and `CLEANUP_SECRET`: with them set, a manual run deletes expired customer files. The daily red `cleanup-files` runs come from the old scheduled copy on `main`, not from this branch. Staging test files therefore stay in storage until you approve a one-off cleanup (`docs/OWNER_DECISIONS.md` E2).

## 11. Approvals I need from you (nothing proceeds without them)
1. Backup taken and checksummed (step 0), by you.
2. Approval of each [S] step by id (S1a to S5, S6b, S6c, S7, S8).
3. Approval of [D] test data per group: owner sign-up and claim (S6, section 5.3-5.5), customer smoke (section 6), upload and agent (7a, 7b), races (7c), probes (8).
4. D1 to D5 answers (`docs/DECISIONS_0027.md`) before S6b.
5. The four rate-limit numbers (`docs/ORDER_ABUSE_PROTECTION.md`) before S7, and whether to ship per-address now or after the probe.
6. Confirmation that 30 is the right pilot cap before S6c.

## 12. Exact apply and rollback procedure for every migration

**How to apply (the only method):** Supabase `apply_migration` with the file's exact bytes and the name in the table. **Never `supabase db push`** (the ledger names differ from the repository file names, so it could misread them: `owner_catch_up/RUNBOOK.md` R11).
Name rule: the file name without its number and `.sql`. Before applying, run `sha256sum` on the file and compare with the hash below; stop on any difference. The migration files contain no BEGIN/COMMIT of their own. Whether `apply_migration` wraps a file in one transaction is **not confirmed** for this tool (`owner_catch_up/RUNBOOK.md` G4), so a file that stops part-way may leave partial objects: the recovery is RUNBOOK section 6 (read the state, compare with the baseline, roll back the partial objects, re-apply). The rollback files each run in their own BEGIN/COMMIT. Apply one file, then section 2 and the expected roll-up, then the next.
After each apply run `supabase/deploy/approval/verify_after_step.sql` (read-only: row counts and digests must equal the baseline) and compare the schema roll-up with the matching block of `EXPECTED_ROLLUPS.txt` using `compare_fingerprint.py`.

| Step | File (sha256 prefix, full hashes in the listed file) | Ledger name | Hash list | Kind | Rollback file (sha256 prefix) | Rollback notes |
|---|---|---|---|---|---|---|
| S1a | `0015_licence_foundation.sql` `3dd8a938…` | `licence_foundation` | `approval/MIGRATIONS.sha256` | schema | `full_chain/rollback_0015_0017.sql` `0ebdeaf1…` | Also: restore from the Step 0 backup. Ledger-aware v5 template exists and is tested (42 cases, PG16/PG17) but is **not approved** |
| S1b | `0016_licence_admin_rpcs.sql` `644cfc68…` | `licence_admin_rpcs` | same | schema | same script (undoes 0017, 0016, 0015 together) | as above |
| S1c | `0017_licence_admin_read_rpcs.sql` `d9dce7ec…` | `licence_admin_read_rpcs` | same | schema | same | as above |
| S2 | `0023_owner_write_policies_and_indexes.sql` `d522dc74…` | `owner_write_policies_and_indexes` | same | schema | `full_chain/rollback_0023_0025.sql` `da9702cd…` | One script undoes 0025, 0024, 0023 together |
| S3 | `0024_owner_legacy_claim.sql` `8e3a247d…` | `owner_legacy_claim` | same | schema | same | **Export `owner_claim_audit` first**: the rollback drops it |
| S4 | `0025_security_hardening.sql` `c52c5944…` | `security_hardening` | same | schema | same | |
| S6b | `0027_print_eligibility.sql` `b7977a9c…1919` | `print_eligibility` | `approval/MIGRATIONS_0027_NOT_APPROVED.sha256` | schema (changes no row) | `full_chain/rollback_0027.sql` `c214bbe5…982f` | Restores the previous functions and triggers exactly (tested apply, rollback, re-apply on PG16 and PG17) |
| S6c | `0028_pilot_shop_cap.sql` `faf3976f…` | `pilot_shop_cap` | `approval/0028_pilot_shop_cap_APPROVAL.md` | schema (changes no row) | `full_chain/rollback_0028.sql` `0e4997d2…` | Drops the trigger and two functions |
| S7 | `proposals/0026_shop_only_PROPOSAL.sql` `b333ea02…` | `order_shop_limits` (my proposed name; you may choose another) | this document | schema | `proposals/rollback_0026_PROPOSAL.sql` `cc46056a…` | Restores place_order x2, quote_order and request_client_key exactly (captured from the hosted chain through 0025); drops `_flood_guard`. Tested exact-restore PG16/PG17 |
| (not now) | `proposals/0026_order_flood_protection_PROPOSAL.sql` `6618950c…` | n/a | n/a | n/a | same rollback | **Per-address layer: disabled until probes P1 and P2 pass** |

**How to run a rollback:** open the rollback file, check its hash, run it as one statement list in the SQL editor (or `execute_sql`) of the same project, then run section 2 and compare the roll-up with the *previous* step's block. The scripts refuse or change nothing outside their own objects.
**Ledger caveat (important):** rollback scripts undo the schema, **not** the ledger row that `apply_migration` wrote (`owner_catch_up/RUNBOOK.md` 6.3). After a rollback the ledger would still list the migration, which is misleading. A ledger-clean undo is a ledger-aware procedure that is tested only for S1 (v5 template) and **approved for nothing**. On staging, a ledger-clean rollback of any step therefore means **restoring the Step 0 backup** (test data only), or accepting a documented stale ledger row that you approve in writing. I will not edit the ledger by hand.

## 13. Free-plan backup limitation, stated plainly
The staging project is on the Supabase **free plan, which has no platform backups and no point-in-time recovery**. If a step damages data, there is nothing to restore unless you make a copy first. Therefore:
1. Before S1 you create a full logical copy yourself (`pg_dump -Fc` of the `public` and `auth` schemas, using the database password from the dashboard, which I do not have), record its time and sha256, and keep it outside the project. The helper `supabase/deploy/owner_catch_up/backup_and_verify.sh` is the written procedure.
2. You **restore it once into a scratch project** and confirm the row counts and digests match; an untested backup is not accepted as a backup.
3. Storage objects (customer files, shop assets, QR images) are **not** in a database dump; for staging they are test files and are not backed up. Production needs a separate decision.
4. Without steps 1-2 no [S] or [D] step should start. A paid plan would add automatic backups; that is your decision, not a requirement of this plan.

## 14. Staging workflows are manual-only
`staging-owner-smoke`, `owner-auth-staging` and `rate-limit-identity-probe` start only from "Run workflow" (`workflow_dispatch`); `cleanup-files` too. A test (`web/tests/workflow-safety.test.js`, run on every push by the unit-test workflow) fails if any of the four gets a push or pull-request trigger, or if a push-triggered workflow starts calling the staging APIs.
Push-triggered builds (`android-apk`, `desktop-*`, `windows-installer-*`) only embed the staging address and publishable key in the packages; they send no requests to it. `apk-release.yml` publishes a GitHub pre-release and starts only from a change to `.github/apk-release-request.txt`; it was not touched and needs the release keystore secret to sign.


## 15. Update 2026-12-10: what an ordinary push can and cannot do to staging

Checked workflow by workflow (every `.github/workflows/*.yml`, trigger and what it sends):

- **Manual-only** (`workflow_dispatch` only; a regression test fails if a `push` trigger comes back): `staging-owner-smoke`, `owner-auth-staging`, `rate-limit-identity-probe`, `cleanup-files`.
- **Release publisher:** `apk-release.yml` starts only from a push to its one request file, `.github/apk-release-request.txt`.
- **Push-triggered workflows that carry the staging address** (`android-apk`, `desktop-owner-app`, `pages`, `windows-installer-*`) contain it only as build configuration; none calls a data endpoint (tested).
- **Found and fixed:** the desktop smoke test (`desktop/tests/smoke.cjs`) used to submit a made-up sign-in to the real staging `owner-auth` function on every desktop push, about four times per run. That function records a rate-limit counter through `consume_rate_limit`, so staging received small automatic writes (counter rows only; no owners, shops, orders or files). Since commit 6c815fd the smoke answers that request locally, blocks anything else bound for the hosted project and fails if a request escapes; `web/tests/workflow-safety.test.js` fails if a push-run test submits the sign-in form without such a shield (checked by removing the shield). The counter rows already written are harmless and expire; I have not touched them.
- **PostgreSQL 17 evidence added to CI:** the backup-restore fingerprint test (`supabase/tests/restore/run_restore_fingerprint.sh`: restored schema, row digests, whole-database data hash and the 16-row ledger all equal the pre-change state; a second restore gives the same result; the source is untouched; S1 and its ledger-aware rollback work on the restored copy) and the four S1 OID-collision cases (`collision_local.sh` on a private PG17 cluster created by the job). The free-plan consequence is unchanged: no platform backups exist, so Step 0 is your manual `pg_dump -Fc`, restored once into a scratch database before anything is applied.
