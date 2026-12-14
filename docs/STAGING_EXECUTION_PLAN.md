# Staging execution plan (frozen candidate `6c815fd`, documentation `4acca23` plus this plan)

> **STATUS: NOTHING IN THIS PLAN HAS BEEN RUN.** Not one hosted read, write, deployment or workflow has been started for it. It is the sequence you approve **one step at a time**.
> Target of every step: staging project `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`). **Production (`printnest`, ref `qvnwqrevgyootaaunrto`) is out of scope and untouched.**
> Written 2026-12-11. The last time anyone read hosted state was 2026-12-06 (staging ledger 16 entries, 3 shops, QA shop has 20 orders). Step P0 refreshes it; if anything differs, **stop and ask me to refresh the plan**.

## How to read this plan
- **Kind:** **R** = read-only; **S** = changes schema or deployed code but creates no business data; **D** = creates or changes data on staging (owners, shops, orders, files, jobs, counters).
- **Each step has its own approval sentence.** A reply of "go ahead" or an answer in `OWNER_DECISIONS.md` is **not** an approval. I will not start a step until your message contains that step's exact sentence (you may paste several sentences in one message; I still run them one at a time and stop at the first difference).
- **Rules for every S step:** (1) run the read-only preflight and compare with the previous step's expected result; (2) check the file hash; (3) apply with Supabase `apply_migration` using the file's exact bytes and the ledger name given (never `supabase db push`); (4) run `verify_after_step.sql` and the roll-up comparison; (5) save the evidence; (6) stop at any difference and run that step's rollback only if you approve it in writing.
- **Whether `apply_migration` wraps a file in one transaction is unconfirmed** (`owner_catch_up/RUNBOOK.md` G4). The migration files carry no BEGIN/COMMIT. A half-applied step is therefore possible in theory; the response is the rollback (which uses `IF EXISTS`) followed by the roll-up check.
- **Ledger rule:** `apply_migration` writes one ledger row per migration. **Rollback scripts undo the schema but not that row** (`RUNBOOK.md` 6.3). Only the S1 ledger-aware template removes ledger rows and it is tested only for S1. For every other step the ledger-clean way back is restoring the P0 backup. Never edit the ledger by hand.

## Files used (SHA-256 at `6c815fd`; check each before using it)
| File | SHA-256 |
|---|---|
| `supabase/deploy/approval/preflight_readonly.sql` | `750daa742784b19958d9e596f95fe0666c346aa42425372844ccea97f2702045` |
| `supabase/deploy/approval/schema_fingerprint_rollup.sql` | `c4296c6ee9a52b0c4a0c3c3f6e0d0cbb3f9f7a7a5b49bd5b92597d745d00032b` |
| `supabase/deploy/approval/verify_after_step.sql` | `b044c4e6302a9cfebac22bc114901c1e886f75d626391486f22c71a2e9943514` |
| `supabase/deploy/owner_catch_up/digests.sql` | `97c18ba8e06fc861eddd10c07c85d9802da07fd8bd2c5963368d9551c24b078d` |
| `supabase/deploy/approval/compare_fingerprint.py` | `f160316a8e08d529f041fe064b53247442e96cfeb4ab3b8045e5b9baf21d21ef` |
| `supabase/deploy/approval/EXPECTED_ROLLUPS.txt` | `86463ef5d8cebeb22e07ee1717507f94ed2fdbfa79a1fae7dd89db51cdb75eca` |
| `supabase/deploy/owner_catch_up/backup_and_verify.sh` | `f32249363fd3d0fbd750dc1f5cb4bd7e3a9ff8de3efc03f0721b8295c00f628e` |
| `supabase/deploy/full_chain/ledger_aware_rollback/rollback_s1_ledger_aware.v5.tmpl.sql` | `04fb79b2fd16f602a75d8b4d6742375339f21da447dc95493e2cddfab8fa23a3` |

Migration, rollback and function hashes are listed in the step that uses them. Hash-lists in the repository: `supabase/deploy/approval/MIGRATIONS.sha256`, `ROLLBACKS.sha256`, `MIGRATIONS_0027_NOT_APPROVED.sha256`, `ROLLBACKS_0027_NOT_APPROVED.sha256`.

