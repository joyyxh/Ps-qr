# Decisions for the owner (recommended default, consequences)

Nothing below has been chosen or applied. Each item says what happens if you accept the default and what changes if you don't.

## 1. Order flood protection (replaces "60 per connection")
**Finding.** I did not implement a per-connection limit because a connection cannot be identified reliably. On staging
(probe run 46146012770) a caller who sent their own `X-Forwarded-For` or `CF-Connecting-IP` header got 0 of 40 requests
refused, against 10 of 40 for a plain caller. The existing limiter in 0010 (`track_order`, staging only) has the same flaw, and
production has no limiter at all. A customer is anonymous: there is no account, so the server has nothing a client cannot change except
the shop being ordered from, and the address added by the platform's own proxy.

**Recommended design** (`supabase/proposals/0026_order_flood_protection_PROPOSAL.sql`, tested by the base harness, not applied, not in any approval package):
- Layer 1, per shop, cannot be bypassed: at most N order attempts per shop per hour. Worst case a flood fills this and customers of that one shop wait, but it cannot create unlimited orders or files for the owner.
- Layer 2, per address, defence in depth: use the right-most `X-Forwarded-For` entry (added by the platform, not the caller). Enabled only if staging step S7 proves it; otherwise dropped.
- Layer 3: `quote_order` (item 3).

**Numbers I propose, for you to change:** 60 orders per address per hour and 200 per shop per hour. Too low blocks a genuine rush at one shop; too high weakens the brake. These are one-line changes before apply.
**Your decision:** accept the layered design and the numbers (or give yours), and approve S7 on staging.

## 2. Maximum shops per owner
**Decision recorded: no cap for now.** Nothing is implemented and nothing will be until there is a demonstrated business or
security reason. What I will do instead: report shops per owner in the operations checks so growth is visible, and revisit when
an account creates an unusual number (a threshold you choose). The risk that remains is that any signed-in account can create
unlimited shops. Accounts are creatable only through `owner-auth` (breach-checked, rate-limited), which limits that risk.

## 3. `quote_order`
- **Is it read-only? Yes.** It computes a price from open shops and active services a visitor can already see. It writes nothing.
- **Why STABLE today:** that is the honest label for a function that does not write. A STABLE function cannot count calls.
- **Why the proposal makes it VOLATILE:** counting calls means writing a counter row, and Postgres only allows that in a VOLATILE function. It still returns the same price. Because the app already calls every function by POST, callers are unaffected (an earlier note of mine said otherwise; that was wrong).
- **Abuse protection proposed instead of unlimited:** 120 quotes per address per minute and 600 per shop per minute (inside the 0026 proposal). Genuine use is a handful per order. A flood costs database time, not data.
**Your decision:** accept these numbers, or give yours.

## 4. Dashboard settings (B1, B3, B8)
Exact steps are in `DASHBOARD_SETTINGS.md`. **Nothing was changed.**
- **Public email sign-up: recommend OFF.** Username accounts are created by the `owner-auth` function through the admin API, which is not blocked by this switch. Consequence: nobody can create an account through the open auth endpoint. Production has 6 accounts with no shop (4 unconfirmed) which look like sign-ups that came through that open endpoint.
- **Email provider: keep ON** (as you instructed). Username accounts use a placeholder address and depend on the provider being enabled.
- **Leaked-password protection: recommend ON if the project is on a plan that has it** (it is a paid-plan feature). `owner-auth` already checks every password against HaveIBeenPwned and fails closed, so on the free plan the username flow is protected anyway; the dashboard switch would additionally cover direct calls to the auth API. Consequence of ON: a password that appears in a breach is refused in both places.

## 5. Legacy owner timing (B4)
**Recommended default: move all three owners to usernames after the production migrations and before the new app is published, one at a time, with a backup first.**
- The two owners with no password have never signed in and their email was never confirmed. The new app has no email sign-in, so until they claim, they cannot use the new app at all.
- Claim codes last 72 hours and are single use, so there is no deadline pressure. A late claim just needs a new code.
- If you would rather publish first, they stay on the old email accounts and are locked out of the new app until claimed. Their shops, orders and files are safe either way.
- Process and the identity check for the two accounts without passwords: `CLAIM_RUNBOOK.md`.

## 6. Approvals needed (nothing proceeds without them)
Staging package (S1 to S7): `STAGING_APPROVAL.md`. Production package: `PRODUCTION_APPROVAL.md`. Migration detail: `MIGRATION_REFERENCE.md`.
Staging comes first and production only after staging passes.

## 7. The other six production accounts
Six accounts own no shop (two confirmed with a password, four unconfirmed). **Recommended default: leave them alone for now**, switch off public sign-up, then ask who they belong to. Deleting auth users is not reversible without a backup, so I will not touch them without your instruction.

## 8. Things only you can supply for a signed release
Android upload keystore and Play account; a Windows code-signing certificate (see `WINDOWS_INSTALLER.md` for what to buy); the real legal text and contact details for Terms and Privacy.
