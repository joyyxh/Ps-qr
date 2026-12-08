-- Ledger-aware rollback of S1 (0015-0017), template v5. NOT APPROVED TO RUN against any hosted database. Test kit: supabase/tests/rollback_s1/ (42 cases, run on PostgreSQL 16 locally and on PostgreSQL 17 by the CI job 'Owner catch-up rehearsal (PostgreSQL 17)'; see FINAL_HANDOVER.md for the run). Double-angle-bracket placeholders are filled by fill_template.py.
-- Run on a direct connection as ONE transaction (BEGIN/COMMIT are inside). Never through apply_migration.
-- Placeholders, all filled from the fresh pre-S1 read and the post-S1 ledger read, never from memory:
--   <<EXPECTED_ROLE>>      the role recorded at baseline (select current_user)
--   <<BASELINE_ROWS>>      every pre-S1 ledger row as ('version','name'),... (exact rows, not a digest)
--   <<BASELINE_COUNT>>     number of those rows
--   <<BASELINE_SHA256>>    sha256 hex of string_agg(version||':'||name, ',' order by version) over those rows
--   <<S1_PAIRS>>           the three S1 ledger rows as ('version','name'),... read after each S1 step
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';

create temp table baseline(version text primary key, name text not null) on commit drop;
insert into baseline values <<BASELINE_ROWS>>;
create temp table s1_pairs(version text primary key, name text not null) on commit drop;
insert into s1_pairs values <<S1_PAIRS>>;

-- Guard A: executing role, ledger access, no triggers on the ledger, no row-level security that this role cannot bypass.
do $$
declare owner_name text; n int;
begin
  if current_user <> '<<EXPECTED_ROLE>>' then
    raise exception 'running as %, expected <<EXPECTED_ROLE>>', current_user;
  end if;
  select pg_get_userbyid(c.relowner) into owner_name from pg_class c where c.oid = 'supabase_migrations.schema_migrations'::regclass;
  raise notice 'role %, ledger owner %', current_user, owner_name;
  if not has_table_privilege(current_user, 'supabase_migrations.schema_migrations', 'SELECT')
     or not has_table_privilege(current_user, 'supabase_migrations.schema_migrations', 'DELETE') then
    raise exception 'role % lacks SELECT or DELETE on the migration ledger', current_user;
  end if;
  select count(*) into n from pg_trigger where tgrelid = 'supabase_migrations.schema_migrations'::regclass and not tgisinternal;
  if n > 0 then raise exception 'the migration ledger has % user trigger(s)', n; end if;
  -- Row-level security could hide or block ledger rows for this role: abort unless this role bypasses it.
  if exists (select 1 from pg_class c
              where c.oid = 'supabase_migrations.schema_migrations'::regclass
                and (c.relrowsecurity or c.relforcerowsecurity)
                and not exists (select 1 from pg_roles r where r.rolname = current_user and (r.rolsuper or r.rolbypassrls))) then
    raise exception 'row-level security is enabled on the migration ledger and role % does not bypass it', current_user;
  end if;
end $$;

-- Guard B: before any drop, the ledger minus the three expected S1 rows must equal the baseline exactly.
do $$
declare extra text; missing text;
begin
  select string_agg(m.version||':'||m.name, ', ') into extra
    from supabase_migrations.schema_migrations m
   where not exists (select 1 from baseline b where b.version=m.version and b.name=m.name)
     and not exists (select 1 from s1_pairs s where s.version=m.version and s.name=m.name);
  select string_agg(b.version||':'||b.name, ', ') into missing
    from baseline b
   where not exists (select 1 from supabase_migrations.schema_migrations m where m.version=b.version and m.name=b.name);
  if extra is not null or missing is not null then
    raise exception 'ledger differs from baseline before rollback: unexpected [%], missing [%]', extra, missing;
  end if;
end $$;

