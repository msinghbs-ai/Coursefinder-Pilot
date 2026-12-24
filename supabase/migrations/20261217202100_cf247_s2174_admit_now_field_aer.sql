-- CF-247 s2174 Untether-Core: Admit now field aer on the live container route (COORD-S1 release 168 items 1 and 3; Platform Admin 24 Dec 2026 20:10,
-- "use unifinder ai integration to sort this out"; Untether-Core is a §6 name of V743-UNTETHER-PROGRAMME, approved by name 20 Dec 2026 22:55 and in
-- the "Two-day marathon" approval of 21 Dec 2026 22:26). Route (b) of S1-Build's QUESTION of 24 Dec 20:19: the live reader build (c769bd8e2940)
-- carries no C1 operation, so the field reads through the container route it does carry, entry_tables_v1 (s1590: deterministic html-table-v1 and
-- aer-table-map-v1, no model), and moves to the C1 operations with phase 5, after D1.
--   * Admit now takes "aer" (academic entry requirements) as its fifth field: {"fields": ["aer"]}, alone or with the others, on the API
--     (ondemand_api_v1 admit_now) and through the same server function the button calls. A request with no fields keeps the three basic fields.
--   * security.admit_now_aer_v1, one step of the field (see its header): the university's registered entry sources whose stored copy is on its own
--     site go to the container with the university's aer reader rules and aer_table_mappings rows (configuration); each proven reading is recorded
--     on its run as proposals with a Layer 4 item (public.svc_entry_matrix_record, unchanged; decision A3); the native AER decision adapter
--     (s1778, aer.layer4_decider = native_rules) then decides only the items this reading recorded, keeping every gate (D-R3 included). An item that
--     still holds a proposed row the container did not read is left for a person.
--   * An aer-only unit has no basic step: security.admit_now_chunk_v1 starts it at its first field step.
--   * Release 168 item 3: the model-as-value entry reader is retired. Its job entry-matrix-read is already off and retiring; its lease
--     public.svc_entry_matrix_next is marked retiring here, and the runs queued for it (none since 4 Dec 2026) are closed with the reason, their
--     history kept (previous_results). A container reading still records onto a closed run, so nothing waits on the model.
--   * One new setting, admit_now.aer_read_checks (G2).
--   * Live definitions edited (read 24 Dec 2026 20:31 AEDT; the migration stops if any differs):
--       security.admit_now_enqueue_v1(jsonb,uuid,text)   md5 bfe0c883af83b48d8a09e9b180d12945
--       security.admit_now_next_field_v1(uuid)           md5 551ee785cc1edbf16cfb3aa4d2f330ac
--       security.admit_now_field_chunk_v1(uuid)          md5 8d6e24dd36fa6721fcb21f13c0d9f6e9
--       security.admit_now_chunk_v1(uuid,integer)        md5 6f6776c954c1ccc4b6e1593be06f53ea
-- No catalogue value: no university, address, country, qualification, minimum or year. G3 untouched. Nothing dropped or deleted. No job or table.
-- Spend: none (stored copies only; no fetch, no model).
-- Replaces: nothing (Admit now had no academic entry field; the entry matrix read only through the paused model path or by hand)
-- Retires: public.svc_entry_matrix_next (the model-as-value entry reader's lease; marked retiring) and the runs queued for it (closed with the reason)
-- Guards: tests/uat/cf-247-s2174-admit-now-field-aer-contract.spec.mjs; rolled-back database test supabase/tests/s2174_admit_now_field_aer.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.admit_now_enqueue_v1(jsonb,uuid,text)'::regprocedure)) <> 'bfe0c883af83b48d8a09e9b180d12945' then
    raise exception 's2174 pre-flight: security.admit_now_enqueue_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_now_next_field_v1(uuid)'::regprocedure)) <> '551ee785cc1edbf16cfb3aa4d2f330ac' then
    raise exception 's2174 pre-flight: security.admit_now_next_field_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_now_field_chunk_v1(uuid)'::regprocedure)) <> '8d6e24dd36fa6721fcb21f13c0d9f6e9' then
    raise exception 's2174 pre-flight: security.admit_now_field_chunk_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_now_chunk_v1(uuid,integer)'::regprocedure)) <> '6f6776c954c1ccc4b6e1593be06f53ea' then
    raise exception 's2174 pre-flight: security.admit_now_chunk_v1 differs from the definition read'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'admit_now.aer_read_checks', 'Admit now: looks at an academic entry read before recording it',
        'Admit now field aer looks at the container read of a university''s entry pages after each read check wait, this many times; then it records what the read answered and counts the rest as failed.',
        'number', to_jsonb(30), 1, 240, 'looks', 3513, 'CF-247 s2174 (Untether-Core, release 168)', 'Admit now',
        'security.admit_now_aer_v1 (s2174)')
