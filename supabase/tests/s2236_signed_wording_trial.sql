-- Guards: CF-247 s2236 IntakeWording-FromSignedText (COORD-S1 release 407 §1): at the university of release 407, with label patterns set, the
-- planner looks at more rows again (the fingerprint takes the source), and every wording it reads is a label line of the signed reading of the
-- intake's own copy. Run after the migration, then rolled back. Moved from supabase/tests/s2236_intake_wording_signed_text.sql (its part (C)) so
-- each test stays inside its time. The university is looked up by name read-only; its label values are set only inside this test.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  wl uuid; v_ids uuid[]; v_c record; m text; w_before int; w_after int; w_signed int := 0; w_notlabel int := 0; v_cron bigint;
  labels jsonb := '["^\\s*intake( periods)?\\s*$", "^\\s*starting dates\\s*$"]';
begin
  select count(*) into v_cron from cron.job where active;
  select id into wl from catalogue.providers where canonical_name = 'The University of Western Australia';
  if wl is null then raise exception 's2236 (C): the proof university is not found'; end if;
  if security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', null) is not null then
    raise exception 's2236 (C): the proof university already has label patterns (the test would not show the change)'; end if;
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
  raise notice 's2236 (C): planner rows % -> %; signed wordings %', w_before, w_after, w_signed;
  if w_after <= w_before or w_signed = 0 or w_notlabel > 0 then
    raise exception 's2236 (C): the signed wording is not read as release 407 asks: rows % -> %, signed %, not from the own copy %', w_before, w_after, w_signed, w_notlabel; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2236 (C): the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2236 (C): planner rows % -> %, signed wordings %', w_before, w_after, w_signed;
end $t$;
