-- CF-247 s1503 (1 Dec 2026, S1-Build single engineering channel): native module native-l3-course-page reads the stored artifact first.
-- The Standing Authority Charter (23 Nov 2026, Tier 1) reads the stored artifact first and makes a $0 direct read only of a page with no stored copy.
-- s1501's worker mode always read the linked entry-requirements page directly. For CIT 108479H the page is held (stored 10 Nov 2026) but the site
-- answers a direct read with HTTP 403, so the read was refused although its copy was in hand (read ac2d042a, $0, no bypass).
-- Change: public.svc_native_l3_course_stored_v1 returns the newest copy of the linked page held as HTML within aer.stale_source_days (the same
-- freshness the intake verifier uses to resolve a proof); worker v1.0.81 reads that copy and makes a direct read only when none is held. A blocked or
-- challenged site is never bypassed.
-- G1: no job. G2: no new value (aer.stale_source_days is the existing setting). G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: nothing (the worker mode's read order changes in coverage-sweep v1.0.81)
-- Retires: nothing

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if to_regclass('pipeline.native_l3_course_reads') is null then raise exception 'pre-check: s1501 is required'; end if;
end $g$;

create or replace function public.svc_native_l3_course_stored_v1(p_url text)
returns jsonb language sql stable security definer set search_path to '' as $f$
  select coalesce((
    select jsonb_build_object('evidence_id', e.id, 'source_url', e.source_url, 'storage_path', e.storage_path, 'content_hash', e.content_hash, 'captured_at', e.captured_at)
      from pipeline.evidence_artifacts e
     where e.source_url in (p_url, rtrim(p_url, '/'), rtrim(p_url, '/') || '/')
       and e.storage_path is not null and e.content_hash is not null
       and (e.mime_type ilike 'text/html%' or e.storage_path like '%.html.gz' or e.storage_path like '%.html')
       and e.captured_at >= now() - make_interval(days => security.pipeline_num_v1('aer.stale_source_days', 90)::int)
     order by e.captured_at desc, e.id
     limit 1), '{}'::jsonb)
$f$;
revoke all on function public.svc_native_l3_course_stored_v1(text) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_stored_v1(text) to service_role;
comment on function public.svc_native_l3_course_stored_v1(text) is 'CF-247 s1503: the newest HTML copy of a page held within aer.stale_source_days (native course-page read: the stored artifact first, Charter Tier 1); {} when none is held.';

do $p$
begin
  if (public.svc_native_l3_course_stored_v1('https://international.cit.edu.au/apply/entry_requirements')->>'evidence_id') is null then
    raise notice 's1503: the CIT copy is no longer held within the freshness period';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
  if pg_catalog.has_function_privilege('anon', 'public.svc_native_l3_course_stored_v1(text)'::regprocedure, 'execute') then raise exception 'post-check: anon can execute'; end if;
end $p$;
