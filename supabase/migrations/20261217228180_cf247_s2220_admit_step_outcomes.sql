-- CF-247 s2220 AdmitNow-AdmitStepOutcomes: an admit step that writes nothing still says why, course by course; a switch-on makes a field's
-- bound copies due once; a unit waiting for its read says what it waits for (COORD-S1 release 262 §4 and release 277 §3, name approved by
-- COORD-S1 under item 2 of the Platform Admin's 26 Dec 08:00 list; with release 290 §2 and release 297 §4 inside that name; mandate §4).
-- General dispatch and writing engine; no catalogue value; no setting value changed.
--   * Release 277 §3 (the empty admit step; cycles 8f8dd5d4, 5e6e74a6, 32bde539, 41e344ef, 02cd3e10). When no read of a job has a value
--     bound to a course of the write scope, security.reader_job_admit_fees_governed_v2 (and the intakes twin) answers {governed: false, note,
--     out_of_scope} before any fence or write, and security.mdg_cycle_admit_v1 kept only `outcomes` (none) and `counts` (null), and dropped
--     the note. So Admit now showed "filled 0, unchanged 0" with no reason. Now:
--       - security.mdg_cycle_admit_empty_v1(job, field, result, scope courses): for such a writer result only, one held outcome per course of
--         the scope that the job read (its bound page), keyed held:<the reader's own status for that field> (for example
--         held:not_international_view, held:no_match, held:no_page_year; a failed or missing item read_<status>), and the counts of those keys.
--         A course read with a value outside the scope stays in out_of_scope, as before. A field the write scope leaves out has no courses.
--       - security.mdg_cycle_admit_v1 records those outcomes and counts in the cycle report, keeps the writer's note, and never records
--         `counts` or `held` as null after a completed read ({} and 0). A writer that wrote keeps its own outcomes and counts unchanged.
--       Security.ondemand_run_fields_v1 and security.admit_now_unit_project_v1 already turn each count key into a held reason (by course for a
--       unit of chosen courses), so the reason reaches Admit now and the run answer with no change to them.
--   * Release 290 §2 (080522M: the newest read of its bound copy was a qualification read, job submitted 26 Dec 21:48:22 UTC; intakes v46
--     switched on at 21:50:00; read_due_v1 answered held, so the copy was never read for admission). security.read_due_v1: when the field's
--     switched-on version was switched on after the newest read's job was submitted, the copy is due once ('switched_on_after_read'), for that
--     field only, whatever the read's version or the bytes' hash. The first read whose job is submitted after the switch-on ends it. Read live
--     on 27 Dec: about 929 fee and 574 intake bound copies at 13 universities are due once by this rule; they are read when a cycle next
--     runs for that university (no job, schedule or per-run size is changed).
--   * Release 297 §4 (request 64ae2bd8). Read live: its read run 2f12faa6 ran admit 13:58, validate 14:00 and publish 14:02 and 14:05 AEDT,
--     ended 14:06; the read request closed 14:06 and the unit settled at 14:07. It did settle; until then the unit showed only "read".
--     public.admit_now_status_v1 now adds, for a unit in its read phase, `waiting_on` (security.admit_now_read_wait_v1): the read request
--     and its state, each run's state and latest step (status, reason, time), the cycle's state and stop, the next check, and why:
--     RUN_IN_PROGRESS, RUN_START_PENDING, RUNS_ENDED_SETTLE_DUE, READ_SETTLED_CHECK_DUE or READ_REQUEST_MISSING. Read-only; additive key.
-- Live definitions replaced (read 27 Dec 2026 21:00 AEDT; the migration stops if any differs):
--   security.mdg_cycle_admit_v1(uuid)                   prosrc md5 975b3a77e6cf976f274151ab248649a1
--   security.read_due_v1(uuid,uuid,text,text)           prosrc md5 e8c8775582cdd1f9e2b63ad9b9d75a0a
--   public.admit_now_status_v1(uuid)                    prosrc md5 3cd1c5c0b9d26e77626d972a443e8f66
-- Not changed: the writers, the fence, the validator's qualified set, the D74 build key, every job, schedule and setting (checked below).
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No row written by this migration.
-- Replaces: the null counts and dropped note of an empty admit step in security.mdg_cycle_admit_v1; the same-digest proof alone in
--   security.read_due_v1 for a read made before its field's switch-on
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2220-admit-step-outcomes-contract.spec.mjs; rolled-back database test supabase/tests/s2220_admit_step_outcomes.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function changes

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.mdg_cycle_admit_v1(uuid)'::regprocedure;
  if v is distinct from '975b3a77e6cf976f274151ab248649a1' then raise exception 's2220: security.mdg_cycle_admit_v1 is not the body read (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.read_due_v1(uuid,uuid,text,text)'::regprocedure;
  if v is distinct from 'e8c8775582cdd1f9e2b63ad9b9d75a0a' then raise exception 's2220: security.read_due_v1 is not the body read (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'public.admit_now_status_v1(uuid)'::regprocedure;
  if v is distinct from '3cd1c5c0b9d26e77626d972a443e8f66' then raise exception 's2220: public.admit_now_status_v1 is not the body read (%)', v; end if;
  perform set_config('s2220.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2220.build_key', security.d74_build_key_v1(), true);
