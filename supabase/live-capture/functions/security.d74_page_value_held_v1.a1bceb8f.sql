CREATE OR REPLACE FUNCTION security.d74_page_value_held_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer, p_evidence uuid, p_sha text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with f as materialized (select case when p_kind = 'english_tests' then 'english' else p_kind end fld),
  lj as materialized (
    select j.row_number, j.reason, j.judged_at, b.job_id, d.course_id, d.sha256
      from f join pipeline.d74_row_judgements j on (j.provider_id, j.field, j.reporting_year, j.evidence_id) = (p_provider, f.fld, p_year, p_evidence)
      left join pipeline.d74_field_batches b on b.id = j.batch_id
      left join pipeline.d74_row_dispositions d on (d.batch_id, d.evidence_id, d.row_number) = (j.batch_id, j.evidence_id, j.row_number)),
  t as materialized (select min(lj.judged_at) judged_at from lj),
  cur as materialized (select rj.reader_build, security.d74_job_mapping_fp_v1(rj.id, p_provider) mapping from pipeline.reader_jobs rj where rj.id = p_job)
  select coalesce(p_sha, '') <> ''
     and exists (select from lj)
     -- every row D74 last judged on the page was admitted or already filled, for a course, from this copy
     and not exists (select from lj where lj.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED') or lj.course_id is null or lj.job_id is null
                                       or lj.sha256 is distinct from p_sha)
     -- each course's active value came from a copy with the same sha256
     and not exists (select from (select distinct lj.course_id from lj) c cross join f where not security.d74_value_from_copy_v1(c.course_id, f.fld, p_year, p_sha))
     -- judged on the same reader build and mapping version as this job
     and not exists (select from (select distinct lj.job_id from lj) pj join pipeline.reader_jobs rj on rj.id = pj.job_id cross join cur
                      where rj.reader_build is distinct from cur.reader_build or security.d74_job_mapping_fp_v1(rj.id, p_provider) is distinct from cur.mapping)
     -- no reader rule of the field (university, country or global) and no judgement setting changed since
     and not exists (select from pipeline.reader_rules r cross join f cross join t
                      where r.field in (f.fld, 'all') and (r.provider_id is null or r.provider_id = p_provider)
                        and greatest(r.created_at, coalesce(r.retired_at, r.created_at)) >= t.judged_at)
     and not exists (select from pipeline.reader_rules_country r cross join f cross join t
                      where r.field in (f.fld, 'all') and greatest(r.created_at, coalesce(r.retired_at, r.created_at)) >= t.judged_at
                        and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider))
     and not exists (select from pipeline.platform_toolset_settings s cross join f cross join t
                      where s.toolset_key = 'pipeline' and s.key like 'd74.%' and s.updated_at >= t.judged_at
                        and not (coalesce(s.unit, '') = any (security.d74_operational_units_v1()))
                        and (f.fld = 'fees' or s.key not like 'd74.fee\_level.%'))
     -- no official-link re-check of the page is waiting
     and not exists (select from pipeline.d74_official_link_rechecks o cross join f
                      where o.provider_id = p_provider and o.evidence_id = p_evidence and o.field = f.fld and o.reporting_year = p_year and o.rechecked_batch_id is null)
$function$
