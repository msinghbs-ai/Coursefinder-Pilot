-- CF-247 s2092 AdmitNow-Field-Deadline (S1-Build standing order v7.4.3 §1 Track B, field 1; Platform Admin overnight approval by name, 20 Dec 2026
-- 22:55; MANDATE-ONDEMAND-V743 §3). Admit now takes "deadline" (the application closing date of an intake) as its fourth field.
--   * Requested explicitly: {"fields": ["deadline"]} (alone or with the basic fields), on the API and through the same server function the button
--     calls. A request with no fields keeps the three basic fields, so existing callers are unchanged.
--   * Fresh read first: "deadline" needs the read step (the university's on-demand run on stored pages, its current configuration).
--   * After the basic steps, each container job of that read is handed to the existing governed writer, security.d74_deadline_batch_v1 (the D74
--     proof, fence, receipt and publication), which fills an empty closing date. Its row results are then counted per field:
--       ADMITTED filled · FIELD_ALREADY_FILLED unchanged · DEADLINE_CONFLICT replaced (below) · NATIVE_ROW_REFUSED failed · any other held by reason.
--   * Overwrite unless locked (Platform Admin, 20 Dec 13:19 and 14:56): a DEADLINE_CONFLICT row is a closing date the D74 proof verified in every
--     check except that the intake already holds a different date. Within the unit's chosen courses, it replaces that date under the governed
--     fence, unless the course is manually locked, with a receipt that keeps the old value (pilot_write_v1, reversible). The replaced courses are
--     published as the writer publishes its own.
--   * Compute in the container: a job whose closing-date proof is not the container's own read (security.d74_proof_source_v1 <> 'candidates') is
--     held for its courses with that reason (PROOF_NOT_FROM_CONTAINER: <reason>); D74's database proof is never the fallback.
--   * Result per field as the first three: read, filled, replaced, unchanged, failed, held by reason; no reason field anywhere.
-- Mechanics: pipeline.admit_now_units.phase keeps its check (widening a check needs a drop, which the deploy refuses), so a field that runs after
-- the basic steps is carried in the new column field_step; security.admit_now_next_field_v1 moves a unit on, and security.admit_now_field_chunk_v1
-- runs one step. One new setting, admit_now.busy_retries (G2).
-- G3 untouched. Nothing dropped. Spend: none (stored pages only).
-- Replaces: nothing (Admit now wrote links, fees and intakes only; closing dates had no on-demand route)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2092-admit-now-field-deadline-contract.spec.mjs; rolled-back database test supabase/tests/s2092_admit_now_field_deadline.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'admit_now.busy_retries', 'Admit now: tries while a university''s intake writer is busy',
        'When the governed writer of a field (for example closing dates) is busy for the university, Admit now looks again after the read check wait, this many times, then holds the job as BUSY.',
        'number', to_jsonb(10), 1, 100, 'tries', 3512, 'CF-247 s2092 (AdmitNow-Field-Deadline)', 'Admit now',
        'security.admit_now_deadline_v1 (s2092)')
on conflict (toolset_key, key) do nothing;

alter table pipeline.admit_now_units add column if not exists field_step text;
comment on column pipeline.admit_now_units.field_step is
  'CF-247 s2092: the field step running after the basic steps (deadline), while phase is null; set by security.admit_now_next_field_v1.';

