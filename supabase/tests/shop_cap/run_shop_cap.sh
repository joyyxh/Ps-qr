#!/usr/bin/env bash
# LOCAL OR CI THROWAWAY DATABASE ONLY (socket directory, 127.0.0.1 or localhost). Never a hosted database.
# Pilot shop cap (migration 0028): real concurrent sessions, isolation levels, idempotent re-apply and rollback.
# Synthetic data only. Usage: run_shop_cap.sh <host-or-socket-dir> <port> <template-db>
# Template: a database with the shims, migrations before 0028 and the demo seed (run_base_suites.sh builds one).
set -uo pipefail
HOST="${1:?host}"; PORT="${2:?port}"; TEMPLATE="${3:?template db}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
DB="cap_run_$$"; WORK="$(mktemp -d)"
OWNER_A=aaaaaaaa-0000-0000-0000-000000000001; OWNER_B=aaaaaaaa-0000-0000-0000-000000000002
M28="$ROOT/supabase/migrations/0028_pilot_shop_cap.sql"; R28="$ROOT/supabase/deploy/full_chain/rollback_0028.sql"
q() { psql -X -Atq -v ON_ERROR_STOP=0 -d "$DB" "$@" 2>&1; }
fresh() {
  psql -X -Atq -d postgres -c "drop database if exists $DB" >/dev/null 2>&1
  psql -X -Atq -d postgres -c "create database $DB template $TEMPLATE" >/dev/null
  psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$M28" >/dev/null
}
trap 'psql -X -Atq -d postgres -c "drop database if exists $DB" >/dev/null 2>&1; rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1   expected [$2] got [$3]"; FAIL=$((FAIL+1)); fi; }
fill_to() { q -c "insert into public.shops (slug,name) select 'fill-'||g, 'Fill '||g from generate_series(1,$1 - (select count(*) from public.shops)) g" >/dev/null; }
count() { q -c "select count(*) from public.shops"; }
# fingerprint of everything 0028 adds (functions + trigger)
fp() { q -c "select coalesce(md5(string_agg(x, '|' order by x)),'none') from (
  select 'f:'||p.oid::regprocedure::text||':'||md5(pg_get_functiondef(p.oid)) x from pg_proc p where p.proname in ('pilot_shop_limit','enforce_pilot_shop_cap') and p.pronamespace='public'::regnamespace
  union all select 't:'||tgname from pg_trigger where tgrelid='public.shops'::regclass and not tgisinternal) s"; }

echo "-- concurrency: N simultaneous create_shop calls with room for exactly one"
for round in 1 2 3; do
  fresh; fill_to 29
  for n in 1 2 3 4 5 6 7 8 9 10 11 12; do
    owner=$OWNER_A; [ $((n % 2)) -eq 0 ] && owner=$OWNER_B
    ( psql -X -Atq -d "$DB" -v ON_ERROR_STOP=0 > "$WORK/c$n.out" 2>&1 <<SQL
select pg_sleep(greatest(0, extract(epoch from (timestamptz '$(date -u -d '+3 seconds' +%Y-%m-%dT%H:%M:%S.%3NZ)' - clock_timestamp()))));
select set_config('request.jwt.claims', json_build_object('sub','$owner','role','authenticated')::text, false);
set role authenticated;
select 'CREATED' from public.create_shop('race-$round-$n', 'Race $n');
SQL
    ) &
  done
  wait
  ok=$(cat "$WORK"/c*.out | grep -c '^CREATED'); lim=$(cat "$WORK"/c*.out | grep -c 'limited pilot')
  check "R$round exactly one of 12 simultaneous requests creates shop 30" "1" "$ok"
  check "R$round the other 11 get the friendly limit message" "11" "$lim"
  check "R$round the platform has exactly 30 shops" "30" "$(count)"
  check "R$round exactly one new owner membership exists for the new shop" "1" "$(q -c "select count(*) from public.shop_memberships m join public.shops s on s.id=m.shop_id where s.slug like 'race-$round-%'")"
  check "R$round no deadlock or unexpected error" "0" "$(cat "$WORK"/c*.out | grep -ci 'deadlock\|QR002\|unexpected')"
done

