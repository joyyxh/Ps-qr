# Staging readiness package (QRquick, staging project `qrquick-staging`, ref `nbzojqlqkrydcjtogwrb`)

> **STATUS 2026-12-08: NOTHING IN THIS DOCUMENT HAS BEEN RUN AGAINST STAGING OR PRODUCTION.** It is the plan you approve, step by step.
> Each hosted step needs its own approval from you. Production is out of scope here. The detailed per-step file hashes live in
> `supabase/deploy/approval/` and the older `docs/STAGING_APPROVAL.md`; this document adds the full order, the tests and the evidence rules.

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
| S7 | `0026` proposal (**only with your approved numbers**, `docs/ORDER_ABUSE_PROTECTION.md`) | 0010, 0025 | S | `supabase/proposals/rollback_0026_PROPOSAL.sql` |
| S8 | deploy `upload-file` with the forwarded-header fix | none | S | redeploy previous version |
| S9 | identity probes (section 8) | S7, S8 | D (counters; uploads for the upload probe) | purge after a day |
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
Rollback table in section 1; stop at the first difference; never repeat a step that may have half-applied. Test data created in [D] steps is labelled by the QA shop and the seeded test owner; cleanup is a delete of those rows by id, run by you or approved by you in advance. Customer files expire by retention; the cleanup job needs the repository secrets `QRQUICK_CLEANUP_URL` and `CLEANUP_SECRET` (currently unset: the scheduled run on `main` fails daily for that reason).

## 11. Approvals I need from you (nothing proceeds without them)
1. Backup taken and checksummed (step 0), by you.
2. Approval of each [S] step by id (S1a to S5, S6b, S6c, S7, S8).
3. Approval of [D] test data per group: owner sign-up and claim (S6, section 5.3-5.5), customer smoke (section 6), upload and agent (7a, 7b), races (7c), probes (8).
4. D1 to D5 answers (`docs/DECISIONS_0027.md`) before S6b.
5. The four rate-limit numbers (`docs/ORDER_ABUSE_PROTECTION.md`) before S7, and whether to ship per-address now or after the probe.
6. Confirmation that 30 is the right pilot cap before S6c.