-- the rows of one governed deadline batch, counted for Admit now; a verified closing date that differs from the intake's replaces it
create or replace function security.admit_now_deadline_count_v1(p_unit uuid, p_batch uuid, p_job uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2092 AdmitNow-Field-Deadline: counts one security.d74_deadline_batch_v1 batch (ADMITTED filled, FIELD_ALREADY_FILLED unchanged,
-- NATIVE_ROW_REFUSED failed, other reasons held) and replaces, within the unit's chosen courses, each DEADLINE_CONFLICT closing date under the
-- governed fence unless the course is locked, with a receipt that keeps the old value. A filled row counts wherever the writer wrote it.
declare u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); d record; c record; o record; e record; v_conf jsonb := '[]'::jsonb;
        v_fence jsonb; v_claimed uuid[]; v_new date; v_event bigint; v_pub uuid[] := '{}'; v_examined int := 0; v_receipts int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  for d in select x.* from pipeline.d74_row_dispositions x join pipeline.d74_field_batches b on b.id = x.batch_id
            where x.batch_id = p_batch and b.provider_id = u.provider_id and b.field = 'deadline' order by x.evidence_id, x.row_number loop
    if d.reason = 'ADMITTED' then
      v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); v_receipts := v_receipts + 1; v_examined := v_examined + 1;
      continue;
    end if;
    continue when u.course_ids is not null and (d.course_id is null or not d.course_id = any (u.course_ids));  -- outside the chosen courses
    v_examined := v_examined + 1;
    if d.reason = 'FIELD_ALREADY_FILLED' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
    elsif d.reason = 'NATIVE_ROW_REFUSED' then v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + 1));
    elsif d.reason = 'DEADLINE_CONFLICT' and d.course_id is not null and pg_input_is_valid(d.proposed_value->>'intake_id', 'uuid')
          and pg_input_is_valid(d.proposed_value->>'application_deadline', 'date') then v_conf := v_conf || to_jsonb(d);
    else v := security.admit_now_hold_v1(v, coalesce(nullif(d.reason, ''), 'NO_REASON'));
    end if;
  end loop;
  if jsonb_array_length(v_conf) > 0 then
    v_fence := security.mdg_governed_begin_v1('admit_now:' || p_unit, array(select distinct (x->>'course_id')::uuid from jsonb_array_elements(v_conf) x), array['intakes'], null);
    perform security.mdg_present_v1(v_fence);
    -- a course is governed only when the fence claimed it; any other is held for the writer that holds it
    v_claimed := array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x);
    for c in select * from jsonb_to_recordset(v_conf) as r(evidence_id uuid, row_number bigint, course_id uuid, quote text, sha256 text, proposed_value jsonb)
              order by r.evidence_id, r.row_number loop
      v_new := (c.proposed_value->>'application_deadline')::date;
      if not c.course_id = any (v_claimed) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
      if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.course_id
                   and m.field in ('intakes', 'deadline', 'application_deadline', 'all')) then
        v := security.admit_now_hold_v1(v, 'MANUAL_LOCK'); continue;
      end if;
      select i.id, i.application_deadline, i.intake_year, i.start_date, i.intake_label into o from catalogue.course_intakes i
       where i.id = (c.proposed_value->>'intake_id')::uuid and i.course_id = c.course_id and i.status = 'active' for update;
      if o.id is null or o.application_deadline is null then v := security.admit_now_hold_v1(v, 'CHANGED_SINCE_READ'); continue; end if;
      if o.application_deadline = v_new then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1)); continue; end if;
      select x.id, x.source_url, x.storage_path into e from pipeline.evidence_artifacts x where x.id = c.evidence_id and x.content_hash = c.sha256;
      if e.id is null then v := security.admit_now_hold_v1(v, 'RETAINED_HASH_MISMATCH'); continue; end if;
      update catalogue.course_intakes i set application_deadline = v_new where i.id = o.id;
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('intakes', 'admit_now_deadline_replace', o.id::text,
              jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'method', 'row_verified', 'table', 'catalogue.course_intakes',
                                 'row_id', o.id, 'field', 'application_deadline', 'write', 'replace', 'provider_id', u.provider_id, 'course_id', c.course_id,
                                 'batch', p_batch, 'reader_job_id', p_job, 'quote', c.quote,
                                 'before', jsonb_build_object('application_deadline', o.application_deadline),
                                 'after', jsonb_build_object('application_deadline', v_new),
                                 'intake', jsonb_build_object('intake_year', o.intake_year, 'start_date', o.start_date, 'intake_label', o.intake_label),
                                 'evidence', jsonb_build_object('id', e.id, 'sha256', c.sha256, 'url', e.source_url, 'storage_path', e.storage_path),
                                 'reversible', true, 'reverse', jsonb_build_object('application_deadline', o.application_deadline),
                                 'decision', 'MANDATE-ONDEMAND-V743 §3.5 (Platform Admin overwrite rule, 20 Dec 2026 13:19 and 14:56): a closing date proved from the course''s own stored page replaces a different one'),
              u.actor)
      returning id into v_event;
      v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1)); v_receipts := v_receipts + 1; v_pub := v_pub || c.course_id;
    end loop;
    perform security.mdg_governed_end_v1(v_fence, 'admit_now_deadline');
    if cardinality(v_pub) > 0 then perform security.gdam_publish_v1(array(select distinct x from unnest(v_pub) x), 'courses', 'intakes'); end if;
  end if;
  v := jsonb_set(v, '{read}', to_jsonb(v_examined));
  return jsonb_build_object('counts', v, 'examined', v_examined, 'receipts', v_receipts);
