# Legal documents: what is done and what only you can supply

The Terms and the Privacy Policy are complete drafts in `web/src/legal.js` (version `2026-11-22.1`), written from what the
code actually does and checked by `web/tests/legal.test.js`. They show a "draft" notice and must not be published until the
bracketed items below are filled in. I am not a lawyer and have not stated any legal position on your behalf. Have the
final text reviewed by an Indian lawyer, particularly for the Digital Personal Data Protection Act, 2023 and its rules,
the Information Technology Act, 2000, and consumer-protection rules for e-commerce, which I have not interpreted for you.

## A. Genuine legal or business input (only you can supply)

| # | Where | What is needed |
|---|---|---|
| 1 | Terms "Who runs QRquick"; Privacy "Who we are" | Operator legal name, registered address, contact email or phone |
| 2 | Privacy (several places) | Privacy / grievance contact. A named grievance contact is commonly required for services handling personal data in India: confirm with your lawyer |
| 3 | Terms "Governing law" | Governing law and courts |
| 4 | Terms "Liability" | Liability wording (lawyer review) |
| 5 | Terms "Refunds and disputes", "Prices and orders" | Refund and dispute process, time limits, order change and cancel rules |
| 6 | Terms "Service availability" | Notice period for planned changes, any availability commitment (or "none") |
| 7 | Terms "Suspension and ending use" | How suspension is decided and how the holder is told |
| 8 | Terms and Privacy "Changes" | How users are told of a new version |
| 9 | Privacy "How long we keep data" | Retention period for files, orders and shop records |
| 10 | Privacy "Children" | Age policy (DPDP treats under-18 data specially: confirm what applies to a print-shop service) |
| 11 | Privacy "Your rights" | The rights that apply and how to exercise them |
| 12 | Privacy "Deleting data" | The deletion request process and how long it takes |
| 13 | Privacy "Who receives it" | Confirm the hosting region and the list of service providers |
| 14 | Privacy "Counters that stop abuse" | How long rate-limit counters are kept (engineering can set this; you confirm) |

## B. Engineering work the text depends on (not legal input; needs your go-ahead on the item)

- The text says automatic deletion of expired customer files is **not switched on**. A cleanup workflow exists
  (`cleanup-files.yml`); switching it on for production is a production change and needs your approval once you set item 9.
- There is **no self-service deletion** and **no suspension control** in the app. The text says so honestly. If your lawyer
  requires either, tell me and I will build it.
- When item 1 to 14 are filled in, the version number changes (`LEGAL_VERSION` and the seed in the migration for the
  legal documents table), and every owner is asked to accept the new version at next sign-in.

I will fill the brackets in as soon as you send the text, and remove the draft notice only when you say the text is approved.
