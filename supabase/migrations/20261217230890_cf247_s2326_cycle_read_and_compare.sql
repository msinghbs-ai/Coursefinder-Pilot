-- CF-247 s2326 Cycle-UpdateAllFields, steps 4 (read) and 5 (compare) (UPDATE-CYCLE-V743.md section 5 piece 4; COORD-S1 releases 520 section 1 and 522 section 3; author lane S1-Build-3; S1-Build
-- numbers, merges and deploys). Database only. Generic engine: no university, country, course, phrase or value is written here.
--   Steps 1 to 3 say what is due. This part takes one university's due lines and runs them through Admit now, the one engine that reads and writes; it adds no reader and no writer.
--   (1) security.cycle_update_start_v1(university, due lines, actor, reason): one line is {"course": id, "fields": [...], "reason": why} or {"award": id, "reason": why} or {"fields": ["aer"], "reason": why}
--       (entry marks are the university's). The live value of each due field is kept first, then the Admit now units are made: one for the fields that share a reading, and English and entry
--       wording apart, because a course with a live value goes to the replace routes (s2321) and one without to the first-fill writers. Awards run at once: the next round, then the closed ones off
--       (s2325). A university with an open unit answers BUSY and starts nothing.
--   (2) when a unit ends, security.cycle_compare_v1 compares each due field with the value kept and stores one outcome: SAME, CHANGED, NEW_YEAR, FIRST, LOST, GONE or HELD, with the writer's own reason
--       and the receipts. A held course keeps a reason of its own: in an update cycle unit the link and start steps take one course at a time and their answer is kept for that course; a closing date's
--       reason is the writer's own row for the course. A course with none says so; the step's totals are never given as a course's reason (COORD-S1 release 539 section 1).
--   (3) the outcomes are rows of pipeline.cycle_outcomes, one for each due field of a run.
--   Steps 1 to 3 (s2327, S1-Build-2) hand their changed lines to (1) by security.cycle_hand_over_v1 and keep the run id on each line (pipeline.cycle_due_lines.update_run_id).
--   Ships off: setting cycle.update_on is 0, and only that hand-over calls (1).
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job or schedule, no rule row. No temporary objects. Nothing is written by this file but the setting's row. Spend: none.
-- Replaces: security.admit_now_field_chunk_v1 (md5 a54b2be0), security.admit_now_finish_v1 (4cfa7a36), security.admit_now_english_step_v1 (c83a3b18) and security.admit_now_chunk_v1 (c4aea01f), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2326-cycle-read-and-compare-contract.spec.mjs; rolled-back database tests supabase/tests/s2326_cycle_read_and_compare.sql and s2326_cycle_read_and_compare_english.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_field_chunk_v1(uuid)', 'a54b2be024aea64181922e9dd01597b2'),
      ('security.admit_now_finish_v1(uuid)', '4cfa7a36bacec2a3cbfa0d187a1adbd3'),
      ('security.admit_now_english_step_v1(uuid)', 'c83a3b182bdbd15d4b33de6901d4fc1f'),
      ('security.admit_now_chunk_v1(uuid,integer)', 'c4aea01f067e8a4b10c24378f8d628ef')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2326 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])') is null or to_regprocedure('security.scholarship_next_round_v1(uuid[],text,boolean)') is null then raise exception 's2326 pre-flight: s2321 and s2325 are not live yet'; end if;
  if to_regclass('pipeline.cycle_outcomes') is not null then raise exception 's2326 pre-flight: the outcomes already exist'; end if;
  perform set_config('s2326.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'cycle.update_on', 'Update cycle: on', '1: the due values of a university can be read again and compared with what is live, and a changed one replaced. 0: the update cycle starts nothing.', 'number', '0'::jsonb, 0, 1, 'switch', 3997,
        'CF-247 s2326 Cycle-UpdateAllFields (COORD-S1 release 522 section 3): ships off', 'Governance', 'security.cycle_update_start_v1 (s2326)', now())
on conflict (toolset_key, key) do nothing;

