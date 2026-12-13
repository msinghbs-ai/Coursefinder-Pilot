-- CF-247 s1938 (Engine-SourceOrder: "the cheapest reliable source per field"; Platform Admin approval by name 12 Dec 2026 09:22, part H extras,
-- meaning given by COORD-S1 10:05: "a per-field source order as configuration (fee list, stored course page, approved calendar, then a fresh
-- capture) that the gap controller follows").
-- Replaces: the fixed source order written into security.gap_decide_v1 (stored copy, mapping, read, and only then the fee list)
-- Retires: nothing
--
-- 1. pipeline.field_source_order holds, per field, the order in which the gap controller tries sources (global rows only, no university value).
-- 2. security.gap_source_pick_v1 walks that order and returns the first source that is available for the course now:
--      fee_list          the course is in the university's checked fee list for the year and that list's fee-list step is still queued
--                        (opened within gap.fee_list_wait_hours): no capture or read is spent while the list is about to give the value;
--      stored_page       a stored copy of the course's own bound page exists (link evidence, bound page, or the course page cycle's copy);
--      approved_calendar intakes read with a month or session but no printed year, and the university has no approved calendar for the year:
--                        the existing calendar_decision step (it never makes a value; Rule B; no year is inferred);
--      fresh_capture     a capture of the course's own link (capture_needed when there is no stored copy; a re-capture through the declared
--                        view when the order puts it before the stored copy).
-- 3. security.gap_decide_v1 (md5-checked) follows the pick after its first checks (admitted, held, reader verdict, not in the year list, no page,
--    D74 reason), which are unchanged. An action chosen by the order carries its source in the decision fingerprint, so it runs once; decisions
--    the order leaves as they were keep their fingerprint, so there is no re-decision wave at release. gap.source_order_on (setting) = 0 gives
--    today's order back.
-- No d74_ function (the D74 build key does not move), no new job, no consumer API object, nothing dropped.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure) <> '9e3092085068d1e2839b996729f24b86' then
    raise exception 's1938: security.gap_decide_v1 is not the version this change was written against'; end if;
end $$;

create table if not exists pipeline.field_source_order (
  field text not null,
  rank integer not null check (rank between 1 and 20),
  source text not null check (source in ('fee_list', 'stored_page', 'approved_calendar', 'fresh_capture')),
  active boolean not null default true,
  note text,
  updated_at timestamptz not null default now(),
  primary key (field, source)
);
comment on table pipeline.field_source_order is 'CF-247 s1938: per field, the order in which the gap controller tries sources (fee_list, stored_page, approved_calendar, fresh_capture). Global configuration; field * is the order for any field with no rows of its own. Read by security.gap_source_pick_v1.';

insert into pipeline.field_source_order(field, rank, source, note) values
  ('fees', 1, 'fee_list', 'the university''s own fee list for the year, while its fee-list step is queued'),
  ('fees', 2, 'stored_page', 'the stored copy of the course''s own page'),
  ('fees', 3, 'fresh_capture', 'a fresh capture of the course''s own page'),
  ('intakes', 1, 'stored_page', 'the stored copy of the course''s own page'),
  ('intakes', 2, 'approved_calendar', 'a month or session with no printed year needs the approved calendar decision'),
  ('intakes', 3, 'fresh_capture', 'a fresh capture of the course''s own page'),
  ('*', 1, 'stored_page', 'the stored copy of the course''s own page'),
  ('*', 2, 'fresh_capture', 'a fresh capture of the course''s own page')
on conflict (field, source) do nothing;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'gap.source_order_on', 'Gap controller: follow the per-field source order',
        '1: the gap controller tries the sources of each field in the order of pipeline.field_source_order (fee list, stored page, approved calendar, fresh capture); 0: the fixed order used before CF-247 s1938.',
        'number', to_jsonb(1), 0, 1, 'switch', 'Gap controller', 'security.gap_decide_v1; security.gap_source_pick_v1', 3980,
        'CF-247 s1938 (Platform Admin approval by name 12 Dec 2026 09:22: the cheapest reliable source per field)'),
       ('pipeline', 'gap.fee_list_wait_hours', 'Gap controller: wait for a queued fee list at most',
        'A course named in its university''s checked fee list is not captured or read while that list''s fee-list step is queued, for at most this many hours after the step was opened.',
        'number', to_jsonb(24), 1, 168, 'hours', 'Gap controller', 'security.gap_source_pick_v1', 3981,
        'CF-247 s1938 (Platform Admin approval by name 12 Dec 2026 09:22: the cheapest reliable source per field)')
