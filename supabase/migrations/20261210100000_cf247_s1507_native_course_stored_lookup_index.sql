-- CF-247 s1507 (1 Dec 2026, S1-Build): the held-copy lookup of the native course-page read uses an index.
-- public.svc_native_l3_course_stored_v1 (s1503) compared pipeline.evidence_artifacts.source_url exactly; no index serves that comparison, so a page with
-- no held copy (Melbourne Polytechnic's international entry page) took 12.9 s and the worker's call timed out (read refused, nothing stored, $0).
-- Change: the lookup goes through the existing index evidence_artifacts_source_url_pattern_idx (lower(source_url)), then keeps only the same exact
-- addresses as before. The answer is the same copy; measured 6 ms for the address that took 12.9 s.
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: public.svc_native_l3_course_stored_v1 as created by 20261210070000 (s1503)
-- Retires: nothing

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if to_regclass('pipeline.evidence_artifacts_source_url_pattern_idx') is null then raise exception 'pre-check: the source URL index is missing'; end if;
end $g$;

create or replace function public.svc_native_l3_course_stored_v1(p_url text)
returns jsonb language sql stable security definer set search_path to '' as $f$
  select coalesce((
    select jsonb_build_object('evidence_id', e.id, 'source_url', e.source_url, 'storage_path', e.storage_path, 'content_hash', e.content_hash, 'captured_at', e.captured_at)
      from pipeline.evidence_artifacts e
     where lower(e.source_url) in (lower(p_url), lower(rtrim(p_url, '/')), lower(rtrim(p_url, '/') || '/'))  -- the index evidence_artifacts_source_url_pattern_idx
       and e.source_url in (p_url, rtrim(p_url, '/'), rtrim(p_url, '/') || '/')
       and e.storage_path is not null and e.content_hash is not null
       and (e.mime_type ilike 'text/html%' or e.storage_path like '%.html.gz' or e.storage_path like '%.html')
       and e.captured_at >= now() - make_interval(days => security.pipeline_num_v1('aer.stale_source_days', 90)::int)
     order by e.captured_at desc, e.id
     limit 1), '{}'::jsonb)
$f$;
revoke all on function public.svc_native_l3_course_stored_v1(text) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_stored_v1(text) to service_role;

do $p$
begin
  if (public.svc_native_l3_course_stored_v1('https://international.cit.edu.au/apply/entry_requirements')->>'evidence_id') is distinct from '74e30a5a-aa73-4e76-8f4b-3c2eb14a9338' then
    raise exception 'post-check: the CIT copy is not found as before';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
