CREATE OR REPLACE FUNCTION security.entry_resolve_v1(p_course uuid, p_country text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c record; v_cc text := upper(btrim(coalesce(p_country, ''))); v_levels uuid[]; v_band text; v_rows jsonb; v_note text;
        v_sector text; v_sectors text[]; v_want text;
begin
  if v_cc !~ '^[A-Z]{2}$' or not exists (select 1 from ref.countries k where k.iso_alpha2 = v_cc) then
    raise exception 'INVALID_INPUT: edu_country must be a known ISO 3166 alpha-2 country code' using errcode = '22023';
  end if;
  select x.id, x.provider_id, x.study_level_id, l.short_code into c from catalogue.courses x left join ref.study_levels l on l.id = x.study_level_id where x.id = p_course;
  if c.id is null then raise exception 'INVALID_INPUT: course not found' using errcode = '22023'; end if;
  -- the course's level and the matrix levels the setting treats as the same (entry.level_equivalents, "BH=BA")
  v_levels := array_remove(array[c.study_level_id] || array(
                select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                  join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2)
                 where split_part(p, '=', 1) = c.short_code), null);
  -- s1387: the course's proven sector, and the sectors the provider's level-matching rows name. A sector row applies only to
  -- its own sector; with no proven sector it applies only when no row of another sector also matches ('-' matches nothing).
  v_sector := security.course_sector_v1(c.id);
  select array_agg(distinct security.entry_label_sector_v1(m.level_label)) filter (where security.entry_label_sector_v1(m.level_label) is not null)
    into v_sectors from catalogue.provider_entry_matrix m
   where m.provider_id = c.provider_id and m.status = 'active' and m.course_id is null
     and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels);
  v_want := coalesce(v_sector, case when coalesce(cardinality(v_sectors), 0) > 1 then '-' end);
  -- 1 a course override (audience international or all; this country or none)
  select jsonb_agg(jsonb_build_object('text', r.description, 'min_grade', r.min_grade, 'min_score', r.min_entry_score, 'min_score_basis', r.min_entry_score_basis,
                                      'quote', r.quote, 'as_at', r.as_at, 'case_by_case', r.min_grade is null and r.min_entry_score is null, /* CF-247 D5: course-page rows hold no scale */ 'scale_stated', null::boolean) order by r.created_at)
    into v_rows from catalogue.course_entry_requirements r left join ref.countries k on k.id = r.country_id
   where r.course_id = c.id and r.status = 'active' and r.kind = 'override' and r.audience in ('international', 'all') and (r.country_id is null or k.iso_alpha2 = v_cc);
  if v_rows is not null then
    return jsonb_build_object('country', v_cc, 'step', 1, 'rule', 'course_override', 'rows', v_rows,
      'outcome', case when exists (select 1 from jsonb_array_elements(v_rows) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
  end if;
  -- 2 a per-course matrix row for the country; 3 the band ladder; 4 the provider minimum (active rows only, never proposed or quarantined)
  for i in 2 .. 4 loop
    if i = 3 then
      select r.benchmark_band into v_band from catalogue.course_entry_requirements r
       where r.course_id = c.id and r.status = 'active' and r.benchmark_band is not null and r.audience in ('international', 'all') order by r.updated_at desc limit 1;
      if v_band is null then continue; end if;
    end if;
    select jsonb_agg(jsonb_build_object('qualification', m.qualification_name, 'study_level', m.level_label, 'min_grade', m.min_grade, 'scale', m.grade_scale,
                                        'band', m.benchmark_band, 'conditions', m.conditions, 'quote', m.quote, 'as_at', m.as_at, 'edition', m.edition,
                                        'case_by_case', m.min_grade is null or m.grade_scale is not distinct from 'none', /* CF-247 D5 (decision A4): additive; true stated scale, false printed grade with no stated scale, null case by case */ 'scale_stated', case when m.min_grade is null or m.grade_scale = 'none' then null else m.grade_scale is not null end) order by m.qualification_name, m.level_label)
      into v_rows from catalogue.provider_entry_matrix m
     where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc
       and case i when 2 then m.course_id = c.id
                  when 3 then m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels)
                  else m.course_id is null and m.matrix_kind = 'provider_minimum' and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels) end
       and (i = 2 or security.entry_label_sector_v1(m.level_label) is null
            or security.entry_label_sector_v1(m.level_label) = coalesce(v_want, security.entry_label_sector_v1(m.level_label)));
    if v_rows is not null then
      return jsonb_build_object('country', v_cc, 'step', i, 'rule', case i when 2 then 'course_country_row' when 3 then 'band_ladder' else 'provider_minimum' end,
        'band', case when i = 3 then v_band end, 'rows', v_rows,
        'outcome', case when exists (select 1 from jsonb_array_elements(v_rows) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
    end if;
  end loop;
  -- 5 (s1286) the course's own requirement for international or all students that names no country: it applies to every country
  select jsonb_agg(jsonb_build_object('text', r.description, 'min_grade', r.min_grade, 'min_score', r.min_entry_score, 'min_score_basis', r.min_entry_score_basis,
                                      'quote', r.quote, 'as_at', r.as_at, 'case_by_case', r.min_grade is null and r.min_entry_score is null, 'scale_stated', null::boolean) order by r.created_at)
    into v_rows from catalogue.course_entry_requirements r
   where r.course_id = c.id and r.status = 'active' and r.kind in ('minimum_grade', 'prior_qualification') and r.audience in ('international', 'all') and r.country_id is null
     -- D9 safeguard: a row whose wording is about duration, a pathway or a possible route is not made a requirement (it stays in requirements_note)
     and r.description !~* '(\mto (complete|finish)\M[^.]{0,60}\min\M[^.]{0,20}\m(years?|months?|semesters?|trimesters?)\M|\mreduced (duration|length)\M|\maccelerated\M|\mduration\M|\mcomplete (the|this) (course|degree|program|programme)\M[^.]{0,30}\m(sooner|faster|earlier|quicker)\M)'
     and r.description !~* '(\mpathways?\M|\mmay include\M|\mmay (also )?be (eligible|considered|accepted|admitted|offered)\M|\mfoundation (studies|program|programme|year)\M|\madvanced standing\M|\mcredit (transfer|towards|for)\M|\mrecognition of prior learning\M|\mRPL\M|\mguaranteed entry\M)';
  if v_rows is not null then
    return jsonb_build_object('country', v_cc, 'step', 5, 'rule', 'course_general', 'scope', 'all_countries', 'rows', v_rows,
      'outcome', case when exists (select 1 from jsonb_array_elements(v_rows) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
  end if;
  -- 5 nothing published applies: contact the provider (never invented). Say why a band table could not be used.
  v_note := case
    when v_band is null and exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc
                                       and m.matrix_kind = 'band_ladder' and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels))
      then 'The provider publishes a band table for this country, but the course page prints no band to enter it with.'
    when v_band is not null then 'The course band ' || v_band || ' has no published row for this country and level.'
    when v_want = '-' and exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc
                                     and m.course_id is null and security.entry_label_sector_v1(m.level_label) is not null)
      then 'The provider publishes separate rows by sector for this level, and the course''s sector is not shown.'
    when exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc)
      then 'The provider publishes rows for this country, none for this course''s level.'
    else 'No published requirement for this country.' end;
  return jsonb_build_object('country', v_cc, 'step', 5, 'rule', 'contact_provider', 'outcome', 'contact_provider', 'rows', '[]'::jsonb, 'note', v_note,
    'contact', (select p.website from catalogue.providers p where p.id = c.provider_id));
end $function$
