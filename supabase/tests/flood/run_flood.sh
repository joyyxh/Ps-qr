#!/usr/bin/env bash
# THROWAWAY LOCAL/CI DATABASE ONLY (socket dir, 127.0.0.1 or localhost; superuser). Never a hosted database.
# Concurrency, header-spoofing and rollback tests for the 0026 order-flood PROPOSAL (not applied anywhere, not approved).
# The proposal's numbers are replaced by small test numbers in a temporary copy so that real parallel sessions can reach the
# limits quickly; the unmodified proposal is used only for the rollback test and the "documented numbers" check.
# usage: run_flood.sh <host-or-socket-dir> <port>
set -uo pipefail
HOST="${1:?host}"; PORT="${2:?port}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
P="$ROOT/supabase/proposals/0026_order_flood_protection_PROPOSAL.sql"; PS="$ROOT/supabase/proposals/0026_shop_only_PROPOSAL.sql"; RB="$ROOT/supabase/proposals/rollback_0026_PROPOSAL.sql"
W="$(mktemp -d)"; TPL="flood_tpl_$$"; DB="flood_run_$$"; PASS=0; FAIL=0
trap 'psql -X -Atq -d postgres -c "drop database if exists $DB" -c "drop database if exists $TPL" >/dev/null 2>&1; rm -rf "$W"' EXIT
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }; bad(){ echo "FAIL  $1   [$2]"; FAIL=$((FAIL+1)); }
check(){ [ "$2" = "$3" ] && ok "$1" || bad "$1" "expected [$2] got [$3]"; }
echo "server: $(psql -X -Atq -d postgres -c 'show server_version')"
psql -X -q -d postgres -c "create database $TPL" >/dev/null
q(){ psql -X -q -v ON_ERROR_STOP=1 -d "$TPL" "$@" >/dev/null; }
q -f "$ROOT/supabase/tests/base/00_base_platform_shims.sql"
for f in "$ROOT"/supabase/migrations/00{01,02,03,04,05,06,07,08,09,10,15,16,17,18,19,20,21,22,23,24,25}_*.sql; do q -f "$f"; done
q -f "$ROOT/supabase/seed/demo_seed.sql"
fresh(){ psql -X -Atq -d postgres -c "drop database if exists $DB" -c "create database $DB template $TPL" >/dev/null; }
fp(){ pg_dump --no-owner -d "$DB" | grep -v '^\\\(un\)\?restrict' | md5sum | cut -c1-10; }
SLUG=demo-xerox
# usage: storm <function-call-sql> <xff-prefix-mode> <n> ; each session waits for a common start time, then calls once as anon
storm(){ # $1 sql, $2 label, $3 n, $4 xff generator mode: distinct|samelast
  local start; start=$(date -u -d '+3 seconds' +%Y-%m-%dT%H:%M:%S.%3NZ); rm -f "$W"/s_*.out
  for i in $(seq 1 "$3"); do
    if [ "$4" = distinct ]; then xff="1.1.1.$i, 10.$((i/250)).$((i%250)).9"; else xff="6.6.6.$i, 203.0.113.50"; fi
    ( psql -X -Atq -d "$DB" > "$W/s_$i.out" 2>&1 <<SQL
select pg_sleep(greatest(0, extract(epoch from (timestamptz '$start' - clock_timestamp()))));
select set_config('request.headers', json_build_object('x-forwarded-for', '$xff')::text, false);
$1;
SQL
    ) &
  done; wait; }
refused_shop(){ cat "$W"/s_*.out | grep -c "very high number"; }
refused_ip(){ cat "$W"/s_*.out | grep -c "Too many requests"; }
passed(){ local n; n=$(ls "$W"/s_*.out | wc -l); echo $(( n - $(refused_shop) - $(refused_ip) )); }

# NOTE: the guard is called directly (it is revoked from anon on purpose). A refused call raises 54000 and writes nothing;
# the full place_order/quote_order path with real fixtures is covered by supabase/tests/stage12_flood_tests.sql.
# A failed order (bad items) rolls its own counter increment back with it, so only attempts that pass validation count.
echo "-- layer 1 (per shop): 25 parallel attempts from 25 different addresses, shop limit 10"
fresh; psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null
storm "select public._flood_guard('order','$SLUG',1000,3600,10,3600)" shop 25 distinct
check "FL1 exactly 10 attempts get through the per-shop layer" 10 "$(passed)"; check "FL2 exactly 15 are refused with the shop message" 15 "$(refused_shop)"
check "FL3 the counter stops at the limit (10) and does not keep growing under attack" 10 "$(psql -X -d "$DB" -Atc "select hits from public.rate_limits where key like 'order-shop:%'")"

