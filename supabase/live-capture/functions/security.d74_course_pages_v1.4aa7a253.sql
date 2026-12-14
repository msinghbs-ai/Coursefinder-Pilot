CREATE OR REPLACE FUNCTION security.d74_course_pages_v1(p_provider uuid, p_job uuid)
 RETURNS TABLE(evidence_id uuid, output jsonb, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed text, course_id uuid, bound boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
        exists(select from catalogue.course_links l where l.course_id=identity.course_id
          and l.status='active' and l.link_type in ('official_course','official') and security.d74_same_course_page_v1(p_provider,l.url,e.source_url))) bound
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id=job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts, nullif(current_setting('cf.d74_proof_pages', true), '') pages) scope  -- gold1-fix item 3: read once per call (D74 one judgement: a scalar subquery, so the planner runs it once, not once per page)
    join catalogue.providers provider on provider.id=p_provider and provider.lifecycle_status='active'
    join ref.countries country on country.id=provider.country_id and country.iso_alpha2='AU'
    join ref.provider_types provider_type on provider_type.id=provider.provider_type_id
      and provider_type.code in ('university','university_college')
    join pipeline.reader_job_item_results result on result.job_id=job.id and result.status='ok'
    join pipeline.evidence_artifacts e on e.id=result.evidence_id
    left join lateral (
      select t.output->>'text' printed from pipeline.reader_job_results t  -- v7.2 close: the reading itself, not once per job item
      where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
        and t.status='ok' and nullif(t.output->>'text','') is not null
      order by t.recorded_at desc limit 1
    ) retained on true
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider,p_job,e.id,e.content_hash,e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t  -- v7.2 close: the reading itself; a fenced item of it is still required
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and nullif(btrim(t.output->>'text'),'') is not null
            and exists(select from pipeline.reader_job_items i where i.evidence_id=t.evidence_id and i.route=t.route
                         and i.result_reader_version=t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists(select from printed_code)
        union all
        -- s1828 (COORD-20261208-452 item 3): the university's own course code in the page address, when the job's mapping declares identity.rule
        -- course_code: the one active course whose active official link address carries the same code (exact, case ignored)
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id=l.course_id and c2.provider_id=p_provider and c2.lifecycle_status='active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists(select from printed_code) and cc.re is not null
           and l.status='active' and l.link_type in ('official_course','official')
           and exists(select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings)='array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id=p_provider and pg_input_is_valid(mm->>'mapping_version','integer')
                          and mv.version=(mm->>'mapping_version')::integer
                       where mm->>'provider_id'=p_provider::text and mv.mapping #>> '{identity,rule}'='course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re))=upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id)=1
    ) identity on true
    where job.id=p_job and job.route='fields_v1' and job.state='done'
      and (scope.pages is null or e.id = any (string_to_array(scope.pages, ',')::uuid[]))  -- CF-247 PR L: a proof chunk's pages only (unset: every page)
      and coalesce(job.finished_at,job.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id'=p_provider::text)
      -- gold1-fix item 3 (GOLD2): only the university's own pages; on a host another university shares, only pages its mapping names
      and security.provider_page_host_v1(p_provider,e.source_url)='own'
      and (not security.d74_host_in_v1(e.source_url,scope.hosts) or security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url))
$function$
