-- CF-247 s1817 (S2-Dev-B, 8 Dec 2026; COORD-20261208-433, TESTSET-SCHOL; Platform Admin "Yes to all", 8 Dec 2026 09:24): scholarship
--   engine gaps 1 and 2.
--   1. security.scholarship_sweep_apply_v1 linked only the courses a page names and dropped the eligible group it states. VU's Block Model
--      2027 names 13 courses as value exceptions, so the whole "foundation, higher education diploma, undergraduate, postgraduate
--      (coursework)" group was lost. Named courses now add to the stated levels and fields; they no longer replace them. A named exclusion
--      still removes. Each link keeps its own basis: page_named_course for a named course, sweep_level_field_scope for a level or field.
--   2. Study level codes are a reader rule, all.scholarship_level_codes ("level:code" pairs; seeded with today's map, plus pathway:foundation,
--      vet: certificate I-IV, certificate, diploma, advanced diploma and vocational short course, and diploma:diploma), read by
--      security.scholarship_level_codes_v2. The higher-education and VET split: a VET-sector course (a current CRICOS registration
--      observation with a VET national code, security.course_is_vet_v1) is linked by a stated level only when the level is in reader rule
--      all.scholarship_vet_levels (global ["vet"]); every other level links only higher-education courses (so "pathway" no longer links VET
--      diplomas and Certificate IV). A named course is linked whatever its sector. A VET or TAFE exclusion on the page (reader rule
--      all.scholarship_vet_exclusion_patterns, matched against the page's eligibility text and its stored page text) keeps every VET-sector
--      course out, named or by level.
--   security.scholarship_level_codes (the literal map) is switched off for the sweep and marked retiring.
--   Then the sweep is run again for VU, VU Sydney/Brisbane and Federation scholarships whose pages are read.
--   Seven guarded in-place edits (live body md5 checked first).
-- Replaces: security.scholarship_sweep_apply_v1 as live on 8 Dec 2026 (body md5 38dbd4ef84c4abb0cd27dfb38c5a9104); security.scholarship_level_codes
--   for the sweep (by security.scholarship_level_codes_v2).
-- Retires: security.scholarship_level_codes (retiring; no other caller).
-- G1: no job. G2: both vocabularies are reader rules. G3: no consumer object. Nothing dropped. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'scholarship_level_codes', 'Scholarship study levels',
   'Each entry is level:code. A scholarship page''s stated level (undergraduate, postgraduate_coursework, research, pathway, vet, diploma ...) links the courses of these study level codes. Codes that come only from vet link only VET-sector courses.',
   'text_list', null, 1, 'pairs', 'security.scholarship_level_codes_v2 (scholarship_sweep_apply_v1)', true, 54, 'CF-247 s1817'),
  ('all', 'scholarship_vet_exclusion_patterns', 'Scholarship VET exclusion wording',
   'Regular expressions (case ignored). When a scholarship page matches one, no VET-sector course is linked to it.',
   'regex_list', null, 1, 'patterns', 'security.scholarship_sweep_apply_v1', true, 55, 'CF-247 s1817'),
  ('all', 'scholarship_vet_levels', 'Scholarship levels that link VET courses',
   'A VET-sector course is linked by a stated level only when the level is one of these; every other stated level links only higher-education courses. A named course is linked whatever its sector, unless the page excludes VET.',
   'text_list', null, 1, 'levels', 'security.scholarship_sweep_apply_v1', true, 56, 'CF-247 s1817')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'scholarship_vet_levels', '["vet"]'::jsonb, 's1817 seed: only a stated VET level links VET-sector courses (the higher-education and VET split, COORD-20261208-433)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'scholarship_vet_levels' and r.state = 'active');
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'scholarship_level_codes',
  '["undergraduate:bachelor", "undergraduate:bachelor_honours", "undergraduate:associate_degree",
    "postgraduate_coursework:masters_coursework", "postgraduate_coursework:masters_extended", "postgraduate_coursework:masters", "postgraduate_coursework:graduate_certificate", "postgraduate_coursework:graduate_diploma",
    "research:masters_research", "research:doctorate", "postgraduate_research:masters_research", "postgraduate_research:doctorate",
    "pathway:diploma", "pathway:advanced_diploma", "pathway:certificate_iv", "pathway:non_aqf_award", "pathway:foundation",
    "vet:certificate", "vet:certificate_i", "vet:certificate_ii", "vet:certificate_iii", "vet:certificate_iv", "vet:diploma", "vet:advanced_diploma", "vet:vocational_short_course",
    "diploma:diploma"]'::jsonb,
  's1817 seed: the map security.scholarship_level_codes held, plus pathway:foundation, vet and diploma (COORD-20261208-433)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'scholarship_level_codes' and r.state = 'active');
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'scholarship_vet_exclusion_patterns',
  '["\\m(VET|TAFE)\\M[^.]{0,80}\\m(not eligible|not included|ineligible|excluded|not available)\\M", "\\m(not eligible|not included|ineligible|excluded|not available)\\M[^.]{0,80}\\m(VET|TAFE)\\M"]'::jsonb,
  's1817 seed: "VET and Research courses are not eligible", "TAFE courses at VU are not included" (COORD-20261208-433)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'scholarship_vet_exclusion_patterns' and r.state = 'active');

