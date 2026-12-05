-- CF-247 s1670 (S2-Build, 6 Dec 2026; COORD-20261206-199 (UQ fees; C84), COORD-20261206-201 (FIB-033 item 1)): duration-aware fees find the course;
--   a sample-only qualification reads on-demand captures; qualification pages for a new view; the page_label year source.
--   (a) Found: s1656's basis-aware compare took a page's course duration from evidence_artifacts.entity_id, which is null on source snapshots and
--       the provider on on-demand captures, so the full-time years were never known (UQ v5: 37 sub-year rows such as 30,476 annual against a live
--       total of 15,238 for 26 weeks stayed disagreements; fee_basis_agree 0). qualify_v2 now carries each page's course (the pilot page's course,
--       or the admitted value's course) and takes the duration from it. The rule itself is unchanged (total = annual × years, both ways).
--   (b) sample_only (C81) took only pages whose evidence names a course; on-demand captures name the provider. It now takes the job's pages whose
--       evidence names the provider or one of its courses.
--   (c) New security.mapping_qualify_pages_v2(provider, version): when a mapping reads a view other than the stored fee evidence (CQU
--       ?audience=INTERNATIONAL, SCU /2027/), its qualification pages are the stored HTML pages that match the version's url_pattern (and its
--       page_view.query, when set) on the provider's hosts, the latest capture of each address, at most mapping.qualify_pages_max; for use with
--       baseline sample_only. security.mapping_qualify_pages_v1 is unchanged.
--   (d) security.uni_adapter_mapping_check_v1 accepts year_context source 'page_label' (C84): a label regex naming {year} and the quoted label as
--       printed. The reader reads it from the page text, as it reads 'text'.
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 f7537ae5…), security.uni_adapter_mapping_check_v1 (md5 f227865e…), in place: exact
--   replacements, each found once.
-- Retires: the course duration taken from evidence entity_id.
-- New function (c). No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like 'f7537ae5%' then raise exception 's1670 pre-check: qualify_v2'; end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) not like 'f227865e%' then raise exception 's1670 pre-check: mapping check'; end if;
end $pre$;

do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$    select res.evidence_id, res.output o, e.metadata->'parsed' pv
$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1670: pilot branch not found once'; end if;
  d := replace(d, o, $n$    select res.evidence_id, res.output o, e.metadata->'parsed' pv, c.id course_id  -- s1670: the page's course
$n$);
  o := $o$    select res.evidence_id, res.output o, b.pv
$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1670: admitted branch not found once'; end if;
  d := replace(d, o, $n$    select res.evidence_id, res.output o, b.pv, k.cs[1] course_id  -- s1670: the admitted value's course
$n$);
  o := $o$                   from pipeline.evidence_artifacts ea join catalogue.courses co on co.id = ea.entity_id where ea.id = x.evidence_id and co.duration_value > 0) fy$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1670: duration lookup not found once'; end if;
  d := replace(d, o, $n$                   from catalogue.courses co where co.id = x.course_id and co.duration_value > 0) fy$n$);
  o := $o$    with pg as (select res.evidence_id, res.output o from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                  join catalogue.courses c on c.id = e.entity_id where res.job_id = p_job and res.status = 'ok' and c.provider_id = p_provider),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1670: sample pages not found once'; end if;
  d := replace(d, o, $n$    with pg as (select res.evidence_id, res.output o from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                 where res.job_id = p_job and res.status = 'ok'  -- s1670: on-demand captures name the provider
                   and (e.entity_id = p_provider or exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider))),$n$);
  execute d;
end $q$;

do $c$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure); o text;
begin
  o := $o$        if coalesce(x->>'source', '') not in ('text', 'url') then v_err := v_err || 'year_context: source is text or url'::text;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1670: year_context source not found once'; end if;
  d := replace(d, o, $n$        if coalesce(x->>'source', '') not in ('text', 'url', 'page_label') then v_err := v_err || 'year_context: source is text, url or page_label'::text;
        elsif x->>'source' = 'page_label' and coalesce(btrim(x->>'quote'), '') = '' then v_err := v_err || 'year_context: page_label carries the quoted label (C84)'::text;  -- s1670$n$);
  execute d;
end $c$;

create or replace function security.mapping_qualify_pages_v2(p_provider uuid, p_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_pat text; v_q text; v_max int := security.pipeline_num_v1('mapping.qualify_pages_max', 300)::int; v_pages jsonb; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select nullif(v.mapping->>'url_pattern', ''), nullif(v.mapping->'page_view'->>'query', '') into v_pat, v_q
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  if v_pat is null then raise exception 'INVALID_INPUT: the version has no url_pattern' using errcode = '22023'; end if;
  -- the latest stored HTML capture of each address that fits the version's course-page pattern (and its view query), on the provider's hosts
  select coalesce(jsonb_agg(z.id order by z.u), '[]'::jsonb), count(*) into v_pages, v_n from (
    select distinct on (lower(regexp_replace(e.source_url, '#.*$', ''))) e.id, lower(regexp_replace(e.source_url, '#.*$', '')) u
      from (select p_provider id union all select c.id from catalogue.courses c where c.provider_id = p_provider) ents
      join pipeline.evidence_artifacts e on e.entity_id = ents.id  -- the provider's own captures and its courses' pages
     where e.storage_path is not null and e.mime_type = 'text/html' and e.content_hash ~ '^[0-9a-f]{64}$'
       and e.source_url ~* v_pat and (v_q is null or position(lower(v_q) in lower(e.source_url)) > 0)
       and exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h
                    where lower(substring(e.source_url from '^https?://([^/?#:]+)')) = h or lower(substring(e.source_url from '^https?://([^/?#:]+)')) like '%.' || h)
     order by lower(regexp_replace(e.source_url, '#.*$', '')), e.captured_at desc nulls last, e.created_at desc
     limit v_max) z;
  return jsonb_build_object('provider_id', p_provider, 'version', p_version, 'url_pattern', v_pat, 'view_query', v_q, 'pages', v_pages, 'count', v_n, 'max', v_max,
                            'baseline', 'sample_only');
end $function$;
comment on function security.mapping_qualify_pages_v2(uuid, integer) is
  'CF-247 s1670 (FIB-033): qualification pages for a mapping that reads a new view: the latest stored HTML capture of each address fitting the version''s url_pattern (and page_view.query), for baseline sample_only';
revoke all on function security.mapping_qualify_pages_v2(uuid, integer) from public, anon, authenticated;
grant execute on function security.mapping_qualify_pages_v2(uuid, integer) to service_role;
