-- CF-247 s1527 (S1-Build; S1 consolidated prompt 2 Dec 2026 05:18 AEDT, Step 1; Platform Admin answers 05:2x: logos collected and stored,
-- monogram when none; match % = search relevance with the student country's entry fit).
-- 1. Provider logos for the Portal. The logos are already held: 2,027 providers have an approved primary logo in catalogue.provider_assets
--    (private bucket provider-assets, signed by the provider-asset-access edge function); catalogue.providers.logo_url is unused.
--    public.svc_provider_asset_access_by_ids_v1 gives the primary logo of the providers of up to a page of courses or providers, for the edge
--    function to sign (service role only), so every Portal tile, the comparison and both proposal templates can show it.
-- 2. public.portal_match_signals_v1: for up to portal.match_signals_max courses and one student country, the entry outcome the country
--    resolution gives (security.entry_resolve_v1, unchanged: published minimum, course override, or contact the provider). The Portal blends it
--    with search relevance into the round match % pill; it is not an eligibility assessment.
-- 3. Settings (G2): portal.match_pill (show the pill) and portal.match_signals_max.
-- G1: no job. G3: not the consumer API (api.website_v2_provider_logo and website_v2_providers unchanged); 75/48 checked. Locks and cron checked.
-- Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new functions

create temp table s1527_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if to_regprocedure('security.entry_resolve_v1(uuid,text)') is null then raise exception 'pre-check: entry_resolve_v1 missing'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'match_pill', 'Portal: show the match % pill on course results',
   'The round match % on each course card and list row: search relevance, raised or lowered by whether the student country has a published entry rule for the course. It is not an eligibility assessment.',
   'boolean', to_jsonb(true), null, null, null, 6190, 'Portal', 'portal app (Courses), public.portal_match_signals_v1', 'CF-247 s1527 (S1 consolidated prompt 2 Dec 2026, Step 1.3)'),
  ('portal', 'match_signals_max', 'Portal: courses checked for the student country fit at a time',
   'How many result courses one request checks against the student country (about 25 ms a course).',
   'number', to_jsonb(60), 10, 120, 'courses', 6191, 'Portal', 'public.portal_match_signals_v1', 'CF-247 s1527')
on conflict do nothing;

create or replace function public.svc_provider_asset_access_by_ids_v1(p_course_ids uuid[] default '{}', p_provider_ids uuid[] default '{}')
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s1527: the approved primary logo of the providers of the given courses and providers (the edge function signs each file once)
  with ids as (
    select c.id as course_id, c.provider_id from catalogue.courses c where c.id = any (coalesce(p_course_ids, '{}'))
    union all
    select null::uuid, p.id from catalogue.providers p where p.id = any (coalesce(p_provider_ids, '{}'))),
  logo as (
    select distinct on (a.provider_id) a.provider_id, a.id as provider_asset_id, a.storage_path, a.mime_type, a.content_hash
      from catalogue.provider_assets a
     where a.provider_id in (select provider_id from ids) and a.is_primary and a.status = 'approved' and a.asset_type in ('logo', 'logo_light')
     order by a.provider_id, (a.asset_type = 'logo') desc, a.verified_at desc nulls last)
  select coalesce(jsonb_agg(jsonb_build_object('course_id', i.course_id, 'provider_id', i.provider_id, 'provider_asset_id', l.provider_asset_id,
                                               'storage_path', l.storage_path, 'mime_type', l.mime_type, 'content_hash', l.content_hash)), '[]'::jsonb)
    from ids i left join logo l on l.provider_id = i.provider_id
$function$;
revoke all on function public.svc_provider_asset_access_by_ids_v1(uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.svc_provider_asset_access_by_ids_v1(uuid[], uuid[]) to service_role;
comment on function public.svc_provider_asset_access_by_ids_v1(uuid[], uuid[]) is 'CF-247 s1527: the approved primary logo for each given course''s provider and each given provider, for provider-asset-access to sign (service role only).';

create or replace function public.portal_match_signals_v1(p_args jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
-- CF-247 s1527: the student-country entry fit of a page of result courses, for the match % pill (no assessment; the resolution is unchanged)
declare
  v_rank smallint := security.portal_rank_v1(1);
  v_max int := greatest(coalesce(security.portal_setting_v1('match_signals_max'), 60), 1);
  v_cc text := upper(nullif(btrim(coalesce(p_args->>'country', '')), ''));
  v_ids uuid[];
begin
  if v_cc is not null and v_cc !~ '^[A-Z]{2}$' then raise exception 'INVALID_INPUT: country is a two-letter code' using errcode = '22023'; end if;
  begin
    v_ids := array(select distinct x::uuid from jsonb_array_elements_text(case when jsonb_typeof(p_args->'course_ids') = 'array' then p_args->'course_ids' else '[]'::jsonb end) x limit v_max);
  exception when invalid_text_representation then raise exception 'INVALID_INPUT: course_ids are course ids' using errcode = '22023';
  end;
  if v_cc is null or cardinality(v_ids) = 0 then return jsonb_build_object('country', v_cc, 'items', '[]'::jsonb); end if;
  return jsonb_build_object('country', v_cc, 'items', coalesce((
    select jsonb_agg(jsonb_build_object('course_id', c.id, 'outcome', r.j->>'outcome', 'rule', r.j->>'rule'))
      from catalogue.courses c cross join lateral (select security.entry_resolve_v1(c.id, v_cc) as j) r
     where c.id = any (v_ids) and c.lifecycle_status = 'active'), '[]'::jsonb));
end $function$;
revoke all on function public.portal_match_signals_v1(jsonb) from public, anon;
grant execute on function public.portal_match_signals_v1(jsonb) to authenticated;
comment on function public.portal_match_signals_v1(jsonb) is 'CF-247 s1527: for a page of result courses and the student country, the entry outcome of security.entry_resolve_v1 (published minimum, override or contact the provider), used by the Portal match % pill.';

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); x jsonb;
begin
  select * into b from s1527_before;
  x := public.svc_provider_asset_access_by_ids_v1(array(select a.provider_id from catalogue.provider_assets a where a.is_primary and a.status = 'approved' limit 0), array(select a.provider_id from catalogue.provider_assets a where a.is_primary and a.status = 'approved' limit 3));
  if jsonb_array_length(x) <> 3 or exists (select 1 from jsonb_array_elements(x) e where e->>'storage_path' is null) then raise exception 'post-check: logo descriptors %', x; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