create or replace function security.scholarship_level_codes_v2(p_provider uuid, p_levels jsonb)
returns text[]
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(array_agg(distinct split_part(m, ':', 2)), '{}')
    from jsonb_array_elements_text(case when jsonb_typeof(p_levels) = 'array' then p_levels else '[]'::jsonb end) l
    join jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'scholarship_level_codes', null), '[]'::jsonb)) m
      on split_part(m, ':', 1) = l and split_part(m, ':', 2) <> ''
$function$;
comment on function security.scholarship_level_codes_v2(uuid, jsonb) is
  'CF-247 s1817 (COORD-20261208-433): the study level codes for a scholarship page''s stated levels, from reader rule all.scholarship_level_codes (level:code pairs).';
revoke all on function security.scholarship_level_codes_v2(uuid, jsonb) from public, anon, authenticated;

create or replace function security.course_is_vet_v1(p_course uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (select 1 from catalogue.course_regulatory_observations o
                  where o.course_id = p_course and o.status = 'current' and coalesce(btrim(o.vet_national_code), '') <> '')
$function$;
comment on function security.course_is_vet_v1(uuid) is
  'CF-247 s1817: a VET-sector course: a current CRICOS registration observation with a VET national code.';
revoke all on function security.course_is_vet_v1(uuid) from public, anon, authenticated;

do $m$
declare
  d text;
  a1_old constant text := $o$v_excl uuid[] := '{}'; v_excl_text text;$o$;
  a1_new constant text := $o$v_excl uuid[] := '{}'; v_excl_text text;
  v_vet_excluded boolean := false; v_codes_vet text[] := '{}'; v_codes_other text[] := '{}';  -- s1817 (COORD-433)$o$;
  a2_old constant text := $o$  truncate _sch_links;
$o$;
  a2_new constant text := $o$  truncate _sch_links;
  -- s1817 (COORD-433 gap 2): a VET or TAFE exclusion on the page keeps every VET-sector course out (reader rule all.scholarship_vet_exclusion_patterns)
  select exists (
    select 1 from jsonb_array_elements_text(coalesce(security.reader_rule_v1(s.provider_id, 'all', 'scholarship_vet_exclusion_patterns', null), '[]'::jsonb)) rx
     where concat_ws(' ', f->>'eligibility_excerpt', f->>'levels_text',
                     (select string_agg(cr->>'text', ' ') from jsonb_array_elements(case when jsonb_typeof(f->'criteria') = 'array' then f->'criteria' else '[]'::jsonb end) cr),
                     (select r.output->>'text' from pipeline.reader_job_item_results r where r.evidence_id = pg.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
                       order by r.recorded_at desc limit 1)) ~* rx) into v_vet_excluded;
$o$;
  a3_old constant text := $o$     where c.provider_id = s.provider_id and c.lifecycle_status = 'active' and not (c.id = any(v_excl))
     order by c.id, (x.kind = 'course_code') desc;$o$;
  a3_new constant text := $o$     where c.provider_id = s.provider_id and c.lifecycle_status = 'active' and not (c.id = any(v_excl))
       and not (v_vet_excluded and security.course_is_vet_v1(c.id))  -- s1817
     order by c.id, (x.kind = 'course_code') desc;$o$;
  a4_old constant text := $o$  if exists (select 1 from _sch_links) then
    v_basis := 'page_named_course';$o$;
  a4_new constant text := $o$  -- s1817 (COORD-433 gap 1): named courses add to the stated levels and fields; they replace them only when the page states none
  if exists (select 1 from _sch_links)
     and coalesce(jsonb_array_length(case when jsonb_typeof(f->'levels') = 'array' then f->'levels' end), 0) = 0
     and coalesce(jsonb_array_length(case when jsonb_typeof(f->'fields') = 'array' then f->'fields' end), 0) = 0 then
    v_basis := 'page_named_course';$o$;
  a5_old constant text := $o$    v_codes:=security.scholarship_level_codes(f->'levels');$o$;
  a5_new constant text := $o$    v_codes:=security.scholarship_level_codes_v2(s.provider_id, f->'levels');  -- s1817: the level map is a reader rule
    -- the higher-education and VET split: VET-sector courses link only by a level of reader rule all.scholarship_vet_levels
    v_codes_vet:=security.scholarship_level_codes_v2(s.provider_id, (select coalesce(jsonb_agg(l), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(f->'levels') = 'array' then f->'levels' else '[]'::jsonb end) l
                   where coalesce(security.reader_rule_v1(s.provider_id, 'all', 'scholarship_vet_levels', null), '[]'::jsonb) ? (l #>> '{}')));
    v_codes_other:=security.scholarship_level_codes_v2(s.provider_id, (select coalesce(jsonb_agg(l), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(f->'levels') = 'array' then f->'levels' else '[]'::jsonb end) l
                   where not coalesce(security.reader_rule_v1(s.provider_id, 'all', 'scholarship_vet_levels', null), '[]'::jsonb) ? (l #>> '{}')));$o$;
  a6_old constant text := $o$         and (cardinality(v_codes)=0 or sl.code=any(v_codes))
         and (cardinality(v_fields)=0 or exists (select 1 from unnest(v_fields) fp where fos.code like fp||'%'));$o$;
  a6_new constant text := $o$         and (cardinality(v_codes)=0 or case when security.course_is_vet_v1(c.id) then sl.code=any(v_codes_vet) else sl.code=any(v_codes_other) end)  -- s1817: the HE and VET split
         and (cardinality(v_fields)=0 or exists (select 1 from unnest(v_fields) fp where fos.code like fp||'%'))
         and not (v_vet_excluded and security.course_is_vet_v1(c.id))  -- s1817
      on conflict (course_id) do nothing;  -- s1817: a named course keeps its own proof$o$;
  a7_old constant text := $o$  select s.id, l.course_id, 'mapped', v_basis, pg.evidence_id, null, now(), now(), l.proof from _sch_links l$o$;
  a7_new constant text := $o$  select s.id, l.course_id, 'mapped', case when l.proof->>'kind' in ('course_code', 'course_title') then 'page_named_course' else coalesce(v_basis, 'page_named_course') end,  -- s1817: each link keeps its own basis
         pg.evidence_id, null, now(), now(), l.proof from _sch_links l$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.scholarship_sweep_apply_v1(uuid)'::regprocedure) <> '38dbd4ef84c4abb0cd27dfb38c5a9104' then
    raise exception 'pre-check: scholarship_sweep_apply_v1 changed';
  end if;
  d := pg_get_functiondef('security.scholarship_sweep_apply_v1(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a1_old, ''))) / length(a1_old) <> 1 then raise exception 'edit a1: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a2_old, ''))) / length(a2_old) <> 1 then raise exception 'edit a2: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a3_old, ''))) / length(a3_old) <> 1 then raise exception 'edit a3: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a4_old, ''))) / length(a4_old) <> 1 then raise exception 'edit a4: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a5_old, ''))) / length(a5_old) <> 1 then raise exception 'edit a5: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a6_old, ''))) / length(a6_old) <> 1 then raise exception 'edit a6: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a7_old, ''))) / length(a7_old) <> 1 then raise exception 'edit a7: anchor not found exactly once'; end if;
  execute replace(replace(replace(replace(replace(replace(replace(d, a1_old, a1_new), a2_old, a2_new), a3_old, a3_new), a4_old, a4_new), a5_old, a5_new), a6_old, a6_new), a7_old, a7_new);
  if position('s1817 (COORD-433 gap 1)' in (select prosrc from pg_proc where oid = 'security.scholarship_sweep_apply_v1(uuid)'::regprocedure)) = 0
     or position('security.scholarship_level_codes(' in (select prosrc from pg_proc where oid = 'security.scholarship_sweep_apply_v1(uuid)'::regprocedure)) > 0 then
    raise exception 'post-check: the s1817 edits are not in the live body';
  end if;
