# QRquick: every decision I need from you, in one place

Written 2026-12-09 for the owner. Nothing here is approved, applied or switched on. Each choice below has a **recommended default**; if you agree with all of them, answer
"accept all recommended" and list only the ones you want to change. **Approvals for staging steps are separate** (section F) and are not implied by any answer here.

## Read this first: what is my call, and what is just engineering

**Engineering recommendations: things I have done or will do. You do not need to decide anything here.**

- Keep the **MSI as the only recommended Windows installer**. The old NSIS installer crashes on first install on about half of fresh test machines (4 of 8 measured on 2026-12-10, 20 of 48 earlier); the MSI crashed on 0 of 16 and the newer NSIS 3.11 on 0 of 32. Retrying on the same machine does not help (all 5 retries crashed once). Details: `docs/WINDOWS_INSTALLER.md`.
- Use **shop-only rate limits** (C1, C2) and keep the per-address limits (C3, C4) switched off until the forwarded-address check has been run on staging (E6).
- Keep **automatic deletion of customer files off** (E2) until a retention period is decided.
- Every restore claim is now tested: a backup restored into a new database returns exactly the same schema, data and migration ledger (17 checks on PostgreSQL 16 and 17). Rolling back a migration undoes the schema but does **not** remove its ledger row; on staging the ledger-clean way back is restoring your manual backup. (`docs/STAGING_READINESS_PACKAGE.md`.)
- Test workflows that create data are manual-only. A desktop test that used to send a fake sign-in to staging on every push now answers it locally (found and fixed 2026-12-10; it wrote only a rate-limit counter row, no owners, shops or orders).

**Decisions that need your explicit approval** are everything in the quick sheet below (A1 to E6) and every staging step in section F. Answering the sheet never counts as approving a staging step.

## Quick sheet (fill in the last column)

| ID | Decision | My recommendation | Your answer |
|---|---|---|---|
| A1 | Pilot cap of 30 shops | Keep 30 | |
| A2 | Who do shops contact when the cap is reached? (the message tells them to "contact QRquick support to join the waiting list") | You give me a real contact or waiting-list address, or I reword the message | |
| B1 | 0027 D1: refund allowed while a job is already printing | Keep | |
| B2 | 0027 D2: finished (ready/completed) orders cannot be printed again | Keep for the pilot | |
| B3 | 0027 D3: online/UPI payment pending, no printing until you confirm paid | Keep | |
| B4 | 0027 D4: unpaid orders are not printed | Keep | |
| B5 | 0027 D5: cash orders print only after the owner records the cash as paid | Keep for now; first ask the pilot shops how they take cash | |
| C1 | Per-shop limit on orders: 200 per hour | Approve (or tell me your busiest hour) | |
| C2 | Per-shop limit on price quotes: 600 per minute | Approve | |
| C3 | Per-address limit on orders: 60 per hour | **Do not switch on** until proven on staging | |
| C4 | Per-address limit on quotes: 120 per minute | **Do not switch on** until proven on staging | |
| C5 | Limit on uploads per shop (does not exist yet) | Optional later; I will not build it unless you say so | |
| D | The 14 legal items (section D) | You (and your lawyer) supply them | |
| E1 | The one test order created by mistake on staging | Leave it, or cancel it as the QA owner | |
| E2 | Automatic deletion of expired customer files | Keep it OFF; do not add the two secrets; decide retention (legal item 9) first | |
| E3 | Android release key and Windows signing certificate | You provide them | |
| E4 | Real devices and a printer for testing | You provide them | |
| E5 | Ship the old NSIS Windows installer at all? | No: MSI only (add NSIS 3.11 later only if a shop asks for a folder choice) | |
| E6 | Run the forwarded-address check on staging (step P1, the order-tracking probe: sends 200 test requests, creates a few counters and no accounts. The upload probe, P2, does not exist yet and needs two further approvals, P2-BUILD and P2-RUN) | Approve it, then decide C3/C4 and the upload-function fix from the result | |
| E7 | Optional per-shop upload limit (same as C5, needs E6 first) | Decide after E6; I will not build it unasked | |

---

## A. The 30-shop cap

**What it does.** Migration 0028 makes QRquick refuse to create a **31st shop**, anywhere on the platform. It is a hard rule inside the database, so it cannot be bypassed by the app, the website or a script.
If two people try to create the last free slot at the same moment, exactly one succeeds and the other is told it is full (tested with real simultaneous sessions).

**What a person sees when it is full.** "QRquick is in a limited pilot and has reached its maximum number of shops, so a new shop cannot be created right now. Your existing shops and orders are not affected.
Please contact QRquick support to join the waiting list." (decision A2: this names a support contact and waiting list that I have not been given.)

