-- CF-247 s1860 (S2-Dev-B, 8 Dec 2026; COORD-20261208-486 item 1 and 3, Platform Admin 19:06 "no more data gaps"; COORD-20261208-487): the course gap
--   register, made by the engine daily. For every university with an active mapping version, every active course open to international
--   students with no value for a field (fee, intake, English, entry, duration), and every such university with no published scholarship, is a
--   gap with ONE reason from a fixed list, taken in this order:
--     layer4_waiting   a person's Layer 4 item for that course and field is pending;
--     no_official_link the course has no active official course link, or D74 refused the field for OFFICIAL_COURSE_BINDING_MISSING;
--     not_captured     the course has no stored copy of its own page;
--     no_calendar      intakes only: D74 refused for RULE_B_APPROVED_CALENDAR_REQUIRED (no approved calendar for the reporting year);
--     no_country_source entry only: the university has no active entry row by country (COORD-487);
--     not_published    a statement says the university does not publish it (none yet; the dispatcher writes them);
--     reader_refused   the latest D74 refusal for the course and field, with its code.
--   A gap with none of these has no reason: it is counted as UNEXPLAINED, the one number whose target is 0 (item 3). The dispatcher that acts on
--   each reason (item 2) is a separate change; until then a reason's action is named, not run.
--   A gap whose value has since been filled is closed (state 'closed'), never deleted.
--   Shown with no screen change: the Platform health check row "course_gaps" (totals by field and reason, the unexplained count).
-- Replaces: nothing.
-- Retires: nothing.
-- G1: job course-gap-register (rollup target, daily) catalogued. G2: the look-back window for D74 refusals is a setting.
-- G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the DDL

create table if not exists pipeline.course_field_gaps (
  gap_key text primary key,                       -- field || ':' || course id, or 'scholarship:' || provider id
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid references catalogue.courses(id),
  field text not null check (field in ('fee', 'intake', 'english', 'entry', 'duration', 'scholarship')),
  reason text check (reason in ('layer4_waiting', 'no_official_link', 'not_captured', 'no_calendar', 'no_country_source', 'not_published', 'reader_refused')),
  reason_code text,
  action text,
  state text not null default 'open' check (state in ('open', 'closed')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  closed_at timestamptz
);
create index if not exists course_field_gaps_open_idx on pipeline.course_field_gaps (provider_id, field, reason) where state = 'open';
comment on table pipeline.course_field_gaps is 'CF-247 s1860 (COORD-20261208-486): the engine''s gap register. One row a course and field with no value (scholarship: one row a university with none published), at universities with an active mapping version, with one reason from a fixed list and the action that reason calls for; a reason that is null is an unexplained gap. Filled gaps are closed, never deleted. Written daily by security.course_gap_register_v1 (job course-gap-register).';
alter table pipeline.course_field_gaps enable row level security;
revoke all on pipeline.course_field_gaps from public, anon, authenticated;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','gaps.refusal_lookback_days','Gap register: days of D74 refusals read',
  'A gap''s reader_refused, no_calendar or binding reason comes from the latest D74 refusal for that course and field within this many days.',
  'number','30',7,180,'days',3695,'Health','security.course_gap_register_v1 (job course-gap-register)','s1860 COORD-20261208-486')
on conflict do nothing;

