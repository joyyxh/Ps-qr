#!/usr/bin/env bash
# THROWAWAY LOCAL/CI DATABASES ONLY (socket dir, 127.0.0.1 or localhost; superuser). Never a hosted database.
# Tests the documented backup-and-restore recovery (docs/STAGING_READINESS_PACKAGE.md, pg_dump -Fc then pg_restore):
#   1. build a staging-shaped database (0001-0010, 0018-0022, ledger of 16 rows) with synthetic rows,
#   2. take the backup, then change the database (apply S1 0015-0017 plus their ledger rows, add and edit rows),
#   3. restore the backup into a NEW database and prove it equals the pre-change state in three ways:
#      schema roll-up (schema_fingerprint_rollup.sql), data (row digests + whole-database data-only dump hash), ledger (exact rows + hash),
#   4. prove the restored copy is a usable base: S1 applies again, and the ledger-aware rollback runs on it.
# usage: run_restore_fingerprint.sh <host-or-socket-dir> <port>
set -uo pipefail
HOST="${1:?host}"; PORT="${2:?port}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
W="$(mktemp -d)"; PASS=0; FAIL=0
SRC=rs_src; DST=rs_restored; DST2=rs_restored2
trap 'for d in $SRC $DST $DST2; do psql -X -Atq -d postgres -c "drop database if exists $d" >/dev/null 2>&1; done; rm -rf "$W"' EXIT
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }; bad(){ echo "FAIL  $1   [$2]"; FAIL=$((FAIL+1)); }
echo "server: $(psql -X -Atq -d postgres -c 'show server_version')   client: $(psql -V)   pg_dump: $(pg_dump --version)"
RU="$ROOT/supabase/deploy/approval/schema_fingerprint_rollup.sql"; DG="$ROOT/supabase/deploy/owner_catch_up/digests.sql"
schema(){ psql -X -d "$1" -Atq -f "$RU" | md5sum | cut -c1-12; }
rows()  { psql -X -d "$1" -Atq -f "$DG" | md5sum | cut -c1-12; }
ledger(){ psql -X -d "$1" -Atc "select count(*)||' '||md5(coalesce(string_agg(version||':'||name,',' order by version),'')) from supabase_migrations.schema_migrations"; }
datadump(){ pg_dump --no-owner --data-only -d "$1" | grep -v '^\\\(un\)\?restrict' | md5sum | cut -c1-12; }
full(){ pg_dump --no-owner -d "$1" | grep -v '^\\\(un\)\?restrict' | md5sum | cut -c1-12; }
q(){ psql -X -q -v ON_ERROR_STOP=1 -d "$1" "${@:2}" >/dev/null; }

"$ROOT/supabase/tests/rollback_s1/build_db.sh" $SRC start yes >/dev/null 2>&1 || { echo "BUILD FAILED" >&2; exit 3; }
# synthetic data in tables that exist before S1 (a shop, an order, an item, a file); fixed ids so digests are stable
q $SRC -f "$ROOT/supabase/seed/demo_seed.sql" 2>/dev/null || true
q $SRC -f "$ROOT/supabase/deploy/owner_catch_up/rehearsal_data.sql" 2>/dev/null || true
N_ORDERS=$(psql -X -d $SRC -Atc "select count(*) from public.orders")
[ "${N_ORDERS:-0}" -ge 1 ] && ok "R00 the source database holds synthetic data ($N_ORDERS order rows)" || bad R00 "no synthetic rows were created"
S0=$(schema $SRC); R0=$(rows $SRC); L0=$(ledger $SRC); D0=$(datadump $SRC); F0=$(full $SRC)
echo "   source before backup: schema=$S0 rows=$R0 ledger='$L0' data=$D0 full=$F0"
[ "${L0%% *}" = 16 ] && ok "R01 the ledger holds the 16 expected staging rows" || bad R01 "$L0"

pg_dump -Fc --no-owner -d $SRC -f "$W/backup.dump" && pg_restore --list "$W/backup.dump" > "$W/backup.toc" && [ -s "$W/backup.toc" ] && ok "R02 backup written and its table of contents reads end to end" || bad R02 "dump or list failed"
sha256sum "$W/backup.dump" > "$W/backup.sha256" && sha256sum -c "$W/backup.sha256" >/dev/null 2>&1 && ok "R03 backup checksum verifies" || bad R03 "checksum"
grep -q "schema_migrations" "$W/backup.toc" && ok "R04 the backup contains the migration ledger table" || bad R04 "ledger table not in the dump"