## Summary table
| Step | What | Kind | Depends on | Needs from you first |
|---|---|---|---|---|
| P0 | Manual backup, restore proof, fresh read-only baseline | R (backup is your action) | none | your database access |
| S1a | migration 0015 licence foundation | S | P0 | P0 evidence accepted |
| S1b | migration 0016 licence admin RPCs | S | S1a | none |
| S1c | migration 0017 licence admin read RPCs | S | S1b | none |
| S2 | migration 0023 owner write policies and indexes | S | S1c | none |
| S3 | migration 0024 owner legacy claim | S | S2 | export of `owner_claim_audit` rows is empty-or-saved |
| S4 | migration 0025 security hardening | S | S3 | none |
| S5 | migration 0027 print eligibility | S | S4 | answers D1 to D5 (`OWNER_DECISIONS.md` B1 to B5) |
| S6 | migration 0028 30-shop cap | S | S5 | confirmation that 30 is the cap (A1) |
| S7 | shop-only order limits (optional) | S | S6 | approved numbers C1 and C2 |
| F1 | deploy function `owner-auth` | S | S4 | none |
| F2 | deploy function `print-agent` | S | S5 | none |
| F3 | deploy function `owner-file-link` (only if it differs) | S | S4 | none |
| P1 | forwarded-address probe on `track_order` (existing workflow) | D (counters only) | S4 (track_order limit is already on staging since 0010) | approval E6 |
| P2 | upload identity probe (workflow **does not exist yet**) | D (counters, test uploads) | P1 passed | approval E6, then two separate approvals: `Approve P2-BUILD` (I write the workflow, not run) and `Approve P2-RUN` (I run it once) |
| F4 | deploy function `upload-file` with the forwarded-header fix | S | P1 and P2 passed | its own `Approve F4` (passing both probes does not authorise deployment) |
| T1 | owner sign-in checks on an existing owner | R | S1 to S4, F1 | none |
| T2 | legacy-owner seed and claim | D | T1, S3, F1 | test-data approval |
| T3 | new-owner sign-up workflow `owner-auth-staging` | D | F1 | test-data approval |
| T4 | customer ordering and tracking smoke `staging-owner-smoke` | D | S5, S6 | test-data approval |
| T5 | upload security checks | D | F4 (or the current function if F4 is not approved) | test-data approval |
| T6 | print-agent pairing and print/refund race checks | D | S5, F2 | test-data approval |
| A1 | physical acceptance on real devices and a printer | D (real use) | T1 to T6 | devices, printer, signing |

Order **S7 is optional** and is not in your list of nine groups; I added it because the shop-only limits are the recommended abuse protection. Skip it and nothing else changes.