create or replace function security.course_gap_register_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_look numeric := security.pipeline_num_v1('gaps.refusal_lookback_days', 30);
  v_t0 timestamptz := clock_timestamp(); v_open integer; v_closed integer; v_unexplained integer; v_by jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.course_gap_register')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;

  create temp table if not exists pg_temp.s1860_g (gap_key text primary key, provider_id uuid, course_id uuid, field text, reason text, reason_code text) on commit drop;
  truncate pg_temp.s1860_g;

  insert into pg_temp.s1860_g
  with u as (select distinct m.provider_id from pipeline.uni_adapter_mapping_versions m where m.state = 'active'),
  c as materialized (
    select co.id, co.provider_id, co.duration_value, co.study_level_id,
           exists (select 1 from catalogue.course_links l where l.course_id = co.id and l.status = 'active' and l.link_type = 'official_course') has_link,
           exists (select 1 from pipeline.evidence_artifacts e where e.entity_id = co.id and e.storage_path is not null) has_capture
      from catalogue.courses co join u on u.provider_id = co.provider_id
     where co.lifecycle_status = 'active' and co.open_to_international is not false),
  f as (
    select c.*, x.field
      from c cross join lateral (values ('fee'), ('intake'), ('english'), ('entry'), ('duration')) x(field)
     where case x.field
             when 'fee' then not exists (select 1 from catalogue.course_fees v where v.course_id = c.id and v.status = 'active' and v.fee_type = 'provider_current_tuition')
             when 'intake' then not exists (select 1 from catalogue.course_intakes v where v.course_id = c.id and v.status = 'active' and v.start_date is not null)
             when 'english' then not exists (select 1 from catalogue.course_english_requirements v where v.course_id = c.id and v.status = 'active')
             when 'entry' then not exists (select 1 from catalogue.course_entry_requirements v where v.course_id = c.id and v.status = 'active')
                           and not exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active'
                                             and (m.course_id = c.id or m.course_id is null and m.study_level_id is not distinct from c.study_level_id and m.country_id is not null))
             else c.duration_value is null end),
  d74 as materialized (
    -- the latest D74 refusal for each course and field in the look-back window, read once
    select distinct on (d.course_id, b.field) d.course_id, b.field, d.reason
      from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id
     where b.created_at > now() - make_interval(days => v_look::int) and d.reason <> 'ADMITTED' and d.course_id is not null
     order by d.course_id, b.field, b.created_at desc, d.row_number),
  cs as materialized (select distinct m.provider_id from catalogue.provider_entry_matrix m where m.status = 'active' and m.country_id is not null),
  r as (
    select f.*, d74.reason d74,
           exists (select 1 from pipeline.layer4_review_items l where l.entity_id = f.id and l.status = 'pending' and l.entity_type = 'course'
                     and l.field_code = any (case f.field
                           when 'fee' then array['provider_current_tuition', 'provider_current_tuition_validation']
                           when 'intake' then array['intakes']
                           when 'english' then array['course_english']
                           when 'entry' then array['course_entry_first_read']
                           else array['duration'] end)) l4,
           exists (select 1 from cs where cs.provider_id = f.provider_id) country_src
      from f
      left join d74 on d74.course_id = f.id and d74.field = case f.field when 'fee' then 'fees' when 'intake' then 'intakes' when 'english' then 'english' end)
  select r.field || ':' || r.id, r.provider_id, r.id, r.field,
         case when r.l4 then 'layer4_waiting'
              when not r.has_link or r.d74 = 'OFFICIAL_COURSE_BINDING_MISSING' then 'no_official_link'
              when not r.has_capture then 'not_captured'
              when r.field = 'intake' and r.d74 = 'RULE_B_APPROVED_CALENDAR_REQUIRED' then 'no_calendar'
              when r.field = 'entry' and not r.country_src then 'no_country_source'
              when r.d74 is not null then 'reader_refused' end,
         case when r.d74 is not null and not r.l4 then r.d74 end
    from r;

  -- scholarship: one row a university with none published (its coverage summary gives the reason)
  insert into pg_temp.s1860_g
  select 'scholarship:' || u.provider_id, u.provider_id, null, 'scholarship',
         case when coalesce(s.layer4_open, 0) > 0 then 'layer4_waiting'
              when coalesce(s.kept_pages, 0) = 0 then 'not_captured'
              when coalesce(s.candidates, 0) > 0 then 'reader_refused' end,
         case when coalesce(s.layer4_open, 0) = 0 and coalesce(s.kept_pages, 0) > 0 and coalesce(s.candidates, 0) > 0 then left(coalesce(s.disposition, s.coverage_states), 120) end
    from (select distinct m.provider_id from pipeline.uni_adapter_mapping_versions m where m.state = 'active') u
    left join pipeline.scholarship_provider_coverage s on s.provider_id = u.provider_id
   where coalesce(s.scholarships_published, 0) = 0
  on conflict (gap_key) do nothing;

  insert into pipeline.course_field_gaps as g (gap_key, provider_id, course_id, field, reason, reason_code, action, state, first_seen, last_seen, closed_at)
  select t.gap_key, t.provider_id, t.course_id, t.field, t.reason, t.reason_code,
         case t.reason when 'layer4_waiting' then 'platform_admin_queue' when 'no_official_link' then 'links_writer'
                       when 'not_captured' then 'capture_then_read' when 'no_calendar' then 'recorder_proposal'
                       when 'no_country_source' then 'country_source_discovery' when 'not_published' then 'statement_row'
                       when 'reader_refused' then 'configuration_item' end,
         'open', now(), now(), null
    from pg_temp.s1860_g t
  on conflict (gap_key) do update set reason = excluded.reason, reason_code = excluded.reason_code, action = excluded.action, last_seen = now(),
    state = 'open', closed_at = null, first_seen = case when g.state = 'closed' then now() else g.first_seen end;
  get diagnostics v_open = row_count;

  update pipeline.course_field_gaps g set state = 'closed', closed_at = now()
   where g.state = 'open' and not exists (select 1 from pg_temp.s1860_g t where t.gap_key = g.gap_key);
  get diagnostics v_closed = row_count;

  select count(*) filter (where reason is null) into v_unexplained from pipeline.course_field_gaps where state = 'open';
  select jsonb_object_agg(field, by_reason) into v_by
    from (select field, jsonb_object_agg(coalesce(reason, 'unexplained'), n) by_reason
            from (select field, reason, count(*) n from pipeline.course_field_gaps where state = 'open' group by 1, 2) z group by field) y;

  insert into pipeline.platform_health_checks as hc (key, area, label, status, detail, checked_at, duration_ms, cadence_minutes, slow, sort_order)
  values ('course_gaps', 'coverage sweep', 'Course gaps have a reason (unexplained gaps: target 0)',
          case when v_unexplained > 0 then 'warning' else 'ok' end,
          jsonb_build_object('open', v_open, 'closed_this_run', v_closed, 'unexplained', v_unexplained, 'by_field', v_by),
          now(), (extract(epoch from clock_timestamp() - v_t0) * 1000)::int, 1440, false, 176)
  on conflict (key) do update set status = excluded.status, detail = excluded.detail, checked_at = excluded.checked_at, duration_ms = excluded.duration_ms;

  return jsonb_build_object('open', v_open, 'closed', v_closed, 'unexplained', v_unexplained, 'by_field', v_by);
