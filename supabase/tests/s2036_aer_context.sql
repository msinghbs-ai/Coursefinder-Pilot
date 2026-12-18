-- CF-247 s2036: rolled back. Live heading rules still map and pass unchanged; marker_lines is mapped and bounded; the rule check accepts it.
do $t$
declare r record; m jsonb; n int := 0; x text;
begin
  for r in select id, value from pipeline.reader_rules where field = 'aer' and rule_key = 'heading_sections' and state = 'active' loop
    m := security.aer_heading_section_mapping_v1(r.value);
    if security.aer_heading_section_problem_v1(m) is not null then raise exception 'live rule % refused: %', r.id, security.aer_heading_section_problem_v1(m); end if;
    if m ? 'marker_lines' then raise exception 'live rule % gained marker_lines', r.id; end if;
    n := n + 1;
  end loop;
  m := security.aer_heading_section_mapping_v1('["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","audience=per_course","international_marker=Open to international students","marker_lines=2"]'::jsonb);
  if m->'marker_lines' <> '2'::jsonb or security.aer_heading_section_problem_v1(m) is not null then raise exception 'marker_lines not mapped: %', m; end if;
  x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","marker_lines=21"]'::jsonb));
  if x is distinct from 'marker_lines is 0 to 20' then raise exception 'marker_lines bound: %', x; end if;
  perform security.reader_rule_check_v1('aer', 'heading_sections', '["start=Entry requirements","stop=How to apply","kind:prior_qualification=bachelor degree","marker_lines=3"]'::jsonb, null);
  if n < 0 then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2036 live heading rules unchanged %', n;
end $t$;
