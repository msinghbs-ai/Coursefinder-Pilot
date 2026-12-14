CREATE OR REPLACE FUNCTION security.d74_link_proofs_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS TABLE(kind text, evidence_id uuid, job_id uuid, course_id uuid, url text, basis text, quote text, sha256 text, reason text, from_evidence uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with courses as materialized (
    select c.id, c.course_url, lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) t,
           coalesce(array(select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr
                           where cr.course_id = c.id and lower(cr.scheme) = 'cricos' and coalesce(cr.status, 'active') = 'active'), '{}') codes,
           exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active') has_link
      from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'),
  code_owner as materialized (  -- each CRICOS code of the university's active courses, with the one course it belongs to (null when shared)
    select x.code, case when count(distinct x.id) = 1 then min(x.id::text)::uuid end course_id
      from courses co cross join lateral (select unnest(co.codes) code, co.id) x group by x.code),
  title_owner as materialized (
    select co.t, case when count(*) = 1 then min(co.id::text)::uuid end course_id from courses co where length(co.t) >= 8 group by co.t),
  bases as materialized (select security.official_link_bases_v1(p_provider) b, security.mapping_course_code_pattern_v1(p_provider) code_re,
                               security.d74_link_rules_v1(p_provider, p_year) rules),
  prov_codes as materialized (  -- the university's own stored copies (not captured for one course): each CRICOS code each prints
    select r.evidence_id, upper(x->>'code') code
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
      cross join lateral jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
     where e.entity_id = p_provider and e.storage_path is not null and coalesce(x->>'kind', 'cricos') = 'cricos'),
  -- the work: (course, stored copy, kind)
  work_all as (
    select 'read_page'::text kind, d.course_id, d.evidence_id, 'refused'::text src, null::text lurl
      from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
     where b.provider_id = p_provider and b.field <> 'official_link' and d.reason = 'OFFICIAL_COURSE_BINDING_MISSING' and d.course_id is not null
       and b.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.link_refusal_lookback_days', 7)::integer)
       and d.course_id in (select id from courses)
    union
    select 'no_link', co.id, g.evidence_id, 'binding', null from courses co join pipeline.coverage_course_pages g on g.course_id = co.id and g.evidence_id is not null
     where not co.has_link
    union
    select 'no_link', co.id, e.id, 'entity', null from courses co join pipeline.evidence_artifacts e on e.entity_id = co.id and e.storage_path is not null
     where not co.has_link
    union
    select 'no_link', co.id, pc.evidence_id, 'provider', null
      from courses co cross join lateral unnest(co.codes) cc(code) join prov_codes pc on pc.code = cc.code
     where not co.has_link
    union
    -- an empty course_url: the active link's own stored copy, its newest stored copy with a page_text_v1 reading, or the bound page at the same address
    select 'course_url', co.id, x.evidence_id, 'link', null
      from courses co join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
      cross join lateral (
        select l.evidence_id where l.evidence_id is not null
        union
        (select e.id from pipeline.evidence_artifacts e
          where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
            and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.evidence_sha256 is not distinct from e.content_hash)
          order by e.captured_at desc nulls last limit 1)
        union
        select g.evidence_id from pipeline.coverage_course_pages g
         where g.course_id = co.id and g.evidence_id is not null and coalesce(nullif(g.candidates->>'final_url', ''), g.url) = l.url) x(evidence_id)
     where nullif(btrim(coalesce(co.course_url, '')), '') is null
    union
    -- E5 (11 Dec 2026): an active link whose stored copy has no page_text_v1 reading on its bytes (or no copy): bound again, when it proves, to the
    -- latest own-site copy of its address that has one
    select 'rebind', co.id, coalesce(l.evidence_id,
             (select e.id from pipeline.evidence_artifacts e where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
               order by e.captured_at desc nulls last, e.id limit 1)), 'link', l.url
      from courses co join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
     where not exists (select 1 from pipeline.evidence_artifacts e0
                         join pipeline.reader_job_results r on r.evidence_id = e0.id and r.route = 'page_text_v1' and r.status = 'ok'
                                                            and r.evidence_sha256 is not distinct from e0.content_hash
                        where e0.id = l.evidence_id and e0.storage_path is not null)),
  -- E5: each candidate is proven on the latest own-site copy of its address that has a page_text_v1 reading on its bytes (itself, when it is that copy)
  work_res as materialized (
    select w.kind, w.course_id, w.evidence_id raw_evidence, w.src, w.lurl, coalesce(b.id, w.evidence_id) evidence_id, (b.id is not null) has_text
      from work_all w join pipeline.evidence_artifacts e on e.id = w.evidence_id
      left join lateral (
        select e2.id from pipeline.evidence_artifacts e2
         where lower(e2.source_url) = lower(e.source_url) and e2.source_url = e.source_url and e2.storage_path is not null
           and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e2.id and r.route = 'page_text_v1' and r.status = 'ok'
                         and r.evidence_sha256 is not distinct from e2.content_hash)
         order by e2.captured_at desc nulls last, e2.id limit 1) b on true
     where w.evidence_id is not null),
  -- not judged and refused within the retry window on the same bytes
  work as (
    select w.* from work_res w join pipeline.evidence_artifacts e on e.id = w.evidence_id
     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.course_id = w.course_id and d.evidence_id = w.evidence_id and b.provider_id = p_provider and b.field = 'official_link'
                          and d.sha256 is not distinct from e.content_hash and d.reason not in ('ADMITTED', 'ROW_VERIFIED')
                          and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.link_retry_hours', 24)::integer))),
  -- the courses of this run, before any page is read: those with a readable copy first (E8: the rest wait for their page text), then refused
  -- D74 pages, links bound again (E5: every field reader takes the link's copy), courses with no link, and an empty course_url
  pick as materialized (
    select z.course_id from (select w.course_id, bool_or(w.has_text) t, min(array_position(array['read_page', 'rebind', 'no_link', 'course_url'], w.kind)) k
                               from work w group by w.course_id) z
     order by z.t desc, z.k, z.course_id limit greatest(0, coalesce(p_limit, 0))),
  -- each stored copy with its latest page_text_v1 reading on the same bytes
  pages as materialized (
    select w.kind, w.src, w.course_id, w.evidence_id, w.raw_evidence, w.lurl, e.source_url, e.content_hash, e.captured_at, rd.job_id, rd.output o,
           rd.evidence_sha256, e.storage_path,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(rd.output->'codes') = 'array' then rd.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos' and nullif(btrim(x->>'code'), '') is not null) pcodes,
           array(select lower(regexp_replace(coalesce(h, ''), '[^[:alnum:]]', '', 'g'))
                   from (select rd.output->>'title' h union all
                         select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                          where coalesce((x->>'level')::int, 1) = 1) hh where coalesce(h, '') <> '') ptitles,
           coalesce(nullif(btrim(rd.output->>'title'), ''),
                    (select x->>'text' from jsonb_array_elements(case when jsonb_typeof(rd.output->'headings') = 'array' then rd.output->'headings' else '[]'::jsonb end) x
                      where nullif(btrim(x->>'text'), '') is not null order by coalesce((x->>'level')::int, 1) limit 1)) title
      from (select distinct w.kind, w.src, w.course_id, w.evidence_id, w.raw_evidence, w.lurl from work w where w.course_id in (select pick.course_id from pick)) w
      join pipeline.evidence_artifacts e on e.id = w.evidence_id
      left join lateral (select r.job_id, r.output, r.evidence_sha256 from pipeline.reader_job_results r
                          where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          order by r.recorded_at desc limit 1) rd on true),
  -- the address the link would carry: the page's own address, or for a data copy (no title) the university's feed_page_template
  addr as (
    select p.*, case
        when p.kind = 'rebind' then p.lurl
        when p.kind = 'course_url' then (select l.url from catalogue.course_links l where l.course_id = p.course_id and l.link_type = 'official_course' and l.status = 'active'
                                          order by l.is_primary desc, (l.evidence_id = p.evidence_id) desc, l.last_verified_at desc nulls last, l.id limit 1)
        when p.title is not null then p.source_url
        else security.d74_link_feed_address_v1(p_provider, p.source_url) end link_url
      from pages p),
  judged as (
    select a.*, co.codes ccodes, co.t ct, co.course_url, co.has_link,
           -- GOLD2: the course's CRICOS printed and owned by this course alone, the university's code in the address path, the exact unique title
           case
             when cardinality(co.codes) > 0 and a.pcodes && co.codes
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'cricos_code' = any ((select b from bases)::text[]) then 'cricos_code'
             when (select code_re from bases) is not null and 'adapter_code' = any ((select b from bases)::text[])
                  and (select array_agg(ci.course_id) from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
                        where ci.provider_id = p_provider and ci.scheme = 'provider_course_code'
                          and ci.identifier = upper(substring(coalesce(substring(split_part(a.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '') from (select code_re from bases))))
                      = array[a.course_id]
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'adapter_code'
             when length(co.t) >= 8 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id and co.t = any (a.ptitles)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id)
                  and 'exact_title' = any ((select b from bases)::text[]) then 'exact_title'
             when a.kind = 'no_link' and length(co.t) >= 12 and (select o.course_id from title_owner o where o.t = co.t) = a.course_id
                  and exists (select 1 from unnest(a.ptitles) tt where tt <> co.t and position(co.t in tt) > 0)
                  and not exists (select 1 from unnest(a.pcodes) pc join code_owner o on o.code = pc where o.course_id is distinct from a.course_id) then 'partial_title'
           end basis
      from addr a join courses co on co.id = a.course_id),
  reasons as (
    select j.*, case
        when j.storage_path is null or j.content_hash is null then 'RETAINED_HASH_MISMATCH'
        when j.o is null then 'PAGE_TEXT_NOT_READ'
        when j.link_url is null then 'LINK_DATA_COPY_NO_TEMPLATE'
        else coalesce(security.d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url, coalesce(j.title, j.o->>'title', 'data copy'), j.o->>'text', cardinality(j.pcodes), p_year),
          case
            when j.basis is null then 'IDENTITY_UNPROVED'
            -- a page found only through a D74 refusal of a course that has its link, or only on a university-level copy, may be any page printing the
            -- CRICOS (an apply page, a major): it is the course's page only by the university's page of record rule (data copies: its feed template)
            when ((j.src = 'refused' and j.has_link) or (j.src = 'provider' and j.title is not null))
                 and jsonb_array_length(coalesce((select rules from bases)->'pref', '[]'::jsonb)) = 0 then 'LINK_NEEDS_PAGE_OF_RECORD'
            when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = j.course_id and m.field in ('official_url', 'course_url')) then 'MANUAL_LOCK'
            when security.page_refused_v1(j.course_id, j.link_url) then 'PAGE_REJECTED'
            when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = j.course_id
                           and i.field_code in ('official_course_url', 'official_course_link') and i.status = 'pending') then 'LAYER4_PENDING'
            when j.basis = 'partial_title' then 'LAYER4_PARTIAL_TITLE'
            when j.kind = 'course_url' and nullif(btrim(coalesce(j.course_url, '')), '') is not null then 'FIELD_ALREADY_FILLED'
            when j.kind = 'rebind' and exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.status = 'active'
                                                 and l.url = j.link_url and l.evidence_id = j.evidence_id) then 'FIELD_ALREADY_FILLED'
            when j.kind in ('read_page', 'no_link') and exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url) then
              case when exists (select 1 from catalogue.course_links l where l.course_id = j.course_id and l.link_type = 'official_course' and l.url = j.link_url and l.status = 'active')
                   then 'FIELD_ALREADY_FILLED' else 'LINK_HELD' end
            when j.kind in ('read_page', 'no_link') and security.course_link_hold_basis_v1(j.course_id, 'official_course', j.link_url, null) is not null then 'LINK_HELD'
            else 'ROW_VERIFIED' end) end reason
      from judged j)
  -- one row a course and kind: the best basis, the page of record, the newest copy
  select r.kind, r.evidence_id, r.job_id, r.course_id, r.link_url, r.basis,
         case r.basis when 'cricos_code' then (select string_agg(c, ' ') from unnest(r.pcodes) c where c = any (r.ccodes))
                      when 'adapter_code' then coalesce(substring(split_part(r.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), r.link_url)
                      else coalesce(r.title, r.o->>'title') end,
         r.content_hash, r.reason, r.raw_evidence
    from (select r.*, row_number() over (partition by r.course_id, r.kind, case when r.kind = 'rebind' then r.link_url end
                                          order by (r.reason in ('ROW_VERIFIED', 'LAYER4_PARTIAL_TITLE')) desc,
                                                   array_position(array['cricos_code', 'adapter_code', 'exact_title', 'partial_title'], r.basis) nulls last,
                                                   r.captured_at desc nulls last, r.evidence_id) rn
            from reasons r) r
   where r.rn = 1
   order by array_position(array['read_page', 'rebind', 'no_link', 'course_url'], r.kind), (r.reason = 'ROW_VERIFIED') desc, r.course_id
   limit greatest(0, coalesce(p_limit, 0))
$function$
