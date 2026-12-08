-- CF-247 s1860 (S1-Admin-UI, 8 Dec 2026; S1-Build S1BUILD-20261208-045 for COORD-20261208-472 item 3, approved under the Platform Admin's
--   "all yes" for S1-English-Entry's decisions; also covers S1ADMINUI-20261208-026): the Admin screens that show a provider's global
--   qualifications for a student's country (s1799: Course detail blade, Provider entry matrix, Layer 4 entry-requirement review) also show the
--   university's own statements, with the label, the quote and the source:
--   - course_statement: for an open course and a country, security.course_entry_statement_v1(course, country) (s1847), the same answer the
--     English test-set measure and the Portal read, e.g. Federation's Diplomas: "Not offered to students from India";
--   - statements: the provider's scope statements for that country (catalogue.provider_entry_scope_statements, s1847: pathway_not_offered,
--     with its study levels and whether they cover the open course) and its no-minimum statements (catalogue.provider_entry_statements,
--     s1803). Active and proposed; a proposed one is shown greyed with its held reasons. Superseded and inactive are left out.
--   Everything else in the read is unchanged (rows, counts, countries, course_rows_elsewhere, the sign-in rule and grants).
-- Replaces: public.admin_aer_global_qualifications_v1(uuid, text, uuid) (s1799, prosrc md5 b546495290d2a954f417e0aacf7d69ad), same signature.
-- Retires: nothing.
-- One read function. No table, setting, job or write path. Nothing dropped or deleted. Consumer APIs untouched (G3).

