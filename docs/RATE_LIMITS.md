# Proposed layered limits: purpose, impact, and what stays unapplied

> **STATUS 2026-11-30: NOT APPROVED, NOT APPLIED, NOT DEPLOYED.** Every number in this document (per-shop 200 per hour, per-address 60 per hour,
> quote 120 per address per minute and 600 per shop per minute) is an **unapproved proposal**. The per-address limit in
> particular waits for the three open verifications at the end of this document. Existing limits (for example `track_order` 30
> per minute) are already in the database and are not part of this proposal.


**Nothing here is applied, and nothing will be until staging step S7 proves the per-address layer cannot be bypassed through
a client-controlled header or identifier.** If it cannot be proven, that layer is dropped and only the per-shop layer ships.
Source: `supabase/proposals/0026_order_flood_protection_PROPOSAL.sql`. All numbers are proposals for you to change.

All counters are fixed windows. They count **attempts** that reach the function, and a refused attempt stays counted until the
window ends, so a flood does not keep extending its own block. A normal customer places one order, so one attempt.

| Layer | Limit (proposed) | Purpose | Expected effect on legitimate use | Bypassable by a client? |
|---|---|---|---|---|
| Per shop, `place_order` | 200 attempts per shop per hour | Cap the damage one flood can do to one shop (junk orders, files, owner notifications) | A print shop would need more than three order attempts a minute for an hour to hit it. If a flood does hit it, that shop's new customers wait up to an hour: the trade-off for guaranteeing no unlimited junk. The shop's existing orders, owner screens and order tracking are untouched | **No.** The key is the shop, which the caller cannot change (a wrong slug just fails) |
| Per address, `place_order` | 60 attempts per address per hour | Stop one source flooding many shops; slow a script | One customer: no effect. Many customers behind one address (a shop's own Wi-Fi, a campus network, carrier NAT) share the 60. A shop on its own Wi-Fi taking more than one order a minute for an hour could hit it. **This is the layer most likely to hurt legitimate customers**, so raising it (for example 120) costs little because the per-shop layer is the hard cap | **Not proven.** Today's key trusts the first `X-Forwarded-For` entry, which the caller sets (probe: 0 of 40 refused with a spoofed header). The proposal uses the entry the platform adds. S7 proves it |
| Per address, `quote_order` | 120 per address per minute | Quotes are cheap but unlimited reads cost database time | A customer changing copies and page ranges makes a handful per minute; ten people on one network stay well under | Same status as the per-address layer |
| Per shop, `quote_order` | 600 per shop per minute | Hard cap on quote load for one shop | Far above real use | No |
| Existing, `track_order` | 30 per address per minute (staging only; production has none) | Stop tracking-code guessing | A customer refreshing their status stays under it | Same weakness as above until S7; the tracking code itself is the real protection |

## Protections for legitimate ordering built into the design

- Only the order and quote functions are limited. Browsing a shop, the owner app, sign-in and the print agent are not.
- The shop limit is per shop, so one shop's flood never blocks another shop.
- A refusal returns a clear message ("This shop is receiving a very high number of requests. Try again shortly."), not a silent failure.
- Orders already placed, and their payment and print flow, are never affected.

## What S7 must show before any of this goes further (pass criteria)

1. Callers sending their own `X-Forwarded-For` or `CF-Connecting-IP` are refused at the same point as a plain caller (the probe now has cases for both).
2. The `shared-edge` job (two runners, same minute) shows 0 refused while under the limit.
3. A normal customer order and quote still succeed on staging.
4. After the probe, no counter row uses an "unknown client" key. `request_client_key()` returns `client:unknown` when no forwarding header is present; if real traffic lands there, all customers would share one limit and the proof fails.
5. Old counters are removed. `purge_old_rate_limits()` (0010) deletes rows older than a day and is called by the `cleanup-files` function, which is **not yet scheduled on production**. Until it is (an engineering item that needs your go-ahead), counter rows accumulate slowly; they are small and cannot block anyone.

Decisions for you: the five numbers above (accept or give yours), and whether to ship the per-address layer at all if S7 passes.

## Local demonstration of the bypass and of the fix (no staging, no production)

`supabase/proposals/demo_bypass_local.sql`, run on a scratch local database with the proposal applied; `request.headers` was
set by hand to imitate what the gateway passes. **It shows what the code does with a given header. It does not show what the
real gateway sends: only S7 on staging proves that.**

| Case | Today's limiter (0010) | Proposed (0026) |
|---|---|---|
| Same real address, caller writes `1.1.1.1` then `2.2.2.2` on the left of `X-Forwarded-For` | **Two different keys**, so a caller starts a fresh allowance each time (this is the bypass the staging probe found) | **One key** (the right-most entry, added by the platform) |
| Caller also spoofs `CF-Connecting-IP` and `X-Real-IP` | not the issue today (probe: only `X-Forwarded-For` and `CF-Connecting-IP` worked) | Ignored; same key |
| 70 attempts from one real address, fake left entry changed every time | not limited | allowed 60, refused 10 |
| 250 attempts from 250 different real addresses against one shop | not limited | per-shop cap: allowed 200, refused 50 (no header trick can avoid it) |
| No forwarding header at all | one shared key | one shared key `client:unknown` (S7 must show real traffic never lands here) |

The bypass is closed only if the platform really appends the caller's address as the right-most entry and the caller cannot
remove it. That is the single assumption S7 tests on staging.

## Shared Wi-Fi: what a limit of 60 per address per hour does to real customers

Everyone behind one router or carrier address shares one allowance. Local demonstration (one address, one attempt per customer):

| Situation | Limit 60 | Limit 120 |
|---|---|---|
| 90 customers order through one shop's Wi-Fi in an hour | first 60 allowed, **30 refused** | all 90 allowed |
| Ordinary use: a few orders an hour from one network | no effect | no effect |

So 60 would hurt a busy shop whose customers order on the shop's own Wi-Fi (more than one order a minute for an hour), and a
campus or office network would hit it sooner. The per-shop cap of 200 is the guard that cannot be bypassed, so the per-address
layer adds little extra protection against a flood aimed at one shop and mainly slows a source hitting many shops. Options for
you, none chosen: (a) 60 as proposed; (b) 120 or higher; (c) drop the per-address layer and keep only the per-shop layer.
**The numbers are not accepted until you review this.**

## Open verifications before the per-address limit can be considered (added 2026-11-30)

1. **Shared Wi-Fi.** One address can be a whole shop or campus. The local arithmetic (limit 60: 30 of 90 customers refused; limit 120: none) is a model, not a measurement. It needs real order-per-address numbers from the shops before any figure is chosen.
2. **Trusted gateway behaviour.** The proposal keys on the right-most `X-Forwarded-For` entry, which is only right if the platform gateway appends the real client address last. That can only be proven by the S7 probe on staging (unapproved). The workflow `rate-limit-identity-probe.yml` shows the shape, not the live gateway.
3. **Other places that trust the header.** `print-agent` took the **first** `X-Forwarded-For` entry for two per-address limits, which a caller could rotate. **Fixed in code on 2026-12-01 (not deployed):** it now reads no forwarded header; the per-address layers are gone, the per-token limit (240 per minute) and one shared pairing counter (10 per 10 minutes) remain with unchanged numbers. See `PLAN_0012_PRINT_ELIGIBILITY.md`. `supabase/functions/upload-file/index.ts` had the same first-entry flaw. **Fixed in code on 2026-12-06 (not deployed):** the upload counter now keys on the last `X-Forwarded-For` entry only (`uploadClientKey()`), ignoring `CF-Connecting-IP` and `X-Real-IP`; the limit (30 per 10 minutes) is unchanged. It still needs the staging identity probe before deployment. See `PHASE3_SECURITY_REVIEW.md`.
