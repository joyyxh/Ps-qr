-- 0024_owner_legacy_claim.sql
--
-- Lets an existing email-style owner (a "legacy" owner) move to a username account and KEEP the same
-- auth user id, so their shop, memberships, services, orders and files stay attached. Nothing is deleted
-- or recreated. NOT APPLIED to staging or production. Run after 0001 to 0023.
--
-- How a claim works (see supabase/functions/owner-auth, route POST /claim):
--   1. The operator verifies the person, then issues a one-time claim code for that legacy account by running
--        select public.owner_issue_claim_code('<auth user id>', '<operator name>', array['video_call','shop_order_evidence'],
--                                             '<what was checked, at least 20 characters>');
--      in the SQL editor. The verification is REQUIRED and recorded: the function refuses without it, and for an
--      account whose email was never confirmed it needs two different methods, one of them in person or on video.
--      The code is shown once, is valid for 72 hours, and only its bcrypt hash is stored.
--   2. The owner enters the legacy email, the claim code, a new username and a new password in the app.
--   3. The function checks everything, then (a) applies the DB side in one transaction
--      (owner_claim_apply: username reservation, Terms and Privacy acceptance, ten recovery codes),
--      (b) converts the GoTrue user through the admin API (email becomes <username>@accounts.qrquick.invalid,
--      the password is set, app_metadata owner_flow = username-v1), (c) syncs the identity row.
--      If (b) fails, owner_claim_undo removes (a) and re-opens the claim code. The legacy account is unchanged.
--
-- Security. Every function is SECURITY DEFINER with an empty search_path, executable by service_role only (the
-- operator runs the issue function as the database owner). The table has RLS on, no policies and no grants.
-- Claim codes carry about 79 bits (16 symbols of a 31-symbol alphabet), are single use, expire, can be revoked,
-- lock after 10 wrong attempts, and every issue, refusal, use, undo and completion is written to the append-only
-- table owner_claim_audit (no code, hash, password or email is ever written to it). The function also
-- rate-limits attempts per address and per email.
--
-- Rollback: drop the functions and the table (nothing else depends on them). Converted accounts stay valid
-- username accounts; to revert one, restore from backup.

create table if not exists public.owner_claim_codes (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  code_hash  text not null,
  expires_at timestamptz not null,
  used_at    timestamptz,
  created_at timestamptz not null default now(),
  failed_attempts integer not null default 0,
  locked_at  timestamptz,
  revoked_at timestamptz
);

create index if not exists owner_claim_codes_user_id_idx on public.owner_claim_codes (user_id);

alter table public.owner_claim_codes enable row level security;
revoke all on public.owner_claim_codes from anon, authenticated;

-- Append-only audit trail. user_id is deliberately not a foreign key so the history survives anything done to the
-- account. Rows cannot be updated, deleted or truncated by ordinary SQL (a database superuser can still disable
-- the trigger; export the table before any rollback, see docs/CLAIM_RUNBOOK.md).
create table if not exists public.owner_claim_audit (
  id              bigint generated always as identity primary key,
  at              timestamptz not null default now(),
  user_id         uuid not null,
  code_id         bigint,
  event           text not null check (event in (
                    'code_issued', 'code_replaced', 'code_revoked', 'code_consumed', 'code_rejected', 'code_locked',
                    'code_reopened', 'claim_applied', 'claim_undone', 'identity_synced')),
  actor           text not null default session_user,
  verified_by     text,
  methods         text[],
  evidence        text,
  email_confirmed boolean,
  detail          jsonb not null default '{}'::jsonb
);

create index if not exists owner_claim_audit_user_idx on public.owner_claim_audit (user_id, at);

alter table public.owner_claim_audit enable row level security;
revoke all on public.owner_claim_audit from anon, authenticated;

create or replace function public.owner_claim_audit_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'owner_claim_audit is append-only' using errcode = '42501';
end;
$$;

drop trigger if exists owner_claim_audit_no_change on public.owner_claim_audit;
create trigger owner_claim_audit_no_change
  before update or delete on public.owner_claim_audit
  for each row execute function public.owner_claim_audit_immutable();

drop trigger if exists owner_claim_audit_no_truncate on public.owner_claim_audit;
create trigger owner_claim_audit_no_truncate
  before truncate on public.owner_claim_audit
  for each statement execute function public.owner_claim_audit_immutable();

