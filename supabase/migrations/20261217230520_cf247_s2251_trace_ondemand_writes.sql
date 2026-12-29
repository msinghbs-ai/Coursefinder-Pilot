-- CF-247 s2251 Trace-OnDemandWrites: the record trace of a course reads the write receipts of the rows it holds (COORD-S1 releases 397 §2 and 424 §1,
-- approved by name under item 2; author lane S1-Build-2, release 428 §4; S1-Build numbers, merges and deploys). General engine change: no screen,
-- no frozen API, no setting, no job, no admission, nothing deleted.
-- Read live on 29 Dec 2026: a course whose starts were written by Admit now on 28 December still shows "own page stored, not read" (19 December) and
-- last verified 15 December, because security.pim_record_trace_v1 reads the enrichment attempts, the absence findings and the course's own
-- last_verified_at, and no write receipt.
--   (1) security.pim_field_writes_v1 (new, reads only): the pilot_write_v1 receipts of the rows that keep one field of one course: starts, closing
--       dates, tuition, official link, English, academic entry, description, duration and delivery. A receipt stands when it is the newest of a
--       held row, did not take the value down, and names the row's own evidence (or, for a value kept on a column, that value). Each receipt
--       carries the validator's latest answer as it is; a receipt the validator found invalid never counts.
--   (2) security.pim_record_trace_v1, for a held value only:
--       - each of the newest receipts (pim.trace_recent_items) is one more line among the field's attempts, with the value written (state written, taken_down or no_longer_held), newest first, with its evidence;
--       - last_verified_at is the oldest of the held rows' newest receipts when every held row has one that stands and that is later than the
--         course's own date; last_verified_by then says write_receipt. One row without a receipt leaves the date as it was (read live: that is 363
--         of the 577 courses with a start written in the last 10 days whose newest receipt is later than their own date);
--       - an absence finding made before the value was written is no longer given as the reason: it moves to absence_superseded with the date
--         of the write. The finding's row is not changed.
--       No line says "filled": the screen reads that word as a recovery gain, and a replaced or proved-again value is not one.
--       The diagnosis class, cause, recovery cause and permitted actions are decided exactly as before.
--   Screens: Course catalogue > a course > "Field processing status and diagnosis" (src/RecordTrace.jsx) shows the same rows in the same places; its
--   attempts list holds the write lines. No screen file changes and no layout moves.
-- Replaces: security.pim_record_trace_v1 (md5 7bf052ba), by exact replacements, each found once in the live definition.
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2251-trace-ondemand-writes-contract.spec.mjs; rolled-back database test supabase/tests/s2251_trace_ondemand_writes.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure)) is distinct from '7bf052ba5c394441a9cc7274a5463e95' then
    raise exception 's2251 pre-flight: security.pim_record_trace_v1 is not the live definition this change replaces'; end if;
  perform set_config('s2251.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2251.validator_md5', security.pilot_write_validator_md5_v1(), true);
end $pre$;

