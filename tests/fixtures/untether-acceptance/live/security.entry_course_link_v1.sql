CREATE OR REPLACE FUNCTION security.entry_course_link_v1(p_provider uuid, p_label text, p_cricos text DEFAULT NULL::text, p_source uuid DEFAULT NULL::uuid, p_quote text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_key text := security.entry_course_title_key_v1(p_label); l catalogue.entry_course_links%rowtype; v_ids uuid[]; v_code text; v_levels text[]; v_method text; v_nz_key text; v_code_key text; v_vet_levels text[];
begin
  if p_provider is null or v_key is null then return null; end if;
  -- the stored decision first (one index lookup): a confirmed link is reused, a person's "no catalogue course" stands
  select * into l from catalogue.entry_course_links where provider_id = p_provider and label_key = v_key;
  if l.state = 'confirmed' then return l.course_id; end if;
  if l.state = 'rejected' then return null; end if;
  if security.pipeline_num_v1('aer.course_link_on', 1) < 1 then return null; end if;
  v_code := upper(btrim(coalesce(p_cricos, '')));
  -- an unresolved label is looked at again only when its code differs or the provider's catalogue changed since
  if l.state = 'unresolved' and (p_label ~* '(conjoint|/)' or cardinality(security.entry_course_label_levels_v1(p_label)) > 0) and p_provider not in ('e096aba7-e1eb-4903-9a63-2bfb71e9a8b8'::uuid, '34616965-b2b7-42a7-8da7-50ffbf120958'::uuid) and v_code = coalesce(l.cricos_code, '')
     and not exists (select 1 from catalogue.courses c where c.provider_id = p_provider and c.updated_at > l.updated_at) then return null; end if;
  -- 1 the CRICOS code printed on the row, at this provider, one active course
  if v_code ~ '^[0-9]{6}[0-9A-Z]$' then
    v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active' and upper(btrim(c.course_code)) = v_code);
    if cardinality(v_ids) = 1 then v_method := 'cricos'; end if;
  end if;
  -- 2 the exact title (canonical or display) at this provider, at a level the label names, one active course (courses_title_key_ix, courses_display_title_key_ix)
  v_levels := security.entry_course_label_levels_v1(p_label);
  if v_method is null and cardinality(v_levels) > 0 then
    v_ids := array(select c.id from catalogue.courses c join ref.study_levels s on s.id = c.study_level_id
                    where c.provider_id = p_provider and c.lifecycle_status = 'active' and s.short_code = any (v_levels)
                      and (security.entry_course_title_key_v1(c.canonical_title) = v_key or security.entry_course_title_key_v1(c.display_title) = v_key));
    if cardinality(v_ids) = 1 then v_method := 'title'; end if;
  end if;

  -- s1041 Auckland/VUW: source footnote glyphs and a trailing printed award
  -- abbreviation are not part of a catalogue title. Do not strip genuine
  -- (Honours), (Teaching), subject streams, conjoint degrees or internal brackets.
  -- Every match still requires the level named by the printed label and exactly
  -- one ACTIVE course for this provider; ambiguous names stay unresolved.
  if v_method is null and p_provider in ('e096aba7-e1eb-4903-9a63-2bfb71e9a8b8'::uuid, '34616965-b2b7-42a7-8da7-50ffbf120958'::uuid)
     and cardinality(v_levels) > 0
     and p_label !~* '(conjoint|specialisation|specialization|^other majors|^cell and molecular|/|\bmajors\b)' then
    v_nz_key := security.entry_course_title_key_v1(
       regexp_replace(translate(p_label, '*∆□◊', '    '),
         '[[:space:]]+[(]B[A-Za-z]{1,16}([(][A-Za-z]+[)])?[)][[:space:]]*$', '', 'g'));
    if v_nz_key is not null and v_nz_key <> v_key then
      v_ids := array(
        select distinct c.id
        from catalogue.courses c join ref.study_levels s on s.id = c.study_level_id
        where c.provider_id = p_provider and c.lifecycle_status = 'active'
          and s.short_code = any(v_levels)
          and (security.entry_course_title_key_v1(c.canonical_title) = v_nz_key
            or security.entry_course_title_key_v1(c.display_title) = v_nz_key));
      if cardinality(v_ids) = 1 then v_method := 'title'; end if;
    end if;
  end if;

  -- s1252 VET and training package codes: used only when the established level helper names no level, so every label that linked before links the same way.
  -- The level comes from the existing mapper (security.entry_label_levels_v1); a printed national training package code (three letters, five digits, an optional
  -- letter) is not part of a catalogue title. The match still needs this provider, an active course, the level the label names and exactly one exact title.
  if v_method is null and cardinality(v_levels) = 0 and p_label !~* '(conjoint|/)' then
    v_vet_levels := array(select s.short_code from ref.study_levels s where s.id = any (security.entry_label_levels_v1(p_label)));
    v_code_key := security.entry_course_title_key_v1(regexp_replace(btrim(p_label), '^[A-Za-z]{3}[0-9]{5}[A-Za-z]?[[:space:]]+', ''));
    if cardinality(v_vet_levels) > 0 and v_code_key is not null then
      v_ids := array(
        select distinct c.id
        from catalogue.courses c join ref.study_levels s on s.id = c.study_level_id
        where c.provider_id = p_provider and c.lifecycle_status = 'active'
          and s.short_code = any (v_vet_levels)
          and (security.entry_course_title_key_v1(c.canonical_title) = v_code_key
            or security.entry_course_title_key_v1(c.display_title) = v_code_key));
      if cardinality(v_ids) = 1 then v_method := 'title'; end if;
    end if;
  end if;
  if v_method is not null then
    insert into catalogue.entry_course_links as x (provider_id, label_key, course_label, course_id, state, method, cricos_code, evidence)
    values (p_provider, v_key, left(p_label, 300), v_ids[1], 'confirmed', v_method, nullif(v_code, ''), jsonb_build_object('source_id', p_source, 'quote', left(p_quote, 300)))
    on conflict (provider_id, label_key) do update set course_id = excluded.course_id, state = 'confirmed', method = excluded.method, cricos_code = excluded.cricos_code,
       evidence = excluded.evidence, candidates = '[]'::jsonb, updated_at = now();
    return v_ids[1];
  end if;
  -- 3 no single match: waits for a person; suggestions are made when the label is opened in Layer 4 (security.entry_course_link_suggest_v1)
  insert into catalogue.entry_course_links as x (provider_id, label_key, course_label, state, method, cricos_code, candidates, evidence)
  values (p_provider, v_key, left(p_label, 300), 'unresolved', 'none', nullif(v_code, ''), '[]'::jsonb, jsonb_build_object('source_id', p_source, 'quote', left(p_quote, 300)))
  on conflict (provider_id, label_key) do update set state = 'unresolved', cricos_code = excluded.cricos_code, candidates = '[]'::jsonb, evidence = excluded.evidence, updated_at = now();
  return null;
end $function$
