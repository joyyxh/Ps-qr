# Phase 3 — customer, upload and order security review (final pilot)

Status: reviewed against the code and tests on the feature branch. Nothing here is deployed. Rate-limit **numbers** remain
unapproved proposals (see `docs/RATE_LIMITS.md`); this phase changed no limit value.

## Change made in this phase
`upload-file` no longer trusts the first (client-written) `X-Forwarded-For` entry or `CF-Connecting-IP`. The anonymous upload counter is
keyed by `uploadClientKey()` (`supabase/functions/upload-file/checks.js`): only the **last** `X-Forwarded-For` entry (the one the platform
appends) counts; `CF-Connecting-IP` and `X-Real-IP` are ignored; junk or a missing header shares the single key `unknown`. The existing
limit (30 uploads per 10 minutes per key) is unchanged. Tests: `supabase/tests/upload_checks.test.js` (spoof prepends, ignored headers,
junk values, IPv6).
**Not deployed.** Before the function is deployed, the same staging probe that proves `place_order` (`rate-limit-identity-probe.yml`
pattern) must show that real traffic never lands on the `unknown` key and that a prepended address does not give a fresh allowance.
If the gateway appends more than one proxy hop, the last entry could be a shared proxy and would throttle every customer together:
that is the one assumption the probe must disprove before approval. Owner decision: deploy `upload-file` only after that probe.

## Checklist with evidence
| Item | Status | Evidence |
|---|---|---|
| Malformed upload (wrong bytes, zip, empty) | Refused before storing | `checkBytes`; `upload_checks.test.js` (type from bytes, empty, zip) |
| Oversized upload | Refused at 10 MB, reading stops early | `readBodyLimited` + `content-length` precheck; tests |
| Interrupted upload | Read error → nothing stored, nothing inserted | new test "interrupted by the connection"; `storeObject` runs only after the full body is read and validated |
| Orphaned storage object | Object removed if the row insert fails; objects of expired/unattached files removed by `cleanup-files` | `index.ts` catch → `removeObject`; `stage4_files_tests.sql` (23). `cleanup-files` is **not scheduled on production** (owner action) |
| Page count tampering | Server counts PDF pages; price uses the stored count, injected counts ignored | stage1 T04, T08 |
| Server-calculated pricing | Client prices/totals ignored; price snapshot immutable | stage1 T01–T05, T17, T18 |
| Customer cannot set payment status or authorise printing | Payment set only by owner/UPI RPCs; printing needs approved + paid (0027) | stage5, stage8, stage9, stage10; print-safety 43 checks |
| Tracking-token security | 8 unambiguous characters, case-insensitive, unknown code returns nothing, no customer note leaked, per-connection limit (unchanged) | stage1 T25–T27; stage11 H04 |
| Customer isolation | Anonymous cannot read `orders`/`order_items`; tracking returns only the one order | stage1 T10, T11 |
| Tenant isolation | Owner cannot read or change another shop's orders, items, services, memberships, files | stage1 T12–T21; stage3 (30) |
| Cross-shop file use | A file from shop A cannot be attached to shop B's order | stage1 T09b |
| Anonymous order flood (`place_order`) | **Gap remains until the proposal is approved.** Today only `track_order` is limited. Proposal 0026 (per-shop 200/h, per-address 60/h, quotes) is written, tested (stage12, 17 checks; plus 15 parallel-session, header-spoofing and rollback checks in `supabase/tests/flood/run_flood.sh`, PG16 and PG17) and **not applied**; design, monitoring and rollback in `docs/ORDER_ABUSE_PROTECTION.md` | `docs/RATE_LIMITS.md`, `supabase/proposals/0026_*` |
| Per-shop upload limit | **Not present** (per address only). Recommended follow-up, needs approval, not built | `docs/ORDER_ABUSE_PROTECTION.md` section 3 |
| Upload and order limits together | Upload: 30 per 10 min per address (existing). Order: proposal only. Together an attacker is bounded per address on uploads but not yet bounded per shop on orders | `docs/RATE_LIMITS.md` |
| Platform-wide shop creation | Capped at 30 by 0028 | Phase 2 |

## Owner decision needed (kept separate, nothing activated)
1. Approve, change, or reject the 0026 numbers (per-shop 200/h; per-address 60/h or 120/h or none; quote 120/min per address, 600/min per shop). Recommendation: ship the per-shop layer; ship the per-address layer only if the staging probe proves the identity and the owner accepts the shared-Wi-Fi effect.
2. Approve a staging probe for the `upload-file` identity before that function is deployed.
3. `cleanup-files` stays **off** by design until a retention policy is approved (legal item 9); do not add its secrets. Decision E2 in `docs/OWNER_DECISIONS.md`.
