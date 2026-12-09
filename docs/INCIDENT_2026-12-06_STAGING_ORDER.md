# Incident record: one test order created on staging by a push-triggered workflow

**Status: read-only investigation finished on 2026-12-08. NOTHING has been deleted, cancelled, modified or archived.
Cleanup waits for your explicit approval (decision E1 in `docs/OWNER_DECISIONS.md`).**

## What happened
My commit `0a56a2a` (2026-12-06) changed a file under `web/`. The workflow `staging-owner-smoke` was then set to start on any push touching
`web/**`, so GitHub started it (run [47604707891](https://github.com/joyyxh/Ps-qr/actions/runs/47604707891), push, 2026-12-06 03:43 UTC, success).
Its customer part uploaded a test PDF to the staging QA shop and placed a cash order. I did not intend that and did not notice it at the time.
The owner-dashboard part of that run was skipped (no owner credentials are set in the repository secrets), so **no owner account was created or signed in**.
Fixed on 2026-12-08 / 2026-12-09: `staging-owner-smoke`, `owner-auth-staging` and `rate-limit-identity-probe` now start only by hand, and a unit test
(`web/tests/workflow-safety.test.js`) fails if any of them (or `cleanup-files`) gets a push trigger again.

## The order (read-only SELECTs on staging project `nbzojqlqkrydcjtogwrb`, 2026-12-08)
| Field | Value |
|---|---|
| Order ID | `279cbb25-1e71-4a66-ac62-8de61c77f92b` |
| Tracking code | `B5K2NUMX` (also printed in the run log) |
| Shop | QA Print One, slug `qa-print-one`, id `c147da8d-1f4f-4908-803c-fe27465d850b`, open, 1 member |
| Created | 2026-12-06 03:44:25 UTC (09:14 IST) |
| Status | `pending` (never approved, rejected, cancelled, refunded or completed; all those timestamps empty) |
| Payment | `pay_at_counter`, customer chose `cash`, `payment_status = unpaid`, no payment reference, nothing verified |
| Amount | 300 paise (Rs 3.00), 1 item (one A4 page) |

## Side effects found
- **Printing: none.** 0 print jobs. The auto-print trigger only fires when an order is approved *and* paid; this order is neither.
- **Notifications: none exist to send.** The schema has no notification, push or email table; the shop owner would see it only by opening the QA shop's pending list.
- **Other records created, all read-only confirmed:** 1 `order_items` row; 1 `order_events` row (id 52, kind `created`); 1 `customer_files` row `61faefc0-0c71-430c-9f5b-d78b6a7e98f6`
  (PDF, 483 bytes, 1 page, expired 2026-12-07 03:44 UTC, `storage_deleted_at` still empty) and its private storage object (the file-cleanup job has never run, so it is still stored).
  Probably also a few short-lived rate-limit counter rows (not checked).
- **Not created:** owners, shops, memberships, claim codes, payments, refunds.
- **Context:** the QA shop holds 20 orders in total, on 11 different days (2026-11-20 to 2026-12-06). This workflow has run before on other days, so this is
  one of several smoke-test orders. I did not attribute the other 19 individually.

## Exact consequences of each option
| Option | What changes | What is lost or risked |
|---|---|---|
| **Leave it** | Nothing | The QA owner sees one Rs 3 pending test order among the others. No money, no printing, no customer data (a one-page test PDF). The file object stays until a cleanup is run |
| **Cancel it** (as the QA owner, in the app, or the equivalent owner action) | Status becomes cancelled with a time and reason; a `status` event is added; history is kept; the PDF object stays | Needs the QA owner's sign-in or an approved admin action (I have neither); cancellation is a normal one-way state change. Adds a row, removes none |
| **Delete it** (admin SQL) | Removes the order, its item, its print jobs (none) and, in this order: event 52 first (the foreign key from events to orders is `ON DELETE RESTRICT`, so the order cannot go first), then the order, then the file row (blocked by the item until the item is gone), plus the storage object through the storage API (SQL cannot remove it). QA shop order count 20 to 19; the tracking code stops working | The only audit trail of this incident in the database disappears (this document and the run log remain); a multi-step hand-run delete on a shared staging database; a mistake could touch other orders |
| **Archive it** | **Not available**: the app has no archive state | n/a |

## Recommended cleanup
**Do nothing destructive.** It is a Rs 3, unpaid, never-printed test order on the QA shop that already holds 19 other test orders. If you want the QA list tidy, **cancel it as the QA owner**
(auditable, keeps the history, touches nothing else). Prefer one approved cleanup script later that removes *all* QA test orders and their files together, rather than deleting this one by hand.
Whatever you choose, the file object will only go when a file cleanup is run (see decision E2).