-- Guard C: refuse to drop licence tables that hold data.
do $$
declare t text; n bigint; total bigint := 0;
begin
  foreach t in array array['licence_audit_log','licence_config','licence_coverages','licence_denial_windows',
                           'licence_denials','licence_requests','platform_admins','shop_licence_meta'] loop
    if to_regclass('public.' || t) is not null then
      execute format('select count(*) from public.%I', t) into n;
      total := total + n;
    end if;
  end loop;
  if total > 0 then raise exception 'licence tables hold % row(s): export them first, then re-run', total; end if;
end $$;

-- The approved S1 object set (single source of truth for the guard and the drops).
create temp table s1_tables(sig text) on commit drop;
insert into s1_tables values ('public.licence_audit_log'),('public.licence_config'),('public.licence_coverages'),
  ('public.licence_denial_windows'),('public.licence_denials'),('public.licence_requests'),
  ('public.platform_admins'),('public.shop_licence_meta');
create temp table s1_indexes(sig text) on commit drop;
insert into s1_indexes values ('public.shops_name_pattern_idx'),('public.shops_slug_pattern_idx');
create temp table s1_funcs(sig text) on commit drop;
insert into s1_funcs values
  ('public.licence_admin_snapshot(public.licence_coverages)'),
  ('public.admin_search_shops(text,integer)'),
  ('public.admin_shop_audit(uuid,timestamp with time zone,uuid,integer)'),
  ('public.admin_shop_licence(uuid)'),
  ('public.is_platform_admin()'),
  ('public.licence_admin_allowed_keys(text)'),
  ('public.licence_admin_canonical_bytes(text,uuid,uuid,bigint,boolean,text,text,text,uuid,timestamp with time zone,timestamp with time zone,boolean)'),
  ('public.licence_admin_core(text,uuid,jsonb)'),
  ('public.licence_admin_deny(text,text,uuid,uuid)'),
  ('public.licence_admin_extend(uuid,jsonb)'),
  ('public.licence_admin_grant(uuid,jsonb)'),
  ('public.licence_admin_overlaps(uuid,text,timestamp with time zone,timestamp with time zone,uuid)'),
  ('public.licence_admin_plan_grant(text,timestamp with time zone,timestamp with time zone,boolean,timestamp with time zone)'),
  ('public.licence_admin_read_gate(text)'),
  ('public.licence_admin_reject(text)'),
  ('public.licence_admin_replace(uuid,jsonb)'),
  ('public.licence_admin_replay_result(uuid,text,uuid,bigint)'),
  ('public.licence_admin_revoke(uuid,jsonb)'),
  ('public.licence_audit_log_guard()'),
  ('public.licence_backdate_window_days()'),
  ('public.licence_calendar_end(timestamp with time zone,text)'),
  ('public.licence_canon_text(text)'),
  ('public.licence_coverages_guard()'),
  ('public.licence_denial_windows_guard()'),
  ('public.licence_denials_guard()'),
  ('public.licence_hash_bool(boolean)'),
  ('public.licence_hash_field(integer,bytea)'),
  ('public.licence_hash_int(bigint)'),
  ('public.licence_hash_null()'),
  ('public.licence_hash_text(text)'),
  ('public.licence_hash_ts(timestamp with time zone)'),
  ('public.licence_hash_uuid(uuid)'),
  ('public.licence_lock_shop(uuid,text)'),
  ('public.licence_parse_instant(text)'),
  ('public.licence_requests_guard()'),
  ('public.licence_try_uuid(text)'),
  ('public.shop_licence_meta_guard()'),
  ('public.shop_licence_state(uuid,timestamp with time zone)'),
  ('public.shop_licence_status(uuid)')
;

-- Guard D: the approved S1 object set as (catalog, oid) pairs. An OID is only unique within one catalog, so every
-- comparison below pairs the oid with its catalog (pg_depend.classid / refclassid), never an oid alone.
create temp table s1_objs(classid oid not null, objid oid not null, primary key (classid, objid)) on commit drop;
insert into s1_objs select 'pg_class'::regclass::oid, to_regclass(sig)::oid     from s1_tables  where to_regclass(sig) is not null;
insert into s1_objs select 'pg_class'::regclass::oid, to_regclass(sig)::oid     from s1_indexes where to_regclass(sig) is not null;
insert into s1_objs select 'pg_proc'::regclass::oid,  to_regprocedure(sig)::oid from s1_funcs   where to_regprocedure(sig) is not null;
insert into s1_objs  -- row types of the S1 tables
  select 'pg_type'::regclass::oid, c.reltype from pg_class c
   where c.reltype <> 0 and exists (select 1 from s1_objs o where o.classid = 'pg_class'::regclass::oid and o.objid = c.oid);
