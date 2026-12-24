CREATE OR REPLACE FUNCTION security.fee_source_identity_proof_v1(p_course uuid, p_source uuid, p_key text, p_fee_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_code text; v_pid uuid; v_key_code text := upper(split_part(coalesce(p_key, ''), ':', 1)); v_basis text; v_url text; v_src_pid uuid; v_read pipeline.page_identity_reads%rowtype;
begin
  if p_fee_type is distinct from 'provider_current_tuition' then return jsonb_build_object('proved', false, 'reason', 'not_tuition'); end if;
  select upper(c.course_code), c.provider_id into v_code, v_pid from catalogue.courses c where c.id = p_course;
  if v_key_code !~ '^[0-9]{6}[0-9A-Z]$' then /* s1612: the check character is a letter or a digit */ return jsonb_build_object('proved', false, 'reason', 'row_not_keyed_by_cricos'); end if;
  if v_code is distinct from v_key_code then return jsonb_build_object('proved', false, 'reason', 'cricos_differs'); end if;
  select s.provider_id into v_src_pid from pipeline.sources s where s.id = p_source and s.status = 'active';
  if v_src_pid is distinct from v_pid then return jsonb_build_object('proved', false, 'reason', 'source_not_the_provider''s'); end if;
  if not exists (select 1 from search.enrichment_source_gates g where g.source_id = p_source and g.projection_code = 'courses'
                  and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved') then
    return jsonb_build_object('proved', false, 'reason', 'source_not_approved');
  end if;
  -- s1612 (D5, ruling C17): a row of a qualified, gated official fee list keyed by the course's own CRICOS code proves identity on its own
  if exists (select 1 from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id
              where s.id = p_source and s.source_type = 'provider_fee_schedule'
                and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)) then
    return jsonb_build_object('proved', true, 'reason', 'official_list_row_by_cricos', 'cricos', v_key_code);
  end if;
  select p.basis, p.url into v_basis, v_url from pipeline.coverage_course_pages p where p.course_id = p_course and p.status = 'bound';
  if v_basis = 'cricos_code_on_page' then return jsonb_build_object('proved', true, 'reason', 'fee_list_row_by_cricos', 'cricos', v_key_code); end if;
  -- s1575: the course's own code, read on its own bound page by a trusted reader, within the setting's age
  select r.* into v_read from pipeline.page_identity_reads r
   where r.course_id = p_course and r.code = v_code and r.page_url = v_url
     and r.read_at > now() - make_interval(days => security.pipeline_num_v1('ondemand.page_identity_max_age_days', 30)::int)
   order by r.read_at desc limit 1;
  if found then
    return jsonb_build_object('proved', true, 'reason', 'fee_row_by_cricos_read_on_page', 'cricos', v_key_code, 'read_at', v_read.read_at, 'storage_path', v_read.storage_path);
  end if;
  return jsonb_build_object('proved', false, 'reason', 'course_code_not_on_its_page', 'page_basis', v_basis);
end $function$
