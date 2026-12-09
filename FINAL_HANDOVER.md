# QRquick (Printnest) — final handover (owner decision package)

Branch `stage7-implementation-2026-11-13`, PR #3 (**open, draft, unmerged**, re-checked 2026-12-09). Written 2026-12-09.

## 0. Commits
- **Final code SHA: `65b75e4`** (`git rev-parse 65b75e4` for the full hash). Every workflow in section 4 ran on it. The previous code candidate was `6d43aaf`; changes since: a shop-only order-limit variant with tests, a workflow-safety test, and the identity-probe workflow made manual-only (the smoke and owner-auth workflows were made manual-only on 2026-12-08).
- **Documentation SHA:** the commit that adds this file; it is the first commit after `65b75e4` that touches `FINAL_HANDOVER.md` (`git log -1 --format=%H -- FINAL_HANDOVER.md`) and its diff from `65b75e4` is documentation only. It is quoted in my hand-over message, and cannot be printed inside the file it belongs to.

## 1. Boundaries kept
No migration was applied to staging or production. No Edge Function was deployed. No dashboard setting or secret was changed. No seeded owner or claim code, no test shop, order or owner was created by me. Rate limits were not activated. Nothing was pushed to `main`, merged, marked ready or released. `QRQUICK_ALLOW_PRODUCTION_BUILD` was never set.
Hosted reads: on 2026-12-06 the shop counts and migration ledgers (as you authorised), and on **2026-12-08, for the incident investigation you requested, read-only SELECTs on staging about one order, its item, event, file and print jobs, plus trigger and constraint definitions** (no writes). Production was not touched.

