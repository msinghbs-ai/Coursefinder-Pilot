-- Guards: CF-247 s2236 IntakeWording-FromSignedText with IntakeGate-YearBesideStartWords (COORD-S1 release 407 §1 with release 403 §1). Run after
-- the migration, then rolled back. The two proof universities are the ones releases 403 and 407 name; they are looked up by name read-only, and
-- their rule values are set here only inside this rolled-back test (configuration sets the real values, never code).
--   (A) release 403's four cases on step 3c's decision (invented shapes) and the two pure helpers;
--   (B) year words (403): at the university of release 403, with the start words set, the planner's fills that the writer's own gate held only for
--       TARGET_YEAR_UNPROVED pass, except where a year beside the start wording is not the year being dated; every passing start is a date of the
--       university's approved calendar; without the words nothing changes;
--   (C) wording from the signed text (407): at the university of release 407, with label patterns set, the planner looks at more rows again (the
--       fingerprint takes the source), every wording it reads is a label line of the signed reading of the intake's own copy, and the Rule B
--       qualification trial gives one date for each month; release 412 §1 trial: with blank lines after a label skipped, the rows whose wording
--       gains a line (the reader before 412 §1 is followed inline for the comparison), and no row loses wording;
--   (D) a row whose wording comes from intake_context keeps its fingerprint; an intake whose own copy has no signed reading takes no wording from
--       another copy of the same course;
--   (F) #2646: through the gate, on real intakes whose reading carries no page-wide year list, with the words set a year beside the start wording
--       refuses and a footer year alone does not; with no words the whole-page check is as before;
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
  v_lab text; v_aft int; v_sig text; v_ol text[]; v_oo text[]; v_ob text; o_n int; oi int; oj int; m_old text; m_new text;
  w_rows int := 0; w_gain int := 0; w_lost int := 0; w_lab_old int := 0; w_lab_new int := 0;
  labels jsonb := '["^\\s*intake( periods)?\\s*$", "^\\s*starting dates\\s*$"]';
  f_y int; f_sel int := 0; f_provs uuid[] := '{}'; f_g1 jsonb; f_g2 jsonb;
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
  -- release 412 §1: label, blank lines, value (the blanks are skipped); label, value, blank, next label (the blank ends the block after the value)
  if security.intake_wording_signed_lines_v1(E'Intake\n\n \nFebruary and July\nDuration\n3 years', '^\s*intake\s*$', 1) is distinct from 'Intake February and July' then
    raise exception 's2236 (A7): blank lines after the label are not skipped before the first value line'; end if;
  if security.intake_wording_signed_lines_v1(E'Intake\nFebruary\n\nStarting dates\nJuly\n\nDuration', '^\s*intake\s*$|^\s*starting dates\s*$', 3)
       is distinct from 'Intake February | Starting dates July' then
    raise exception 's2236 (A8): a blank line after a value line does not end the block, or the next label does not open its own'; end if;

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
  v_lab := security.mapping_autobuild_alt_v1(security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', '[]'::jsonb));
  v_aft := security.pipeline_num_v1('intake_dates.wording_lines_after_label', 1)::int;
  for v_c in select i.id, i.course_id, i.evidence_id, e.source_url, e.content_hash from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
               join pipeline.evidence_artifacts e on e.id = i.evidence_id where c.provider_id = wl and i.status = 'active' loop
    select w.wording into m from security.intake_page_wording_v2(v_c.course_id, v_c.evidence_id, v_c.source_url) w where w.source = 'signed_text';
    -- release 412 §1 trial: the same signed reading through the block reader now and through the reader before 412 §1 (followed inline)
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_sig from pipeline.reader_job_results t
     where t.evidence_id = v_c.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_c.content_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    if v_sig is not null then
      w_rows := w_rows + 1;
      m_new := security.intake_wording_signed_lines_v1(v_sig, v_lab, v_aft);
      v_ol := regexp_split_to_array(v_sig, E'\r?\n'); o_n := coalesce(array_length(v_ol, 1), 0); v_oo := '{}';
      for oi in 1 .. o_n loop
        if btrim(v_ol[oi]) <> '' and v_ol[oi] ~* v_lab then
          v_ob := btrim(v_ol[oi]); oj := oi + 1;
          while oj <= least(o_n, oi + v_aft) loop
            exit when btrim(v_ol[oj]) = '' or v_ol[oj] ~* v_lab;
            v_ob := v_ob || ' ' || btrim(v_ol[oj]); oj := oj + 1;
          end loop;
          v_ob := regexp_replace(v_ob, '\s+', ' ', 'g');
          if not (v_ob = any (v_oo)) then v_oo := v_oo || v_ob; end if;
        end if;
      end loop;
      m_old := nullif(array_to_string(v_oo, ' | '), '');
      if m_new is distinct from m_old then w_gain := w_gain + 1; end if;
      if (m_old is not null and m_new is null) or length(coalesce(m_new, '')) < length(coalesce(m_old, '')) then w_lost := w_lost + 1; end if;
      if m_old is not null and not exists (select 1 from unnest(string_to_array(m_old, ' | ')) x where x !~* v_lab) then w_lab_old := w_lab_old + 1; end if;
      if m_new is not null and not exists (select 1 from unnest(string_to_array(m_new, ' | ')) x where x !~* v_lab) then w_lab_new := w_lab_new + 1; end if;
    end if;
    if m is not null then
      w_signed := w_signed + 1;
      if not exists (select 1 from pipeline.reader_job_results t where t.evidence_id = v_c.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_c.content_hash and t.status = 'ok'
                       and position(split_part(split_part(m, ' | ', 1), ' ', 1) in t.output->>'text') > 0) then w_notlabel := w_notlabel + 1; end if;
    end if;
  end loop;
  q := security.intake_rule_b_qualify_one_v1(wl);
  select count(*) into v_n from jsonb_each(coalesce(q->'dates', '{}'::jsonb)) d where (select count(*) from jsonb_object_keys(d.value)) <> 1;
  raise notice 's2236 (C): planner rows % -> %; signed wordings %; Rule B trial months %', w_before, w_after, w_signed, q->'dates';
  raise notice 's2236 (C, 412 §1): active intakes with a signed reading %; wording gains a line %; label alone before % -> after %; rows losing wording %',
    w_rows, w_gain, w_lab_old, w_lab_new, w_lost;
  if w_lost > 0 or w_gain = 0 or w_lab_new >= w_lab_old then
    raise exception 's2236 (C, 412 §1): skipping blank lines after a label did not add wording only: rows %, gained %, label alone % -> %, lost %',
      w_rows, w_gain, w_lab_old, w_lab_new, w_lost; end if;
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

  -- (F) #2646 (QA) through the writer's own gate on real undated intakes whose reading carries no page-wide year list (international view proved,
  -- a signed reading of the same bytes stored), one per university, up to three. The signed reading is replaced inside this rolled-back test by
  -- invented shapes for the target year y. Selected only when the gate reaches step 3c's page check: with no words, a page reading "About" passes
  -- it and one reading "Commencement y-1" refuses. Then: with no words, "Commencement y-1 / About / Contact / © y" passes as before (F3); with the
  -- words set, the same page refuses (F1) and "Commencement / About / Contact / © y-1" does not (F2). The year-list case is (A) and (B).
  f_y := extract(year from now() at time zone 'Australia/Melbourne')::int + 1;
  for v_c in select x.id, x.evidence_id, c2.provider_id, e.content_hash,
                    (select r2.output from pipeline.reader_job_item_results r2 where r2.evidence_id = x.evidence_id and r2.status = 'ok' order by r2.recorded_at desc limit 1) o
               from catalogue.course_intakes x join catalogue.courses c2 on c2.id = x.course_id and c2.lifecycle_status = 'active'
               join pipeline.evidence_artifacts e on e.id = x.evidence_id
              where x.status = 'active' and x.start_date is null
                and c2.provider_id in (select z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved')
                and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = x.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash)
              order by x.id limit 2000 loop  -- fixed: candidates read for the test
    exit when f_sel >= 3;  -- fixed: three universities are enough for the test
    continue when v_c.o->'international_view' is distinct from 'true'::jsonb or jsonb_typeof(v_c.o->'year_presence'->'intake_years') = 'array'
               or v_c.provider_id = any (f_provs) or security.reader_rule_v1(v_c.provider_id, 'intakes', 'year_context_words', null) is not null;
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
    select v_c.evidence_id, 'page_text_v1', 's2236-test-fixture', t.job_id, 'ok', jsonb_build_object('text', E'About\nContact'), v_c.content_hash
      from pipeline.reader_job_results t where t.evidence_id = v_c.evidence_id limit 1;
    f_g1 := security.intake_fill_gate_v2(v_c.id, '{}'::text[], null, null, false, '{}'::text[], f_y);
    update pipeline.reader_job_results set output = jsonb_build_object('text', 'Commencement ' || (f_y - 1))
     where evidence_id = v_c.evidence_id and route = 'page_text_v1' and reader_version = 's2236-test-fixture';
    f_g2 := security.intake_fill_gate_v2(v_c.id, '{}'::text[], null, null, false, '{}'::text[], f_y);
    continue when f_g2->>'hold' is distinct from 'TARGET_YEAR_UNPROVED' or f_g1->>'hold' = 'TARGET_YEAR_UNPROVED';
    f_sel := f_sel + 1; f_provs := f_provs || v_c.provider_id;
    update pipeline.reader_job_results set output = jsonb_build_object('text', format(E'Commencement %s\nAbout\nContact\n© %s', f_y - 1, f_y))
     where evidence_id = v_c.evidence_id and route = 'page_text_v1' and reader_version = 's2236-test-fixture';
    if security.intake_fill_gate_v2(v_c.id, '{}'::text[], null, null, false, '{}'::text[], f_y)->>'hold' = 'TARGET_YEAR_UNPROVED' then
      raise exception 's2236 (F3): with no words and no year list, the whole-page check no longer works as before'; end if;
    perform security.reader_rule_set_v1('provider', v_c.provider_id, 'intakes', 'year_context_words', '["\\mcommencement"]'::jsonb, 's2236 rolled-back test');
    if security.intake_fill_gate_v2(v_c.id, '{}'::text[], null, null, false, '{}'::text[], f_y)->>'hold' is distinct from 'TARGET_YEAR_UNPROVED' then
      raise exception 's2236 (F1): with the words and no year list, a year beside the start wording does not refuse'; end if;
    update pipeline.reader_job_results set output = jsonb_build_object('text', format(E'Commencement\nAbout\nContact\n© %s', f_y - 1))
     where evidence_id = v_c.evidence_id and route = 'page_text_v1' and reader_version = 's2236-test-fixture';
    if security.intake_fill_gate_v2(v_c.id, '{}'::text[], null, null, false, '{}'::text[], f_y)->>'hold' = 'TARGET_YEAR_UNPROVED' then
      raise exception 's2236 (F2): with the words and no year list, a footer year alone refuses'; end if;
  end loop;
  raise notice 's2236 (F): % intakes with no year list reached step 3c and gave #2646''s two cases', f_sel;
  if f_sel = 0 then raise exception 's2236 (F): no intake without a year list reached step 3c, so #2646''s cases were not shown'; end if;

  -- (E)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 or security.d74_build_key_v1() is distinct from v_bkey
     or (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from v_plan
     or (select count(*) from cron.job where active) <> v_cron then
    raise exception 's2236 (E): the validator, the D74 build key, the planner or the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2236: (B) fills % passed % -> %, year holds % -> %; (C) planner rows % -> %, signed wordings %, Rule B months %; (C 412) rows % gained % label alone % -> % lost %; (F) no-list intakes %',
    a_fill, b_pass, a_pass, b_year, a_year, w_before, w_after, w_signed, q->'dates', w_rows, w_gain, w_lab_old, w_lab_new, w_lost, f_sel;
end $t$;
