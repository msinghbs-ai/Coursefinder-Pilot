-- CF-247 s2094 the calendar intake fill passes the reader path's gates; a hedged closing sentence holds the closing date (COORD-S1 release 87
-- items 2 and 3), rolled back. Rows are picked at run time (no fixed id):
--   (1) an intake whose own evidence the container never read is held INTAKE_EVIDENCE_NOT_READ;
--   (2) an intake pointed at container-read evidence that prints another course's code is held COURSE_IDENTITY_UNRESOLVED;
--   (3) a passing control: container-read evidence printing the course's own code, the planned family named by the page: applied;
--   (4) the page names a calendar family other than the planned one: held TERM_FAMILY_NOT_BOUND; a page naming none keeps the configuration's binding;
--   (5) closing dates: no hedge rule set holds the date (DEADLINE_HEDGE_RULE_NOT_SET); with a configured hedge pattern a hedged sentence is held
--       (DEADLINE_NOT_PROVED_FOR_COURSE) and a plain one is taken; changing the configured pattern changes the outcome (the rule key decides);
--   (6) the fill itself: a planned fill held by the gate writes nothing and records the row skipped with its reason.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_unread uuid; v_ok uuid; v_ok_course uuid; v_ok_provider uuid; v_ok_ev uuid; v_other uuid; v_other_ev uuid; g jsonb; v_fam text[] := array['alpha', 'beta'];
        v_unread_course uuid; v_before jsonb; r jsonb;
begin
  -- (1) never read by the container
  select i.id, i.course_id into v_unread, v_unread_course from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where i.status = 'active' and i.evidence_id is not null
     and not exists (select 1 from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok')
   order by i.id limit 1;
  if v_unread is null then raise exception 'test setup: no intake on unread evidence'; end if;
  g := security.intake_fill_gate_v1(v_unread, array['alpha 1'], 'alpha 1', null, false, v_fam);
  if g->>'hold' is distinct from 'INTAKE_EVIDENCE_NOT_READ' then raise exception 'unread evidence was not held: %', g; end if;

  -- (3) a passing control: an intake on container-read evidence that prints the course's own code, not a domestic view
  select i.id, i.course_id, c.provider_id, i.evidence_id into v_ok, v_ok_course, v_ok_provider, v_ok_ev
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
    join pipeline.evidence_artifacts e on e.id = i.evidence_id
   where i.status = 'active'
     and (select upper(r.output->>'cricos') from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1) = upper(c.course_code)
     and not security.d74_domestic_course_url_v2(c.provider_id, e.source_url)
     -- CF-247 s2100: the control also passes the reader's own variant, binding, audience and target-year checks
     and security.intake_fill_gate_v1(i.id, array['alpha 1'], 'This course starts in Alpha 1 each year.', null, false, array['alpha', 'beta']) = '{}'::jsonb
   order by i.id limit 1;
  if v_ok is null then raise exception 'test setup: no intake on container-read own-code evidence'; end if;
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'This course starts in Alpha 1 each year.', null, false, v_fam);
  if g <> '{}'::jsonb then raise exception 'the passing control was held: %', g; end if;

  -- (4) term family
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'Offered in Beta 1 and Beta 2.', null, false, v_fam);
  if g->>'hold' is distinct from 'TERM_FAMILY_NOT_BOUND' then raise exception 'an unbound term family was not held: %', g; end if;
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'Starts in March.', null, false, v_fam);
  if g <> '{}'::jsonb then raise exception 'a page naming no family did not keep the configuration binding: %', g; end if;

  -- (2) the same intake pointed at container-read evidence that prints another course's code
  select i.evidence_id into v_other_ev
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where i.status = 'active' and i.course_id <> v_ok_course and i.evidence_id is distinct from v_ok_ev
     and c.course_code is distinct from (select c2.course_code from catalogue.courses c2 where c2.id = v_ok_course)
     and (select upper(r.output->>'cricos') from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1) = upper(c.course_code)
   order by i.id limit 1;
  if v_other_ev is null then raise exception 'test setup: no evidence printing another code'; end if;
  update catalogue.course_intakes set evidence_id = v_other_ev where id = v_ok;
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam);
  if g->>'hold' is distinct from 'COURSE_IDENTITY_UNRESOLVED' then raise exception 'a conflicting printed code was not held: %', g; end if;
  update catalogue.course_intakes set evidence_id = v_ok_ev where id = v_ok;

  -- (5) closing dates: the hedge rule key decides
  delete from pipeline.reader_rules where field = 'intakes' and rule_key = 'deadline_hedge_patterns';  -- rolled back: a clean slate for the test
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', 'Applications close on 1 February.', true, v_fam);
  if g->>'deadline_hold' is distinct from 'DEADLINE_HEDGE_RULE_NOT_SET' then raise exception 'no hedge rule did not hold the closing date: %', g; end if;
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', v_ok_provider, 'intakes', 'deadline_hedge_patterns', '["\\mfixture-hedge-word\\M"]'::jsonb, 'active', 's2094 test');
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', 'Applications close for fixture-hedge-word courses on 1 February.', true, v_fam);
  if g->>'deadline_hold' is distinct from 'DEADLINE_NOT_PROVED_FOR_COURSE' then raise exception 'a hedged sentence was not held: %', g; end if;
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', 'Applications close on 1 February.', true, v_fam);
  if g <> '{}'::jsonb then raise exception 'a plain closing sentence was held: %', g; end if;
  update pipeline.reader_rules set value = '["\\mother-fixture-word\\M"]'::jsonb
   where scope = 'provider' and provider_id = v_ok_provider and field = 'intakes' and rule_key = 'deadline_hedge_patterns';
  g := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', 'Applications close for fixture-hedge-word courses on 1 February.', true, v_fam);
  if g <> '{}'::jsonb then raise exception 'changing the configured pattern did not change the outcome: %', g; end if;

  -- (6) the fill: the unread intake's course, with the fill switched on, writes nothing for a row the gate holds
  update pipeline.platform_toolset_settings set value = 'true'::jsonb where toolset_key = 'pipeline' and key = 'intake_dates.apply_enabled';
  select jsonb_agg(jsonb_build_object('id', i.id, 'y', i.intake_year, 's', i.start_date, 'd', i.application_deadline) order by i.id) into v_before
    from catalogue.course_intakes i where i.course_id = v_unread_course and i.status = 'active'
     and not exists (select 1 from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok');
  delete from pipeline.course_intake_dates where course_id = v_unread_course;  -- rolled back: the plan looks at the course again
  r := security.intake_dates_apply_v1(null, array[v_unread_course]);
  if v_before is distinct from (select jsonb_agg(jsonb_build_object('id', i.id, 'y', i.intake_year, 's', i.start_date, 'd', i.application_deadline) order by i.id)
                                  from catalogue.course_intakes i where i.course_id = v_unread_course and i.status = 'active'
                                   and not exists (select 1 from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok')) then
    raise exception 'the fill wrote a row the gate holds: %', r; end if;
  if exists (select 1 from pipeline.course_intake_dates d where d.course_id = v_unread_course and d.outcome = 'filled'
               and not exists (select 1 from pipeline.reader_job_item_results x join catalogue.course_intakes i on i.evidence_id = x.evidence_id where i.id = d.intake_id and x.status = 'ok')) then
    raise exception 'a held row was recorded filled: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2094: unread and conflicting evidence held, own code passes, term family bound by the page, hedged closing dates held by the rule key, held rows not written';
end $t$;
