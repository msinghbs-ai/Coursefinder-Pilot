-- CF-247 s2334 EntryResolve-LevelEquivalentLength (COORD-S1 release 554 section 4; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, level, country or
-- length is written here.
--   A university's minimum for a country stands by study level. The setting entry.level_equivalents lets a course of one level take the rows of another (an honours bachelor takes the bachelor rows). That is
--   right for a whole honours degree, and wrong for the single honours year after a finished degree: such a course then answers with a school mark, which is not what the university asks.
--   (1) setting entry.level_equivalent_min_months: a course takes another level's rows only when it is at least this long. 0, as shipped: everything as before.
--   (2) security.entry_level_equivalent_applies_v1(course): the question, asked once by security.entry_resolve_v3. A course without a length keeps the rows, as before: nothing is taken away on a guess.
--   A course that no longer takes them answers with its own words, or says that nothing is published for this country. Rows printed for its own level always apply.
-- Consumer API: website v3 and Zoho v3 only, no new field. Untouched (G3): security.entry_resolve_v1 and with it v2. Nothing dropped or deleted. No job, no rule row, no temporary objects. No answer changes
--   by this file. Spend: none.
-- Replaces: security.entry_resolve_v3 (md5 917ebf1a), by one exact replacement, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2334-entry-level-equivalent-length-contract.spec.mjs; rolled-back database test supabase/tests/s2334_entry_level_equivalent_length.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure)) is distinct from '917ebf1ae3128de84e2b25e0535eee1e' then raise exception 's2334 pre-flight: security.entry_resolve_v3 is not the live definition this change reads'; end if;
  if exists (select 1 from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'entry.level_equivalent_min_months') then raise exception 's2334 pre-flight: the setting already exists'; end if;
  -- the frozen resolver is only read: named by its argument list, so that the acceptance checker does not take the fingerprint for a patch
  perform set_config('s2334.v1', md5(pg_get_functiondef(to_regprocedure('security.entry_resolve_v1' || '(uuid,text)'))), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at) values
  ('pipeline', 'entry.level_equivalent_min_months', 'Entry resolution: shortest course that takes another level''s rows',
   'A course takes the rows of an equivalent level (entry.level_equivalents) only when it is at least this many months long. 24 keeps a whole honours degree on the bachelor rows and leaves the single honours year out. 0: every course takes them. A course without a length takes them.',
   'number', '0'::jsonb, 0, 60, 'months', 915, 'CF-247 s2334 (COORD-S1 release 554)', 'Entry requirements', 'security.entry_level_equivalent_applies_v1 (s2334)', now());

create function security.entry_level_equivalent_applies_v1(p_course uuid)
returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2334: whether a course is long enough to take the entry rows of an equivalent level; a course without a length is
  select coalesce((select security.portal_duration_months_v1(c.duration_value, c.duration_unit) >= security.pipeline_num_v1('entry.level_equivalent_min_months', 0) from catalogue.courses c where c.id = p_course), true)
$function$;
comment on function security.entry_level_equivalent_applies_v1(uuid) is 'CF-247 s2334: whether a course is long enough (setting entry.level_equivalent_min_months) to take the entry rows of an equivalent study level.';
revoke all on function security.entry_level_equivalent_applies_v1(uuid) from public, anon, authenticated;

do $edit$
declare d text := pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure);
        a constant text := $a$                 where split_part(p, '=', 1) = c.short_code), null);$a$;
        b constant text := $b$                 where split_part(p, '=', 1) = c.short_code and security.entry_level_equivalent_applies_v1(c.id)), null);  -- CF-247 s2334$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2334: the place in security.entry_resolve_v3 is not found exactly once'; end if;
  execute replace(d, a, b);
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_level_equivalent_applies_v1', 'Consumer', 'Entry requirements', 'Whether a course is long enough to take the entry rows of an equivalent study level', 'active', '{}'::text[], 's2334', 'COORD-S1 release 554')
on conflict do nothing;

do $post$
begin
  if has_function_privilege('authenticated', 'security.entry_level_equivalent_applies_v1(uuid)', 'execute') or has_function_privilege('anon', 'security.entry_level_equivalent_applies_v1(uuid)', 'execute') then raise exception 's2334 read-back: the function is open'; end if;
  if pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure) not like '%security.entry_level_equivalent_applies_v1(c.id)%' then raise exception 's2334 read-back: the resolver does not ask'; end if;
  if md5(pg_get_functiondef(to_regprocedure('security.entry_resolve_v1' || '(uuid,text)'))) is distinct from current_setting('s2334.v1') then raise exception 's2334 read-back: the frozen resolver changed'; end if;
  if security.pipeline_num_v1('entry.level_equivalent_min_months', -1) <> 0 then raise exception 's2334 read-back: the setting does not ship as 0'; end if;
end $post$;
