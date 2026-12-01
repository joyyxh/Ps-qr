# Migration numbers, files and the two ledgers (read-only facts, 2026-11-28/29)

## Why 16 ledger entries but only 15 compared files, and where 0011 to 0017 are

The comparison covered the files that are **applied** on staging: 0001 to 0010 and 0018 to 0022 (15 files). The ledger has 16
entries because one entry, `owner_guard_revoke_execute`, was applied to staging directly and has no file of its own. Its
effect (a REVOKE EXECUTE on the guard function) is now written inside `0021_owner_username_auth.sql`, and the schema roll-up
matches in all seven classes, so nothing is missing or extra.

| Numbers | What they are | Status |
|---|---|---|
| 0011 to 0014 | "Chain A": service options, print eligibility, order workflow, create-shop-with-confirmed-email. They came from a local commit (`37e4623`) that was never pushed and has never been recovered (`STAGE7_CHAIN_A_RECOVERY.md`) | **Not in the repo, not on staging, not on production.** Nothing in 0001 to 0025 depends on them (the only mention is a comment in 0015). The ledger uses timestamps, so the missing numbers do not matter to the database. They are a gap in the repo's numbering only |
| 0015 to 0017 | Licence tables and admin functions (Stage 7B/7C) | In the repo. **Not applied on staging or production**, so they are absent from the staging comparison. They are step S1 |
| 0018 | Written as "reserved for Stage 7F" in `STAGE7_MIGRATION_MAP.md`, but the number was later used for `0018_auto_print.sql` | In the repo, applied on staging. The map document is stale on this line |
| 0023 to 0025 | Owner write policies and indexes, legacy claim, security hardening | In the repo, not applied anywhere (steps S2 to S4) |

Why staging has 0018 to 0022 but not 0015 to 0017: staging was brought forward for the owner sign-in and print work, which do
not need the licence tables. I tested the consequence locally: applying 0015, 0016, 0017, 0023, 0024, 0025 to a database
built to staging's state gives **exactly the same schema (all seven roll-up classes)** as applying 0010, 0015 to 0025 in
numeric order to a production-state database (columns 26, constraints 156, functions 102, indexes 76, policies 20, RLS 26,
triggers 21). Expected roll-ups after each staging step are in `supabase/deploy/approval/EXPECTED_ROLLUPS.txt`.

**Impact assessment:** `CHAIN_A_IMPACT.md` (no production data depends on it; three of its four migrations are features that would not be delivered).

**Open item for you:** whether Chain A (email-code registration, service options, order workflow) is dropped for good, now
that owners use usernames (0021), or whether you can supply commit `37e4623`. It does not block S1 to S7. It does block the
Stage 7F print refusal feature, which is not built.

## Staging (`nbzojqlqkrydcjtogwrb`): 16 entries

| File | Ledger version | Ledger name |
|---|---|---|
| 0001_stage1_foundation | 20261120101324 | stage1_foundation |
| 0002_services_public_policy_fix | 20261120101418 | services_public_policy_fix |
| 0003_customer_files | 20261120101434 | customer_files |
| 0004_shop_features_payment_qr | 20261120101451 | shop_features_payment_qr |
| 0005_shop_assets_policy_fix | 20261120101458 | shop_assets_policy_fix |
| 0006_payments_and_statistics | 20261120101529 | payments_and_statistics |
| 0007_security_hardening | 20261120101536 | security_hardening |
| 0008_payment_intents | 20261120101545 | payment_intents |
| 0009_cash_policy_and_payment_hardening | 20261120101833 | cash_policy_and_payment_hardening |
| 0010_print_agents | 20261120102114 | print_agents |
| 0011 to 0014 | none | Chain A, not in the repo |
| 0015, 0016, 0017 | none | not applied (S1) |
| 0018_auto_print | 20261120102250 | auto_print |
| 0019_advisor_fixes | 20261120102259 | advisor_fixes |
| 0020_upi_order_and_print_hardening | 20261121020320 | upi_order_and_print_hardening |
| 0021_owner_username_auth | 20261122133520 | owner_username_auth |
| (no file) | 20261122133556 | owner_guard_revoke_execute (effect now inside 0021) |
| 0022_owner_guard_at_commit | 20261124070712 | owner_guard_at_commit |
| 0023, 0024, 0025 | none | not applied (S2 to S4) |
| 0027_print_eligibility | none | **not applied, not in any approval.** Written 2026-12-01 on top of 0025 (see below) |

## Production (`qvnwqrevgyootaaunrto`): 11 entries

| File | Ledger version | Ledger name |
|---|---|---|
| 0001_stage1_foundation | 20261014203209 | stage1_foundation |
| (inside 0001) | 20261014203533 | fix_tracking_code_alphabet |
| (inside 0001) | 20261014203616 | shared_pricing_and_quote_order |
| 0002_services_public_policy_fix | 20261015105902 | services_public_policy_fix |
| 0003_customer_files | 20261016091746 | stage4_customer_files |
| 0004_shop_features_payment_qr | 20261017154656 | stage6_shop_features_payment_qr |
| 0005_shop_assets_policy_fix | 20261017154944 | stage6_fix_shop_assets_policy |
| 0006_payments_and_statistics | 20261018065703 | stage7_payments_and_statistics |
| 0007_security_hardening | 20261019202021 | qrquick_security_hardening |
| 0008_payment_intents | 20261019202159 | qrquick_payment_intents |
| 0009_cash_policy_and_payment_hardening | 20261019213050 | cash_policy_and_payment_hardening |
| 0010 to 0025 | none | not applied |
| 0027_print_eligibility | none | not applied, not in any approval |

Production's schema equals 0001 to 0009 exactly (read-only roll-up, same method). After production reaches 0025 it must equal
the staging-path result above.

## 0027 (print eligibility), separate from S1 to S7

`supabase/migrations/0027_print_eligibility.sql` is on the branch and applied nowhere. It is **not** one of the approval steps S1 to S7
and the approved hash lists are unchanged: its hashes are in `supabase/deploy/approval/MIGRATIONS_0027_NOT_APPROVED.sha256` and
`ROLLBACKS_0027_NOT_APPROVED.sha256`, and its expected roll-ups are the last block of `EXPECTED_ROLLUPS.txt`
(constraints, functions, triggers change; columns, indexes, policies and RLS do not). It applies on top of the S4 final state for both the
staging and the production path. The number 0026 stays reserved for the unapproved rate-limit proposal. When approved it becomes a new
ledger entry named `print_eligibility`; no existing entry changes. Rehearsed in `rehearse_chain.sh` step 7 (apply, rollback to the exact previous
fingerprint, re-apply).