## 2. The accidental staging order (unresolved: your decision E1)
Workflow `staging-owner-smoke` was push-triggered on `web/**`; my commit `0a56a2a` (2026-12-06) started it ([47604707891](https://github.com/joyyxh/Ps-qr/actions/runs/47604707891)) and it placed one test cash order on the staging QA shop. **Order `279cbb25-1e71-4a66-ac62-8de61c77f92b`, QA Print One (`qa-print-one`), tracking `B5K2NUMX`, created 2026-12-06 03:44:25 UTC, status `pending`, payment `unpaid`, Rs 3.00.**
No printing (0 jobs), no notification mechanism exists, no owner/shop/payment created. Other records: 1 item, 1 event, 1 expired-but-still-stored 483-byte test PDF. The QA shop holds 20 orders from 11 days (earlier runs of the same workflow).
**Nothing was deleted, cancelled, modified or archived.** Options with exact consequences, and my recommendation (leave it, or cancel it as the QA owner; do not delete by hand): `docs/INCIDENT_2026-12-06_STAGING_ORDER.md`.
Fix: `staging-owner-smoke`, `owner-auth-staging`, `rate-limit-identity-probe` and `cleanup-files` are now manual-only, and `web/tests/workflow-safety.test.js` fails if any regains a push or pull-request trigger.

## 3. What this closure added
| Item | State |
|---|---|
| `docs/OWNER_DECISIONS.md` | **Done.** One-page decision sheet plus plain-language sections: A cap, B 0027 D1-D5, C rate limits, D the 14 legal items, E incident/cleanup/signing/devices, F per-step approval wording, G production prerequisites |
| Staging package | `docs/STAGING_READINESS_PACKAGE.md` now has exact apply and rollback for every migration (sections 12), the free-plan backup limitation (13) and the manual-only workflow guarantee (14). **Nothing in it has been run** |
| Order-abuse protection | New **shop-only variant** (`supabase/proposals/0026_shop_only_PROPOSAL.sql`): per-shop caps only, `request_client_key`/`track_order` untouched. Flood tests 22/22 on PG16 and PG17. The per-address layer stays **off** |
| Cleanup-files | **Investigated; stays off by design** (decision of 2026-11-14 until legal item 9). The daily red runs are the old scheduled copy on `main` failing for lack of secrets. **Do not add the secrets**: with them a run deletes customer files. Branch copy has no schedule |
| S1 rollback kit, upload security, print/refund safety, 0027, 0028 | Re-reviewed; no further branch-level defect found (one earlier kit bug was fixed in `5931fd6`). Remaining items need your decision, a staging probe or hardware |

## 4. CI on the final code SHA (`65b75e4`)
| Workflow | Run | Result |
|---|---|---|
| Unit tests (agent, web 286 incl. workflow safety, admin) | [48302182078](https://github.com/joyyxh/Ps-qr/actions/runs/48302182078) | success |
| Base regression (shop cap, print-safety 43, flood 22) | [48302182158](https://github.com/joyyxh/Ps-qr/actions/runs/48302182158) | success |
| Stage 7 database and browser tests | [48302182051](https://github.com/joyyxh/Ps-qr/actions/runs/48302182051) | success |
| Owner catch-up rehearsal (**PostgreSQL 17.12**: chain, S1 kit 42/42, flood 22/22, shop cap 32/32) | [48302182205](https://github.com/joyyxh/Ps-qr/actions/runs/48302182205) | success |
| Android APK (build and tests, push) | [48302182014](https://github.com/joyyxh/Ps-qr/actions/runs/48302182014) | success |
| Desktop owner app, push run | [48302182125](https://github.com/joyyxh/Ps-qr/actions/runs/48302182125) | **failure**: the known NSIS 3.0.4.1 installer stub crash (System.dll, exit -1073741819) hit all five automatic retries in the smoke step. Not a code fault; the MSI is the recommended installer |
| Desktop owner app, same SHA re-run by hand | [48303614518](https://github.com/joyyxh/Ps-qr/actions/runs/48303614518) | success (installer smoke passed on attempt 1) |
| Desktop print agent (Windows + Linux) | [48302342939](https://github.com/joyyxh/Ps-qr/actions/runs/48302342939) | success |
| Windows installer lifecycle (MSI and NSIS 3.11, install, upgrade, uninstall) | [48302347525](https://github.com/joyyxh/Ps-qr/actions/runs/48302347525) | success |
| Pull-request copies of unit, base, stage 7 | [48302191084](https://github.com/joyyxh/Ps-qr/actions/runs/48302191084), [48302191088](https://github.com/joyyxh/Ps-qr/actions/runs/48302191088), [48302191070](https://github.com/joyyxh/Ps-qr/actions/runs/48302191070) | success |
| Owner sign-in (staging), staging owner smoke, identity probe, cleanup | **not run** | they create data, send test traffic or delete files; all manual-only |
The installer stub crash is a recorded risk: the NSIS installer is not the recommended one, and CI smoke on it can fail on a bad runner.

## 5. PostgreSQL 16 and 17 evidence
- **PG16 (local 16.15 and CI):** all suites; S1 kit 42/42 and collision 4/4; flood 22/22; shop cap 32/32; print-safety 43/43.
- **PG17 (CI `postgres:17`, 17.12), run [48302182205](https://github.com/joyyxh/Ps-qr/actions/runs/48302182205):** owner catch-up rehearsal, full-chain apply/rollback/re-apply including 0027 and 0028, all base suites, shop cap 32/32, flood proposals 22/22 (full and shop-only apply, rollback exact-restore), **S1 rollback kit 42/42**.
- Not run on PG17: the four OID-collision cases (need a cluster the tester owns). Nothing was executed on the hosted projects.

## 6. Rollback and migration packages
Exact apply method, names, hashes, rollback files and the ledger caveat for every step: `docs/STAGING_READINESS_PACKAGE.md` section 12. Hash lists: `supabase/deploy/approval/`. Rollbacks undo the schema but **not** the ledger row `apply_migration` wrote; a ledger-clean rollback is tested only for S1 (v5 template, not approved), so on staging it means restoring the Step 0 backup.

## 6b. Migration inventory and hosted status
| Migration | Content | Staging | Production | Package |
|---|---|---|---|---|
| 0001–0010 | base platform, payments, print agents | applied | 0001–0009 only (ledger 11; no 0010) | — |
| 0011–0014 | "Chain A" (not in repo, never recovered) | none | none | `docs/CHAIN_A_IMPACT.md` |
| 0015–0017 | licence foundation/RPCs (S1) | **not applied** | not applied | `docs/STAGING_APPROVAL.md`, `supabase/deploy/approval/`, rollback `rollback_0015_0017.sql` |
| 0018–0022 | auto print, advisor fixes, UPI, username auth | applied | **not applied** | — |
| 0023–0025 | owner write policies, legacy claim, hardening | not applied | not applied | `rollback_0023_0025.sql` |
| 0026 | order-flood limits: full proposal (per shop + per address) and the **shop-only variant** (recommended) | **not approved**, never applied | same | `docs/ORDER_ABUSE_PROTECTION.md`, `supabase/proposals/` |
| 0027 | print eligibility | not applied | not applied | `supabase/deploy/approval/0027_print_eligibility_APPROVAL.md` |
| 0028 | pilot cap of 30 shops | not applied | not applied | `supabase/deploy/approval/0028_pilot_shop_cap_APPROVAL.md` |
Existing owners, shops (3 / 4), memberships, orders and recovery records are untouched; 0027 and 0028 change no row.

## 7. Artifacts (built from `65b75e4`; GitHub sign-in required; kept until 2027-01-08, smoke bundles until 2026-12-23)
Zip SHA-256 is GitHub's digest of each artifact zip; inner hashes are those printed in the build logs. **All are staging TEST builds, none is a production build**, and none can be: production-config builds are refused until the production project has username sign-in.
| Deliverable | Artifact (run) | Status | SHA-256 |
|---|---|---|---|
| Windows owner app, zip | `qrquick-desktop-windows-x64-1.0.0-65b75e4-TEST` (48303614518) | **Staging/test, unsigned** | `b83da7be8aca607304920c25320081afe318d7f62992d9f235d00f2116595821` |
| ↳ MSI `QRquick-1.0.0-65b75e4-win-x64.msi` | | Recommended installer; lifecycle CI green; **not Authenticode-signed** | `a06e652651bf116d58e478fc8a212fdfb5a18b7a1032dc15179fde99095efc71` |
| ↳ NSIS `QRquick-1.0.0-65b75e4-win-x64-setup.exe` | | Optional; installer stub is flaky in CI; **unsigned** | `b33785e35d692a742a4dc03f47cf7879b0ad592965b00802644eed3b5cc56a39` |
| Linux owner app, zip | `qrquick-desktop-linux-x64-1.0.0-65b75e4-TEST` (48303614518) | Staging/test | `9af113a43a6480310499a380cb42e4f8a98149ff78683dbde9e8e12e222d0bc6` |
| ↳ `QRquick-1.0.0-65b75e4-linux-x64.AppImage` | | Built and smoke-tested in CI; **no physical Linux run** | `556df244055e67760c6d634de46049019ef98c245016b00131cc2dbd2d6b7e3b` |
| Android APK, zip | `TEST-ONLY-qrquick-debug-apk` (48302182014), `com.printnest.app` | **Debug-signed, test only**; cannot be a store release; **no physical phone run** | `0b03f7018a89d3ae5578a93bcd5b37f6b791acfc158a437609ceefb5f4ca8b97` (the APK's own hash is not in the log; artifacts cannot be downloaded from here) |
| Windows print agent, zip | `desktop-windows-x64` (48302342939) | Test build, separate package | `9c275ddd1cc9f482546862d98af7b52c7c68f529884102a2b2e8b541042cebc4`; inner zip `0cbc4870015a12a21de239dcbee38ed841e53fac6f83e8849d432056252727b8` |
| Linux print agent, zip | `desktop-linux-x64` (48302342939) | Test build, separate package | `dc9a1cb5be183d19c6b467220ef736c233defb4128666f5579cc62cb2c39ed2f`; inner tar.gz `e3fdfe717e9f5e3c37598375826dd9bd4fd8a17295d69201ed297109638333e6` |
Emulator UI-check APK `qrquick-ui-check-debug` (`751e29f9…`) and smoke bundles are in the same runs.

### What needs permanent credentials or physical hardware
| Need | Why | Provided by |
|---|---|---|
| Android release keystore | Release signing; I will never create a permanent key just to pass a workflow | You |
| Windows code-signing certificate | Signed MSI; unsigned builds trigger SmartScreen. **Windows is not release-ready** until a signed MSI passes physical Windows 11 acceptance | You |
| Windows 11 PC, Linux PC, two Android phones, a real printer | `docs/PHYSICAL_ACCEPTANCE.md`. "Sent" only means the OS print queue accepted the job | You |
**No physical verification has taken place.** Every device result here is CI or emulator only.

## 7b. Completion checklist (evidence-based)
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

## 8. Known defects and security risks
1. **Anonymous `place_order` flood is not closed** until you approve the per-shop numbers (OWNER_DECISIONS C1, C2) and the S7 step is approved and run. A flood from many addresses can still exhaust one shop's allowance. No per-shop upload limit exists (C5).
2. The per-address layer and the `upload-file` / `print-agent` forwarded-header fixes depend on an **unproven** assumption about the gateway's `X-Forwarded-For`; the per-address layer stays off, the fixes are undeployed, and the identity probe (S9) is needed first.
3. `cleanup-files` is off by design (no retention policy): expired customer files and old counters are **not** deleted, which the draft privacy text says honestly. Do not add its secrets.
4. A job already *printing* when a refund commits cannot be recalled; the owner is told.
5. Free Supabase plan: no platform backups (staging package section 13).
6. NSIS installer stub crash in CI (see section 4); Windows not release-ready without a signed MSI and a physical run.
7. 0011-0014 (Chain A) remain missing; legacy email endpoints remain on hosted projects (B8 in `docs/AUTH_REDESIGN.md`).
8. The cap message names "QRquick support" and a waiting list; no contact was ever supplied (OWNER_DECISIONS A2).
9. Rollback scripts leave the migration ledger row behind (section 6).

## 9. Current hosted status
| | Staging `qrquick-staging` (`nbzojqlqkrydcjtogwrb`) | Production `printnest` (`qvnwqrevgyootaaunrto`) |
|---|---|---|
| Schema | 0001-0010 and 0018-0022 applied; 0015-0017, 0023-0028 **not applied** (ledger 16, read 2026-12-06) | 0001-0009 only (ledger 11, read 2026-12-06) |
| Shops | 3 (2026-12-06) | 4 (2026-12-06) |
| Functions | not changed by me | not changed by me |
| Test data from me | one smoke order (section 2), unresolved | none |
| Backups | none (free plan) | none (free plan) |
Hosted state was not re-read for the schema or counts since 2026-12-06; refresh before any step.

## 10. Remaining owner decisions (all in `docs/OWNER_DECISIONS.md`, one sheet)
A1 keep 30; A2 support/waiting-list contact; B1-B5 the five 0027 assumptions (B5 cash timing matters most); C1-C2 approve per-shop 200/h and 600/min (C3-C4 per-address stay off); C5 optional upload limit; D the 14 legal items; E1 the staging order; E2 file-cleanup retention; E3 signing credentials; E4 devices and a printer.

## 11. Staging approvals, exact sequence (each is a separate written yes; none is implied)
0 backup you make and prove restorable, then S1a-c, S2, S3, S4 (schema), S5 deploy owner-auth, S6 test legacy owner (**creates data**), S6b 0027 (after B), S6c 0028 (after A), S7 shop-only limits (after C), S8 deploy upload-file, S9 identity probes (**creates counters/files**), S10 sign-in, customer, upload, agent and refund-race tests (**create owners, orders, files, jobs**). Exact wording per step: `docs/OWNER_DECISIONS.md` F; baselines, expected results and recovery: `docs/STAGING_READINESS_PACKAGE.md`.

## 12. Prerequisites for a production release (not part of this task)
Every staging step passed with evidence; owner decisions A-E closed; final legal text approved by you; Android keystore and Windows certificate in place; physical checklist passed on real devices and a printer; a production backup you have restored once; production approvals per `docs/PRODUCTION_APPROVAL.md` step by step; signed release workflows used (the build scripts refuse production until production has username sign-in); then publication.

## 13. Install and setup pointers
Windows: `docs/WINDOWS_INSTALLER.md`, `desktop/README.md`. Android: `mobile/README.md`. Print agent: `agent/README.md`. Owner setup and claim: `docs/CLAIM_RUNBOOK.md`, `docs/AUTH_REDESIGN.md`. Printer pairing and lifecycle: `docs/PRINT_SAFETY_LIFECYCLE.md`. Dashboard settings (owner-only): `docs/DASHBOARD_SETTINGS.md`. Backend config: `README.md`.