on conflict (toolset_key, key) do nothing;

create or replace function security.admit_now_aer_v1(p_unit uuid)
returns jsonb language plpgsql security definer set search_path to '' as $function$
-- CF-247 s2174 Untether-Core (COORD-S1 release 168 item 1, route (b) of S1-Build's QUESTION of 24 Dec 20:19): Admit now field aer, one step.
-- State 'waiting' (the container read is not finished), or 'done'. Steps, kept in the unit's detail:
--   (1) aer_stage null: the university's registered entry sources (pipeline.entry_matrix_sources) whose stored copy is on its own site are sent to the
--       container route entry_tables_v1 by security.aer_container_submit_v1, with the university's aer reader rules and its aer_table_mappings rows
--       (configuration). A source's current stored copy with no run gets one, so the reading can be recorded on it.
--   (2) aer_stage 'reading': when every job's receipt is complete (or after admit_now.aer_read_checks looks), security.aer_container_admit_v1 records
--       each proven reading on its run (public.svc_entry_matrix_record: proposals, Layer 4 item); then the native AER decision adapter
--       (security.aer_decision_adapter_v1, s1778) decides only the pending items this reading recorded, with every gate it keeps (D-R3 included);
--       an item that still holds a proposed row the container did not read is left for a person.
-- Counts (rows, not courses, for this field): read = sources whose reading was recorded; filled = rows the adapter admitted; failed = container
-- failures and sources the jobs did not answer; held by reason otherwise. The unit's chosen courses do not narrow it (the matrix is the university's).
declare u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); v_src uuid[]; v_other int; v_sub jsonb; v_jobs jsonb; v_done int; v_all int;
        v_tries int; x record; k text; n int; v_items uuid[]; i uuid; d record; v_ids jsonb := '[]'::jsonb; v_adm int := 0; v_out jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if u.detail->>'aer_stage' is null then
    v_src := array(select s.id from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
                    where s.provider_id = u.provider_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
                      and security.provider_page_host_v1(u.provider_id, s.url) = 'own'
                    order by s.rank nulls last, s.id);
    select count(*) into v_other from pipeline.entry_matrix_sources s where s.provider_id = u.provider_id and not s.id = any (v_src);
    if v_other > 0 then v := security.admit_now_hold_v1(v, 'NO_OWN_SITE_STORED_COPY', v_other); end if;
    if coalesce(cardinality(v_src), 0) = 0 then
      return jsonb_build_object('state', 'done', 'counts', case when v_other = 0 then security.admit_now_hold_v1(v, 'NO_ENTRY_SOURCE') else v end, 'examined', 0);
    end if;
    -- the run the reading is recorded on: one per source and stored copy (W28); a copy that has none gets one
    insert into pipeline.entry_matrix_runs (provider_id, source_id, content_hash, state)
    select s.provider_id, s.id, e.content_hash, 'queued'
      from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
     where s.id = any (v_src)
       and not exists (select 1 from pipeline.entry_matrix_runs r where r.source_id = s.id and r.content_hash is not distinct from s.content_hash);
    v_sub := security.aer_container_submit_v1(v_src, 'Admit now aer (s2174), unit ' || u.id, 'admit-now:' || coalesce(u.lane, 'screen'));
    v_jobs := case when jsonb_typeof(v_sub->'jobs') = 'array' then v_sub->'jobs' else '[]'::jsonb end;
    if jsonb_array_length(v_jobs) = 0 then
      return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'NO_READABLE_STORED_COPY', cardinality(v_src)), 'examined', 0);
    end if;
    return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('aer_stage', 'reading', 'aer_jobs', v_jobs, 'aer_checks', 0,
                              'aer_sources', cardinality(v_src), 'aer_items', (v_sub->>'items')::int, 'aer_reader_version', v_sub->>'reader_version',
                              'aer_held_at_submit', v->'held'));
  end if;
  v_jobs := coalesce(u.detail->'aer_jobs', '[]'::jsonb);
  if u.detail ? 'aer_held_at_submit' and jsonb_typeof(u.detail->'aer_held_at_submit') = 'object' then
    for k, n in select h.key, h.value::int from jsonb_each_text(u.detail->'aer_held_at_submit') h where h.value ~ '^[0-9]+$' loop v := security.admit_now_hold_v1(v, k, n); end loop;
  end if;
  select count(*) filter (where coalesce(rc.complete, false)), count(*) into v_done, v_all
    from jsonb_array_elements_text(v_jobs) j left join pipeline.reader_job_receipts_v1 rc on rc.job_id::text = j;
  if v_done < v_all then
    v_tries := coalesce((u.detail->>'aer_checks')::int, 0) + 1;
    if v_tries < security.pipeline_num_v1('admit_now.aer_read_checks', 30) then
      return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('aer_checks', v_tries));
    end if;
  end if;
  -- record what the jobs answered; an item a job did not answer is counted failed
  for x in select (j #>> '{}')::uuid job from jsonb_array_elements(v_jobs) j where pg_input_is_valid(j #>> '{}', 'uuid') loop
    v_out := security.aer_container_admit_v1(x.job);
  end loop;
  for k, n in select case when o.record_status like 'recorded:%' and o.record_status not in ('recorded:refused', 'recorded:error') then 'read'
                          when o.record_status = 'container_failed' then 'failed'
                          else 'held:' || upper(replace(o.record_status, ':', '_')) end, count(*)::int
                from pipeline.aer_container_outcomes o where o.job_id::text in (select jsonb_array_elements_text(v_jobs)) group by 1 loop
    if k in ('read', 'failed') then v := jsonb_set(v, array[k], to_jsonb((v->>k)::int + n));
    else v := security.admit_now_hold_v1(v, substr(k, 6), n); end if;
  end loop;
  v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + greatest(coalesce((u.detail->>'aer_items')::int, 0)
         - (select count(*)::int from pipeline.aer_container_outcomes o where o.job_id::text in (select jsonb_array_elements_text(v_jobs))), 0)));
  -- the native adapter, on the pending items this reading recorded only
  v_items := array(select distinct r.review_item_id from pipeline.aer_container_outcomes o join pipeline.entry_matrix_runs r on r.id = o.run_id
                     join pipeline.layer4_review_items li on li.id = r.review_item_id
                    where o.job_id::text in (select jsonb_array_elements_text(v_jobs)) and o.record_status like 'recorded:%'
                      and li.status = 'pending' and li.field_code = any (security.aer_review_kinds_v1()));
  foreach i in array coalesce(v_items, '{}'::uuid[]) loop
    -- compute in the container: an item that still holds a proposed row the container did not read (an earlier model or edge reading a re-read
    -- kept for a country it did not give again) is left for a person; the adapter never admits it
    if exists (select 1 from pipeline.entry_matrix_runs r join catalogue.provider_entry_matrix m on m.run_id = r.id
                where r.review_item_id = i and m.status = 'proposed' and coalesce(m.provenance->>'worker', '') <> 'reader-container') then
      v := security.admit_now_hold_v1(v, 'LAYER4_ROWS_NOT_FROM_CONTAINER'); continue;
    end if;
    begin
      perform security.aer_decision_adapter_v1(i);
    exception when others then
      v := security.admit_now_hold_v1(v, 'LAYER4_ADAPTER_ERROR'); continue;
    end;
    select a.outcome, coalesce(a.rows_admitted, 0) adm, coalesce(a.rows_held, 0) held into d
      from pipeline.aer_adapter_decisions a where a.review_item_id = i order by a.decided_at desc, a.id desc limit 1;
    if d.outcome = 'decided' then
      v_adm := v_adm + d.adm; v_ids := v_ids || to_jsonb('aer:' || i::text);
      if d.held > 0 then v := security.admit_now_hold_v1(v, 'LAYER4_ROWS_HELD', d.held); end if;
    else
      v := security.admit_now_hold_v1(v, 'LAYER4_' || upper(coalesce(d.outcome, 'not_decided')));
    end if;
  end loop;
  v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + v_adm));
  return jsonb_build_object('state', 'done', 'counts', v, 'receipts', v_adm, 'receipt_ids', v_ids, 'examined', v_all,
                            'detail', jsonb_build_object('aer_stage', 'recorded', 'aer_layer4_items', to_jsonb(v_items)));