on conflict (toolset_key, key) do nothing;

create or replace function security.gap_source_pick_v1(p_course uuid, p_field text, p_year integer, p_provider uuid, p_lists jsonb,
                                                       p_has_copy boolean, p_read_status text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s1938: the first source in the field's order that is available for the course now
declare o record; v_keys text[]; v_gap record;
begin
  if security.pipeline_num_v1('gap.source_order_on', 1) < 1 then return jsonb_build_object('source', 'fixed_order'); end if;
  for o in
    select x.source from pipeline.field_source_order x
     where x.active and x.field = case when exists (select from pipeline.field_source_order y where y.field = p_field) then p_field else '*' end
     order by x.rank, x.source
  loop
    if o.source = 'fee_list' then
      continue when p_field <> 'fees' or coalesce(p_lists->>'list_state', '') <> 'checked'
                 or coalesce(p_lists->'not_in_list', '[]'::jsonb) ? p_course::text;
      v_keys := array(select l->>'schedule_key' from jsonb_array_elements(coalesce(p_lists->'lists', '[]'::jsonb)) l where (l->>'usable')::boolean);
      select g.id, g.evidence->>'schedule_key' schedule_key, g.opened_at into v_gap
        from pipeline.gap_register g join pipeline.brain_gap_progress bp on bp.gap_id = g.id
       where g.provider_id = p_provider and g.state = 'open' and g.module = 'fees' and bp.state = 'queued'
         and g.evidence->>'schedule_key' = any (v_keys)
         and g.opened_at > now() - make_interval(hours => security.pipeline_num_v1('gap.fee_list_wait_hours', 24)::integer)
       order by g.opened_at desc limit 1;
      continue when v_gap.id is null;
      return jsonb_build_object('source', 'fee_list', 'schedule_key', v_gap.schedule_key, 'gap_id', v_gap.id);
    elsif o.source = 'stored_page' then
      continue when not coalesce(p_has_copy, false);
      -- the stored page printed the month or session but no year: it cannot give the value alone; a later approved_calendar source is tried
      continue when coalesce(p_read_status, '') = 'no_page_year'
                and exists (select from pipeline.field_source_order z
                             where z.active and z.source = 'approved_calendar'
                               and z.field = case when exists (select from pipeline.field_source_order y where y.field = p_field) then p_field else '*' end)
                and not exists (select from security.calendar_approved_proposal_starts_v1(p_provider, p_year));
      return jsonb_build_object('source', 'stored_page');
    elsif o.source = 'approved_calendar' then
      continue when p_field <> 'intakes' or coalesce(p_read_status, '') <> 'no_page_year'
                 or exists (select from security.calendar_approved_proposal_starts_v1(p_provider, p_year));
      return jsonb_build_object('source', 'approved_calendar');
    elsif o.source = 'fresh_capture' then
      return jsonb_build_object('source', 'fresh_capture');
    end if;
  end loop;
  return jsonb_build_object('source', 'none');
end $f$;
comment on function security.gap_source_pick_v1(uuid, text, integer, uuid, jsonb, boolean, text) is
  'CF-247 s1938: walks pipeline.field_source_order for a field and returns the first source available for the course (fee_list, stored_page, approved_calendar, fresh_capture).';
revoke all on function security.gap_source_pick_v1(uuid, text, integer, uuid, jsonb, boolean, text) from public;

do $$
declare v_def text; v_out text;
  -- (1) the stored copy also takes the course page cycle's copy of the course's own link
  v_ev_old text := $o$or e.id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound'))$o$;
  v_ev_new text := $n$or e.id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound')
          -- CF-247 s1938: the course page cycle's copy of the course's own link is a stored copy too
          or (security.pipeline_num_v1('gap.source_order_on', 1) >= 1
              and e.id = (select cs.evidence_id from pipeline.course_page_cycle_state cs where cs.course_id = p_course and cs.link_url = v_link.url)))$n$;
  -- (2) the pick, after the first checks; its sources come before the fixed branches
  v_br_old text := $o$  elsif v_ev.id is null then
    v_action := 'capture_needed';$o$;
  v_br_new text := $n$  elsif v_src->>'source' = 'fee_list' then
    -- CF-247 s1938: the university's own fee list names the course and its fee-list step is queued: no capture or read until it has run
    v_action := 'fee_list_wait'; v_class := 'evidence_pending';
    v_reason := 'The university''s ' || p_year || ' fee list (' || coalesce(v_src->>'schedule_key', '') || ') names the course; its fee-list step is queued';
  elsif v_src->>'source' = 'approved_calendar' then
    -- CF-247 s1938: a month or session with no printed year: the approved calendar decision is the next source (no value is made here)
    v_action := 'calendar_decision'; v_class := 'evidence_pending'; v_evidence := v_ev.id;
    v_reason := 'Intakes read with no printed year: an approved ' || p_year || ' calendar decision is needed';
  elsif v_src->>'source' = 'fresh_capture' and v_ev.id is not null and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
    -- CF-247 s1938: the order puts a fresh capture before the stored copy
    v_action := 'recapture_declared_view'; v_class := 'evidence_pending'; v_reason := 'Source order: a fresh capture before the stored copy';
  elsif v_ev.id is null then
    v_action := 'capture_needed';$n$;
  v_dc_old text := $o$  v_action text; v_class text; v_reason text; v_evidence uuid; v_status text;$o$;
  v_dc_new text := $n$  v_action text; v_class text; v_reason text; v_evidence uuid; v_status text;
  v_src jsonb := '{}'::jsonb;  -- CF-247 s1938$n$;
  -- (3) an action chosen by the order carries its source in the fingerprint; a fee-list wait is decided again at every run
  v_fp_old text := $o$       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end),$o$;
  v_fp_new text := $n$       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end
       -- CF-247 s1938: an action chosen by the source order carries its source, so it runs once; decisions the order leaves as before keep
       -- their fingerprint (no re-decision wave at release)
       || case when v_src->>'source' in ('fee_list', 'approved_calendar')
                 or (v_src->>'source' = 'fresh_capture' and v_action = 'recapture_declared_view' and v_ev.id is not null) then '|src:' || (v_src->>'source') else '' end),$n$;
  -- the pick is made once, before the decision chain
  v_if_old text := $o$
  if v_adm then v_action := 'resolve';$o$;
  v_if_new text := $n$
  v_src := security.gap_source_pick_v1(p_course, f.field, p_year, v_provider, p_lists, v_ev.id is not null,  -- CF-247 s1938
             case f.d74_field when 'intakes' then v_read.output->>'intake_status' when 'fees' then v_read.output->>'fee_status' end);
  if v_adm then v_action := 'resolve';$n$;
  v_ret_old text := $o$  return jsonb_build_object('field', f.field,$o$;
  v_ret_new text := $n$  if v_action = 'fee_list_wait' then  -- CF-247 s1938: decided again at every run until the list's step has run
    return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', null,
      'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder, 'fingerprint', 'retry',
      'inputs', jsonb_build_object('link', v_link.url, 'source', v_src, 'list_state', p_lists->>'list_state'));
  end if;
  return jsonb_build_object('field', f.field,$n$;
  f_old text; f_new text; i int;
begin
  v_def := pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure);
  v_out := v_def;
  for i in 1..6 loop
    f_old := (array[v_ev_old, v_br_old, v_dc_old, v_fp_old, v_ret_old, v_if_old])[i];
    f_new := (array[v_ev_new, v_br_new, v_dc_new, v_fp_new, v_ret_new, v_if_new])[i];
    if (length(v_out) - length(replace(v_out, f_old, ''))) / length(f_old) <> 1 then
      raise exception 's1938: splice % of security.gap_decide_v1 was not found exactly once', i;
    end if;
    v_out := replace(v_out, f_old, f_new);
  end loop;
  execute v_out;
end $$;

-- the fee-list wait is a recorded outcome like the others (gap_controller_state.action is free text; nothing else to change)
