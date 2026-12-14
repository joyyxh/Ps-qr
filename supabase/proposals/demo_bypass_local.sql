-- LOCAL DEMONSTRATION ONLY. Run on a scratch database that has the 0026 proposal applied. Never run against staging or production.
-- It sets request.headers by hand to imitate what the API gateway passes. Part A-E results are in docs/RATE_LIMITS.md.
\set ON_ERROR_STOP off
create or replace function pg_temp.hdr(x text) returns void language sql as $$ select set_config('request.headers', x, false) $$;
-- a throw-away shop for the shop-layer test
insert into public.shops (slug, name) values ('demo-shop','Demo') on conflict do nothing;
\echo '--- A. which key does a caller get? (spoof attempt: caller writes extra entries on the LEFT, the platform appends the real address on the RIGHT)'
select pg_temp.hdr('{"x-forwarded-for":"1.1.1.1, 203.0.113.7"}'); select 'caller writes 1.1.1.1; real address 203.0.113.7  -> key ' || public.request_client_key() as k;
select pg_temp.hdr('{"x-forwarded-for":"2.2.2.2, 203.0.113.7"}'); select 'caller writes 2.2.2.2; real address 203.0.113.7  -> key ' || public.request_client_key() as k;
select pg_temp.hdr('{"x-forwarded-for":"2.2.2.2, 203.0.113.7","cf-connecting-ip":"5.5.5.5","x-real-ip":"6.6.6.6"}'); select 'plus CF-Connecting-IP and X-Real-IP spoofs       -> key ' || public.request_client_key() as k;
select pg_temp.hdr('{"x-forwarded-for":"198.51.100.9"}'); select 'a different real address                       -> key ' || public.request_client_key() as k;
select pg_temp.hdr('{}'); select 'no forwarding header at all                      -> key ' || public.request_client_key() as k;
\echo '--- B. 70 order attempts from ONE real address, rotating a fake left-hand entry each time (per-address limit 60/hour)'
truncate public.rate_limits;
do $$ declare i int; ok int := 0; refused int := 0; begin
  for i in 1..70 loop
    perform set_config('request.headers', json_build_object('x-forwarded-for', 'fake-'||i||', 203.0.113.7','cf-connecting-ip','fake-cf-'||i)::text, false);
    begin perform public._flood_guard('order','demo-shop',60,3600,200,3600); ok := ok+1; exception when sqlstate '54000' then refused := refused+1; end;
  end loop; raise notice 'allowed %, refused %', ok, refused; end $$;
\echo '--- C. 250 attempts, each from a DIFFERENT real address (a distributed flood), against one shop (per-shop limit 200/hour)'
truncate public.rate_limits;
do $$ declare i int; ok int := 0; refused int := 0; begin
  for i in 1..250 loop
    perform set_config('request.headers', json_build_object('x-forwarded-for', 'x, 10.0.'||(i/250)||'.'||(i%250))::text, false);
    begin perform public._flood_guard('order','demo-shop',60,3600,200,3600); ok := ok+1; exception when sqlstate '54000' then refused := refused+1; end;
  end loop; raise notice 'allowed %, refused %', ok, refused; end $$;
\echo '--- D. shared Wi-Fi: 90 different customers behind ONE address, one order attempt each, one shop (per-address 60/hour)'
truncate public.rate_limits;
do $$ declare i int; ok int := 0; refused int := 0; begin
  for i in 1..90 loop
    perform set_config('request.headers', '{"x-forwarded-for":"192.0.2.50"}', false);
    begin perform public._flood_guard('order','demo-shop',60,3600,200,3600); ok := ok+1; exception when sqlstate '54000' then refused := refused+1; end;
  end loop; raise notice 'allowed %, refused %  (the same 90 with a per-address limit of 120 -> see E)', ok, refused; end $$;
\echo '--- E. same shared-Wi-Fi case with a per-address limit of 120'
truncate public.rate_limits;
do $$ declare i int; ok int := 0; refused int := 0; begin
  for i in 1..90 loop
    perform set_config('request.headers', '{"x-forwarded-for":"192.0.2.50"}', false);
    begin perform public._flood_guard('order','demo-shop',120,3600,200,3600); ok := ok+1; exception when sqlstate '54000' then refused := refused+1; end;
  end loop; raise notice 'allowed %, refused %', ok, refused; end $$;
