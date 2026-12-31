-- CF-247 s2370 FeeReadback-FirstYearBasis (approved by name: COORD-S1 release 659, 31 Dec 2026 21:13; author lane S2-Build-2). Database only, one read-only function.
-- Generic engine: no university, country, amount, year or basis word is written here.
--   After a run writes a fee, it is read back in both consumer feeds. The headline the student sees must be a live fee of the course: the same amount, year, currency and basis. The basis was compared only through the
--   wording of the frozen v2 feed, which has no word for some bases and calls them "unspecified", while the v3 feeds print the fee's own basis. Such a fee was answered "not showing" although both feeds showed it, and the
--   run stopped itself as a wrong write (rehearsal 1, 31 Dec 2026: 43 of 43 right fees).
--   Now the headline's basis also counts when it is the fee's own basis, word for word. Amount, year and currency are compared as before; a headline with any other basis is still refused.
-- Consumer API: untouched (G3): api.website_v2_fee_basis is read, not changed. Nothing dropped or deleted. No job, setting, rule or schedule. No value is written by this file. Spend: none.
-- Replaces: security.fee_headline_current_v1 (md5 79606c62), by one exact replacement found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2370-fee-readback-first-year-contract.spec.mjs; rolled-back database test supabase/tests/s2370_fee_readback_first_year.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $edit$
declare
  d text := pg_get_functiondef('security.fee_headline_current_v1(uuid,integer,jsonb)'::regprocedure);
  a constant text := $a$and api.website_v2_fee_basis(r.basis) = p_headline->>'basis')$a$;
  b constant text := $b$and p_headline->>'basis' in (r.basis, api.website_v2_fee_basis(r.basis)))$b$;  -- CF-247 s2370: the fee's own basis, as the v3 feeds print it, or its v2 wording
begin
  if md5(d) is distinct from '79606c62ec6241a3fc4ddf2f7d94b442' then raise exception 's2370 pre-flight: security.fee_headline_current_v1 is not the live definition this change reads'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2370: the place is not found exactly once'; end if;
  execute replace(d, a, b);
  if position(b in pg_get_functiondef('security.fee_headline_current_v1(uuid,integer,jsonb)'::regprocedure)) = 0 then raise exception 's2370 read-back: the place is missing'; end if;
end $edit$;
comment on function security.fee_headline_current_v1(uuid, integer, jsonb) is 'CF-247 s2185, s2370: true when a feed''s headline fee is a live fee of the course, not older than the year asked: the same amount, year and currency, and the fee''s own basis or its v2 wording. Read only.';