create table pipeline.cycle_outcomes (
  id bigint generated always as identity primary key,
  run_id uuid not null,
  unit_id uuid references pipeline.admit_now_units (id),
  provider_id uuid not null,
  entity text not null check (entity in ('course', 'award', 'university')),
  entity_id uuid not null,
  field text not null,
  due_reason text not null,
  before jsonb,
  after jsonb,
  outcome text check (outcome in ('SAME', 'CHANGED', 'NEW_YEAR', 'FIRST', 'LOST', 'GONE', 'HELD')),
  why text,
  receipts jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  unique (run_id, entity, entity_id, field)
);
create index cycle_outcomes_unit on pipeline.cycle_outcomes (unit_id) where outcome is null;
create index cycle_outcomes_entity on pipeline.cycle_outcomes (entity_id, field, created_at desc);
alter table pipeline.cycle_outcomes enable row level security;
revoke all on pipeline.cycle_outcomes from public, anon, authenticated;
comment on table pipeline.cycle_outcomes is 'CF-247 s2326: the update cycle''s one outcome for each due field of a run: the live value before and after, SAME, CHANGED, NEW_YEAR, FIRST, LOST (something live went and nothing came in its place), GONE (the page prints nothing now; the live value stays) or HELD with its reason, and the receipts. run_id is the update_run_id of the due lines (pipeline.cycle_due_lines, s2327).';

