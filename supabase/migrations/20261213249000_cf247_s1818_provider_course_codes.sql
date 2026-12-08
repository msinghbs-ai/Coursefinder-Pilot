-- CF-247 s1818 (S2-Build, 8 Dec 2026; COORD-20261208-434, a follow-on to item 5 / s1804; GOLD2): the university's own course codes are stored as course
--   identifiers (catalogue.course_identifiers, scheme 'provider_course_code'), read from each course's bound official page address, so one store serves fees,
--   scholarships and intakes. Today scholarship matching holds CRICOS only, so VU's scholarship page naming AGID / NGPM / LGML cannot match 085260K, 084871B or
--   096290B; their bound pages are …-agid/, …-ngpm/, …-lgml/.
--   1. The pattern: a provider's fees or intakes mapping identity.course_code_pattern (s1804), else the provider's reader rule all.course_code_patterns (new
--      key; set per provider with security.reader_rule_set_v1; the first pattern is used; it needs one capture group, the code).
--   2. security.provider_course_codes_refresh_v1(provider): each active course whose active official pages give exactly one code, where that code is given by
--      no other course of the provider, is stored (or re-verified). A code on two courses, or two codes for one course, is never stored; it is kept for a
--      person in pipeline.course_identity_conflicts (s1804). An identifier already held by another course is not moved (also kept as a conflict).
--      Nothing is deleted. public.svc_provider_course_codes_refresh_v1 is its service entry point.
--   No consumer API object is changed (G3): the website reads only scheme 'studysearch'.
-- Replaces: security.mapping_course_code_pattern_v1 (s1804, md5 checked below) by a whole-body replacement.
-- Retires: nothing.
-- New: reader rule key all.course_code_patterns (global value []), functions security.provider_course_codes_refresh_v1 and
--   public.svc_provider_course_codes_refresh_v1. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.mapping_course_code_pattern_v1(uuid)'::regprocedure)) not like '6b82f002%' then raise exception 's1818 pre-check: mapping_course_code_pattern_v1'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'course_code_patterns', 'University course code patterns', 'Set per provider: a regular expression with one capture group that reads the university''s own course code from a bound course page address (for example /courses/[a-z0-9-]+-([a-z]{4})/). The first pattern is used, after a mapping''s identity.course_code_pattern. The codes are stored as course identifiers (provider_course_code) and bind fee schedules.', 'regex_list', null, 0, 'patterns', 'security.mapping_course_code_pattern_v1, security.provider_course_codes_refresh_v1', true, 60, 'CF-247 s1818')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason)
select 'global', null, 'all', 'course_code_patterns', '[]'::jsonb, 'CF-247 s1818 seed: no global pattern (set per provider)'
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'course_code_patterns' and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, null, null, k.unit, k.sort, 'CF-247 s1818 seed: no global pattern', 'Every field', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'all' and k.rule_key = 'course_code_patterns'
on conflict (toolset_key, key) do nothing;

create or replace function security.mapping_course_code_pattern_v1(p_provider uuid)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1804: the university's own course-code pattern (identity.course_code_pattern) of its active fees mapping, else its active intakes mapping
  -- s1818 (COORD-20261208-434): else the first of the provider's reader rule all.course_code_patterns
  select coalesce(nullif(btrim(security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'), ''),
                  nullif(btrim(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,course_code_pattern}'), ''),
                  nullif(btrim(security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb) ->> 0), ''))
$function$;

create or replace function security.provider_course_codes_refresh_v1(p_provider uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- s1818: store the university's own course codes from the bound official page addresses as course identifiers (provider_course_code); conflicts kept for a person
declare v_re text := security.mapping_course_code_pattern_v1(p_provider); v_stored int := 0; v_verified int := 0; v_conflicts int := 0; v_held jsonb := '[]'::jsonb; r record;
begin
  if p_provider is null then raise exception 'INVALID_INPUT: a provider is required' using errcode = '22023'; end if;
  if v_re is null then return jsonb_build_object('provider_id', p_provider, 'pattern', null, 'reason', 'no course code pattern (mapping identity.course_code_pattern or reader rule all.course_code_patterns)'); end if;
  if v_re !~ '\((?!\?)' then return jsonb_build_object('provider_id', p_provider, 'pattern', v_re, 'reason', 'the pattern needs one capture group (the code)'); end if;
  for r in
    with codes as (
      select distinct l.course_id, upper(substring(l.url from v_re)) code
        from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
         and substring(l.url from v_re) is not null
    ), judged as (
      select k.course_id, k.code,
             count(*) over (partition by k.course_id) codes_for_course,
             count(*) over (partition by k.code) courses_for_code
        from codes k
    )
    select j.*, i.course_id held_by from judged j
      left join catalogue.course_identifiers i on i.provider_id = p_provider and i.scheme = 'provider_course_code' and i.identifier = j.code
  loop
    if r.courses_for_code > 1 or r.codes_for_course > 1 or (r.held_by is not null and r.held_by <> r.course_id) then
      insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, detail)
      values (p_provider, null, r.code, null,
              case when r.courses_for_code > 1 then 'code_on_several_course_pages' else 'code_conflicts_bound_page' end, r.course_id,
              jsonb_build_object('source', 'provider_course_codes_refresh_v1', 'codes_for_course', r.codes_for_course, 'courses_for_code', r.courses_for_code,
                                 'held_by', r.held_by, 'change_ref', 'CF-247 s1818'))
      on conflict do nothing;
      v_conflicts := v_conflicts + 1;
      if jsonb_array_length(v_held) < 20 then v_held := v_held || jsonb_build_object('code', r.code, 'course_id', r.course_id); end if;  -- fixed: a sample for the reply
    elsif r.held_by = r.course_id then
      update catalogue.course_identifiers i set verified_at = now() where i.provider_id = p_provider and i.scheme = 'provider_course_code' and i.identifier = r.code;
      v_verified := v_verified + 1;
    else
      insert into catalogue.course_identifiers (course_id, provider_id, scheme, identifier, is_primary, verified_at)
      values (r.course_id, p_provider, 'provider_course_code', r.code, false, now())
      on conflict (provider_id, scheme, identifier) do nothing;
      v_stored := v_stored + 1;
    end if;
  end loop;
  return jsonb_build_object('provider_id', p_provider, 'pattern', v_re, 'stored', v_stored, 'verified', v_verified, 'conflicts', v_conflicts, 'conflict_sample', v_held);
end $function$;
comment on function security.provider_course_codes_refresh_v1(uuid) is 'CF-247 s1818: store the university''s own course codes (from bound official page addresses, identity.course_code_pattern or reader rule all.course_code_patterns) as course identifiers (provider_course_code); a code on two courses or two codes for one course is kept for a person, never stored. Nothing deleted.';
revoke all on function security.provider_course_codes_refresh_v1(uuid) from public, anon, authenticated;

create or replace function public.svc_provider_course_codes_refresh_v1(p_provider uuid)
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select security.provider_course_codes_refresh_v1(p_provider)
$function$;
revoke all on function public.svc_provider_course_codes_refresh_v1(uuid) from public, anon, authenticated;
grant execute on function public.svc_provider_course_codes_refresh_v1(uuid) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.provider_course_codes_refresh_v1', 'Layer 2', 'Courses', 'Store the university''s own course codes from bound page addresses as course identifiers (provider_course_code)', 'active', 's1818', 'COORD-20261208-434'),
  ('function', 'public.svc_provider_course_codes_refresh_v1', 'Layer 2', 'Courses', 'Service entry point of the provider course code store', 'active', 's1818', 'COORD-20261208-434')
on conflict do nothing;
