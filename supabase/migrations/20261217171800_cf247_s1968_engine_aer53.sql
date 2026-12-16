-- CF-247 s1968 Engine-AER53: AER consolidated correction (Platform Admin, 16 Dec 2026 12:45 AEDT, direct: "Implement the approved AER corrections
-- using existing architecture and reserved migration 20261217171800": Engine-AERResolverComposition, UI-AERCountryGlobalVisibility,
-- Engine-AERDisciplineGroupBinding, Engine-AERHeaderScale; Rule 0.4 approval for entry_resolve_v3, COORD-S1 #3227 and #3233; Programme Control
-- #3228 and #3229). This migration carries the database half; the Admin panels (src/CorrelatedBlade.jsx) and the AER table reader
-- (supabase/functions/coverage-sweep/aer-table-map.ts) are in the same release.
--   A. Resolver composition. security.entry_resolve_v3 returned the v1 answer unchanged whenever v1 found a minimum (steps 2 to 4), so the course's
--      own applicable prerequisites, prior qualifications and course thresholds were dropped under a provider, band or per-course country minimum
--      (Programme Control #3210: 0 of 59 paired contexts kept). Now:
--        step 1 (an explicit course override) is returned as v1 gives it;
--        steps 2 to 4 keep their rule, step and precedence, and the course's applicable rows are added after the minimum's rows, each marked
--          "context": true with its kind ("composed": true; "course_rows"). A course threshold is carried beside the minimum, never merged into it;
--        a matrix row that is not for international or all students is never served (none is held today: a guard);
--        a course row that only says there is nothing ("None", "N/A", "No prerequisites") is never a requirement (#3210 placeholder case);
--        step 5 is unchanged (the course's rows as rule 1), with the same placeholder rule.
--      security.entry_resolve_v1 (the frozen Website v2 payload) is not changed (G3).
--   QA #3262 (S3-Release-QA, 16 Dec 13:19): (1) v3 qualifies each minimum's rows by audience BEFORE precedence, so a step whose rows are all for
--      another audience is passed over and the next step is tried (domestic course row 60 + international provider minimum 70 serves 70);
--      (2) Website v3 serves the v3 resolution wherever it differs from v2's; (3) the reader and gate match a numbered group whole
--      ("Group 1" never inside "Group 10").
--   B. Callers. public.website_v3_course called the v3 resolver only when v2 answered step 5. It now also adds the composed course rows after v2's
--      own minimum rows for steps 2 to 4 (v2's rows, rule and step are kept as v2 gives them). public.zoho_v3_course copies Website v3's entry, so
--      Zoho v3 follows with no change. Admin (admin_aer, admin_entry_requirements) already reads security.entry_resolve_v3. Website v3 and Zoho v3 are
--      open to additions (Decision 277); no frozen v2 body is edited.
--   D/E. security.aer_table_mapping_save_v1 accepts and checks the two new optional column keys of a label_by_level level: band (a discipline group
--      column, served only to a course that prints that band) and value_scale with scale_words (the unit a column header prints for a bare score).
-- Replaces: security.entry_resolve_v3 (live md5 ee9c170e67136c3f59a8e4ba063ceeff), public.website_v3_course(text,text) (live md5
--   4e16996956cea4851c3e85f3db0716d9), security.aer_table_mapping_save_v1 (live md5 4a795b2c8020ebf05ce7b06d38f0f14c; guarded text edit)
-- Retires: nothing
-- G1: no job. G2: no operational value. G3: no frozen consumer object (v2, edge, api) is edited; Website v3 and Zoho v3 are additive.
-- Rule 0: no university, course, country, qualification or score in this file. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
begin
  if md5(pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure)) <> 'ee9c170e67136c3f59a8e4ba063ceeff' then raise exception 's1968: security.entry_resolve_v3 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('public.website_v3_course(text,text)'::regprocedure)) <> '4e16996956cea4851c3e85f3db0716d9' then raise exception 's1968: public.website_v3_course(text,text) is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure)) <> '4a795b2c8020ebf05ce7b06d38f0f14c' then raise exception 's1968: security.aer_table_mapping_save_v1 is not the reviewed body'; end if;
end $guard$;

-- A. the v3 resolver: the minimum keeps its precedence, and the course's own applicable rows are carried beside it
create or replace function security.entry_resolve_v3(p_course uuid, p_country text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare r jsonb := security.entry_resolve_v1(p_course, p_country); v_cc text := upper(btrim(coalesce(p_country, ''))); v_ctx jsonb; v_kept jsonb;
        c record; v_levels uuid[]; v_band text; v_rows jsonb; v_sector text; v_sectors text[]; v_want text;
        -- s1968: a row that only says there is nothing is not a requirement ("None", "N/A", "Nil", "No prerequisites", "No specific requirements")
        v_empty constant text := '^[[:space:][:punct:]]*(none|nil|n/?a|not applicable|no (specific |subject |course |additional )?(prerequisites?|requirements?)( (are )?(required|apply|applicable))?)[[:space:][:punct:]]*$';
begin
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
                 where split_part(p, '=', 1) = c.short_code), null);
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
                  when 3 then m.course_id is null and m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels)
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
end $function$;
comment on function security.entry_resolve_v3(uuid, text) is 'CF-247 s1000, s1968 (Engine-AER53): the academic entry resolution for a course and a country of prior education. An explicit course override as v1 gives it; a per-course, band or provider minimum keeps its rule and precedence and carries the course''s own applicable rows after it (context, never merged); a minimum row for another audience is never served; an empty statement ("None") is never a requirement; with no minimum, the course page''s own rows as rule 1. v1 (the frozen Website v2 payload) is unchanged.';

