# 0027 print eligibility: the five assumptions that need your decision

> **STATUS 2026-12-08: 0027 is written and tested locally (43 checks) but NOT applied anywhere.** The rule it enforces
> (the print agent never claims or prints a refunded or otherwise ineligible order) is your requirement. The five points below are
> **my implementation assumptions, not your decisions.** Nothing irreversible is decided: each can be changed before 0027 is approved,
> and 0027 can be rolled back with `supabase/deploy/full_chain/rollback_0027.sql`.

The single rule: an order is printable only while `status in ('approved','printing')` **and** `payment_status = 'paid'`.

| # | The implementation assumes | Why it matters | If the assumption is wrong | Recommended default | Change needed |
|---|---|---|---|---|---|
| **D1** | A refund is **allowed** while a job is already `printing`. The job is left alone (it may already be on paper) and the owner app shows a notice | A job handed to the printer cannot be recalled. Blocking the refund would trap an owner who must refund | If you want refunds blocked while printing: an owner with a stuck printing job cannot refund until it clears. If you want the job forcibly stopped: not possible once the printer has it | Keep: allow refund, warn owner. Queued and claimed jobs are always cancelled | None to keep. To block refunds while printing: code change in `set_order_payment` plus an owner message and tests. **Owner decision** |
| **D2** | `ready` and `completed` orders are **not printable**; waiting jobs for them are cancelled | Stops a finished order printing late. But it also stops a **reprint** of a completed paid order (lost or damaged paper) | If owners need reprints: the "send to printer" action is refused for finished orders, owners must work around it | Keep for the pilot; add an explicit owner "reprint" action later if owners ask | None to keep. For reprints: change the rule (`order_is_printable`) or add a separate audited reprint path. **Owner decision** |
| **D3** | UPI/online payment **pending** is not printable until the owner records it as paid (unchanged from 0018 auto-print) | Prevents printing before money is confirmed | If owners trust UPI promises and want to print while pending: they cannot, orders wait for the owner's tap | Keep | None to keep. **Owner decision** to relax |
| **D4** | **Unpaid** orders are not printable (unchanged) | Same as D3 for orders with no payment recorded | Shops that print first and settle later cannot auto-print | Keep, but see D5 | None to keep. **Owner decision** |
| **D5** | **Cash timing unchanged**: a cash order becomes printable when the owner records it as paid, not at placement or at pickup | Pay-at-pickup shops record cash *after* printing in real life. Under this rule their orders wait unprinted until the owner taps "paid" | If many pilot shops collect cash at the counter after printing: auto-print will not fire for their orders, which will look like the app is broken | **Ask the 30 pilot shops how they take cash.** Default: keep, and tell owners to record cash when the customer commits | None to keep. For "print then collect cash": a code change (a per-shop or per-order cash-on-pickup allowance in the rule), tests and a new approval. **Owner decision, highest practical impact** |

## What I need from you
Reply with D1 to D5 as **keep** or **change (how)**. Until then 0027 stays unapplied and out of every approval. The safest unanswered state is "keep all five", which is what the tests cover.
Evidence: `supabase/tests/print_safety/run_print_safety.sh` (43 checks with real second sessions: refund races, lease expiry, agent revoke, lock order). Approval package: `supabase/deploy/approval/0027_print_eligibility_APPROVAL.md`.
