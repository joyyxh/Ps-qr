# Proposed layered limits: purpose, impact, and what stays unapplied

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
