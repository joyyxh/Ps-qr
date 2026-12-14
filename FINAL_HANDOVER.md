# QRquick (Printnest) — final handover (owner decision package)

Branch `stage7-implementation-2026-11-13`, PR #3 (**open, draft, unmerged**, re-checked 2026-12-09). Written 2026-12-09, updated 2026-12-10 (final technical verification) and 2026-12-13 (engineering freeze and staging approval package).

## 0. Commits
- **Final code SHA: `6c815fd`** (`git rev-parse 6c815fd` for the full hash). Every workflow in section 4 ran on it. Earlier candidates: `65b75e4` (previous), `6d43aaf`. Changes since `65b75e4`: backup-restore fingerprint test and PG17 OID-collision cases in CI (`90e6a17`); desktop smoke no longer sends a sign-in to staging, a regression test for it, NSIS 3.11 archive pinned by checksum (`6c815fd`).
- **Documentation SHA:** the commit that adds this update; it is the first commit after `6c815fd` that touches `FINAL_HANDOVER.md` (`git log -1 --format=%H -- FINAL_HANDOVER.md`) and its diff from `6c815fd` is documentation only (plus the one-line kit README note). It cannot be printed inside the file it belongs to; it is quoted in my hand-over message.

### Engineering freeze (2026-12-13)
**`6c815fd` is frozen as the release candidate.** On 2026-12-13 the working tree was clean, the branch equalled `origin`, all CI on `6c815fd` and on the documentation commit `4acca23` was green, and all eight artifacts were still available (listing re-read through the API). No critical defect was found, so **no new code SHA** was produced. Commits after `4acca23` are documentation and one data file only: `docs/STAGING_EXECUTION_PLAN.md`, `docs/FINAL_SECURITY_REVIEW.md`, `docs/OWNER_DECISIONS.md`, `docs/STAGING_READINESS_PACKAGE.md` (step-id note) and two new expected roll-up blocks in `supabase/deploy/approval/EXPECTED_ROLLUPS.txt` (computed locally; hash now `86463ef5…eca`). The latest documentation commit is `git log -1 --format=%H -- FINAL_HANDOVER.md`; it is quoted in my hand-over message because a file cannot contain its own commit hash. PR #3 stays open, draft and unmerged.

## 0b. How sure am I? (status legend used in this file)
| Level | Meaning | Examples |
|---|---|---|
| **Locally tested** | I ran it on a throwaway PostgreSQL 16 in this workspace | restore fingerprint 17/17, collision 4/4, flood 22/22, S1 kit 42/42 |
| **CI tested** | A GitHub run on the exact SHA passed | everything in section 4, on PostgreSQL 17.12 for the database suites |
| **Physically verified** | Run on a real phone, PC or printer | **Nothing.** No device or printer test has happened |
| **Awaiting approval** | Needs your written yes before I touch staging or production | every step in section 11; nothing hosted has been changed |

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

### 3b. Added in the final technical verification (2026-12-10)
| Item | State |
|---|---|
| PG17 rollback evidence | S1 kit 42/42 (17.12), **four OID-collision cases now run on PostgreSQL 17.12** in CI (private cluster the job creates; previously PG16 only), full chain apply/rollback/re-apply incl. 0027 and 0028 |
| Backup-restore test | `supabase/tests/restore/run_restore_fingerprint.sh`, 17/17 on PG16 and PG17: a restored backup equals the pre-change database in schema roll-up, row digests, whole-database data hash and the 16-row ledger; repeatable; source untouched; S1 and the ledger-aware rollback work on the restored copy |
| Ledger after rollback | Unchanged limitation, now stated and tested: scripts undo the schema but **not** the ledger row the platform wrote (the S1 ledger-aware template does remove its rows, tested). On staging the ledger-clean way back is restoring the manual backup |
| Windows installer | Re-measured on today's image (24 fresh runners): NSIS 3.0.4.1 crashed on first install in **4 of 8**, NSIS 3.11 0 of 8, MSI 0 of 8. The failed push run crashed 5/5 on one VM; the re-run on another VM passed: a machine-dependent fault in the old stub, no code-level root cause. MSI stays recommended; the NSIS 3.0.4.1 test step is **not** weakened. Lifecycle (install, upgrade, uninstall) re-run twice more: all 12 jobs green. `docs/WINDOWS_INSTALLER.md` |
| **Staging safety finding (fixed)** | The desktop smoke test sent a made-up sign-in to the real staging owner-auth function on every desktop push; that function writes a rate-limit counter row. Counters only: no owners, shops, orders or files. Since `6c815fd` the smoke answers it locally and fails if any request reaches the hosted project; a regression test enforces it (checked by removing the shield) |
| Freeze package (2026-12-13) | `docs/STAGING_EXECUTION_PLAN.md` (every step with hashes, preflight, expected roll-up, backup, rollback, data kind, evidence and approval sentence), `docs/FINAL_SECURITY_REVIEW.md` (10 checks, 7 residual risks), `docs/OWNER_DECISIONS.md` finalised (E1 incident facts, E6 probe writes and cleanup, F step table), expected roll-ups for 0028 and S7 added |
| Owner decisions | `docs/OWNER_DECISIONS.md` now opens with "engineering recommendations" versus "decisions needing your approval" and adds E5 (which Windows installer), E6 (forwarded-address check), E7 (optional upload limit) |