# change the source: S1 plus its ledger rows, an edited row, a new row, a deleted ledger-neutral row
for p in 0015 0016 0017; do q $SRC -f "$(ls "$ROOT"/supabase/migrations/${p}_*.sql)"; done
q $SRC -c "insert into supabase_migrations.schema_migrations(version,name) values('20261203141000','licence_foundation'),('20261203142000','licence_admin_rpcs'),('20261203143000','licence_admin_read_rpcs')"
q $SRC -c "update public.customer_files set original_name = original_name || '-edited'" || { echo "setup edit failed" >&2; exit 3; }
q $SRC -c "insert into public.orders (shop_id, tracking_code, status, total_paise) select shop_id,'AFTERBKP01','pending',100 from public.orders limit 1" || { echo "setup insert failed" >&2; exit 3; }
S1=$(schema $SRC); L1=$(ledger $SRC); R1=$(rows $SRC)
[ "$S1" != "$S0" ] && [ "$L1" != "$L0" ] && [ "$R1" != "$R0" ] && ok "R05 the source really changed (schema, ledger and rows all differ), so the comparison is not vacuous" || bad R05 "unchanged: $S1/$L1/$R1"

# restore into a NEW database
psql -X -q -d postgres -c "create database $DST" >/dev/null
pg_restore --no-owner -d $DST "$W/backup.dump" 2>"$W/restore.err"; RC=$?
[ "$RC" = 0 ] && ok "R06 pg_restore exits 0" || { bad R06 "exit $RC: $(head -3 "$W/restore.err" | tr '\n' ' ')"; }
[ "$(schema $DST)" = "$S0" ] && ok "R07 restored schema roll-up equals the pre-change schema" || bad R07 "$(schema $DST) vs $S0"
[ "$(rows $DST)" = "$R0" ] && ok "R08 restored row digests equal the pre-change rows" || bad R08 "$(rows $DST) vs $R0"
[ "$(ledger $DST)" = "$L0" ] && ok "R09 restored ledger equals the pre-change ledger (16 rows, same hash, no S1 rows)" || bad R09 "$(ledger $DST) vs $L0"
[ "$(datadump $DST)" = "$D0" ] && ok "R10 whole-database data-only dump hash equals the pre-change data" || bad R10 "$(datadump $DST) vs $D0"
[ "$(full $DST)" = "$F0" ] && ok "R11 full schema+data dump hash equals the pre-change database" || bad R11 "$(full $DST) vs $F0"
[ "$(psql -X -d $DST -Atc "select count(*) from public.orders where tracking_code='AFTERBKP01'")" = 0 ] && ok "R12 a row created after the backup is absent from the restored copy" || bad R12 "post-backup row present"
# restoring is repeatable and does not touch the source
psql -X -q -d postgres -c "create database $DST2" >/dev/null
pg_restore --no-owner -d $DST2 "$W/backup.dump" 2>/dev/null; [ "$(full $DST2)" = "$F0" ] && ok "R13 a second restore of the same backup gives the same fingerprint" || bad R13 "second restore differs"
[ "$(schema $SRC)" = "$S1" ] && [ "$(ledger $SRC)" = "$L1" ] && ok "R14 the source database was not modified by the restore" || bad R14 "source changed"
# restored copy is a usable base
for p in 0015 0016 0017; do q $DST -f "$(ls "$ROOT"/supabase/migrations/${p}_*.sql)" || bad "R15 $p failed on the restored copy" "apply"; done
[ "$(schema $DST | cut -c1-12)" = "$S1" ] && ok "R15 S1 applies to the restored copy and gives the same schema as on the original" || bad R15 "S1 schema differs"
# ledger behaviour after a schema-only rollback: rollback must not leave the schema and ledger disagreeing silently
python3 -I "$ROOT/supabase/tests/rollback_s1/fill_template.py" postgres "$W/w.sql"
q $DST -c "insert into supabase_migrations.schema_migrations(version,name) values('20261203141000','licence_foundation'),('20261203142000','licence_admin_rpcs'),('20261203143000','licence_admin_read_rpcs')"
psql -X -d $DST -v ON_ERROR_STOP=1 -f "$W/w.sql" >/dev/null 2>&1
[ "$(schema $DST)" = "$S0" ] && [ "$(ledger $DST)" = "$L0" ] && ok "R16 ledger-aware rollback on the restored copy returns schema AND ledger to the backup state" || bad R16 "$(schema $DST)/$(ledger $DST)"
echo "== restore fingerprint tests: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
