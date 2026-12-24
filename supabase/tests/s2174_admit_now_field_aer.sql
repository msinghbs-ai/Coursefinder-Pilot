-- CF-247 s2174 (COORD-S1 release 168 items 1 and 3): Admit now field aer, rolled back. The university is picked at run time from live rows: one with
-- an own-site stored entry source, a current aer_table_mappings row and an earlier proven container reading of that same stored copy. No university,
-- address, country, minimum or year is written here.
--   (1) enqueue takes {"fields": ["aer"]} alone; an unknown field is refused naming aer;
--   (2) an aer-only unit starts at the aer field step (no basic step);
--   (3) the first step sends the own-site stored sources to entry_tables_v1 (a submission with the university's mappings) and waits;
--   (4) the next step, with no receipt yet, waits again and counts the look;
--   (5) with the job's receipt complete (its item answered by the earlier proven reading of the same bytes), the step records the reading on the
--       source's run (proposals with a Layer 4 item), runs the native adapter on that item only, and ends: read 1, and the item is either decided or
--       held with a LAYER4_ reason; the unit then ends;
--   (6) a university with no entry source ends at once, held NO_ENTRY_SOURCE;
--   (7) release 168 item 3: no run is left queued for the model-as-value reader; public.svc_entry_matrix_next is retiring.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare s record; r jsonb; u pipeline.admit_now_units; v_seen jsonb; v_unit uuid; v_job uuid; v_old record; v_slot text; v_none uuid; v_actor uuid; c jsonb;
begin
  select a.actor_user_id into v_actor from pipeline.ondemand_api_actors a where a.enabled order by a.key_name limit 1;
  if v_actor is null then raise exception 'test setup: no enabled lane actor'; end if;
  -- (1)
  begin
    perform security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(gen_random_uuid()::text), 'fields', jsonb_build_array('bogus')), v_actor, 'test');
    raise exception 's2174 (1): an unknown field was taken';
  exception when sqlstate '22023' then
    if position('deadline and aer' in sqlerrm) = 0 then raise exception 's2174 (1): the refusal does not name aer: %', sqlerrm; end if;
  end;
  for s in select src.id sid, src.provider_id pid, src.evidence_id ev, x.reader_version rv
             from pipeline.entry_matrix_sources src join pipeline.evidence_artifacts e on e.id = src.evidence_id
             join catalogue.providers p on p.id = src.provider_id and p.lifecycle_status = 'active'
             join lateral (select x0.reader_version from pipeline.reader_job_results x0 where x0.evidence_id = e.id and x0.route = 'entry_tables_v1' and x0.status = 'ok'
                             and (x0.output->>'proven')::boolean and x0.evidence_sha256 = e.content_hash order by x0.recorded_at desc limit 1) x on true
            where e.storage_path is not null and e.storage_path !~* '\.pdf' and security.provider_page_host_v1(src.provider_id, src.url) = 'own'
              and exists (select 1 from pipeline.aer_table_mappings m where m.provider_id = src.provider_id and m.state <> 'retired' and m.source_id = src.id)
              and not exists (select 1 from pipeline.admit_now_units q where q.provider_id = src.provider_id and q.state in ('queued', 'running'))
            order by src.provider_id, src.id limit 1 loop
    r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(s.pid::text), 'fields', jsonb_build_array('aer')), v_actor, 'test');
    if r->'fields' <> '["aer"]'::jsonb then raise exception 's2174 (1): fields %', r->'fields'; end if;
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    -- (2) started as the tick starts a unit
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = (security.admit_now_phases_v1(fields))[1], courses = 0 where id = v_unit;
    r := security.admit_now_chunk_v1(v_unit, 200);
    select * into u from pipeline.admit_now_units where id = v_unit;
    if u.field_step is distinct from 'aer' or u.phase is not null then raise exception 's2174 (2): % / %', u.phase, u.field_step; end if;
    -- (3)
    r := security.admit_now_chunk_v1(v_unit, 200);
    select * into u from pipeline.admit_now_units where id = v_unit;
    if r->>'state' <> 'waiting' or u.detail->>'aer_stage' <> 'reading' or jsonb_array_length(u.detail->'aer_jobs') = 0 then raise exception 's2174 (3): % %', r, u.detail; end if;
    v_job := (u.detail->'aer_jobs'->>0)::uuid;
    if not exists (select 1 from pipeline.reader_submissions q where q.job_id = v_job and q.route = 'entry_tables_v1' and q.reader_version like 'entry-tables-v1@%') then
      raise exception 's2174 (3): no entry_tables_v1 submission with mappings'; end if;
    if not exists (select 1 from pipeline.entry_matrix_runs x join pipeline.evidence_artifacts e on e.id = s.ev where x.source_id = s.sid and x.content_hash = e.content_hash) then
      raise exception 's2174 (3): the source has no run for its stored copy'; end if;
    -- (4)
    r := security.admit_now_chunk_v1(v_unit, 200);
    select * into u from pipeline.admit_now_units where id = v_unit;
    if r->>'state' <> 'waiting' or (u.detail->>'aer_checks')::int <> 1 then raise exception 's2174 (4): % %', r, u.detail->'aer_checks'; end if;
    -- (5) the job's receipt, its one item answered by the earlier proven reading of the same bytes (as a reused item is)
    select x.slot into v_slot from pipeline.reader_jobs x where x.route = 'entry_tables_v1' order by x.created_at desc limit 1;
    insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason)
    values (v_job, 'entry_tables_v1', s.rv, v_slot, 1, 'done', 's2174 test', 's2174 rolled-back test');
    insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
    values (v_job, s.ev, 'entry_tables_v1', s.rv, 'reused', 'ok', 'result');
    update pipeline.admit_now_units set detail = detail || jsonb_build_object('aer_items', 1, 'aer_jobs', jsonb_build_array(v_job)) where id = v_unit;
    r := security.admit_now_chunk_v1(v_unit, 200);
    select * into u from pipeline.admit_now_units where id = v_unit;
    c := u.counts->'aer';
    if (c->>'read')::int <> 1 then raise exception 's2174 (5): read %, counts %, step %', c->>'read', c, r; end if;
    if not exists (select 1 from pipeline.aer_container_outcomes o where o.job_id = v_job and o.record_status like 'recorded:%') then
      raise exception 's2174 (5): the reading was not recorded'; end if;
    if (c->>'filled')::int = 0 and not exists (select 1 from jsonb_object_keys(c->'held') k where k like 'LAYER4_%') then
      raise exception 's2174 (5): the Layer 4 item was neither decided nor held: %', c; end if;
    if u.state not in ('done', 'failed') or u.field_step is not null then raise exception 's2174 (5): the unit did not end: % %', u.state, u.field_step; end if;
    v_seen := jsonb_build_object('provider', s.pid, 'source', s.sid, 'counts', c, 'layer4_items', u.detail->'aer_layer4_items');
  end loop;
  if v_unit is null then raise exception 'test setup: no university with a mapped own-site stored entry source and a proven reading'; end if;
  -- (6)
  select p.id into v_none from catalogue.providers p
   where p.lifecycle_status = 'active' and not exists (select 1 from pipeline.entry_matrix_sources x where x.provider_id = p.id)
     and not exists (select 1 from pipeline.admit_now_units q where q.provider_id = p.id and q.state in ('queued', 'running'))
   order by p.id limit 1;
  r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_none::text), 'fields', jsonb_build_array('aer')), v_actor, 'test');
  select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 0 where id = v_unit;
  perform security.admit_now_chunk_v1(v_unit, 200);
  perform security.admit_now_chunk_v1(v_unit, 200);
  select * into u from pipeline.admit_now_units where id = v_unit;
  if coalesce((u.counts->'aer'->'held'->>'NO_ENTRY_SOURCE')::int, 0) <> 1 or u.state <> 'done' then raise exception 's2174 (6): % %', u.state, u.counts; end if;
  -- (7)
  if exists (select 1 from pipeline.entry_matrix_runs x where x.state = 'queued' and x.created_at < now() and x.model_code is not null) then
    raise exception 's2174 (7): a run is still queued for the model-as-value reader'; end if;
  if not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'public.svc_entry_matrix_next' and status = 'retiring') then
    raise exception 's2174 (7): public.svc_entry_matrix_next is not retiring'; end if;
  raise exception 'CF-DBTEST-PASSED s2174_admit_now_field_aer (5) %', v_seen;
end $t$;