create or replace function public.admin_aer_global_qualifications_v1(p_provider uuid, p_country text default null, p_course uuid default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_rank integer := coalesce(security.current_role_rank(), 0);
  v_cc text := upper(nullif(btrim(coalesce(p_country, '')), ''));
  v_level text;  -- s1860: the open course's study level code, to say whether a scope statement covers it
begin
  if auth.uid() is null or v_rank < 1 then -- fixed: any assigned StudySearch role reads, as admin_aer
    raise exception 'assigned StudySearch role required' using errcode = '42501';
  end if;
  if p_provider is null then
    raise exception 'INVALID_INPUT: provider required' using errcode = '22023';
  end if;
  if v_cc is not null and v_cc !~ '^[A-Z]{2}$' then
    raise exception 'INVALID_INPUT: country must be a two-letter code' using errcode = '22023';
  end if;

  if p_course is not null then
    select sl.code into v_level from catalogue.courses c join ref.study_levels sl on sl.id = c.study_level_id where c.id = p_course;
  end if;

  return (
    with q as (
      select r.id, r.qualification_code, r.qualification_label, r.applicability, coalesce(r.applicable_countries, '{}'::text[]) countries,
             r.level_label, r.min_grade, r.min_value, r.grade_scale, r.conditions, r.status, r.course_id, r.course_label,
             r.source_url, left(r.quote, 300) quote, r.confidence, r.updated_at,
             a.name ref_name, a.family, a.awarding_body,
             case
               when cardinality(coalesce(r.applicable_countries, '{}'::text[])) > 0 then
                 case when v_cc is null then 'listed' when v_cc = any (r.applicable_countries) then 'yes' else 'no' end
               when lower(coalesce(r.applicability, '')) in ('global', 'all') then 'yes'
               else 'unconfirmed'
             end applies
        from catalogue.provider_qualification_requirements r
        left join ref.aer_qualifications a on a.code = r.qualification_code
       where r.provider_id = p_provider and r.status in ('active', 'proposed')
         and (case when p_course is null then r.course_id is null else (r.course_id is null or r.course_id = p_course) end)
    )
    select jsonb_build_object(
      'observed_at', now(),
      'provider_id', p_provider,
      'provider_name', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = p_provider),
      'country', v_cc,
      'country_name', (select c.name from ref.countries c where c.iso_alpha2 = v_cc),
      'course_id', p_course,
      'course_rows_elsewhere', case when p_course is null then (select count(*) from catalogue.provider_qualification_requirements r
                                 where r.provider_id = p_provider and r.course_id is not null and r.status in ('active', 'proposed')) end,
      'counts', jsonb_build_object('yes', (select count(*) from q where applies = 'yes'), 'no', (select count(*) from q where applies = 'no'),
                                   'unconfirmed', (select count(*) from q where applies = 'unconfirmed'), 'listed', (select count(*) from q where applies = 'listed')),
      'rows', coalesce((select jsonb_agg(jsonb_build_object(
                 'id', q.id, 'code', q.qualification_code, 'label', coalesce(q.ref_name, q.qualification_label, q.qualification_code),
                 'printed_label', q.qualification_label, 'family', q.family, 'awarding_body', q.awarding_body,
                 'level', q.level_label, 'min_grade', q.min_grade, 'min_value', q.min_value, 'scale', q.grade_scale,
                 'no_printed_minimum', coalesce((q.conditions->>'no_printed_minimum')::boolean, false),
                 'subject_minimums', case when jsonb_typeof(q.conditions->'subject_minimums') = 'array' then q.conditions->'subject_minimums' else '[]'::jsonb end,
                 'status', q.status, 'applicability', q.applicability, 'applicable_countries', to_jsonb(q.countries), 'applies', q.applies,
                 'reason', case q.applies
                             when 'no' then 'The provider lists this qualification only for ' || array_to_string(q.countries, ', ') || '.'
                             when 'unconfirmed' then 'Which countries this applies to is not yet read from the provider''s page.'
                             when 'listed' then 'Listed for ' || array_to_string(q.countries, ', ') || '.'
                           end,
                 'course_id', q.course_id, 'course_label', q.course_label, 'source_url', q.source_url, 'quote', q.quote,
                 'confidence', q.confidence, 'updated_at', q.updated_at)
               order by case q.applies when 'yes' then 0 when 'listed' then 1 when 'unconfirmed' then 2 else 3 end,
                        q.course_id nulls last, coalesce(q.family, q.qualification_label), q.qualification_code, q.level_label nulls first) from q), '[]'::jsonb),
      -- s1860: the answer the English measure and the Portal read for this course and country (security.course_entry_statement_v1, s1847)
      'course_statement', case when p_course is not null and v_cc is not null then security.course_entry_statement_v1(p_course, v_cc) end,
      -- s1860: the university's own statements: scope statements for this student's country (pathway_not_offered; levels named) and its
      -- no-minimum statements (s1803). Active and proposed; superseded and inactive left out. Proposed ones carry their held reasons.
      'statements', coalesce((select jsonb_agg(x.j order by x.ord, x.created_at desc) from (
          select 0 ord, s.created_at, jsonb_build_object(
                   'id', s.id, 'kind', s.kind, 'status', s.status, 'country_code', s.country_code,
                   'label', 'Not offered to students from ' || coalesce(co.name, s.country_code),
                   'levels', to_jsonb(s.level_codes),
                   'level_labels', (select coalesce(jsonb_agg(coalesce(sl.name, lc) order by o), '[]'::jsonb)
                                      from unnest(s.level_codes) with ordinality u(lc, o) left join ref.study_levels sl on sl.code = u.lc),
                   'covers_course', case when p_course is null then null else coalesce(v_level = any (s.level_codes), false) end,
                   'quote', s.quote, 'source_url', s.source_url, 'evidence_id', s.evidence_id, 'own_page', s.own_page,
                   'status_reason', s.status_reason, 'held', coalesce(s.rules->'held', '[]'::jsonb), 'updated_at', s.updated_at) j
            from catalogue.provider_entry_scope_statements s
            left join ref.countries co on co.iso_alpha2 = s.country_code
           where v_cc is not null and s.provider_id = p_provider and s.country_code = v_cc and s.status in ('active', 'proposed')
          union all
          select 1 ord, e.created_at, jsonb_build_object(
                   'id', e.id, 'kind', e.kind, 'status', e.status, 'country_code', null,
                   'label', 'No minimum published by the university',
                   'levels', '[]'::jsonb, 'level_labels', '[]'::jsonb, 'covers_course', null,
                   'quote', e.quote, 'source_url', e.source_url, 'evidence_id', e.evidence_id, 'own_page', e.own_page,
                   'status_reason', e.status_reason, 'held', coalesce(e.rules->'held', '[]'::jsonb), 'updated_at', e.updated_at) j
            from catalogue.provider_entry_statements e
           where e.provider_id = p_provider and e.status in ('active', 'proposed')
        ) x), '[]'::jsonb),
      'countries', coalesce((select jsonb_agg(jsonb_build_object('code', x.cc, 'name', coalesce(c.name, x.cc)) order by coalesce(c.name, x.cc))
                     from (select distinct m.country_code cc from catalogue.provider_entry_matrix m where m.status = 'active' and m.country_code ~ '^[A-Z]{2}$') x
                     left join ref.countries c on c.iso_alpha2 = x.cc), '[]'::jsonb)
    )
  );
end $function$;

comment on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) is
  'CF-247 s1799 (COORD-20261207-413): a provider''s global qualification requirements (IB, Cambridge, Pearson, AP and others) and, for the chosen student''s country, whether each applies (yes, no with reason, or not yet confirmed); s1860: the university''s own entry statements for that country (pathway not offered, no minimum published) with quote and source. Any StudySearch role; read only.';
revoke all on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) from public, anon;
grant execute on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) to authenticated;
