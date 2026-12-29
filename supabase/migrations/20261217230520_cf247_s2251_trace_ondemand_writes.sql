-- CF-247 s2251 Trace-OnDemandWrites: the record trace shows the writes the on-demand writers made (COORD-S1 releases 397 §2 and 424 §1, approved by
-- name under item 2; author lane S1-Build-2, release 428 §4; S1-Build numbers, merges and deploys). General engine change, read only: no screen
-- file, no frozen API, no setting, no job, no write, nothing deleted.
-- Read live on 29 Dec 2026: for a course whose two starts Admit now wrote on 28 December, the trace of field intakes shows three skipped reads of
-- October and November, "own page stored, not read" (19 December) and last verified 15 December.
--   (1) security.pim_field_receipts_v1(field, course, limit): the write receipts (contract pilot_write_v1) of the rows this course holds or held for
--       one field: starts, closing dates, fees, links, English, entry requirements and descriptions; newest first, with the writer, the time, the
--       stored copy, the value written, the row's status now and the write validator's latest answer. Found by the row's own id through
--       admin_control_events_pilot_row_idx. Reads only.
--   (2) security.pim_record_trace_v1, for each field:
--       - "writes": those receipts (new key);
--       - "attempts": each of them is also an entry of the existing list, in its existing shape (state filled, or withdrawn when the row is no longer
--         active or the receipt took it out; source is the writer's action; reason is the value and the validator's answer), newest first, within
--         the same limit pim.trace_recent_items. The screen's list, facts and layout are unchanged: it shows more true entries, not a new part;
--       - "state".freshness.last_verified_at: the newest write of a value still held, when that is later than the course's own date, and
--         last_verified_from says so. A write the validator calls invalid never counts;
--       - "absence": a finding classified before such a write is no longer shown as open; it is kept as "absence_overtaken" with the receipt's id and
--         time, and in history.resolved_absences. A finding on a field with no value held, or made after the write, stays as it is.
--       The diagnosis rules, the seven facts, Layer 4, the consumer reads and every other key are unchanged.
-- Replaces: security.pim_record_trace_v1 (md5 7bf052ba), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2251-trace-ondemand-writes-contract.spec.mjs; rolled-back database test supabase/tests/s2251_trace_ondemand_writes.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure)) is distinct from '7bf052ba5c394441a9cc7274a5463e95' then
    raise exception 's2251 pre-flight: security.pim_record_trace_v1 is not the live definition this change replaces'; end if;
end $pre$;

create or replace function security.pim_field_receipts_v1(p_field text, p_course uuid, p_limit integer default 5)
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- fixed: field register field to the catalogue rows that hold it (schema mapping, as in security.field_state_v1)
  with held as (
    select i.id::text row_id, i.status, p_field = 'deadline' only_deadline from catalogue.course_intakes i where p_field in ('intakes', 'deadline') and i.course_id = p_course
    union all
    select f.id::text, coalesce(f.status, 'active'), false from catalogue.course_fees f where p_field = 'provider_tuition' and f.course_id = p_course and f.fee_type ~ '^provider_current_'
    union all
    select l.id::text, coalesce(l.status, 'active'), false from catalogue.course_links l where p_field = 'official_url' and l.course_id = p_course and l.link_type = 'official_course'
    union all
    select e.id::text, coalesce(e.status, 'active'), false from catalogue.course_english_requirements e where p_field = 'english' and e.course_id = p_course
    union all
    select q.id::text, q.status, false from catalogue.course_entry_requirements q where p_field = 'academic_entry' and q.course_id = p_course
    union all
    select p_course::text, 'active', false where p_field in ('official_url', 'description')
  ), found as (
    select x.id, x.action, x.created_at, x.detail, h.status row_status, coalesce(x.detail->'evidence'->>'id', x.detail->>'evidence_id', x.detail->'after'->>'evidence_id',
             x.detail->'after'->'first_cycle_after'->>'evidence_id') evidence_id,
           case when jsonb_typeof(x.detail->'after'->'first_cycle_after') = 'object' then x.detail->'after'->'first_cycle_after'
                when jsonb_typeof(x.detail->'after') = 'object' then case when jsonb_typeof(x.detail->'value') = 'object' then x.detail->'value' else '{}'::jsonb end || (x.detail->'after')
                else jsonb_strip_nulls(jsonb_build_object('intake_year', x.detail->'year', 'month', x.detail->'month', 'intake_label', x.detail->'period')) end val
      from held h
      join pipeline.admin_control_events x on (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1') and x.detail->>'row_id' = h.row_id
     where case when h.only_deadline then x.detail->>'field' = 'application_deadline'
                when p_field = 'intakes' then x.detail->>'field' is distinct from 'application_deadline'
                when h.row_id = p_course::text then x.detail->>'field' = case p_field when 'official_url' then 'course_url' else p_field end
                else true end
     order by x.id desc limit greatest(p_limit, 1)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'receipt_id', f.id, 'at', f.created_at, 'action', f.action, 'write', f.detail->>'write', 'by', f.detail->>'by', 'row_id', f.detail->>'row_id', 'row_status', f.row_status,
           'took_out', coalesce(f.val->>'status', 'active') <> 'active', 'evidence_id', f.evidence_id, 'source_id', coalesce(f.detail->>'source_id', f.val->>'source_id'),
           'value', jsonb_strip_nulls(f.val - 'evidence_id' - 'source_id' - 'course_id' - 'intake_id' - 'fee_id' - 'link_id' - 'source_fee_key'),
           'validator', (select jsonb_build_object('state', o.state, 'reason', o.reason, 'at', o.validated_at) from pipeline.pilot_write_outcomes o
                          where o.receipt_event_id = f.id order by o.id desc limit 1)) order by f.id desc), '[]'::jsonb)
    from found f
