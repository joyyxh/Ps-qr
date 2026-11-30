# Recommended implementation order, and the decisions only you can make

Everything here is a plan. No migration file was added, nothing was applied or deployed, no connected environment was touched.
Migration numbers below are proposed labels (0026 stays the unapproved rate-limit proposal).

## Retired versus missing

| | What | Status |
|---|---|---|
| **Retired registration functionality** | 0014 `create_shop_confirmed_email` and the email-code registration screens | Retired permanently (username-only direction). Not rebuilt. Nothing depends on it (`CHAIN_A_IMPACT.md` section 5) |
| **Missing product functionality** | 0012 print eligibility; 0013 owner acceptance, refund before cancellation, cash-timing removal; 0011 paper sizes and surcharges | Not delivered anywhere. Three separate plans |

## Order

1. **0012 print eligibility** (`PLAN_0012_PRINT_ELIGIBILITY.md`). First, because it is a safety fix: a refunded order can be printed today. It is the smallest change, fully proven locally, and has no dependency on the others.
2. **0013 order workflow** (`PLAN_0013_...md`). Second: rules on the same order/payment path; builds on 0012's "refunded is not printable" so refund-before-cancel and job cancellation are tested together. Needs the app change to ship between its two database steps.
3. **0011 paper sizes** (`PLAN_0011_...md`). Last: the only plan that adds tables, touches pricing and needs your product choices; it replaces functions 0012 also replaces, so build it on top of 0012.
Independent of all three and still gated: the staging steps S1 to S7, the rate limits, the Windows tests.

## Genuine blockers needing your decision

| # | Decision | Blocks | Default I would use if you say "your call" |
|---|---|---|---|
| D1 | A job already `printing` when a refund is recorded cannot be recalled. Notice only, or also forbid refunding an order whose job is printing? | 0012 final wording | Notice only |
| D2 | Is an order marked ready/completed still allowed to print a waiting job? | 0012 rule | No (cancel the waiting job) |
| D3 to D5 | 0013: UPI pending after acceptance; unpaid reject stays; remove cash timing at all? | 0013 | Keep D3 and D4 as today; D5 needs you |
| D6 to D8 | 0011: which sizes and surcharge units; extra charges wanted; refuse unsupported size at checkout | 0011 | none: product choice |
| A | Approval to turn plans into real migration files on this branch (still not applied to any database) | all three | n/a |

Not blockers: the rate-limit proposal stays unapproved (`RATE_LIMITS.md`); S1 to S7 stay unapproved.

## Things deliberately not done
No staging or production migration, no function deployment, no seeded owner or claim code, no S7 traffic, no dashboard change, no data change, no main push, no merge, no release, no shop cap. PR #3 stays open, draft, unmerged.
