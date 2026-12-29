CREATE OR REPLACE FUNCTION security.intake_page_wording_v2(p_course uuid, p_evidence uuid, p_url text)
 RETURNS TABLE(wording text, source text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_gurl text; v_final text; v_ctx jsonb; v_match boolean := false; v_page text; v_fill text; v_src text;
  v_prov uuid; v_labels text; v_hash text; v_signed text;
begin
  -- the course's stored page (one row a course)
  select g.url, g.candidates->>'final_url', g.candidates->'intake_context' into v_gurl, v_final, v_ctx
    from pipeline.coverage_course_pages g where g.course_id = p_course;
  if found then
    if v_gurl = p_url or v_final = p_url then v_match := true;
    -- 12 Nov 2026 (F-INT): the same page with or without its trailing slash, or on another of the provider's own hosts (looked up only when needed)
    elsif v_gurl = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]) then v_match := true;
    end if;
  end if;
  if v_match then
    v_page := (select string_agg(x, ' | ') from jsonb_array_elements_text(case when jsonb_typeof(v_ctx) = 'array' then v_ctx else '[]'::jsonb end) x);
  end if;
  if v_page is not null then
    v_src := 'intake_context';
  else
    -- CF-247 s2236 (release 407 §1): no stored wording, so the label lines of the signed page text of this intake's own copy (same evidence, same
    -- content hash; no other copy). The labels are configuration (intakes.wording_label_patterns); no label: no wording, a gap as before.
    select co.provider_id into v_prov from catalogue.courses co where co.id = p_course;
    v_labels := security.mapping_autobuild_alt_v1(security.reader_rule_v1(v_prov, 'intakes', 'wording_label_patterns', '[]'::jsonb));
    if v_labels is not null and p_evidence is not null then
      select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = p_evidence;
      select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_signed from pipeline.reader_job_results t
       where t.evidence_id = p_evidence and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
      v_page := security.intake_wording_signed_lines_v1(v_signed, v_labels, security.pipeline_num_v1('intake_dates.wording_lines_after_label', 1)::int);
      if v_page is not null then v_src := 'signed_text'; end if;
    end if;
  end if;
  v_fill := (select string_agg(f.quote, ' | ') from pipeline.field_enrich_items f
              where f.course_id = p_course and f.field = 'intakes' and f.state = 'filled' and f.evidence_id = p_evidence and nullif(btrim(f.quote), '') is not null);
  wording := case when v_page is null then v_fill when v_fill is null then v_page else v_page || ' | ' || v_fill end;
  source := case when v_page is not null then v_src when v_fill is not null then 'filled_quote' end;
  return next;
end
$function$
