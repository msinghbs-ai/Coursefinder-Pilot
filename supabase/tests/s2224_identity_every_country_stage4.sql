-- Guards: CF-247 s2224 Identity-EveryCountry stage 4 (COORD-S1 release 346 §1 and §2; stage 6, release 349 §1: each writer must hold at least one case by audience). Run after the migration, then rolled back.
-- Part 1, audience before a write: for every university whose all.audience_patterns has entries labelled not_offered (configuration), its bound
-- pages that security.page_audience_not_offered_v1 matches; on the newest fields reading of each such page with a fee, and the newest with a read
-- start, the fee writer and the start writer themselves run scoped to those courses. None of those courses may reach the write (admitted,
-- unchanged, month_only, or stopped only by the write fence, as this test holds no claim); each must be held with the named reason.
-- When no live not_offered page has a start reading on its active version, the starts part adds one rolled-back not_offered word (release 389 §4).
-- Part 2, nothing changes without configuration: on a sample of bound pages of universities with no not_offered entry, the function matches none.
-- Part 3, provider types: security.d74_course_pages_v1 differs from the definition read only by its provider type line and (T20.3) its
-- printed-code key, and the setting
-- d74.proof_provider_types holds today's two values, so the four page proofs read the same providers as before.
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_max int := 12;       -- fixed: courses per writer in this test (one statement under the time limit)
  v_sample int := 400;   -- fixed: bound pages sampled for part 2
  j record; v_out jsonb; fee jsonb := '[]'::jsonb; st jsonb := '[]'::jsonb; bad jsonb := '[]'::jsonb; x jsonb; v_hits int := 0; v_n int := 0;
  v_def text; v_word text; v_wprov uuid; v_wev uuid;
