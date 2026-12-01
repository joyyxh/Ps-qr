# Recommended implementation order, and the decisions only you can make

Everything here is a plan. No migration file was added, nothing was applied or deployed, no connected environment was touched.
Migration numbers below are proposed labels (0026 stays the unapproved rate-limit proposal).

## Retired versus missing

| | What | Status |
|---|---|---|
| **Retired registration functionality** | 0014 `create_shop_confirmed_email` and the email-code registration screens | Retired permanently (username-only direction). Not rebuilt. Nothing depends on it (`CHAIN_A_IMPACT.md` section 5) |
| **Missing product functionality** | 0012 print eligibility; 0013 owner acceptance, refund before cancellation, cash-timing removal; 0011 paper sizes and surcharges | Not delivered anywhere. Three separate plans |

## Order

1. **0012 print eligibility** (`PLAN_0012_PRINT_ELIGIBILITY.md`). **Implemented on the branch as `0027_print_eligibility.sql`, applied nowhere.** First, because it is a safety fix: a refunded order can be printed today. It has no dependency on the others.
2. **0013 order workflow** (`PLAN_0013_...md`). Second: rules on the same order/payment path; builds on 0012's "refunded is not printable" so refund-before-cancel and job cancellation are tested together. Needs the app change to ship between its two database steps.
3. **0011 paper sizes** (`PLAN_0011_...md`). Last: the only plan that adds tables, touches pricing and needs your product choices; it replaces functions 0012 also replaces, so build it on top of 0012.
Independent of all three and still gated: the staging steps S1 to S7, the rate limits, the Windows tests.

## Genuine blockers needing your decision

| # | Decision | Blocks | Default I would use if you say "your call" |
|---|---|---|---|
| D1 | A job already `printing` when a refund is recorded cannot be recalled. Notice only, or also forbid refunding an order whose job is printing? | built as notice only (an assumption, not your decision) | Notice only |
| D2 | Is an order marked ready/completed still allowed to print a waiting job? | built as: not printable, waiting job cancelled (assumption) | No |
| D3 to D5 | 0013: UPI pending after acceptance; unpaid reject stays; remove cash timing at all? | 0013 | Keep D3 and D4 as today; D5 needs you |
| D6 to D8 | 0011: which sizes and surcharge units; extra charges wanted; refuse unsupported size at checkout | 0011 | none: product choice |
| A | 0027 is a migration file on the branch. Approval to apply it to staging (and later production) is separate and not given | 0012 rollout | n/a |
| B | `upload-file` has the same forwarded-address flaw as print-agent; change it, and how? | customer upload limits | leave as is until decided |

Not blockers: the rate-limit proposal stays unapproved (`RATE_LIMITS.md`); S1 to S7 stay unapproved.

## Things deliberately not done
No staging or production migration, no function deployment, no seeded owner or claim code, no S7 traffic, no dashboard change, no data change, no main push, no merge, no release, no shop cap. PR #3 stays open, draft, unmerged.

## Dependency map (which feature touches which object)

Current definer of each shared function on this branch: `place_order`/`_place_order_core` 0020; `quote_order` 0001; `_price_order_items` 0004; `set_order_payment` **0027** (before: 0006); `guard_order_changes` 0001; `approve_order_for_print` 0018; `_queue_order_for_print` **0027** (before: 0018).

| Object | 0012 (0027) | 0013 | 0011 | 0026 (unapproved rate limits) |
|---|---|---|---|---|
| `set_order_payment` | replaces (row lock) | replaces (needs accepted order) **on top of 0027** | no | no |
| `guard_order_changes` | no | replaces (paid cannot be cancelled/rejected) | no | no |
| `_queue_order_for_print` | replaces (guard, lock) | no | replaces (`paper` from the item) **on top of 0027** | no |
| `agent_claim_next_job`, `agent_mark_printing`, `retry_print_job`, `recover_expired_print_jobs`, `revoke_print_agent` | replaces | no | no | no |
| `place_order`/`_place_order_core`, `quote_order`, `_price_order_items` | no | no (payment choice already at creation) | replaces (surcharges) | replaces `place_order`/`quote_order` wrappers: merge with 0011 |
| `shops.cash_payment_timing` | no | keep in 0028, drop in a later step only if D5 says so | no | no |
| Tables | `print_jobs` status check | none | new tables and columns | `rate_limits` use |
| `web/src/logic.js`, `owner.js` | done | payment/cancel buttons, shop form | services and order detail | no |
| `web/src/app.js`, `api.js` | no | timing sentence, confirmation text | paper selector, quote | no |
| Edge functions | `print-agent` (trust fix, done) | no | none expected | `print-agent`, `upload-file` limits |
| Agent | tests only | no | paper mapping | no |
| Existing suites to change | none (all pass with 0027) | stage5, 6, 8, 9 fixtures (order accepted before payment) | stage5, 6, 8, 9 | stage12 |

Build order consequence: 0027, then 0028 (0013) on its `set_order_payment`, then 0029 (0011) on 0027's `_queue_order_for_print`. Each is rehearsed in `rehearse_chain.sh` as its own step with its own rollback.