-- B. Website v3 (and Zoho v3, which copies it): v2's answer, with the course's applicable rows added after a minimum's rows
create or replace function public.website_v3_course(p_identifier text, p_edu_country text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare v jsonb := public.website_v2_course(p_identifier, p_edu_country); v_course uuid; v_provider uuid; v_cc text := upper(btrim(coalesce(p_edu_country, ''))); v_res jsonb;
begin
  if v ? 'item' then v := jsonb_set(v, '{item}', public.website_v3_course_item_r28(v->'item')); end if;
  -- s1000 (23 Nov 2026): where the frozen v2 resolver answers "contact the provider", v3 serves the course page's own evidence-backed academic
  -- rows (security.entry_resolve_v3). v2 is not changed (G3).
  -- s1968 (Engine-AER53): where v2 answers with a minimum (steps 2 to 4), v2's rows, rule and step stay as v2 gives them, and the course's own
  -- applicable rows (prior qualification, subject prerequisite, course threshold) follow them, marked as context.
  if jsonb_typeof(v #> '{item,entry,resolution}') = 'object' then
    select d.course_id into v_course from search.course_documents d
     where lower(d.course_stable_key) = lower(v->'item'->>'course_id') and d.course_stable_key is not null limit 1;
    if v_course is not null then
      v_res := security.entry_resolve_v3(v_course, v_cc);
      -- s1968 (QA #3262): v3 is the answer whenever it differs from v2's (v2 serves rows for another audience; v3 qualifies audience before
      -- precedence and carries the course's applicable rows); where v3 adds nothing, v2's resolution stays exactly as v2 gives it
      if v_res is distinct from (v #> '{item,entry,resolution}') and not (v #>> '{item,entry,resolution,step}' = '5' and v_res->>'step' = '5') then
        v := jsonb_set(v, '{item,entry,resolution}', v_res);
      end if;
    end if;
  end if;
  if jsonb_typeof(v #> '{item,entry,resolution,rows}') = 'array' then
    select d.course_id, d.provider_id into v_course, v_provider from search.course_documents d
     where lower(d.course_stable_key) = lower(v->'item'->>'course_id') and d.course_stable_key is not null limit 1;
    v := jsonb_set(v, '{item,entry,resolution,rows}', (select coalesce(jsonb_agg(r || jsonb_build_object('source_url', coalesce(
             (select m.source_url from catalogue.provider_entry_matrix m
               where m.provider_id = v_provider and m.status = 'active' and m.country_code = v_cc and m.quote = r->>'quote' order by m.updated_at desc limit 1),
             (select x.source_url from catalogue.course_entry_requirements x
               where x.course_id = v_course and x.status = 'active' and x.quote = r->>'quote' order by x.updated_at desc limit 1))) order by o), '[]'::jsonb)
        from jsonb_array_elements(v #> '{item,entry,resolution,rows}') with ordinality t(r, o)));
  end if;
  if jsonb_typeof(v->'item') = 'object' then v := jsonb_set(v, '{item}', security.course_roadmap_item_v1(v->'item')); end if;  -- RM1A (O29, O28)
  return v;
end $function$;

-- D/E. the mapping save accepts and checks a level's band (discipline group column) and value_scale with scale_words (the unit its header prints)
do $m$
declare
  d text;
  s_old constant text := $o$  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;$o$;
  s_new constant text := $o$  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;
  -- s1968 (Engine-AER53 D, E): a label_by_level column may be a discipline group (band, served only to a course printing it) and may name the unit
  -- its header prints for a bare score (value_scale with the header words scale_words), as aer-table-map.ts aerTableMappingProblem
  if jsonb_typeof(p_mapping->'levels') = 'array' and exists (select 1 from jsonb_array_elements(p_mapping->'levels') x where
        (x ? 'band' and (v_shape is distinct from 'label_by_level' or jsonb_typeof(x->'band') <> 'string' or length(btrim(x->>'band')) not between 1 and 40))  -- fixed: mapping shape bounds
     or (x ? 'value_scale' and (v_shape is distinct from 'label_by_level' or coalesce(x->>'value_scale', '') not in ('percentage', 'points', 'aggregate', 'gpa', 'letter', 'rank')
                                 or coalesce(length(btrim(x->>'scale_words')), 0) not between 2 and 40))
     or (x ? 'scale_words' and not x ? 'value_scale')) then
    raise exception 'INVALID_INPUT: a label_by_level level''s band is 1 to 40 characters; its value_scale needs scale_words (2 to 40 characters printed in its header)';
  end if;$o$;
begin
  d := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1968: aer_table_mapping_save_v1 anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_resolve_v3', 'L3 resolve', 'AER', 'Academic entry resolution; s1968 composes a minimum with the course''s applicable rows', 'active', '{}'::text[], 's1968 Engine-AER53', 'Platform Admin 16 Dec 2026 12:45')
on conflict do nothing;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure);
  if d !~ 'composed' or d !~ 'v_empty' or d ~ 'if r->>''step'' is distinct from ''5'' then return r; end if;' then raise exception 's1968 read-back: entry_resolve_v3 does not compose'; end if;
  if d !~ 'audience before precedence' then raise exception 's1968 read-back: entry_resolve_v3 does not qualify audience before precedence'; end if;
  d := pg_get_functiondef('public.website_v3_course(text,text)'::regprocedure);
  if d !~ 'v_res is distinct from \(v #> ''\{item,entry,resolution\}''\)' then raise exception 's1968 read-back: website_v3_course does not serve the v3 resolution'; end if;
  d := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  if d !~ 's1968 \(Engine-AER53 D, E\)' then raise exception 's1968 read-back: the mapping save does not check band and value_scale'; end if;
  if 'None' !~* '^[[:space:][:punct:]]*(none|nil|n/?a|not applicable|no (specific |subject |course |additional )?(prerequisites?|requirements?)( (are )?(required|apply|applicable))?)[[:space:][:punct:]]*$'
     or 'Mathematics Methods' ~* '^[[:space:][:punct:]]*(none|nil|n/?a|not applicable|no (specific |subject |course |additional )?(prerequisites?|requirements?)( (are )?(required|apply|applicable))?)[[:space:][:punct:]]*$'
    then raise exception 's1968 read-back: the empty-statement rule'; end if;
end $rb$;
