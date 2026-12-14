#!/usr/bin/env bash
# THROWAWAY LOCAL/CI DATABASE ONLY (socket dir, 127.0.0.1 or localhost; superuser). Never a hosted database.
# Full test kit for the ledger-aware S1 (0015-0017) rollback template v5. Synthetic data only.
# usage: run_rollback_s1.sh <host-or-socket-dir> <port>
# Tests: apply -> rollback -> re-apply at every S1 step with and without ledger rows, ledger consistency (exact rows,
# count, SHA-256), data preservation (existing licence data refuses), repeatability, external-dependency refusals
# (views, functions, FKs, defaults, policies, triggers, partitioning/inheritance, routine source text, pg_cron),
# ledger tampering, role/privilege/RLS refusals, lock timeout and clean retry.
# The OID-collision tests need a cluster you own (pg_resetwal): see collision_local.sh. Not run in CI.
set -uo pipefail
HOST="${1:?host}"; PORT="${2:?port}"
case "$HOST" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
export PGHOST="$HOST" PGPORT="$PORT" PGUSER=postgres
W="$(mktemp -d)"; RU="$ROOT/supabase/deploy/approval/schema_fingerprint_rollup.sql"
PASS=0; FAIL=0
trap 'for d in lg_start lg_t lg_f lg_s; do psql -X -Atq -d postgres -c "drop database if exists $d" >/dev/null 2>&1; done; psql -X -Atq -d postgres -c "drop role if exists lg_own" -c "drop role if exists lg_other" >/dev/null 2>&1; rm -rf "$W"' EXIT
echo "server: $(psql -X -Atq -d postgres -c 'show server_version')   client: $(psql -V)"
build() { "$HERE/build_db.sh" "$@" >/dev/null 2>&1 || { echo "BUILD FAILED $*" >&2; exit 3; }; }
fp() { pg_dump --no-owner -d "$1" | grep -v '^\\\(un\)\?restrict' | md5sum | cut -c1-10; }
# runs a filled wrapper; prints the first ERROR/DETAIL lines (empty if it ran clean)
run() { psql -X -d "$1" -v ON_ERROR_STOP=1 -f "${2:-$W/w.sql}" 2>&1 | grep -E "ERROR|DETAIL" | sed 's/^psql:[^ ]* //;s/NOTICE:  //;s/ERROR:  //;s/(.*sha256.*//;s/ledger equals.*//' | cut -c1-200 | head -2 | tr '\n' ' '; }
ok()   { echo "PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "FAIL  $1   [$2]"; FAIL=$((FAIL+1)); }
sig2() { echo "$(psql -X -d "$1" -Atq -f "$RU" | md5sum) $(psql -X -d "$1" -Atc "select string_agg(version||':'||name,',' order by version) from supabase_migrations.schema_migrations" | md5sum)"; }
python3 -I "$HERE/fill_template.py" postgres "$W/w.sql"
python3 -I "$HERE/fill_template.py" lg_own "$W/w_own.sql"
build lg_start start yes; START=$(fp lg_start); START2=$(sig2 lg_start)

# rolls back cleanly to START
roll() { # id name stage ledger
  build lg_t "$3" "$4"; local r; r=$(run lg_t)
  if [ -z "$r" ] && [ "$(fp lg_t)" = "$START" ] && [ "$(sig2 lg_t)" = "$START2" ]; then ok "$1 $2"; else bad "$1 $2" "$r"; fi
}
roll S01 "rollback after 0015, ledger rows present" s1a yes; roll S02 "rollback after 0015, no ledger rows" s1a no
roll S03 "rollback after 0016, ledger rows present" s1b yes; roll S04 "rollback after 0016, no ledger rows" s1b no
roll S05 "rollback after 0017, ledger rows present" s1c yes; roll S06 "rollback after 0017, no ledger rows" s1c no
r=$(run lg_t); if [ -z "$r" ] && [ "$(fp lg_t)" = "$START" ]; then ok "S07 repeat on a rolled-back database is a harmless no-op"; else bad S07 "$r"; fi
# re-apply after rollback gives the same S1 state as the first application, and the ledger shows no stale S1 row
build lg_s s1c yes; S1FP=$(sig2 lg_s | cut -d' ' -f1)
run lg_t >/dev/null
for p in 0015 0016 0017; do psql -X -q -v ON_ERROR_STOP=1 -d lg_t -f "$(ls "$ROOT"/supabase/migrations/${p}_*.sql)" >/dev/null 2>&1; done
if [ "$(sig2 lg_t | cut -d' ' -f1)" = "$S1FP" ]; then ok "S09 re-applying 0015-0017 after the rollback gives the same schema as the first application"; else bad S09 "roll-up differs"; fi
left=$(psql -X -d lg_t -Atc "select count(*) from supabase_migrations.schema_migrations where name like 'licence_%'")
[ "$left" = 0 ] && ok "S10 after rollback and a manual re-apply the ledger holds no misleading S1 row (0 licence rows; the apply path records its own)" || bad S10 "licence rows=$left"
build lg_t start yes
psql -X -q -d lg_t -c "insert into supabase_migrations.schema_migrations(version,name) values('20261203141000','licence_foundation'),('20261203142000','licence_admin_rpcs'),('20261203143000','licence_admin_read_rpcs')"
r=$(run lg_t); if [ -z "$r" ] && [ "$(fp lg_t)" = "$START" ]; then ok "S08 S1 ledger rows present but no S1 objects: rows removed, state = START"; else bad S08 "$r"; fi

# must refuse and change nothing
refuse() { # id name setup-sql [wrapper-file]
  build lg_f s1c yes
  if [ -n "$3" ]; then psql -X -q -d lg_f -v ON_ERROR_STOP=1 -c "$3" >/dev/null 2>&1 || { bad "$1 $2" "SETUP FAILED"; return; }; fi
  local pre r; pre=$(fp lg_f); r=$(run lg_f "${4:-$W/w.sql}")
  if [ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ]; then ok "$1 $2 (refused, nothing changed)"; else bad "$1 $2" "msg=[$r] changed=$([ "$(fp lg_f)" = "$pre" ] && echo no || echo YES)"; fi
}
refuse F01 "external view on a licence table" "create view public.ext_v as select * from public.licence_coverages"
refuse F02 "external function with a licence row type" "create function public.ext_f(c public.licence_coverages) returns int language sql as 'select 1'"
refuse F03 "external foreign key to a licence table" "create table public.ext_fk(u uuid references public.platform_admins(user_id))"
refuse F04 "external column default calls a licence function" "create table public.ext_d(b bytea default public.licence_hash_null())"
refuse F05 "external policy on shops calls a licence function" "create policy ext_p on public.shops for select using (public.shop_licence_status(id) is not null)"
refuse F06 "external trigger uses a licence trigger function" "create table public.ext_tr(i int); create trigger ext_t before insert on public.ext_tr for each row execute function public.shop_licence_meta_guard()"
awk '/^-- Guard D/{skip=1} /^-- Drops:/{skip=0} !skip' "$W/w.sql" > "$W/w_noD.sql"
refuse F07 "guards D and E removed, view present: PostgreSQL itself refuses" "create view public.ext_v as select * from public.licence_coverages" "$W/w_noD.sql"
refuse E01 "external plpgsql function calls an S1 function by name" "create function public.ext_p1() returns int language plpgsql as 'begin return length(public.licence_hash_null()); end'"
refuse E02 "external dynamic SQL with the name concatenated" "create function public.ext_p2() returns void language plpgsql as \$f\$begin execute 'select public.licence_'||'hash_null()'; end\$f\$"
refuse E03 "external SQL-language string-body function" "create function public.ext_p3(x text) returns uuid language sql as 'select public.licence_try_uuid(x)'"
refuse E04 "external function calls an S1 function without the licence prefix" "create function public.ext_p4() returns boolean language plpgsql as 'begin return public.is_platform_admin(); end'"
refuse E05 "pg_cron-style job mentions an S1 function" "create schema cron; create table cron.job(jobid int, command text); insert into cron.job values (1,'select public.shop_licence_status(null)')"
build lg_f s1c yes; psql -X -q -d lg_f -c "create function public.ext_p5() returns void language plpgsql as \$f\$begin execute 'select public.li'||'cence_hash_null()'; end\$f\$"
r=$(run lg_f); n=$(psql -X -d lg_f -Atc "select count(*) from pg_class where relname like 'licence%' and relkind='r'")
[ -z "$r" ] && [ "$n" = 0 ] && ok "E06 KNOWN LIMIT: a name built from fragments cannot be detected; rollback proceeds and the external function remains (documented)" || bad E06 "$r n=$n"
refuse L01 "unexpected extra ledger row" "insert into supabase_migrations.schema_migrations(version,name) values('20261203999999','unexpected')"
refuse L02 "missing baseline ledger row" "delete from supabase_migrations.schema_migrations where name='customer_files'"
refuse L03 "S1 ledger row with an unrecorded version" "update supabase_migrations.schema_migrations set version='20261203149999' where name='licence_admin_rpcs'"
refuse L04 "user trigger on the ledger" "create function public.lg_tg() returns trigger language plpgsql as 'begin return new; end'; create trigger lg_t after delete on supabase_migrations.schema_migrations for each row execute function public.lg_tg()"
refuse D01 "existing licence data is never deleted" "insert into public.licence_config(key,value) values('x','y')"
sed "s/current_user <> 'postgres'/current_user <> 'someone_else'/" "$W/w.sql" > "$W/w_role.sql"
refuse P01 "wrong executing role (guard)" "" "$W/w_role.sql"
build lg_f s1c yes; psql -X -q -d postgres -c "drop role if exists lg_other" -c "create role lg_other superuser"; pre=$(fp lg_f)
r=$(psql -X -d lg_f -v ON_ERROR_STOP=1 -c "set role lg_other" -f "$W/w.sql" 2>&1 | grep ERROR | head -1)
[ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ] && ok "P02 actual role switch refused, nothing changed" || bad P02 "$r"
mkown() { psql -X -q -d "$1" <<'SQL'
do $$ begin if not exists (select 1 from pg_roles where rolname='lg_own') then create role lg_own nologin; end if; end $$;
grant usage, create on schema public to lg_own; grant usage on schema supabase_migrations to lg_own;
do $$ declare r record; begin
 for r in select tablename from pg_tables where schemaname='public' loop execute format('alter table public.%I owner to lg_own', r.tablename); end loop;
 for r in select p.oid::regprocedure f from pg_proc p where pronamespace='public'::regnamespace and not exists (select 1 from pg_depend e where e.objid=p.oid and e.deptype='e') loop execute format('alter function %s owner to lg_own', r.f); end loop; end $$;
SQL
}
asown() { psql -X -d lg_f -v ON_ERROR_STOP=1 -c "set role lg_own" -f "$W/w_own.sql" 2>&1; }
build lg_f s1c yes; mkown lg_f; psql -X -q -d lg_f -c "grant select on supabase_migrations.schema_migrations to lg_own"; pre=$(fp lg_f)
r=$(asown | grep ERROR | head -1); [ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ] && ok "P03 non-superuser owner without DELETE on the ledger: refused, nothing changed" || bad P03 "$r"
psql -X -q -d lg_f -c "grant delete on supabase_migrations.schema_migrations to lg_own" -c "do \$\$ declare r record; begin for r in select tablename from pg_tables where schemaname='public' and tablename like 'licence%' loop execute format('alter table public.%I owner to postgres', r.tablename); end loop; end \$\$"; pre=$(fp lg_f)
r=$(asown | grep ERROR | head -1); [ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ] && ok "P04 DELETE allowed but not owner of the licence tables: refused, nothing changed" || bad P04 "$r"
build lg_f s1c yes; mkown lg_f; psql -X -q -d lg_f -c "alter table supabase_migrations.schema_migrations owner to lg_own"
r=$(asown | grep -E "ERROR" | head -1); psql -X -q -d lg_f -c "alter table supabase_migrations.schema_migrations owner to postgres" 2>/dev/null
[ -z "$r" ] && [ "$(sig2 lg_f)" = "$START2" ] && ok "P05 non-superuser owner role runs the full rollback: roll-up and ledger = START" || bad P05 "$r"
build lg_f s1c yes; mkown lg_f
psql -X -q -d lg_f -c "alter table supabase_migrations.schema_migrations owner to lg_own; grant all on supabase_migrations.schema_migrations to lg_own; alter table supabase_migrations.schema_migrations enable row level security; alter table supabase_migrations.schema_migrations force row level security"; pre=$(fp lg_f)
r=$(asown | grep ERROR | head -1); [ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ] && ok "P06 forced RLS on the ledger for a non-bypass role: refused, nothing changed" || bad P06 "$r"
build lg_f s1c yes; pre=$(fp lg_f)
(psql -X -q -d lg_f -c "begin; lock table public.licence_config in access share mode; select pg_sleep(10); commit" >/dev/null 2>&1 &); sleep 1
s=$(date +%s); r=$(run lg_f); w=$(( $(date +%s)-s ))
[ -n "$r" ] && [ "$(fp lg_f)" = "$pre" ] && ok "K01 a lock held by another session: gives up after the lock timeout (${w}s), nothing changed" || bad K01 "$r"
sleep 10; r=$(run lg_f); [ -z "$r" ] && [ "$(fp lg_f)" = "$START" ] && ok "R01 clean retry after the lock is released: state = START" || bad R01 "$r"

# partitioning / inheritance (Guard D1)
refuse G01 "external PARTITIONED table (with a partition) has an FK to an S1 table" "create table public.ext_part(id int, u uuid references public.platform_admins(user_id)) partition by range(id); create table public.ext_part_1 partition of public.ext_part for values from (0) to (10)"
refuse G02 "external partitioned table, column default calls an S1 function" "create table public.ext_part2(id int, b bytea default public.licence_hash_null()) partition by range(id); create table public.ext_part2_1 partition of public.ext_part2 for values from (0) to (10)"
refuse G03 "external partitioned table, partitioned index on an S1 immutable function" "create table public.ext_part3(id int, t text) partition by range(id); create table public.ext_part3_1 partition of public.ext_part3 for values from (0) to (10); create index ext_part3_ix on public.ext_part3 (public.licence_hash_text(t))"
refuse G04 "external partitioned table, CHECK calls an S1 function (inherited by the partition)" "create table public.ext_part4(id int, t text, check (public.licence_hash_text(t) is not null)) partition by range(id); create table public.ext_part4_1 partition of public.ext_part4 for values from (0) to (10)"
refuse G05 "external table INHERITS from an S1 table" "create table public.ext_child() inherits (public.licence_config)"
refuse G06 "an S1 table attached as a PARTITION of an external table" "create table public.ext_parent(key text, value text) partition by list (key); alter table public.ext_parent attach partition public.licence_config for values in ('x')"

echo "== S1 rollback kit on server $(psql -X -Atq -d postgres -c 'show server_version'): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && [ "$PASS" -ge 40 ]