-- A legacy owner: a real (non-internal) email, no username account yet, and an owner membership.
create or replace function public.owner_is_legacy(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from auth.users u
     where u.id = p_user_id
       and coalesce(u.raw_app_meta_data ->> 'owner_flow', '') <> 'username-v1'
       and coalesce(u.email, '') <> ''
       and u.email not like '%@accounts.qrquick.invalid'
       and not exists (select 1 from public.owner_usernames n where n.user_id = u.id)
       and exists (select 1 from public.shop_memberships m where m.user_id = u.id and m.role = 'owner')
  );
$$;

-- Finds the legacy owner for an email address, or null. Never returns anything else.
create or replace function public.owner_legacy_user_for(p_email text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_email is null or char_length(p_email) > 254 then
    return null;
  end if;
  select u.id into v_id from auth.users u where lower(u.email) = lower(btrim(p_email)) limit 1;
  if v_id is null or not public.owner_is_legacy(v_id) then
    return null;
  end if;
  return v_id;
end;
$$;

-- Issues a claim code for one legacy owner and returns it in the form XXXX-XXXX-XXXX-XXXX. The operator MUST state who
-- verified the person and how. Allowed methods: in_person, video_call, phone_callback_known_number,
-- shop_order_evidence, shop_documents. An account whose email was never confirmed (nobody has ever received a
-- message there) needs at least two different methods, and one of them must be in_person or video_call.
-- An unused code issued earlier is revoked and recorded as replaced.
create or replace function public.owner_issue_claim_code(
  p_user_id     uuid,
  p_verified_by text,
  p_methods     text[],
  p_evidence    text,
  p_ttl_hours   integer default 72
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  c_allowed  constant text[] := array['in_person', 'video_call', 'phone_callback_known_number', 'shop_order_evidence', 'shop_documents'];
  v_code      text := '';
  v_bytes     bytea;
  v_i         integer;
  v_b         integer;
  v_confirmed boolean;
  v_methods   text[];
  v_id        bigint;
  v_old       bigint;
begin
  if p_user_id is null or p_ttl_hours is null or p_ttl_hours < 1 or p_ttl_hours > 168 then
    raise exception 'bad claim request' using errcode = '22023';
  end if;
  if not public.owner_is_legacy(p_user_id) then
    raise exception 'not a legacy owner account' using errcode = '22023';
  end if;

  -- Verification is mandatory and is recorded.
  if p_verified_by is null or char_length(btrim(p_verified_by)) not between 3 and 100 then
    raise exception 'say who verified the person (3 to 100 characters)' using errcode = '22023';
  end if;
  if p_evidence is null or char_length(btrim(p_evidence)) not between 20 and 1000 then
    raise exception 'describe what was checked (20 to 1000 characters)' using errcode = '22023';
  end if;
  if p_methods is null or cardinality(p_methods) = 0 then
    raise exception 'name the verification methods' using errcode = '22023';
  end if;
  select array_agg(distinct m order by m) into v_methods from unnest(p_methods) as m;
  if exists (select 1 from unnest(v_methods) as m where m is null or not (m = any (c_allowed))) then
    raise exception 'unknown verification method; allowed: %', array_to_string(c_allowed, ', ') using errcode = '22023';
  end if;

  select (u.email_confirmed_at is not null) into v_confirmed from auth.users u where u.id = p_user_id;
  if not coalesce(v_confirmed, false) then
    if cardinality(v_methods) < 2 or not (v_methods && array['in_person', 'video_call']) then
      raise exception 'this account''s email was never confirmed: use at least two different methods, one of them in_person or video_call'
        using errcode = '22023';
    end if;
  end if;

  -- Rejection sampling: a byte is used only below 248 (31 * 8), so every symbol is equally likely.
  while char_length(v_code) < 16 loop
    v_bytes := extensions.gen_random_bytes(32);
    for v_i in 0..31 loop
      v_b := get_byte(v_bytes, v_i);
      if v_b < 248 and char_length(v_code) < 16 then
        v_code := v_code || substr(c_alphabet, (v_b % 31) + 1, 1);
      end if;
    end loop;
  end loop;

  for v_old in
    update public.owner_claim_codes set revoked_at = now()
     where user_id = p_user_id and used_at is null and revoked_at is null
    returning id
  loop
    insert into public.owner_claim_audit (user_id, code_id, event, verified_by, detail)
    values (p_user_id, v_old, 'code_replaced', btrim(p_verified_by), '{}'::jsonb);
  end loop;

  insert into public.owner_claim_codes (user_id, code_hash, expires_at)
  values (p_user_id, extensions.crypt(v_code, extensions.gen_salt('bf', 8)), now() + make_interval(hours => p_ttl_hours))
  returning id into v_id;

  insert into public.owner_claim_audit (user_id, code_id, event, verified_by, methods, evidence, email_confirmed, detail)
  values (p_user_id, v_id, 'code_issued', btrim(p_verified_by), v_methods, btrim(p_evidence), coalesce(v_confirmed, false),
          jsonb_build_object('ttl_hours', p_ttl_hours));

  return substr(v_code, 1, 4) || '-' || substr(v_code, 5, 4) || '-' || substr(v_code, 9, 4) || '-' || substr(v_code, 13, 4);
end;
$$;

-- Revokes the unused code of an account, with a reason. Returns true when a code was revoked.
create or replace function public.owner_revoke_claim_code(p_user_id uuid, p_revoked_by text, p_reason text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  if p_user_id is null or p_revoked_by is null or char_length(btrim(p_revoked_by)) < 3
     or p_reason is null or char_length(btrim(p_reason)) < 5 then
    raise exception 'say who revoked it and why' using errcode = '22023';
  end if;
  update public.owner_claim_codes set revoked_at = now()
   where user_id = p_user_id and used_at is null and revoked_at is null
  returning id into v_id;
  if v_id is null then
    return false;
  end if;
  insert into public.owner_claim_audit (user_id, code_id, event, verified_by, detail)
  values (p_user_id, v_id, 'code_revoked', btrim(p_revoked_by), jsonb_build_object('reason', btrim(p_reason)));
  return true;
end;
$$;

-- Checks a claim code (16 characters, no dashes, upper case) and marks it used. True only once per code.
-- A revoked, locked, used or expired code never works. After 10 wrong attempts the code locks and the operator
-- has to issue a new one. Wrong attempts are counted and audited only while a live code exists, so anonymous
-- guessing cannot grow the audit table without bound.
create or replace function public.owner_consume_claim_code(p_user_id uuid, p_code text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.owner_claim_codes%rowtype;
begin
  if p_user_id is null or p_code is null or p_code !~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$' then
    return false;
  end if;
  select * into v_row
    from public.owner_claim_codes c
   where c.user_id = p_user_id
     and c.used_at is null
     and c.revoked_at is null
     and c.locked_at is null
     and c.expires_at > now()
   order by c.id desc
   limit 1
   for update;
  if not found then
    return false;
  end if;

  if extensions.crypt(p_code, v_row.code_hash) = v_row.code_hash then
    update public.owner_claim_codes set used_at = now() where id = v_row.id and used_at is null;
    insert into public.owner_claim_audit (user_id, code_id, event) values (p_user_id, v_row.id, 'code_consumed');
    return true;
  end if;

  update public.owner_claim_codes
     set failed_attempts = failed_attempts + 1,
         locked_at = case when failed_attempts + 1 >= 10 then now() else null end
   where id = v_row.id
  returning failed_attempts into v_row.failed_attempts;
  insert into public.owner_claim_audit (user_id, code_id, event, detail)
  values (p_user_id, v_row.id, 'code_rejected', jsonb_build_object('failed_attempts', v_row.failed_attempts));
  if v_row.failed_attempts >= 10 then
    insert into public.owner_claim_audit (user_id, code_id, event) values (p_user_id, v_row.id, 'code_locked');
  end if;
  return false;
end;
$$;

-- Re-opens a code that was consumed by a claim that then failed. Only for the same user, and only while the
-- account is still legacy and the code has not expired.
create or replace function public.owner_unconsume_claim_code(p_user_id uuid, p_code text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  if p_user_id is null or p_code is null or p_code !~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$'
     or not public.owner_is_legacy(p_user_id) then
    return false;
  end if;
  select c.id into v_id
    from public.owner_claim_codes c
   where c.user_id = p_user_id
     and c.used_at is not null
     and c.revoked_at is null
     and c.locked_at is null
     and c.expires_at > now()
     and extensions.crypt(p_code, c.code_hash) = c.code_hash
   order by c.id desc
   limit 1
   for update;
  if v_id is null then
    return false;
  end if;
  update public.owner_claim_codes set used_at = null where id = v_id;
  insert into public.owner_claim_audit (user_id, code_id, event) values (p_user_id, v_id, 'code_reopened');
  return true;
end;
$$;

-- The database side of a claim, in one transaction: reserve the username, record acceptance of the current
-- Terms and Privacy versions, and replace the recovery codes. Refuses anything that is not a legacy owner.
create or replace function public.owner_claim_apply(
  p_user_id uuid,
  p_username text,
  p_terms_version text,
  p_privacy_version text,
  p_codes text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.owner_is_legacy(p_user_id) then
    raise exception 'not a legacy owner account' using errcode = '22023';
  end if;
  insert into public.owner_usernames (username, user_id) values (p_username, p_user_id);
  insert into public.owner_policy_acceptances (user_id, kind, version)
  values (p_user_id, 'terms', p_terms_version), (p_user_id, 'privacy', p_privacy_version);
  insert into public.owner_claim_audit (user_id, event, detail)
  values (p_user_id, 'claim_applied', jsonb_build_object('username', p_username, 'terms', p_terms_version, 'privacy', p_privacy_version));
  return public.owner_replace_recovery_codes(p_user_id, p_codes);
end;
$$;

-- Undoes owner_claim_apply for an account that was not converted. Removes only this account's rows.
create or replace function public.owner_claim_undo(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is null then
    raise exception 'user required' using errcode = '22023';
  end if;
  -- A converted account (internal address) is never touched here.
  if exists (select 1 from auth.users u where u.id = p_user_id and u.email like '%@accounts.qrquick.invalid') then
    raise exception 'account already converted' using errcode = '22023';
  end if;
  delete from public.owner_recovery_codes where user_id = p_user_id;
  delete from public.owner_policy_acceptances where user_id = p_user_id;
  delete from public.owner_usernames where user_id = p_user_id;
  insert into public.owner_claim_audit (user_id, event) values (p_user_id, 'claim_undone');
end;
$$;

-- Keeps the email identity row consistent with the new internal address. A no-op when GoTrue already did it.
create or replace function public.owner_claim_sync_identity(p_user_id uuid, p_email text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if p_email is null or p_email !~ '^[a-z][a-z0-9]*(_[a-z0-9]+)*@accounts\.qrquick\.invalid$' then
    raise exception 'bad address' using errcode = '22023';
  end if;
  update auth.identities
     set identity_data = identity_data || jsonb_build_object('email', p_email, 'email_verified', true),
         updated_at = now()
   where user_id = p_user_id and provider = 'email';
  get diagnostics v_rows = row_count;
  insert into public.owner_claim_audit (user_id, event, detail) values (p_user_id, 'identity_synced', jsonb_build_object('identity_rows', v_rows));
  return v_rows;
end;
$$;

revoke all on function public.owner_is_legacy(uuid) from public, anon, authenticated;
revoke all on function public.owner_legacy_user_for(text) from public, anon, authenticated;
revoke all on function public.owner_issue_claim_code(uuid, text, text[], text, integer) from public, anon, authenticated;
revoke all on function public.owner_revoke_claim_code(uuid, text, text) from public, anon, authenticated;
revoke all on function public.owner_claim_audit_immutable() from public, anon, authenticated;
revoke all on function public.owner_consume_claim_code(uuid, text) from public, anon, authenticated;
revoke all on function public.owner_unconsume_claim_code(uuid, text) from public, anon, authenticated;
revoke all on function public.owner_claim_apply(uuid, text, text, text, text[]) from public, anon, authenticated;
revoke all on function public.owner_claim_undo(uuid) from public, anon, authenticated;
revoke all on function public.owner_claim_sync_identity(uuid, text) from public, anon, authenticated;

grant execute on function public.owner_is_legacy(uuid) to service_role;
grant execute on function public.owner_legacy_user_for(text) to service_role;
grant execute on function public.owner_issue_claim_code(uuid, text, text[], text, integer) to service_role;
grant execute on function public.owner_revoke_claim_code(uuid, text, text) to service_role;
grant execute on function public.owner_consume_claim_code(uuid, text) to service_role;
grant execute on function public.owner_unconsume_claim_code(uuid, text) to service_role;
grant execute on function public.owner_claim_apply(uuid, text, text, text, text[]) to service_role;
grant execute on function public.owner_claim_undo(uuid) to service_role;
grant execute on function public.owner_claim_sync_identity(uuid, text) to service_role;