end $function$;
comment on function security.course_gap_register_v1() is
  'CF-247 s1860 (COORD-20261208-486): rebuilds the engine''s gap register (pipeline.course_field_gaps): one row a course and field with no value at universities with an active mapping version, one reason from the fixed list, its action, and the unexplained count on Platform health (check course_gaps).';
revoke all on function security.course_gap_register_v1() from public, anon, authenticated;
grant execute on function security.course_gap_register_v1() to service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('course-gap-register',null,'select security.course_gap_register_v1()',md5('select security.course_gap_register_v1()'),
 '13 20 * * *','A',40,true,'live',60000,interval '26 hours','s1860 (COORD-486 item 1): the gap register, daily before the 08:00 AEDT status.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('course-gap-register','Platform upkeep',28,'Course gap register',
 'Daily: lists every course and field with no value at the universities with an adapter, gives each one reason and the action it calls for, and reports the unexplained count on Platform health.',6,false,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_field_gaps', 'Health', 'Platform upkeep', 'The engine''s gap register: course and field, reason, action', 'active', '{}'::text[], 's1860', 'COORD-20261208-486'),
  ('function', 'security.course_gap_register_v1', 'Health', 'Platform upkeep', 'Rebuilds the gap register and the unexplained count', 'active', '{}'::text[], 's1860', 'COORD-20261208-486'),
  ('job', 'course-gap-register', 'Health', 'Platform upkeep', 'Rollup target: gap register, daily', 'active', '{}'::text[], 's1860', 'COORD-20261208-486'),
  ('setting', 'gaps.refusal_lookback_days', 'Health', 'Platform upkeep', 'Days of D74 refusals the gap register reads', 'active', '{}'::text[], 's1860', 'COORD-20261208-486')
on conflict do nothing;
