-- Guards: CF-247 s2236 IntakeWording-FromSignedText with IntakeGate-YearBesideStartWords (COORD-S1 release 407 §1 with release 403 §1). Run after
-- the migration, then rolled back. The two proof universities are the ones releases 403 and 407 name; they are looked up by name read-only, and
-- their rule values are set here only inside this rolled-back test (configuration sets the real values, never code).
--   (A) release 403's four cases on step 3c's decision (invented shapes) and the two pure helpers;
--   (B) year words (403): at the university of release 403, with the start words set, the planner's fills that the writer's own gate held only for
--       TARGET_YEAR_UNPROVED pass, except where a year beside the start wording is not the year being dated; every passing start is a date of the
--       university's approved calendar; without the words nothing changes;
--   (C) wording from the signed text (407): at the university of release 407, with label patterns set, the planner looks at more rows again (the
--       fingerprint takes the source), every wording it reads is a label line of the signed reading of the intake's own copy, and the Rule B
--       qualification trial gives one date for each month;
--   (D) a row whose wording comes from intake_context keeps its fingerprint; an intake whose own copy has no signed reading takes no wording from
--       another copy of the same course;
--   (E) the validator's qualified set, the D74 build key, the planner and the active jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint;
  v_plan text := (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure);
  yd uuid; wl uuid; v_fams text[]; v_ids uuid[]; r record; v_gate jsonb; ph text;
  b_fill int := 0; b_pass int := 0; b_year int := 0; a_fill int := 0; a_pass int := 0; a_year int := 0; a_badcal int := 0;
  w_before int; w_after int; w_signed int := 0; w_notlabel int := 0; q jsonb; m text; v_n int; v_c record;
  labels jsonb := '["^\\s*intake( periods)?\\s*$", "^\\s*starting dates\\s*$"]';
  words jsonb := '["\\mintake", "\\mcommencement", "\\mstart", "\\msemester", "\\mtrimester", "\\mterm\\M", "\\mstudy period"]';
