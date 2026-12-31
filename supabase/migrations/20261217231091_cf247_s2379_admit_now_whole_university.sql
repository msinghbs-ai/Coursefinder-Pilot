-- CF-247 s2379 AdmitNow-WholeUniversity (S2-BUILD-FINISH-V743 §8c item 5; release 658; Platform Admin 31 Dec 2026 20:33: "completes the ondemand uniadmit
-- complete data fields admittance features"). One call for a whole university with every field: all steps in one request, one report at the end.
--   * Gap: Admit now takes one scope per request. The university-wide fields (link, fees, starts, closing date, entry marks) take a university; English,
--     entry text and description take named courses only. A lane therefore makes two or more calls and adds the counts up by hand.
--   * Fix, a further step of the same run (no second queue, no new job, no schedule):
--       - public.svc_admit_now_university_v1(lane, provider, preview): under the lane's own key, one Admit now request for the university's fields of
--         setting admit_now.university_fields, and one for its active courses by name for the fields of setting admit_now.named_course_fields, through the
--         existing public.svc_basic_admit_now_v1. A field whose module is not switched on for that university (pipeline.mapping_module_state) is skipped
--         and named in the answer. With preview (the default) nothing is asked: the answer says what would be asked and what is skipped.
--       - pipeline.admit_now_bundles records which requests belong to the one call.
--       - public.admit_now_university_status_v1(bundle): one report per field over the requests' units: filled, replaced, unchanged, failed, held by
--         reason, and "not on this page" from pipeline.course_field_absence for the bundle's courses since the call; settled when every request is.
--     Entry text is left out of the list as it ships (S2-Acceptance 1 Jan 2027 07:11, COORD-S1 release 667 section 3): it stays asked by course name.
--     The fields are settings (G2), so a field S2-Build-2 adds (delivery mode, campus, university profile) joins by a setting change, not by code.
-- G3 untouched. Nothing dropped or deleted. No catalogue value: field names are the engine's own vocabulary, held in two settings.
-- Replaces: nothing (svc_basic_admit_now_v1 stays the one way in; this calls it)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2379-admit-now-whole-university-contract.spec.mjs; rolled-back database test supabase/tests/s2379_admit_now_whole_university.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the new objects

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, reason, section, used_by)
values
  ('pipeline', 'admit_now.university_fields', 'Admit now, one call: fields asked for the whole university',
   'The Admit now fields that one call for a whole university asks with the university as scope. Each must be a field Admit now accepts for a university.',
   'list', jsonb_build_array('links', 'fees', 'intakes', 'deadline', 'aer'), 'fields', 900, 'CF-247 s2379, S2-BUILD-FINISH-V743 §8c item 5', 'Admit now',
   'public.svc_admit_now_university_v1'),
  ('pipeline', 'admit_now.named_course_fields', 'Admit now, one call: fields asked course by course',
   'The Admit now fields that one call for a whole university asks for its active courses by name, because Admit now takes them for named courses only. Entry text is not in the list: a text held in review would be asked too, so it is asked course by course through Admit now until a held course can be refused.',
   'list', jsonb_build_array('english', 'description'), 'fields', 901, 'CF-247 s2379, S2-BUILD-FINISH-V743 §8c item 5', 'Admit now',
   'public.svc_admit_now_university_v1')
on conflict do nothing;

create table pipeline.admit_now_bundles (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  lane text not null,
  request_ids uuid[] not null default '{}',
  fields text[] not null default '{}',
  skipped jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now()
);
comment on table pipeline.admit_now_bundles is 'CF-247 s2379 AdmitNow-WholeUniversity: one call for a whole university with every field. Which Admit now requests (pipeline.admit_now_requests) belong to the one call, the fields asked and the fields skipped by name; read by public.admit_now_university_status_v1. Not a queue: the requests run through the existing Admit now units.';
create index admit_now_bundles_provider_idx on pipeline.admit_now_bundles (provider_id, created_at desc);
alter table pipeline.admit_now_bundles enable row level security;
revoke all on pipeline.admit_now_bundles from public, anon, authenticated;

