CREATE OR REPLACE FUNCTION security.d74_deadline_central_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2014/s2016/s2018: deadline-join.mjs (Admin #3546) in D74: course section proof plus central term date; interpretation is configuration
declare v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_sec jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb));
  v_cen jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb));
  v_pages jsonb := security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb);
  v_alias jsonb;  -- intakes.period_aliases "page phrase=calendar label": calendar label -> page term
  v_ev uuid; v_hash text; v_text text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
begin
  if v_sec = '{}'::jsonb or v_cen = '{}'::jsonb or jsonb_typeof(v_pages) is distinct from 'array'
     or jsonb_array_length(v_pages) = 0 or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  v_sec := v_sec || jsonb_build_object('date_formats', v_fmt);
  v_cen := v_cen || jsonb_build_object('date_formats', v_fmt);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  -- CF-247 s2022: the configured addresses first (materialized), then the own-host check on those pages only
  with cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from pipeline.evidence_artifacts e
     where e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p))
  select c.id, c.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from cand c
    join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
   where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output->>'text', '') is not null
   order by c.captured_at desc nulls last, t.recorded_at desc limit 1;
  if v_ev is null then return; end if;
  return query
  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
  pages as (select p.evidence_id, p.course_id, p.printed, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url
              from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               (select l.code from ref.study_levels l where l.id = c.study_level_id) lvl,  /* CF-247 s2060 */
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_cen->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_cen->>'label_split') end) x) parts
          from pages pg join catalogue.courses c on c.id = pg.course_id
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_sec->'terms') ? pt) or coalesce(v_sec->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date) end sp,
          (select array_agg(distinct ce.deadline) from unnest(r.parts) pt join cen ce on ce.term = pt and ce.start_date = r.start_date) dls,
          (select count(*) from unnest(r.parts) pt where (select count(*) from cen ce where ce.term = pt) = 1
                                                     and exists (select from cen ce where ce.term = pt and ce.start_date = r.start_date)) matched,
          (select string_agg(ce.quote, ' | ') from unnest(r.parts) pt join cen ce on ce.term = pt) cq
        from r)
  select j.evidence_id, (900000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, j.dls[1],
         left(coalesce(j.sp#>>'{proof,rows,0,quote}', '') || ' | ' || coalesce(j.cq, '') || ' [central ' || v_ev::text || ' ' || v_hash || ']', 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
           when j.sp is null then 'TERM_LABEL_UNSUPPORTED'
           when exists (select from jsonb_array_elements_text(coalesce(v_cen->'exclude_title_patterns', '[]'::jsonb)) xp where j.canonical_title ~* xp) then 'CENTRAL_ALTERNATE_DATES'
           when v_cen ? 'relative_terms' and not (coalesce(v_cen->'include_levels', '[]'::jsonb) ? coalesce(j.lvl, '')) then 'CENTRAL_LEVEL_NOT_CONFIGURED'  /* CF-247 s2060 */
           when j.sp->>'hold' is not null then 'COURSE_SECTION_' || upper(j.sp->>'hold')
           when j.matched <> cardinality(j.parts) or coalesce(cardinality(j.dls), 0) <> 1 then 'CENTRAL_TERM_MISMATCH'
           when j.dls[1] >= j.start_date then 'DEADLINE_DATE_INVALID'
           when j.dls[1] < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           else 'ROW_VERIFIED' end
    from j;
end $function$