end $guard$;

create or replace function security.mdg_cycle_admit_empty_v1(p_job uuid, p_domain text, p_result jsonb, p_courses uuid[])
returns jsonb
language sql
stable
security definer
set search_path to ''
as $fn$
  -- CF-247 s2220 (release 277 §3): for a governed writer result that wrote nothing (no admit counts), one held outcome per course of the scope
  -- the job read (bound page), keyed held:<the reader's own status for the field>, and the counts of those keys; null for a writer that wrote.
  -- p_courses null: every course; an empty array: none (the field is outside the write scope)
  with per as (
    select g.course_id,
           min(case when r.status <> 'ok' then 'read_' || r.status
                    when p_domain = 'fees' then coalesce(nullif(btrim(r.output->>'fee_status'), ''), 'no_fee_reading')
                    else coalesce(nullif(btrim(r.output->>'intake_status'), ''), 'no_intake_reading') end) k
      from pipeline.reader_job_item_results r
      join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
     where r.job_id = p_job
       and (p_courses is null or g.course_id = any (p_courses))
       and not (r.status = 'ok' and case p_domain when 'fees' then jsonb_typeof(r.output->'fee') = 'object'
                                                  else r.output->>'intake_status' = 'read' end)
     group by g.course_id
  )
  select case when p_result is null or p_domain not in ('fees', 'intakes') or jsonb_typeof(p_result #> '{admit,counts}') = 'object' then null
         else jsonb_build_object(
                'outcomes', coalesce((select jsonb_agg(jsonb_build_object('course_id', per.course_id, 'key', 'held:' || per.k, 'n', 1) order by per.course_id) from per), '[]'::jsonb),
                'counts', coalesce((select jsonb_object_agg(z.k, z.n) from (select 'held:' || per.k k, count(*) n from per group by 1) z), '{}'::jsonb)) end
$fn$;
revoke all on function security.mdg_cycle_admit_empty_v1(uuid, text, jsonb, uuid[]) from public, anon, authenticated;
comment on function security.mdg_cycle_admit_empty_v1(uuid, text, jsonb, uuid[]) is 'CF-247 s2220 (release 277 §3): why a governed writer that wrote nothing wrote nothing: one held:<reader status> outcome per course of the write scope the job read, and their counts; null for a writer that wrote.';

create or replace function security.admit_now_read_wait_v1(p_unit uuid)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $fn$
  -- CF-247 s2220 (release 297 §4): what an Admit now unit in its read phase waits for (read-only)
  with u as (select x.* from pipeline.admit_now_units x where x.id = p_unit),
  q as (select r.* from pipeline.ondemand_requests r, u
         where pg_input_is_valid(u.detail->>'read_request', 'uuid') and r.id = (u.detail->>'read_request')::uuid),
  runs as (
    select ru.id, ru.state, ru.ended_at, y.state cycle_state, nullif(split_part(coalesce(y.report->>'stop', ''), ' (', 1), '') cycle_stop,
           (select jsonb_build_object('step', s.step, 'status', s.detail->>'status', 'reason', s.detail->>'reason', 'at', s.at)
              from pipeline.university_run_steps s where s.run_id = ru.id order by s.id desc limit 1) last_step
      from q cross join pipeline.university_runs ru
      left join pipeline.mdg_cycles y on y.id = case when pg_input_is_valid(ru.stage_state->>'cycle', 'uuid') then (ru.stage_state->>'cycle')::uuid end
     where ru.id = any (coalesce(q.run_ids, '{}'::uuid[]) || coalesce(q.joined_run_ids, '{}'::uuid[]))
       and ru.provider_id = (select u.provider_id from u))
  select jsonb_build_object(
           'read_request', (select q.id from q), 'request_state', (select q.state from q), 'next_check_at', u.next_check_at,
           'why', case when not exists (select 1 from q) then 'READ_REQUEST_MISSING'
                       when (select q.state from q) = 'closed' then 'READ_SETTLED_CHECK_DUE'
                       when exists (select 1 from runs where runs.ended_at is null and runs.state not in ('done', 'failed', 'refused')) then 'RUN_IN_PROGRESS'
                       when exists (select 1 from q join pipeline.ondemand_request_starts st on st.request_id = q.id where st.state = 'pending') then 'RUN_START_PENDING'
                       else 'RUNS_ENDED_SETTLE_DUE' end,
           'runs', coalesce((select jsonb_agg(jsonb_build_object('run_id', runs.id, 'state', runs.state, 'ended_at', runs.ended_at, 'step', runs.last_step,
                                                                 'cycle_state', runs.cycle_state, 'cycle_stop', runs.cycle_stop) order by runs.id) from runs), '[]'::jsonb))
    from u
$fn$;
revoke all on function security.admit_now_read_wait_v1(uuid) from public, anon, authenticated;
comment on function security.admit_now_read_wait_v1(uuid) is 'CF-247 s2220 (release 297 §4): what an Admit now unit in its read phase waits for: its read request, each run''s state and latest step, the cycle''s state and stop, and why (read-only).';

CREATE OR REPLACE FUNCTION security.mdg_cycle_admit_v1(p_cycle uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cy pipeline.mdg_cycles%rowtype; jb text; v_open int; v_fees jsonb := '[]'::jsonb; v_int jsonb := '[]'::jsonb; v_f jsonb; v_i jsonb; v_wrong int := 0; v_step jsonb; v_dom text;
        v_rc jsonb; v_inc int; v_keys int; v_out int; v_pubc int; v_puba int; v_c23 jsonb; v_stop text; v_refkeys jsonb; v_unch int;
        v_ws jsonb; v_oos jsonb := jsonb_build_object('fees', 0, 'intakes', 0);  -- CF-247 s2117
        v_fe jsonb; v_ie jsonb;  -- CF-247 s2220: a writer's held outcomes when it wrote nothing
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into cy from pipeline.mdg_cycles where id = p_cycle for update;
  if cy.id is null then raise exception 'INVALID_INPUT: no cycle' using errcode = '22023'; end if;
  -- CF-247 s2115 (release 99 §3): a cycle held only for an incomplete receipt is checked again when called again, within mdg.held_cycle_close_hours
  -- of its hold; past that wait it stays held with its reason (its run then ends held and mdg_held_cycle_close_v1 closes it)
  if cy.state = 'held' and cy.admitted_at is null and coalesce(cy.report->>'stop', '') like 'HELD:INCOMPLETE_RECEIPT%' then
    if pg_input_is_valid(cy.report->>'receipt_held_at', 'timestamp with time zone')
       and (cy.report->>'receipt_held_at')::timestamptz
           < now() - make_interval(secs => (greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1) * 3600)::int) then
      return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', cy.report->>'stop', 'recheck', 'wait_expired',
                                'held_at', cy.report->>'receipt_held_at');
    end if;
    -- a hold recorded before s2115 carries no time: its wait starts at this first re-check
    cy.report := coalesce(cy.report, '{}'::jsonb) || jsonb_build_object('receipt_held_at', coalesce(cy.report->>'receipt_held_at', now()::text),
                   'receipt_rechecks', coalesce((cy.report->>'receipt_rechecks')::int, 0) + 1);
    update pipeline.mdg_cycles set report = cy.report where id = p_cycle;
  elsif cy.state <> 'reading' then return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'note', 'already admitted'); end if;
  select count(*) into v_open from pipeline.reader_jobs j where j.id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x) and j.state in ('open', 'running');
  if v_open > 0 then return jsonb_build_object('cycle', p_cycle, 'waiting_jobs', v_open); end if;
  -- s1619 (C47): a job refused at submit has a terminal receipt (its items recorded refused), written once
  perform security.reader_job_refused_receipt_v1(j.id) from pipeline.reader_jobs j
    where j.state = 'refused' and j.id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x);
  -- s1619 (C47): the cohort keys behind refused jobs, reported held by outcome refused:<reason>; nothing from them is admitted
  select coalesce(jsonb_object_agg(z.outcome, z.n), '{}'::jsonb) into v_refkeys
    from (select 'refused:' || coalesce(j.refused, 'unknown') outcome, count(distinct (c.entity_id, c.domain, c.scope_key)) n
            from pipeline.mdg_burst_cohort c
            join pipeline.coverage_course_pages g on g.course_id = c.entity_id and g.status = 'bound' and g.evidence_id is not null
            join pipeline.reader_job_items i on i.evidence_id = g.evidence_id and i.refused is not null
            join pipeline.reader_jobs j on j.id = i.job_id
           where c.burst_id in ((cy.bursts->'fees'->>'burst_id')::uuid, (cy.bursts->'intakes'->>'burst_id')::uuid)
             and i.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x)
           group by 1) z;
  -- s1619 (C23 receipts): every job of the cycle has a complete receipt (s1618); a job id without a job row counts as incomplete; otherwise nothing is admitted
  select jsonb_build_object('jobs', count(*), 'complete', count(*) filter (where r.complete), 'items', coalesce(sum(r.items_total), 0),
                            'results_ok', coalesce(sum(r.results_ok), 0), 'results_failed', coalesce(sum(r.results_failed), 0),
                            'recorded_missing', coalesce(sum(r.recorded_missing), 0), 'recorded_refused', coalesce(sum(r.recorded_refused), 0),
                            'unaccounted', coalesce(sum(r.unaccounted), 0)),
         count(*) filter (where not r.complete)
    into v_rc, v_inc
    from pipeline.reader_job_receipts_v1 r where r.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x);
  v_inc := v_inc + (jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) - (v_rc->>'jobs')::int);
  if v_inc > 0 then
    update pipeline.mdg_cycles set state = 'held',
           report = report || jsonb_build_object('receipt_held_at', coalesce(cy.report->>'receipt_held_at', now()::text),  -- s2115: when the wait starts
                                                 'c23', jsonb_build_object('receipts', v_rc, 'passed', false),
                                                 'stop', 'HELD:INCOMPLETE_RECEIPT (' || v_inc || ' job(s) without a complete receipt; nothing admitted)')
     where id = p_cycle;
    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:INCOMPLETE_RECEIPT', 'receipts', v_rc);
  end if;
  -- CF-247 s2077 Engine-RunFailsOnAllMissingReceipts: complete receipts with no ok result (every item missing, failed or refused), or cohort keys
  -- with no job, are a failed read: the cycle is held and C23 does not pass; nothing is admitted from it
  select count(*) into v_keys from pipeline.mdg_burst_cohort c
   where c.burst_id in ((cy.bursts->'fees'->>'burst_id')::uuid, (cy.bursts->'intakes'->>'burst_id')::uuid);
  -- CF-247 s2095 (release 88 item 1): every cohort key routed UNCHANGED_EVIDENCE and no job started: the cycle ends unchanged, not a failed read
  select coalesce(sum(z.value::int), 0) into v_unch from jsonb_each_text(coalesce(cy.sources, '{}'::jsonb)) z
   where z.key like '%:UNCHANGED_EVIDENCE' and z.value ~ '^[0-9]+$';
  if v_keys > 0 and v_unch = v_keys and jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) = 0
     and coalesce((v_rc->>'items')::int, 0) = 0 and coalesce((v_rc->>'jobs')::int, 0) = 0 then
    v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys, 'unchanged', v_unch), 'refused_keys', v_refkeys,
                                'passed', true, 'note', 'all_unchanged');
    update pipeline.mdg_cycles set state = 'admitted', admitted_at = now(),
           report = report || jsonb_build_object('fees', '[]'::jsonb, 'intakes', '[]'::jsonb, 'unchanged', v_unch, 'c23', v_c23, 'stop', null, 'writes_ledger', true)
     where id = p_cycle;
    v_step := security.mdg_cycle_step_v1(p_cycle);
    return jsonb_build_object('cycle', p_cycle, 'state', 'admitted', 'unchanged', v_unch, 'c23', v_c23, 'bursts', v_step->'bursts');
  end if;
  if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then
    v_stop := 'HELD:NO_READ_RESULT (' || coalesce((v_rc->>'items')::int, 0) || ' item(s) read, 0 with a result: '
              || coalesce((v_rc->>'recorded_missing')::int, 0) || ' missing, ' || coalesce((v_rc->>'results_failed')::int, 0) || ' failed, '
              || coalesce((v_rc->>'recorded_refused')::int, 0) || ' refused; ' || v_keys || ' cohort key(s); nothing admitted)';
    v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys), 'refused_keys', v_refkeys,
                                'passed', false, 'failed', 'NO_READ_RESULT');
    update pipeline.mdg_cycles set state = 'held', report = report || jsonb_build_object('c23', v_c23, 'stop', v_stop) where id = p_cycle;
    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:NO_READ_RESULT', 'receipts', v_rc, 'c23', v_c23);
  end if;
  -- CF-247 s2117 (release 100 §1): the write scope of the on-demand run that started this cycle (none: every course and field, as before).
  -- The container read the whole university; the writers are called only for the scope's fields and write only its courses; courses with a
  -- reading outside the scope are counted out_of_scope (not written, no receipt)
  select u.stage_state->'ondemand'->'write_scope' into v_ws from pipeline.university_runs u
   where u.stage_state->>'cycle' = p_cycle::text and jsonb_typeof(u.stage_state->'ondemand') = 'object' order by u.started_at desc limit 1;
  if jsonb_typeof(v_ws) is distinct from 'object' then v_ws := null; end if;
  for jb in select x #>> '{}' from jsonb_array_elements(cy.jobs) x loop
    v_dom := coalesce(cy.job_domains->>jb, 'both');  -- s1651: a job admits the module it was started for (a job not named: both)
    v_f := case when v_dom in ('fees', 'both') then
             case when security.ondemand_write_scope_allows_v1(v_ws, 'fees') then security.reader_job_admit_fees_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'fees'))
                  else security.reader_job_out_of_scope_v1(jb::uuid, 'fees') end end;
    v_i := case when v_dom in ('intakes', 'both') then
             case when security.ondemand_write_scope_allows_v1(v_ws, 'intakes') then security.reader_job_admit_intakes_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'intakes'))
                  else security.reader_job_out_of_scope_v1(jb::uuid, 'intakes') end end;
    v_oos := jsonb_build_object('fees', (v_oos->>'fees')::int + coalesce((v_f->>'out_of_scope')::int, 0),
                                'intakes', (v_oos->>'intakes')::int + coalesce((v_i->>'out_of_scope')::int, 0));
    -- CF-247 s2117: each row this job's writers wrote (outcome admitted), for the cycle's attribution (pipeline.mdg_cycle_admitted_rows_v1)
    insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, course_id, row_id)
    select p_cycle, jb::uuid, z.d, (z.r->>'course_id')::uuid, (z.r->>z.k)::uuid
      from (select 'fees'::text d, 'fee_id'::text k, e r
              from jsonb_array_elements(case when jsonb_typeof(v_f #> '{admit,rows}') = 'array' then v_f #> '{admit,rows}' else '[]'::jsonb end) e
            union all
            select 'intakes', 'intake_id', e
              from jsonb_array_elements(case when jsonb_typeof(v_i #> '{admit,rows}') = 'array' then v_i #> '{admit,rows}' else '[]'::jsonb end) e) z
     where z.r->>'outcome' = 'admitted' and pg_input_is_valid(z.r->>z.k, 'uuid') and pg_input_is_valid(z.r->>'course_id', 'uuid')
    on conflict do nothing;
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'fees',
      case when v_f->>'note'='no fee readings' then '[]'::jsonb else v_f#>'{admit,rows}' end);
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'intakes',
      case when v_i->>'note'='no intake readings' then '[]'::jsonb else v_i#>'{admit,rows}' end);
    -- CF-247 s2220 AdmitNow-AdmitStepOutcomes (release 277 §3): a writer that wrote nothing still records one held outcome per course of its
    -- scope it read, with the reader's own reason (held:<reason>), and counts are never null after a completed read
    v_fe := case when v_f is null then null
                 else security.mdg_cycle_admit_empty_v1(jb::uuid, 'fees', v_f,
                        case when security.ondemand_write_scope_allows_v1(v_ws, 'fees') then security.ondemand_write_scope_courses_v1(v_ws, 'fees') else '{}'::uuid[] end) end;
    v_ie := case when v_i is null then null
                 else security.mdg_cycle_admit_empty_v1(jb::uuid, 'intakes', v_i,
                        case when security.ondemand_write_scope_allows_v1(v_ws, 'intakes') then security.ondemand_write_scope_courses_v1(v_ws, 'intakes') else '{}'::uuid[] end) end;
    v_fees := v_fees || case when v_f is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('job', jb, 'out_of_scope', v_f->'out_of_scope', 'held_courses', v_f->'held_courses', 'claimed', v_f->'claimed',
                 'outcomes', coalesce(v_fe->'outcomes', security.admit_writer_outcomes_v1(v_f #> '{admit,rows}')),  'held', coalesce(v_f->'held', '0'::jsonb),
                 'counts', coalesce(v_fe->'counts', v_f->'admit'->'counts', '{}'::jsonb), 'note', v_f->'note',
                                                              'publish', v_f->'admit'->'publish', 'readback', v_f->'admit'->'readback')) end;
    v_int := v_int || case when v_i is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('job', jb, 'out_of_scope', v_i->'out_of_scope', 'held_courses', v_i->'held_courses', 'claimed', v_i->'claimed',
                 'outcomes', coalesce(v_ie->'outcomes', security.admit_writer_outcomes_v1(v_i #> '{admit,rows}')),  'held', coalesce(v_i->'held', '0'::jsonb),
                 'counts', coalesce(v_ie->'counts', v_i->'admit'->'counts', '{}'::jsonb), 'note', v_i->'note',
                                                            'publish', v_i->'admit'->'publish', 'readback', v_i->'admit'->'readback')) end;
    v_wrong := v_wrong + coalesce((select sum(z.value::int) from jsonb_each_text(coalesce(v_f #> '{admit,readback,by_class}', '{}'::jsonb)) z where z.key like 'not_showing%'), 0)
                       + coalesce((select sum(z.value::int) from jsonb_each_text(coalesce(v_i #> '{admit,readback,by_class}', '{}'::jsonb)) z where z.key like 'not_showing%'), 0);
  end loop;
  -- s1619 (C23 source outcomes): every cohort key of the cycle's bursts has one (recorded at start, counted in cy.sources)
  select count(*) into v_keys from pipeline.mdg_burst_cohort c
   where c.burst_id in ((cy.bursts->'fees'->>'burst_id')::uuid, (cy.bursts->'intakes'->>'burst_id')::uuid);
  select coalesce(sum(z.value::int), 0) into v_out from jsonb_each_text(coalesce(cy.sources, '{}'::jsonb)) z where z.value ~ '^[0-9]+$';
  -- s1619 (C23 refresh revisions): every admitted course's revision is acknowledged by the publisher
  select coalesce(sum((e->'publish'->>'courses')::int), 0), coalesce(sum((e->'publish'->>'acknowledged')::int), 0) into v_pubc, v_puba
    from jsonb_array_elements(v_fees || v_int) e where jsonb_typeof(e->'publish') = 'object';
  -- CF-247 s2131 (release 117 item 3): a read-back taken before the publisher acknowledged is a revision wait; the re-check reads back again
  v_stop := case when v_wrong > 0 and v_puba >= v_pubc then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'
                 when v_out < v_keys then 'HELD:SOURCE_OUTCOME_MISSING (' || (v_keys - v_out) || ' cohort key(s) without a source outcome)'
                 when v_puba < v_pubc then 'HELD:REVISION_UNACKNOWLEDGED (' || (v_pubc - v_puba) || ' admitted course(s) without an acknowledged revision)' end;
  v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys, 'outcomes', v_out),
                              'revisions', jsonb_build_object('courses', v_pubc, 'acknowledged', v_puba), 'readback_not_showing', v_wrong,
                              'refused_keys', v_refkeys, 'passed', v_stop is null, 'readback_pending', (v_wrong > 0 and v_puba < v_pubc));
  update pipeline.mdg_cycles set state = case when v_stop is null then 'admitted' else 'held' end, admitted_at = now(),
         report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop,
                                                 'write_scope', v_ws, 'out_of_scope', v_oos, 'writes_ledger', true)  -- CF-247 s2117
   where id = p_cycle;
  v_step := security.mdg_cycle_step_v1(p_cycle);
  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop, 'bursts', v_step->'bursts',
                            'write_scope', v_ws, 'out_of_scope', v_oos);  -- CF-247 s2117
end $function$;

CREATE OR REPLACE FUNCTION security.read_due_v1(p_course uuid, p_evidence uuid, p_route text, p_field text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2121 (release 105 §1 B1; S3-Build QA 21 Dec 14:47 and 15:31): whether a read of this stored course page is due though its field holds a
-- value. A read counts for the switched-on configuration only on positive proof from its job's own manifest: the version it sent for this
-- university, with that version's own stored digest, is the switched-on version or carries the same field block (security.mapping_module_digest_v1);
-- a missing or malformed version or digest is no proof. Rule changes are judged by the read's own field rule fingerprint (its D74 proof field
-- sha against security.d74_current_shas_v1: global, country and provider scope) and by its job's submission time, never by when its result arrived.
declare e pipeline.evidence_artifacts; c catalogue.courses; v_mod text; v_act int; v_act_dig text; v_on timestamptz;
        v_any timestamptz; v_last timestamptz; v_out jsonb; v_rule timestamptz; v_yr int; v_job_at timestamptz; v_fsha text; v_cur jsonb; v_pyear int;
        v_build text; v_intended jsonb; v_mp jsonb; v_proved boolean;
begin
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  select * into c from catalogue.courses where id = p_course;
  if e.id is null or c.id is null then return jsonb_build_object('due', false, 'why', 'no_page'); end if;
  -- the newest good read of these bytes on the route, its job's build, submission time and manifest entry for the university; this read alone
  -- is judged (QA 16:22): an older read never stands in for it
  select r.recorded_at, r.output, j.created_at, r.reader_build,
         (select a from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
           where a ->> 'provider_id' = c.provider_id::text limit 1)
    into v_any, v_out, v_job_at, v_build, v_mp
    from pipeline.reader_job_results r join pipeline.reader_jobs j on j.id = r.job_id left join pipeline.reader_job_manifests m on m.job_id = r.job_id
   where r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash
   order by r.recorded_at desc, j.created_at desc limit 1;
  if v_any is null then return jsonb_build_object('due', false, 'why', 'never_read'); end if;  -- the caller's own branch (copy_never_read)
  v_last := v_any;
  -- the result must come from the confirmed intended reader build (s2082), whether or not a module is switched on; an older or unrecorded
  -- build is due, and so is every read while no build is confirmed (none_confirmed, setting_differs_from_confirmation: QA HOLD 16:50)
  v_intended := security.reader_build_intended_v1();
  if v_intended ->> 'state' is distinct from 'confirmed' or v_intended ->> 'build' is null then
    return jsonb_build_object('due', true, 'why', 'build_unconfirmed', 'build_state', v_intended ->> 'state', 'read_build', v_build, 'last_read', v_last);
  end if;
  if v_build is null or v_build is distinct from v_intended ->> 'build' then
    return jsonb_build_object('due', true, 'why', 'build_superseded', 'read_build', v_build, 'intended_build', v_intended ->> 'build', 'last_read', v_last);
  end if;
  v_mod := case when p_field in ('fee', 'fees') then 'fees' when p_field in ('intake', 'intakes') then 'intakes' when p_field = 'english' then 'english' end;
  if v_mod is not null then
    select s.active_version into v_act from pipeline.mapping_module_state s
     where s.provider_id = c.provider_id and s.module = v_mod and s.active_version is not null;
  end if;
  if v_act is not null then
    v_act_dig := case when security.workflow_requalify_block_v1(
                             (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_act), v_mod) is not null
                      then security.mapping_module_digest_v1(c.provider_id, v_act, v_mod) end;
    select coalesce(max(h.at), (select s.updated_at from pipeline.mapping_module_state s where s.provider_id = c.provider_id and s.module = v_mod)) into v_on
      from pipeline.mapping_module_activations h where h.provider_id = c.provider_id and h.module = v_mod and h.version = v_act;
    -- positive proof by the newest read's own manifest: the version it sent is a stored version whose own digest equals the digest it sent, and
    -- that version is the switched-on one or carries the same field block (a composite)
    select exists (select 1 from pipeline.uni_adapter_mapping_versions mv
                    where mv.provider_id = c.provider_id and pg_input_is_valid(v_mp ->> 'mapping_version', 'integer') and mv.version = (v_mp ->> 'mapping_version')::int
                      and nullif(v_mp ->> 'mapping_sha256', '') is not null
                      and v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')
                      and (mv.version = v_act
                           or (v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null
                               and security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig)))
      into v_proved;
    if not coalesce(v_proved, false) then
      return jsonb_build_object('due', true, 'why', 'module_switched_on', 'module', v_mod, 'active_version', v_act, 'active_field_digest', v_act_dig,
                                'read_version', v_mp ->> 'mapping_version', 'switched_on', v_on, 'last_read', v_any);
    end if;
    -- CF-247 s2220 (release 290 §2): a switch-on of the field's version after this read's job was submitted makes the copy due once, for this
    -- field only, even when the read's version carries the same field block or the same bytes: a read made before the switch-on (a
    -- qualification read) was never applied under it. The first read whose job is submitted after the switch-on ends it. The content hash
    -- alone never decides it.
    if v_on is not null and v_job_at < v_on then
      return jsonb_build_object('due', true, 'why', 'switched_on_after_read', 'module', v_mod, 'active_version', v_act, 'switched_on', v_on,
                                'read_job_submitted', v_job_at, 'last_read', v_any);
    end if;
  end if;
  -- rules: the read's own field rule fingerprint against today's (global, country and provider scope), and any rule of the university set or
  -- retired after the read's job was submitted
  if v_mod is not null then
    v_fsha := v_out -> 'd74_proof' -> 'field_shas' ->> v_mod;
    v_pyear := case when pg_input_is_valid(v_out -> 'd74_proof' ->> 'year', 'integer') then (v_out -> 'd74_proof' ->> 'year')::int end;
    if v_fsha is not null and v_pyear is not null then
      -- today's fingerprints are computed once per university and year in a transaction (a cycle asks for every course of a university)
      v_cur := nullif(current_setting('cf.s2121_shas_' || replace(c.provider_id::text, '-', '') || '_' || v_pyear, true), '')::jsonb;
      if v_cur is null then
        v_cur := security.d74_current_shas_v1(c.provider_id, v_pyear);
        perform set_config('cf.s2121_shas_' || replace(c.provider_id::text, '-', '') || '_' || v_pyear, coalesce(v_cur, '{}'::jsonb)::text, true);
      end if;
      if jsonb_typeof(v_cur -> v_mod) = 'array' and not (v_cur -> v_mod) ? v_fsha then
        return jsonb_build_object('due', true, 'why', 'rules_changed', 'field', v_mod, 'read_field_sha', v_fsha, 'last_read', v_last);
      end if;
    end if;
  end if;
  select max(greatest(r.created_at, coalesce(r.retired_at, r.created_at))) into v_rule from pipeline.reader_rules r where r.provider_id = c.provider_id;
  if v_rule > v_job_at then return jsonb_build_object('due', true, 'why', 'rules_changed', 'rules_changed_at', v_rule, 'read_job_submitted', v_job_at, 'last_read', v_last); end if;
  if v_last < now() - make_interval(hours => security.pipeline_num_v1('read.partial_recheck_hours', 24)::int) then
    v_yr := extract(year from (now() at time zone 'Australia/Melbourne'))::int;
    if p_field in ('intake', 'intakes') and exists (
         select 1 from jsonb_array_elements(case when jsonb_typeof(v_out -> 'intakes') = 'array' then v_out -> 'intakes' else '[]'::jsonb end) i
          where case
                  -- a printed date on or after today with no active row on that date
                  when pg_input_is_valid(i ->> 'date', 'date') then (i ->> 'date')::date >= current_date
                       and not exists (select 1 from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.start_date = (i ->> 'date')::date)
                  -- a printed term with no date: its term and year are matched against the held dated rows (label and year, or the printed day when
                  -- the term is itself a day); a held row with no start date does not count; no date is inferred
                  else pg_input_is_valid(i ->> 'year', 'integer') and (i ->> 'year')::int >= v_yr and nullif(btrim(i ->> 'period'), '') is not null
                       and not exists (select 1 from catalogue.course_intakes x
                                        where x.course_id = c.id and x.status = 'active' and x.start_date is not null and x.intake_year = (i ->> 'year')::int
                                          and (lower(regexp_replace(btrim(x.intake_label), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(i ->> 'period'), '\s+', ' ', 'g'))
                                               or (pg_input_is_valid(i ->> 'period', 'date') and x.start_date = (i ->> 'period')::date)))
                end) then
      return jsonb_build_object('due', true, 'why', 'partly_held', 'field', 'intakes', 'last_read', v_last);
    end if;
    -- English: every numeric IELTS band the read prints must be held on an active IELTS row of the course; with no active IELTS row (another
    -- test alone, or none) the printed bands are not held
    if p_field = 'english' and jsonb_typeof(v_out -> 'ielts' -> 'bands') = 'object'
       and exists (select 1 from jsonb_each(v_out -> 'ielts' -> 'bands') b where jsonb_typeof(b.value) = 'number')
       and not exists (select 1 from catalogue.course_english_requirements x join ref.english_tests t on t.id = x.english_test_id and t.code = 'IELTS'
                        where x.course_id = c.id and x.status = 'active' and x.overall_score is not null
                          and not exists (select 1 from jsonb_each(v_out -> 'ielts' -> 'bands') b
                                           where jsonb_typeof(b.value) = 'number'
                                             and (jsonb_typeof(x.component_scores) is distinct from 'object' or jsonb_typeof(x.component_scores -> b.key) is distinct from 'number'))) then
      return jsonb_build_object('due', true, 'why', 'partly_held', 'field', 'english', 'last_read', v_last);
    end if;
  end if;
  return jsonb_build_object('due', false, 'why', 'held', 'last_read', v_last, 'active_version', v_act);
end $function$;

CREATE OR REPLACE FUNCTION public.admit_now_status_v1(p_request uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 Admit now (on-demand tool): one request's state and per-university, per-field counts (the same shape for the button, the API and the file)
declare q pipeline.admit_now_requests;
begin
  if not (current_user = 'postgres' or coalesce(auth.role(), '') = 'service_role' or (auth.uid() is not null and coalesce(security.current_role_rank(), 0) >= 4)) then  -- fixed: role rule
    raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501';
  end if;
  select * into q from pipeline.admit_now_requests where id = p_request;
  if q.id is null then return jsonb_build_object('request_id', p_request, 'found', false); end if;
  return jsonb_build_object('request_id', q.id, 'request', q.id, 'kind', 'admit_now', 'found', true, 'state', q.state, 'settled', q.state <> 'running',
    'lane', q.lane, 'scope', q.scope, 'fields', to_jsonb(q.fields), 'refused', q.refused, 'requested_at', q.created_at, 'finished_at', q.finished_at,
    'universities', coalesce((
      select jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', coalesce(pr.display_name, pr.canonical_name), 'courses', u.courses,
                                          'chosen_courses', cardinality(u.course_ids), 'state', u.state, 'phase', coalesce(u.phase, u.field_step), 'joined', ru.joined,
                                          -- s2088 (COORD-S1 release 81): receipts written = filled + replaced over the unit's fields; what it examined is 'examined'
                                          'receipts', (select coalesce(sum(coalesce((u.counts->f->>'filled')::int, 0) + coalesce((u.counts->f->>'replaced')::int, 0)), 0)
                                                         from unnest(u.fields) f),
                                          'examined', u.receipts,
                                          'chunks', u.chunks, 'failed_chunks', u.failed_chunks, 'last_error', u.last_error,
                                          -- CF-247 s2220 (release 297 §4): while the unit waits for its read, what it waits for (null otherwise)
                                          'waiting_on', case when u.state = 'running' and u.phase = 'read' then security.admit_now_read_wait_v1(u.id) end)
                       || coalesce((select jsonb_object_agg(f, coalesce(u.counts->f, security.admit_now_zero_v1())) from unnest(u.fields) f), '{}'::jsonb)
                       order by coalesce(pr.display_name, pr.canonical_name))
        from pipeline.admit_now_request_units ru join pipeline.admit_now_units u on u.id = ru.unit_id join catalogue.providers pr on pr.id = u.provider_id
       where ru.request_id = q.id), '[]'::jsonb));
end $function$;

do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.mdg_cycle_admit_v1(uuid)'::regprocedure and p.prosecdef and p.proconfig = array['search_path=""']
                    and p.prosrc like '%security.mdg_cycle_admit_empty_v1(jb::uuid, ''fees''%' and p.prosrc like '%security.mdg_cycle_admit_empty_v1(jb::uuid, ''intakes''%'
                    and p.prosrc like '%coalesce(v_fe->''counts'', v_f->''admit''->''counts'', ''{}''::jsonb)%') then
    raise exception 's2220: the admit step outcomes are not in place'; end if;
  if not exists (select 1 from pg_proc p where p.oid = 'security.read_due_v1(uuid,uuid,text,text)'::regprocedure and p.prosecdef and p.proconfig = array['search_path=""']
                    and p.prosrc like '%''switched_on_after_read''%' and p.prosrc like '%v_job_at < v_on%') then
    raise exception 's2220: the switch-on due rule is not in place'; end if;
  if not exists (select 1 from pg_proc p where p.oid = 'public.admit_now_status_v1(uuid)'::regprocedure and p.prosecdef and p.proconfig = array['search_path=""']
                    and p.prosrc like '%security.admit_now_read_wait_v1(u.id)%') then
    raise exception 's2220: the read wait is not in place'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2220.validator_md5', true) then
    raise exception 's2220: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2220.build_key', true) then
    raise exception 's2220: the D74 build key moved'; end if;
end $post$;