echo "-- layer 2 (per address): 15 parallel attempts, same platform-appended address, 15 different caller-written first entries, address limit 5"
fresh; psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null
storm "select public._flood_guard('order','$SLUG',5,3600,1000,3600)" ip 15 samelast
check "FL4 exactly 5 attempts get through; spoofing the first entry buys nothing" 5 "$(passed)"; check "FL5 exactly 10 are refused with the address message" 10 "$(refused_ip)"
check "FL6 attempts refused by the address layer do not consume the shop counter (shop hits = 5)" 5 "$(psql -X -d "$DB" -Atc "select hits from public.rate_limits where key like 'order-shop:%'")"
storm "select public._flood_guard('order','$SLUG',5,3600,1000,3600)" ip2 1 distinct
check "FL7 a different real address is not affected by the blocked one" 1 "$(passed)"

echo "-- quote_order (layer 3): 20 parallel quotes, shop limit 8"
fresh; psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null
storm "select public._flood_guard('quote','$SLUG',1000,60,8,60)" q 20 distinct
check "FL8 exactly 8 quotes counted as allowed, 12 refused" "8/12" "$(passed)/$(refused_shop)"

echo "-- a dead or unknown shop name never creates a counter row for a made-up key"
fresh; psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null
psql -X -d "$DB" -q -c "set role anon" -c "select public.place_order('no-such-shop','[]'::jsonb,null,'cash')" >/dev/null 2>&1
check "FL9 unknown shop slugs add no per-shop counter (no unbounded key growth by guessing names)" 0 "$(psql -X -d "$DB" -Atc "select count(*) from public.rate_limits where key like 'order-shop:%'")"

echo "-- documented numbers and rollback"
grep -q "'order', p_shop_slug, 60, 3600, 200, 3600" "$P" && grep -q "'quote', p_shop_slug, 120, 60, 600, 60" "$P" && ok "FL10 the proposal still carries exactly the numbers documented in docs/RATE_LIMITS.md (60/h per address, 200/h per shop; 120/min and 600/min quotes)" || bad FL10 "numbers changed"
fresh; BEFORE=$(fp); psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null; AFTERP=$(fp)
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$RB" >/dev/null 2>&1; rc=$?
check "FL11 rollback script runs" 0 "$rc"; check "FL12 rollback restores the exact pre-0026 schema (pg_dump digest)" "$BEFORE" "$(fp)"
[ "$BEFORE" != "$AFTERP" ] && ok "FL13 the proposal really changes the schema (the equality above is not vacuous)" || bad FL13 "no change"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$P" >/dev/null 2>&1; check "FL14 the proposal re-applies after a rollback to the same state" "$AFTERP" "$(fp)"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$RB" >/dev/null 2>&1; check "FL15 rollback is repeatable" "$BEFORE" "$(fp)"
echo "-- shop-only variant (no forwarded-address layer, request_client_key untouched)"
fresh; KEYDEF_BEFORE=$(psql -X -d "$DB" -Atc "select md5(pg_get_functiondef('public.request_client_key()'::regprocedure))")
BEFORE2=$(fp); psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$PS" >/dev/null; AFTERS=$(fp)
check "FL16 the shop-only variant leaves request_client_key (and so track_order keying) exactly as it was" "$KEYDEF_BEFORE" "$(psql -X -d "$DB" -Atc "select md5(pg_get_functiondef('public.request_client_key()'::regprocedure))")"
storm "select public._flood_guard('order','$SLUG',null,null,10,3600)" so 25 distinct
check "FL17 shop-only: exactly the shop limit passes under 25 simultaneous attempts from 25 addresses" "10/15" "$(passed)/$(refused_shop)"
check "FL18 shop-only: no per-address counter is ever created, whatever headers are sent" 0 "$(psql -X -d "$DB" -Atc "select count(*) from public.rate_limits where key like 'order:%'")"
fresh; psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$PS" >/dev/null
storm "select public._flood_guard('order','$SLUG',null,null,1000,3600)" so2 15 samelast
check "FL19 shop-only: 15 attempts from one address are not limited by address (all pass while the shop is under its cap)" 15 "$(passed)"
fresh; BEFORE3=$(fp); psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$PS" >/dev/null; AFTER3=$(fp); psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$RB" >/dev/null 2>&1
check "FL20 the same rollback script restores the exact pre-0026 schema after the shop-only variant" "$BEFORE3" "$(fp)"
[ "$BEFORE3" != "$AFTER3" ] && ok "FL21 the variant really changes the schema (FL20 is not vacuous)" || bad FL21 "no change"
grep -q "null, null, 200, 3600" "$PS" && grep -q "null, null, 600, 60" "$PS" && ok "FL22 the variant carries the documented per-shop numbers (200 per hour, 600 per minute)" || bad FL22 "numbers changed"
echo "== order flood proposal tests: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
