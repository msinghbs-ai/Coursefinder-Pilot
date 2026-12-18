-- CF-247 s2036 Engine-AERPerCourseAudience correction (Platform Admin approval by name, #3664; PC-V743-ACCEPT-1812 and PC-V743-AU53-26 negatives)
-- The reader (aer-table-map.ts) now looks for international_marker, domestic_marker and edition only in the entry block's own context, never in
-- navigation, footers or another offering's text elsewhere on the page, and boundaries=unique uses the parser's own start and stop predicates (a stop
-- heading's prefix counts as a stop). The context is the block's lines plus marker_lines lines before its start (role marker_lines=0 to 20, default 0).
-- This migration only teaches the mapping, its check and the rule check the marker_lines role. No live rule uses the s2034 roles (checked before
-- release), so nothing reads differently today.
-- Replaces: security.aer_heading_section_mapping_v1 (live md5 975f3ec1849ea40bbc5fdd87257d5f00), security.aer_heading_section_problem_v1
--   (51e0dcf34ef834a6a3f78661c8f61685) and security.reader_rule_check_v1 (c62ae915b2a2050bfc73fef92eb5eabe): one guarded edit each
-- Retires: nothing
do $g$
declare d text; md text; a text;
begin
  d := pg_get_functiondef('security.aer_heading_section_mapping_v1(jsonb)'::regprocedure); md := md5(d);
  if md <> '975f3ec1849ea40bbc5fdd87257d5f00' then raise exception 'aer_heading_section_mapping_v1 changed (md5 %)', md; end if;
  a := $o$    'boundaries', (select v from x where r = 'boundaries' order by o limit 1),                        -- CF-247 s2034$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'mapping anchor not found once'; end if;
  execute replace(d, a, a || $o$
    'marker_lines', (select case when v ~ '^[0-9]+$' then to_jsonb(v::int) else to_jsonb(v) end from x where r = 'marker_lines' order by o limit 1),  -- CF-247 s2036$o$);

  d := pg_get_functiondef('security.aer_heading_section_problem_v1(jsonb)'::regprocedure); md := md5(d);
  if md <> '51e0dcf34ef834a6a3f78661c8f61685' then raise exception 'aer_heading_section_problem_v1 changed (md5 %)', md; end if;
  a := $o$  if p ? 'boundaries' and p->>'boundaries' is distinct from 'unique' then return 'boundaries is unique'; end if;$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'problem anchor not found once'; end if;
  execute replace(d, a, a || $o$
  -- CF-247 s2036: the lines before an entry block that count as its context
  if p ? 'marker_lines' and not (jsonb_typeof(p->'marker_lines') = 'number' and (p->>'marker_lines')::numeric between 0 and 20
                                 and (p->>'marker_lines')::numeric = trunc((p->>'marker_lines')::numeric)) then return 'marker_lines is 0 to 20'; end if;$o$);

  d := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure); md := md5(d);
  if md <> 'c62ae915b2a2050bfc73fef92eb5eabe' then raise exception 'reader_rule_check_v1 changed (md5 %)', md; end if;
  a := $o$international_marker|domestic_marker|edition|boundaries|kind:[a-z_]+$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'rule check anchor not found once'; end if;
  d := replace(d, a, $o$international_marker|domestic_marker|edition|boundaries|marker_lines|kind:[a-z_]+$o$);
  a := $o$international_marker, domestic_marker, edition, boundaries)$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'rule check message anchor not found once'; end if;
  execute replace(d, a, $o$international_marker, domestic_marker, edition, boundaries, marker_lines)$o$);
end $g$;

update pipeline.reader_rule_keys set help = help || ' CF-247 s2036: markers and the edition count only in the entry block''s own lines and marker_lines= lines before it (0 to 20, default 0); boundaries=unique uses the parser''s start and stop predicates.'
 where field = 'aer' and rule_key = 'heading_sections' and strpos(help, 'CF-247 s2036') = 0;
