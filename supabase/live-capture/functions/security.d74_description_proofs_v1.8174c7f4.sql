CREATE OR REPLACE FUNCTION security.d74_description_proofs_v1(p_provider uuid, p_limit integer)
 RETURNS TABLE(course_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, description text, sentences jsonb, reason text, detail text, spans jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with courses as materialized (
    select c.id from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is null),
  cand as materialized (
    -- the latest own-site copy of each active official link address that has a description_summary_v1 reading on its bytes
    select distinct on (co.id) co.id course_id, l.url, x.evidence_id, x.content_hash, x.job_id, x.output, x.storage_path
      from courses co
      join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
      cross join lateral (
        select e.id evidence_id, e.content_hash, e.storage_path, e.captured_at, r.job_id, r.output
          from pipeline.evidence_artifacts e
          join lateral (select r.job_id, r.output from pipeline.reader_job_results r
                         where r.evidence_id = e.id and r.route = 'description_summary_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                         order by r.recorded_at desc limit 1) r on true
         where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
         order by e.captured_at desc nulls last, e.id limit 1) x
     order by co.id, l.is_primary desc, x.captured_at desc nulls last),
  work as (
    select c.* from cand c
     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.course_id = c.course_id and d.evidence_id = c.evidence_id and b.provider_id = p_provider and b.field = 'description'
                          and d.sha256 is not distinct from c.content_hash and d.reason not in ('ADMITTED', 'ROW_VERIFIED')
                          and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.description_retry_hours', 24)::integer))
     order by c.course_id limit greatest(0, coalesce(p_limit, 0))),
  judged as (
    select w.*, nullif(btrim(w.output->>'text'), '') txt,
           case when jsonb_typeof(w.output->'sentences') = 'array' then w.output->'sentences' else '[]'::jsonb end sents,
           (select t.output from pipeline.reader_job_results t where t.evidence_id = w.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                                                                and t.evidence_sha256 is not distinct from w.content_hash order by t.recorded_at desc limit 1) pt
      from work w),
  checked as (
    select j.*,
           case when j.txt is null then null else security.cdesc_machine_text_check_v1(p_provider, j.txt, j.sents) end policy,
           case when j.txt is null then null else security.description_text_check_v1('course', j.txt) end shape
      from judged j)
  select k.course_id, k.evidence_id, k.job_id, k.url, k.content_hash, k.txt, k.sents,
         case
           when k.storage_path is null or k.content_hash is null then 'RETAINED_HASH_MISMATCH'
           when security.provider_page_host_v1(p_provider, k.url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
           when k.txt is null or jsonb_array_length(k.sents) = 0 then 'DESCRIPTION_NO_SENTENCES'
           when k.pt is null or coalesce(k.pt->>'text', '') = '' then 'PAGE_TEXT_NOT_READ'
           when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = k.course_id and m.field in ('description', 'all')) then 'MANUAL_LOCK'
           when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k.course_id
                          and i.field_code = 'course_description_first_read' and i.status = 'pending') then 'LAYER4_PENDING'
           -- every sentence carries the reader's on-page result; every span the reading cites is printed on the same stored copy's page text; every
           -- claim cites only those spans (a sentence's quote is a window joined from its spans, so the spans are what is checked)
           when jsonb_typeof(k.output->'cited_spans') is distinct from 'array' or jsonb_array_length(k.output->'cited_spans') = 0
             or exists (select 1 from jsonb_array_elements(k.sents) s where (s->>'on_page')::boolean is distinct from true)
             or exists (select 1 from jsonb_array_elements(k.output->'cited_spans') x
                         where not coalesce(security.gdam_printed_v1(k.pt->>'text', x->>'exact_text'), false))
             or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(k.output->'claims') = 'array' then k.output->'claims' else '[]'::jsonb end) c
                          cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c->'evidence_ids') = 'array' then c->'evidence_ids' else '[]'::jsonb end) eid
                         where not exists (select 1 from jsonb_array_elements(k.output->'cited_spans') x where x->>'id' = eid)) then
             case when coalesce((k.pt->>'text_truncated')::boolean, false) then 'PAGE_TEXT_TRUNCATED' else 'QUOTE_NOT_ON_PAGE' end
           when k.policy is not null then 'DESCRIPTION_POLICY'
           when not coalesce((k.shape->>'ok')::boolean, false) then 'DESCRIPTION_SHAPE'
           when exists (select 1 from catalogue.courses o where o.provider_id = p_provider and o.id <> k.course_id and o.lifecycle_status = 'active'
                          and lower(btrim(o.description)) = lower(k.txt)) then 'DUPLICATE_TEXT'
           else 'ROW_VERIFIED' end,
         coalesce(k.policy, case when not coalesce((k.shape->>'ok')::boolean, true) then k.shape->>'problems' end),
         case when jsonb_typeof(k.output->'cited_spans') = 'array' then k.output->'cited_spans' else '[]'::jsonb end
    from checked k
$function$
