# QRquick (Printnest) — final 30-shop pilot handover

Branch `stage7-implementation-2026-11-13`, PR #3 (**open, draft, unmerged**). Written 2026-12-06.
**Tested code SHA: `dc8668aca13204454d1766ef262aedc4a89884bf`.** The commit that adds this file changes documentation only; every workflow below ran on the SHA above.

## 0. Boundaries kept
No migration was applied to staging or production. No Edge Function was deployed. No dashboard setting or secret was changed. No test owner, claim code or production account was created. No staging/production test traffic. Nothing was pushed to `main`, merged or released. `QRQUICK_ALLOW_PRODUCTION_BUILD` was never set.
Hosted databases were touched by **read-only** queries only, as you authorised: `select count(*) from shops` (staging 3, production 4) and the two migration-ledger lists (staging 16 entries, production 11 entries; both match `docs/MIGRATION_LEDGER_MAP.md`).

## 1. Status at a glance
**Completed and verified** (local PG16 and/or CI)
- Platform-wide 30-shop cap (0028): database trigger + advisory lock; SQL suite 20/20; 32/32 concurrency, isolation-level, re-apply and rollback checks; PG17 chain rehearsal green.
- `upload-file` no longer trusts client-written forwarded headers (code + 3 new tests; **not deployed**).
- 0027 print-safety package and tests (43/43 with real second sessions), approval package written.
- Full local base harness green (10 suites, 0026-proposal pass, 0027 pass, 0028 pass, print-safety, cap tests); licence suites 125/125; web/agent/admin unit tests green.
- Documentation reconciled with the username-only owner sign-in.

**Built (CI) but not physically verified**
- Android debug APK (TEST-ONLY), Windows MSI + NSIS setup (unsigned TEST), Linux AppImage (TEST), Windows and Linux print-agent executables. All point at **staging** by design.

**Waiting for owner input**
- Android release keystore (permanent, owner-controlled); Windows code-signing certificate; legal text (`docs/LEGAL_INPUT.md`, 14 items); the 0026 rate-limit numbers; confirmation that 30 is the right cap; D1–D5 assumptions in 0027; physical Windows 11 PC, Linux PC, Android phones and a real printer.

**Waiting for staging approval** (each step separately): S1 (0015–0017), catch-up 0023–0025 (S2–S4…S7 per `docs/STAGING_APPROVAL.md`), then 0027, then 0028; deploy of `upload-file` / `print-agent`; the `upload-file` identity probe.

**Waiting for production approval**: the whole catch-up chain (production ledger has 11 entries, no username sign-in), then 0027 and 0028 (`docs/PRODUCTION_APPROVAL.md`), production-config app builds (the build scripts refuse production until then), a signed release.