end $m$;

-- the old literal map: no caller left
update pipeline.component_register set status = 'retiring', replaced_by = 'security.scholarship_level_codes_v2', retire_after = current_date + 14,  -- fixed: hygiene.retire_after_days default
       note = coalesce(note || ' | ', '') || 's1817: replaced by the reader rule all.scholarship_level_codes', updated_at = now()
 where kind = 'function' and name = 'security.scholarship_level_codes';
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.scholarship_level_codes_v2', 'Layer 2', 'Scholarships', 'Scholarship study level codes from reader rule all.scholarship_level_codes', 'active', array['security.scholarship_level_codes'], 's1817', 'COORD-20261208-433'),
  ('function', 'security.course_is_vet_v1', 'Layer 2', 'Scholarships', 'A VET-sector course: a current CRICOS observation with a VET national code', 'active', '{}'::text[], 's1817', 'COORD-20261208-433')
on conflict do nothing;

-- run the sweep again for VU, VU Sydney/Brisbane and Federation (COORD-433), read pages only
do $run$
declare r record; n int := 0;
begin
  for r in
    select p.scholarship_id from pipeline.scholarship_pages p join scholarship.scholarships s on s.id = p.scholarship_id
     where p.read_status = 'read' and p.facts is not null
       -- fixed: the universities COORD-433 names (VU, VU Sydney and Brisbane, Federation)
       and s.provider_id in ('bac82321-ded7-4e10-a71d-b18f3ae4d1c7', '0f5373c8-d724-4303-9267-739530a5ce53', '9cc8ef21-52ec-4c18-849a-598ba1072459')
     order by p.scholarship_id
  loop
    perform security.scholarship_sweep_apply_v1(r.scholarship_id);
    n := n + 1;
  end loop;
  raise notice 's1817: sweep run again for % scholarship pages', n;
end $run$;
