# Anonymous order-abuse protection: design, tests, monitoring, rollback

> **STATUS 2026-12-08: PROPOSAL ONLY. Not applied, not deployed, not active anywhere.** Nothing below changes behaviour until
> you approve the exact numbers (section 4) and each hosted step separately. Source: `supabase/proposals/0026_order_flood_protection_PROPOSAL.sql`.
> **Recommended form: the shop-only variant** `supabase/proposals/0026_shop_only_PROPOSAL.sql` (per-shop caps only, `request_client_key` and `track_order` untouched, no forwarded header trusted; tests FL16-FL22). The full proposal below, with the per-address layer, stays **off** until the staging probe proves the address assumption. Plain-language summary and the decision sheet: `docs/OWNER_DECISIONS.md` section C.
> Rollback: `supabase/proposals/rollback_0026_PROPOSAL.sql`. Tests: `supabase/tests/flood/run_flood.sh` (15 checks, PG16 local and PG17 CI).

## 1. The order flow and where it can be abused

A customer needs no account. The path is: `upload-file` (edge function, anonymous) stores a file and returns `file_id`;
`quote_order` (anonymous RPC) prices items; `place_order` (anonymous RPC) creates the order and one row per item; the owner is notified.

| Path | Today | Abuse | Damage |
|---|---|---|---|
| `place_order` | **no limit** (the gap) | Script posts orders for one shop | Junk orders and owner notifications; legitimate orders buried |
| `quote_order` | no limit | Script loops quotes | Database time only; no rows written |
| `upload-file` | 30 files per address per 10 minutes (fixed in this branch to trust only the platform-appended address; not deployed) | Many addresses upload junk | Storage use. **Every order needs an uploaded file, so uploads are the natural ceiling on junk orders** |
| `track_order` | 30 per address per minute on staging, none on production | Guess tracking codes | The code is the real protection |

Cheap failures are already free: a `place_order` with bad items raises an error and the whole call (including its counter increment)
rolls back, so only attempts that pass validation count. I observed this while building the tests; it is noted in `run_flood.sh` but not asserted by a check.

## 2. Layered, server-enforced design

All counters live in the database (`rate_limits`, atomic upsert in `consume_rate_limit`). Nothing is enforced in the browser.

1. **Per shop** (`order-shop:<shop id>`): the hard cap. The key is the shop the caller names; the caller cannot change it. Unknown
   shop names create no counter row, so guessing names cannot grow the table.
2. **Per address** (`order:<address key>`): slows one source that targets many shops. Checked **first**, so an address already
   refused does not use up the shop's allowance (tested: FL6).
3. **`quote_order`**: the same two layers with larger numbers; the function becomes volatile so it can count.

Refusal is SQLSTATE `54000` with a plain message. The counter stops at the limit and does not keep growing under attack (FL3).

### Forwarded headers cannot bypass the limit (design and proof status)
The first `X-Forwarded-For` entry is client-written. The proposal keys on the **last** entry, the one the platform appends.
Tests prove: 15 parallel attempts with 15 different first entries and the same last entry get exactly the address limit (FL4/FL5).
**Not proven on the hosted platform**: that the last entry is the real client rather than a shared proxy hop. If it were shared, every
customer would share one address bucket. That is why the per-address layer needs the **staging identity probe** (STAGING_READINESS_PACKAGE, section 8)
and why the per-shop layer alone is a safe fallback. Note the same helper (`request_client_key`) also keys `track_order`; a shared hop would throttle
tracking for everyone, which is also checked by the probe. `upload-file` uses the same last-entry rule in code (`uploadClientKey`), also unproven until the probe.

## 3. Residual risks (honest list)
- A flood from several addresses can use up one shop's hourly allowance and block that shop's new customers for up to an hour. Existing orders, owner screens and tracking are unaffected. This is the price of a hard cap.
- Fixed windows allow a burst at a window boundary (up to twice the limit across two adjacent windows).
- There is **no per-shop upload limit**. An attacker with many addresses can still store junk files. Recommended follow-up (needs your approval, a code change, not built): optional per-shop upload limit in `upload-file`, off unless a setting is present.
- Limits protect the shop, not the platform's total capacity; platform-level protection is a hosting setting outside this branch.

## 4. Proposed initial limits (NOT approved)

| Layer | Proposed | Effect on legitimate customers |
|---|---|---|
| `place_order` per address | 60 / hour | One customer: none. A whole shop's Wi-Fi sharing one address: needs more than one order a minute for an hour to be affected. Most likely layer to hurt; 120 is a low-cost alternative |
| `place_order` per shop | 200 / hour | More than 3 order attempts a minute for an hour. Hard cap |
| `quote_order` per address | 120 / minute | A customer tuning options makes a handful per minute |
| `quote_order` per shop | 600 / minute | Far above real use |

**Decision needed from you:** approve or change these four numbers, and confirm you want the per-address layer shipped before the probe (recommended: ship per-shop only, add the per-address layer after the probe passes).

## 5. Tests (all automated, no hosted database)
`supabase/tests/flood/run_flood.sh`, real parallel sessions on a throwaway database, small test limits:
FL1/FL2 exactly the shop limit passes under 25 simultaneous attempts from 25 addresses; FL3 counter bounded; FL4/FL5 spoofed first entries buy nothing;
FL6 refused address attempts do not consume the shop counter; FL7 a different address is unaffected; FL8 quote limit under 20 simultaneous quotes;
FL9 unknown shop names add no counter; FL10 documented numbers still match the proposal; FL11 to FL15 rollback restores the exact pre-0026 schema
(pg_dump digest), the proposal re-applies to the identical state, rollback is repeatable. The full `place_order` path with real fixtures is `supabase/tests/stage12_flood_tests.sql`.

## 6. Monitoring (read-only; run in the SQL editor with an owner-level role, never from the app)
```sql
-- shops currently at or near the shop limit (200 per hour proposed)
select key, hits, window_start from public.rate_limits where key like 'order-shop:%' and hits >= 150 order by hits desc;
-- number of busy address buckets
select count(*) filter (where hits >= 60) as at_limit, count(*) as buckets from public.rate_limits where key like 'order:%' and window_start > now() - interval '1 hour';
-- is the table growing without bound (purge_old_rate_limits removes rows older than a day)
select count(*), min(window_start) from public.rate_limits;
```
Also watch Supabase API logs for SQLSTATE 54000 responses on `place_order`/`quote_order`, and customer reports of the "very high number of requests" message.
Alert threshold suggestion: any shop at its limit twice in a day, or `at_limit` address buckets above 5.
`purge_old_rate_limits()` runs only inside the `cleanup-files` job, which is **deliberately switched off** (retention decision pending, `docs/OWNER_DECISIONS.md` E2), so old counters are not purged. With the shop-only variant the number of counters stays small (one per shop per limit), so this is not urgent; with the per-address layer the table would also grow by one row per visitor per window.

## 7. Rollback
Immediate, data-safe: run `supabase/proposals/rollback_0026_PROPOSAL.sql` (restores the four functions exactly as captured from the hosted chain through 0025 and drops `_flood_guard`).
It touches no order, shop or counter data. Leftover `rate_limits` rows are harmless and are purged after a day. Tested exact-restore on PG16 and PG17. Do not run it anywhere without approval.
Faster emergency option without a deploy: none in this design; that is a reason to approve with initial values you are comfortable with.