create function security.cycle_live_value_v1(p_entity text, p_id uuid, p_field text)
returns jsonb
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2326: what is live now for one field, only what a student sees of it (no ids, evidence or times); null when nothing is live
  select case p_field
    when 'links' then (select jsonb_agg(l.url order by l.url) from catalogue.course_links l where l.course_id = p_id and l.link_type = 'official_course' and l.status = 'active')
    when 'fees' then (select jsonb_agg(distinct jsonb_build_object('year', f.fee_year, 'amount', f.amount, 'currency', btrim(f.currency_code::text), 'basis', f.basis))
                        from catalogue.course_fees f where f.course_id = p_id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international')
    when 'intakes' then (select jsonb_agg(distinct jsonb_build_object('year', i.intake_year, 'label', i.intake_label, 'start', i.start_date, 'campus', i.campus_id)) from catalogue.course_intakes i where i.course_id = p_id and i.status = 'active')
    when 'deadline' then (select jsonb_agg(distinct jsonb_build_object('year', i.intake_year, 'label', i.intake_label, 'start', i.start_date, 'closes', i.application_deadline)) from catalogue.course_intakes i
                           where i.course_id = p_id and i.status = 'active' and i.application_deadline is not null)
    when 'english' then (select jsonb_agg(jsonb_build_object('test', t.code, 'overall', q.overall_score, 'parts', q.component_scores) order by t.code) from catalogue.course_english_requirements q
                           join ref.english_tests t on t.id = q.english_test_id where q.course_id = p_id and q.status = 'active')
    when 'entry_wording' then (select jsonb_agg(q.description order by q.description) from catalogue.course_entry_requirements q where q.course_id = p_id and q.status = 'active' and q.country_id is null
                                 and security.entry_audience_meets_v1(q.audience, 'international') and q.provenance->>'contract' is distinct from 's2255')
    when 'description' then (select to_jsonb(nullif(btrim(coalesce(c.description, '')), '')) from catalogue.courses c where c.id = p_id)
    when 'aer' then (select jsonb_build_object('rows', count(*), 'digest', md5(string_agg(k.v, '|' order by k.v))) from catalogue.provider_entry_matrix m
                       cross join lateral (select concat_ws('~', m.country_code, m.qualification_name, m.course_label, m.benchmark_band, m.level_label, m.audience, m.min_grade, m.min_value, m.grade_scale, m.conditions, m.intake_year) v) k
                      where m.provider_id = p_id and m.status = 'active' having count(*) > 0)
    when 'award' then (select jsonb_build_object('shown', s.publication_status = 'published', 'opens', s.application_open_date, 'closes', s.application_close_date) from scholarship.scholarships s where s.id = p_id) end
$function$;
comment on function security.cycle_live_value_v1(text, uuid, text) is 'CF-247 s2326: the live value of one field as a student sees it, for the update cycle''s comparison; null when nothing is live.';

-- (1)
create function security.cycle_update_start_v1(p_provider uuid, p_due jsonb, p_actor uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2326: takes one university's due lines, keeps the live value of each due field, and makes the Admit now units that read and write them
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.batch_courses', 200)::integer);  -- fixed: room for the reason in the receipts
  v_run uuid := gen_random_uuid(); v_known text[] := string_to_array('links fees intakes deadline description english entry_wording aer', ' '); g record; r jsonb; v_unit uuid; v_units jsonb := '[]'::jsonb; v_refused jsonb; v_awards uuid[]; x jsonb; v_out jsonb; v_n integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('cycle.update_on', 0) < 1 then raise exception 'OFF: cycle.update_on is 0; the update cycle starts nothing' using errcode = '22023'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if jsonb_typeof(p_due) is distinct from 'array' or jsonb_array_length(p_due) = 0 then raise exception 'INVALID_INPUT: the due lines are a list' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active') then raise exception 'INVALID_INPUT: not an active university' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cycle_update:' || p_provider::text, 0));
  if exists (select 1 from pipeline.admit_now_units u where u.provider_id = p_provider and u.state in ('queued', 'running')) then return jsonb_build_object('started', false, 'why', 'BUSY'); end if;

  -- one row a due field, each with its live value; a line that cannot be taken is refused by name
  insert into pipeline.cycle_outcomes (run_id, provider_id, entity, entity_id, field, due_reason, before)
  select v_run, p_provider, z.entity, z.id, z.field, max(z.why), security.cycle_live_value_v1(z.entity, z.id, z.field)
    from (select 'course' entity, c.id, f.value field, coalesce(nullif(d.value->>'reason', ''), 'DUE') why from jsonb_array_elements(p_due) d
            join catalogue.courses c on c.id::text = d.value->>'course' and c.provider_id = p_provider and c.lifecycle_status = 'active'
            cross join lateral jsonb_array_elements_text(case when jsonb_typeof(d.value->'fields') = 'array' then d.value->'fields' else '[]'::jsonb end) f where f.value = any (v_known) and f.value <> 'aer'
          union all
          select 'award', s.id, 'award', coalesce(nullif(d.value->>'reason', ''), 'DUE') from jsonb_array_elements(p_due) d join scholarship.scholarships s on s.id::text = d.value->>'award' and s.provider_id = p_provider and s.lifecycle_status = 'active'
          union all
          select 'university', p_provider, 'aer', coalesce(nullif(d.value->>'reason', ''), 'DUE') from jsonb_array_elements(p_due) d where jsonb_typeof(d.value->'fields') = 'array' and d.value->'fields' ? 'aer') z
   group by z.entity, z.id, z.field;
  get diagnostics v_n = row_count;
  select coalesce(jsonb_agg(d.value), '[]'::jsonb) into v_refused from jsonb_array_elements(p_due) d
   where not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and (o.entity_id::text in (d.value->>'course', d.value->>'award') or o.field = 'aer' and d.value->'fields' ? 'aer'))
      or exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(d.value->'fields') = 'array' then d.value->'fields' else '[]'::jsonb end) f where not f.value = any (v_known));
  if v_n = 0 then raise exception 'INVALID_INPUT: none of the due lines names an active course or award of this university and a known field: %', left(v_refused::text, 300) using errcode = '22023'; end if;  -- fixed: display width
  if (select count(distinct o.entity_id) from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity = 'course') > v_max then raise exception 'INVALID_INPUT: more than % courses in one start (admit_now.batch_courses)', v_max using errcode = '22023'; end if;

  -- the units. The fields that share a reading run together over all of their courses; English and entry wording run apart, by whether a value is live
  for g in
    select k.grp, array_agg(distinct o.field) fields, array_agg(distinct o.entity_id) filter (where o.entity = 'course') courses
      from pipeline.cycle_outcomes o cross join lateral (select case when o.field = 'english' or o.field = 'entry_wording' then o.field || case when o.before is null then ':first' else ':replace' end else 'shared' end grp) k
     where o.run_id = v_run and o.entity <> 'award' group by k.grp order by k.grp = 'shared' desc, k.grp
  loop
    if g.courses is null then r := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(p_provider), 'fields', to_jsonb(g.fields)), p_actor, 'cycle');  -- entry marks alone
    else r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(g.courses), 'fields', to_jsonb(g.fields)), p_actor, 'cycle'); end if;
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid and not ru.joined;
    if v_unit is null then raise exception 'cycle: the unit of % was not made: %', g.grp, left(r::text, 300); end if;  -- fixed: display width
    update pipeline.admit_now_units u set detail = u.detail || jsonb_build_object('cycle', jsonb_build_object('run', v_run, 'group', g.grp, 'replace', g.grp like '%:replace', 'reason', v_reason)) where u.id = v_unit;
    update pipeline.cycle_outcomes o set unit_id = v_unit where o.run_id = v_run and o.entity <> 'award' and o.field = any (g.fields) and (o.entity = 'university' or o.entity_id = any (g.courses));
    v_units := v_units || jsonb_build_object('unit', v_unit, 'group', g.grp, 'fields', to_jsonb(g.fields), 'courses', coalesce(cardinality(g.courses), 0));
  end loop;

  -- awards: the next round first, then the closed ones off
  v_awards := array(select o.entity_id from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity = 'award' order by o.entity_id);
  if cardinality(v_awards) > 0 then
    v_out := security.scholarship_next_round_v1(v_awards, 'update cycle (s2326): ' || v_reason, false);
    for x in select z.value from jsonb_array_elements(v_out->'rows') z loop
      update pipeline.cycle_outcomes o set why = x->>'outcome', receipts = coalesce((select jsonb_agg(q.value->'receipt_id') from jsonb_array_elements(x->'receipts') q), '[]'::jsonb) where o.run_id = v_run and o.entity = 'award' and o.entity_id::text = x->>'scholarship_id';
    end loop;
    v_awards := array(select o.entity_id from pipeline.cycle_outcomes o join scholarship.scholarships s on s.id = o.entity_id where o.run_id = v_run and o.entity = 'award' and s.publication_status = 'published'
                        and security.scholarship_closed_v1(s.application_close_date, s.application_close_precision) order by o.entity_id);
    if cardinality(v_awards) > 0 then
      v_out := security.scholarship_close_named_v1(v_awards, 'update cycle (s2326): ' || v_reason, false, 'update cycle run ' || v_run);
      for x in select z.value from jsonb_array_elements(v_out->'rows') z loop
        update pipeline.cycle_outcomes o set why = x->>'outcome', receipts = o.receipts || case when x ? 'receipt_id' then jsonb_build_array(x->'receipt_id') else '[]'::jsonb end where o.run_id = v_run and o.entity = 'award' and o.entity_id::text = x->>'scholarship_id';
      end loop;
    end if;
    update pipeline.cycle_outcomes o set after = v.now, decided_at = now(),
           outcome = case when v.now is distinct from o.before then 'CHANGED' when o.why in ('UNCHANGED', 'NOT_CLOSED', 'NOT_SHOWN') then 'SAME' when o.why = 'NO_NEXT_ROUND' and not (o.before->>'shown')::boolean then 'SAME' else 'HELD' end
      from (select e.entity_id, security.cycle_live_value_v1('award', e.entity_id, 'award') now from pipeline.cycle_outcomes e where e.run_id = v_run and e.entity = 'award') v
     where o.run_id = v_run and o.entity = 'award' and o.entity_id = v.entity_id;
  end if;
  return jsonb_build_object('started', true, 'run', v_run, 'due', v_n, 'units', v_units, 'refused', v_refused,
                            'awards', (select jsonb_object_agg(z.w, z.n) from (select o.outcome || ':' || coalesce(o.why, '') w, count(*) n from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity = 'award' group by 1) z));