end $function$;

comment on function security.admit_now_aer_v1(uuid) is 'CF-247 s2174 (Untether-Core, COORD-S1 release 168): Admit now field aer, one step: the university''s own-site stored entry sources read by the container route entry_tables_v1 with its aer rules and mappings, recorded as proposals with Layer 4, then the native AER decision adapter on the items this reading recorded (container rows only)';
revoke all on function security.admit_now_aer_v1(uuid) from public, anon, authenticated;

create or replace function security.admit_now_enqueue_v1(p_request jsonb, p_actor uuid, p_lane text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 Admit now (on-demand tool): p_request is {"universities": [...] | "all"} or {"courses": [...]}, and optionally "fields".
-- A university is a provider id or a provider code of an official identifier scheme (for example a CRICOS provider code); a course is a course id or
-- a course code of an official identifier scheme (for example a course CRICOS code). Each must resolve to exactly one active row.
declare v_fields text[]; v_req uuid; v_ok uuid[] := '{}'; v_refused jsonb := '[]'::jsonb; x jsonb; v_t text; v_ids uuid[]; v_unit uuid; v_joined jsonb := '[]'::jsonb;
        p uuid; v_scope text; v_list jsonb; v_cs uuid[]; v_pc record; v_n int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_request) is distinct from 'object' then raise exception 'INVALID_INPUT: the request is an object with universities or courses, and fields' using errcode = '22023'; end if;
  if (p_request ? 'universities') = (p_request ? 'courses') then
    raise exception 'INVALID_INPUT: give exactly one of universities or courses' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_object_keys(p_request) k where k not in ('universities', 'courses', 'fields', 'action')) then
    raise exception 'INVALID_INPUT: the request holds universities or courses, and fields; nothing else' using errcode = '22023';
  end if;
  if p_request ? 'fields' and p_request->'fields' <> 'null'::jsonb and (jsonb_typeof(p_request->'fields') <> 'array'
       or exists (select 1 from jsonb_array_elements(p_request->'fields') f where jsonb_typeof(f) <> 'string' or f #>> '{}' not in ('links', 'fees', 'intakes', 'deadline', 'aer'))) then
    raise exception 'INVALID_INPUT: fields are links, fees, intakes, deadline and aer' using errcode = '22023';
  end if;
  -- CF-247 s2092: deadline is named to be run; a request with no fields keeps the three basic fields
  -- CF-247 s2174: aer (academic entry requirements) is named to be run, like deadline
  v_fields := array(select f from unnest(array['links', 'fees', 'intakes', 'deadline', 'aer']) with ordinality a(f, i)
                     where (coalesce(jsonb_array_length(case when jsonb_typeof(p_request->'fields') = 'array' then p_request->'fields' end), 0) = 0
                            and f = any (array['links', 'fees', 'intakes']))
                        or p_request->'fields' ? f
                     order by i);  -- links always first
  v_scope := case when p_request ? 'universities' then 'universities' else 'courses' end;
  v_list := p_request->v_scope;
  if v_scope = 'universities' and jsonb_typeof(v_list) = 'string' and lower(v_list #>> '{}') = 'all' then
    v_ok := array(select pr.id from catalogue.providers pr where pr.lifecycle_status = 'active' order by pr.canonical_name, pr.id);
  elsif jsonb_typeof(v_list) = 'array' and jsonb_array_length(v_list) > 0 then
    for x in select * from jsonb_array_elements(v_list) loop
      v_t := btrim(coalesce(x #>> '{}', ''));
      if jsonb_typeof(x) <> 'string' or v_t = '' then v_refused := v_refused || jsonb_build_array(jsonb_build_object('value', x, 'reason', 'NOT_A_TEXT_VALUE')); continue; end if;
      if v_scope = 'universities' then
        if pg_input_is_valid(v_t, 'uuid') then v_ids := array(select pr.id from catalogue.providers pr where pr.id = v_t::uuid and pr.lifecycle_status = 'active');
        else v_ids := array(select distinct i.provider_id from catalogue.provider_identifiers i
                              join ref.identifier_schemes s on s.scheme = i.scheme and s.entity_type = 'provider' and s.official and s.status = 'active'
                              join catalogue.providers pr on pr.id = i.provider_id and pr.lifecycle_status = 'active'
                             where upper(btrim(i.identifier)) = upper(v_t) and (i.valid_to is null or i.valid_to >= current_date));
        end if;
      else
        if pg_input_is_valid(v_t, 'uuid') then v_ids := array(select c.id from catalogue.courses c where c.id = v_t::uuid and c.lifecycle_status = 'active');
        else v_ids := array(select distinct i.course_id from catalogue.course_identifiers i
                              join ref.identifier_schemes s on s.scheme = i.scheme and s.entity_type = 'course' and s.official and s.status = 'active'
                              join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
                             where upper(btrim(i.identifier)) = upper(v_t));
        end if;
      end if;
      if cardinality(v_ids) = 1 then
        if not v_ids[1] = any (v_ok) then v_ok := v_ok || v_ids[1]; end if;
      else
        v_refused := v_refused || jsonb_build_array(jsonb_build_object('value', v_t, 'reason',
          case when cardinality(v_ids) > 1 then 'CODE_NOT_UNIQUE' when v_scope = 'universities' then 'NOT_AN_ACTIVE_UNIVERSITY' else 'NOT_AN_ACTIVE_COURSE' end));
      end if;
    end loop;
  else
    raise exception 'INVALID_INPUT: universities is a list of provider ids or codes, or "all"; courses is a list of course ids or codes' using errcode = '22023';
  end if;
  if cardinality(v_ok) = 0 then
    raise exception 'INVALID_INPUT: nothing matched an active %: %', case when v_scope = 'universities' then 'university' else 'course' end, left(v_refused::text, 300) using errcode = '22023';
  end if;
  insert into pipeline.admit_now_requests (requested_by, lane, scope, fields, refused)
  values (p_actor, p_lane, jsonb_build_object(v_scope, v_list), v_fields, v_refused) returning id into v_req;
  -- one unit per university: every active course, or the chosen courses of that university
  for v_pc in
    select pr.id provider_id, null::uuid[] courses from unnest(v_ok) with ordinality o(id, i) join catalogue.providers pr on pr.id = o.id where v_scope = 'universities'
    union all
    select c.provider_id, array_agg(c.id order by c.id) from unnest(v_ok) o(id) join catalogue.courses c on c.id = o.id where v_scope = 'courses' group by c.provider_id
  loop
    v_n := v_n + 1;
    -- work already queued or running for this university that covers these fields and courses: the request joins it (nothing is written twice)
    select u.id into v_unit from pipeline.admit_now_units u
     where u.provider_id = v_pc.provider_id and u.state in ('queued', 'running') and u.fields @> v_fields
       and (u.course_ids is null or (v_pc.courses is not null and u.course_ids @> v_pc.courses))
     order by (u.state = 'running') desc, u.created_at limit 1;
    if v_unit is not null then
      insert into pipeline.admit_now_request_units (request_id, unit_id, joined) values (v_req, v_unit, true);
      v_joined := v_joined || jsonb_build_array(jsonb_build_object('provider_id', v_pc.provider_id, 'unit', v_unit));
    else
      insert into pipeline.admit_now_units (provider_id, fields, course_ids, actor, lane) values (v_pc.provider_id, v_fields, v_pc.courses, p_actor, p_lane) returning id into v_unit;
      insert into pipeline.admit_now_request_units (request_id, unit_id, joined) values (v_req, v_unit, false);
    end if;
    v_unit := null;
  end loop;
  return jsonb_build_object('request_id', v_req, 'request', v_req, 'state', 'running', 'scope', v_scope, 'matched', cardinality(v_ok), 'universities', v_n,
                            'fields', to_jsonb(v_fields), 'joined', v_joined, 'refused', v_refused);
end $function$;

create or replace function security.admit_now_next_field_v1(p_unit uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2092: fields that run after the basic steps, in this order (deadline is the first; later Track B fields join this list)
declare u pipeline.admit_now_units; v_steps text[] := array['deadline', 'aer'];  -- CF-247 s2174: aer after deadline v_next text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  v_next := (select f from unnest(v_steps) with ordinality a(f, i)
              where f = any (u.fields) and (u.field_step is null or i > coalesce(array_position(v_steps, u.field_step), 0)) order by i limit 1);
  if v_next is null then
    update pipeline.admit_now_units set field_step = null where id = p_unit;
    perform security.admit_now_finish_v1(p_unit);
    return null;
  end if;
  update pipeline.admit_now_units set phase = null, field_step = v_next, after_course = null, next_check_at = null where id = p_unit and state = 'running';
  return v_next;
end $function$;

create or replace function security.admit_now_field_chunk_v1(p_unit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2092: one step of the unit's field step; a failed step is recorded, never undone, and the field moves on
declare u pipeline.admit_now_units; r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit and state = 'running' for update;
  if u.id is null or u.field_step is null then return jsonb_build_object('unit', p_unit, 'state', 'not_running'); end if;
  begin
    r := case u.field_step when 'deadline' then security.admit_now_deadline_v1(u.id)
                            when 'aer' then security.admit_now_aer_v1(u.id) end;  -- CF-247 s2174
    if r is null then raise exception 'no step for field %', u.field_step; end if;
  exception when others then
    r := jsonb_build_object('state', 'done', 'counts', jsonb_set(security.admit_now_zero_v1(), '{failed}', '1'), 'examined', 0, 'error', left(sqlerrm, 300), 'chunk_failed', true);
  end;
  if r->>'state' = 'waiting' then
    update pipeline.admit_now_units set detail = detail || coalesce(r->'detail', '{}'::jsonb),
           next_check_at = now() + make_interval(secs => security.pipeline_num_v1('admit_now.read_check_seconds', 60))
     where id = u.id;
    return jsonb_build_object('unit', u.id, 'phase', u.field_step, 'state', 'waiting');
  end if;
  update pipeline.admit_now_units
     set counts = jsonb_set(counts, array[u.field_step], security.admit_now_add_v1(counts->u.field_step, coalesce(r->'counts', security.admit_now_zero_v1())), true),
         -- CF-247 s2096: receipts are the rows written, each kept by its receipt id
         receipts = receipts + coalesce((r->>'receipts')::int, 0),
         detail = detail || coalesce(r->'detail', '{}'::jsonb)
                  || jsonb_build_object(u.field_step || '_receipt_ids', coalesce(detail->(u.field_step || '_receipt_ids'), '[]'::jsonb)
                                                                       || case when jsonb_typeof(r->'receipt_ids') = 'array' then r->'receipt_ids' else '[]'::jsonb end),
         chunks = chunks + 1,
         failed_chunks = failed_chunks + case when r ? 'chunk_failed' then 1 else 0 end, last_error = coalesce(r->>'error', last_error), next_check_at = null
   where id = u.id;
  if r->>'state' = 'done' then perform security.admit_now_next_field_v1(u.id); end if;
  return jsonb_build_object('unit', u.id, 'phase', u.field_step, 'state', r->>'state', 'result', r - 'detail');
end $function$;

create or replace function security.admit_now_chunk_v1(p_unit uuid, p_batch integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 Admit now (on-demand tool): the next step of one unit; a failed chunk is recorded, never undone
declare u pipeline.admit_now_units; v_courses uuid[]; v_next text; r jsonb; v_ok bigint; v_failed bigint; v_phases text[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit and state = 'running' for update;
  if u.id is null then return jsonb_build_object('unit', p_unit, 'state', 'not_running'); end if;
  v_phases := security.admit_now_phases_v1(u.fields);
  -- CF-247 s2092: a field that runs after the basic steps (deadline)
  if u.phase is null and u.field_step is not null then return security.admit_now_field_chunk_v1(u.id); end if;
  -- CF-247 s2174: a unit whose fields need no basic step (aer alone) starts at its first field step
  if u.phase is null and u.field_step is null then
    if security.admit_now_next_field_v1(u.id) is not null then return jsonb_build_object('unit', u.id, 'phase', 'field_step'); end if;
    return jsonb_build_object('unit', u.id, 'state', 'finished');
  end if;
  if u.phase = 'read' then
    begin
      r := security.admit_now_read_v1(u.id);
    exception when others then
      r := jsonb_build_object('state', 'done', 'receipts', 0, 'error', left(sqlerrm, 300),
             'counts', (select jsonb_object_agg(f, jsonb_set(security.admit_now_zero_v1(), '{failed}', to_jsonb(u.courses))) from unnest(u.fields) f where f in ('fees', 'intakes')));
    end;
    if r->>'state' = 'waiting' then
      update pipeline.admit_now_units set detail = detail || coalesce(r->'detail', '{}'::jsonb),
             next_check_at = now() + make_interval(secs => security.pipeline_num_v1('admit_now.read_check_seconds', 60))
       where id = u.id;
      return jsonb_build_object('unit', u.id, 'phase', 'read', 'state', 'waiting');
    end if;
    update pipeline.admit_now_units
       set counts = counts || coalesce((select jsonb_object_agg(k.key, security.admit_now_add_v1(counts->k.key, k.value)) from jsonb_each(coalesce(r->'counts', '{}'::jsonb)) k), '{}'::jsonb),
           receipts = receipts + coalesce((r->>'receipts')::int, 0), detail = detail || coalesce(r->'detail', '{}'::jsonb), next_check_at = null,
           last_error = coalesce(r->>'error', last_error), chunks = chunks + 1,
           phase = (select p from unnest(v_phases) with ordinality a(p, i) where i > array_position(v_phases, 'read') order by i limit 1), after_course = null
     where id = u.id;
    select phase into v_next from pipeline.admit_now_units where id = u.id;
    if v_next is null then perform security.admit_now_next_field_v1(u.id); end if;
    return jsonb_build_object('unit', u.id, 'phase', 'read', 'state', 'read', 'result', r);
  end if;
  v_courses := array(select c.id from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active'
                       and (u.course_ids is null or c.id = any (u.course_ids))
                       and (u.after_course is null or c.id > u.after_course) order by c.id limit greatest(p_batch, 1));
  if cardinality(v_courses) = 0 then
    v_next := (select p from unnest(v_phases) with ordinality a(p, i) where i > array_position(v_phases, u.phase) order by i limit 1);
    if v_next is not null then
      update pipeline.admit_now_units set phase = v_next, after_course = null where id = u.id;
      return jsonb_build_object('unit', u.id, 'phase', v_next);
    end if;
    if security.admit_now_next_field_v1(u.id) is not null then return jsonb_build_object('unit', u.id, 'phase', 'field_step'); end if;
    return jsonb_build_object('unit', u.id, 'state', 'finished');
  end if;
  begin
    r := case u.phase
           when 'links' then security.admit_now_links_v1(u.provider_id, v_courses, u.id, u.actor)
           when 'intakes' then security.admit_now_intakes_v1(u.provider_id, v_courses, u.id, u.actor) end;
  exception when others then
    r := jsonb_set(security.admit_now_zero_v1(), '{failed}', to_jsonb(cardinality(v_courses))) || jsonb_build_object('receipts', 0, 'error', left(sqlerrm, 300), 'chunk_failed', true);
  end;
  update pipeline.admit_now_units
     set counts = jsonb_set(counts, array[u.phase], security.admit_now_add_v1(counts->u.phase, r - 'receipts' - 'error' - 'chunk_failed'), true),
         receipts = receipts + coalesce((r->>'receipts')::int, 0), chunks = chunks + 1,
         failed_chunks = failed_chunks + case when r ? 'chunk_failed' then 1 else 0 end,
         last_error = coalesce(r->>'error', last_error), after_course = v_courses[cardinality(v_courses)]
   where id = u.id;
  return jsonb_build_object('unit', u.id, 'phase', u.phase, 'courses', cardinality(v_courses), 'result', r);
end $function$;

-- release 168 item 3: the model-as-value entry reader
update pipeline.entry_matrix_runs
   set previous_results = previous_results || jsonb_build_array(jsonb_build_object('closed', true, 'state', state, 'attempts_used', attempts, 'at', now(),
         'reason', 'CF-247 s2174 (release 168 item 3): the model-as-value entry reader is retired; a container reading records onto this run')),
       state = 'failed', leased_until = null,
       error = 'closed: model-as-value entry reader retired (CF-247 s2174, release 168 item 3)', updated_at = now()
 where state = 'queued' and created_at < now();

update pipeline.component_register
   set status = 'retiring', replaced_by = 'security.admit_now_aer_v1 (s2174): Admit now field aer on the container route entry_tables_v1',
       retire_after = (current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int), note = 'CF-247 s2174 (release 168 item 3)', updated_at = now()
 where kind = 'function' and name = 'public.svc_entry_matrix_next' and status = 'active';

do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.admit_now_enqueue_v1(jsonb,uuid,text)'::regprocedure);
  if position('''deadline'', ''aer''))) then' in d) = 0 then raise exception 's2174 read-back: enqueue does not accept aer'; end if;
  if position('array[''deadline'', ''aer'']' in pg_get_functiondef('security.admit_now_next_field_v1(uuid)'::regprocedure)) = 0 then
    raise exception 's2174 read-back: next field does not run aer'; end if;
  if position('when ''aer'' then security.admit_now_aer_v1(u.id)' in pg_get_functiondef('security.admit_now_field_chunk_v1(uuid)'::regprocedure)) = 0 then
    raise exception 's2174 read-back: the field step does not call the aer step'; end if;
  if position('if u.phase is null and u.field_step is null then' in pg_get_functiondef('security.admit_now_chunk_v1(uuid,integer)'::regprocedure)) = 0 then
    raise exception 's2174 read-back: an aer-only unit has no first step'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.aer_read_checks'
                   and label is not null and min_value is not null and max_value is not null and unit = 'looks' and used_by is not null) then
    raise exception 's2174 read-back: the setting admit_now.aer_read_checks is incomplete'; end if;
  if exists (select 1 from pipeline.entry_matrix_runs where state = 'queued' and created_at < now()) then
    raise exception 's2174 read-back: a run is still queued for the model-as-value reader'; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'security' and p.proname = 'admit_now_aer_v1' and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 's2174 read-back: the aer step is callable by a signed-in user'; end if;
end $rb$;