insert into s1_objs  -- their array types
  select 'pg_type'::regclass::oid, t.typarray from pg_type t
   where t.typarray <> 0 and exists (select 1 from s1_objs o where o.classid = 'pg_type'::regclass::oid and o.objid = t.oid);
create temp table s1_rel on commit drop as   -- pg_class oids only (single catalog)
  select objid as oid from s1_objs where classid = 'pg_class'::regclass::oid;

-- Guard D1: no S1 table may take part in inheritance or partitioning (as parent or as child). Dropping a partition
-- needs no CASCADE and would silently remove it from its external parent, so this is checked explicitly.
do $$
declare n text;
begin
  select string_agg(i.inhrelid::regclass::text || ' -> ' || i.inhparent::regclass::text, '; ') into n
    from pg_inherits i
   where i.inhrelid in (select oid from s1_rel) or i.inhparent in (select oid from s1_rel);
  if n is not null then raise exception 'an S1 table takes part in inheritance or partitioning: %', n; end if;
end $$;

-- Guard D2: nothing outside the approved set may depend on it. Every dependency type except 'p' (pinned system
-- objects, which never reference user objects) is examined, so the partition types 'P' and 'S', the extension
-- types 'e' and 'x', and the normal, auto and internal types 'n', 'a', 'i' all count.
do $$
declare ext text;
begin
  select string_agg(distinct pg_describe_object(d.classid, d.objid, d.objsubid) || ' [' || d.deptype::text || ']', '; ') into ext
    from pg_depend d
   where d.deptype <> 'p'
     and exists     (select 1 from s1_objs o where o.classid = d.refclassid and o.objid = d.refobjid)
     and not exists (select 1 from s1_objs o where o.classid = d.classid    and o.objid = d.objid)
     and not (
          (d.classid = 'pg_constraint'::regclass     and d.objid in (select c.oid           from pg_constraint c    where c.conrelid  in (select oid from s1_rel)))
       or (d.classid = 'pg_trigger'::regclass        and d.objid in (select t.oid           from pg_trigger t       where t.tgrelid   in (select oid from s1_rel)))
       or (d.classid = 'pg_policy'::regclass         and d.objid in (select p.oid           from pg_policy p        where p.polrelid  in (select oid from s1_rel)))
       or (d.classid = 'pg_attrdef'::regclass        and d.objid in (select a.oid           from pg_attrdef a       where a.adrelid   in (select oid from s1_rel)))
       or (d.classid = 'pg_rewrite'::regclass        and d.objid in (select r.oid           from pg_rewrite r       where r.ev_class  in (select oid from s1_rel)))
       or (d.classid = 'pg_statistic_ext'::regclass  and d.objid in (select e.oid           from pg_statistic_ext e where e.stxrelid  in (select oid from s1_rel)))
       or (d.classid = 'pg_class'::regclass          and d.objid in (select i.indexrelid    from pg_index i         where i.indrelid  in (select oid from s1_rel)))
       or (d.classid = 'pg_class'::regclass          and d.objid in (select c.reltoastrelid from pg_class c         where c.oid       in (select oid from s1_rel)))
       or (d.classid = 'pg_class'::regclass          and d.objid in (select dd.objid        from pg_depend dd
                                                                      where dd.classid = 'pg_class'::regclass and dd.refclassid = 'pg_class'::regclass
                                                                        and dd.refobjid in (select oid from s1_rel) and dd.deptype in ('a','i')))
     );
  if ext is not null then
    raise exception 'objects outside the approved S1 set depend on it: %', ext;
  end if;
