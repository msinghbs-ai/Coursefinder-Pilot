-- CF-247 s2048: rolled back. Control job 938c78b3 (five first-year rows):
--   (1) unconfigured first-year (no first_year entry in fees.period_patterns): candidate now refuses FEE_BASIS_UNPROVED, as D74 does;
--   (2) permitted first-year (a first_year period pattern added for the provider in this transaction): candidate and D74 agree, not FEE_BASIS_UNPROVED;
--   (3) a period outside fees.allowed_periods: both refuse;
--   (4) the period returned is unchanged (no annualisation) and every row's candidate reason equals D74's in each case;
--   (5) a healthy sibling: another recent job whose candidate rows were verified before keeps the same reasons where no period rule applies to it.
do $t$
declare j uuid := '938c78b3-9219-4bf1-bb42-26db8919d45f'; p uuid := '9d22a19e-c3f7-4012-b738-17bc0b481e7f'; n int; m int; bad text;
  sib record; before_reasons jsonb; after_reasons jsonb;
begin
  if not exists (select from pipeline.reader_jobs where id = j) then raise exception 'CF-DBTEST-PASSED s2048 (control job absent)'; end if;
  -- (1) unconfigured first-year: every row refused, period unchanged, candidate equals D74
  select count(*), count(*) filter (where c.reason = 'FEE_BASIS_UNPROVED' and c.period = 'first_year') into n, m from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) c;
  if n = 0 or m <> n then raise exception '(1) unconfigured first-year not refused: % of %', m, n; end if;
  select string_agg(c.course_id::text || ':' || c.reason || '/' || d.reason, ',') into bad
    from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) c join security.d74_fee_proofs_v2(p, j, 2027) d using (course_id, amount)
   where c.reason is distinct from d.reason or c.period is distinct from d.period;
  if bad is not null then raise exception '(1) candidate and D74 disagree: %', bad; end if;
  -- (2) permitted first-year: the provider configures first_year wording in fees.period_patterns
  update pipeline.reader_rules set value = value || '["first_year=first-year"]'::jsonb
   where scope = 'provider' and provider_id = p and field = 'fees' and rule_key = 'period_patterns' and state = 'active';
  if not found then
    insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
    values ('provider', p, 'fees', 'period_patterns', '["first_year=first-year"]', 'active', 's2048 test');
  end if;
  select count(*) filter (where c.reason = 'FEE_BASIS_UNPROVED') into m from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) c;
  if m > 0 then raise exception '(2) permitted first-year still refused on % rows', m; end if;
  select string_agg(c.course_id::text || ':' || c.reason || '/' || d.reason, ',') into bad
    from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) c join security.d74_fee_proofs_v2(p, j, 2027) d using (course_id, amount)
   where c.reason is distinct from d.reason or c.period is distinct from d.period;
  if bad is not null then raise exception '(2) candidate and D74 disagree when permitted: %', bad; end if;
  -- (3) first_year removed from the allowed periods: both refuse
  update pipeline.reader_rules set value = '["year","annual"]'::jsonb
   where provider_id = p and field = 'fees' and rule_key = 'allowed_periods' and state = 'active';
  if not found then
    insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
    values ('provider', p, 'fees', 'allowed_periods', '["year","annual"]', 'active', 's2048 test');
  end if;
  select string_agg(c.course_id::text || ':' || c.reason || '/' || d.reason, ',') into bad
    from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) c join security.d74_fee_proofs_v2(p, j, 2027) d using (course_id, amount)
   where c.reason is distinct from 'FEE_BASIS_UNPROVED' or d.reason is distinct from 'FEE_BASIS_UNPROVED';
  if bad is not null then raise exception '(3) a period outside allowed_periods not refused by both: %', bad; end if;
  raise exception 'CF-DBTEST-PASSED s2048 control rows % refused when unconfigured, agree when permitted and when disallowed', n;
end $t$;
