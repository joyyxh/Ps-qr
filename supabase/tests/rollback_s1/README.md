# S1 ledger-aware rollback test kit (migrations 0015–0017)

Tests the rollback template `supabase/deploy/full_chain/ledger_aware_rollback/rollback_s1_ledger_aware.v5.tmpl.sql`.
**Throwaway databases only** (the scripts refuse any host that is not a socket, `127.0.0.1` or `localhost`). Nothing here
touches staging or production, and the template itself is not approved to run on a hosted database.

| File | Purpose |
|---|---|
| `run_rollback_s1.sh <host> <port>` | 42 cases. Needs a superuser, `psql` and `pg_dump` of the server's major version. Run by CI on PostgreSQL 17 and locally on 16. |
| `collision_local.sh` | 4 cases for OID collisions across catalogs. Needs a cluster you own (uses `pg_resetwal`). Run locally on PG16 (as the postgres OS user) and in CI on PostgreSQL 17 (`RUN_AS_SELF=1`, private `initdb` cluster; see `owner-catch-up-rehearsal.yml`). Never against the CI service container or a hosted database. |
| `build_db.sh` | Builds a database in the staging "before S1" state (shims, 0001–0010, 0018–0022, the real staging ledger of 2026-12-06) and optionally applies 0015/0016/0017 with or without ledger rows. |
| `fill_template.py` | Fills the template placeholders (expected role, exact baseline ledger rows, count, SHA-256, the three S1 ledger pairs). For a real run the baseline must be re-read read-only from the target ledger immediately before. |
| `ledger_baseline.csv` | The 16-row staging ledger used as the test baseline. |

What the cases prove: apply → rollback → re-apply at every S1 step, with and without ledger rows (S01–S10); the rollback returns the
exact pre-S1 schema (pg_dump digest and the roll-up fingerprint) and the exact baseline ledger (rows, count, SHA-256); repeating it is a
no-op; existing licence data, unexpected or missing ledger rows, user triggers on the ledger, wrong role, missing ownership or DELETE
privilege, forced row-level security, a held lock, and every kind of external dependency (view, function, FK, default, policy, trigger,
partitioning, inheritance, routine source text, pg_cron) make it **refuse and change nothing**; a clean retry afterwards succeeds.

Known limit (case E06): a routine that builds an S1 name from string fragments at run time cannot be detected by the text scan.
Mitigation: the owner checks `pg_stat_activity` and application code for dynamic SQL before approving a hosted run.
The test ledger rows use made-up S1 versions; a real run takes the three S1 ledger rows from the real ledger after each S1 step.
