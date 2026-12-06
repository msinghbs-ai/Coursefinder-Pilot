-- CF-247 s1682 (D62 E3): retain each hold in a qualifying lessons-hold cohort and
-- identify repeatable fixes from its linked, evidenced, state-changing receipts.
-- Replaces: security.lessons_hold_tick_v1() in place (8b0afd3b); preserves S2's daily relay.
-- Retires: nothing.
do $pre$
begin
  if md5(pg_get_functiondef('security.lessons_hold_tick_v1()'::regprocedure)) <> '8b0afd3b094f6414e33f50fb9175d74b' then
    raise exception 's1682: lessons-hold definition has changed';
  end if;
end $pre$;

create table pipeline.rule_candidates (
  hold_event_id bigint primary key references pipeline.admin_control_events(id),
  provider_id uuid not null references catalogue.providers(id),
  area text not null,
  action_code text not null,
  reason_code text not null,
  evidence jsonb,
  before_value jsonb,
  after_value jsonb,
  cohort_holds bigint not null,
  cohort_events bigint not null,
  observed_at timestamptz not null default now(),
  check (cohort_holds > 0 and cohort_events >= cohort_holds)
);
comment on table pipeline.rule_candidates is 'CF-247 s1682: distinct typed hold receipts observed above the configured share and count in lessons-hold, with the measured cohort and evidence.';
revoke all on pipeline.rule_candidates from public, anon, authenticated;
create index rule_candidates_scope_idx on pipeline.rule_candidates(provider_id, area, reason_code);

insert into pipeline.platform_toolset_settings
  (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'rules.promote_after', 'Applied fixes before a rule is proposed',
  'Distinct holds resolved by the same evidenced method for one provider, area, field and reason. Each original hold counts once.',
  'number', to_jsonb(3), 1, 1000, 'resolved holds', 3530, 'Job sizes',
  'pipeline.lesson_rule_proposals (s1682)', 'D62 E3: evidence threshold for Platform Admin review')
on conflict (toolset_key, key) do nothing;

-- Use the existing detector's cohort and time window. Capture on every firing, including
-- later groups that share the daily relay id. Retries retain the first observation.
do $patch$
declare
  definition text := pg_get_functiondef('security.lessons_hold_tick_v1()'::regprocedure);
  anchor text := '    if not exists (select 1 from pipeline.chat_relays y';
begin
  if strpos(definition, 'reason, count(*) n, (array_agg(') = 0 or strpos(definition, anchor) = 0 then
    raise exception 's1682: lessons-hold cohort or relay anchor missing';
  end if;
  definition := replace(definition, 'reason, count(*) n, (array_agg(',
    'reason, count(*) n, array_agg(e.id) hold_ids, (array_agg(');
  definition := replace(definition, anchor, $capture$
    insert into pipeline.rule_candidates
      (hold_event_id, provider_id, area, action_code, reason_code, evidence, before_value, after_value, cohort_holds, cohort_events)
    select e.id, p.id, e.area, coalesce(nullif(e.detail->>'action_code', ''), e.action),
           coalesce(nullif(e.detail->>'reason_code', ''), r.reason), e.detail->'evidence',
           e.detail->'before', e.detail->'after', r.n, r.total
    from pipeline.admin_control_events e
    join catalogue.providers p on p.id::text = r.prov
    where e.id = any(r.hold_ids)
    on conflict (hold_event_id) do nothing;
$capture$ || anchor);
  execute definition;
end $patch$;

-- Only explicit follow-ups count. Keep the receipt and original hold for review. A
-- repeated follow-up on one original, a no-op or a hold action is never another fix.
create view pipeline.lesson_rule_proposals as
with fixes as (
  select c.provider_id, c.area, c.action_code as hold_action, c.reason_code, c.hold_event_id,
         e.id as fix_event_id, coalesce(nullif(e.detail->>'action_code',''), e.action) as fix_action,
         e.detail->>'method' as method, e.detail->>'field' as field, e.detail->>'mapping_version' as mapping_version
    from pipeline.rule_candidates c
    join pipeline.admin_control_events e on e.detail->>'follow_up_of' = c.hold_event_id::text
    join pipeline.admin_control_events h on h.id = c.hold_event_id
   where e.id > h.id and e.area = c.area
     and coalesce(e.detail->>'provider_id', e.detail->'entity'->>'provider_id', c.provider_id::text) = c.provider_id::text
     and (coalesce(e.detail->>'course_id',e.detail->'entity'->>'course_id') is null or
       exists (select 1 from catalogue.courses course where course.id::text =
         coalesce(e.detail->>'course_id',e.detail->'entity'->>'course_id') and course.provider_id = c.provider_id))
     and (coalesce(e.detail->>'course_id',e.detail->'entity'->>'course_id') is null
          or coalesce(h.detail->>'course_id',h.detail->'entity'->>'course_id') is null
          or coalesce(e.detail->>'course_id',e.detail->'entity'->>'course_id')
             = coalesce(h.detail->>'course_id',h.detail->'entity'->>'course_id'))
     and nullif(btrim(e.detail->>'method'),'') is not null and nullif(btrim(e.detail->>'field'),'') is not null
     and e.detail ? 'before' and e.detail ? 'after' and e.detail->'before' <> e.detail->'after'
     and nullif(btrim(e.detail->>'evidence'),'') is not null and e.detail->'evidence' not in ('{}','[]')
     and e.action !~ '(^|_)hold(_|$)'
)
select provider_id, area, hold_action, reason_code, fix_action, field, method, mapping_version,
       count(distinct hold_event_id) as resolved_holds,
       array_agg(distinct hold_event_id order by hold_event_id) as hold_events,
       array_agg(fix_event_id order by fix_event_id) as fix_events
from fixes
group by provider_id, area, hold_action, reason_code, fix_action, field, method, mapping_version
having count(distinct hold_event_id) >= ceil(security.pipeline_num_v1('rules.promote_after', 3));

comment on view pipeline.lesson_rule_proposals is 'CF-247 s1682: matching applied fixes meeting the live repeat threshold for batch review; raw page and receipt data never executes.';
revoke all on pipeline.lesson_rule_proposals from public, anon, authenticated;

insert into pipeline.release_records (release, migration_version, functions)
values ('s1682', '20261213114000', jsonb_build_object('security.lessons_hold_tick_v1()',
  md5(pg_get_functiondef('security.lessons_hold_tick_v1()'::regprocedure))));
