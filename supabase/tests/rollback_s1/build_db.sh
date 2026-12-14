#!/usr/bin/env bash
# THROWAWAY LOCAL/CI DATABASE ONLY. usage: build_db.sh <db> <start|s1a|s1b|s1c> <yes|no>
# Builds: shims + migrations 0001-0010, 0018-0022 (the staging schema before S1), a ledger table holding the real
# staging ledger of 2026-12-06 (ledger_baseline.csv), then optionally S1 steps (0015, 0016, 0017), with or without ledger rows.
set -euo pipefail
db=$1; stage=$2; led=$3
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
case "${PGHOST:-}" in 127.0.0.1|localhost|/*) ;; *) echo "refusing: local host or socket only" >&2; exit 2;; esac
psql -X -q -d postgres -c "drop database if exists $db" -c "create database $db" >/dev/null
q() { psql -X -q -v ON_ERROR_STOP=1 -d "$db" "$@" >/dev/null; }
q -f "$ROOT/supabase/tests/base/00_base_platform_shims.sql"
for p in 0001 0002 0003 0004 0005 0006 0007 0008 0009 0010 0018 0019 0020 0021 0022; do
  for f in "$ROOT"/supabase/migrations/${p}_*.sql; do [ -f "$f" ] && q -f "$f"; done
done
q -c "create schema if not exists supabase_migrations; create table if not exists supabase_migrations.schema_migrations(version text primary key, statements text[], name text, created_by text, idempotency_key text unique, rollback text[]);"
while IFS=, read -r v n; do q -c "insert into supabase_migrations.schema_migrations(version,name) values('$v','$n')"; done < "$HERE/ledger_baseline.csv"
case $stage in s1a) steps="0015";; s1b) steps="0015 0016";; s1c) steps="0015 0016 0017";; *) steps="";; esac
i=0
for p in $steps; do
  q -f "$(ls "$ROOT"/supabase/migrations/${p}_*.sql)"
  if [ "$led" = yes ]; then
    n=$(case $p in 0015) echo licence_foundation;; 0016) echo licence_admin_rpcs;; 0017) echo licence_admin_read_rpcs;; esac)
    i=$((i+1)); q -c "insert into supabase_migrations.schema_migrations(version,name) values('2026120314${i}000','$n')"
  fi
done