create or replace function public.svc_admit_now_university_v1(p_lane text, p_provider uuid, p_preview boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2379: one call for a whole university with every field, through the existing Admit now route under the lane's own key
declare v_uni text[]; v_named text[]; v_ask_uni text[] := '{}'; v_ask_named text[] := '{}'; v_skipped jsonb := '[]'::jsonb; f text; v_courses jsonb;
        v_r jsonb; v_reqs uuid[] := '{}'; v_bundle uuid; v_out jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not exists (select 1 from pipeline.ondemand_api_actors x where x.lane = lower(btrim(coalesce(p_lane, ''))) and x.enabled) then
    raise exception 'not an on-demand lane' using errcode = '42501'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active') then
    raise exception 'INVALID_INPUT: not an active university' using errcode = '22023'; end if;
  v_uni := security.pipeline_list_v1('admit_now.university_fields', '[]'::jsonb);
  v_named := security.pipeline_list_v1('admit_now.named_course_fields', '[]'::jsonb);
  -- a field whose module exists for some university but is not switched on for this one is skipped by name
  foreach f in array v_uni || v_named loop
    if exists (select 1 from pipeline.mapping_module_state s where s.module = f)
       and not exists (select 1 from pipeline.mapping_module_state s where s.module = f and s.provider_id = p_provider and s.active_version is not null) then
      v_skipped := v_skipped || jsonb_build_object('field', f, 'why', 'module_not_switched_on');
    elsif f = any (v_uni) then v_ask_uni := v_ask_uni || f;
    else v_ask_named := v_ask_named || f;
    end if;
  end loop;
  select coalesce(jsonb_agg(c.id order by c.id), '[]'::jsonb) into v_courses from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  if jsonb_array_length(v_courses) = 0 and cardinality(v_ask_named) > 0 then
    foreach f in array v_ask_named loop v_skipped := v_skipped || jsonb_build_object('field', f, 'why', 'no_active_course'); end loop;
    v_ask_named := '{}';
  end if;
  if p_preview then
    return jsonb_build_object('preview', true, 'provider_id', p_provider, 'university_fields', to_jsonb(v_ask_uni), 'named_course_fields', to_jsonb(v_ask_named),
                              'courses', jsonb_array_length(v_courses), 'skipped', v_skipped);
  end if;
  if cardinality(v_ask_uni) > 0 then
    v_r := public.svc_basic_admit_now_v1(p_lane, jsonb_build_object('universities', jsonb_build_array(p_provider), 'fields', to_jsonb(v_ask_uni)));
    v_reqs := v_reqs || (v_r ->> 'request_id')::uuid; v_out := v_out || jsonb_build_array(v_r);
  end if;
  if cardinality(v_ask_named) > 0 then
    v_r := public.svc_basic_admit_now_v1(p_lane, jsonb_build_object('courses', v_courses, 'fields', to_jsonb(v_ask_named)));
    v_reqs := v_reqs || (v_r ->> 'request_id')::uuid; v_out := v_out || jsonb_build_array(v_r);
  end if;
  insert into pipeline.admit_now_bundles (provider_id, lane, request_ids, fields, skipped)
  values (p_provider, lower(btrim(p_lane)), v_reqs, v_ask_uni || v_ask_named, v_skipped) returning id into v_bundle;
  return jsonb_build_object('bundle', v_bundle, 'provider_id', p_provider, 'requests', v_out, 'university_fields', to_jsonb(v_ask_uni),
                            'named_course_fields', to_jsonb(v_ask_named), 'courses', jsonb_array_length(v_courses), 'skipped', v_skipped);
end $function$;
revoke all on function public.svc_admit_now_university_v1(text, uuid, boolean) from public, anon, authenticated;
comment on function public.svc_admit_now_university_v1(text, uuid, boolean) is
  'CF-247 s2379: one Admit now call for a whole university with every field (settings admit_now.university_fields and admit_now.named_course_fields), through svc_basic_admit_now_v1 under the lane key; fields whose module is off are skipped by name; preview by default.';

create or replace function public.admit_now_university_status_v1(p_bundle uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2379: one report for one call: per field filled, replaced, unchanged, failed, held by reason, not on this page
declare b pipeline.admit_now_bundles; v_fields jsonb; v_running int; v_states jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 3 then
    raise exception 'an operator or the service required' using errcode = '42501'; end if;
  select * into b from pipeline.admit_now_bundles where id = p_bundle;
  if b.id is null then return jsonb_build_object('bundle', p_bundle, 'found', false); end if;
  select count(*) filter (where q.state = 'running'), jsonb_object_agg(q.id, q.state) into v_running, v_states
    from pipeline.admit_now_requests q where q.id = any (b.request_ids);
  with u as (
    select distinct u.id, u.counts, u.course_ids, u.provider_id from pipeline.admit_now_request_units ru join pipeline.admit_now_units u on u.id = ru.unit_id
     where ru.request_id = any (b.request_ids)),
  c as (select f.key field, f.value v from u, jsonb_each(coalesce(u.counts, '{}'::jsonb)) f where jsonb_typeof(f.value) = 'object'),
  n as (select c.field, sum(coalesce((c.v ->> 'read')::int, 0)) rd, sum(coalesce((c.v ->> 'filled')::int, 0)) fl, sum(coalesce((c.v ->> 'replaced')::int, 0)) rp,
               sum(coalesce((c.v ->> 'unchanged')::int, 0)) un, sum(coalesce((c.v ->> 'failed')::int, 0)) fa
          from c group by c.field),
  h as (select c.field, h.key reason, sum((h.value #>> '{}')::numeric) k from c, jsonb_each(case when jsonb_typeof(c.v -> 'held') = 'object' then c.v -> 'held' else '{}'::jsonb end) h
         where jsonb_typeof(h.value) = 'number' group by c.field, h.key),
  a as (select x.field, count(*) k from pipeline.course_field_absence x join catalogue.courses cc on cc.id = x.course_id
         where cc.provider_id = b.provider_id and x.absence_class = 'not_on_this_page' and x.resolved_at is null and x.classified_at >= b.created_at
         group by x.field)
  select coalesce(jsonb_object_agg(f.field, jsonb_build_object(
           'read', coalesce(n.rd, 0), 'filled', coalesce(n.fl, 0), 'replaced', coalesce(n.rp, 0), 'unchanged', coalesce(n.un, 0), 'failed', coalesce(n.fa, 0),
           'held', coalesce((select jsonb_object_agg(h.reason, h.k) from h where h.field = f.field), '{}'::jsonb),
           'not_on_this_page', coalesce((select a.k from a where a.field = f.field), 0))), '{}'::jsonb)
    into v_fields
    from unnest(b.fields) f(field) left join n on n.field = f.field;
  return jsonb_build_object('bundle', b.id, 'found', true, 'provider_id', b.provider_id, 'lane', b.lane, 'created_at', b.created_at,
                            'settled', coalesce(v_running, 0) = 0, 'requests', coalesce(v_states, '{}'::jsonb), 'fields', v_fields, 'skipped', b.skipped);
end $function$;
revoke all on function public.admit_now_university_status_v1(uuid) from public, anon;
comment on function public.admit_now_university_status_v1(uuid) is
  'CF-247 s2379: the one report of one whole-university Admit now call: per field read, filled, replaced, unchanged, failed, held by reason and not on this page (pipeline.course_field_absence since the call); settled when every request is.';

-- read-back
do $rb$
begin
  if security.pipeline_list_v1('admit_now.university_fields', '[]'::jsonb) = '{}' or security.pipeline_list_v1('admit_now.named_course_fields', '[]'::jsonb) = '{}' then
    raise exception 's2379 read-back: the two settings are empty'; end if;
  if 'entry_wording' = any (security.pipeline_list_v1('admit_now.named_course_fields', '[]'::jsonb)) then raise exception 's2379 read-back: entry text is in the list'; end if;
  if has_function_privilege('authenticated', 'public.svc_admit_now_university_v1(text,uuid,boolean)', 'execute')
     or has_function_privilege('anon', 'public.admit_now_university_status_v1(uuid)', 'execute') then
    raise exception 's2379 read-back: a function is open to a caller it should not be'; end if;
end $rb$;
