CREATE OR REPLACE FUNCTION security.course_v3_fields_v1(p_item jsonb, p_course uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_load text; v_reason text; v_provider uuid; v_cc text; v_load_src text; v_load_ev uuid;
begin
  if p_item is null or jsonb_typeof(p_item) <> 'object' then return p_item; end if;
  select c.study_load, c.empty_reason_code, c.provider_id, c.study_load_source, c.study_load_evidence_id into v_load, v_reason, v_provider, v_load_src, v_load_ev from catalogue.courses c where c.id = p_course;
  v_cc := upper(nullif(btrim(coalesce(p_item->>'country_code', '')), ''));
  if jsonb_typeof(p_item->'campuses') = 'array' then
    p_item := jsonb_set(p_item, '{campuses}', (select coalesce(jsonb_agg(case when jsonb_typeof(k) = 'object' then k || jsonb_build_object('locality',
                  case when v_cc is not null and nullif(btrim(coalesce(k->>'postcode', '')), '') is not null then security.destination_locality_for_postcode_v1(v_cc, k->>'postcode') end,
                  -- 20261119042000 (PR D): why the campus is primary (the provider's primary campus at this postcode and city)
                  'primary_basis', case when coalesce((k->>'is_primary')::boolean, false) then
                    (select c.primary_basis from catalogue.campuses c where c.provider_id = v_provider and c.is_primary
                        and c.postcode is not distinct from nullif(btrim(coalesce(k->>'postcode', '')), '')
                        and lower(btrim(coalesce(c.city, ''))) = lower(btrim(coalesce(k->>'city', ''))) order by c.id limit 1) end)
                  else k end order by o), '[]'::jsonb) from jsonb_array_elements(p_item->'campuses') with ordinality t(k, o)));
  end if;
  if jsonb_typeof(p_item->'provider') = 'object' then
    p_item := jsonb_set(p_item, '{provider,accreditations}', security.provider_accreditations_v3_v1(v_provider));
    p_item := jsonb_set(p_item, '{provider,accreditation_crown}', coalesce(to_jsonb(security.provider_accreditation_crown_v1(v_provider)), 'null'::jsonb));  -- s798 B1
  end if;
  -- s798 B4: the grades held for each English requirement, as held (null when none is held; never derived from a number)
  if p_course is not null and jsonb_typeof(p_item->'english_requirements') = 'array' then
    p_item := jsonb_set(p_item, '{english_requirements}', (select coalesce(jsonb_agg(case when jsonb_typeof(e) = 'object' then e || coalesce((
        select jsonb_build_object('score_grade', r.score_grade, 'subtest_grades', r.subtest_grades,
                 -- s2330: the score held for each of the four skills, null where a skill's is not held; null when none is
                 'subtest_scores', case when jsonb_typeof(r.component_scores) = 'object' then (select case when count(z.v) > 0 then jsonb_object_agg(z.k, z.v) end
                   from (select k, case when jsonb_typeof(r.component_scores->k) = 'number' then r.component_scores->k end v from unnest(string_to_array('listening reading speaking writing', ' ')) k) z) end)
          from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id
         where r.course_id = p_course and r.status = 'active' and t.code = e->>'test_code'
         order by (r.overall_score is not distinct from case when jsonb_typeof(e->'min_overall_score') = 'number' then (e->>'min_overall_score')::numeric end) desc, r.id
         limit 1), jsonb_build_object('score_grade', null, 'subtest_grades', null, 'subtest_scores', null)) else e end order by o), '[]'::jsonb)
      from jsonb_array_elements(p_item->'english_requirements') with ordinality x(e, o)));
  end if;
  return p_item || jsonb_build_object('study_load', v_load, 'empty_reason_code', v_reason,
    'study_load_basis', case when v_load is null then null when v_load_src = 'register' and v_load_ev is null then 'register_rule' else v_load_src end);  -- s797/s798
end $function$
