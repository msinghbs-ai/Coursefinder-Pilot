-- Rollback regression cases independent of any institution's configuration.
do $cases$
declare v jsonb; e jsonb:='{"test":"IELTS","overall":6.5,"min_each":6}'; m jsonb:='{"country_code":"IN","qualification_name":"Standard XII","curriculum_heading":"CBSE","min_value":80,"grade_scale":"percent"}';
  a jsonb:='{"stable_key":"award-one","component":"living_allowance","basis":"annual","academic_year":2027,"is_maximum":false,"amount":30000,"currency":"AUD","publish":false}';
begin
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall_score":6.5,"component_scores":{"writing":6,"reading":6,"listening":6,"speaking":6}}')->>'verdict'<>'agree' then raise exception 'Explicit equal bands failed'; end if;
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall":6.5,"lowest_band":6}')->>'verdict'='agree' then raise exception 'An unlabelled floor was treated as all four components'; end if;
  if security.engine_module_comparison_v1('matrix_compare',m,m-'curriculum_heading')->>'verdict'='agree' or security.engine_module_comparison_v1('matrix_compare',m,m||'{"grade_scale":"GPA"}')->>'verdict'='agree' then raise exception 'Ungrounded curriculum or wrong scale accepted'; end if;
  if security.engine_module_comparison_v1('component_compare',a,a||'{"academic_year":2026}')->>'verdict'='agree' or security.engine_module_comparison_v1('component_compare',a,a||'{"component":"tuition_offset"}')->>'verdict'='agree' or security.engine_module_comparison_v1('component_compare',a,a||'{"publish":true}')->>'verdict'='agree' then raise exception 'Wrong edition, component or publication status accepted'; end if;
end $cases$;