-- (1) the write receipts of one field of one course
create or replace function security.pim_field_writes_v1(p_course uuid, p_field text, p_recent integer)
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2251. The write receipts (contract pilot_write_v1) of the rows that hold one field of one course. Reads only.
  -- fixed: field register field to the table and rows that keep its value (schema mapping, as in security.field_state_v1)
  with kept as (
    select i.id::text row_id, 'catalogue.course_intakes' tbl, i.evidence_id::text ev, null::text val, i.status = 'active' held
      from catalogue.course_intakes i where i.course_id = p_course and p_field = 'intakes'
    union all
    select i.id::text, 'catalogue.course_intakes', null, i.application_deadline::text, i.status = 'active' and i.application_deadline is not null
      from catalogue.course_intakes i where i.course_id = p_course and p_field = 'deadline'
    union all
    select f.id::text, 'catalogue.course_fees', f.evidence_id::text, null, coalesce(f.status, 'active') = 'active'
      from catalogue.course_fees f where f.course_id = p_course
       and ((p_field = 'provider_tuition' and f.fee_type ~ '^provider_current_')
         or (p_field = 'registered_tuition' and f.fee_type = 'tuition' and f.basis = 'registered_total_course'))
    union all
    select l.id::text, 'catalogue.course_links', l.evidence_id::text, null, coalesce(l.status, 'active') = 'active'
      from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and p_field = 'official_url'
    union all
    select e.id::text, 'catalogue.course_english_requirements', e.evidence_id::text, null, coalesce(e.status, 'active') = 'active'
      from catalogue.course_english_requirements e where e.course_id = p_course and p_field = 'english'
    union all
    select q.id::text, 'catalogue.course_entry_requirements', q.evidence_id::text, null, q.status = 'active'
      from catalogue.course_entry_requirements q where q.course_id = p_course and p_field = 'academic_entry'
    union all
    select c.id::text, 'catalogue.courses', null, v.val, v.val is not null
      from catalogue.courses c cross join lateral (select nullif(btrim(coalesce(case p_field
             when 'description' then c.description when 'duration' then c.duration_value::text when 'delivery' then c.delivery_mode end, '')), '') val) v
     where c.id = p_course and p_field in ('description', 'duration', 'delivery')
    union all  -- the course's own address: its receipts are listed; the held official link is the course_links row
    select c.id::text, 'catalogue.courses', null, null, false from catalogue.courses c where c.id = p_course and p_field = 'official_url'
  ), wrote as (
    select k.row_id, k.tbl, k.held, e.id, e.action, e.created_at, e.detail->>'write' wr, e.detail->>'by' wrote_by, e.detail->>'reader_job_id' job, x.ev, x.shown,
           row_number() over (partition by k.row_id order by e.id desc) n,
           k.held and coalesce(e.detail->>'write', '') not in ('withdraw', 'reverse')  -- fixed: the receipt contract's own words for a value taken down
             and case when k.val is not null then case p_field when 'duration' then case when pg_input_is_valid(x.new_val, 'numeric') then x.new_val::numeric = k.val::numeric end else btrim(x.new_val) = k.val end
                      else x.ev is not null and x.ev = k.ev end stands
      from kept k
      join pipeline.admin_control_events e on (e.detail->>'row_id') = k.row_id
       and ((e.detail->>'contract') = 'pilot_write_v1' or e.action = 'pilot_write_v1')
       and k.tbl = any (string_to_array(e.detail->>'table', '+'))
     cross join lateral (select
             case when jsonb_typeof(e.detail->'after') = 'object' then e.detail->'after' else '{}'::jsonb end aft,
             case when p_field = 'official_url' then case when k.tbl = 'catalogue.courses' then 'course_url' end
                  else case p_field when 'deadline' then 'application_deadline' when 'description' then 'description' when 'duration' then 'duration_value'
                                    when 'delivery' then 'delivery_mode' end end col) a
     cross join lateral (select coalesce(e.detail->'evidence'->>'id', e.detail->>'evidence_id', a.aft->>'evidence_id', a.aft->'first_cycle_after'->>'evidence_id') ev,
                                case when a.col is not null then a.aft->>a.col end new_val,
                                -- what was written, without its ids; a start proved again or written as a month keeps its values beside "after"
                                jsonb_strip_nulls(case when jsonb_typeof(a.aft->'first_cycle_after') = 'object' then a.aft->'first_cycle_after' when a.aft <> '{}'::jsonb then case when jsonb_typeof(e.detail->'value') = 'object' then e.detail->'value' else '{}'::jsonb end || a.aft
                                  else jsonb_build_object('intake_year', e.detail->'year', 'month', e.detail->'month', 'intake_label', e.detail->'period') end)
                                  - 'evidence_id' - 'source_id' - 'course_id' - 'intake_id' - 'fee_id' - 'link_id' - 'id' - 'source_fee_key' - 'status' shown) x
     where case when a.col is not null then a.aft ? a.col when p_field = 'intakes' then e.detail->>'field' is distinct from 'application_deadline' else true end
  ), judged as (
    select w.*, o.state outcome, o.reason outcome_reason
      from wrote w left join lateral (select p.state, p.reason from pipeline.pilot_write_outcomes p where p.receipt_event_id = w.id order by p.id desc limit 1) o on true
  ), newest as (  -- the newest receipt of each held row, when it stands and the validator has not found it wrong
    select k.row_id, (select j.created_at from judged j where j.row_id = k.row_id and j.n = 1 and j.stands and j.outcome is distinct from 'invalid') at
      from kept k where k.held
  )
  select jsonb_build_object(
    'held_rows', (select count(*) from newest),
    'held_rows_with_receipt', (select count(*) from newest where at is not null),
    'last_written_at', (select max(at) from newest),
    'every_row_written_since', (select case when count(*) > 0 and count(*) = count(at) then min(at) end from newest),
    'receipts', coalesce((select jsonb_agg(jsonb_build_object('receipt_id', r.id, 'at', r.created_at, 'action', r.action, 'write', r.wr, 'by', r.wrote_by, 'table', r.tbl, 'row_id', r.row_id,
                                   'evidence_id', r.ev, 'reader_job_id', r.job, 'value', r.shown, 'held', r.held, 'stands', coalesce(r.n = 1 and r.stands, false),
                                   'outcome', r.outcome, 'outcome_reason', r.outcome_reason) order by r.id desc)
                            from (select * from judged order by id desc limit greatest(coalesce(p_recent, 0), 0)) r), '[]'::jsonb))
