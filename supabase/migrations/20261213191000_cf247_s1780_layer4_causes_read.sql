-- CF-247 s1780 (S2-Dev-B for S3-UI, 7 Dec 2026; next-wave plan v1.0 W3-3, U-4, COORD-20261207-313): the signed Layer 4 read by cause.
--   Control plane › Layer 4 inbox in the new Admin groups every waiting Layer 4 item by cause, shows the evidence of the oldest items of each
--   cause, raises age alerts, and lets a Pipeline Operator decide a cause in one batch through the existing governed batch decision
--   (public.layer4_batch_decide_v1, unchanged: a person still decides every item; machine-proven rows never enter Layer 4).
--   public.admin_layer4_causes_v1() returns:
--   - observed_at, and settings: warn_days (new setting layer4.age_warn_days), late_days (layer4.target_days, the Layer 4 target that the
--     current Admin already highlights), samples (new setting layer4.cause_samples) and batch_max (layer4.group_decide_max, the most items
--     in one grouped decision);
--   - can_decide: whether the caller may decide a batch (Pipeline Operator, rank 4, the same rule as layer4_batch_decide_v1);
--   - totals over every waiting item: waiting, late, due_soon, fresh, oldest_days and causes;
--   - causes: every waiting item, none cut by a limit (s930), grouped by entity type, field and reason. Numbers inside the recorded reason
--     (row counts, reader versions) are read as N, so one cause is not split by its counts. Each cause carries its waiting, late, due_soon
--     and fresh counts, oldest_days, alert (late, due_soon or none), the oldest item's reason text and how many wordings it has, the samples
--     (the oldest items, up to layer4.cause_samples, each with its course or provider, the proposed and current value in short form (a fee's
--     amount, currency, basis and year, a page address, a plain value or a row count; otherwise the names of its fields, so the read stays
--     light on a phone; the full value stays on the item), the page quote held,
--     the stored page address, when it was captured and its sha256), and batch: whether it can be decided in one batch and why not
--     (role; one_at_a_time for university descriptions; aer_review_path_only for entry requirement items, decision A2; too_few when fewer
--     than 2 items are free), the actions the batch decision accepts for that kind (approve only for course facts), and ids: the oldest
--     items not claimed by someone else, up to batch_max. layer4_batch_decide_v1 checks all of this again when the batch is sent.
--   Signed Curator or higher (rank 3, the screen's own minimum); executable by signed-in users, not by anon; read only.
-- Replaces: nothing (the new Admin's Layer 4 screen waited on contract C4; the current Admin's Layer 4 Review and layer4_review_batches_v1,
--   which reads at most 500 items and drops causes with one item, are unchanged).
-- Retires: nothing.
-- One read function, two new settings (with label, range, unit and used_by), the used_by of the two settings it also reads, and its component
-- register row. No table, job or write path. Nothing dropped or deleted. Consumer APIs untouched (G3).

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','layer4.age_warn_days','Layer 4 by cause: due soon after',
  'A waiting item is shown as due soon from this many days, and late from "Days an item may wait in Layer 4". A cause with a late item raises the late alert.',
  'number','3',1,60,'days',1251,'Layer 4','public.admin_layer4_causes_v1 (new Admin › Layer 4 inbox)','s1780 U-4 COORD-20261207-313'),
('pipeline','layer4.cause_samples','Layer 4 by cause: examples shown with evidence',
  'How many of the oldest items of each cause the new Admin shows with their page quote, stored page and values. The cause''s counts are always the full counts.',
  'number','3',1,10,'items',1252,'Layer 4','public.admin_layer4_causes_v1 (new Admin › Layer 4 inbox)','s1780 U-4 COORD-20261207-313')
on conflict do nothing;

update pipeline.platform_toolset_settings
   set used_by = used_by || '; public.admin_layer4_causes_v1'
 where toolset_key = 'pipeline' and key in ('layer4.target_days', 'layer4.group_decide_max')
   and coalesce(used_by, '') not like '%admin_layer4_causes_v1%';

create or replace function public.admin_layer4_causes_v1()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_rank integer := coalesce(security.current_role_rank(), 0);
  v_warn numeric;
  v_late numeric;
  v_samples integer;
  v_batch integer;
  v_aer text[];
