CREATE OR REPLACE FUNCTION security.entry_resolve_v3(p_course uuid, p_country text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb := security.entry_resolve_v1(p_course, p_country); v_cc text := upper(btrim(coalesce(p_country, ''))); v_ctx jsonb; v_kept jsonb; v_closed jsonb;
        c record; v_levels uuid[]; v_band text; v_rows jsonb; v_sector text; v_sectors text[]; v_want text;
        -- s1968: a row that only says there is nothing is not a requirement ("None", "N/A", "Nil", "No prerequisites", "No specific requirements")
        v_empty constant text := '^[[:space:][:punct:]]*(none|nil|n/?a|not applicable|no (specific |subject |course |additional )?(prerequisites?|requirements?)( (are )?(required|apply|applicable))?)[[:space:][:punct:]]*$';
begin
  -- 0 (CF-247 s2314 EntryResolve-CountryNotAvailable): an accepted Layer 4 decision says the university's own words close this course to applicants from this country, so no entry row
  -- answers for it, an override included. Words for some study levels close only a course of one of those levels, as the decision's own read does. It carries step 1, so website_v3_course
  -- never keeps v2's answer in its place. A reversed or replaced decision is not read. The note is the document's whole printed row, so what it offers instead is read beside it
  select jsonb_build_object('country', v_cc, 'step', 1, 'rule', 'country_not_available', 'outcome', 'not_available', 'rows', '[]'::jsonb,
                            'note', coalesce(btrim(security.course_not_international_row_v1(s.evidence_id, s.content_hash, s.quote), '| '), s.words),
                            'words', s.words, 'source_url', s.source_url, 'as_at', s.captured_at::date)
    into v_closed from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id and i.status = 'accepted' join ref.countries n on n.id = s.country_id
    join catalogue.courses k on k.id = s.course_id left join ref.study_levels l on l.id = k.study_level_id
   where s.course_id = p_course and s.scope = 'country' and n.iso_alpha2 = v_cc and (coalesce(cardinality(s.level_codes), 0) = 0 or upper(l.short_code) = any (s.level_codes))
   order by i.decided_at desc nulls last, i.id desc limit 1;
  if v_closed is not null then return v_closed; end if;
  -- 1 an explicit course override: v1's answer as it stands
  if r->>'step' = '1' then return r; end if;
  -- the course page's own evidence-backed academic rows for international or all students (this country or none); no age limit; no empty statement
  select jsonb_agg(jsonb_build_object('text', x.description, 'min_grade', x.min_grade, 'min_score', x.min_entry_score, 'min_score_basis', x.min_entry_score_basis,
                                      'quote', x.quote, 'as_at', x.as_at, 'case_by_case', x.min_grade is null and x.min_entry_score is null, 'scale_stated', null::boolean,
                                      'kind', x.kind)
                   order by array_position(array['minimum_grade', 'prior_qualification', 'subject_prerequisite'], x.kind), x.created_at)
    into v_ctx from catalogue.course_entry_requirements x left join ref.countries k on k.id = x.country_id
   where x.course_id = p_course and x.status = 'active' and x.kind in ('minimum_grade', 'prior_qualification', 'subject_prerequisite')
     and x.audience in ('international', 'all') and x.evidence_id is not null and nullif(btrim(x.quote), '') is not null
     and not (x.min_entry_score is not null and (coalesce(x.min_entry_score_basis, '') ~* '(\mage\M|years? (old|of age)|years (or|and) (over|older|above))' or x.quote ~* '(minimum age|years of age|years old)'))  -- an age limit is not an academic minimum
     and coalesce(x.description, '') !~* v_empty
     and (x.country_id is null or k.iso_alpha2 = v_cc);
  -- 2 to 4 (s1968, QA #3262): v1's precedence, with each step's rows qualified by audience BEFORE precedence. A step whose rows are all for
  -- another audience is passed over and the next step is tried (a domestic course row never hides an international provider minimum).
  select x.id, x.provider_id, x.study_level_id, l.short_code into c from catalogue.courses x left join ref.study_levels l on l.id = x.study_level_id where x.id = p_course;
  v_levels := array_remove(array[c.study_level_id] || array(
                select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                  join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2)
                 where split_part(p, '=', 1) = c.short_code and security.entry_level_equivalent_applies_v1(c.id)), null);  -- CF-247 s2334
  v_sector := security.course_sector_v1(c.id);
  select array_agg(distinct security.entry_label_sector_v1(m.level_label)) filter (where security.entry_label_sector_v1(m.level_label) is not null)
    into v_sectors from catalogue.provider_entry_matrix m
   where m.provider_id = c.provider_id and m.status = 'active' and m.course_id is null
     and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels);
  v_want := coalesce(v_sector, case when coalesce(cardinality(v_sectors), 0) > 1 then '-' end);
  for i in 2 .. 4 loop
    if i = 3 then
      select q.benchmark_band into v_band from catalogue.course_entry_requirements q
       where q.course_id = c.id and q.status = 'active' and q.benchmark_band is not null and q.audience in ('international', 'all') order by q.updated_at desc limit 1;
      if v_band is null then continue; end if;
    end if;
    select jsonb_agg(jsonb_build_object('qualification', m.qualification_name, 'study_level', m.level_label, 'min_grade', m.min_grade, 'scale', m.grade_scale,
                                        'band', m.benchmark_band, 'conditions', m.conditions, 'quote', m.quote, 'as_at', m.as_at, 'edition', m.edition,
                                        'case_by_case', m.min_grade is null or m.grade_scale is not distinct from 'none',
                                        'scale_stated', case when m.min_grade is null or m.grade_scale = 'none' then null else m.grade_scale is not null end) order by m.qualification_name, m.level_label)
      into v_rows from catalogue.provider_entry_matrix m
     where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc
       and coalesce(m.audience, 'international') in ('international', 'all')  -- s1968: audience before precedence
       and case i when 2 then m.course_id = c.id
                  when 3 then m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels)
                  else m.course_id is null and m.matrix_kind = 'provider_minimum' and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels) end
       and (i = 2 or security.entry_label_sector_v1(m.level_label) is null
            or security.entry_label_sector_v1(m.level_label) = coalesce(v_want, security.entry_label_sector_v1(m.level_label)));
    if v_rows is not null then
      r := jsonb_build_object('country', v_cc, 'step', i, 'rule', case i when 2 then 'course_country_row' when 3 then 'band_ladder' else 'provider_minimum' end,
        'band', case when i = 3 then v_band end, 'rows', v_rows,
        'outcome', case when exists (select 1 from jsonb_array_elements(v_rows) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
      if v_ctx is null then return r; end if;
      -- composition: the minimum keeps its rule, step and outcome; the course's applicable rows follow it, marked as context, never merged
      return r || jsonb_build_object('rows', v_rows || (select jsonb_agg(z || jsonb_build_object('context', true) order by o) from jsonb_array_elements(v_ctx) with ordinality t(z, o)),
                                     'composed', true, 'course_rows', jsonb_array_length(v_ctx));
    end if;
  end loop;
  -- no minimum for international or all students: where v1 chose a minimum (its rows were for another audience), nothing published applies
  if r->>'step' in ('2', '3', '4') then
    r := jsonb_build_object('country', v_cc, 'step', 5, 'rule', 'contact_provider', 'outcome', 'contact_provider', 'rows', '[]'::jsonb,
           'note', 'No published requirement for this country.', 'contact', (select p.website from catalogue.providers p where p.id = c.provider_id));
  end if;
  -- 5 (s1000) the course page's own rows as rule 1; a course-general row that only says there is nothing is not a requirement
  if v_ctx is null then
    if r->>'rule' = 'course_general' then
      select jsonb_agg(z order by o) into v_kept from jsonb_array_elements(r->'rows') with ordinality t(z, o) where coalesce(z->>'text', '') !~* v_empty;
      if v_kept is null then
        return jsonb_build_object('country', v_cc, 'step', 5, 'rule', 'contact_provider', 'outcome', 'contact_provider', 'rows', '[]'::jsonb,
                 'note', 'No published requirement for this country.',
                 'contact', (select p.website from catalogue.providers p join catalogue.courses c on c.provider_id = p.id where c.id = p_course));
      end if;
      return jsonb_set(r, '{rows}', v_kept);
    end if;
    return r;
  end if;
  return jsonb_build_object('country', v_cc, 'step', 1, 'rule', 'course_override', 'rows', v_ctx,
    'outcome', case when exists (select 1 from jsonb_array_elements(v_ctx) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
end $function$