end $f$;
comment on function security.admit_now_deadline_count_v1(uuid, uuid, uuid) is
  'CF-247 s2092: Admit now counts one governed closing-date batch (filled, unchanged, failed, held by reason) and replaces a verified different closing date within the chosen courses, unless locked, with a receipt keeping the old value.';
revoke all on function security.admit_now_deadline_count_v1(uuid, uuid, uuid) from public, anon, authenticated;

-- one step of the deadline field: the next governed batch of the current job of the unit's fresh read
create or replace function security.admit_now_deadline_v1(p_unit uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2092 AdmitNow-Field-Deadline: state 'more' (call again), 'waiting' (the writer is busy) or 'done'. Jobs come from the unit's fresh read
-- cycle, in order; a job is finished when the governed writer has no row left for it. Held counts for a whole job are its courses read.
declare u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); v_cycle uuid; v_jobs uuid[]; v_i int; v_job uuid; v_year int; v_src text;
        b jsonb; v_tries int; v_courses int; r jsonb; v_next jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if pg_input_is_valid(u.detail->>'read_cycle', 'uuid') then v_cycle := (u.detail->>'read_cycle')::uuid; end if;
  v_jobs := array(select j.job::uuid from pipeline.mdg_cycles y cross join lateral jsonb_array_elements_text(coalesce(y.jobs, '[]'::jsonb)) with ordinality j(job, n)
                   where y.id = v_cycle and pg_input_is_valid(j.job, 'uuid') order by j.n);
  v_i := coalesce((u.detail->>'deadline_job')::int, 1);
  if coalesce(cardinality(v_jobs), 0) = 0 then
    return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'NOT_READ', greatest(coalesce(u.courses, 0), 1)), 'examined', 0);
  end if;
  if v_i > cardinality(v_jobs) then return jsonb_build_object('state', 'done', 'counts', v, 'examined', 0); end if;
  v_job := v_jobs[v_i]; v_year := security.d74_reporting_year_v1();
  v_next := jsonb_build_object('deadline_job', v_i + 1, 'deadline_busy', 0);
  select count(distinct g.course_id) into v_courses
    from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
   where x.job_id = v_job and x.status = 'ok' and (u.course_ids is null or g.course_id = any (u.course_ids));
  v_src := security.d74_proof_source_v1(u.provider_id, v_job, 'deadline', v_year);
  if v_src = 'no_readings' then return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next); end if;
  if v_src <> 'candidates' then
    -- compute in the container: a closing date is admitted only from the container's own read; D74's database proof is never the fallback
    if v_courses > 0 then v := security.admit_now_hold_v1(v, 'PROOF_NOT_FROM_CONTAINER: ' || upper(v_src), v_courses); end if;
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  b := security.d74_deadline_batch_v1(u.provider_id, v_job, v_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int);
  if b->>'state' = 'busy' and b->>'reason' is null then  -- the university's intake rows are being written by another writer
    v_tries := coalesce((u.detail->>'deadline_busy')::int, 0) + 1;
    if v_tries < security.pipeline_num_v1('admit_now.busy_retries', 10) then
      return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('deadline_busy', v_tries));
    end if;
    if v_courses > 0 then v := security.admit_now_hold_v1(v, 'BUSY', v_courses); end if;
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  if b->>'state' in ('busy', 'held') then  -- a write stop or an unqualified mapping: held with the writer's own reason
    if v_courses > 0 then v := security.admit_now_hold_v1(v, upper(coalesce(b->>'reason', b->>'state')), v_courses); end if;
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  if b->>'reason' = 'NO_STRUCTURED_DEADLINE_ROWS' or not pg_input_is_valid(b->>'batch', 'uuid') then
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  r := security.admit_now_deadline_count_v1(p_unit, (b->>'batch')::uuid, v_job);
  -- the same job again: the writer never takes a row it has already given a result for this job and year
  return r || jsonb_build_object('state', 'more', 'detail', jsonb_build_object('deadline_job', v_i, 'deadline_busy', 0, 'deadline_last_batch', b->>'batch'));