begin
  -- part 1 (fees)
  for j in
    with pv as (select distinct r.provider_id from pipeline.reader_rules r
                 where r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null and r.provider_id is not null
                   and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                                where lower(btrim(split_part(e, '=', 1))) = 'not_offered')),
    pg as (select g.course_id, g.evidence_id, c.provider_id, c.course_code from pv
             join catalogue.courses c on c.provider_id = pv.provider_id and c.lifecycle_status = 'active'
             join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null),
    hit as (select pg.*, (select ri.job_id from pipeline.reader_job_item_results ri where ri.evidence_id = pg.evidence_id and ri.status = 'ok'
                           and jsonb_typeof(ri.output->'fee') = 'object' order by ri.recorded_at desc limit 1) job_id
              from pg where security.page_audience_not_offered_v1(pg.provider_id, pg.evidence_id) is not null),
    -- read with the settings version that is active, so the audience check is the hold this part shows (29 Dec 2026, release 385 §2)
    pick as (select * from hit where job_id is not null and security.d74_job_mapping_active_v1(provider_id, job_id, 'fees') order by course_code limit v_max)
    select p.job_id, jsonb_agg(jsonb_build_object('code', p.course_code, 'course_id', p.course_id)) cases from pick p group by p.job_id
  loop
    v_out := security.reader_job_admit_fees_v1(j.job_id, jsonb_build_object('scope_courses', (select jsonb_agg(c->>'course_id') from jsonb_array_elements(j.cases) c)));
    for x in select * from jsonb_array_elements(j.cases) loop
      fee := fee || jsonb_build_object('code', x->>'code', 'job', left(j.job_id::text, 8), 'outcome',
        coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = x->>'course_id'),
                 (select 'held:' || string_agg(distinct h->>'reason', ',') from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h
                   where h->>'course_id' = x->>'course_id'),
                 'not_in_writer'));
    end loop;
  end loop;
  -- part 1 (starts). Release 389 §4: the start writer must be exercised. When no live not_offered page has a start reading on its active settings
  -- version that prints the course's own register code today (on 29 Dec every such reading was refused read_does_not_name_course first), the active entry list of a university with not_offered entries gains, inside this transaction only, one not_offered word
  -- printed on the fenced page text of its first such course by code (fixture, rolled back; as stage 6 does), so the hold is shown on a live reading.
  if not exists (
      select 1 from pipeline.reader_rules r
        join catalogue.courses c on c.provider_id = r.provider_id and c.lifecycle_status = 'active'
        join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
        cross join lateral (select ri.job_id, ri.output from pipeline.reader_job_item_results ri where ri.evidence_id = g.evidence_id and ri.status = 'ok'
                              and ri.output->>'intake_status' = 'read' order by ri.recorded_at desc limit 1) q
       where r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null and r.provider_id is not null
         and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                      where lower(btrim(split_part(e, '=', 1))) = 'not_offered')
         and security.page_audience_not_offered_v1(c.provider_id, g.evidence_id) is not null
         -- the reading prints the course's own register code, so identity and the read's own code let it reach the audience check
         and q.output->'cricos_codes' = jsonb_build_array(c.course_code)
         and security.d74_job_mapping_active_v1(c.provider_id, q.job_id, 'intakes')) then
    select m[1], k.provider_id, g.evidence_id into v_word, v_wprov, v_wev
      from pipeline.reader_rules r
      join catalogue.courses k on k.provider_id = r.provider_id and k.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
      cross join lateral (select i.outcome, i.course_id from security.course_identity_outcome_v2(k.provider_id, g.evidence_id) i limit 1) idn
      cross join lateral (select ri.job_id, ri.output from pipeline.reader_job_item_results ri where ri.evidence_id = g.evidence_id and ri.status = 'ok'
                            and ri.output->>'intake_status' = 'read' order by ri.recorded_at desc limit 1) q
      join pipeline.reader_job_results t on t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route and i.result_reader_version = t.reader_version and i.fenced)
      cross join lateral regexp_matches(t.output->>'text', '\y([A-Za-z]{9,})\y', 'g') m
     where r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null and r.provider_id is not null
       and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                    where lower(btrim(split_part(e, '=', 1))) = 'not_offered')
       and idn.outcome = 'matched' and idn.course_id = k.id
       and security.page_audience_not_offered_v1(k.provider_id, g.evidence_id) is null
       and q.output->'cricos_codes' = jsonb_build_array(k.course_code) and security.d74_job_mapping_active_v1(k.provider_id, q.job_id, 'intakes')
     order by upper(k.course_code), length(m[1]) desc, m[1] limit 1;
    if v_word is not null then
      update pipeline.reader_rules r set value = r.value || jsonb_build_array('not_offered=' || v_word)
       where r.scope = 'provider' and r.provider_id = v_wprov and r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null;
    end if;
  end if;
  for j in
    with pv as (select distinct r.provider_id from pipeline.reader_rules r
                 where r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null and r.provider_id is not null
                   and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                                where lower(btrim(split_part(e, '=', 1))) = 'not_offered')),
    pg as (select g.course_id, g.evidence_id, c.provider_id, c.course_code from pv
             join catalogue.courses c on c.provider_id = pv.provider_id and c.lifecycle_status = 'active'
             join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null),
    hit as (select pg.*, (select ri.job_id from pipeline.reader_job_item_results ri where ri.evidence_id = pg.evidence_id and ri.status = 'ok'
                           and ri.output->>'intake_status' = 'read' order by ri.recorded_at desc limit 1) job_id
              from pg where security.page_audience_not_offered_v1(pg.provider_id, pg.evidence_id) is not null),
    -- read with the settings version that is active, so the audience check is the hold this part shows (29 Dec 2026, release 385 §2)
    pick as (select * from hit where job_id is not null and security.d74_job_mapping_active_v1(provider_id, job_id, 'intakes')
              order by (evidence_id is not distinct from v_wev) desc, course_code limit v_max)  -- the fixture page first, when there is one
    select p.job_id, jsonb_agg(jsonb_build_object('code', p.course_code, 'course_id', p.course_id)) cases from pick p group by p.job_id
  loop
    v_out := security.reader_job_admit_intakes_v1(j.job_id, jsonb_build_object('scope_courses', (select jsonb_agg(c->>'course_id') from jsonb_array_elements(j.cases) c)));
    for x in select * from jsonb_array_elements(j.cases) loop
      st := st || jsonb_build_object('code', x->>'code', 'job', left(j.job_id::text, 8), 'outcome',
        coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = x->>'course_id'), 'not_in_writer'));
    end loop;
  end loop;
  for x in select * from jsonb_array_elements(fee) loop
    if x->>'outcome' ~ '(^|,)(admitted|unchanged)|UNFENCED_GOVERNED_WRITE' then bad := bad || jsonb_build_object('fee', x->>'code', 'why', 'reaches the write: ' || (x->>'outcome')); end if;
    if x->>'outcome' <> 'not_in_writer' and x->>'outcome' !~ 'NOT_OFFERED_TO_INTERNATIONAL' then bad := bad || jsonb_build_object('fee', x->>'code', 'why', 'not held by audience: ' || (x->>'outcome')); end if;
  end loop;
  for x in select * from jsonb_array_elements(st) loop
    if x->>'outcome' ~ '(^|,)(admitted|unchanged|month_only)' then bad := bad || jsonb_build_object('start', x->>'code', 'why', 'reaches the write: ' || (x->>'outcome')); end if;
    -- stage 6 (release 349 §1): identity and the read's own register code act before the audience check (release 347 §2), so a start refused there
    -- by name is not reaching the write either; every other outcome must be the audience hold
    if x->>'outcome' <> 'not_in_writer' and x->>'outcome' !~ 'not_offered_to_international'
       and x->>'outcome' !~ '^(refused|held):(identity_|read_does_not_name_course$|no_identity_outcome$)' then
      bad := bad || jsonb_build_object('start', x->>'code', 'why', 'not held by audience: ' || (x->>'outcome')); end if;
  end loop;
  -- stage 6: both writers must be exercised, each with at least one audience hold
  if not exists (select 1 from jsonb_array_elements(st) e where e->>'outcome' ~ 'not_offered_to_international') then
    bad := bad || jsonb_build_object('why', 'no start held by the audience check: the start writer not exercised'); end if;
  if not exists (select 1 from jsonb_array_elements(fee) e where e->>'outcome' ~ 'NOT_OFFERED_TO_INTERNATIONAL') then
    bad := bad || jsonb_build_object('why', 'no fee held by the audience check: the fee writer not exercised'); end if;
  if jsonb_array_length(fee) = 0 and jsonb_array_length(st) = 0 then bad := bad || jsonb_build_object('why', 'no matched page with a fee or start reading: part 1 not exercised'); end if;

  -- part 2: universities with no not_offered entry: nothing matches
  select count(*), count(*) filter (where security.page_audience_not_offered_v1(s.provider_id, s.evidence_id) is not null) into v_n, v_hits
    from (select g.evidence_id, c.provider_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
           where g.status = 'bound' and g.evidence_id is not null
             and not exists (select 1 from pipeline.reader_rules r where r.provider_id = c.provider_id and r.field = 'all' and r.rule_key = 'audience_patterns'
                               and r.state = 'active' and r.retired_at is null
                               and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                                            where lower(btrim(split_part(e, '=', 1))) = 'not_offered'))
           order by md5(g.evidence_id::text) limit v_sample) s;
  if v_hits > 0 then bad := bad || jsonb_build_object('why', 'pages matched with no not_offered entry: ' || v_hits); end if;

  -- part 3: provider types
  v_def := pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  -- T20.3 (release 385 §2): its printed-code join also reads the code under its own scheme's key (Australia: cricos, the same key)
  if md5(replace(replace(v_def, $$      and provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))  -- CF-247 s2224 stage 4 (release 346 §2): setting$$,
                 $$      and provider_type.code in ('university','university_college')$$),
                 $$=upper(result.output->>lower(cr.scheme))  -- s2224 T20.3 (release 385 §2): the printed code under its own scheme's key$$,
                 $$=upper(result.output->>'cricos')$$)) <> '8bd5b78a577b5da2aa3cea0e811bbd1e' then
    bad := bad || jsonb_build_object('why', 'd74_course_pages_v1 differs beyond its provider type and printed-code lines'); end if;
  if security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb) is distinct from array['university', 'university_college'] then
    bad := bad || jsonb_build_object('why', 'd74.proof_provider_types is not today''s two values'); end if;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 4 test FAILED · start fixture word % · starts % · bad % · fees % · part2 %', coalesce(v_word, 'none'), st::text, bad::text, fee::text, jsonb_build_object('pages', v_n, 'matched', v_hits)::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 4 · %', jsonb_build_object('fees', fee, 'starts', st, 'start_fixture_word', v_word, 'part2', jsonb_build_object('pages', v_n, 'matched', 0))::text;
end $t$;
