-- Guards: CF-247 s2224 Identity-EveryCountry stage 3 (COORD-S1 releases 337 §2 and §5, 344 §2, 346 §1). Run after the migration, then rolled back.
-- security.reader_job_admit_fees_v1 takes identity from security.course_identity_v2: with no register code printed, the course's bound page
-- must prove the course (step 2 or 3); a printed code must still be the course's own; a copy whose identity names another course refuses first.
-- Part 1, the release 337 §5 cases as corrected by 340 §3 (codes named here as test cases only; the migration names none): for each, the newest fields
-- reading with a fee on the course's bound page, and the writer itself run on that job scoped to the case courses. Each case reports its
-- identity (v2 course, step), whether the fees settings version was active, the typed check, and the writer's outcome.
--   pass cases: identity must name the course (a pass case refused at identity fails the test); the writer's other checks decide the rest;
--   refuse and held cases: none may reach the write (admitted, unchanged, or stopped only by the write fence, as this test holds no claim).
--   Monash's two must be refused at identity (their link is another faculty's page).
-- Part 2, Australia with a printed code: on a sample of fee readings that print a register code, the new identity condition equals the old
-- one (printed code = course code) except where the copy's identity names another course (a contradiction, counted and listed).
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects: part 1's result is carried to part 2 in a transaction setting.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t1$
declare
  idr record; j record; v_out jsonb; v_res jsonb := '[]'::jsonb; bad jsonb := '[]'::jsonb; x jsonb; v_row jsonb; v_held jsonb;
begin
  for j in
    -- release 340 §3 (corrects 337 §5 and 339 §4): 6 pass, 7 must be refused, 6 held; release 346 §1: Sunshine Coast 099037B moves from pass to held
    -- (the level band check is right to stop it), so 5 pass, 7 refuse, 7 held
    with cs(code, expect) as (values ('009982F','pass'),('029878G','pass'),('069701A','pass'),('099037B','held'),('103208E','pass'),('121326E','pass'),
                                     ('061457F','refuse'),('079150M','refuse'),('092696A','refuse'),('078847G','refuse'),('076916E','refuse'),
                                     ('096442B','refuse'),('022342G','refuse'),
                                     ('023939C','held'),('019182M','held'),('074185G','held'),('084691F','held'),('008426J','held'),('108337M','held')),
    k as (select cs.code, cs.expect, c.id course_id, c.provider_id, g.evidence_id,
                 (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                     and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) job_id
            from cs join catalogue.courses c on upper(c.course_code) = cs.code and c.lifecycle_status = 'active'
            join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound')
    select k.job_id, jsonb_agg(jsonb_build_object('code', k.code, 'expect', k.expect, 'course_id', k.course_id, 'provider_id', k.provider_id,
                                                  'evidence_id', k.evidence_id)) cases
      from k where k.job_id is not null group by k.job_id
  loop
    -- the checks before the writer, per case
    for x in select * from jsonb_array_elements(j.cases) loop
      select i.course_id, i.step into idr from security.course_identity_v2((x->>'provider_id')::uuid, (x->>'evidence_id')::uuid) i limit 1;
      v_res := v_res || (x - 'provider_id' - 'evidence_id' || jsonb_build_object('job', left(j.job_id::text, 8),
        'identity_step', idr.step, 'identity_is_course', idr.course_id is not distinct from (x->>'course_id')::uuid, 'identity_other', idr.course_id is not null and idr.course_id <> (x->>'course_id')::uuid,
        'mapping_active', security.d74_job_mapping_active_v1((x->>'provider_id')::uuid, j.job_id, 'fees')));
    end loop;
    v_out := security.reader_job_admit_fees_v1(j.job_id, jsonb_build_object('scope_courses', (select jsonb_agg(c->>'course_id') from jsonb_array_elements(j.cases) c)));
    -- the writer's outcome per case course
    v_res := (select jsonb_agg(case when e->>'job' = left(j.job_id::text, 8) then
                 e || jsonb_build_object('outcome', coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                                                               from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = e->>'course_id'),
                                                              (select 'held:' || string_agg(distinct h->>'reason', ',') from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h
                                                                where h->>'course_id' = e->>'course_id'),
                                                              'not_in_writer'))
                 else e end) from jsonb_array_elements(v_res) e);
  end loop;
  for x in select * from jsonb_array_elements(v_res) loop
    if x->>'expect' = 'pass' and not (x->>'identity_is_course')::boolean then bad := bad || jsonb_build_object('case', x->>'code', 'why', 'pass case refused at identity'); end if;
    -- a refused or held case must not reach the write: admitted, unchanged, or stopped only by the write fence (this test claims nothing)
    if x->>'expect' in ('refuse', 'held') and x->>'outcome' ~ '(^|,)(admitted|unchanged)|UNFENCED_GOVERNED_WRITE' then
      bad := bad || jsonb_build_object('case', x->>'code', 'why', x->>'expect' || ' case reaches the write'); end if;
    if x->>'code' in ('078847G', '076916E') and (x->>'identity_is_course')::boolean then bad := bad || jsonb_build_object('case', x->>'code', 'why', 'identity names the course'); end if;
  end loop;
  if jsonb_array_length(v_res) < 19 then bad := bad || jsonb_build_object('why', 'cases found ' || jsonb_array_length(v_res) || ' of 19'); end if;
  perform set_config('s2224.stage3_cases', jsonb_build_object('bad', bad, 'cases', (select jsonb_agg(e - 'course_id') from jsonb_array_elements(v_res) e))::text, true);
