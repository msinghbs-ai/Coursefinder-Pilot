
-- CF-247 s2289: null when the named copy proves what the action needs. p_own true: the newest stored copy at its address prints this course's own register code and no other, and the quote
-- prints it. p_own false: it prints the code of another active course of the university and nowhere this course's own, and the quote prints that other code
declare e pipeline.evidence_artifacts; v_problem text; v_url text; v_newest uuid; o record; v_schemes text[] := security.course_register_schemes_v1(p_provider); v_text text; v_q text := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g'));
begin
  if v_q = '' then return 'QUOTE_MISSING'; end if;
  v_problem := security.delegated_quote_problem_v1(p_evidence, v_q, p_provider);
  if v_problem is not null then return v_problem; end if;
  select * into e from pipeline.evidence_artifacts x where x.id = p_evidence;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return 'COPY_OF_ANOTHER_UNIVERSITY'; end if;
  v_url := lower(rtrim(e.source_url, '/'));
  select a.id into v_newest from pipeline.evidence_artifacts a
   where lower(a.source_url) in (v_url, v_url || '/') and a.storage_path is not null and a.content_hash is not null and a.valid_to is null and coalesce(a.evidence_type, '') <> 'provider_course_page_text'
     and pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) = p_provider
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc limit 1;
  if v_newest is distinct from p_evidence then return 'COPY_NOT_THE_NEWEST_AT_ITS_ADDRESS'; end if;
  if p_own then
    select * into o from security.course_identity_outcome_v2(p_provider, p_evidence);
    if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then
      return 'COPY_DOES_NOT_PROVE_THE_COURSE_BY_ITS_OWN_CODE_ALONE (' || coalesce(o.reason, o.basis, 'no proof') || ')'; end if;
    if not exists (select 1 from catalogue.course_registrations cr where cr.course_id = p_course and cr.status = 'active' and lower(cr.scheme) = any (v_schemes)
                      and v_q ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then return 'QUOTE_DOES_NOT_PRINT_THE_OWN_CODE'; end if;
    return null;
  end if;
  select r.output->>'text' into v_text from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1;
  if exists (select 1 from catalogue.course_registrations cr where cr.course_id = p_course and lower(cr.scheme) = any (v_schemes)
                and coalesce(v_text, '') ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then return 'COPY_PRINTS_THE_OWN_CODE'; end if;
  if not exists (select 1 from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active' and c.id <> p_course
                  where cr.status = 'active' and lower(cr.scheme) = any (v_schemes) and v_q ~* ('(^|[^0-9A-Za-z])' || btrim(cr.registration_code) || '($|[^0-9A-Za-z])')) then
    return 'QUOTE_DOES_NOT_PRINT_ANOTHER_COURSES_CODE'; end if;
  return null;
end 