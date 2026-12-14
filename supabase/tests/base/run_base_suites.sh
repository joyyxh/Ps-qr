#!/usr/bin/env bash
# LOCAL OR CI THROWAWAY DATABASE ONLY. Runs the base SQL suites (supabase/tests/stage*_tests.sql)
# against a PostgreSQL 16 server that the caller started. Never point this at Supabase, at a
# staging project, or at any hosted database. Only 127.0.0.1, localhost or a socket directory is
# accepted as the host.
#
# What it does:
#   1. builds one template database: the test-only platform stand-ins (00_base_platform_shims.sql),
#      migrations 0001 to 0010, 0015 to 0025 in order, then the development seed. Chain A
#      migrations 0011 to 0014 are not on this branch, and the script refuses to run if they appear.
#   2. runs each suite in its own fresh database copied from the template. Each suite is one
#      transaction that ends with rollback, and it prints name, ok, detail.
#   3. checks each suite's rows with check_results.py. A suite that aborts, a row with ok = f, or
#      fewer rows than the minimum fails the run. Nothing is skipped or relabelled.
#
# Usage: run_base_suites.sh <host-or-socket-dir> [port]
# Password: export PGPASSWORD for a server that requires one (CI uses a throwaway password).
set -euo pipefail

HOST_ARG="${1:?usage: run_base_suites.sh <host-or-socket-dir> [port]}"
PORT_ARG="${2:-5432}"
case "$HOST_ARG" in
  127.0.0.1|localhost|/*) ;;
  *) echo "refusing: host must be 127.0.0.1, localhost or a socket directory" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="${BASE_SUITE_OUT:-$(mktemp -d)}"
mkdir -p "$OUT"

export PGHOST="$HOST_ARG" PGPORT="$PORT_ARG" PGUSER=postgres
PSQL=(psql -X -q -v ON_ERROR_STOP=1)
TEMPLATE=base_template

if compgen -G "$ROOT/supabase/migrations/001[1-4]_*.sql" >/dev/null; then
  echo "refusing: Chain A migrations 0011 to 0014 are present; this harness covers the branch chain only" >&2
  exit 2
fi

cleanup() {
  local db
  for db in $(psql -X -At -d postgres -c "select datname from pg_database where datname like 'base\_run\_%' or datname = '$TEMPLATE'" 2>/dev/null); do
    "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\"" >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

cleanup
"${PSQL[@]}" -d postgres -c "create database $TEMPLATE encoding 'UTF8' template template0"
"${PSQL[@]}" -d "$TEMPLATE" -f "$HERE/00_base_platform_shims.sql"
for migration in "$ROOT"/supabase/migrations/*.sql; do
  case "$(basename "$migration")" in
    0011_*|0012_*|0013_*|0014_*) echo "refusing: unexpected Chain A file $(basename "$migration")" >&2; exit 2 ;;
    0027_*|0028_*) continue ;;   # applied separately below: the base template is the pre-0027 baseline
    0015_*|0016_*|0017_*|0018_*|0019_*|0020_*|0021_*|0022_*|0023_*|0024_*|0025_*|0001_*|0002_*|0003_*|0004_*|0005_*|0006_*|0007_*|0008_*|0009_*|0010_*) ;;
    *) echo "refusing: unexpected migration file $(basename "$migration")" >&2; exit 2 ;;
  esac
  "${PSQL[@]}" -d "$TEMPLATE" -f "$migration" >/dev/null
done
"${PSQL[@]}" -d "$TEMPLATE" -f "$ROOT/supabase/seed/demo_seed.sql"
echo "== template ready: shims, migrations 0001-0010 and 0015-0025, dev seed"

# The owner guard (migration 0022) on the template. The probe rolls back, so the template stays as it is.
"${PSQL[@]}" -d "$TEMPLATE" -f "$HERE/../owner_guard_probe.sql"
echo "== owner guard probe passed"

# Suite name and the minimum number of checks it had when this harness was written.
SUITES=(stage1_isolation stage3_owner stage4_files stage5_orders stage6_features stage7_stats stage8_print stage9_upi stage10_claim stage11_hardening)
MINIMUM=(30 30 23 23 42 54 48 12 94 11)

overall=0
for index in "${!SUITES[@]}"; do
  suite="${SUITES[$index]}"
  db="base_run_$suite"
  echo "== $suite"
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\"" -c "create database \"$db\" template \"$TEMPLATE\""
  set +e
  psql -X -q --csv -v ON_ERROR_STOP=1 -d "$db" -f "$ROOT/supabase/tests/${suite}_tests.sql" \
    > "$OUT/$suite.csv" 2> "$OUT/$suite.err"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "$suite: psql exit $rc, the suite aborted"
    cat "$OUT/$suite.err"
    overall=1
  elif ! python3 "$HERE/check_results.py" "$OUT/$suite.csv" "$suite" "${MINIMUM[$index]}"; then
    overall=1
  fi
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\""
done

# Second pass: the order flood protection PROPOSAL (supabase/proposals/). It is not a migration. These suites run on a
# copy of the template with the proposal applied: the new suite, plus the order, UPI and feature suites, to show the
# proposal does not break placing an order.
PROPOSAL="$ROOT/supabase/proposals/0026_order_flood_protection_PROPOSAL.sql"
PROPOSAL_SUITES=(stage12_flood stage5_orders stage9_upi stage6_features)
PROPOSAL_MINIMUM=(17 23 12 42)
for index in "${!PROPOSAL_SUITES[@]}"; do
  suite="${PROPOSAL_SUITES[$index]}"
  db="base_run_prop_$suite"
  echo "== $suite (with the 0026 proposal applied)"
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\"" -c "create database \"$db\" template \"$TEMPLATE\""
  "${PSQL[@]}" -d "$db" -f "$PROPOSAL" >/dev/null
  set +e
  psql -X -q --csv -v ON_ERROR_STOP=1 -d "$db" -f "$ROOT/supabase/tests/${suite}_tests.sql" \
    > "$OUT/prop_$suite.csv" 2> "$OUT/prop_$suite.err"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "$suite: psql exit $rc, the suite aborted"
    cat "$OUT/prop_$suite.err"
    overall=1
  elif ! python3 "$HERE/check_results.py" "$OUT/prop_$suite.csv" "$suite" "${PROPOSAL_MINIMUM[$index]}"; then
    overall=1
  fi
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\""
done

# Third pass: migration 0027 (print eligibility) applied on a copy of the pre-0027 template. The existing print, UPI, order, feature and statistics suites must
# still pass with it applied, then the print-safety race tests (real second sessions, synthetic data) must all pass.
PROPOSAL27="$ROOT/supabase/migrations/0027_print_eligibility.sql"
P27_SUITES=(stage8_print stage9_upi stage5_orders stage6_features stage7_stats)
P27_MINIMUM=(48 12 23 42 54)
for index in "${!P27_SUITES[@]}"; do
  suite="${P27_SUITES[$index]}"
  db="base_run_p27_$suite"
  echo "== $suite (with migration 0027 applied)"
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\"" -c "create database \"$db\" template \"$TEMPLATE\""
  "${PSQL[@]}" -d "$db" -f "$PROPOSAL27" >/dev/null
  set +e
  psql -X -q --csv -v ON_ERROR_STOP=1 -d "$db" -f "$ROOT/supabase/tests/${suite}_tests.sql" \
    > "$OUT/p27_$suite.csv" 2> "$OUT/p27_$suite.err"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "$suite: psql exit $rc, the suite aborted"
    cat "$OUT/p27_$suite.err"
    overall=1
  elif ! python3 "$HERE/check_results.py" "$OUT/p27_$suite.csv" "$suite" "${P27_MINIMUM[$index]}"; then
    overall=1
  fi
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\""
done
echo "== print-safety race tests with migration 0027 applied"
if ! "$HERE/../print_safety/run_print_safety.sh" "$HOST_ARG" "$PORT_ARG" "$TEMPLATE" proposal; then
  overall=1
fi

# Fourth pass: migration 0028 (platform-wide pilot cap of 30 shops) applied on a copy of the template. The new cap suite must pass, and every existing
# suite that creates shops or orders must still pass with the cap trigger installed (the seed has 2 shops, far below the cap).
PROPOSAL28="$ROOT/supabase/migrations/0028_pilot_shop_cap.sql"
P28_SUITES=(stage13_shop_cap stage1_isolation stage3_owner stage5_orders stage6_features stage11_hardening)
P28_MINIMUM=(20 30 30 23 42 11)
for index in "${!P28_SUITES[@]}"; do
  suite="${P28_SUITES[$index]}"
  db="base_run_p28_$suite"
  echo "== $suite (with migration 0028 applied)"
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\"" -c "create database \"$db\" template \"$TEMPLATE\""
  "${PSQL[@]}" -d "$db" -f "$PROPOSAL28" >/dev/null
  set +e
  psql -X -q --csv -v ON_ERROR_STOP=1 -d "$db" -f "$ROOT/supabase/tests/${suite}_tests.sql" \
    > "$OUT/p28_$suite.csv" 2> "$OUT/p28_$suite.err"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "$suite: psql exit $rc, the suite aborted"
    cat "$OUT/p28_$suite.err"
    overall=1
  elif ! python3 "$HERE/check_results.py" "$OUT/p28_$suite.csv" "$suite" "${P28_MINIMUM[$index]}"; then
    overall=1
  fi
  "${PSQL[@]}" -d postgres -c "drop database if exists \"$db\""
done
echo "== shop cap: concurrency, isolation level and rollback tests"
if ! "$HERE/../shop_cap/run_shop_cap.sh" "$HOST_ARG" "$PORT_ARG" "$TEMPLATE"; then
  overall=1
fi
echo "== order flood proposal (0026): parallel sessions, header spoofing, rollback"
if ! "$HERE/../flood/run_flood.sh" "$HOST_ARG" "$PORT_ARG"; then
  overall=1
fi

if [ "$overall" -eq 0 ]; then
  echo "== base SQL suites: all ten passed, and the proposal suites passed"
else
  echo "== base SQL suites: at least one suite failed" >&2
fi
exit "$overall"
