-- Guards: CF-247 s2284 Intakes-OwnAwardCard (COORD-S1 release 464 section 2). Run after its migration in one transaction, then rolled back.
-- The university is picked at run time: the first whose refused starts stand on signed pages of award cards of the shape below. No university, code or month is written here.
--   (A) with no value in the key nothing changes: no refused row wakes and the fingerprints of other universities are equal; (B) with the key, the courses with their own card wake and are no
--   longer refused for their page, and none of them reads a month its card does not print; (C) with the university on the nearest-start list and the year words set, the gate holds every row
--   whose copy has no signed international view (release 467 section 2); the rows put on their course's own bound copy, which has one, are decided: up to two courses are written, each start in
--   a month of its own card; (D) those rows sleep again. Ends with CF-DBTEST-PASSED and the counts. Rolled back (scripts/ci/db-test.sh).
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_rule jsonb := '["start=^start dates?:", "code=^cricos code:", "end=^further information on fees listed", "international=^cricos code:", "domestic=^satac code"]';
        v_p uuid; o record; n int; m int; v_c uuid[]; v_own uuid[]; v_same int := 0; v_plan jsonb; v_gate jsonb; v_noy jsonb; v_pass uuid[]; v_c3 uuid[]; v_fams text[]; v_filled int; v_why jsonb; v_cost interval; t0 timestamptz;
        v_newly int; v_a jsonb; v_copy int; v_view jsonb;
