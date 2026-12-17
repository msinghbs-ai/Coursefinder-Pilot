-- Guards: CF-247 s1986 (s1982 approval, Platform Admin 12:32; PC HOLD on #2288; Platform Admin P0 18:01 item 2): two fee refusals are equal only
-- for the same named course; null/null course refusals stay unequal; same-outcome rows and admitting rows are unchanged.
-- One rolled-back transaction after the migration: the two proof readers are replaced in the transaction by fixed rows.
begin;
create or replace function security.d74_job_rules_v1(p_provider uuid, p_job uuid, p_field text, p_year integer) returns jsonb language sql as
$$ select '{"readings": 1, "covered": 1, "rules_shas": 1, "reader_build": "fx", "rules_sha": "fx"}'::jsonb $$;
create or replace function security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text) language sql as $$
  values ('00000000-0000-0000-0000-0000000000e1'::uuid, 1::bigint, '00000000-0000-0000-0000-0000000000c1'::uuid, 100::numeric, 'q', 's', 'QUOTE_NOT_ON_PAGE', 'annual'),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 2::bigint, null::uuid, null::numeric, null, 's', 'NO_COURSE_MATCH', null),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 3::bigint, '00000000-0000-0000-0000-0000000000c3'::uuid, 300::numeric, 'q3', 's', 'ROW_VERIFIED', 'annual'),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 4::bigint, null::uuid, null::numeric, null, 's', 'NO_COURSE_MATCH', null),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 5::bigint, '00000000-0000-0000-0000-0000000000c5'::uuid, 500::numeric, 'q5', 's', 'QUOTE_NOT_ON_PAGE', 'annual') $$;
create or replace function security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text) language sql as $$
  values ('00000000-0000-0000-0000-0000000000e1'::uuid, 1::bigint, '00000000-0000-0000-0000-0000000000c1'::uuid, 100::numeric, 'q', 's', 'FIELD_ALREADY_FILLED', 'annual'),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 2::bigint, null::uuid, null::numeric, null, 's', 'FIELD_ALREADY_FILLED', null),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 3::bigint, '00000000-0000-0000-0000-0000000000c3'::uuid, 300::numeric, 'q3', 's', 'ROW_VERIFIED', 'annual'),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 4::bigint, null::uuid, null::numeric, null, 's', 'NO_COURSE_MATCH', null),
         ('00000000-0000-0000-0000-0000000000e1'::uuid, 5::bigint, '00000000-0000-0000-0000-0000000000c6'::uuid, 500::numeric, 'q5', 's', 'FIELD_ALREADY_FILLED', 'annual') $$;
do $t$
declare p uuid; j uuid := gen_random_uuid(); r jsonb; q record;
begin
  select x.id into p from catalogue.providers x order by x.id limit 1;
  r := security.d74_proof_compare_v1(p, j, 'fees', 2027);
  for q in select (e.d74_value->>'course_id') c, e.d74_reason dr, e.candidate_reason cr, e.equal, e.equal_rule from pipeline.d74_proof_equivalence e where e.job_id = j order by e.d74_reason, e.candidate_reason loop
    raise notice 'row % % % equal=% rule=%', q.c, q.dr, q.cr, q.equal, q.equal_rule;
  end loop;
  if exists (select 1 from pipeline.d74_proof_equivalence e where e.job_id = j and e.d74_value->>'course_id' like '%c1' and e.equal and e.equal_rule = 'both_refuse') then raise notice 'PASS 1 both refuse the same named course: equal'; else raise notice 'FAIL 1'; end if;
  if exists (select 1 from pipeline.d74_proof_equivalence e where e.job_id = j and e.d74_value->>'course_id' is null and e.d74_reason = 'NO_COURSE_MATCH' and e.candidate_reason = 'FIELD_ALREADY_FILLED' and not e.equal and e.equal_rule is null) then raise notice 'PASS 2 two refusals with no course: unequal (PC #2288 case)'; else raise notice 'FAIL 2'; end if;
  if exists (select 1 from pipeline.d74_proof_equivalence e where e.job_id = j and e.d74_value->>'course_id' like '%c3' and e.equal and e.equal_rule = 'same_outcome') then raise notice 'PASS 3 admitting rows still need the same outcome'; else raise notice 'FAIL 3'; end if;
  if exists (select 1 from pipeline.d74_proof_equivalence e where e.job_id = j and e.d74_value->>'course_id' is null and e.d74_reason = 'NO_COURSE_MATCH' and e.candidate_reason = 'NO_COURSE_MATCH' and e.equal and e.equal_rule = 'same_outcome') then raise notice 'PASS 4 identical outcomes unchanged (same_outcome)'; else raise notice 'FAIL 4'; end if;
  if exists (select 1 from pipeline.d74_proof_equivalence e where e.job_id = j and e.d74_value->>'course_id' like '%c5' and not e.equal) then raise notice 'PASS 5 refusals of different courses: unequal'; else raise notice 'FAIL 5'; end if;
  if (r->>'differences')::int = 2 then raise notice 'PASS 6 the job reports 2 differences'; else raise notice 'FAIL 6 %', r; end if;
end $t$;
rollback;
