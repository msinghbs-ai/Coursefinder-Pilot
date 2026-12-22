-- CF-247 s2077 Engine-RunFailsOnAllMissingReceipts, rolled back. Plants a controller cycle whose only reader job has a complete receipt with every
-- item recorded missing (no result came back), and checks:
--   (1) security.mdg_cycle_admit_v1 holds the cycle with HELD:NO_READ_RESULT, C23 passed = false, and admits nothing;
--   (2) security.workflow_stage_v1's admit stage answers held with that stop (so the run closes failed), not wait and not done;
--   (3) a control cycle whose job has one ok result is not held as NO_READ_RESULT.
-- Planted rows only (fixture job, items, cycle); no university is read or admitted. Ends with CF-DBTEST-PASSED.
do $t$
declare v_job uuid; v_ok uuid; v_cycle uuid; v_ctl uuid; v_run uuid; v_au uuid; v_pid uuid; v jsonb; cy pipeline.mdg_cycles%rowtype;
begin
  select c.id into v_au from ref.countries c where c.iso_alpha2 = 'AU';
  select u.id, u.provider_id into v_run, v_pid from pipeline.university_runs u where u.template_key is not null and not u.sandbox order by u.started_at desc limit 1;
  if v_run is null then raise exception 'fixture: no workflow run to borrow'; end if;
  -- the planted job: 3 items, every one recorded missing (as the gateway's build refusal records them)
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, items_failed, items_missing, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 3, 3, 3, 3, 'failed', 'fixture', 's2077 fixture') returning id into v_job;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select v_job, gen_random_uuid(), 'fields_v1', 'none', 'new', 'failed', 'missing' from generate_series(1, 3);
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'reading', jsonb_build_array(v_job::text), 'fixture', 's2077 fixture')
  returning id into v_cycle;
  -- (1) the cycle is held, C23 does not pass, nothing admitted
  v := security.mdg_cycle_admit_v1(v_cycle);
  select * into cy from pipeline.mdg_cycles where id = v_cycle;
  if cy.state <> 'held' then raise exception '(1) cycle state % (answer %)', cy.state, left(v::text, 300); end if;
  if cy.report->>'stop' not like 'HELD:NO_READ_RESULT%' then raise exception '(1) stop %', cy.report->>'stop'; end if;
  if (cy.report #>> '{c23,passed}')::boolean is distinct from false then raise exception '(1) C23 passed: %', cy.report->'c23'; end if;
  if (cy.report #>> '{c23,receipts,recorded_missing}')::int <> 3 then raise exception '(1) receipts %', cy.report #> '{c23,receipts}'; end if;
  if cy.report ? 'fees' or cy.report ? 'intakes' then raise exception '(1) the cycle admitted: %', left(cy.report::text, 300); end if;
  -- (2) the run's admit stage answers held with the stop
  update pipeline.university_runs set stage_state = jsonb_build_object('cycle', v_cycle) where id = v_run;
  v := security.workflow_stage_v1(v_run, 'admit', '{}'::jsonb);
  if v->>'status' <> 'held' then raise exception '(2) admit stage answered % (%)', v->>'status', left(v::text, 300); end if;
  if v->>'reason' not like 'HELD:NO_READ_RESULT%' then raise exception '(2) reason %', v->>'reason'; end if;
  -- (3) control: one ok result, the job names no admitting module, so the cycle is not held as a failed read
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 1, 1, 'done', 'fixture', 's2077 control') returning id into v_ok;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  values (v_ok, gen_random_uuid(), 'fields_v1', 'fields-v1#000000000000#0000000000000000', 'new', 'ok', 'result');
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, job_domains, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'reading', jsonb_build_array(v_ok::text), jsonb_build_object(v_ok::text, 'none'), 'fixture', 's2077 control')
  returning id into v_ctl;
  v := security.mdg_cycle_admit_v1(v_ctl);
  select * into cy from pipeline.mdg_cycles where id = v_ctl;
  if coalesce(cy.report->>'stop', '') like 'HELD:NO_READ_RESULT%' then raise exception '(3) a cycle with an ok result was held as a failed read'; end if;
  if (cy.report #>> '{c23,receipts,results_ok}')::int <> 1 then raise exception '(3) receipts %', cy.report #> '{c23,receipts}'; end if;
  raise exception 'CF-DBTEST-PASSED s2077: all-missing cycle held (%), admit stage held, control not held (state %)', 'HELD:NO_READ_RESULT', cy.state;
end $t$;