$function$;
comment on function security.pim_field_receipts_v1(text, uuid, integer) is
  'CF-247 s2251: the write receipts of the rows a course holds or held for one registered field, newest first, for the record trace. Reads only.';
revoke all on function security.pim_field_receipts_v1(text, uuid, integer) from public, anon, authenticated, service_role;

do $s2251$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure);

  o := $o$  v_state jsonb; v_items jsonb; v_abs jsonb; v_l4 jsonb; v_out jsonb := '[]'::jsonb;$o$;
  n := $n$  v_state jsonb; v_items jsonb; v_abs jsonb; v_l4 jsonb; v_out jsonb := '[]'::jsonb;
  v_writes jsonb; v_new jsonb; v_over jsonb;  -- s2251: the on-demand write receipts, the newest one whose value is still held, the finding it overtook$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2251: declare not found once'; end if;
  d := replace(d, o, n);

  -- the receipts join the attempts
  o := $o$             order by i.updated_at desc limit v_recent) i;
    v_last := null;$o$;
  n := $n$             order by i.updated_at desc limit v_recent) i;
    -- s2251: the writes of this field, also as entries of the attempts list in its own shape
    v_writes := security.pim_field_receipts_v1(r.field, p_course, v_recent);
    select coalesce(jsonb_agg(q.item order by q.at desc, q.item->>'id' desc), '[]'::jsonb) into v_items from (
      select z.item, z.at from (
        select x item, (x->>'updated_at')::timestamptz at from jsonb_array_elements(v_items) x
        union all
        select jsonb_build_object('id', 'receipt:' || (w->>'receipt_id'), 'receipt_id', w->'receipt_id',
                 'state', case when (w->>'took_out')::boolean or w->>'row_status' <> 'active' then 'withdrawn' else 'filled' end, 'source', w->>'action', 'attempts', null,
                 'reason', left(concat_ws('; ', nullif(left((select string_agg(k.value, ', ' order by k.key) from jsonb_each_text(w->'value') k where k.key <> 'status'), 120), ''),
                                          'write receipt ' || (w->>'receipt_id'), 'validator: ' || coalesce(replace(w->'validator'->>'state', '_', ' '), 'not judged yet')), 240),
                 'model', null, 'cost_usd', null, 'evidence_id', w->'evidence_id', 'leased_until', null, 'updated_at', w->'at'), (w->>'at')::timestamptz
          from jsonb_array_elements(v_writes) w) z
       order by z.at desc, z.item->>'id' desc limit v_recent) q;
    select w into v_new from jsonb_array_elements(v_writes) w
     where w->>'row_status' = 'active' and not (w->>'took_out')::boolean and coalesce(w->'validator'->>'state', '') <> 'invalid'
     order by (w->>'receipt_id')::bigint desc limit 1;
    if v_new is not null and v_state->>'completeness' = 'verified'
       and (v_new->>'at')::timestamptz > coalesce((v_state->'freshness'->>'last_verified_at')::timestamptz, '-infinity') then
      v_state := jsonb_set(v_state, '{freshness}', case when jsonb_typeof(v_state->'freshness') = 'object' then v_state->'freshness' else '{}'::jsonb end
                                                   || jsonb_build_object('last_verified_at', v_new->'at', 'last_verified_from', 'write receipt ' || (v_new->>'receipt_id')));
    end if;
    v_last := null;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2251: attempts not found once'; end if;
  d := replace(d, o, n);

  -- a finding made before a write of a value still held is overtaken, not open
  o := $o$     order by a.classified_at desc limit 1;
    select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'field_code', l.field_code,$o$;
  n := $n$     order by a.classified_at desc limit 1;
    v_over := null;
    if v_abs is not null and v_new is not null and v_state->>'completeness' = 'verified' and (v_abs->>'classified_at')::timestamptz < (v_new->>'at')::timestamptz then
      v_over := v_abs || jsonb_build_object('resolved_at', v_new->'at', 'overtaken_by_receipt', v_new->'receipt_id'); v_abs := null;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'field_code', l.field_code,$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2251: absence not found once'; end if;
  d := replace(d, o, n);

  o := $o$      into v_hist;
$o$;
  n := $n$      into v_hist;
    if v_over is not null then
      v_hist := jsonb_set(v_hist, '{resolved_absences}', jsonb_build_array(jsonb_build_object('absence_class', v_over->'absence_class', 'reason', left(v_over->>'reason', 160),
                  'classified_at', v_over->'classified_at', 'resolved_at', v_over->'resolved_at', 'overtaken_by_receipt', v_over->'overtaken_by_receipt')) || (v_hist->'resolved_absences'));
    end if;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2251: history not found once'; end if;
  d := replace(d, o, n);

  o := $o$'state', v_state, 'attempts', v_items, 'absence', v_abs,$o$;
  n := $n$'state', v_state, 'attempts', v_items, 'writes', v_writes, 'absence_overtaken', v_over, 'absence', v_abs,$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2251: output not found once'; end if;
  d := replace(d, o, n);
  execute d;
end $s2251$;

do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure and p.provolatile = 's' and p.prosecdef
                   and p.prosrc like '%security.pim_field_receipts_v1(r.field, p_course, v_recent)%') then
    raise exception 's2251 read-back: the trace does not read the receipts'; end if;
  if has_function_privilege('anon', 'security.pim_field_receipts_v1(text,uuid,integer)', 'execute') then raise exception 's2251 read-back: anon can run the new read'; end if;
end $post$;
