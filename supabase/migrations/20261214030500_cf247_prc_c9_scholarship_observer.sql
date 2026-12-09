-- CF-247 PR-C item C9 (9 Dec 2026, S2-Build; COORD-20261209-026, expansion finding B4 in COORD-EXPAND-20261209-010; PR-C approved by name by
-- the Platform Admin 9 Dec 17:45 AEDT). The scholarships module observer compares like with like.
-- security.engine_module_observation_v1 (scholarships branch, the independent reading the scholarships module qualification compares with)
-- needed the page title to equal the award name, needed exactly one edition year on the page, and skipped every "up to" amount. Reviewed
-- scholarship rows are mostly maximums with no year, and many pages carry the award name as a heading rather than as the title, so the module
-- could not qualify.
--   - The award may be named by the page title or by a heading on the page that equals the award name.
--   - A reviewed row with no academic year is compared without one (no edition is required, and none is given); a row with a year still needs
--     exactly one edition on the page.
--   - An "up to" maximum agrees only with a reviewed maximum, and a plain amount only with a reviewed plain amount. The maximum wording and the
--     range wording (always skipped) are reader rules: all.scholarship_maximum_patterns and all.scholarship_range_patterns. No range row: no
--     amount is read (a gap, never a range taken as one amount).
-- Guards: the live body is md5-checked and each edit point must be found exactly once. G1: no job. G2: no operational value. G3: no consumer
-- object. No spend. No catalogue value. Nothing is dropped or deleted.
-- Replaces: security.engine_module_observation_v1 (prosrc md5 b5b33cd16fdfef3b8a613e767ae4032b): the scholarships branch as above
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'scholarship_maximum_patterns', 'Scholarship maximum wording',
   'Regular expression fragments (case ignored) that mark a scholarship amount as a maximum ("up to"). Such an amount agrees only with a reviewed maximum.',
   'regex_list', null, 0, 'patterns', 'security.engine_module_observation_v1 (scholarships module qualification)', true, 68, 'CF-247 PR-C C9'),
  ('all', 'scholarship_range_patterns', 'Scholarship range wording',
   'Regular expression fragments (case ignored) that mark a line as a range of amounts; such a line is never read as one amount. No row: no scholarship amount is read.',
   'regex_list', null, 1, 'patterns', 'security.engine_module_observation_v1 (scholarships module qualification)', true, 69, 'CF-247 PR-C C9')
on conflict (field, rule_key) do nothing;

do $do$
declare
  v_def text; i int;
  olds text[] := array[
    $o$        precedence int; chosen int; ambiguous boolean:=false; level_code text; title text; proof boolean; actual_rule text;
$o$,
    $o$    if route<>'page_text_v1' or lower(o->>'title') is distinct from lower(c.expected->>'award_name') then return null; end if;
    contents:=o->>'text';
$o$,
    $o$        if cardinality(editions) is distinct from 1 or editions[1] !~ '^[0-9]{4}$' then continue; end if;$o$,
    $o$          if line ~* '(up to|maximum|between .+ and|[0-9]\s*[-–]\s*[$0-9])' then continue; end if;$o$,
    $o$            'academic_year',editions[1]::int,'basis',rule->>'duration_basis','is_maximum',false);$o$];
  news text[] := array[
    $n$        precedence int; chosen int; ambiguous boolean:=false; level_code text; title text; proof boolean; actual_rule text;
        v_max boolean; v_maxrx text; v_rangerx text;  -- PR-C C9
$n$,
    $n$    -- PR-C C9: the award is named by the page title or by a heading equal to the award name
    if route<>'page_text_v1' or not (lower(btrim(coalesce(o->>'title',''))) = lower(btrim(c.expected->>'award_name'))
       or exists(select from jsonb_array_elements(case when jsonb_typeof(o->'headings')='array' then o->'headings' else '[]'::jsonb end) h
                 where lower(btrim(h->>'text')) = lower(btrim(c.expected->>'award_name')))) then return null; end if;
    contents:=o->>'text';
    v_maxrx:=security.reader_rule_regex_v1(security.reader_rule_v1(c.provider_id,'all','scholarship_maximum_patterns',null),'alternation');
    v_rangerx:=security.reader_rule_regex_v1(security.reader_rule_v1(c.provider_id,'all','scholarship_range_patterns',null),'alternation');
$n$,
    $n$        -- PR-C C9: a reviewed row with no year is compared without one; a row with a year needs exactly one edition on the page
        if c.expected->>'academic_year' is not null and (cardinality(editions) is distinct from 1 or editions[1] !~ '^[0-9]{4}$') then continue; end if;$n$,
    $n$          -- PR-C C9: a range is never one amount; an "up to" maximum agrees only with a reviewed maximum, a plain amount only with a plain one
          v_max:=v_maxrx is not null and line ~* v_maxrx;
          if v_rangerx is null or line ~* v_rangerx or v_max <> coalesce((c.expected->>'is_maximum')::boolean,false) then continue; end if;$n$,
    $n$            'academic_year',case when c.expected->>'academic_year' is not null then editions[1]::int end,'basis',rule->>'duration_basis','is_maximum',v_max);$n$];
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)'::regprocedure) <> 'b5b33cd16fdfef3b8a613e767ae4032b' then
    raise exception 'C9: security.engine_module_observation_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)'::regprocedure);
  for i in 1 .. array_length(olds, 1) loop
    if (length(v_def) - length(replace(v_def, olds[i], ''))) / length(olds[i]) <> 1 then
      raise exception 'C9: edit point % of engine_module_observation_v1 is not found exactly once', i;
    end if;
    v_def := replace(v_def, olds[i], news[i]);
  end loop;
  execute v_def;
  if position('PR-C C9' in (select prosrc from pg_proc where oid = 'security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)'::regprocedure)) = 0 then
    raise exception 'C9: edit not applied';
  end if;
end
$do$;