$function$;
comment on function security.pim_field_writes_v1(uuid, text, integer) is
  'CF-247 s2251: the write receipts of the rows that keep one field of one course, whether each stands, and the validator''s latest answer. Reads only.';
revoke all on function security.pim_field_writes_v1(uuid, text, integer) from public, anon, authenticated, service_role;

-- (2) the record trace
do $s2251$
declare d text := pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure); r record;
begin
  for r in select * from (values
    ('declare', $o$  v_state jsonb; v_items jsonb; v_abs jsonb; v_l4 jsonb;$o$,
                $n$  v_wr jsonb; v_abs_old jsonb;  -- s2251
  v_state jsonb; v_items jsonb; v_abs jsonb; v_l4 jsonb;$n$),
    ('receipts', $o$     order by a.classified_at desc limit 1;
    select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'field_code', l.field_code,$o$,
                 $n$     order by a.classified_at desc limit 1;
    -- s2251: the write receipts of the rows that keep this field, beside the attempts; the finding a later write answered; the date of the last check
    v_wr := security.pim_field_writes_v1(p_course, r.field, v_recent); v_abs_old := null;
    if jsonb_array_length(v_wr->'receipts') > 0 then
      select jsonb_agg(z.j order by z.at desc nulls last) into v_items from (
        select x.j, (x.j->>'updated_at')::timestamptz at from jsonb_array_elements(v_items) x(j)
        union all
        select jsonb_build_object('id', 'receipt:' || (w.j->>'receipt_id'), 'state', case when w.j->>'write' in ('withdraw', 'reverse') then 'taken_down' when (w.j->>'held')::boolean or w.j->>'table' = 'catalogue.courses' then 'written' else 'no_longer_held' end,
                 'source', w.j->>'action', 'attempts', null, 'model', null, 'cost_usd', null, 'leased_until', null, 'evidence_id', w.j->>'evidence_id', 'updated_at', w.j->>'at',
                 'receipt_id', w.j->'receipt_id', 'stands', w.j->'stands',
                 'reason', concat_ws('; ', nullif(left((select string_agg(k.value, ', ' order by k.key) from jsonb_each_text(w.j->'value') k), 120), ''),
                             'write receipt ' || (w.j->>'receipt_id') || coalesce(' by ' || (w.j->>'by'), ''),
                             'validator: ' || coalesce(replace(w.j->>'outcome', '_', ' ') || coalesce(' (' || replace(w.j->>'outcome_reason', '_', ' ') || ')', ''), 'not judged yet'))),
               (w.j->>'at')::timestamptz
          from jsonb_array_elements(v_wr->'receipts') w(j)) z;
    end if;
    if v_state->>'completeness' = 'verified' then
      if (v_wr->>'every_row_written_since')::timestamptz > coalesce((v_state->'freshness'->>'last_verified_at')::timestamptz, '-infinity'::timestamptz) then
        v_state := jsonb_set(v_state, '{freshness}', (v_state->'freshness') || jsonb_build_object('last_verified_at', v_wr->'every_row_written_since', 'last_verified_by', 'write_receipt'));
      end if;
      if v_abs is not null and (v_abs->>'classified_at')::timestamptz < (v_wr->>'last_written_at')::timestamptz then
        v_abs_old := v_abs || jsonb_build_object('superseded_at', v_wr->'last_written_at'); v_abs := null;
      end if;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'field_code', l.field_code,$n$),
    ('output', $o$'state', v_state, 'attempts', v_items, 'absence', v_abs, 'layer4', v_l4,$o$,
               $n$'state', v_state, 'attempts', v_items, 'writes', v_wr, 'absence', v_abs, 'absence_superseded', v_abs_old, 'layer4', v_l4,$n$)) v(step, o, n) loop
    if (length(d) - length(replace(d, r.o, ''))) / length(r.o) <> 1 then raise exception 's2251: % not found once', r.step; end if;
    d := replace(d, r.o, r.n);
  end loop;
  execute d;
end $s2251$;

do $post$
declare d text := pg_get_functiondef('security.pim_record_trace_v1(uuid,text,boolean)'::regprocedure);
begin
  if d not like '%security.pim_field_writes_v1(p_course, r.field, v_recent)%' or d not like '%''absence_superseded'', v_abs_old%' then
    raise exception 's2251 read-back: the trace does not read the receipts'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2251.build_key') then raise exception 's2251 read-back: the D74 build key moved'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2251.validator_md5') then raise exception 's2251 read-back: the validator moved'; end if;
  if has_function_privilege('anon', 'security.pim_field_writes_v1(uuid,text,integer)', 'execute')
     or has_function_privilege('authenticated', 'security.pim_field_writes_v1(uuid,text,integer)', 'execute') then
    raise exception 's2251 read-back: the new read is open to a public role'; end if;
end $post$;