begin
  select count(*) into v_cron from cron.job where active;
  -- (A)
  if security.intake_page_years_refuse_v1('[2026]', E'Commencement: Semester 1; Semester 2\nAbout\nContact\n© 2026 Footer', '\mcommencement', 2027) then
    raise exception 's2236 (A1): a footer year alone still refuses'; end if;
  if not security.intake_page_years_refuse_v1('[2026]', E'Commencement\n2026 intake\nAbout', '\mcommencement', 2027) then
    raise exception 's2236 (A2): a 2026 intake beside the start wording does not refuse'; end if;
  if not security.intake_page_years_refuse_v1('[2026, 2027]', E'Commencement 2026\n2027', '\mcommencement', 2027) then
    raise exception 's2236 (A3): 2026 and 2027 beside the start wording do not refuse'; end if;
  if security.intake_page_years_refuse_v1('[]', E'Commencement: Semester 1\nAbout', '\mcommencement', 2027) then
    raise exception 's2236 (A4): a page that prints no year refuses'; end if;
  if not security.intake_page_years_refuse_v1('[2026]', E'Commencement: Semester 1\n© 2026', null, 2027) then
    raise exception 's2236 (A5): with no words the page-wide list no longer refuses as before'; end if;
  if security.intake_wording_signed_lines_v1(E'Intake\nFebruary and July\nDuration\n3 years', '^\s*intake\s*$', 1) is distinct from 'Intake February and July' then
    raise exception 's2236 (A6): the label line and the line under it are not the wording'; end if;

  select id into yd from catalogue.providers where canonical_name = 'The University of Notre Dame Australia';
  select id into wl from catalogue.providers where canonical_name = 'The University of Western Australia';
  if yd is null or wl is null then raise exception 's2236: a proof university is not found'; end if;
  if security.reader_rule_v1(yd, 'intakes', 'year_context_words', null) is not null or security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', null) is not null then
    raise exception 's2236: a proof university already has a value for the new keys (the test would not show the change)'; end if;
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                    from (select distinct z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved') pp
                    cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s
                   where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');

  -- (B) the planner and the writer's own gate, with the writer's arguments, before and after the start words are set
  v_ids := array(select id from catalogue.courses where provider_id = yd and lifecycle_status = 'active');
  foreach ph in array array['before', 'after'] loop
    if ph = 'after' then perform security.reader_rule_set_v1('provider', yd, 'intakes', 'year_context_words', words, 's2236 rolled-back test'); end if;
    for r in select * from security.intake_dates_plan_v3(v_ids, 5000) where outcome = 'filled' loop
      v_gate := security.intake_fill_gate_v2(r.intake_id, r.periods, r.page_quote, r.deadline_quote, r.new_deadline is not null, v_fams, coalesce(r.new_year, extract(year from r.new_start)::int));
      if ph = 'before' then
        b_fill := b_fill + 1; if not (v_gate ? 'hold') then b_pass := b_pass + 1; elsif v_gate->>'hold' = 'TARGET_YEAR_UNPROVED' then b_year := b_year + 1; end if;
      else
        a_fill := a_fill + 1;
        if not (v_gate ? 'hold') then
          a_pass := a_pass + 1;
          if not exists (select 1 from security.calendar_dated_periods_v2(yd) s where s.kind = 'start' and s.on_date = r.new_start) then a_badcal := a_badcal + 1; end if;
        elsif v_gate->>'hold' = 'TARGET_YEAR_UNPROVED' then a_year := a_year + 1; end if;
      end if;
    end loop;
  end loop;
  raise notice 's2236 (B): fills % -> %; passed % -> %; TARGET_YEAR_UNPROVED % -> %', b_fill, a_fill, b_pass, a_pass, b_year, a_year;
  if b_fill <> a_fill or a_pass <= b_pass or a_year >= b_year or a_pass + a_year > b_pass + b_year or a_badcal > 0 then
    raise exception 's2236 (B): the start words did not free the footer-year holds as release 403 asks (or a passing start is not a calendar date): fills % -> %, passed % -> %, year holds % -> %, off-calendar %',
      b_fill, a_fill, b_pass, a_pass, b_year, a_year, a_badcal; end if;

  -- (C) wording from the signed text: more rows looked at again; every signed wording is label lines of the intake's own copy
  v_ids := array(select id from catalogue.courses where provider_id = wl and lifecycle_status = 'active');
  select count(*) into w_before from security.intake_dates_plan_v3(v_ids, 5000);
  perform security.reader_rule_set_v1('provider', wl, 'intakes', 'wording_label_patterns', labels, 's2236 rolled-back test');
  select count(*) into w_after from security.intake_dates_plan_v3(v_ids, 5000);
  for v_c in select i.id, i.course_id, i.evidence_id, e.source_url, e.content_hash from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
               join pipeline.evidence_artifacts e on e.id = i.evidence_id where c.provider_id = wl and i.status = 'active' loop
    select w.wording into m from security.intake_page_wording_v2(v_c.course_id, v_c.evidence_id, v_c.source_url) w where w.source = 'signed_text';
    if m is not null then
      w_signed := w_signed + 1;
      if not exists (select 1 from pipeline.reader_job_results t where t.evidence_id = v_c.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_c.content_hash and t.status = 'ok'
                       and position(split_part(split_part(m, ' | ', 1), ' ', 1) in t.output->>'text') > 0) then w_notlabel := w_notlabel + 1; end if;
    end if;
  end loop;
  q := security.intake_rule_b_qualify_one_v1(wl);
  select count(*) into v_n from jsonb_each(coalesce(q->'dates', '{}'::jsonb)) d where (select count(*) from jsonb_object_keys(d.value)) <> 1;
  raise notice 's2236 (C): planner rows % -> %; signed wordings %; Rule B trial months %', w_before, w_after, w_signed, q->'dates';
  if w_after <= w_before or w_signed = 0 or w_notlabel > 0 or v_n > 0 or jsonb_typeof(q->'dates') <> 'object' or (select count(*) from jsonb_object_keys(q->'dates')) = 0 then
    raise exception 's2236 (C): the signed wording is not read as release 407 asks: rows % -> %, signed %, not from the own copy %, months with more than one date %', w_before, w_after, w_signed, w_notlabel, v_n; end if;

  -- (D) intake_context wording keeps its fingerprint (the old formula); no wording from another copy
  for v_c in select i.course_id, i.evidence_id, e.source_url from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = i.evidence_id
               join pipeline.coverage_course_pages g on g.course_id = i.course_id and jsonb_typeof(g.candidates->'intake_context') = 'array' and jsonb_array_length(g.candidates->'intake_context') > 0
              where i.status = 'active' limit 200 loop  -- fixed: a sample for the test
    select w.wording, w.source into m, ph from security.intake_page_wording_v2(v_c.course_id, v_c.evidence_id, v_c.source_url) w;
    if ph = 'intake_context' and security.intake_wording_fp_v1(v_c.course_id, v_c.evidence_id)
         is distinct from md5(coalesce((select string_agg(s, '|' order by s) from (select distinct s from unnest(string_to_array(m, ' | ')) s) z), '')) then
      raise exception 's2236 (D1): an intake_context wording changed its fingerprint'; end if;
  end loop;
  for v_c in select i.course_id, i.evidence_id, e.source_url from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = wl
               join pipeline.evidence_artifacts e on e.id = i.evidence_id
              where i.status = 'active'
                and not exists (select 1 from pipeline.reader_job_results t where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = e.content_hash and t.status = 'ok')
                and exists (select 1 from catalogue.course_intakes i2 join pipeline.reader_job_results t2 on t2.evidence_id = i2.evidence_id and t2.route = 'page_text_v1' and t2.status = 'ok'
                             where i2.course_id = i.course_id and i2.evidence_id <> i.evidence_id) loop
    if exists (select 1 from security.intake_page_wording_v2(v_c.course_id, v_c.evidence_id, v_c.source_url) w where w.source = 'signed_text') then
      raise exception 's2236 (D2): wording was taken from another copy of the course'; end if;
  end loop;

  -- (E)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 or security.d74_build_key_v1() is distinct from v_bkey
     or (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from v_plan
     or (select count(*) from cron.job where active) <> v_cron then
    raise exception 's2236 (E): the validator, the D74 build key, the planner or the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2236: (B) fills % passed % -> %, year holds % -> %; (C) planner rows % -> %, signed wordings %, Rule B months %',
    a_fill, b_pass, a_pass, b_year, a_year, w_before, w_after, w_signed, q->'dates';
end $t$;