## 2. CI on the tested SHA (`dc8668a`)
| Workflow | Run | Result |
|---|---|---|
| Unit tests (agent, web, admin) | [47639191049](https://github.com/joyyxh/Ps-qr/actions/runs/47639191049) | success |
| Base regression tests | [47639191102](https://github.com/joyyxh/Ps-qr/actions/runs/47639191102) | success |
| Stage 7 database and browser tests | [47639191108](https://github.com/joyyxh/Ps-qr/actions/runs/47639191108) | success |
| Owner catch-up rehearsal (**PostgreSQL 17**) | [47639191117](https://github.com/joyyxh/Ps-qr/actions/runs/47639191117) | success |
| Android APK (push) / (manual) | [47639191066](https://github.com/joyyxh/Ps-qr/actions/runs/47639191066) / [47639207860](https://github.com/joyyxh/Ps-qr/actions/runs/47639207860) | success / success |
| Desktop owner app (Windows + Linux) | [47639209903](https://github.com/joyyxh/Ps-qr/actions/runs/47639209903) | success |
| Desktop print agent (Windows + Linux) | [47639211935](https://github.com/joyyxh/Ps-qr/actions/runs/47639211935) | success |
| Windows installer lifecycle (MSI and NSIS 3.11, 3 replicas each) | [47639213901](https://github.com/joyyxh/Ps-qr/actions/runs/47639213901) | success |
| Windows installer options (diagnostic) | [47639215966](https://github.com/joyyxh/Ps-qr/actions/runs/47639215966) | success |
| Owner sign-in (staging), staging owner smoke | **not run** | they create test owners/orders on staging, which is forbidden; results on older SHAs are stale |

## 3. PostgreSQL 16 and 17
- **PG16**: everything above, locally and in CI.
- **PG17 (executed in CI on a `postgres:17` service)**: the owner catch-up chain rehearsal, including apply/rollback/re-apply of 0027 and 0028 with exact fingerprints and unchanged legacy data.
- **PG17 NOT verified**: the ledger-aware S1 rollback template v5 (`supabase/deploy/full_chain/ledger_aware_rollback/`). It passed a 48-case matrix on PG16 only. Its test kit is not in the repo and I was not permitted to run a self-built PG17 here. Do not run it on a hosted database until a PG17 run exists.

## 4. Migration inventory and hosted status
| Migration | Content | Staging | Production | Package |
|---|---|---|---|---|
| 0001–0010 | base platform, payments, print agents | applied | 0001–0009 only (ledger 11; no 0010) | — |
| 0011–0014 | "Chain A" (not in repo, never recovered) | none | none | `docs/CHAIN_A_IMPACT.md` |
| 0015–0017 | licence foundation/RPCs (S1) | **not applied** | not applied | `docs/STAGING_APPROVAL.md`, `supabase/deploy/approval/`, rollback `rollback_0015_0017.sql` |
| 0018–0022 | auto print, advisor fixes, UPI, username auth | applied | **not applied** | — |
| 0023–0025 | owner write policies, legacy claim, hardening | not applied | not applied | `rollback_0023_0025.sql` |
| 0026 | rate-limit proposal | **not approved**, never applied | same | `docs/RATE_LIMITS.md` |
| 0027 | print eligibility | not applied | not applied | `supabase/deploy/approval/0027_print_eligibility_APPROVAL.md` |
| 0028 | pilot cap of 30 shops | not applied | not applied | `supabase/deploy/approval/0028_pilot_shop_cap_APPROVAL.md` |
Existing owners, shops (3 / 4), memberships, orders and recovery records are untouched; 0027 and 0028 change no row.

## 5. Artifacts (GitHub Actions, built from `dc8668a`; sign-in to GitHub required to download)
SHA-256 below is GitHub's digest of each artifact zip. Inside each artifact are the files and a SHA256SUMS; inner hashes I could read from the logs are listed.
| Deliverable | Artifact (run) | Zip SHA-256 | Expires |
|---|---|---|---|
| Windows owner app: MSI + NSIS setup (TEST, unsigned) | `qrquick-desktop-windows-x64-1.0.0-dc8668a-TEST` (47639209903) | `123d43245172e316ea04c12c06b4802107334de23021a7fe62ccf4482a8c3c6b` | 2027-01-05 |
| ↳ MSI `QRquick-1.0.0-dc8668a-win-x64.msi` | | `fe73e6c33ce456530ff04027d532d0191552f52c9f7bc9effff01631ed772551` | |
| ↳ setup `QRquick-1.0.0-dc8668a-win-x64-setup.exe` | | `0cb9d1263c8470fdfa968931e670f72489ab829824fab92c4ed353667a5436c1` | |
| Linux owner app AppImage (TEST) | `qrquick-desktop-linux-x64-1.0.0-dc8668a-TEST` (47639209903) | `62302fcfb99a4682ca563468f9f6006f2bf2bd48331c32a254c032efe2f5d375` | 2027-01-05 |
| ↳ `QRquick-1.0.0-dc8668a-linux-x64.AppImage` | | `b48d76a2967ccefd85531c6a5075702187740ad2ccc27f601787834c2724bb25` | |
| Android debug APK, TEST-ONLY (debug key), `com.printnest.app` | `TEST-ONLY-qrquick-debug-apk` (47639207860) | `a2e11e446879045fdb5b0c08622057d5d70f936186d13f1f75a645a26fb3caee` | 2027-01-05 |
| Windows print agent | `desktop-windows-x64` (47639211935) | `3c6bfc4cafb52d27caceaf31e343cf507cfab91000cebe50cd96f9b9bc628c8f` | 2027-01-05 |
| ↳ `qrquick-print-agent-windows-x64.zip` | | `23b91879dfa24e8b4fce6c11057de9e323856a0a590ad61671802c81a7bafe9d` | |
| Linux print agent | `desktop-linux-x64` (47639211935) | `69b2493c2928d8f08873be353b9074c749324dbdc94d210043ff8fd404940e42` | 2027-01-05 |
| ↳ `qrquick-print-agent-linux-x64.tar.gz` | | `a425c1282371a0c34e1ab330dbc7e7fd4d0ca34da2dc546d8df9139504a46b6e` | |
Smoke-test and emulator UI-check artifacts are in the same runs. The APK's own SHA-256 is in the run's step summary. Build ids: `dc8668a`; app version 1.0.0.
**These are not release builds.** Every package points at the staging project (publishable key only; no service-role key). Release builds are refused until the production project has username sign-in, and need your keystore (Android) and certificate (Windows). Never create a new permanent signing key just to pass a workflow.

## 6. Completion checklist (evidence-based)
| Area | State | Evidence / what is missing |
|---|---|---|
| Customer website (QR → order → tracking) | CI-tested (mocked browser smoke) | Stage 7 browser tests; real customer flow on staging **not run** (test-traffic rule) |
| Owner auth (username + password, recovery codes) | Implemented, SQL- and unit-tested | stage3 30/30, web tests; live staging sign-in **not run on this SHA**; physical session-persistence check pending |
| Shop creation / settings, 30-shop cap | Locally tested | 0028 suites; not applied |
| Pricing / services | Locally tested | stage1 T01–T08 |
| QR generation | Unit-tested | web tests; physical print/scan pending |
| Upload + private file access | Tested | stage4 23/23, upload checks; upload-file fix not deployed |
| Order lifecycle / tracking | Locally tested | stage1, stage5 |
| Cash + UPI payments | Locally tested | stage9, stage10; real UPI app pending (physical) |
| Refunds / cancellations | Locally tested | stage8, print-safety |
| Owner dashboard / statistics | Locally tested | stage7 |
| Print agent + pairing | Unit/CI-tested | agent tests, 43 print-safety checks; real printer pending |
| Android / Windows / Linux apps | Built in CI, smoke/emulator-tested | physical devices pending |
| Database / security | Reviewed | `docs/PHASE3_SECURITY_REVIEW.md`, `docs/SECURITY_ADVISOR_REVIEW.md` |
| Legal | **Draft only** | `docs/LEGAL_INPUT.md`: 14 items only you can supply |
| Release packaging | Staging TEST packages only | signing inputs and production approval missing |

## 7. Known defects and security risks
1. **Anonymous `place_order` flood is not closed** until you approve a rate-limit proposal (0026, staging probe first). Per-shop limits are the only unbypassable layer.
2. `upload-file` fix is code-only; the gateway's `X-Forwarded-For` behaviour must be probed on staging before deployment (a shared last hop would throttle everyone together). `print-agent` header fix is also undeployed.
3. `cleanup-files` is not scheduled on production (expired customer files and old counters are not purged).
4. A job already *printing* when a refund commits cannot be recalled; the owner is told. "Sent" means the OS print queue accepted the job, not that paper came out.
5. Free Supabase plan: no platform backups; Step 0 relies on the documented logical backup.
6. Windows NSIS 3.0.4.1 stub crashes on ~42% of first installs in CI; the MSI is the recommended installer (0/48 crashes). Windows is **not** release-ready until the signed MSI passes physical Windows 11 acceptance.
7. 0011–0014 (Chain A) remain missing; legacy email endpoints remain on hosted projects (B8 in `docs/AUTH_REDESIGN.md`).
8. The staging probe for the unapproved identity layer and the PG17 run of rollback v5 are still open.

## 8. Exact owner actions, in order
1. Decide: cap = 30? rate-limit numbers (0026)? D1–D5 of 0027? Supply legal text, signing certificate, Android keystore.
2. Approve **staging** (one decision each, nothing is pre-approved): Step 0 backup → S1 → S2–S7 catch-up → 0027 → 0028 → deploy `upload-file`, `print-agent` → identity probe. Compare the read-only fingerprints in each approval file after every step.
3. Run the physical checklist `docs/PHYSICAL_ACCEPTANCE.md` (A–F) on real phones, a Windows 11 PC, a Linux PC and a printer, using the staging TEST builds.
4. Approve **production** only after staging passes (`docs/PRODUCTION_APPROVAL.md`); then build signed release artifacts, then publish.

## 9. Install and setup pointers
Windows: `docs/WINDOWS_INSTALLER.md`, `desktop/README.md`. Android: `mobile/README.md`. Print agent: `agent/README.md`. Owner setup and claim: `docs/CLAIM_RUNBOOK.md`, `docs/AUTH_REDESIGN.md`. Printer pairing and lifecycle: `docs/PRINT_SAFETY_LIFECYCLE.md`. Dashboard settings (owner-only): `docs/DASHBOARD_SETTINGS.md`. Backend config: `README.md`.
