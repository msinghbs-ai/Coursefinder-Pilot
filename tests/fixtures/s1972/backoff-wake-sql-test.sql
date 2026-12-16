-- Guards: CF-247 s1972 ECB-5 (Platform Admin by name 16 Dec 2026 14:25; 07:32 17 Dec item 3): indexed due time, re-check backoff, provider wake.
-- Runs in one rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid := gen_random_uuid(); q uuid := gen_random_uuid(); n0 timestamptz := now();
begin
  -- backoff: 30 min for the first 10 checks, then doubling, capped at 1440
  if security.bulk_admit_next_check_v1(n0, 0) <> n0 + interval '30 minutes' then raise notice 'FAIL 1 first wait'; else raise notice 'PASS 1 first wait 30 min'; end if;
  if security.bulk_admit_next_check_v1(n0, 10) <> n0 + interval '30 minutes' then raise notice 'FAIL 2'; else raise notice 'PASS 2 tenth check still 30 min'; end if;
  if security.bulk_admit_next_check_v1(n0, 11) <> n0 + interval '60 minutes' then raise notice 'FAIL 3'; else raise notice 'PASS 3 eleventh check 60 min'; end if;
  if security.bulk_admit_next_check_v1(n0, 2071) <> n0 + interval '1440 minutes' then raise notice 'FAIL 4'; else raise notice 'PASS 4 capped at 1440 min'; end if;
  -- wake: a provider's own reader rule sets its parked rows due now; another provider's rows stay
  insert into pipeline.bulk_admit_skipped (candidate_id, provider_id, job_id, field, reason, next_check_at)
  values (-901, p, null, 'fees', 'x', n0 + interval '10 hours'), (-902, q, null, 'fees', 'x', n0 + interval '10 hours');
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason, created_by)
  values ('provider', p, 'fees', 'allowed_periods', '[]'::jsonb, 'active', 's1972 fixture', null);
  if (select next_check_at from pipeline.bulk_admit_skipped where candidate_id = -901) <= now()
     and (select next_check_at from pipeline.bulk_admit_skipped where candidate_id = -902) > now()
  then raise notice 'PASS 5 rule change wakes only its university'; else raise notice 'FAIL 5 wake'; end if;
  -- the due probe uses the index
  if exists (select 1 from pipeline.bulk_admit_skipped s where s.offered_at is null and coalesce(s.next_check_at, '-infinity') <= now() and s.candidate_id = -901)
  then raise notice 'PASS 6 woken row is due'; else raise notice 'FAIL 6'; end if;
end $t$;
rollback;
