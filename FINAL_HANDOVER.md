# QRquick (Printnest) — final engineering closure and staging-readiness handover

Branch `stage7-implementation-2026-11-13`, PR #3 (**open, draft, unmerged**, re-checked 2026-12-08). Written 2026-12-08.
**Final candidate code SHA: `6d43aafa53edbdee7031d6b9b28a3cf0f260152a` (`6d43aaf`).** Every workflow in section 2 ran on this SHA.
The commit that adds this file changes documentation only (`git diff --stat 6d43aaf..HEAD` shows `FINAL_HANDOVER.md` alone), so the code and the artifacts below are those of `6d43aaf`.

## 0. Boundaries kept, and one disclosure
No migration was applied to staging or production. No Edge Function was deployed. No dashboard setting or secret was changed. No seeded owner or claim code was created. Rate limits were not activated. Nothing was pushed to `main`, merged, marked ready or released. `QRQUICK_ALLOW_PRODUCTION_BUILD` was never set. Hosted databases were touched by read-only queries only (2026-12-06, as you authorised: staging 3 shops / 16 ledger entries, production 4 shops / 11 entries). **I did not re-read hosted state on 2026-12-08; refresh it (staging package section 2) before any step.**

**Disclosure (a staging write I caused indirectly):** the workflow `staging-owner-smoke` was push-triggered on `web/**`. My commit `0a56a2a` (2026-12-06) touched `web/`, so GitHub started it ([47604707891](https://github.com/joyyxh/Ps-qr/actions/runs/47604707891), success) and it placed **one cash order on the staging QA shop**. I did not intend it and did not notice it then. On 2026-12-08 I made `staging-owner-smoke` and `owner-auth-staging` **manual-only** on this branch and confirmed the push did not start them. Removing that order is a single delete by id on staging, which I will not do without your approval.

## 1. This closure: what is done and what is open
| # | Item | State |
|---|---|---|
| 1 | S1 rollback test kit (0015-0017) | **Done.** `supabase/tests/rollback_s1/`: 42 cases plus 4 OID-collision cases (local only). PG16 local 42/42; **PG17 in CI 42/42** ([48017097208](https://github.com/joyyxh/Ps-qr/actions/runs/48017097208), real `postgres:17.12`). Covers apply, rollback, re-apply, ledger rows/count/SHA-256, data preservation, repeatability and refusals. The first PG17 run (on `522903c`) failed because of a kit bug (a header comment tripped the placeholder check); fixed in `5931fd6`. The rollback template remains **not approved to run on any hosted database** |
| 2 | Anonymous order-abuse protection | **Designed and tested, not activated.** `docs/ORDER_ABUSE_PROTECTION.md`; `supabase/tests/flood/run_flood.sh` 15/15 on PG16 and PG17 (parallel sessions, spoofed headers, exact-restore rollback); `supabase/proposals/rollback_0026_PROPOSAL.sql`. Needs your numbers and the staging identity probe |
| 3 | 0027 assumptions D1-D5 | **Done as a decision document:** `docs/DECISIONS_0027.md`. Waiting for your keep/change on each. D5 (cash timing) has the largest practical effect |
| 4 | Staging readiness package | **Done:** `docs/STAGING_READINESS_PACKAGE.md`. Every step is marked read-only, schema-only or **creates data**. **Nothing in it has been run** |
| 5 | Application handover review | Section 5 |
| 6 | Security and regression closure | Section 2: every workflow green on the final SHA. No branch-fixable finding is open (`docs/PHASE3_SECURITY_REVIEW.md`); what remains needs your decision, a staging probe or hardware |
| 7 | This file | Done |

**Not built, deliberately:** a per-shop upload limit, and identity-probe workflows for `place_order` and `upload-file` (they would send test traffic to staging). Both need your approval.

## 2. CI on the final SHA (`6d43aaf`)
| Workflow | Run | Result |
|---|---|---|
| Unit tests (agent, web, admin) | [48017097193](https://github.com/joyyxh/Ps-qr/actions/runs/48017097193) | success |
| Base regression (includes shop cap, print-safety 43, flood proposal) | [48017097263](https://github.com/joyyxh/Ps-qr/actions/runs/48017097263) | success |
| Stage 7 database and browser tests | [48017097219](https://github.com/joyyxh/Ps-qr/actions/runs/48017097219) | success |
| Owner catch-up rehearsal (**PostgreSQL 17**: chain, base suites, S1 kit 42/42, flood 15/15) | [48017097208](https://github.com/joyyxh/Ps-qr/actions/runs/48017097208) | success |
| Android APK (build and tests) | [48017094721](https://github.com/joyyxh/Ps-qr/actions/runs/48017094721) | success |
| Desktop owner app (Windows MSI + NSIS, Linux AppImage) | [48017098470](https://github.com/joyyxh/Ps-qr/actions/runs/48017098470) | success |
| Desktop print agent (Windows + Linux) | [48017102796](https://github.com/joyyxh/Ps-qr/actions/runs/48017102796) | success |
| Windows installer lifecycle (MSI and NSIS 3.11, 3 replicas each: install, upgrade, uninstall) | [48017107056](https://github.com/joyyxh/Ps-qr/actions/runs/48017107056) | success |
| Windows installer options (diagnostic) | [48017110526](https://github.com/joyyxh/Ps-qr/actions/runs/48017110526) | success |
| Pull-request copies of unit, base, stage 7 | [48017104926](https://github.com/joyyxh/Ps-qr/actions/runs/48017104926), [48017104948](https://github.com/joyyxh/Ps-qr/actions/runs/48017104948), [48017104964](https://github.com/joyyxh/Ps-qr/actions/runs/48017104964) | success |
| Owner sign-in (staging), staging owner smoke, identity probe | **not run** | they create test data or send test traffic on staging; they need your approval (staging package sections 5, 6, 8) |

## 3. PostgreSQL 16 and 17 evidence
- **PG16 (local 16.15 and CI):** all suites; S1 kit 42/42 and collision 4/4; flood 15/15; shop cap 32/32; print-safety 43/43.
- **PG17 (CI, `postgres:17` service, 17.12, PGDG 17 client), run [48017097208](https://github.com/joyyxh/Ps-qr/actions/runs/48017097208):** owner catch-up rehearsal, full-chain apply/rollback/re-apply (0027, 0028 included), base suites, shop cap 32/32, flood proposal 15/15, **S1 rollback kit 42/42**.
- Not covered by any run: the collision cases (need a cluster the tester owns) on PG17; anything against the hosted projects (both are PG 17 per the platform, but nothing was executed there).

## 3b. Rollback and migration packages
S1: `rollback_0015_0017.sql`, and the ledger-aware template v5 with its kit (not approved). S2-S4: `rollback_0023_0025.sql`. 0027: `rollback_0027.sql`. 0028: `rollback_0028.sql`. 0026 proposal: `supabase/proposals/rollback_0026_PROPOSAL.sql`. Hashes: `supabase/deploy/approval/*.sha256`. Order, baselines and expected fingerprints: `docs/STAGING_READINESS_PACKAGE.md`, `supabase/deploy/approval/EXPECTED_ROLLUPS.txt`.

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

## 5. Artifacts (GitHub Actions, built from `6d43aaf`; sign-in to GitHub required; retention to 2027-01-07, smoke artifacts 2026-12-22)
Zip SHA-256 is GitHub's digest of each artifact zip. Inner hashes are those printed in the build logs. **All are staging TEST builds, none is a production build**, and none can be: production-config builds are refused until the production project has username sign-in.
| Deliverable | Artifact (run) | Status | SHA-256 |
|---|---|---|---|
| Windows owner app, zip | `qrquick-desktop-windows-x64-1.0.0-6d43aaf-TEST` (48017098470) | **Staging/test, unsigned** | `8962dc5b4226a8cc22df16e05fe3be4af179444d33d6b07d6d93113ba46f82e9` |
| ↳ MSI `QRquick-1.0.0-6d43aaf-win-x64.msi` | | Recommended installer; lifecycle CI green; **not Authenticode-signed** | `e4bcff57705a9fdf14f83fb99b490815ccceba0fd37220757c5469b49206cad6` |
| ↳ NSIS `QRquick-1.0.0-6d43aaf-win-x64-setup.exe` | | Optional; lifecycle CI green on NSIS 3.11 (earlier stub crashed ~42% of first installs); **unsigned** | `4608d93ed01f10a65ae9bfaf62ae1f95f1852bf05aee3a6be9576b7192fb412a` |
| Linux owner app, zip | `qrquick-desktop-linux-x64-1.0.0-6d43aaf-TEST` (48017098470) | Staging/test | `cfb14e9289da9a7fb9fc441caf32d9421baa4667bfef914a7ecac20b36a211ee` |
| ↳ `QRquick-1.0.0-6d43aaf-linux-x64.AppImage` | | Built and smoke-tested in CI; **no physical Linux run** | `b2b307f606298bc910831b2b89408ff4ab1b691b3a8bead63a4a8b676500a463` |
| Android APK, zip | `TEST-ONLY-qrquick-debug-apk` (48017094721), `com.printnest.app` | **Debug-signed, test only**; cannot be a store release; **no physical phone run** | `579cb817ddf0762ee5c0dc037eff06c72c11990652f9b5fc905a8b1a1dd7277a` (the APK's own hash is not printed in the log; I cannot download artifacts from here) |
| Windows print agent, zip | `desktop-windows-x64` (48017102796) | Test build, separate package | `47c8a741a6889e3f48a1e7d3f97cdd696b6ee8cd8b9e348a02e45734dbdc8c96`; inner `qrquick-print-agent-windows-x64.zip` `7b2fcb4b38e332db18c295dee33eb0a25cb541c781a6c00c876f4c829fe85c96` |
| Linux print agent, zip | `desktop-linux-x64` (48017102796) | Test build, separate package | `e680e19c04c7522228e52ac4712bca2b76af69105bdfcc8527c3811a651b0eab`; inner `qrquick-print-agent-linux-x64.tar.gz` `3138dd2a9ef29fe5689032892b83148e9fb10916d99ea8fac933f5d9a8f719a4` |
Other artifacts in the same runs: desktop smoke bundles (Windows `2620286f…`, Linux `012300d6…`) and the emulator UI-check APK (`8203f2db…`).

### What needs permanent credentials or physical hardware
| Need | Why | Provided by |
|---|---|---|
| Android release keystore | Release APK/AAB signing; never create a new permanent key just to pass a workflow | You |
| Windows code-signing certificate | Signed MSI; unsigned builds trigger SmartScreen; Windows is **not release-ready** until a signed MSI passes physical Windows 11 acceptance | You |
| Physical Windows 11 PC | Installer, auto-update, printer, session persistence (`docs/PHYSICAL_ACCEPTANCE.md` F) | You |
| Physical Linux PC | AppImage run, agent, CUPS printing | You |
| Android phones (one low-end, one recent) | Install, camera/QR scan, UPI app handoff, session persistence | You |
| A real printer | "Sent" only means the OS queue accepted the job | You |
**No physical verification has taken place.** Every device-related result here is CI or emulator only and must not be reported as physical.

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
1. **Anonymous `place_order` flood is not closed** until you approve the numbers in `docs/ORDER_ABUSE_PROTECTION.md` (staging probe first). Per-shop limits are the only unbypassable layer; there is no per-shop upload limit.
2. `upload-file` fix is code-only; the gateway's `X-Forwarded-For` behaviour must be probed on staging before deployment (a shared last hop would throttle everyone together). `print-agent` header fix is also undeployed.
3. `cleanup-files` is not scheduled on production (expired customer files and old counters are not purged).
4. A job already *printing* when a refund commits cannot be recalled; the owner is told. "Sent" means the OS print queue accepted the job, not that paper came out.
5. Free Supabase plan: no platform backups; Step 0 relies on the documented logical backup.
6. Windows NSIS 3.0.4.1 stub crashes on ~42% of first installs in CI; the MSI is the recommended installer (0/48 crashes). Windows is **not** release-ready until the signed MSI passes physical Windows 11 acceptance.
7. 0011–0014 (Chain A) remain missing; legacy email endpoints remain on hosted projects (B8 in `docs/AUTH_REDESIGN.md`).
8. The staging identity probe (place_order, track_order, upload-file) is still open. The PG17 run of rollback v5 now exists (42/42) but the template is still not approved for hosted use.
9. Scheduled `cleanup-files` on `main` fails daily because `QRQUICK_CLEANUP_URL` and `CLEANUP_SECRET` are not set; expired files and old rate-limit rows are not purged.

## 8. Owner decisions and approvals needed, in order
**Decisions (no code is waiting on anything else):**
1. 0027 D1-D5: keep or change each (`docs/DECISIONS_0027.md`).
2. The four rate-limit numbers, and per-address now or after the probe (`docs/ORDER_ABUSE_PROTECTION.md` section 4).
3. Confirm 30 is the right pilot cap.
4. Supply legal text (`docs/LEGAL_INPUT.md`, 14 items), the Android keystore and the Windows signing certificate.
5. Whether to remove the one staging order created by the 2026-12-06 smoke run.
**Staging approvals (each separate; nothing is pre-approved)**, per `docs/STAGING_READINESS_PACKAGE.md` section 11: your backup; each schema step S1a to S5, S6b (0027), S6c (0028), S7 (0026), S8 (`upload-file`); and, separately, each group of **test-data-creating** runs (owner sign-up/claim, customer smoke, upload and agent, race tests, probes).
**Then:** the physical checklist on real devices (staging TEST builds); **then** production approval (`docs/PRODUCTION_APPROVAL.md`), signed release builds, publication. Production is not part of this task.

## 9. Install and setup pointers
Windows: `docs/WINDOWS_INSTALLER.md`, `desktop/README.md`. Android: `mobile/README.md`. Print agent: `agent/README.md`. Owner setup and claim: `docs/CLAIM_RUNBOOK.md`, `docs/AUTH_REDESIGN.md`. Printer pairing and lifecycle: `docs/PRINT_SAFETY_LIFECYCLE.md`. Dashboard settings (owner-only): `docs/DASHBOARD_SETTINGS.md`. Backend config: `README.md`.