**Existing shops are preserved.** The rule only blocks *new* shops. It never edits, closes or removes a shop, owner, order or membership. Editing a shop or closing it is unaffected.
Today staging has 3 shops and production 4 (read on 2026-12-06), far below 30. If a database ever held more than 30, nothing would be removed; only new shops would be refused.

**Things to know.**
- Every shop counts, including test and demo shops (the QA shop on staging counts toward staging's 30).
- Raising the number later is a small new change that needs your approval again; removing the rule has a tested rollback.
- It is **not applied** anywhere yet. It is step S6 in the staging execution plan.

**Recommendation:** keep 30 and give me the support contact for the waiting-list message.

---

## B. Migration 0027: print safety (what the printer is allowed to print)

**The rule you asked for is built in:** the printing program never prints an order that has been refunded, rejected or cancelled. 0027 enforces it in the database and was tested with real simultaneous actions (43 checks).
It also contains five assumptions of mine that you have not confirmed. Plain-language version (full detail in `docs/DECISIONS_0027.md`):

| | The assumption | What it means in a real shop | If you disagree |
|---|---|---|---|
| **B1 (D1)** | You can refund an order even while its job is already printing. The job is not recalled (it may already be on paper); the owner is shown a notice | A paper may still come out of the printer after a refund. Nothing can stop a job the printer already has | Refunds would be blocked while a print is running (more code, more testing) |
| **B2 (D2)** | An order marked ready or completed cannot be printed again | If paper is lost or jammed after you mark it ready, "send to printer" will be refused | I add a deliberate "reprint" action for owners |
| **B3 (D3)** | UPI/online payment still "pending" means no printing until you confirm it as paid | The order waits until you tap paid | Printing before confirmation: a rule change |
| **B4 (D4)** | Unpaid orders do not print | Same as above | Same |
| **B5 (D5)** | **A cash order becomes printable only when you record the cash as paid**, not when it is placed and not at pickup | **A shop that prints first and takes cash at the counter afterwards will see its cash orders sit un-printed until the owner taps "paid". Automatic printing will look broken to them.** | I add a per-shop or per-order "cash at pickup, print first" setting (code, tests and a new approval) |

**Recommendation:** keep all five for the first staging round (that is the safe, tested state). **Before the pilot, ask the shops how they take cash.** If most print first and collect cash afterwards, B5 should change before launch.
If you tell me nothing, "keep all five" is what is tested and what I would put forward.

---

## C. Protection against order floods (rate limits)

**The problem.** Today anyone, without an account, can place orders at a shop as fast as a script can send them. The shop owner would be buried in junk orders and real customers lost.

**The design in plain words.** The *server* counts attempts and refuses beyond a limit. There are two kinds of limit:
1. **Per shop**: counts all attempts for one shop, whoever sends them. The shop is identified by the server itself, so nothing a visitor writes can fool it. **This kind is safe and can be switched on.**
2. **Per address** (per visitor connection): needs the server to know the visitor's real internet address. The only ways to learn it are headers that a visitor can write or forge. I changed the design to trust only the part added by the platform's own gateway,
   but **that is not proven on the hosted platform**. If it is wrong, all customers could be treated as one visitor and blocked together. **Keep this kind OFF** until a test on staging proves it (staging package section 8).

I made a variant that contains **only the per-shop limits** and does not touch how order tracking identifies visitors (`supabase/proposals/0026_shop_only_PROPOSAL.sql`, 22 automated checks including real simultaneous sessions). That is what I recommend.

| ID | Limit | Proposed | What it does to normal customers | Safe without trusting forwarded headers? |
|---|---|---|---|---|
| **C1** | Order attempts per shop | **200 per hour** | None unless one shop gets more than about 3 order attempts a minute for a whole hour. Failed or invalid orders do not count. If a flood hits one shop, its **new** customers see "This shop is receiving a very high number of requests. Try again shortly" for up to an hour; existing orders, tracking and the owner's screens keep working | **Yes** |
| **C2** | Price quotes per shop | **600 per minute** | None: a customer tuning options makes a handful of quotes a minute; 600 would need about 100 customers all quoting at once | **Yes** |
| **C3** | Order attempts per address | 60 per hour | A whole shop sharing one Wi-Fi address would need more than one order a minute for an hour to be affected. If the address detection is wrong, **everyone is blocked together** | **No. Keep disabled** |
| **C4** | Quotes per address | 120 per minute | Same worry as C3 | **No. Keep disabled** |

**What I need:** approve C1 and C2, or give me a different C1 (tell me your busiest hour for one shop; 300 is a safe alternative). I will not switch anything on: applying it to staging is step S7 and needs your approval.
**What stays unsolved even with C1 and C2:** a flood from many addresses can still use up one shop's hourly allowance (the price of a hard cap); and uploads have no per-shop limit (C5). Monitoring queries and rollback are in `docs/ORDER_ABUSE_PROTECTION.md`.

---

## D. Legal information (only you can supply these; I have not invented or approved any legal wording)

The Terms and Privacy pages are **drafts** written from what the software does. They show a "draft" notice and must not be published until these 14 items are filled in and your lawyer has reviewed the text.
I am not a lawyer and I have not stated any legal position for you (Digital Personal Data Protection Act 2023, IT Act 2000 and e-commerce rules still need an Indian lawyer's reading).

| # | Where it appears | What is needed |
|---|---|---|
| 1 | Terms "Who runs QRquick"; Privacy "Who we are" | Operator legal name, registered address, contact email or phone |
| 2 | Privacy (several places) | Privacy / grievance contact (a named grievance contact is commonly required in India: confirm with your lawyer) |
| 3 | Terms "Governing law" | Governing law and courts |
| 4 | Terms "Liability" | Liability wording (lawyer review) |
| 5 | Terms "Refunds and disputes", "Prices and orders" | Refund and dispute process, time limits, order change and cancel rules |
| 6 | Terms "Service availability" | Notice period for planned changes, any availability promise (or "none") |
| 7 | Terms "Suspension and ending use" | How suspension is decided and how the holder is told |
| 8 | Terms and Privacy "Changes" | How users are told of a new version |
| 9 | Privacy "How long we keep data" | Retention period for files, orders and shop records |
| 10 | Privacy "Children" | Age policy (DPDP treats under-18 data specially: confirm what applies to a print-shop service) |
| 11 | Privacy "Your rights" | The rights that apply and how to exercise them |
| 12 | Privacy "Deleting data" | The deletion-request process and how long it takes |
| 13 | Privacy "Who receives it" | Confirm the hosting region and the list of service providers |
| 14 | Privacy "Counters that stop abuse" | How long rate-limit counters are kept (engineering can set it; you confirm) |

Also true today and stated honestly in the draft text: there is **no self-service data deletion** and **no suspension control** in the app. If your lawyer requires either, tell me and I will build it.
When you send the text, the version number changes and every owner is asked to accept it at next sign-in. Item 9 also decides E2 below.

---

## E. Other decisions

**E1. The accidental staging test order** (full record: `docs/INCIDENT_2026-12-06_STAGING_ORDER.md`). Facts read from staging on 2026-12-08 with read-only queries; I have changed nothing and will not without your sentence.
- Order `279cbb25-1e71-4a66-ac62-8de61c77f92b`, shop QA Print One (`qa-print-one`), tracking `B5K2NUMX`, created 2026-12-06 03:44:25 UTC by my push-triggered test run 47604707891.
- Status pending, pay-at-counter, **unpaid**, Rs 3.00, one item, one event, **no print job**, nothing sent (staging has no notification tables). One 483-byte test PDF (expired 12-07, still stored). The QA shop already had 20 test orders over 11 days.
- Effects of each choice: **leave it**: nothing; it stays one more test order. **Cancel as the QA owner**: status becomes cancelled with an audit event; the file stays. **Delete**: blocked by design unless the order event, items and the file row are removed first (the order history table refuses deletion of an order), so a delete is a multi-table clean-up. No archive state exists.
- **Recommendation: leave it untouched.** It is unpaid, unprinted and on a test shop. If you want it closed, cancel it as the QA owner. Do not delete.

**E2. Deleting expired customer files.** Files are shown as expiring after 24 hours but are **not actually deleted**, because the scheduled cleanup was switched off on purpose on 2026-11-14 until the legal text and a retention policy exist.
The failing daily "cleanup" runs on GitHub come from the old copy of the workflow still on `main` (it has no secrets, so it fails harmlessly each day); this branch's version has no schedule. **Do not add the two secrets**: with them set, a run deletes customer files.
Recommended order: (1) decide retention (legal item 9); (2) then approve a one-time staging test of the cleanup; (3) then production. Until then the red runs on `main` are noise; they stop once this branch replaces `main`'s copy, or you can disable that workflow in GitHub's Actions settings (your action).
A side effect: old rate-limit counters are also purged by that job; with the shop-only limits (C1, C2) the number of counters stays small, so this is not urgent.

**E5. Which Windows installer.** The MSI is Windows' own installer: no folder choice and no automatic updates, which this product does not use today. The old NSIS installer (the one electron-builder ships) has a 2018 component that crashes on first install on roughly half of fresh machines. NSIS 3.11 passed every test so far but is a third-party download we would have to carry (pinned by checksum in the test workflow). Recommendation: ship the signed MSI only.

**E6. The forwarded-address probe (what it does, exactly).** Per-address limits, the lookup limit on order tracking and the upload function's own limit all assume that the last address in the platform's `X-Forwarded-For` header is the real visitor and cannot be faked. I have **not** proven that. Nothing has been run.
- **P1 (existing workflow, manual only):** sends **200 anonymous `track_order` calls** for a code that does not exist, from GitHub's servers to staging: 4 groups of 40 (plain; a different fake `X-Forwarded-For` each time; different `X-Real-IP`; different `CF-Connecting-IP`) 70 seconds apart, plus two machines sending 20 each in the same minute.
- **Every write it can cause:** only rows in the staging table `rate_limits` (counters keyed `track:<address>`): about 5 rows if spoofed headers are ignored (the good outcome) and at most about 130 if they are believed (the bad outcome, which is what the probe exists to find). No order, owner, shop, file, login, setting, secret or function is written or changed. GitHub also keeps the run log.
- **Cleanup:** none needed; the counters are tiny and overwritten. If you want them removed: `delete from public.rate_limits where key like 'track:%' and window_start < now() - interval '1 day';`, run by you or pre-approved. **Rollback:** nothing to roll back.
- **P2 (upload function identity) does not exist yet.** The upload function runs on a different gateway path, so P1 does not prove it. I would write a manual-only workflow only if you approve; it would add `upload:<address>` counters and store nothing (invalid bodies are refused before storage). Writing P2 (`Approve P2-BUILD`) and running P2 (`Approve P2-RUN`) are two separate approvals, and neither is implied by `Approve P1`. `upload-file` is deployed only after **both** P1 and P2 have passed **and** you separately send `Approve F4`.
- **If it fails or is never run:** per-address limits stay off, `upload-file` is not changed, shop-only limits (C1, C2) still work.
Approval needed: `Approve P1` (and later `Approve P2-BUILD`, `Approve P2-RUN`). Exact sentences: `docs/STAGING_EXECUTION_PLAN.md`.

**E3. Signing.** Android release key (a permanent key you own; I will never create one just to make a build pass) and a Windows code-signing certificate. Without them only unsigned TEST builds exist and Windows is not release-ready.

**E4. Devices.** A Windows 11 PC, a Linux PC, at least two Android phones (one low-end) and a real printer for the checklist in `docs/PHYSICAL_ACCEPTANCE.md`. Nothing has been verified on physical hardware.

---

## F. Approvals needed before any staging step (each is a separate yes; none is given by answering the sheet)

The exact order, files with full hashes, expected results, rollback and approval sentence for every step are in **`docs/STAGING_EXECUTION_PLAN.md`**. Summary:

| Step | What it does | Kind | Short approval |
|---|---|---|---|
| P0 | Manual backup of `public`, `auth`, `supabase_migrations`; restore it into a scratch database; baseline | read-only to staging (free plan: **no platform backups**) | "P0 DONE ..." |
| S1a, S1b, S1c | Licence tables (0015, 0016, 0017), one approval each | schema only | "Approve S1a" etc. |
| S2, S3, S4 | Owner policies, legacy claim, security hardening (0023, 0024, 0025), one each | schema only | "Approve S2" etc. |
| S5 | Print safety (0027), after B1 to B5 | schema only | "Approve S5" |
| S6 | 30-shop cap (0028), after A1 | schema only | "Approve S6" |
| S7 | Shop-only order limits (optional), after C1 and C2 | schema only | "Approve S7" |
| F1, F2, F3 | Deploy owner-auth, print-agent, owner-file-link (if different) | deployment | "Approve F1" etc. |
| P1 | Forwarded-address probe on order tracking | **creates counters** | "Approve P1" |
| P2 | Upload identity probe (workflow to be written first) | **creates counters** | "Approve P2-BUILD", then "Approve P2-RUN" |
| F4 | Deploy the safer upload function, only after P1 and P2 pass | deployment | "Approve F4" |
| T1 | Sign in one existing owner | read-only | "Approve T1" |
| T2 to T6 | Legacy-owner claim, sign-up workflow, customer smoke, upload checks, print-agent and refund races | **create owners, orders, files, jobs** | one sentence each |
| A1 | Physical acceptance on real devices and a printer | real use | "Approve A1" |

## G. Before anything goes to production (not part of this task)
Staging passes every step above; D1-D5, cap and limits confirmed; the legal text is final and approved by you; the Android key and Windows certificate exist; the physical checklist passes on real devices;
production gets a backup you have restored once; production approval documents (`docs/PRODUCTION_APPROVAL.md`) are signed off step by step; release builds are made by the signed release workflows (the build scripts refuse production until production has the new owner sign-in).