end $function$;
comment on function security.cycle_update_start_v1(uuid, jsonb, uuid, text) is 'CF-247 s2326: starts the read and compare of one university''s due lines through Admit now; keeps the live values first; awards run at once; off while cycle.update_on is 0; service only.';

-- the step of a unit whose courses have a live English score or entry wording: the replace routes, a few courses a step; a missing reading is asked for once and waited for
create function security.cycle_replace_step_v1(p_unit uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  u pipeline.admit_now_units; v_f text; v jsonb := security.admit_now_zero_v1(); v_out jsonb; v_asked uuid[]; v_ids uuid[]; r jsonb; x jsonb; v_why text; v_new jsonb := '{}'::jsonb; v_receipts jsonb := '[]'::jsonb; v_tries integer;
  v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer); v_checks integer := greatest(1, security.pipeline_num_v1('admit_now.entry_read_checks', 10)::integer); v_reason text; v_open integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  v_f := u.field_step; v_out := coalesce(u.detail->(v_f || '_outcomes'), '{}'::jsonb); v_reason := 'update cycle (s2326), unit ' || u.id || ': ' || coalesce(u.detail #>> '{cycle,reason}', '');
  v_asked := array(select k.key::uuid from jsonb_each_text(v_out) k where k.value = 'READING_ASKED'); v_tries := coalesce((u.detail->>(v_f || '_checks'))::integer, 0);
  v_ids := array(select c from unnest(u.course_ids) c where not v_out ? c::text order by c limit v_max);
  if cardinality(v_ids) = 0 and cardinality(v_asked) > 0 then
    -- asked before: look without writing, so that nothing is asked twice; what has been read since is written below
    r := security.admit_now_entry_replace_v1(v_asked[1:v_max], v_reason, true); v_tries := v_tries + 1;
    v_ids := array(select (z.value->>'course_id')::uuid from jsonb_array_elements(r->'rows') z where z.value->>'outcome' <> 'NO_SIGNED_READING');
    if cardinality(v_ids) = 0 and v_tries < v_checks then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object(v_f || '_checks', v_tries)); end if;
    if cardinality(v_ids) = 0 then  -- the reader did not answer in time: held by that name
      for x in select z.value from jsonb_array_elements(r->'rows') z loop v_new := v_new || jsonb_build_object(x->>'course_id', 'NO_SIGNED_READING'); v := security.admit_now_hold_v1(v, 'NO_SIGNED_READING'); end loop;
    end if;
  end if;
  if cardinality(v_ids) > 0 then
    r := case v_f when 'english' then security.admit_now_english_replace_v1(v_ids, v_reason, false) when 'entry_wording' then security.admit_now_entry_replace_v1(v_ids, v_reason, false) end;
    if r is null then raise exception 'no replace route for field %', v_f; end if;
    for x in select z.value from jsonb_array_elements(r->'rows') z loop
      v_why := x->>'outcome'; v_new := v_new || jsonb_build_object(x->>'course_id', v_why);
      if v_why = 'REPLACED' then
        v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::integer + 1));
        v_receipts := v_receipts || case v_f when 'english' then coalesce((select jsonb_agg(q.y) from jsonb_array_elements(x->'receipts') z cross join lateral (values (z.value->'old_out'), (z.value->'new_in')) q(y)), '[]'::jsonb)
                                             else coalesce(x #> '{receipts,old_out}', '[]'::jsonb) || coalesce(jsonb_build_array(x #> '{receipts,new_in}'), '[]'::jsonb) end;
      elsif v_why = 'UNCHANGED' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::integer + 1));
      elsif v_why = 'WRITE_REFUSED' then v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::integer + 1));
      elsif v_why <> 'READING_ASKED' then v := security.admit_now_hold_v1(v, v_why); end if;
    end loop;
  end if;
  v_out := v_out || v_new; v := jsonb_set(v, '{read}', to_jsonb((select count(*) from jsonb_each_text(v_new) k where k.value <> 'READING_ASKED')));
  v_open := (select count(*) from unnest(u.course_ids) c where coalesce(v_out->>c::text, 'READING_ASKED') = 'READING_ASKED');
  return jsonb_build_object('state', case when v_open > 0 then 'more' else 'done' end, 'counts', v, 'receipts', jsonb_array_length(v_receipts), 'receipt_ids', v_receipts, 'examined', v->'read',
                            'detail', jsonb_build_object(v_f || '_outcomes', v_out, v_f || '_checks', v_tries));
