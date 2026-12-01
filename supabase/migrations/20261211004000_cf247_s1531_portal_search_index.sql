-- CF-247 s1531 (S1-Build; S1 consolidated prompt 2 Dec 2026 05:18 AEDT, Step 2 "Lightning-fast hybrid search"; Platform Admin 05:2x: the index
-- is served to signed-in Portal users only, never as a public file).
-- Measured 2 Dec 2026 on live: portal_course_search_v2 takes 0.5 to 4.7 s a search (diploma 0.5 s, MBA in Sydney 1.3 s, Bachelor of Nursing in
-- Melbourne 3.9 s, data science 4.7 s); its exact counts are not the slow part (the meaning ranking is). The search itself is unchanged here.
-- 1. public.portal_search_index_v1: a lean snapshot of the 34,390 active course documents for a signed-in Portal user (Viewer and above):
--    each course's id, title, provider (by index into a provider list), destination, level, field, states, delivery, annual fee and currency,
--    earliest intake and course code (about 1.2 s to build). The Portal keeps it in the browser (IndexedDB) by version and searches it in a
--    Web Worker, so keyword matches, filter slices and facet counts answer at once while the full search runs.
-- 2. public.portal_search_index_version_v1: the current version (a time bucket of portal.search_index_hours and the active course count), a
--    cheap read the Portal makes before using its copy.
-- 3. Settings (G2): portal.search_index_on (the switch) and portal.search_index_hours (how long one version is kept).
-- G1: no job. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new functions

create temp table s1531_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'search_index_on', 'Portal search: instant results from the browser''s copy of the course index',
   'On: the Portal keeps a lean copy of the active courses (signed-in users only) and shows keyword matches and filter counts at once while the full search runs. Off: the full search only.',
   'boolean', to_jsonb(true), null, null, null, 6192, 'Portal', 'portal app (Courses), public.portal_search_index_v1', 'CF-247 s1531 (S1 consolidated prompt Step 2)'),
  ('portal', 'search_index_hours', 'Portal search: hours one copy of the course index is kept',
   'After this many hours the Portal fetches a new copy of the course index (about 1 to 2 MB compressed) on the next search.',
   'number', to_jsonb(1), 1, 24, 'hours', 6193, 'Portal', 'public.portal_search_index_version_v1', 'CF-247 s1531')
on conflict do nothing;

create or replace function public.portal_search_index_version_v1()
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
-- CF-247 s1531: the current version of the Portal's course index (a time bucket and the active course count)
declare
  v_rank smallint := security.portal_rank_v1(1);
  v_h int := greatest(coalesce(security.portal_setting_v1('search_index_hours'), 1), 1)::int;
  v_bucket bigint := floor(extract(epoch from now()) / (v_h * 3600))::bigint;
  v_n bigint := (select count(*) from catalogue.courses c where c.lifecycle_status = 'active');
begin
  return jsonb_build_object('on', coalesce((select (s.value #>> '{}')::boolean from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'search_index_on'), true),
                            'version', v_bucket::text || '-' || v_n::text, 'hours', v_h);
end $function$;
revoke all on function public.portal_search_index_version_v1() from public, anon;
grant execute on function public.portal_search_index_version_v1() to authenticated;
comment on function public.portal_search_index_version_v1() is 'CF-247 s1531: the Portal course index version (portal.search_index_hours bucket and active course count) and the switch portal.search_index_on.';

create or replace function public.portal_search_index_v1()
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
-- CF-247 s1531: a lean snapshot of the active course documents for the Portal's in-browser search (signed-in Viewer and above)
declare
  v_rank smallint := security.portal_rank_v1(1);
  v_out jsonb;
begin
  if coalesce((select (s.value #>> '{}')::boolean from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'search_index_on'), true) = false then
    return jsonb_build_object('on', false);
  end if;
  with docs as (select d.* from search.course_documents d join catalogue.courses c on c.id = d.course_id and c.lifecycle_status = 'active'),
  prov as (select provider_id, min(provider_name) as name, (row_number() over (order by provider_id) - 1)::int as ix from docs group by provider_id)
  select jsonb_build_object('on', true, 'version', (public.portal_search_index_version_v1())->>'version', 'generated_at', now(),
    'fields', jsonb_build_array('course_id', 'title', 'provider', 'country', 'level', 'field', 'states', 'delivery', 'fee', 'currency', 'intake', 'code'),
    'providers', (select jsonb_agg(jsonb_build_array(p.provider_id, p.name) order by p.ix) from prov p),
    'rows', (select jsonb_agg(jsonb_build_array(d.course_id, d.course_title, p.ix, d.country_code, d.study_level_code, d.primary_field_name, d.subdivision_codes,
                     d.delivery_modes, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency, d.earliest_intake_date, d.course_code))
               from docs d join prov p on p.provider_id = d.provider_id))
    into v_out;
  return v_out;
end $function$;
revoke all on function public.portal_search_index_v1() from public, anon;
grant execute on function public.portal_search_index_v1() to authenticated;
comment on function public.portal_search_index_v1() is 'CF-247 s1531: the lean active-course snapshot for the Portal''s in-browser instant search (signed-in only; never a public file).';

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1531_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
