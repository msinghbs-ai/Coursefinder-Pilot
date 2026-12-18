-- CF-247 s2034: rolled back. Every live aer.heading_sections value still maps and passes unchanged; the new roles are read; per_course needs an
-- international marker; the rule check accepts the new roles and still refuses an unknown role.
do $t$
declare r record; m jsonb; n int := 0; x text;
begin
  for r in select id, value from pipeline.reader_rules where field = 'aer' and rule_key = 'heading_sections' and state = 'active' loop
    m := security.aer_heading_section_mapping_v1(r.value);
    if security.aer_heading_section_problem_v1(m) is not null then raise exception 'live rule % now refused: %', r.id, security.aer_heading_section_problem_v1(m); end if;
    if m ?| array['international_marker', 'domestic_marker', 'edition', 'boundaries'] then raise exception 'live rule % gained a role', r.id; end if;
    n := n + 1;
  end loop;
  m := security.aer_heading_section_mapping_v1('["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","audience=per_course","international_marker=Open to international students","domestic_marker=Citizens only","edition=Edition marker","boundaries=unique"]'::jsonb);
  if security.aer_heading_section_problem_v1(m) is not null then raise exception 'new roles refused: %', security.aer_heading_section_problem_v1(m); end if;
  if m->'international_marker' <> '["Open to international students"]'::jsonb or m->>'boundaries' <> 'unique' or m->'edition' <> '["Edition marker"]'::jsonb then raise exception 'roles not mapped: %', m; end if;
  x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","audience=per_course"]'::jsonb));
  if x is distinct from 'audience per_course needs international_marker phrases' then raise exception 'per_course without marker: %', x; end if;
  x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","boundaries=twice"]'::jsonb));
  if x is distinct from 'boundaries is unique' then raise exception 'boundaries: %', x; end if;
  perform security.reader_rule_check_v1('aer', 'heading_sections', '["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","audience=per_course","international_marker=Open to international students"]'::jsonb, null);
  begin perform security.reader_rule_check_v1('aer', 'heading_sections', '["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","audiences=all"]'::jsonb, null);
    raise exception 'unknown role accepted';
  exception when sqlstate '22023' then null; end;
  if n < 0 then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2034 live heading rules unchanged %', n;
end $t$;