end $function$;
comment on function security.cycle_replace_step_v1(uuid) is 'CF-247 s2326: one step of an update cycle unit whose courses have a live English score or entry wording: the replace routes of s2321, course by course, waiting for a missing reading; service only.';

-- the answer of a step that ran for one course or one university, in the step's own words: what it held, or that it failed, wrote or found nothing new; null when it said nothing
create function security.cycle_step_reason_v1(p_counts jsonb)
returns text
language sql immutable set search_path to ''
as $function$
  select nullif(concat_ws(', ', (select string_agg(h.key, ', ' order by h.key) from jsonb_each_text(case when jsonb_typeof(p_counts->'held') = 'object' then p_counts->'held' else '{}'::jsonb end) h where h.value <> '0'),
                          case when coalesce(p_counts->>'failed', '0') <> '0' then 'STEP_FAILED' || coalesce(': ' || left(p_counts->>'error', 200), '') end,  -- fixed: display width
                          case when coalesce(p_counts->>'filled', '0') <> '0' or coalesce(p_counts->>'replaced', '0') <> '0' then 'WRITTEN'
                               when coalesce(p_counts->>'unchanged', '0') <> '0' and coalesce(p_counts->>'failed', '0') = '0' and coalesce(p_counts->'held', '{}'::jsonb) = '{}'::jsonb then 'UNCHANGED' end), '')
$function$;
comment on function security.cycle_step_reason_v1(jsonb) is 'CF-247 s2326: the answer of an Admit now step that ran for one course or one university, in the step''s own words.';