end $t1$;

do $t2$
declare
  v_pages int := 1500;   -- fixed: sample of bound Australian pages (about a fifth hold a fee reading that prints a register code)
  r record; n int := 0; same int := 0; contra jsonb := '[]'::jsonb; other jsonb := '[]'::jsonb; v_new boolean; v_old boolean; v_idc uuid;
  v1 jsonb := current_setting('s2224.stage3_cases')::jsonb;
begin
  for r in
    select g.evidence_id, x.output, g.course_id, g.provider_id, g.course_code
      from (select g0.evidence_id, g0.course_id, c.provider_id, c.course_code
              from pipeline.coverage_course_pages g0
              join catalogue.courses c on c.id = g0.course_id
              join catalogue.providers p on p.id = c.provider_id join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 = 'AU'
             where g0.status = 'bound' and g0.evidence_id is not null
             order by md5(g0.evidence_id::text) limit v_pages) g
      cross join lateral (select ri.output from pipeline.reader_job_item_results ri
                           where ri.evidence_id = g.evidence_id and ri.status = 'ok' and jsonb_typeof(ri.output->'fee') = 'object'
                           order by ri.recorded_at desc limit 1) x
     where nullif(btrim(x.output->>'cricos'), '') is not null
  loop
    n := n + 1;
    v_old := upper(r.output->>'cricos') = upper(r.course_code);
    select i.course_id into v_idc from security.course_identity_v2(r.provider_id, r.evidence_id) i limit 1;
    v_new := (v_idc is null or v_idc = r.course_id)
             and upper(btrim(security.read_register_code_v1(r.provider_id, r.output))) = upper(btrim(r.course_code));
    if v_new = v_old then same := same + 1;
    elsif v_old and v_idc is not null and v_idc <> r.course_id then contra := contra || to_jsonb(left(r.evidence_id::text, 8));
    else other := other || to_jsonb(left(r.evidence_id::text, 8)); end if;
  end loop;
  if n = 0 then raise exception 's2224 stage 3 test FAILED: no Australian fee reading with a printed code in the sample'; end if;
  if jsonb_array_length(v1->'bad') > 0 or jsonb_array_length(other) > 0 then
    raise exception 's2224 stage 3 test FAILED · %', jsonb_build_object('part1', v1, 'part2', jsonb_build_object('readings', n, 'same', same,
      'contradiction_refused', contra, 'other_differences', other))::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 3 · %', jsonb_build_object('part1', v1, 'part2', jsonb_build_object('readings', n, 'same', same,
    'contradiction_refused', contra, 'other_differences', 0))::text;
end $t2$;
