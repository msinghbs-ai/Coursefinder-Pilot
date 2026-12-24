CREATE OR REPLACE FUNCTION security.entry_course_payload_v1(p_course uuid, p_country text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with r as (select * from catalogue.course_entry_requirements x where x.course_id = p_course and x.status = 'active' and x.audience is distinct from 'domestic' /* s1286: international readers only */),
  s as (select r.min_entry_score, r.min_entry_score_basis from r where r.kind = 'minimum_grade' and r.min_entry_score is not null
         order by (r.audience = 'international') desc, r.updated_at desc limit 1)
  select jsonb_build_object(
    'min_score', (select s.min_entry_score from s),
    'min_score_basis', (select s.min_entry_score_basis from s),
    -- StudySearch D4 (31 Oct 2026): every admitted entry score as printed, additive; min_score and min_score_basis are unchanged
    'min_scores', coalesce((select jsonb_agg(jsonb_build_object('score', m.min_entry_score, 'basis', m.min_entry_score_basis, 'audience', m.audience,
                      'scale', m.grade_scale, 'quote', m.quote, 'source_url', m.source_url, 'as_at', m.as_at)
                    order by case m.audience when 'international' then 0 when 'all' then 1 else 2 end, m.min_entry_score_basis, m.min_entry_score, m.quote)
                  from (select distinct on (r.audience, r.min_entry_score_basis, r.min_entry_score, r.quote) r.* from r where r.min_entry_score is not null
                         order by r.audience, r.min_entry_score_basis, r.min_entry_score, r.quote, r.updated_at desc) m), '[]'::jsonb),
    'benchmark_band', (select r.benchmark_band from r where r.benchmark_band is not null and r.audience in ('international', 'all') order by r.updated_at desc limit 1),
    'prerequisites', coalesce((select jsonb_agg(jsonb_build_object('text', r.description, 'quote', r.quote) order by r.created_at) from r where r.kind = 'subject_prerequisite'), '[]'::jsonb),
    'selection_tasks', coalesce((select jsonb_agg(jsonb_build_object('text', r.description, 'quote', r.quote) order by r.created_at) from r where r.kind = 'portfolio_interview'), '[]'::jsonb),
    'requirements_note', (select string_agg(r.description, ' · ' order by r.created_at) from r where r.kind in ('override', 'general_note', 'prior_qualification', 'work_experience') or (r.kind = 'minimum_grade' and r.min_entry_score is null /* s1286: a grade with no numeric score */)),
    'resolution', case when p_country is null then null else security.entry_resolve_v1(p_course, p_country) end)
$function$