echo "-- a slow transaction holding the 30th shop makes the next request wait, then refuse"
fresh; fill_to 29
( psql -X -Atq -d "$DB" > "$WORK/hold.out" 2>&1 <<SQL
begin; insert into public.shops (slug,name) values ('holder','Holder'); select pg_sleep(2); commit;
SQL
) &
sleep 0.6
start=$(date +%s.%N)
out=$(q -c "insert into public.shops (slug,name) values ('waiter','Waiter')")
wait
elapsed=$(python3 -c "print(round($(date +%s.%N)-$start,1))")
check "H1 the waiting request is refused with QR001 once the holder commits" "yes" "$(echo "$out" | grep -q 'limited pilot' && echo yes || echo no)"
check "H2 it actually waited for the other transaction (not a stale read)" "yes" "$(python3 -c "print('yes' if $elapsed>=1.0 else 'no')")"
check "H3 platform has exactly 30 shops" "30" "$(count)"

echo "-- a holder that rolls back frees the slot for the waiter"
fresh; fill_to 29
( psql -X -Atq -d "$DB" > "$WORK/hold2.out" 2>&1 <<SQL
begin; insert into public.shops (slug,name) values ('holder','Holder'); select pg_sleep(2); rollback;
SQL
) &
sleep 0.6
out=$(q -c "insert into public.shops (slug,name) values ('waiter','Waiter') returning 'CREATED'")
wait
check "H4 after the holder rolls back, the waiter is created" "yes" "$(echo "$out" | grep -q CREATED && echo yes || echo no)"
check "H5 platform has exactly 30 shops" "30" "$(count)"

echo "-- isolation levels: a stale snapshot is refused, never trusted"
fresh; fill_to 5
out=$(q -c "begin isolation level repeatable read; select count(*) from public.shops; insert into public.shops (slug,name) values ('rr','Name xx'); commit;")
check "I1 repeatable read insert is refused with QR002 even far below the cap" "yes" "$(echo "$out" | grep -q 'read committed' && echo yes || echo no)"
out=$(q -c "begin isolation level serializable; insert into public.shops (slug,name) values ('ser','Name xx'); commit;")
check "I2 serializable insert is refused (QR002)" "yes" "$(echo "$out" | grep -q 'read committed' && echo yes || echo no)"
check "I3 neither created a shop" "5" "$(count)"
out=$(q -c "begin isolation level read committed; insert into public.shops (slug,name) values ('rc-ok','Name xx') returning 'CREATED'; commit;")
check "I4 read committed (the default every API request uses) works" "yes" "$(echo "$out" | grep -q CREATED && echo yes || echo no)"

echo "-- re-applying 0028 is harmless"
before=$(fp); psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$M28" >/dev/null 2>&1; check "A1 re-apply leaves the same fingerprint" "$before" "$(fp)"

echo "-- rollback"
fresh_noapply() { psql -X -Atq -d postgres -c "drop database if exists $DB" >/dev/null 2>&1; psql -X -Atq -d postgres -c "create database $DB template $TEMPLATE" >/dev/null; }
fresh_noapply; base_fp=$(fp); check "B0 baseline has no cap objects" "none" "$base_fp"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$M28" >/dev/null; fill_to 30
out=$(q -c "insert into public.shops (slug,name) values ('x31','Name xx')")
check "B1 at 30 shops the 31st is refused" "yes" "$(echo "$out" | grep -q 'limited pilot' && echo yes || echo no)"
shops_before=$(q -c "select md5(string_agg(id::text||slug,',' order by id)) from public.shops"); mem_before=$(q -c "select count(*) from public.shop_memberships")
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$R28" >/dev/null 2>&1; rc=$?
check "B2 rollback script runs" "0" "$rc"
check "B3 rollback restores the pre-0028 fingerprint" "$base_fp" "$(fp)"
check "B4 no shop or membership changed" "$shops_before/$mem_before" "$(q -c "select md5(string_agg(id::text||slug,',' order by id)) from public.shops")/$(q -c "select count(*) from public.shop_memberships")"
out=$(q -c "insert into public.shops (slug,name) values ('x31','Name xx') returning 'CREATED'")
check "B5 after rollback a 31st shop can be created again" "yes" "$(echo "$out" | grep -q CREATED && echo yes || echo no)"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$R28" >/dev/null 2>&1; check "B6 rollback is repeatable" "0" "$?"

echo "== shop cap: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
