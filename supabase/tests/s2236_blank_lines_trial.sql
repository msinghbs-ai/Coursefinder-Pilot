-- Guards: CF-247 s2236 IntakeWording-FromSignedText, release 412 §1 (COORD-S1, 29 Dec 2026 13:40): after a label line, blank lines are skipped before
-- the first value line, and a blank line ends the block only after at least one value line. Run after the migration, then rolled back.
-- The rolled-back trial at the university release 407 names (looked up by name read-only; the label values are set only inside this test, the
-- same two as the main test supabase/tests/s2236_intake_wording_signed_text.sql): for each active intake whose own copy has a signed reading, the
-- block reader now against the reader before 412 §1 (followed inline): the rows whose wording gains a line, the rows that were the label alone
-- before and after, and no row that loses wording. Kept apart from the main test so that one stays inside its time. No planner call.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit

do $t$
declare
  wl uuid; v_c record; v_lab text; v_aft int; v_sig text; v_ol text[]; v_oo text[]; v_ob text; o_n int; oi int; oj int; m_old text; m_new text;
  w_all int := 0; w_rows int := 0; w_gain int := 0; w_lost int := 0; w_lab_old int := 0; w_lab_new int := 0; v_cron bigint;
  labels jsonb := '["^\\s*intake( periods)?\\s*$", "^\\s*starting dates\\s*$"]';
begin
  select count(*) into v_cron from cron.job where active;
  select id into wl from catalogue.providers where canonical_name = 'The University of Western Australia';
  if wl is null then raise exception 's2236 trial: the proof university is not found'; end if;
  if security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', null) is not null then
    raise exception 's2236 trial: the proof university already has label patterns (the trial would not show the change)'; end if;
  perform security.reader_rule_set_v1('provider', wl, 'intakes', 'wording_label_patterns', labels, 's2236 rolled-back trial (release 412 §1)');
  v_lab := security.mapping_autobuild_alt_v1(security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', '[]'::jsonb));
  v_aft := security.pipeline_num_v1('intake_dates.wording_lines_after_label', 1)::int;
  for v_c in select i.id, i.evidence_id, e.content_hash from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
               join pipeline.evidence_artifacts e on e.id = i.evidence_id where c.provider_id = wl and i.status = 'active' loop
    w_all := w_all + 1;
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_sig from pipeline.reader_job_results t
     where t.evidence_id = v_c.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_c.content_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    continue when v_sig is null;
    w_rows := w_rows + 1;
    m_new := security.intake_wording_signed_lines_v1(v_sig, v_lab, v_aft);
    -- the reader before 412 §1, followed inline: a blank line ended the block at once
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
  end loop;
  if w_lost > 0 or w_gain = 0 or w_lab_new >= w_lab_old then
    raise exception 's2236 trial (412 §1): skipping blank lines after a label did not add wording only: rows %, gained %, label alone % -> %, lost %',
      w_rows, w_gain, w_lab_old, w_lab_new, w_lost; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2236 trial: the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2236 trial (412 §1): active intakes %, with a signed reading %, wording gains a line %, label alone % -> %, lose wording %',
    w_all, w_rows, w_gain, w_lab_old, w_lab_new, w_lost;
end $t$;