end $$;

-- Guard E (conservative, text-based; see the limitations): refuse if any routine outside the approved set,
-- in any language and any non-system schema, mentions an S1 name, 'licence' or 'platform_admin' in its source,
-- or if a pg_cron job does. Extension-owned routines are excluded.
create temp table s1_names(n text) on commit drop;
insert into s1_names
  select split_part(split_part(sig, '(', 1), '.', 2) from s1_funcs
  union select split_part(sig, '.', 2) from s1_tables
  union select split_part(sig, '.', 2) from s1_indexes;
do $$
declare hits text; cron_hits text;
begin
  select string_agg(distinct p.pronamespace::regnamespace::text || '.' || p.proname || ' [' || l.lanname || ']', '; ') into hits
    from pg_proc p join pg_language l on l.oid = p.prolang
   where p.oid not in (select objid from s1_objs where classid = 'pg_proc'::regclass::oid)
     and p.pronamespace::regnamespace::text not in ('pg_catalog', 'information_schema')
     and p.pronamespace::regnamespace::text not like 'pg\_toast%'
     and not exists (select 1 from pg_depend e where e.classid = 'pg_proc'::regclass and e.objid = p.oid and e.deptype = 'e')
     and (   exists (select 1 from s1_names n
                      where p.prosrc ~* ('\m' || n.n || '\M') or coalesce(p.prosqlbody::text, '') ~* ('\m' || n.n || '\M'))
          or p.prosrc ~* 'licence' or p.prosrc ~* 'platform_admin');
  if hits is not null then
    raise exception 'routine source outside the approved S1 set mentions S1 names (review before rollback): %', hits;
  end if;
  if to_regclass('cron.job') is not null then
    execute $q$select string_agg(jobid::text, ', ') from cron.job where command ~* 'licence|platform_admin|admin_search_shops|admin_shop_audit|is_platform_admin'$q$ into cron_hits;
    if cron_hits is not null then raise exception 'pg_cron job(s) mention S1 names: %', cron_hits; end if;
  end if;
end $$;

-- Drops: no CASCADE anywhere. Postgres itself refuses if anything else depends on these objects.
do $$
declare l text;
begin
  if to_regprocedure('public.licence_admin_snapshot(public.licence_coverages)') is not null then
    execute 'drop function public.licence_admin_snapshot(public.licence_coverages)';
  end if;
  select string_agg(sig, ', ') into l from s1_tables where to_regclass(sig) is not null;
  if l is not null then execute 'drop table ' || l; end if;
  select string_agg(sig, ', ') into l from s1_funcs where to_regprocedure(sig) is not null;
  if l is not null then execute 'drop function ' || l; end if;
  select string_agg(sig, ', ') into l from s1_indexes where to_regclass(sig) is not null;
  if l is not null then execute 'drop index ' || l; end if;
end $$;

-- Ledger repair: delete exactly the three recorded S1 rows, then require exact equality with the baseline.
do $$
declare removed int; total int; extra int; missing int; sha text;
begin
  delete from supabase_migrations.schema_migrations m using s1_pairs s where m.version = s.version and m.name = s.name;
  get diagnostics removed = row_count;
  select count(*) into extra   from (select version, name from supabase_migrations.schema_migrations except select version, name from baseline) x;
  select count(*) into missing from (select version, name from baseline except select version, name from supabase_migrations.schema_migrations) x;
  select count(*), encode(sha256(convert_to(string_agg(version||':'||name, ',' order by version), 'UTF8')), 'hex')
    into total, sha from supabase_migrations.schema_migrations;
  if extra <> 0 or missing <> 0 or total <> <<BASELINE_COUNT>> or sha is distinct from '<<BASELINE_SHA256>>' then
    raise exception 'ledger differs from the baseline after repair (unexpected %, missing %, rows %, sha256 %)', extra, missing, total, sha;
  end if;
  raise notice 'removed % S1 ledger row(s); ledger equals the baseline (% rows, sha256 %)', removed, total, sha;
end $$;
commit;