-- (2)
create function security.cycle_compare_v1(p_unit uuid)
returns integer
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2326: one outcome for each due field of the unit, from the live value kept before, the live value now, and the writer's own reason
declare u pipeline.admit_now_units; o pipeline.cycle_outcomes; y pipeline.mdg_cycles; v_now jsonb; v_why text; v_receipts jsonb; v_outcome text; v_n integer := 0; v_rep text; v_gone boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if pg_input_is_valid(u.detail->>'read_cycle', 'uuid') then select * into y from pipeline.mdg_cycles where id = (u.detail->>'read_cycle')::uuid; end if;
  for o in select * from pipeline.cycle_outcomes c where c.unit_id = p_unit and c.outcome is null order by c.id loop
    v_now := security.cycle_live_value_v1(o.entity, o.entity_id, o.field); v_why := null; v_rep := null; v_gone := false;
    -- the writer's own word on this course: English and entry wording and description by course, fees and starts by course from the reading cycle's report
    v_why := u.detail #>> array[o.field || '_outcomes', o.entity_id::text];
    if o.field in ('fees', 'intakes') then
      select z.value->>'key' into v_rep from jsonb_array_elements(case when jsonb_typeof(y.report->o.field) = 'array' then y.report->o.field else '[]'::jsonb end) e
        cross join lateral jsonb_array_elements(case when jsonb_typeof(e.value->'outcomes') = 'array' then e.value->'outcomes' else '[]'::jsonb end) z
       where z.value->>'course_id' = o.entity_id::text order by (z.value->>'key' = 'admitted') desc, (z.value->>'key' like 'unchanged%') desc, z.value->>'key' limit 1;
      -- a reading that never started is true of every course of the unit
      if coalesce(u.detail->>'read_refused', '') <> '' then v_rep := 'READ_NOT_STARTED: ' || left(u.detail->>'read_refused', 200); end if;  -- fixed: display width
      v_why := case when v_rep = 'admitted' or v_rep like 'unchanged%' then v_rep else nullif(concat_ws(', ', v_rep, v_why), '') end;
    end if;
    -- a course whose stored copy the cycle found unchanged is not read again (the same test as admit_now_unit_project_v1)
    if v_rep is null and (v_why is null or o.before is not null) and o.field in ('fees', 'intakes') and pg_input_is_valid(y.bursts #>> array[o.field, 'burst_id'], 'uuid') and (
         select s.routed from pipeline.mdg_burst_cohort c join pipeline.source_check_outcomes s on s.entity_type = c.entity_type and s.entity_id = c.entity_id and s.domain = c.domain and s.scope_key = c.scope_key
                             and s.recorded_at >= y.started_at and s.recorded_at <= coalesce(y.admitted_at, now())
          where c.burst_id = (y.bursts #>> array[o.field, 'burst_id'])::uuid and c.entity_type = 'course' and c.entity_id = o.entity_id and c.domain = o.field order by s.id desc limit 1) = 'UNCHANGED_EVIDENCE' then v_why := 'unchanged:same_copy'; end if;
    -- links: the bound page's address is the live link
    if o.field = 'links' and v_now @> (select jsonb_build_array(btrim(coalesce(nullif(g.candidates->>'final_url', ''), g.url))) from pipeline.coverage_course_pages g where g.course_id = o.entity_id and g.status = 'bound' order by g.bound_at desc nulls last limit 1) then v_why := 'UNCHANGED'; end if;
    -- a closing date: the writer's own row for this course among the jobs of this reading
    if v_why is null and o.field = 'deadline' then
      select case d.reason when 'FIELD_ALREADY_FILLED' then 'UNCHANGED' when 'ADMITTED' then 'admitted' else d.reason end into v_why
        from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id
       where b.field = 'deadline' and b.provider_id = u.provider_id and d.course_id = o.entity_id and b.job_id::text in (select jsonb_array_elements_text(case when jsonb_typeof(y.jobs) = 'array' then y.jobs else '[]'::jsonb end))
       order by (d.reason = 'ADMITTED') desc, (d.reason = 'FIELD_ALREADY_FILLED') desc, b.created_at desc, d.reason limit 1;
    end if;
    -- no word on this course: was its page read at all?
    if v_why is null and o.field in ('fees', 'intakes', 'deadline') then
      v_why := case when coalesce(u.detail->>'read_refused', '') <> '' then 'READ_NOT_STARTED: ' || left(u.detail->>'read_refused', 200)  -- fixed: display width
                    when not exists (select 1 from pipeline.coverage_course_pages g join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.status = 'ok'
                                      where g.course_id = o.entity_id and g.status = 'bound' and r.job_id::text in (select jsonb_array_elements_text(case when jsonb_typeof(y.jobs) = 'array' then y.jobs else '[]'::jsonb end))) then 'NOT_READ'
                    else 'READ_BUT_NO_ROW_FOR_THIS_COURSE' end;
    end if;
    -- entry marks belong to the university: the step's answer is its answer
    if v_why is null and o.entity = 'university' then v_why := security.cycle_step_reason_v1(u.counts->o.field); end if;
    -- a page that was read well and prints nothing for the field
    v_gone := case o.field when 'english' then v_why in ('NOT_PRINTED', 'NO_ENGLISH_ON_PAGE') when 'entry_wording' then v_why in ('NO_ENTRY_CLAUSE', 'NO_START_HEADING')
                when 'fees' then exists (select 1 from pipeline.coverage_course_pages g join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
                                          where g.course_id = o.entity_id and g.status = 'bound' and r.job_id::text in (select jsonb_array_elements_text(case when jsonb_typeof(y.jobs) = 'array' then y.jobs else '[]'::jsonb end)) and jsonb_typeof(r.output->'fee') is distinct from 'object')
                else false end;
    v_outcome := case
      when v_now is distinct from o.before and o.before is null then 'FIRST'
      -- everything that was live still is, and what is new is of a later year
      when v_now is distinct from o.before and o.field in ('fees', 'intakes', 'deadline') and v_now @> o.before
           and (select min((z.value->>'year')::integer) from jsonb_array_elements(v_now) z where not o.before @> jsonb_build_array(z.value)) > (select max((z.value->>'year')::integer) from jsonb_array_elements(o.before) z) then 'NEW_YEAR'
      -- something that was live is gone and nothing new came: never counted as a change
      when v_now is distinct from o.before and (v_now is null or o.before @> v_now) then 'LOST'
      when v_now is distinct from o.before then 'CHANGED'
      when v_why = 'UNCHANGED' or v_why = 'admitted' or v_why like 'unchanged%' then 'SAME'
      when o.before is not null and v_gone then 'GONE'
      else 'HELD' end;
    -- the receipts of this unit's time for this course and field
    v_receipts := case when v_outcome in ('FIRST', 'NEW_YEAR', 'CHANGED', 'LOST') then coalesce((select jsonb_agg(e.id order by e.id) from pipeline.admin_control_events e
       where e.created_at >= coalesce(u.started_at, u.created_at) and (e.detail->>'course_id' = o.entity_id::text or e.target = o.entity_id::text)
         and e.area = any (case o.field when 'links' then string_to_array('course_links', ' ') when 'fees' then string_to_array('fees', ' ') when 'intakes' then string_to_array('intakes', ' ') when 'deadline' then string_to_array('intakes deadline deadlines', ' ')
                             when 'english' then string_to_array('english', ' ') when 'entry_wording' then string_to_array('entry', ' ') when 'description' then string_to_array('description descriptions courses', ' ') else '{}'::text[] end)),
       case when o.field = 'aer' then u.detail->'aer_receipt_ids' end, '[]'::jsonb) else '[]'::jsonb end;
    update pipeline.cycle_outcomes c set after = v_now, outcome = v_outcome, decided_at = now(), receipts = v_receipts,
           why = coalesce(v_why, case when v_outcome = 'LOST' then 'A_LIVE_VALUE_WENT_AND_NONE_CAME' when v_outcome = 'HELD' then case when coalesce(u.last_error, '') <> '' then 'STEP_FAILED: ' || left(u.last_error, 200) else 'NO_REASON_RECORDED_FOR_THIS_COURSE' end end)  -- fixed: display width
     where c.id = o.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
comment on function security.cycle_compare_v1(uuid) is 'CF-247 s2326: stores the one outcome of each due field of an ended update cycle unit; service only.';

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ('security.admit_now_field_chunk_v1(uuid)', $a$    r := case u.field_step when 'deadline' then$a$, $b$    r := case case when u.detail #>> '{cycle,replace}' = 'true' then 'cycle' else u.field_step end when 'cycle' then security.cycle_replace_step_v1(u.id)  -- CF-247 s2326: update cycle courses with a live value: the replace routes
                            when 'deadline' then$b$),
    ('security.admit_now_english_step_v1(uuid)', $a$'detail', jsonb_build_object('english_at', v_at + cardinality(v_ids)));$a$, $b$'detail', jsonb_build_object('english_at', v_at + cardinality(v_ids),
                              -- CF-247 s2326: each course's own outcome, as the entry_wording step keeps it
                              'english_outcomes', coalesce(u.detail->'english_outcomes', '{}'::jsonb) || coalesce((select jsonb_object_agg(k.id, k.why) from (select z.value->>'course_id' id, case when bool_or(z.value->>'outcome' = 'ADMITTED') then 'ADMITTED'
                                else (array_agg(z.value->>'outcome' order by (z.value->>'test' = 'IELTS') desc nulls last))[1] end why from jsonb_array_elements(r->'rows') z group by 1) k), '{}'::jsonb)));$b$),
    ('security.admit_now_finish_v1(uuid)', $a$   where id = p_unit and state = 'running';
$a$, $b$   where id = p_unit and state = 'running';
  -- CF-247 s2326: a unit of the update cycle: one outcome for each due field
  if exists (select 1 from pipeline.admit_now_units u where u.id = p_unit and u.detail ? 'cycle') then perform security.cycle_compare_v1(p_unit); end if;
$b$),
    -- an update cycle unit's link and start steps: one course at a time, each course's own answer kept
    ('security.admit_now_chunk_v1(uuid,integer)', $a$ order by c.id limit greatest(p_batch, 1));$a$, $b$ order by c.id limit case when u.detail ? 'cycle' then 1 else greatest(p_batch, 1) end);  -- CF-247 s2326$b$),
    ('security.admit_now_chunk_v1(uuid,integer)', $a$         last_error = coalesce(r->>'error', last_error), after_course = v_courses[cardinality(v_courses)]
$a$, $b$         last_error = coalesce(r->>'error', last_error), after_course = v_courses[cardinality(v_courses)],
         -- CF-247 s2326: in an update cycle unit the step's answer for this one course is that course's own reason
         detail = case when u.detail ? 'cycle' then detail || jsonb_build_object(u.phase || '_outcomes', coalesce(detail->(u.phase || '_outcomes'), '{}'::jsonb)
                    || jsonb_strip_nulls(jsonb_build_object(v_courses[1]::text, security.cycle_step_reason_v1(r)))) else detail end
$b$)) v(f, a, b) loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2326: the place in % is not found exactly once', r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

