# Chain A: impact of dropping it (assessment only; nothing reconstructed, nothing applied)

Chain A is the unpushed local commit `37e4623` (migrations 0011 to 0014 plus owner and customer screens). Only the four
migration files and the commit message were recovered (`STAGE7_CHAIN_A_RECOVERY.md`); the app files were not. Historical
documents that mention Chain A are left as they were.

## 1. Short answer

**Dropping Chain A harms no existing production account, shop, order or recovery path.** Verified read-only on 2026-11-29:
production's schema equals migrations 0001 to 0009 exactly (same seven roll-up hashes as a local 0001 to 0009 build), it has
none of Chain A's tables (`shop_paper_sizes`, `shop_extra_charges`, `order_charges`: 0 found), and its data is unchanged:
9 auth accounts, 4 shops, 4 memberships, 7 orders (6 pending, 1 approved, none paid), 6 accounts with no shop.

**But Chain A was not only email registration, so dropping it is a product decision, not just an authentication one.** Three of its
four migrations are separate features that do not exist anywhere else on this branch.

## 2. What each Chain A migration did, and what dropping it means

| File | What it did | Replaced by username accounts? | Consequence of dropping |
|---|---|---|---|
| 0014 `create_shop_confirmed_email`, plus the email-code registration screens | Only an owner with a confirmed email can create a shop | **Yes.** Owners are now created only by the `owner-auth` function with a username; the database guard (0021/0022) refuses any other new account | None. Nothing needed |
| 0011 `service_options` | Paper sizes (A4, A3, Letter) with per-size surcharges, extra charges per order or item, server-side pricing, refuse a size a shop's printers cannot print, pass paper size to the print job | **No** | **Feature not delivered.** Shops can only sell the services and prices they have today. The print agent sends fixed A4 settings. If you want paper sizes, it must be designed fresh |
| 0012 `print_eligibility` | A refunded, cancelled or rejected order's queued print jobs are cancelled and cannot be claimed | **No** | **Safety gap remains.** By code reading (not executed): `agent_claim_next_job` (0010, unchanged by 0018 to 0020) checks only that the job is queued, not the order's payment or status, and nothing cancels queued jobs when an order is refunded. A refund after "Send to printer" and before the agent claims the job can still print. Production has no print tables yet, so no live order is affected today |
| 0013 `order_workflow` | Payment only after the owner accepts; a paid order cannot be cancelled until refunded; cash timing removed | **No** | Today's flow stays as it is on this branch (the app still uses `cash_payment_timing`). The "refund before cancel" rule does not exist |

Chain A's `0013` also revokes the shop `cash_payment_timing` column update that the current app still writes, so applying it
alone would break the owner's shop-settings save (as already recorded). That is one more reason it must not be applied on its own.

## 3. Recovery paths

Chain A's registration used an emailed one-time code. Built-in Supabase email only reaches team addresses (known since
2026-11-19, no domain or custom mail yet), so it could not serve owners outside the team. Recovery today is username plus
recovery codes (`owner-auth`), and for the three legacy owners the verified claim process (`CLAIM_RUNBOOK.md`). No recovery path
uses any Chain A object.

## 4. Options (your decision; none is started)

1. **Drop Chain A permanently** (recommended for 0014 and the registration screens). Add nothing.
2. **Drop it, and open separate, newly written work** for the two features you still want, each with its own design, tests and
   approval: (a) print eligibility, which I recommend treating as a safety fix before any real printing is relied on; (b) paper
   sizes and surcharges, if the shops need them. Chain A's recovered text can be read as a requirements reference only.
3. **Supply `37e4623`** and I will assess integration (still not applying anything).

Whichever you choose, the staging steps S1 to S7 and the production package do not change: none touches or needs 0011 to 0014.
Dropping is recorded by adding this file; no historical document is edited and no migration number is reused or renumbered.
