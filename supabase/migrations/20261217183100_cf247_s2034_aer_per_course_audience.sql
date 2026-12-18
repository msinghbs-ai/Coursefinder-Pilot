-- CF-247 s2034 Engine-AERPerCourseAudience (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664)
-- aer.heading_sections gains four optional roles, all off unless a university's rule names them:
--   audience=per_course   each stored course page must prove its own international view: a line holding an international_marker= phrase, and no
--                         line holding a domestic_marker= phrase (both: ambiguous; domestic only: refused; neither: unproved). Rows of a proved page
--                         are international; a refused page gives no row. No provider-wide audience stands in for the page.
--   domestic_marker=      also usable with another audience: a page holding one is refused as domestic-only.
--   edition=              the page must print one of these phrases (the edition the rule is for); otherwise the page is stale and gives no row.
--   boundaries=unique     a start or stop heading printed as a whole line more than once refuses the page (broken section boundaries).
-- The reader (coverage-sweep aer-table-map.ts) applies them before reading the block; proposals still go to Layer 4 for a person. AER53, country and
-- scale tables, prerequisites and course overrides are untouched: existing values read exactly as before.
-- Replaces: nothing
-- Retires: nothing

do $g$
declare d text; md text;
begin
  -- the mapping carries the new roles
  md := md5(pg_get_functiondef('security.aer_heading_section_mapping_v1(jsonb)'::regprocedure));
  if md <> '762704ece194f765ef28c9a2c3bbc95c' then raise exception 'aer_heading_section_mapping_v1 changed since s2034 was written (md5 %)', md; end if;
  md := md5(pg_get_functiondef('security.aer_heading_section_problem_v1(jsonb)'::regprocedure));
  if md <> 'f0674abee907d9e574fd2484d3297424' then raise exception 'aer_heading_section_problem_v1 changed since s2034 was written (md5 %)', md; end if;
  d := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure);
  md := md5(d);
  if md <> 'cc30506c04cc7f994be43ad73f1823f6' then raise exception 'reader_rule_check_v1 changed since s2034 was written (md5 %)', md; end if;
  if (select count(*) from regexp_matches(d, $o$!~ '\^\(start\|start_prefix\|stop\|or\|and\|skip\|audience\|max_lines\|kind:\[a-z_\]\+\)\$'$o$, 'g')) <> 1
     or (select count(*) from regexp_matches(d, $o$\(start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines\)$o$, 'g')) <> 1
  then raise exception 'reader_rule_check_v1 anchors not found once'; end if;
  d := replace(d, $o$!~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|kind:[a-z_]+)$'$o$,
                  $o$!~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|international_marker|domestic_marker|edition|boundaries|kind:[a-z_]+)$'$o$);
  d := replace(d, $o$(start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines)$o$,
                  $o$(start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines, international_marker, domestic_marker, edition, boundaries)$o$);
  execute d;
end $g$;

create or replace function security.aer_heading_section_mapping_v1(p_list jsonb)
returns jsonb language sql immutable set search_path to '' as $function$
  with x as (
    select o, lower(btrim(split_part(e, '=', 1))) r, btrim(substr(e, strpos(e, '=') + 1)) v
      from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(e, o)
     where strpos(e, '=') > 0),
  k as (select substr(r, 6) kind, min(o) o, jsonb_agg(v order by o) contains from x where r like 'kind:%' group by substr(r, 6))
  select jsonb_strip_nulls(jsonb_build_object(
    'shape', 'heading_section',
    'audience', (select v from x where r = 'audience' order by o limit 1),
    'skip_text_contains', (select jsonb_agg(v order by o) from x where r = 'skip'),
    'international_marker', (select jsonb_agg(v order by o) from x where r = 'international_marker'),  -- CF-247 s2034
    'domestic_marker', (select jsonb_agg(v order by o) from x where r = 'domestic_marker'),            -- CF-247 s2034
    'edition', (select jsonb_agg(v order by o) from x where r = 'edition'),                            -- CF-247 s2034
    'boundaries', (select v from x where r = 'boundaries' order by o limit 1),                        -- CF-247 s2034
    'section', jsonb_build_object(
      'start', (select jsonb_agg(v order by o) from x where r = 'start'),
      'start_prefix', (select jsonb_agg(v order by o) from x where r = 'start_prefix'),
      'stop', (select jsonb_agg(v order by o) from x where r = 'stop'),
      'kinds', (select jsonb_agg(jsonb_build_object('kind', kind, 'contains', contains) order by o) from k),
      'connectors', jsonb_build_object('or', (select jsonb_agg(v order by o) from x where r = 'or'), 'and', (select jsonb_agg(v order by o) from x where r = 'and')),
      'max_lines', (select case when v ~ '^[0-9]+$' then to_jsonb(v::int) else to_jsonb(v) end from x where r = 'max_lines' order by o limit 1))))
$function$;

do $g$
declare d text;
begin
  d := pg_get_functiondef('security.aer_heading_section_problem_v1(jsonb)'::regprocedure);
  if (select count(*) from regexp_matches(d, $o$  if p \? 'audience' and coalesce\(p->>'audience', ''\) not in \('international', 'domestic', 'all'\) then return 'audience is international, domestic or all'; end if;$o$, 'g')) <> 1
  then raise exception 'aer_heading_section_problem_v1 anchor not found once'; end if;
  d := replace(d, $o$  if p ? 'audience' and coalesce(p->>'audience', '') not in ('international', 'domestic', 'all') then return 'audience is international, domestic or all'; end if;$o$,
$o$  if p ? 'audience' and coalesce(p->>'audience', '') not in ('international', 'domestic', 'all', 'per_course') then return 'audience is international, domestic, all or per_course'; end if;
  -- CF-247 s2034 Engine-AERPerCourseAudience: per_course needs the university's own international marker; the other proofs are optional lists
  if p->>'audience' = 'per_course' and not p ? 'international_marker' then return 'audience per_course needs international_marker phrases'; end if;
  if p ? 'international_marker' then execute ok_list into v using p->'international_marker', 1, 2;
    if not coalesce(v, false) then return 'international_marker is a list of 1 to 20 phrases'; end if; end if;
  if p ? 'domestic_marker' then execute ok_list into v using p->'domestic_marker', 1, 2;
    if not coalesce(v, false) then return 'domestic_marker is a list of 1 to 20 phrases'; end if; end if;
  if p ? 'edition' then execute ok_list into v using p->'edition', 1, 2;
    if not coalesce(v, false) then return 'edition is a list of 1 to 20 phrases'; end if; end if;
  if p ? 'boundaries' and p->>'boundaries' is distinct from 'unique' then return 'boundaries is unique'; end if;$o$);
  execute d;
end $g$;

update pipeline.reader_rule_keys set help = help || ' CF-247 s2034 (optional, each off unless named): audience=per_course with international_marker= (each page proves its own international view; domestic_marker= refuses a domestic-only page), edition= (the page must print the edition) and boundaries=unique (a start or stop heading printed twice refuses the page).',
       used_by = used_by
 where field = 'aer' and rule_key = 'heading_sections' and strpos(help, 'CF-247 s2034') = 0;
