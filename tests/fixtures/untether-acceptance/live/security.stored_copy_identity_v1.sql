CREATE OR REPLACE FUNCTION security.stored_copy_identity_v1(p_provider uuid, p_evidence uuid)
 RETURNS TABLE(course_id uuid, basis text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e record; v_f jsonb; v_t jsonb; v_codes text[]; v_titles text[]; v_text text; v_ids uuid[];
begin
  select x.id, x.content_hash, x.entity_id, x.metadata into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null or pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return; end if;
  if e.entity_id is not null and e.entity_id <> p_provider
     and not exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider) then return; end if;
  select r.output into v_f from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_f is null and v_t is null then return; end if;
  v_text := coalesce(v_t->>'text', '');
  v_codes := array(select distinct upper(btrim(k)) from (
      select jsonb_array_elements_text(case when jsonb_typeof(v_f->'cricos_codes') = 'array' then v_f->'cricos_codes' else '[]'::jsonb end) k
      union all select v_f->>'cricos'
      union all select x->>'code' from jsonb_array_elements(case when jsonb_typeof(v_t->'codes') = 'array' then v_t->'codes' else '[]'::jsonb end) x
       where coalesce(x->>'kind', 'cricos') = 'cricos') z where nullif(btrim(k), '') is not null);
  -- cricos_code
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
  if cardinality(v_ids) = 1 then return query select v_ids[1], 'cricos_code'::text; return; end if;
  if cardinality(v_ids) > 1 then return; end if;
  if cardinality(v_codes) > 0 then return; end if;  -- s1994: codes printed, none an active course here: no identity by own code or title
  -- own_code: the course's own code when it is not a CRICOS form, printed as a whole word (4 or more letters or digits)
  if v_text <> '' then
    v_ids := array(select distinct c.id from catalogue.courses c
                    where c.provider_id = p_provider and c.lifecycle_status = 'active' and length(btrim(coalesce(c.course_code, ''))) >= 4
                      and btrim(c.course_code) ~ '^[A-Za-z0-9-]+$' and not security.cricos_code_ok_v1(p_provider, upper(btrim(c.course_code)))
                      and upper(btrim(c.course_code)) in (select distinct t from regexp_split_to_table(upper(v_text), '[^A-Z0-9-]+') t where length(t) >= 4));
    if cardinality(v_ids) = 1 then return query select v_ids[1], 'own_code'::text; return; end if;
    if cardinality(v_ids) > 1 then return; end if;
  end if;
  -- exact_title: the page title (before " | ") or a level-1 heading equals one course's title, and that title is unique among the active courses
  v_titles := array(select distinct lower(regexp_replace(t, '[^[:alnum:]]', '', 'g')) from (
      select v_t->>'title' t union all select split_part(v_t->>'title', ' | ', 1)
      union all select x->>'text' from jsonb_array_elements(case when jsonb_typeof(v_t->'headings') = 'array' then v_t->'headings' else '[]'::jsonb end) x
       where coalesce((x->>'level')::int, 1) = 1) z where length(lower(regexp_replace(coalesce(t, ''), '[^[:alnum:]]', '', 'g'))) >= 6);
  if cardinality(v_titles) = 0 then return; end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                    and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = any (v_titles));
  if cardinality(v_ids) = 1 then return query select v_ids[1], 'exact_title'::text; end if;
end $function$