## P0. Manual backup, restore proof and baseline  (kind R for staging; you create files outside the project)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`), database and storage metadata only. Nothing is written to staging.
- **Free-plan limitation (read this):** the project is on the Supabase **free plan: no platform backups and no point-in-time recovery**. If a step damages data and you have no copy, there is nothing to restore. Hence this step comes first and nothing else starts without it. A paid plan would add automatic backups; that is your decision, not a requirement of this plan. Storage objects (customer files) are **not** in a database dump; staging holds test files only, so they are not backed up. Production needs its own decision.
- **Read-only preflight (you or an operator with dashboard access run the repository's own read-only files):** `preflight_readonly.sql` (ledger and row counts of every data table), `schema_fingerprint_rollup.sql`, `digests.sql`, the security and performance advisor listings saved as text, and a list of deployed functions with versions (read-only `list_edge_functions`).
- **Backup (your action; I never hold the database password):** `pg_dump -Fc --no-owner` of the schemas `public`, `auth` **and `supabase_migrations`** (the ledger lives there; the earlier wording left it out). Record time, file size and `sha256sum`. `backup_and_verify.sh` is the written procedure. Keep the file outside the project.
- **Restore proof (mandatory):** restore the dump into a **new scratch database or scratch Supabase project, never into staging**, run the same three read-only files there and confirm the ledger (16 rows), roll-up and digests equal the staging output from the preflight. The restore logic itself is tested: `supabase/tests/restore/run_restore_fingerprint.sh` passes 17/17 on PostgreSQL 16 and 17 (a restored backup equals the original in schema, data and ledger). An untested backup is not accepted as a backup.
- **Expected result:** ledger 16 entries (list in `docs/MIGRATION_LEDGER_MAP.md`), 3 shops, roll-up equals `## START` in `EXPECTED_ROLLUPS.txt` (columns 16, constraints 116, functions 53, indexes 51, policies 16, rls 16, triggers 7). If staging has moved on, stop.
- **Creates or modifies data:** no.
- **Rollback:** none needed (nothing changed). The dump is the rollback for every later step.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `P0 DONE: I took a pg_dump -Fc backup of public, auth and supabase_migrations from qrquick-staging, restored it into a scratch database, and the ledger, roll-up and digests matched. Backup sha256: <value>. Claude may run the read-only preflight and report the comparison.`

## S1a. Migration 0015 `licence_foundation`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0015_licence_foundation.sql`  SHA-256 `3dd8a9385f8fbca278f0c40b88da0d1f592046fd75f142d31ee998cd7c7b5ea0`. **Ledger name:** `licence_foundation`. **Dependencies:** P0; none of the licence tables may exist yet.
- **What it does:** creates the licence tables and their policies. No existing table is altered.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## START`** in `EXPECTED_ROLLUPS.txt`; ledger must have 16 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `licence_foundation`, exact file bytes.
- **Expected result:** roll-up equals **`## after S1a`**; ledger has 17 rows (the new row is `licence_foundation`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0015_0017.sql` SHA-256 `0ebdeaf118e8f9ed364baf2a3e65ce308cdffe5fc561e7974924f23901b5d712`. The script undoes 0017, 0016 and 0015 together and is safe to run after any of them (tested at every intermediate state: 42 cases on PostgreSQL 16 and 17). **Ledger:** the scripted rollback leaves the `licence_foundation` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## START`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S1a: apply migration 0015 (licence_foundation, sha256 3dd8a9385f8f) to qrquick-staging only.`

## S1b. Migration 0016 `licence_admin_rpcs`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0016_licence_admin_rpcs.sql`  SHA-256 `644cfc689514f55ed94fe1e81c5adbe142a4da2ecb003cd291dd6774b953cea6`. **Ledger name:** `licence_admin_rpcs`. **Dependencies:** S1a applied.
- **What it does:** adds the licence admin functions.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S1a`** in `EXPECTED_ROLLUPS.txt`; ledger must have 17 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `licence_admin_rpcs`, exact file bytes.
- **Expected result:** roll-up equals **`## after S1b`**; ledger has 18 rows (the new row is `licence_admin_rpcs`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0015_0017.sql` SHA-256 `0ebdeaf118e8f9ed364baf2a3e65ce308cdffe5fc561e7974924f23901b5d712`. Same script as S1a. **Ledger:** the scripted rollback leaves the `licence_admin_rpcs` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S1a`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S1b: apply migration 0016 (licence_admin_rpcs, sha256 644cfc689514) to qrquick-staging only.`

## S1c. Migration 0017 `licence_admin_read_rpcs`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0017_licence_admin_read_rpcs.sql`  SHA-256 `d9dce7ec3ff6cc94b49b43478c81f38e4fdacceecd09b5beac2286f56f0dfa13`. **Ledger name:** `licence_admin_read_rpcs`. **Dependencies:** S1b applied.
- **What it does:** adds the read-only licence admin functions.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S1b`** in `EXPECTED_ROLLUPS.txt`; ledger must have 18 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `licence_admin_read_rpcs`, exact file bytes.
- **Expected result:** roll-up equals **`## after S1c`**; ledger has 19 rows (the new row is `licence_admin_read_rpcs`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0015_0017.sql` SHA-256 `0ebdeaf118e8f9ed364baf2a3e65ce308cdffe5fc561e7974924f23901b5d712`. Same script as S1a. **Ledger:** the scripted rollback leaves the `licence_admin_read_rpcs` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S1b`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S1c: apply migration 0017 (licence_admin_read_rpcs, sha256 d9dce7ec3ff6) to qrquick-staging only.`

**Optional ledger-aware rollback for S1 (separate approval, not part of S1a to S1c):** `supabase/deploy/full_chain/ledger_aware_rollback/rollback_s1_ledger_aware.v5.tmpl.sql` (SHA-256 `04fb79b2…23a3`) removes the schema **and** the three ledger rows; it needs the `<<role>>` placeholders filled by `supabase/tests/rollback_s1/fill_template.py` and has not been run on any hosted database. Approval sentence if you ever want it: `Approve S1-LEDGER-ROLLBACK: run the ledger-aware S1 rollback on qrquick-staging after I confirm the filled file.`

## S2. Migration 0023 `owner_write_policies_and_indexes`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0023_owner_write_policies_and_indexes.sql`  SHA-256 `d522dc7433e923c1ef991b3207629b1b3869b9185e4bd3956733a27897e5de2f`. **Ledger name:** `owner_write_policies_and_indexes`. **Dependencies:** S1c applied.
- **What it does:** replaces the owner write policies and adds indexes. Existing owners and memberships keep their access (tested: the legacy-owner and username-sign-in checks).
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S1c`** in `EXPECTED_ROLLUPS.txt`; ledger must have 19 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `owner_write_policies_and_indexes`, exact file bytes.
- **Expected result:** roll-up equals **`## after S2`**; ledger has 20 rows (the new row is `owner_write_policies_and_indexes`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0023_0025.sql` SHA-256 `da9702cd1b6fe5c483cb1f188bf346c979c5c4c4b0807e89ec30348e08ae74f3`. One script undoes 0025, 0024 and 0023 together. **Ledger:** the scripted rollback leaves the `owner_write_policies_and_indexes` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S1c`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S2: apply migration 0023 (owner_write_policies_and_indexes, sha256 d522dc7433e9) to qrquick-staging only.`

## S3. Migration 0024 `owner_legacy_claim`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0024_owner_legacy_claim.sql`  SHA-256 `8e3a247d6569153f75f4e6ceaa4de74c398761eed2aad1996ec2a54b6e249f69`. **Ledger name:** `owner_legacy_claim`. **Dependencies:** S2 applied; 0021 and 0022 already applied (they are).
- **What it does:** adds the legacy-owner claim path: `owner_claim_audit` table (append-only) and the claim functions. Creates no owner and consumes no code.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S2`** in `EXPECTED_ROLLUPS.txt`; ledger must have 20 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `owner_legacy_claim`, exact file bytes.
- **Expected result:** roll-up equals **`## after S3`**; ledger has 21 rows (the new row is `owner_legacy_claim`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0023_0025.sql` SHA-256 `da9702cd1b6fe5c483cb1f188bf346c979c5c4c4b0807e89ec30348e08ae74f3`. Same script as S2. **Before applying, export the rows of `owner_claim_audit` if the table already exists (it should not); this rollback drops it.** **Ledger:** the scripted rollback leaves the `owner_legacy_claim` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S2`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S3: apply migration 0024 (owner_legacy_claim, sha256 8e3a247d6569) to qrquick-staging only.`

## S4. Migration 0025 `security_hardening`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0025_security_hardening.sql`  SHA-256 `c52c5944c17ff8281288cde3b9b263e85a4003ad6563a8fa2a7c255360237e8c`. **Ledger name:** `security_hardening`. **Dependencies:** S3 applied; 0020 already applied.
- **What it does:** security hardening of owner functions and grants.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S3`** in `EXPECTED_ROLLUPS.txt`; ledger must have 21 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `security_hardening`, exact file bytes.
- **Expected result:** roll-up equals **`## after S4`**; ledger has 22 rows (the new row is `security_hardening`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0023_0025.sql` SHA-256 `da9702cd1b6fe5c483cb1f188bf346c979c5c4c4b0807e89ec30348e08ae74f3`. Same script as S2. **Ledger:** the scripted rollback leaves the `security_hardening` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S3`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S4: apply migration 0025 (security_hardening, sha256 c52c5944c17f) to qrquick-staging only.`

## S5. Migration 0027 `print_eligibility`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0027_print_eligibility.sql`  SHA-256 `b7977a9c9e26075f13499b72dbc6512a4a64801c70d7269279c9f3e91c0f1919`. **Ledger name:** `print_eligibility`. **Dependencies:** S4 applied; 0001-0010 and 0018; **your answers D1 to D5** (`docs/DECISIONS_0027.md`, `OWNER_DECISIONS.md` B1 to B5).
- **What it does:** makes an order eligible for automatic printing only when its payment allows it, cancels queued print jobs for refunded or cancelled orders, requeues expired claims safely and locks payment changes during printing. **It changes no existing row.** D5 (cash orders print only after the owner marks cash received) changes behaviour for shops that print first and collect at pickup. Effect on staging data: none now; it governs future orders.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after S4`** in `EXPECTED_ROLLUPS.txt`; ledger must have 22 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `print_eligibility`, exact file bytes.
- **Expected result:** roll-up equals **`## after 0027 (print_eligibility)`**; ledger has 23 rows (the new row is `print_eligibility`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0027.sql` SHA-256 `c214bbe5bce4d5e6d6297a4713b6dcf24f63621b8b4d9f233889ef2b43af982f`. Restores the previous functions and triggers exactly (tested apply, rollback, re-apply on PostgreSQL 16 and 17, plus 43 concurrent print and refund checks). **Ledger:** the scripted rollback leaves the `print_eligibility` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after S4`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S5: apply migration 0027 (print_eligibility, sha256 b7977a9c9e26) to qrquick-staging only.`
- **Extra evidence for this step:** `supabase/deploy/approval/0027_print_eligibility_APPROVAL.md` lists the exact objects; they must all appear.

## S6. Migration 0028 `pilot_shop_cap`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/migrations/0028_pilot_shop_cap.sql`  SHA-256 `faf3976f3f68136c86a61aa49eeaef293187fc2ccb2a9867da63be6bd9c3b48c`. **Ledger name:** `pilot_shop_cap`. **Dependencies:** S5 applied (the cap only needs `public.shops`; it is applied late so test shops created earlier are not blocked).
- **What it does:** adds `public.pilot_shop_limit()` (returns 30) and a BEFORE INSERT trigger `shops_pilot_cap`: shop 31 is refused with code `QR001` and a plain message; two simultaneous creations can never both pass. **Existing shops, memberships, orders and files are untouched**; if more than 30 shops ever exist nothing is deleted or disabled. Staging has 3 shops, so the cap itself is proven only by the local and CI tests (32 checks), not by creating 28 shops.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after 0027 (print_eligibility)`** in `EXPECTED_ROLLUPS.txt`; ledger must have 23 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `pilot_shop_cap`, exact file bytes.
- **Expected result:** roll-up equals **`## after 0028 (pilot_shop_cap)`**; ledger has 24 rows (the new row is `pilot_shop_cap`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/deploy/full_chain/rollback_0028.sql` SHA-256 `0e4997d22c283375d95f6d902a57796d6b0cb4835ce2fdf6fdb27ac46a63f019`. Drops the trigger and two functions; no data involved. **Ledger:** the scripted rollback leaves the `pilot_shop_cap` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after 0027 (print_eligibility)`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S6: apply migration 0028 (pilot_shop_cap, sha256 faf3976f3f68) to qrquick-staging only.`

*Note on S6 and the expected roll-up:* the "after 0028" block in `EXPECTED_ROLLUPS.txt` was computed on 2026-12-11 on a local PostgreSQL 16 database from the repository files. It has never been compared with a hosted project.


## S7. Migration 0026 `order_shop_limits`  (kind S: changes structure, creates no data)
- **Target:** `qrquick-staging` (ref `nbzojqlqkrydcjtogwrb`).
- **File:** `supabase/proposals/0026_shop_only_PROPOSAL.sql`  SHA-256 `b333ea0212fa7fb930e10325a76bdae372ea52d54cf4652a393c41bfbf940c83`. **Ledger name:** `order_shop_limits`. **Dependencies:** S6 applied; 0010 and 0025; **your approved numbers C1 (orders per shop per hour, proposed 200) and C2 (quotes per shop per minute, proposed 600)**.
- **What it does:** **OPTIONAL.** Adds `_flood_guard` and counts validated `place_order` and `quote_order` calls per shop. Per-address limits are **disabled** (they pass null). `request_client_key` and `track_order` are untouched. Legitimate effect: a shop receiving more than 200 orders in an hour, or 600 quotes in a minute, is refused with 54000 and a wait message until the window passes. The name `order_shop_limits` is my proposal; you may choose another.
- **Read-only preflight:** run the three read-only files; the roll-up must equal **`## after 0028 (pilot_shop_cap)`** in `EXPECTED_ROLLUPS.txt`; ledger must have 24 rows; stop on any difference.
- **Backup requirement:** P0 backup taken, checksummed and restore-proven; no step starts without it.
- **Apply:** `apply_migration`, name `order_shop_limits`, exact file bytes.
- **Expected result:** roll-up equals **`## after S7 (shop-only order limits ...)`**; ledger has 25 rows (the new row is `order_shop_limits`); `verify_after_step.sql` shows every row count and digest identical to the baseline (this migration changes no row).
- **Creates or modifies data:** no.
- **Rollback and restore:** `supabase/proposals/rollback_0026_PROPOSAL.sql` SHA-256 `cc46056ae99a9720c38013a25b068df42bc2030f056f13114e6661b6448ab468`. Restores `place_order` (two versions), `quote_order` and `request_client_key` exactly as captured through 0025 and drops `_flood_guard`; tested by exact before/after dump comparison (22 + 15 checks). **Ledger:** the scripted rollback leaves the `order_shop_limits` ledger row behind; the ledger-clean route is restoring the P0 backup into a fresh project or, for S1 only, the ledger-aware template (separate approval). After any rollback re-run the roll-up and compare with **`## after 0028 (pilot_shop_cap)`**.
- **Evidence before proceeding:** saved before and after outputs of `preflight_readonly.sql`, `schema_fingerprint_rollup.sql` and `digests.sql` with their `sha256sum`; the step id, `6c815fd`, the time, and your approval message.
- **Approval sentence:** `Approve S7: apply migration 0026 (order_shop_limits, sha256 b333ea0212fa) to qrquick-staging only.`

## F1 to F4. Function deployments  (kind S: deployed code, no data)
Method: Supabase `deploy_edge_function`, exact repository files, `verify_jwt` as stated. **Before each deployment** a read-only listing records the deployed version, its last-updated time and, via `get_edge_function`, a hash of the deployed body; that record is the rollback target (redeploy it). I do not know what is deployed on staging today; the listing decides. A function whose deployed body already equals the repository file is skipped.

| Step | Function | Files (SHA-256) | `verify_jwt` | Depends on | What changes |
|---|---|---|---|---|---|
| F1 | `owner-auth` | `index.ts` `4e5484d7386a52379218323dceb34d6248d3f753bbe234a2750c41716fe36764`; `owner-auth.js` `0ba33622458070f7b4a89822fb66955b3802218f26d41f0469880b8a22eb3242`; `rules.js` `15355f88cd1493c0629053d115a24ca75d91e8f5955ff803cd82d3cdf0606fdc` | false (it authenticates itself) | S4 (0024 claim, 0025) | adds the `/claim` route; sign-in, sign-up and recovery unchanged |
| F2 | `print-agent` | `index.ts` `acc6819dac31eaee3b61b9733e086de6c4f25615bca45db12430b1ae761153cc` | as currently deployed | S5 (same RPC names, 0027 changes their behaviour) | stops using forwarded headers for identity: limits are the agent token (240/min) and one shared pairing counter (10/10 min) |
| F3 | `owner-file-link` | `index.ts` `c9a928ecf7b0a78769724143891190dae7bebf35bc799d5b93abe9c0a3165d21` | as currently deployed | S4 | deploy only if the listing shows it differs |
| F4 | `upload-file` | `index.ts` `f2d9a788acb5ff6588b453505b78d453d4748544dcce60dffb0536d917424f82`; `checks.js` `f91ede832b7f4822c5d287192d31104693c4a3cac0e3fbf90291295e8f125967` | as currently deployed | **P1 and P2 passed** | counts uploads on the last `X-Forwarded-For` entry only; limit unchanged (30 per 10 minutes per key) |

- **Read-only preflight:** deployed-function listing; the database roll-up equals the block of the last applied migration.
- **Expected result:** listing shows the new version; a harmless unauthenticated request returns the function's normal refusal (no data written). Specific per-function checks are the T-steps.
- **Creates or modifies data:** no (the T-steps do).
- **Rollback:** redeploy the recorded previous version. If none existed, delete is **not** part of this plan; ask me.
- **Evidence:** deployed-version listing before and after, file hashes, your approval message.
- **F4 must not be deployed before both P1 (order-tracking probe) and P2 (upload probe) have passed, and then only after its own `Approve F4`.** The one assumption in doubt is that the platform appends the real caller address as the last `X-Forwarded-For` entry and a caller cannot fake it. If the gateway adds more than one proxy hop, every customer would share one key and be throttled together.
- **Approval sentences:** `Approve F1: deploy owner-auth (index.ts 4e5484d7…, owner-auth.js 0ba33622…, rules.js 15355f88…) to qrquick-staging, verify_jwt false.` · `Approve F2: deploy print-agent (index.ts acc6819d…) to qrquick-staging.` · `Approve F3: deploy owner-file-link (index.ts c9a928ec…) to qrquick-staging.` · `Approve F4: deploy upload-file (index.ts f2d9a788…, checks.js f91ede83…) to qrquick-staging, because P1 and P2 passed.`

## P1 and P2. Forwarded-address probes  (kind D: rate-limit counters, and test uploads for P2)
**Do not run unless you approve E6.** Nothing here has been run.

**P1, the existing workflow `.github/workflows/rate-limit-identity-probe.yml`** (manual "Run workflow" only; SHA-256 of the file: `git hash-object` at the frozen commit, recorded in the evidence folder). Target: staging REST endpoint with the public staging key already in the app builds. It sends **200 anonymous `track_order` calls** for a tracking code that does not exist (`ZZZZ-ZZZZ`): four cases of 40 calls (no header; a different `X-Forwarded-For` on every call; different `X-Real-IP`; different `CF-Connecting-IP`), 70 seconds apart, plus two runner jobs of 20 calls each in the same minute.
- **Every write it can cause:** only rows in `public.rate_limits` (primary key `key`, `window_start`, `hits`), written by `consume_rate_limit` with keys of the form `track:<address-string>`. Worst case about 130 rows: if the gateway believes spoofed headers, up to 40 distinct keys per spoofed case (3 cases) plus 1 per real runner address; if it does not, about 5 rows. **No order, owner, shop, file, auth user, storage object or function setting is written or changed**; no function is deployed; no secret is added. `track_order` for an unknown code returns "not found" and writes nothing else. The GitHub run log and step summary are also written (repository side).
- **What a pass means:** case B and D (spoofed headers) are refused like case A (so the identity is not the header the caller writes), and the shared-edge jobs show 0 refused (so real callers do not share one key). **Caveat:** this proves the assumption on the REST path only.
- **Cleanup:** none required. `purge_old_rate_limits()` deletes counters older than a day but only runs inside the `cleanup-files` job, which is deliberately off. The rows are harmless (a few hundred bytes, each window is one minute and each row is overwritten when its key is next used). If you want them gone, the exact statement is `delete from public.rate_limits where key like 'track:%' and window_start < now() - interval '1 day';` run by you or approved by you in advance; I will not run it unasked.
- **Rollback:** nothing to roll back (no schema or setting changed).
- **Evidence:** the run link, the four CASE lines and the two SHARED-EDGE lines, the runner address, and a before/after count of `rate_limits` rows.
- **Approval sentence:** `Approve P1: run the rate-limit-identity-probe workflow once against qrquick-staging, writing only rate_limits counter rows.`

**P2, the upload identity probe: does not exist.** `upload-file` is an Edge Function, whose gateway path may differ from the REST path, so P1 does not prove it. I will write a workflow (manual-only, a few dozen requests with a made-up shop slug and tiny invalid bodies) **only after you approve**. Writes it would cause: `rate_limits` counter rows with keys of the form `upload:<address-string>`; invalid or oversize bodies are refused before anything is stored, so no storage object, file row or order is created. Writing it and running it are separate approvals; `Approve P1` covers neither. Approval sentence: `Approve P2-BUILD: write the upload identity probe workflow (manual-only), do not run it.` then later `Approve P2-RUN: run the upload identity probe once against qrquick-staging.`
**If P1 or P2 fails:** per-address limits and the `upload-file` fix stay off; F4 is not deployed; the current upload limit stays as it is.

## T1 to T6. Tests that sign in, create or use data  (T1 read-only; T2 to T6 are kind D)
Each T-step runs only after its own **test-data approval**. Data they create is labelled by the QA shop and the throwaway test owners, and is cleaned up by a delete of those rows by id that **you run or approve in advance** (`docs/INCIDENT_2026-12-06_STAGING_ORDER.md`; I never delete anything on my own). Every one is also a backup candidate: take a fresh dump before the first D step if more than a day has passed since P0.

| Step | What | Target | Creates or changes | Expected | Rollback / cleanup | Approval sentence |
|---|---|---|---|---|---|---|
| T1 | Sign in an **existing** staging owner (username and password) on the TEST app, then a wrong password | staging auth via the app | nothing (a sign-in writes one rate-limit counter) | dashboard opens, no email asked; wrong password gives a plain refusal and leaks no detail | none | `Approve T1: sign in one existing owner on the staging TEST app.` |
| T2 | Seed one legacy test owner, issue a claim code, claim it; second use must be refused | staging, throwaway owner | 1 auth user, 1 shop, 1 membership, 1 claim code and audit rows | same user id and row counts after the claim; second use refused; no existing owner or shop changed | delete those rows by id (list recorded at creation) | `Approve T2: create one throwaway legacy owner on qrquick-staging and run the claim test.` |
| T3 | Workflow `owner-auth-staging` (21 checks): sign-up, sign-in, recovery code, password reset | staging | auth users, shops, memberships, recovery codes (throwaway) | 21 of 21; the shop cap trigger (if S6 applied) counts them | delete by id; the workflow's own list | `Approve T3: run owner-auth-staging once against qrquick-staging, creating throwaway owners and shops.` |
| T4 | Workflow `staging-owner-smoke`: upload a PDF, quote, place a cash order, track it | **QA shop only** (`qa-print-one`) | 1 order, items, 1 file, storage object, events per run | order visible to the QA owner; wrong code refused | cancel as the QA owner or delete by id; **one such order from 2026-12-06 already exists (E)** | `Approve T4: run staging-owner-smoke once against the QA shop, creating one cash order.` |
| T5 | Upload security (section 7a of the readiness package): wrong type 415, empty 400, bad PDF 422, over 10 MB 413, encrypted, unknown shop 404, closed shop 409 | QA shop | accepted uploads store a file; rejected ones store nothing | status codes as listed; nothing stored on refusal | delete test files by id | `Approve T5: run the upload security checks against the QA shop.` |
| T6 | Print agent pairing (single-use code, wrong code refused, agent sees only its shop, revoke) and the five print/refund races | QA shop | `print_agents`, pairing rows, jobs, orders | as in section 7b and 7c of the readiness package; **a real printer is needed to claim physical printing** | revoke the agent, delete test rows by id | `Approve T6: pair a test print agent to the QA shop and run the print and refund race checks.` |

**Never run:** `cleanup-files` (deletes customer files once its two secrets exist; the secrets must stay unset).

## A1. Physical acceptance  (kind D: real use; needs your hardware and signing)
Nothing has been verified on a physical device or printer. Required before any release:
1. **Windows 11 PC:** install the **MSI** (recommended; the old NSIS installer crashed on first install in 4 of 8 fresh machines) from the TEST build, sign in, create a shop, pair the print agent, print one real order, uninstall and reinstall. The build is unsigned: SmartScreen will warn; a release needs the Windows signing certificate (OWNER_DECISIONS E3).
2. **Linux PC:** the AppImage, same flow. Not release-signed.
3. **Two Android phones** (different Android versions): install the debug-signed TEST APK, sign in, place and track an order, receive the payment prompt. A store release needs your Android release keystore (the current APK cannot be released).
4. **A real printer** driven by the print agent: refund-while-printing and paper-out cases from section 7c.
5. **Browser:** one real customer order from a phone on mobile data (not the CI runner).
Approval sentence: `Approve A1: run physical acceptance on staging with the devices and printer I provide.`

## Stop rules
- Stop at the first difference between expected and actual output; do not retry a step that may be half-applied.
- After a failed S step: roll back only with your written approval, then re-run the baseline and compare with the previous step's block.
- If a rollback itself fails: restore the P0 backup into a **new** project; never edit the ledger by hand.
- No step touches production. A production release has its own prerequisites (`docs/PRODUCTION_APPROVAL.md`, `FINAL_HANDOVER.md` section 12).

## Evidence folder
`evidence/staging-<date>/` (outside the repository or in a private branch, no personal data), one subfolder per step: step id, repository SHA, your approval message and time, before and after outputs with `sha256sum`, test output, screenshots. A summary pass/fail table is the last file.

