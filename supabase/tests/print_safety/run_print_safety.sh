#!/usr/bin/env bash
# LOCAL OR CI THROWAWAY DATABASE ONLY (socket directory, 127.0.0.1 or localhost). Never a hosted database.
# Print-safety tests: refunded or otherwise ineligible orders must never be claimed or printed.
# Uses synthetic data only (development seed shop, a fixture file row, a fake agent token). No printer,
# no real order, no connected environment.
#
# Usage: run_print_safety.sh <host-or-socket-dir> <port> <template-db> <current|proposal>
#   current   runs the tests against the schema without 0027 (0001-0025). The tests that
#             describe the 0012 requirement are EXPECTED to fail; the run records which ones.
#   proposal  applies supabase/migrations/0027_print_eligibility.sql first (mode name kept for the CI wiring). Every test must pass.
# Template: a database with the shims, migrations and demo seed already loaded (run_base_suites.sh builds one).
set -uo pipefail
HOST="${1:?host}"; PORT="${2:?port}"; TEMPLATE="${3:?template db}"; MODE="${4:?current|proposal}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
DB="pt_run_$$"
q() { psql -X -Atq -v ON_ERROR_STOP=0 -d "$DB" "$@" 2>&1; }
fresh() {
  psql -X -Atq -d postgres -c "drop database if exists $DB" >/dev/null 2>&1
  psql -X -Atq -d postgres -c "create database $DB template $TEMPLATE" >/dev/null
  psql -X -q -d "$DB" -f "$HERE/helpers.sql" >/dev/null
  [ "$MODE" = proposal ] && psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$ROOT/supabase/migrations/0027_print_eligibility.sql" >/dev/null 2>&1
  q -c "select pt.agent_ready()" >/dev/null
}
trap 'psql -X -Atq -d postgres -c "drop database if exists $DB" >/dev/null 2>&1' EXIT
PASS=0; FAIL=0; FAILED=()
check() { # name, expected, actual
  if [ "$2" = "$3" ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1   expected [$2] got [$3]"; FAIL=$((FAIL+1)); FAILED+=("$1"); fi
}
order_job() { # tag -> "order job"
  local o j; o=$(q -c "select pt.new_paid_approved_order('$1')"); j=$(q -c "select pt.send_to_printer('$o')"); echo "$o $j"
}
status() { q -c "select pt.job_status('$1')"; }
pay() { q -c "select payment_status || '/' || status from public.orders where id='$1'"; }
drain() { q -c "update public.print_jobs set status='failed', agent_id=null, lease_until=null, finished_at=now() where status in ('queued','claimed')" >/dev/null; }
noerr() { grep -ci "deadlock\|ERROR" "$1" || true; }

fresh
echo "== mode: $MODE =="

echo "-- sequential cases"
read O J < <(order_job t1)
q -c "select pt.refund('$O')" >/dev/null
check "T1 refund between job creation and claim: agent gets no job" "" "$(q -c "select pt.claim()")"
check "T1 job is cancelled, never claimed" "cancelled" "$(status $J)"

read O J < <(order_job t2)
q -c "select (pt.claim() is not null)" >/dev/null
q -c "select pt.refund('$O')" >/dev/null
check "T2 refund between claim and mark_printing: mark_printing says lease_lost" "lease_lost" "$(q -c "select pt.mark_printing('$J')")"
check "T2 job is cancelled" "cancelled" "$(status $J)"

read O J < <(order_job t3)
q -c "select (pt.claim() is not null)" >/dev/null
q -c "select pt.mark_printing('$J')" >/dev/null
q -c "select pt.refund('$O')" >/dev/null
check "T3 job already printing when refunded stays printing (cannot be recalled; owner decision D1)" "printing" "$(status $J)"
check "T3 order is refunded" "refunded/printing" "$(pay $O)"

read O J < <(order_job t4)
q -c "set role authenticated" >/dev/null
psql -X -Atq -d "$DB" -c "select set_config('request.jwt.claims','{\"sub\":\"aaaaaaaa-0000-0000-0000-000000000001\",\"role\":\"authenticated\"}',false); set role authenticated; update public.orders set status='ready' where id='$O'" >/dev/null 2>&1
check "T4 owner marks order ready while the job still waits: job cancelled, not printed later" "cancelled" "$(status $J)"
check "T4 agent gets nothing" "" "$(q -c "select pt.claim()")"

read O J < <(order_job t5)
q -c "select pt.refund('$O')" >/dev/null
check "T5 retry on a refunded order is refused" "the order must be printing and paid" "$(q -c "update public.print_jobs set status='failed', finished_at=now() where id='$J' and status in ('queued','cancelled')" >/dev/null; q -c "select pt.retry('$J')")"

echo "-- concurrent cases (real second sessions)"
T=$(mktemp -d)
# T6 two agents claim the same single job at the same instant
read O J < <(order_job t6)
( psql -X -Atq -d "$DB" -c "select pg_advisory_lock(777); select pg_sleep(1.5);" >/dev/null 2>&1 ) &
sleep 0.4
( psql -X -Atq -d "$DB" -c "select pg_advisory_lock_shared(777); select coalesce(pt.claim()->>'job_id','none')" >"$T/a" 2>&1 ) &
( psql -X -Atq -d "$DB" -c "select pg_advisory_lock_shared(777); select coalesce(pt.claim()->>'job_id','none')" >"$T/b" 2>&1 ) &
wait
GOT=$(cat "$T/a" "$T/b" | grep -v '^$' | grep -v '^$' | sort | tr '\n' ' ')
check "T6 two simultaneous claims: exactly one agent gets the job" "1" "$(cat "$T/a" "$T/b" | grep -c "$J")"
check "T6 no errors or deadlocks" "0" "$(cat "$T/a" "$T/b" | grep -ci 'deadlock\|error')"

# T7 refund is in progress (uncommitted) when the agent claims
read O J < <(order_job t7)
( psql -X -Atq -d "$DB" -c "begin; select pt.refund('$O'); select pg_sleep(2); commit;" >"$T/r" 2>&1 ) &
sleep 0.7
psql -X -Atq -d "$DB" -c "select coalesce(pt.claim()->>'job_id','none')" >"$T/c" 2>&1
wait
check "T7 claim during an uncommitted refund returns no job" "none" "$(grep -v '^$' "$T/c" | tail -1)"
check "T7 job ends cancelled" "cancelled" "$(status $J)"

# T8 claim is in progress (uncommitted) when the refund arrives: refund must wait, job then cancelled, mark_printing refused
read O J < <(order_job t8)
( psql -X -Atq -d "$DB" -c "begin; select pt.claim()->>'job_id'; select pg_sleep(2); commit;" >"$T/c8" 2>&1 ) &
sleep 0.7
START=$(date +%s.%N)
psql -X -Atq -d "$DB" -c "select pt.refund('$O')" >"$T/r8" 2>&1
END=$(date +%s.%N)
wait
WAITED=$(python3 -c "print('waited' if $END-$START > 1.0 else 'did-not-wait')")
if [ "$MODE" = proposal ]; then check "T8 refund waits for the in-progress claim (order lock)" "waited" "$WAITED"; fi
check "T8 afterwards mark_printing is refused" "lease_lost" "$(q -c "select pt.mark_printing('$J')")"
check "T8 job ends cancelled" "cancelled" "$(status $J)"

# T9 mark_printing in progress when the refund arrives: printing is already under way, refund waits then job is printing
read O J < <(order_job t9)
q -c "select (pt.claim() is not null)" >/dev/null
( psql -X -Atq -d "$DB" -c "begin; select pt.mark_printing('$J'); select pg_sleep(2); commit;" >"$T/m9" 2>&1 ) &
sleep 0.7
q -c "select pt.refund('$O')" >/dev/null
wait
check "T9 mark_printing that won the race leaves job printing (owner decision D1)" "printing" "$(status $J)"

# T10 refund in progress when mark_printing arrives: it must wait, then be refused
read O J < <(order_job t10)
q -c "select (pt.claim() is not null)" >/dev/null
( psql -X -Atq -d "$DB" -c "begin; select pt.refund('$O'); select pg_sleep(2); commit;" >"$T/r10" 2>&1 ) &
sleep 0.7
check "T10 mark_printing during an uncommitted refund is refused after the refund commits" "lease_lost" "$(q -c "select pt.mark_printing('$J')")"
wait
check "T10 job ends cancelled" "cancelled" "$(status $J)"

# T11 retry vs refund: refund in progress when owner presses Print again
read O J < <(order_job t11)
q -c "update public.print_jobs set status='failed', agent_id=null, finished_at=now() where id='$J'" >/dev/null
( psql -X -Atq -d "$DB" -c "begin; select pt.refund('$O'); select pg_sleep(2); commit;" >"$T/r11" 2>&1 ) &
sleep 0.7
RES=$(q -c "select pt.retry('$J')")
wait
check "T11 retry during an uncommitted refund is refused" "the order must be printing and paid" "$RES"
check "T11 no new job was created" "1" "$(q -c "select count(*) from public.print_jobs where order_id='$O'")"

# T12 a repeated refund/unpaid does not lose a job that belongs to another, printable order
read O1 J1 < <(order_job t12a); read O2 J2 < <(order_job t12b)
q -c "select pt.refund('$O1')" >/dev/null
CL=$(q -c "select pt.claim()->>'job_id'")
check "T12 a refund on one order does not block another shop order" "$J2" "$CL"

echo "-- requeue paths, automatic printing, payment races, roles, agent outcomes"
drain   # earlier cases leave synthetic jobs behind; clear them so each case below sees only its own job
TRG="orders_cancel_unprintable_jobs"
# T13 lease expiry: a normal expired claim is requeued and can be claimed again
read O J < <(order_job t13)
q -c "select (pt.claim() is not null)" >/dev/null
q -c "update public.print_jobs set lease_until = now() - interval '1 minute' where id='$J'" >/dev/null
check "T13 expired claim on a printable order is requeued and claimed again" "$J" "$(q -c "select pt.claim()->>'job_id'")"
# T13b the same expiry on a refunded order must not be requeued, even if the cancelling trigger were missing
if [ "$MODE" = proposal ]; then
  read O J < <(order_job t13b)
  q -c "select (pt.claim() is not null)" >/dev/null
  q -c "alter table public.orders disable trigger $TRG" >/dev/null
  q -c "select pt.refund('$O')" >/dev/null
  q -c "alter table public.orders enable trigger $TRG" >/dev/null
  q -c "update public.print_jobs set lease_until = now() - interval '1 minute' where id='$J'" >/dev/null
  check "T13b expired claim on a refunded order: agent gets no job (trigger bypassed on purpose)" "" "$(q -c "select pt.claim()")"
  check "T13b ... and the job is cancelled, not requeued" "cancelled" "$(status $J)"
  # T14 removing the computer must not requeue a claimed job of a refunded order
  read O J < <(order_job t14)
  q -c "select (pt.claim() is not null)" >/dev/null
  q -c "alter table public.orders disable trigger $TRG" >/dev/null
  q -c "select pt.refund('$O')" >/dev/null
  q -c "alter table public.orders enable trigger $TRG" >/dev/null
  q -c "select pt.revoke_agent()" >/dev/null
  check "T14 removing a computer cancels (not requeues) a claimed job of a refunded order" "cancelled" "$(status $J)"
fi

# T15 automatic printing: approve+paid queues the job by itself, a later refund cancels it
drain
q -c "select pt.set_auto(true)" >/dev/null
O=$(q -c "select pt.new_paid_approved_order('t15')")
J=$(q -c "select id from public.print_jobs where order_id='$O'")
check "T15 auto print queued a job without Send to printer" "queued" "$(status $J)"
q -c "select pt.refund('$O')" >/dev/null
if [ "$MODE" = proposal ]; then
  check "T15 refund after auto print: waiting job cancelled" "cancelled" "$(status $J)"
  check "T15 agent gets nothing" "" "$(q -c "select pt.claim()")"
else
  check "T15 refund after auto print: waiting job cancelled" "cancelled" "$(status $J)"
fi
q -c "select pt.set_auto(false)" >/dev/null

# T16 two owner payment actions at the same moment: the second must be judged on the first one's result
read O J < <(order_job t16)
( psql -X -Atq -d "$DB" -c "begin; select pt.refund('$O'); select pg_sleep(2); commit;" >"$T/p1" 2>&1 ) &
sleep 0.7
SECOND=$(q -c "select pt.refund_msg('$O')")
wait
check "T16 a second simultaneous refund is refused (only a paid order can be refunded)" "only a paid order can be refunded" "$SECOND"
check "T16 refund recorded once" "1" "$(q -c "select count(*) from public.orders where id='$O' and payment_status='refunded'")"

# T17 roles
read O J < <(order_job t17)
check "T17 the service role changing the order directly also cancels the waiting job" "ok" "$(q -c "select pt.service_set_status('$O','ready')")"
check "T17 job cancelled" "$( [ "$MODE" = proposal ] && echo cancelled || echo queued )" "$(status $J)"
if [ "$MODE" = proposal ]; then
  check "T17 anon cannot execute the cancel trigger function" "f" "$(q -c "select has_function_privilege('anon','public.orders_cancel_unprintable_jobs()','execute')")"
  check "T17 authenticated cannot execute the cancel trigger function" "f" "$(q -c "select has_function_privilege('authenticated','public.orders_cancel_unprintable_jobs()','execute')")"
  check "T17 the owner role can execute the rule function (needed by the trigger WHEN clause)" "t" "$(q -c "select has_function_privilege('authenticated','public.order_is_printable(text,text)','execute')")"
  check "T17 anon cannot execute the rule function" "f" "$(q -c "select has_function_privilege('anon','public.order_is_printable(text,text)','execute')")"
fi
check "T17 owners and anon cannot call the agent claim function" "false|false" "$(q -c "select has_function_privilege('authenticated','public.agent_claim_next_job(text)','execute') || '|' || has_function_privilege('anon','public.agent_claim_next_job(text)','execute')")"

# T18 the agent cannot report an outcome on, or print, a cancelled job
if [ "$MODE" = proposal ]; then
  read O J < <(order_job t18)
  q -c "select pt.refund('$O')" >/dev/null
  check "T18 cancelled job: agent 'sent' is refused (lease_lost)" "lease_lost" "$(q -c "select pt.finish('$J','sent')")"
  check "T18 cancelled job: agent 'failed' is refused (lease_lost)" "lease_lost" "$(q -c "select pt.finish('$J','failed')")"
  check "T18 cancelled job: mark_printing is refused (lease_lost)" "lease_lost" "$(q -c "select pt.mark_printing('$J')")"
  check "T18 cancelled job stays cancelled" "cancelled" "$(status $J)"
fi

# T19 a refunded order whose job is already printing stays visible as such (the owner notice reads this)
drain
read O J < <(order_job t19)
q -c "select (pt.claim() is not null)" >/dev/null; q -c "select pt.mark_printing('$J')" >/dev/null; q -c "select pt.refund('$O')" >/dev/null
check "T19 refunded order with a job already printing is detectable" "refunded|printing" "$(q -c "select o.payment_status || '|' || j.status from public.orders o join public.print_jobs j on j.order_id=o.id where o.id='$O'")"


echo
echo "RESULT mode=$MODE pass=$PASS fail=$FAIL"
[ "$FAIL" -gt 0 ] && printf 'failed: %s\n' "${FAILED[@]}"
if [ "$MODE" = proposal ]; then [ "$FAIL" -eq 0 ]; else exit 0; fi
