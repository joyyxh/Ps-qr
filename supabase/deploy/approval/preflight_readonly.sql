-- READ-ONLY. Run on the target (staging or production) immediately before any approved step, and compare with the
-- expected values in docs/STAGING_APPROVAL.md or docs/PRODUCTION_APPROVAL.md. Changes nothing.
-- 1. Ledger (compare with the expected list in the approval document)
select version, name from supabase_migrations.schema_migrations order by version;
-- 2. Row counts of every data table the migrations must not change
select 'auth.users' as t, count(*) as n from auth.users
union all select 'shops', count(*) from public.shops
union all select 'shop_memberships', count(*) from public.shop_memberships
union all select 'services', count(*) from public.services
union all select 'orders', count(*) from public.orders
union all select 'order_items', count(*) from public.order_items
union all select 'order_events', count(*) from public.order_events
union all select 'customer_files', count(*) from public.customer_files
order by 1;
-- 3. Row digests of the same tables: run supabase/deploy/owner_catch_up/digests.sql (read-only) and keep the output.
-- 4. Schema roll-up: run supabase/deploy/approval/schema_fingerprint_rollup.sql (read-only) and keep the output.
-- 5. Legacy owners (read-only): who can still only sign in with an email
select u.id, (u.encrypted_password is not null) as has_password, u.email_confirmed_at is not null as email_confirmed,
       u.last_sign_in_at
from auth.users u
where exists (select 1 from public.shop_memberships m where m.user_id = u.id and m.role = 'owner')
order by u.created_at;