begin
  for o in select q.provider_id, q.cs from (select d.provider_id, (array_agg(distinct d.course_id))[1:12] cs, count(*) k from pipeline.course_intake_dates d
              join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
             where d.reason like 'page not proved to be the course''s own (E16 refuse%' group by 1) q where q.k >= 20 order by q.k desc limit 25 loop
    select count(distinct i.course_id) into n from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id join pipeline.reader_job_results t on t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
     where i.course_id = any (o.cs) and i.status = 'active' and security.intake_award_card_read_v1(t.output->>'text', c.course_code, v_rule)->>'state' = 'own';
    if n >= 4 then v_p := o.provider_id; exit; end if;
  end loop;
  if v_p is null then raise exception 's2284: no university has refused starts on pages of award cards'; end if;
  select array_agg(distinct d.course_id) into v_c from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
   where d.provider_id = v_p and d.reason like 'page not proved to be the course''s own%' and not security.course_held_v1(d.course_id);
  -- (A)
  begin perform security.reader_rule_check_v1('intakes', 'award_cards', v_rule, null); raise exception 's2284 (A): the key is accepted outside a university' using errcode = 'P0002';
  exception when invalid_parameter_value then null; end;
  if security.reader_rule_v1(v_p, 'intakes', 'award_cards', null) is not null then raise exception 's2284 (A): the key holds a value'; end if;
  select count(*) into n from security.intake_dates_plan_v3(v_c, 1000) q join pipeline.course_intake_dates d on d.intake_id = q.intake_id where q.inputs_fp is distinct from d.inputs_fp;
  if n <> 0 then raise exception 's2284 (A): % refused rows have another fingerprint with no value set', n; end if;
  for o in select d.provider_id, (array_agg(distinct d.course_id))[1:40] cs from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
            where d.next_revisit_at < now() and d.provider_id <> v_p group by 1 having count(*) > 10 order by d.provider_id desc limit 3 loop
    continue when jsonb_array_length(coalesce(security.reader_rule_v1(o.provider_id, 'intakes', 'companion_pages', null), '[]'::jsonb)) + jsonb_array_length(coalesce(security.reader_rule_v1(o.provider_id, 'intakes', 'year_context_words', null), '[]'::jsonb)) > 0;
    select count(*) filter (where q.inputs_fp = d.inputs_fp), count(*) filter (where q.inputs_fp = d.inputs_fp and (d.next_revisit_at is null or d.next_revisit_at > now())) into n, m
      from security.intake_dates_plan_v3(o.cs, 300) q join pipeline.course_intake_dates d on d.intake_id = q.intake_id;
    if m <> 0 then raise exception 's2284 (A): % rows of another university are planned though nothing changed', m; end if;
    v_same := v_same + n;
  end loop;
  t0 := clock_timestamp();
  perform security.intake_award_card_v1(x.course_id, x.evidence_id) from (select i.course_id, i.evidence_id from catalogue.course_intakes i where i.status = 'active' and i.start_date is null limit 2000) x;
  v_cost := (clock_timestamp() - t0) / 2000;
  -- how many courses the page check passes today would the cards refuse
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'award_cards', v_rule, 's2284 rolled-back proof');
  select count(distinct i.course_id) into v_newly from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_p and c.lifecycle_status = 'active' join pipeline.course_intake_dates d on d.intake_id = i.id
   where i.status = 'active' and i.start_date is null and coalesce(d.reason, '') not like 'page not proved%' and security.intake_award_card_v1(i.course_id, i.evidence_id)->>'state' = 'refuse';
  -- (B)
  select array_agg(distinct i.course_id) into v_own from catalogue.course_intakes i where i.course_id = any (v_c) and i.status = 'active' and i.start_date is null and security.intake_award_card_v1(i.course_id, i.evidence_id)->>'state' = 'own';
  select count(*) into m from catalogue.course_intakes i where i.course_id = any (v_own) and i.status = 'active' and i.start_date is null and security.intake_award_card_v1(i.course_id, i.evidence_id)->>'state' = 'own';
  select count(*), jsonb_object_agg(coalesce(z.r, 'planned'), z.k) into n, v_plan from (select q.outcome || ': ' || coalesce(q.reason, '') r, count(*) k from security.intake_dates_plan_v3(v_own, 1000) q group by 1) z;
  select count(*) filter (where q.reason like 'page not proved%'), count(*) into n, v_filled from security.intake_dates_plan_v3(v_own, 1000) q;
  if n <> 0 or v_filled < m then raise exception 's2284 (B): of % rows with their own card % are planned and % still refused for the page: %', m, v_filled, n, v_plan; end if;
  -- (C)
  update pipeline.platform_toolset_settings s set value = s.value || to_jsonb(v_p::text) where s.toolset_key = 'pipeline' and s.key = 'intake_dates.nearest_start_providers';
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '') from security.calendar_dated_periods_v2(v_p) s where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
  select jsonb_object_agg(z.g, z.k) into v_noy from (select coalesce(security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, false, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int))->>'hold', 'pass') g, count(*) k
     from security.intake_dates_plan_v3(v_own, 1000) q where q.outcome = 'filled' group by 1) z;
  perform security.reader_rule_set_v1('provider', v_p, 'intakes', 'year_context_words', '["\\mstart dates?\\M"]'::jsonb, 's2284 rolled-back proof');
  -- the rows as they stand: the card never stands in for the signed international view
  select jsonb_object_agg(z.g, z.k), count(*) filter (where z.g = 'pass' and not z.v) into v_view, n from (select coalesce(security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, false, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int))->>'hold', 'pass') g,
     coalesce((select (array_agg(r.output->'international_view' order by r.recorded_at desc))[1] = 'true'::jsonb from pipeline.reader_job_item_results r join catalogue.course_intakes i on i.id = q.intake_id where r.evidence_id = i.evidence_id and r.status = 'ok'), false) v, count(*) k
     from security.intake_dates_plan_v3(v_own, 1000) q where q.outcome = 'filled' group by 1, 2) z;
  if n <> 0 then raise exception 's2284 (C): a start passes on a copy with no signed international view: %', v_view; end if;
  -- the same rows on the course's own bound copy of the same page
  update catalogue.course_intakes i set evidence_id = g.evidence_id from pipeline.coverage_course_pages g, pipeline.evidence_artifacts e0, pipeline.evidence_artifacts e1
   where i.course_id = any (v_own) and i.status = 'active' and i.start_date is null and g.course_id = i.course_id and g.status = 'bound' and e0.id = i.evidence_id and e1.id = g.evidence_id and e1.source_url = e0.source_url and e1.id <> e0.id;
  get diagnostics v_copy = row_count;
  select jsonb_object_agg(z.g, z.k) into v_gate from (select coalesce(security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, false, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int))->>'hold', 'pass') g, count(*) k
     from security.intake_dates_plan_v3(v_own, 1000) q where q.outcome = 'filled' group by 1) z;
  select jsonb_object_agg(z.reason, z.k) into v_why from (select q.reason, count(*) k from security.intake_dates_plan_v3(v_own, 1000) q where q.outcome <> 'filled' group by 1) z;
  select count(*) into n from security.intake_dates_plan_v3(v_own, 1000) q join catalogue.course_intakes i on i.id = q.intake_id
   where q.outcome = 'filled' and (strpos(security.intake_award_card_v1(i.course_id, i.evidence_id)->>'wording', i.intake_label) = 0 or btrim(to_char(q.new_start, 'Month')) <> i.intake_label or q.page_quote <> security.intake_award_card_v1(i.course_id, i.evidence_id)->>'wording');
  if n <> 0 then raise exception 's2284 (C): % planned starts are not in a month their own card prints', n; end if;
  v_pass := array(select distinct q.course_id from security.intake_dates_plan_v3(v_own, 1000) q where q.outcome = 'filled'
     and not security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, false, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int)) ? 'hold' order by 1);
  if cardinality(v_pass) = 0 then raise exception 's2284 (C): the gate passes none: plan %, gate %, without the year words %', v_why, v_gate, v_noy; end if;
  v_c3 := v_pass[1:2];
  v_a := security.intake_dates_apply_governed_v1(v_c3, 's2284-test:c', 1000);
  select count(*) into v_filled from catalogue.course_intakes i where i.course_id = any (v_c3) and i.status = 'active' and i.start_date is not null and btrim(to_char(i.start_date, 'Month')) = i.intake_label
     and strpos(security.intake_award_card_v1(i.course_id, i.evidence_id)->>'wording', i.intake_label) > 0;
  if v_filled = 0 then raise exception 's2284 (C): nothing was written: %', left(v_a::text, 600); end if;
  -- (D)
  select count(*) into n from security.intake_dates_plan_v3(v_c3, 1000) q join pipeline.course_intake_dates d on d.intake_id = q.intake_id where d.next_revisit_at is null or d.next_revisit_at > now();
  if n <> 0 then raise exception 's2284 (D): % rows are planned again', n; end if;
  raise exception 'CF-DBTEST-PASSED s2284: % refused courses, % with their own card (% rows); plan with the key %; gate on the rows'' own copies without year words %, with them %; % rows on the bound copy, gate %; not planned %; % courses passing, % written for, % starts written; % courses passing today would be refused; % other fingerprints equal; % a row without a value',
    cardinality(v_c), cardinality(v_own), m, v_plan, v_noy, v_view, v_copy, v_gate, v_why, cardinality(v_pass), cardinality(v_c3), v_filled, v_newly, v_same, v_cost;
end $t$;
