-- CF-247 s1387 (29 Nov 2026, S2-Build, PC-20261129-1803-RESUME and PC-20261129-1904-DW11; integration S1-Build):
-- a provider entry row whose study-level label names a sector (TAFE NSW "Vocational Education and Training (...)" and
-- "Higher Education (...)") applies only to a course of that sector. A course's sector is proven only by a code its own
-- address prints (a national training package code is VET, a TAFE NSW HE code is higher education); a title is never
-- used. Where rows of more than one sector would match a course whose sector is not proven (a diploma: both TAFE NSW
-- columns name "Diploma"), no sector row is returned and the resolver says to contact the provider. Rows whose label
-- names no sector, course overrides and course rows are unchanged; the returned shape is unchanged.
-- Live defect: website_v2_course and website_v3_course for 107756M (HE20552, higher education) returned the VET 60% row
-- beside the HE 70% row (run 79797300, partial admission 29 Nov 16:59 AEDT).
-- Replaces: security.entry_resolve_v1 (the provider-minimum and band-ladder level match gains the sector check)
-- Retires: nothing
-- Consumer API: no frozen object changes (security.entry_resolve_v1 is not in the baseline; output shape unchanged).

-- the resolver is replaced only from the definition this change was written and qualified against
do $$ begin
  if md5(pg_get_functiondef('security.entry_resolve_v1(uuid,text)'::regprocedure)) <> '69bbc05f650191954a22af09c0c85c74' then
    raise exception 'CF-247 s1387: security.entry_resolve_v1 is not the expected live definition (md5 69bbc05f650191954a22af09c0c85c74)';
  end if;
end $$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, unit, value, reason, section, used_by, sort)
values ('pipeline', 'entry.sector_signals', 'Entry resolution: sector signals',
        'How a sector is recognised, one "sector:label:pattern" or "sector:code:pattern" per line (case is ignored). A label pattern finds the sector a provider entry row''s study-level label names; a code pattern finds the sector a course''s own page address proves (its course address or a stored evidence address). A row naming a sector applies only to a course of that sector; when rows of two sectors would match a course with no proven sector, none of them is returned. Clear to stop sector matching.',
        'list', 'sector rules',
        '["vet:label:\\m(vocational|VET)\\M", "he:label:\\mhigher education\\M", "vet:code:--[a-z]{3}[0-9]{5}(v[0-9]+)?/?$", "he:code:--he[0-9]{5}(v[0-9]+)?/?$"]'::jsonb,
        'CF-247 s1387 (PC-20261129-1904-DW11: TAFE NSW sector-labelled entry rows)',
        'Entry requirements', 'security.entry_label_sector_v1, security.course_sector_v1, security.entry_resolve_v1', 915)
on conflict (toolset_key, key) do nothing;

create or replace function security.entry_label_sector_v1(p_label text)
returns text language sql stable security definer set search_path to '' as $$
  -- the one sector a provider row's study-level label names (null: none, or more than one)
  select case when count(distinct m[1]) = 1 then min(m[1]) end
    from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.sector_signals'), '[]'::jsonb)) p
         cross join lateral regexp_match(p, '^([a-z]+):(label|code):(.*)$') m
   where m[2] = 'label' and coalesce(p_label, '') ~* m[3]
$$;
comment on function security.entry_label_sector_v1(text) is 'CF-247 s1387: the sector (vet, he) a provider entry row''s study-level label names, by setting entry.sector_signals; null when none or more than one.';

create or replace function security.course_sector_v1(p_course uuid)
returns text language sql stable security definer set search_path to '' as $$
  -- the one sector a code printed in the course's own addresses proves (course address and current stored evidence addresses);
  -- null when no code is printed or the codes disagree. An expired or superseded evidence copy proves nothing, and an address also
  -- bound to another course proves nothing (it does not show which course it is). A title is never used.
  with u as (select c.course_url a from catalogue.courses c where c.id = p_course and c.course_url is not null and c.course_url <> ''
             union select e.source_url from pipeline.evidence_artifacts e
              where e.entity_id = p_course and e.source_url is not null and (e.valid_to is null or e.valid_to > now())
                and not exists (select 1 from pipeline.evidence_artifacts n where n.supersedes_evidence_id = e.id)),
       own as (select u.a from u
                where not exists (select 1 from pipeline.evidence_artifacts o join catalogue.courses k on k.id = o.entity_id
                                   where lower(o.source_url) = lower(u.a) and o.entity_id <> p_course)
                  and not exists (select 1 from catalogue.courses o join catalogue.courses me on me.id = p_course and o.provider_id = me.provider_id
                                   where o.course_url is not null and o.course_url <> '' and o.id <> p_course and lower(o.course_url) = lower(u.a))),
       s as (select m[1] sector, m[3] pat
               from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.sector_signals'), '[]'::jsonb)) p
                    cross join lateral regexp_match(p, '^([a-z]+):(label|code):(.*)$') m
              where m[2] = 'code')
  select case when count(distinct s.sector) = 1 then min(s.sector) end from own join s on own.a ~* s.pat
$$;
comment on function security.course_sector_v1(uuid) is 'CF-247 s1387: the sector (vet, he) a course''s own current page addresses prove by a printed code (setting entry.sector_signals); expired, superseded or shared addresses prove nothing; null when unproven or conflicting.';
-- the same grants as security.entry_resolve_v1 (owner only): called by the resolver, never directly by a client
revoke all on function security.entry_label_sector_v1(text) from public, anon, authenticated;
revoke all on function security.course_sector_v1(uuid) from public, anon, authenticated;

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
                  when 3 then m.course_id is null and m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels)
                  else m.course_id is null and m.matrix_kind = 'provider_minimum' and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels) end
       and (i = 2 or security.entry_label_sector_v1(m.level_label) is null
            or security.entry_label_sector_v1(m.level_label) = coalesce(v_want, security.entry_label_sector_v1(m.level_label)));
    if v_rows is not null then
      return jsonb_build_object('country', v_cc, 'step', i, 'rule', case i when 2 then 'course_country_row' when 3 then 'band_ladder' else 'provider_minimum' end,
        'band', case when i = 3 then v_band end, 'rows', v_rows,
        'outcome', case when exists (select 1 from jsonb_array_elements(v_rows) z where not (z->>'case_by_case')::boolean) then 'minimum_published' else 'case_by_case' end);
    end if;
  end loop;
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
end $function$;
