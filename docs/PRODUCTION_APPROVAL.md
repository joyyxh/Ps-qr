# Production approval package (nothing here has been run)

Target: production Supabase project `qvnwqrevgyootaaunrto`. **Nothing here has been applied.** Staging is separate
(`STAGING_APPROVAL.md`) and must pass first. Every step below needs your explicit approval, one at a time.

## 1. Verified state (read-only, 2026-11-28)

- Ledger: 11 entries, `20261014203209 stage1_foundation` to `20261019213050 cash_policy_and_payment_hardening`.
- Schema equals migrations 0001 to 0009 exactly (same roll-up method as staging; no drift, no extra objects).
- Production has none of the print, licence, owner-username, claim or hardening objects.
- Data (baseline counts): auth users 9, shops 4, memberships 4, services 6, orders 7, order items 8, order events 7,
  customer files 1. Licence data does not exist yet: 0015 to 0017 create empty tables.
- Legacy owners: A (no password, never signed in, email never confirmed, 1 shop, 1 order); B (same, 2 memberships, 5 orders);
  C (password, last sign-in 2026-11-21, 1 shop, 1 order). Six more accounts own no shop and are left untouched.

## 2. Ledger-to-file mapping (the names differ; repair is metadata only)

| Repo file | Production ledger entry |
|---|---|
| 0001_stage1_foundation | `stage1_foundation` (plus remote-only `fix_tracking_code_alphabet` and `shared_pricing_and_quote_order`, whose content is inside 0001) |
| 0002_services_public_policy_fix | `services_public_policy_fix` |
| 0003_customer_files | `stage4_customer_files` |
| 0004_shop_features_payment_qr | `stage6_shop_features_payment_qr` |
| 0005_shop_assets_policy_fix | `stage6_fix_shop_assets_policy` |
| 0006_payments_and_statistics | `stage7_payments_and_statistics` |
| 0007_security_hardening | `qrquick_security_hardening` |
| 0008_payment_intents | `qrquick_payment_intents` |
| 0009_cash_policy_and_payment_hardening | `cash_policy_and_payment_hardening` |

Because the schema equals 0001 to 0009, step P3 only aligns history names; it changes no schema.

## 3. Files and order (SHA-256 in `supabase/deploy/approval/MIGRATIONS.sha256`)

0010, 0015, 0016, 0017, 0018, 0019, 0020, 0021, 0022, 0023, 0024, 0025, applied unchanged, one migration at a time, each in
its own transaction. 0017 needs 0015 and 0016; 0020 needs 0010; 0024 needs 0021 and 0022. The 0026 proposal is **not** part
of this package until it has passed on staging (S7) and you have decided the numbers.

| Step | Action | Pass condition | Rollback |
|---|---|---|---|
| P0 | Read-only preflight (`preflight_readonly.sql`, `digests.sql`, roll-up, advisors) | Equals section 1 | none needed |
| P1 | **Backup** taken by someone with dashboard access; record id and time; restore tested into a scratch project | Restore succeeds and counts equal section 1 | n/a |
| P2 | Staging steps S1 to S6 passed (and S7 decided) | Evidence linked in the approval request | n/a |
| P3 | Align ledger names (metadata only, section 2) | `list_migrations` matches the repo; schema roll-up unchanged | reverse the metadata change |
| P4 | Apply 0010, 0015 to 0020, checking after each | Counts and digests identical; roll-up equals rehearsal value | restore backup (these create objects and replace functions) |
| P5 | Apply 0021, 0022, then 0023, 0024, 0025 | Same, plus an order test (cash and UPI) | 0023 to 0025: `full_chain/rollback_0023_0025.sql`; 0021 and 0022: restore backup |
| P6 | Deploy `owner-auth` (with `/claim`, `verify_jwt=false`) and set its secrets in the dashboard | `owner-auth-live` 21/21 (creates QA accounts: approve this) | redeploy previous version |
| P7 | Legacy owners, C then A then B, per `CLAIM_RUNBOOK.md` (identity verified and recorded before any code) | Same user id, shop and order counts per owner | restore backup |
| P8 | Dashboard: public email signup off, leaked-password protection on if the plan has it, **email provider stays on** | Settings re-read | toggle back |
| P9 | Signed Windows MSI and Android release, website | `PHYSICAL_ACCEPTANCE.md` passed | withdraw release |

After every step run `verify_after_step.sql` and `digests.sql`: **row counts and digests of the eight data tables must be
identical to P0.** Stop at the first difference.

## 4. How existing data is preserved

- Every migration in the chain only creates objects, adds indexes, or replaces function and policy bodies. None updates or
  deletes rows in `shops`, `shop_memberships`, `services`, `orders`, `order_items`, `order_events`, `customer_files` or
  `auth.users`. The rehearsal (`full_chain/rehearse_chain.sh`, production-shaped copy with three legacy owners) compares row
  digests of all eight tables and the user list after each migration: identical every time (`REHEARSAL_RESULTS.md`).
- Orders and shops hang off `shop_id`, and owners off `shop_memberships.user_id`. The claim keeps the same auth user id, so
  memberships, shops, orders and files are untouched; only the sign-in identity (username, password) changes.
- Licences: 0015 to 0017 add empty tables. No shop gets a licence row automatically; nothing is restricted by their existence.
- The guard in 0022 blocks only NEW email-style auth rows. Existing legacy rows can still sign in by email until claimed.
- Rollback paths: 0023 to 0025 by script (returns the schema to the post-0022 fingerprint; export `owner_claim_audit` first);
  everything else by the P1 backup. Rollback of a claim is not automatic (see `CLAIM_RUNBOOK.md`).

## 5. Risks

0022 means the new app cannot be used by a legacy owner until they claim. The breach check in `owner-auth` fails closed, so a
HaveIBeenPwned outage pauses sign-ups. Unsigned installers warn on Windows. Backups restore the whole project, so any orders
placed after the backup would be lost: schedule the work in a quiet window and run P5 immediately after P1.

## 6. What I need from you to proceed

Approval of each step you want run, who takes the backup, a quiet window, and your answers to `DECISIONS.md`.
