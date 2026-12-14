# Staging steps S1 to S7 in plain language (for review; none is approved, none has been run)

Staging is the practice copy of QRquick with test data. Production is never touched. Five kinds of action appear below, and
each is labelled so you can see which is which:

- **BACKUP** copies data out; it changes nothing.
- **MIGRATION** changes the database structure.
- **FUNCTION DEPLOYMENT** replaces program code that runs on the server.
- **SEEDED ACCOUNT** creates fake test data.
- **TEST TRAFFIC** sends requests to staging to see how it reacts.

The comparison that proves a step worked is the same every time: the number of rows and a fingerprint of the rows in the
eight data tables must be identical to before (the migrations add structure, they do not edit data), and a fingerprint of the
structure must equal the value listed in `supabase/deploy/approval/EXPECTED_ROLLUPS.txt`.

### Step 0. BACKUP (needs your yes)
**What:** someone with the staging database password makes a full copy and restores it once into a throwaway project to prove
the copy works. **Changes:** nothing on staging. **Risk:** none to staging; the copy contains test data and must be kept private.

### S1. MIGRATION: licence tables (0015, 0016, 0017)
**What changes:** the database gains the licence system the admin panel uses. **Added:** 8 tables (platform admins, licence
status, coverage periods, requests, audit log, denials), 39 functions, and two search indexes on `shops`. **Data changes?** No.
Existing tables, policies and rows are untouched; the new tables start empty and nobody is an admin. **Expected result:** the
licence functions exist; shops behave exactly as before. **Rollback:** `rollback_0015_0017.sql` (tested locally; returns the
exact previous structure; it deletes the new tables, so export them first if anything was granted). **Risks:** building the two
search indexes briefly blocks writes to `shops` (tiny table, moments).

### S2. MIGRATION: owner write rules and indexes (0023)
**What changes:** two "owners may change this" rules (on memberships and services) are split into separate insert, update and
delete rules with the same owner-only condition, and four speed-up indexes are added. **Data changes?** No. **Expected
result:** owners can do exactly what they could before. **Rollback:** `rollback_0023_0025.sql` (tested). **Risks:** a mistake in
the split rules could lock owners out or let someone in; that is exactly what the staging sign-in/service tests check.

### S3. MIGRATION: legacy-owner claim (0024)
**What changes:** adds the tables for claim codes and a permanent, tamper-proof audit log, plus the functions that issue,
check, revoke and use codes. Only the server's service role can run them. **Data changes?** No existing rows. No code exists
until someone issues one. **Expected result:** nothing visible. **Rollback:** same script; it deletes the audit table, so
export it first. **Risks:** low, because nothing calls it until S5/S6.

### S4. MIGRATION: security hardening (0025)
**What changes:** a safety setting on server functions is tightened, and four internal trigger functions are no longer
callable from the public API. **Data changes?** No; no table, rule or order logic. **No rate limit is included.**
**Expected result:** same behaviour, fewer warnings in the security advisor. **Rollback:** same script. **Risks:** low; a real
customer cash and UPI order is re-tested.

### S5. FUNCTION DEPLOYMENT: `owner-auth` with `/claim` (needs a separate yes)
**What changes:** the server code that handles owner sign-up, sign-in and recovery gains a "claim" route. **Data changes?**
No database change and no secret change. Needs S3 first. **Expected result:** everything works as now; a claim with a wrong
code is refused and logged. **Rollback:** save the current deployed source first (version 2), redeploy it if needed.
**Risks:** this is live sign-in code on staging; a bug would break staging sign-in until rolled back.

### S6. SEEDED ACCOUNT (needs a separate yes; **not done**)
**What changes:** staging gets one fake legacy owner with a fake shop and order, a claim code is issued for it with a recorded
verification, then claimed, reused (must fail) and tried with wrong codes (must lock). **Data changes?** Adds fake rows only; real
staging owners are not touched. Audit rows stay permanently (they cannot be edited). **Expected result:** the claim keeps the
same user, shop and order. **Rollback:** delete the fake rows. **Risks:** low; it is the only step that issues a claim code.

### S7. MIGRATION-LIKE CHANGE plus TEST TRAFFIC (needs a separate yes and your numbers; **not done**)
**What changes:** the layered order and quote limits are installed on staging (replaces five functions, adds one, no table
change), then a test script sends requests with spoofed headers to staging to try to get round them. **Data changes?** Only
temporary counter rows. **Expected result:** see `RATE_LIMITS.md`. **Rollback:** replay the saved function definitions.
**Risks:** a wrong limit could block real customers of the staging shop; the test traffic itself counts against the limits.