revoke all on function security.cycle_live_value_v1(text, uuid, text), security.cycle_update_start_v1(uuid, jsonb, uuid, text), security.cycle_replace_step_v1(uuid), security.cycle_compare_v1(uuid), security.cycle_step_reason_v1(jsonb) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.cycle_outcomes', 'L4 admit', 'Update cycle', 'One outcome for each due field of an update cycle run', 'active', '{}'::text[], 's2326', 'COORD-S1 release 522 section 3'),
  ('function', 'security.cycle_live_value_v1', 'L4 admit', 'Update cycle', 'The live value of one field, for the comparison', 'active', '{}'::text[], 's2326', 'COORD-S1 release 522 section 3'),
  ('function', 'security.cycle_update_start_v1', 'L4 admit', 'Update cycle', 'Starts the read and compare of one university''s due lines through Admit now; off by cycle.update_on', 'active', '{}'::text[], 's2326', 'COORD-S1 release 522 section 3'),
  ('function', 'security.cycle_replace_step_v1', 'L4 admit', 'Update cycle', 'The step of a unit whose courses have a live English score or entry wording', 'active', '{}'::text[], 's2326', 'COORD-S1 release 522 section 3'),
  ('function', 'security.cycle_step_reason_v1', 'L4 admit', 'Update cycle', 'The answer of a step that ran for one course, in its own words', 'active', '{}'::text[], 's2326', 'COORD-S1 release 539 section 1'),
  ('function', 'security.cycle_compare_v1', 'L4 admit', 'Update cycle', 'The outcome of each due field when a unit ends', 'active', '{}'::text[], 's2326', 'COORD-S1 release 522 section 3')
on conflict do nothing;

do $post$
declare v text;
begin
  foreach v in array string_to_array('security.cycle_update_start_v1(uuid,jsonb,uuid,text) security.cycle_replace_step_v1(uuid) security.cycle_compare_v1(uuid)', ' ') loop
    if has_function_privilege('anon', v, 'execute') or has_function_privilege('authenticated', v, 'execute') then raise exception 's2326 read-back: % is open to a caller without the service role', v; end if;
  end loop;
  if security.pipeline_num_v1('cycle.update_on', 1) <> 0 then raise exception 's2326 read-back: the update cycle is not off'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2326.cron') then raise exception 's2326 read-back: the active jobs changed'; end if;
end $post$;
