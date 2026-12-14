CREATE OR REPLACE FUNCTION security.d74_job_rules_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- PR J: the job's reader build; every ok reading of this provider in it must carry a d74_proof block on one rules_sha for the reporting year (part 2
  -- fields: of proof version 2 or later), and every candidate row of the field must be portable (covered = readings)
  select jsonb_build_object('reader_build', (select j.reader_build from pipeline.reader_jobs j where j.id = p_job),
    'readings', count(*),
    'covered', case when count(*) filter (where c.nonportable) = 0
                    then count(*) filter (where r.output -> 'd74_proof' ->> 'year' = p_year::text
                                            and (p_field in ('fees', 'english') or coalesce(r.output -> 'd74_proof' ->> 'version', '') not in ('', 'd74-proof-v1'))) else 0 end,
    'rules_sha', min(r.output -> 'd74_proof' ->> 'rules_sha'), 'rules_shas', count(distinct r.output -> 'd74_proof' ->> 'rules_sha'))
    from pipeline.reader_job_item_results r
    join pipeline.evidence_artifacts e on e.id = r.evidence_id and (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
      or security.provider_page_host_v1(p_provider, e.source_url) = 'own')  -- CF-247 s1899: every page D74 proves for this provider (its own host), linked to it or not
    left join lateral (
      select bool_or(not x.portable) nonportable from (
        select c.portable from pipeline.d74_proved_candidates c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
           and c.field = p_field and c.reporting_year = p_year
        union all
        select c.portable from pipeline.d74_proved_rows c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
           and c.field = p_field and c.reporting_year = p_year) x) c on true
   where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
$function$
