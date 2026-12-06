-- Rollback for migration 0028 (pilot shop cap). Not applied anywhere. One transaction (this file has its own).
-- Removes only the trigger and its two functions; no data is touched. Restores the exact previous schema fingerprint.
-- The migration ledger row for 0028 must be removed with the ledger-aware procedure (see the rollback package),
-- never by hand, and never through apply_migration.
begin;
drop trigger if exists shops_pilot_cap on public.shops;
drop function if exists public.enforce_pilot_shop_cap();
drop function if exists public.pilot_shop_limit();
commit;
