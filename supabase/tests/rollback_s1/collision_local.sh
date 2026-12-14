#!/usr/bin/env bash
# THROWAWAY CLUSTER ONLY. Needs a PostgreSQL cluster YOU OWN and can stop (it rewrites the OID counter with pg_resetwal).
# Run in CI on PostgreSQL 17 by owner-catch-up-rehearsal.yml (a private cluster the job creates with initdb; never the service container).
# usage: PGDATA=<dir> PGBIN=<bin dir> START_CMD='<command that starts the cluster>' [RUN_AS_SELF=1] collision_local.sh <socket-dir> <port>
# RUN_AS_SELF=1: the cluster belongs to the current user (CI); otherwise pg_ctl and pg_resetwal run as the postgres OS user (local).
# Proves Guard D pairs every OID with its catalog: (C01) an external policy whose pg_policy oid equals an S1 function's
# pg_proc oid must still be refused; (C02) an external function whose pg_proc oid equals an S1 table's pg_class oid, with an
# external view on it, must NOT block the rollback (no false refusal) and the external objects must survive.
set -uo pipefail
echo "server: $(psql -X -Atq -h "${1:?socket dir}" -p "${2:?port}" -U postgres -d postgres -c 'show server_version' 2>&1)"
HOST="${1:?socket dir}"; PORT="${2:?port}"; : "${PGDATA:?}" "${PGBIN:?}" "${START_CMD:?}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
W="$(mktemp -d)"; PASS=0; FAIL=0
python3 -I "$HERE/fill_template.py" postgres "$W/w.sql"
fp() { pg_dump --no-owner -d "$1" | grep -v '^\\\(un\)\?restrict' | md5sum | cut -c1-10; }
run() { psql -X -d "$1" -v ON_ERROR_STOP=1 -f "$W/w.sql" 2>&1 | grep -E "ERROR|DETAIL" | cut -c1-200 | head -2 | tr '\n' ' '; }
asdb() { if [ "${RUN_AS_SELF:-0}" = 1 ]; then bash -c "$1"; else su postgres -c "$1"; fi; }
setoid() { asdb "$PGBIN/pg_ctl -D $PGDATA stop -m fast" >/dev/null 2>&1; asdb "$PGBIN/pg_resetwal -o $1 -D $PGDATA" >/dev/null 2>&1 || echo "resetwal failed" >&2; bash -c "$START_CMD" >/dev/null 2>&1; sleep 2; }
iso() { { echo "begin;"; sed -n '/^-- The approved S1 object set/,/^-- Guard E (/p' "$W/w.sql" | sed '$d'; echo "select 'GUARD_D_PASSED';"; echo "rollback;"; } > "$W/iso.sql"
  psql -X -d "$1" -v ON_ERROR_STOP=1 -At -f "$W/iso.sql" 2>&1 | grep -E "GUARD_D_PASSED|ERROR" | head -1; }
chk() { if [ "$2" = ok ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1  [$3]"; FAIL=$((FAIL+1)); fi; }
trap 'setoid 3000000; psql -X -Atq -d postgres -c "drop database if exists lg_c1" -c "drop database if exists lg_c2" >/dev/null 2>&1; rm -rf "$W"' EXIT
collide() { W_OID=$1; db=$2; sql=$3; c=$4; setoid "$W_OID"; psql -X -q -d "$db" -v ON_ERROR_STOP=1 -c "$sql" >/dev/null 2>&1 || return 1; [ "$(psql -X -d "$db" -Atc "$c")" = "$W_OID" ]; }
"$HERE/build_db.sh" lg_c1 s1c yes >/dev/null 2>&1
P=$(psql -X -d lg_c1 -Atc "select 'public.shop_licence_status(uuid)'::regprocedure::oid")
if collide "$P" lg_c1 "create policy ext_p on public.shops for select using (public.shop_licence_status(id) is not null)" "select oid from pg_policy where polname='ext_p'"; then
  setoid 3000000; pre=$(fp lg_c1); g=$(iso lg_c1); r=$(run lg_c1)
  case "$g" in *ERROR*) chk "C01a Guard D alone refuses despite the OID collision" ok;; *) chk C01a bad "$g";; esac
  [ -n "$r" ] && [ "$(fp lg_c1)" = "$pre" ] && chk "C01b full template refuses and changes nothing" ok || chk C01b bad "$r"
else chk "C01 collision could not be constructed" bad ""; fi
"$HERE/build_db.sh" lg_c2 s1c yes >/dev/null 2>&1
T=$(psql -X -d lg_c2 -Atc "select 'public.licence_config'::regclass::oid")
if collide "$T" lg_c2 "create function public.ext_c2() returns int language sql immutable as 'select 1'" "select oid from pg_proc where proname='ext_c2'"; then
  setoid 3000000; psql -X -q -d lg_c2 -c "create view public.ext_v2 as select public.ext_c2() as x"
  g=$(iso lg_c2); r=$(run lg_c2)
  case "$g" in *GUARD_D_PASSED*) chk "C02a Guard D alone does not falsely refuse" ok;; *) chk C02a bad "$g";; esac
  n=$(psql -X -d lg_c2 -Atc "select count(*) from pg_class where relname like 'licence%' and relkind='r'"); v=$(psql -X -d lg_c2 -Atc "select x from public.ext_v2")
  [ -z "$r" ] && [ "$n" = 0 ] && [ "$v" = 1 ] && chk "C02b rollback succeeds, external function and view survive" ok || chk C02b bad "$r n=$n v=$v"
else chk "C02 collision could not be constructed" bad ""; fi
echo "== collision tests: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