end $f$;
comment on function security.admit_now_deadline_v1(uuid) is
  'CF-247 s2092: one Admit now step of the deadline field: the next governed closing-date batch (security.d74_deadline_batch_v1) of the current job of the unit''s fresh read; container proofs only.';
revoke all on function security.admit_now_deadline_v1(uuid) from public, anon, authenticated;

-- after the basic steps: the next requested field step, or the end of the unit
create or replace function security.admit_now_next_field_v1(p_unit uuid)
returns text language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2092: fields that run after the basic steps, in this order (deadline is the first; later Track B fields join this list)
declare u pipeline.admit_now_units; v_steps text[] := array['deadline']; v_next text;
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
end $f$;
comment on function security.admit_now_next_field_v1(uuid) is 'CF-247 s2092: moves an Admit now unit to its next field step after the basic steps, or finishes it.';
revoke all on function security.admit_now_next_field_v1(uuid) from public, anon, authenticated;

create or replace function security.admit_now_field_chunk_v1(p_unit uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2092: one step of the unit's field step; a failed step is recorded, never undone, and the field moves on
declare u pipeline.admit_now_units; r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit and state = 'running' for update;
  if u.id is null or u.field_step is null then return jsonb_build_object('unit', p_unit, 'state', 'not_running'); end if;
  begin
    r := case u.field_step when 'deadline' then security.admit_now_deadline_v1(u.id) end;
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
         receipts = receipts + coalesce((r->>'examined')::int, 0), detail = detail || coalesce(r->'detail', '{}'::jsonb), chunks = chunks + 1,
         failed_chunks = failed_chunks + case when r ? 'chunk_failed' then 1 else 0 end, last_error = coalesce(r->>'error', last_error), next_check_at = null
   where id = u.id;
  if r->>'state' = 'done' then perform security.admit_now_next_field_v1(u.id); end if;
  return jsonb_build_object('unit', u.id, 'phase', u.field_step, 'state', r->>'state', 'result', r - 'detail');
end $f$;
comment on function security.admit_now_field_chunk_v1(uuid) is 'CF-247 s2092: one step of an Admit now unit''s field step (deadline), counted per field like the basic steps.';
revoke all on function security.admit_now_field_chunk_v1(uuid) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2092 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2092 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the request: "deadline" may be named; no fields keeps the three basic fields
select pg_temp.cf_edit_def('security.admit_now_enqueue_v1(jsonb,uuid,text)'::regprocedure, 'a5373ee7d543d46242acc265d5b8ed67',
  array[$o1$f #>> '{}' not in ('links', 'fees', 'intakes'))) then
    raise exception 'INVALID_INPUT: fields are links, fees and intakes' using errcode = '22023';$o1$,
        $o2$  v_fields := array(select f from unnest(array['links', 'fees', 'intakes']) with ordinality a(f, i)
                     where coalesce(jsonb_array_length(case when jsonb_typeof(p_request->'fields') = 'array' then p_request->'fields' end), 0) = 0
                        or p_request->'fields' ? f$o2$],
  array[$n1$f #>> '{}' not in ('links', 'fees', 'intakes', 'deadline'))) then
    raise exception 'INVALID_INPUT: fields are links, fees, intakes and deadline' using errcode = '22023';$n1$,
        $n2$  -- CF-247 s2092: deadline is named to be run; a request with no fields keeps the three basic fields
  v_fields := array(select f from unnest(array['links', 'fees', 'intakes', 'deadline']) with ordinality a(f, i)
                     where (coalesce(jsonb_array_length(case when jsonb_typeof(p_request->'fields') = 'array' then p_request->'fields' end), 0) = 0
                            and f = any (array['links', 'fees', 'intakes']))
                        or p_request->'fields' ? f$n2$]);

-- the fresh read runs for deadline too
select pg_temp.cf_edit_def('security.admit_now_phases_v1(text[])'::regprocedure, 'd5314fbf711ed3e5c6199fddb22a7088',
  array[$o1$(p = 'read' and (p_fields && array['fees', 'intakes']))$o1$],
  array[$n1$(p = 'read' and (p_fields && array['fees', 'intakes', 'deadline']))$n1$]);

-- the step: a unit in a field step runs it; the end of the basic steps moves to the next field step instead of finishing
select pg_temp.cf_edit_def('security.admit_now_chunk_v1(uuid,integer)'::regprocedure, 'b62601a5bcb5d063ac26201f71e32664',
  array[$o1$  v_phases := security.admit_now_phases_v1(u.fields);$o1$,
        $o2$    if v_next is null then perform security.admit_now_finish_v1(u.id); end if;$o2$,
        $o3$    perform security.admit_now_finish_v1(u.id);
    return jsonb_build_object('unit', u.id, 'state', 'finished');$o3$],
  array[$n1$  v_phases := security.admit_now_phases_v1(u.fields);
  -- CF-247 s2092: a field that runs after the basic steps (deadline)
  if u.phase is null and u.field_step is not null then return security.admit_now_field_chunk_v1(u.id); end if;$n1$,
        $n2$    if v_next is null then perform security.admit_now_next_field_v1(u.id); end if;$n2$,
        $n3$    if security.admit_now_next_field_v1(u.id) is not null then return jsonb_build_object('unit', u.id, 'phase', 'field_step'); end if;
    return jsonb_build_object('unit', u.id, 'state', 'finished');$n3$]);

-- the status names the field step while it runs
select pg_temp.cf_edit_def('public.admit_now_status_v1(uuid)'::regprocedure, 'ec7d0c4671acf52b0081d4006cf7469f',
  array[$o1$'state', u.state, 'phase', u.phase, 'joined', ru.joined,$o1$],
  array[$n1$'state', u.state, 'phase', coalesce(u.phase, u.field_step), 'joined', ru.joined,$n1$]);

-- read-back
do $rb$
begin
  if security.admit_now_phases_v1(array['deadline']) <> array['read'] or security.admit_now_phases_v1(array['links', 'deadline']) <> array['links', 'read']
     or security.admit_now_phases_v1(array['links', 'fees', 'intakes']) <> array['links', 'read', 'intakes'] then
    raise exception 's2092 read-back: the phases are not as designed'; end if;
  if strpos(pg_get_functiondef('security.admit_now_chunk_v1(uuid,integer)'::regprocedure), 'security.admit_now_next_field_v1(u.id)') = 0
     or strpos(pg_get_functiondef('security.admit_now_chunk_v1(uuid,integer)'::regprocedure), 'security.admit_now_field_chunk_v1(u.id)') = 0 then
    raise exception 's2092 read-back: the step does not run the field step'; end if;
  if strpos(pg_get_functiondef('security.admit_now_enqueue_v1(jsonb,uuid,text)'::regprocedure), $x$'intakes', 'deadline'))) then$x$) = 0 then
    raise exception 's2092 read-back: the request does not take deadline'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.busy_retries'
                   and label is not null and min_value is not null and max_value is not null and unit = 'tries' and used_by is not null) then
    raise exception 's2092 read-back: the setting admit_now.busy_retries is incomplete'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2092 read-back: build drift is not empty'; end if;
end $rb$;