## 4. CI on the final code SHA (`6c815fd`)
| Workflow | Run | Result |
|---|---|---|
| Unit tests (agent, web 287 incl. workflow safety, admin) | [48736152130](https://github.com/joyyxh/Ps-qr/actions/runs/48736152130) | success |
| Base regression (shop cap, print-safety 43, flood 22) | [48736152111](https://github.com/joyyxh/Ps-qr/actions/runs/48736152111) | success |
| Stage 7 database and browser tests | [48736152034](https://github.com/joyyxh/Ps-qr/actions/runs/48736152034) | success |
| Owner catch-up rehearsal (**PostgreSQL 17.12**: chain, S1 kit 42/42, restore fingerprint 17/17, OID-collision 4/4, flood 22/22, shop cap 32/32) | [48736152095](https://github.com/joyyxh/Ps-qr/actions/runs/48736152095) | success |
| Android APK (build and tests, push) | [48736152062](https://github.com/joyyxh/Ps-qr/actions/runs/48736152062) | success (the emulator job reports "neutral" as before: no emulator run is claimed) |
| Desktop owner app, push run (Windows + Linux, shielded smoke) | [48736152288](https://github.com/joyyxh/Ps-qr/actions/runs/48736152288) | success; the Windows NSIS 3.0.4.1 install needed 3 attempts after 2 known System.dll crashes; "no request reached the hosted project" passed on every smoke |
| Desktop print agent (Windows + Linux), dispatched | [48737463022](https://github.com/joyyxh/Ps-qr/actions/runs/48737463022) | success |
| Windows installer lifecycle, push run (MSI x3, NSIS 3.11 x3) | [48736152043](https://github.com/joyyxh/Ps-qr/actions/runs/48736152043) | success |
| Windows installer lifecycle, dispatched (MSI x3, NSIS 3.11 x3) | [48736149351](https://github.com/joyyxh/Ps-qr/actions/runs/48736149351) | success |
| Windows installer options (diagnostic, 24 runners, on 90e6a17) | [48489870260](https://github.com/joyyxh/Ps-qr/actions/runs/48489870260) | success; NSIS 3.0.4.1 4/8 first-install crashes, NSIS 3.11 0/8, MSI 0/8 |
| Pull-request copies of unit, base, stage 7 | [48736158097](https://github.com/joyyxh/Ps-qr/actions/runs/48736158097), [48736158003](https://github.com/joyyxh/Ps-qr/actions/runs/48736158003), [48736158119](https://github.com/joyyxh/Ps-qr/actions/runs/48736158119) | success |
| Owner sign-in (staging), staging owner smoke, identity probe, cleanup | **not run** | they create data, send test traffic or delete files; all manual-only |
Earlier failure kept on record: push run [48302182125](https://github.com/joyyxh/Ps-qr/actions/runs/48302182125) on `65b75e4` failed when all five NSIS 3.0.4.1 install attempts crashed on one runner VM (System.dll, 0xC0000005, offset 0x1581); the re-run on a different VM passed. That signature can recur on any push because the old installer stub is still built as a test artifact.

## 5. PostgreSQL 16 and 17 evidence
- **PG16 (local 16.15 and CI):** all suites; S1 kit 42/42 and collision 4/4; flood 22/22; shop cap 32/32; print-safety 43/43.
- **PG17 (CI `postgres:17`, 17.12), run [48302182205](https://github.com/joyyxh/Ps-qr/actions/runs/48302182205):** owner catch-up rehearsal, full-chain apply/rollback/re-apply including 0027 and 0028, all base suites, shop cap 32/32, flood proposals 22/22 (full and shop-only apply, rollback exact-restore), **S1 rollback kit 42/42**.
- **Now also on PG17 (run 48736152095):** backup-restore fingerprint 17/17 and the four OID-collision cases 4/4 on a private PG17.12 cluster. Nothing was executed on the hosted projects.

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

## 7. Artifacts (built from `6c815fd`; GitHub sign-in required; kept until 2027-01-10, smoke bundles until 2026-12-25)
Zip SHA-256 is GitHub's digest of each artifact zip; inner hashes are those printed in the build logs. **All are staging TEST builds, none is a production build**, and none can be: production-config builds are refused until the production project has username sign-in.
| Deliverable | Artifact (run) | Status | SHA-256 |
|---|---|---|---|
| Windows owner app, zip | `qrquick-desktop-windows-x64-1.0.0-6c815fd-TEST` (48736152288) | **Staging/test, unsigned** | `950518d6019777bcb14ffe7d31c39775a234556a41f2b3b185b932926f5bebdb` |
| ↳ MSI `QRquick-1.0.0-6c815fd-win-x64.msi` | | Recommended installer; lifecycle CI green; **not Authenticode-signed** | `84ae23729389ad56e0a4f25aae1561cd5a4f5054e16830d63b78bfb7e8086384` |
| ↳ NSIS `QRquick-1.0.0-6c815fd-win-x64-setup.exe` | | Not recommended: the 2018 installer stub crashes on first install on about half of fresh machines (see section 4); **unsigned** | `115a014647471b1afd11924d48a8e15af44c226ffc36086db535ce0ea8526a53` |
| Linux owner app, zip | `qrquick-desktop-linux-x64-1.0.0-6c815fd-TEST` (48736152288) | Staging/test | `5052b16b90e259827a18dd600a1cffcd83aac0fbb4ab8e4b3187ad772b5f8ca2` |
| ↳ `QRquick-1.0.0-6c815fd-linux-x64.AppImage` | | Built and smoke-tested in CI; **no physical Linux run** | `cd4f62ba4c54b9f828443e1f015c9dad9a55b76001448191f6ded4efb705843b` |
| Android APK, zip | `TEST-ONLY-qrquick-debug-apk` (48736152062), `com.printnest.app` | **Debug-signed, test only**; cannot be a store release; **no physical phone run** | `6b88f2202e6279918045e06cecdc558801395e85275b6539089407758d60af3d` (the APK's own hash is not in the log; artifacts cannot be downloaded from here) |
| Windows print agent, zip | `desktop-windows-x64` (48737463022) | Test build, separate package | `a81819beff41c31ccf2b6a30195ce345c5b8becd1d6356468aacbf303259bce3`; inner zip `b5f4fd590de6871a2e0d658f5a4d8defd3230caa30c6e7ee8a9c89c35030ba6a` |
| Linux print agent, zip | `desktop-linux-x64` (48737463022) | Test build, separate package | `1f2b652339a2b65d857acf74b6853ead91245bc8728912a60ee0fe1725e4bf25`; inner tar.gz `bd2b85a54121edcf0e509166187f3b5d28432edca90e671e863825fb72207661` |
Emulator UI-check APK `qrquick-ui-check-debug` (zip `8b0f9deb…00f9c1`) and the smoke bundles are in the same runs. The 65b75e4 artifacts listed in the previous version of this file are superseded; the print agent source did not change.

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
2. The per-address layer and the `upload-file` / `print-agent` forwarded-header fixes depend on an **unproven** assumption about the gateway's `X-Forwarded-For`; the per-address layer stays off, the fixes are undeployed, and the identity probes are needed first: P1 (order tracking, exists) and P2 (upload function, does not exist yet; writing it and running it are two separate approvals).
3. `cleanup-files` is off by design (no retention policy): expired customer files and old counters are **not** deleted, which the draft privacy text says honestly. Do not add its secrets.
4. A job already *printing* when a refund commits cannot be recalled; the owner is told.
5. Free Supabase plan: no platform backups (staging package section 13).
6. NSIS 3.0.4.1 installer stub crashes on first install on about half of fresh CI machines and can turn a push run red (section 4, `docs/WINDOWS_INSTALLER.md`); not a QRquick fault. Windows is not release-ready without a signed MSI and a physical run.
7. 0011-0014 (Chain A) remain missing; legacy email endpoints remain on hosted projects (B8 in `docs/AUTH_REDESIGN.md`).
8. The cap message names "QRquick support" and a waiting list; no contact was ever supplied (OWNER_DECISIONS A2).
9. Rollback scripts leave the migration ledger row behind (section 6); restoring the manual backup is the ledger-clean way back, and that restore is now tested (17/17).
10. Before 6c815fd, every desktop push sent a made-up sign-in to staging and so wrote rate-limit counter rows there (counters only). Fixed and guarded by a test; the old rows are harmless and I have not touched them.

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
A1 keep 30; A2 support/waiting-list contact; B1-B5 the five 0027 assumptions (B5 cash timing matters most); C1-C2 approve per-shop 200/h and 600/min (C3-C4 per-address stay off); E5 which Windows installer (recommend MSI only), E6 approve the forwarded-address probe, E7 optional upload limit (= C5); C5 optional upload limit; D the 14 legal items; E1 the staging order; E2 file-cleanup retention; E3 signing credentials; E4 devices and a printer.

## 11. Staging approvals, exact sequence (each is a separate written yes; none is implied)
Full detail, file hashes, expected results, rollback and the exact approval sentence for each step: **`docs/STAGING_EXECUTION_PLAN.md`**. Order: **P0** manual backup and restore proof (you; free plan has no backups) → **S1a, S1b, S1c** (0015 to 0017) → **S2, S3, S4** (0023 to 0025) → **S5** (0027, needs B1 to B5) → **S6** (0028, needs A1) → **S7** optional shop-only limits (needs C1, C2) → **F1, F2, F3** function deployments (owner-auth, print-agent, owner-file-link if different) → **P1** forwarded-address probe (needs E6) → **P2-BUILD** then **P2-RUN** upload probe (the workflow does not exist: writing it and running it are two separate approvals) → **F4** upload-file (only after P1 and P2 both pass, and then only with its own `Approve F4`) → **T1** existing-owner sign-in → **T2 to T6** tests that create data (one approval each) → **A1** physical acceptance. Nothing in this list has been started; nothing hosted has been changed.

## 12. Prerequisites for a production release (not part of this task; nothing here is approved)
1. **Staging:** every step of `docs/STAGING_EXECUTION_PLAN.md` that you approved passed with saved evidence, including T1 to T6 and A1 on real devices and a printer.
2. **Production is far behind staging** (`printnest`, ledger 11, migrations 0001 to 0009 only, 4 shops as read on 2026-12-06): it also needs 0010, 0018 to 0022 and the catch-up chain. It needs its **own** execution plan and approval pack (`docs/PRODUCTION_APPROVAL.md` is the start), refreshed read-only baseline, and its own backup. Production is on the free plan too: **a manual backup restored once into a scratch database** comes first; storage objects need a separate decision.
3. **Owner decisions closed:** A1, A2, B1 to B5, C1 to C5, E1 to E7 (`docs/OWNER_DECISIONS.md`).
4. **Legal:** all 14 inputs supplied and the final text approved by you (I do not provide legal advice or approval).
5. **Signing:** Android release keystore (permanent, owned by you) and Windows code-signing certificate; release builds made only by the signed release workflows. Production-configuration builds stay refused until production has username sign-in; `QRQUICK_ALLOW_PRODUCTION_BUILD=1` is never set.
6. **Physical acceptance** passed (Windows 11 MSI, Linux, two Android phones, a real printer, a real customer order from a phone).
7. **Retention policy** decided before file deletion is ever switched on; the two cleanup secrets stay unset until then.
8. Forwarded-address limits go to production only after P1 and P2 passed on staging.
9. Then publication, by you, in the order you approve.

## 13. Install and setup pointers
Windows: `docs/WINDOWS_INSTALLER.md`, `desktop/README.md`. Android: `mobile/README.md`. Print agent: `agent/README.md`. Owner setup and claim: `docs/CLAIM_RUNBOOK.md`, `docs/AUTH_REDESIGN.md`. Printer pairing and lifecycle: `docs/PRINT_SAFETY_LIFECYCLE.md`. Dashboard settings (owner-only): `docs/DASHBOARD_SETTINGS.md`. Backend config: `README.md`.