begin
  if v_actor is null or v_rank < 3 then
    raise exception 'Signed Curator or higher required' using errcode = '42501';
  end if;
  v_warn := security.pipeline_num_v1('layer4.age_warn_days', 3);
  v_late := security.pipeline_num_v1('layer4.target_days', 7);
  v_samples := greatest(1, security.pipeline_num_v1('layer4.cause_samples', 3)::integer);
  v_batch := greatest(2, security.pipeline_num_v1('layer4.group_decide_max', 50)::integer);
  v_aer := coalesce(security.aer_review_kinds_v1(), '{}'::text[]);

  return (
    with items as (
      select r.id, r.entity_type, r.entity_id, r.field_code, r.created_at, r.evidence_id,
             r.proposed_value, r.before_value, r.layer2_state, r.layer3_state,
             coalesce(nullif(btrim(r.escalation_reason), ''), 'No reason recorded') as reason,
             extract(epoch from (now() - r.created_at)) / 86400.0 as age_days,
             (r.assigned_to is not null and r.assigned_to <> v_actor
               and r.claimed_at > now() - interval '30 minutes') as claimed_other -- fixed: claim lease, the same as layer4_batch_decide_v1
        from pipeline.layer4_review_items r
       where r.status = 'pending'
    ), keyed as (
      select i.*, md5(i.entity_type || '|' || i.field_code || '|' || regexp_replace(i.reason, '[0-9]+', 'N', 'g')) as cause_key
        from items i
    ), causes as (
      select k.cause_key, k.entity_type, k.field_code,
             count(*) as waiting,
             count(*) filter (where k.age_days >= v_late) as late,
             count(*) filter (where k.age_days >= v_warn and k.age_days < v_late) as due_soon,
             count(*) filter (where k.age_days < v_warn) as fresh,
             count(*) filter (where not k.claimed_other) as free,
             max(k.age_days) as oldest,
             count(distinct k.reason) as wordings,
             (array_agg(k.reason order by k.created_at, k.id))[1] as reason
        from keyed k
       group by k.cause_key, k.entity_type, k.field_code
    )
    select jsonb_build_object(
      'observed_at', now(),
      'settings', jsonb_build_object('warn_days', v_warn, 'late_days', v_late, 'samples', v_samples, 'batch_max', v_batch),
      'can_decide', v_rank >= 4,
      'totals', jsonb_build_object(
        'waiting', (select count(*) from items),
        'late', (select count(*) from items where age_days >= v_late),
        'due_soon', (select count(*) from items where age_days >= v_warn and age_days < v_late),
        'fresh', (select count(*) from items where age_days < v_warn),
        'oldest_days', (select floor(max(age_days))::integer from items),
        'causes', (select count(*) from causes)),
      'causes', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'cause_key', c.cause_key, 'entity_type', c.entity_type, 'field_code', c.field_code,
                 'reason', c.reason, 'wordings', c.wordings,
                 'waiting', c.waiting, 'late', c.late, 'due_soon', c.due_soon, 'fresh', c.fresh,
                 'oldest_days', floor(c.oldest)::integer,
                 'alert', case when c.late > 0 then 'late' when c.due_soon > 0 then 'due_soon' else 'none' end,
                 'samples', coalesce((
                   select jsonb_agg(jsonb_build_object(
                            'id', s.id, 'age_days', floor(s.age_days)::integer,
                            'title', case when s.entity_type = 'course' then coalesce(co.display_title, co.canonical_title) else pr.display_name end,
                            'code', co.course_code,
                            'provider', coalesce(cp.display_name, pr.display_name),
                            'proposed', pv.shown, 'current', cv.shown,
                            'quote', coalesce(s.layer2_state ->> 'quote', s.layer3_state ->> 'quote'),
                            'page_url', coalesce(e.source_url, s.layer2_state ->> 'page'),
                            'captured_at', e.captured_at, 'content_hash', e.content_hash)
                          order by s.created_at, s.id)
                     from (select k2.* from keyed k2 where k2.cause_key = c.cause_key order by k2.created_at, k2.id limit v_samples) s
                     cross join lateral (
                       select case when jsonb_typeof(x.v) is distinct from 'object' then x.v
                                   when x.brief <> '{}'::jsonb then x.brief
                                   else jsonb_build_object('fields', (select jsonb_agg(f order by f) from jsonb_object_keys(x.v) f)) end as shown
                         from (select s.proposed_value as v,
                                      jsonb_strip_nulls(jsonb_build_object(
                                        'amount', s.proposed_value -> 'amount', 'currency_code', s.proposed_value -> 'currency_code',
                                        'basis', s.proposed_value -> 'basis', 'fee_year', s.proposed_value -> 'fee_year', 'url', s.proposed_value -> 'url',
                                        'value', case when jsonb_typeof(s.proposed_value -> 'value') in ('string', 'number', 'boolean') then s.proposed_value -> 'value' end,
                                        'rows', case when jsonb_typeof(s.proposed_value -> 'rows') = 'number' then s.proposed_value -> 'rows' end)) as brief) x) pv
                     cross join lateral (
                       select case when jsonb_typeof(x.v) is distinct from 'object' then x.v
                                   when x.brief <> '{}'::jsonb then x.brief
                                   else jsonb_build_object('fields', (select jsonb_agg(f order by f) from jsonb_object_keys(x.v) f)) end as shown
                         from (select s.before_value as v,
                                      jsonb_strip_nulls(jsonb_build_object(
                                        'amount', s.before_value -> 'amount', 'currency_code', s.before_value -> 'currency_code',
                                        'basis', s.before_value -> 'basis', 'fee_year', s.before_value -> 'fee_year', 'url', s.before_value -> 'url',
                                        'value', case when jsonb_typeof(s.before_value -> 'value') in ('string', 'number', 'boolean') then s.before_value -> 'value' end,
                                        'rows', case when jsonb_typeof(s.before_value -> 'rows') = 'number' then s.before_value -> 'rows' end)) as brief) x) cv
                     left join catalogue.courses co on s.entity_type = 'course' and co.id = s.entity_id
                     left join catalogue.providers cp on cp.id = co.provider_id
                     left join catalogue.providers pr on s.entity_type = 'provider' and pr.id = s.entity_id
                     left join pipeline.evidence_artifacts e on e.id = s.evidence_id), '[]'::jsonb),
                 'batch', jsonb_build_object(
                   'allowed', v_rank >= 4 and c.field_code <> 'provider_description' and not (c.field_code = any (v_aer)) and c.free >= 2,
                   'why', case when v_rank < 4 then 'role'
                               when c.field_code = 'provider_description' then 'one_at_a_time'
                               when c.field_code = any (v_aer) then 'aer_review_path_only'
                               when c.free < 2 then 'too_few' end,
                   'actions', case when c.entity_type = 'course'
                                   then jsonb_build_array('approve', 'reject', 'request_more_evidence', 'return_layer2')
                                   else jsonb_build_array('reject', 'request_more_evidence', 'return_layer2') end,
                   'claimed_by_others', c.waiting - c.free,
                   'ids', coalesce((select jsonb_agg(b.id order by b.created_at, b.id)
                                      from (select k3.id, k3.created_at from keyed k3
                                             where k3.cause_key = c.cause_key and not k3.claimed_other
                                             order by k3.created_at, k3.id limit v_batch) b), '[]'::jsonb)))
               order by c.late desc, c.waiting desc, c.oldest desc, c.cause_key)
          from causes c), '[]'::jsonb))
  );
end $function$;

comment on function public.admin_layer4_causes_v1() is
  'CF-247 s1780 (U-4): every waiting Layer 4 item grouped by cause, with age alerts, the evidence of the oldest items and what one batch decision may do. Signed Curator or higher; read only.';
revoke all on function public.admin_layer4_causes_v1() from public, anon;
grant execute on function public.admin_layer4_causes_v1() to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_layer4_causes_v1', 'Operations', 'Layer 4', 'Signed Layer 4 read by cause: every waiting item grouped, age alerts, evidence of the oldest items, batch preview (U-4)', 'active', 's1780', 'COORD-20261207-313')
on conflict do nothing;
