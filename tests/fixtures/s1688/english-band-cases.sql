-- Rollback regression cases independent of any institution's configuration.
do $cases$
declare e jsonb:='{"test":"IELTS","overall":6.5,"min_each":6}';
begin
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall_score":6.5,"component_scores":{"writing":6,"reading":6,"listening":6,"speaking":6}}')->>'verdict'<>'agree' then raise exception 'Explicit equal bands failed'; end if;
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall":6.5,"lowest_band":6}')->>'verdict'='agree' then raise exception 'An unlabelled floor was treated as all four components'; end if;
end $cases$;

-- Use an admitted research-course receipt, the matching mapping and the independently stored policy page.
do $english$
declare f record; c pipeline.module_comparison_cases; answer jsonb; case_id bigint; m jsonb;
begin
  select v.provider_id,v.mapping,b.receipt_id receipt,raw.evidence_id,raw.output into strict f from pipeline.uni_adapter_mapping_versions v
    join pipeline.english_comparison_baselines b on b.provider_id=v.provider_id and b.expected->>'policy_rule'='CSU-HDR'
    join pipeline.reader_job_results raw on raw.evidence_id=b.evidence_id and raw.evidence_sha256=b.evidence_sha256 and raw.route='page_text_v1' and raw.status='ok'
    where v.mapping ? 'english' order by v.version desc,b.receipt_id desc limit 1;
  perform security.english_comparison_prepare_v1(f.provider_id);
  perform security.english_comparison_prepare_v1(f.provider_id);
  select * into strict c from pipeline.module_comparison_cases where provider_id=f.provider_id and receipt_id=f.receipt;
  if (select count(*) from pipeline.module_comparison_cases where provider_id=f.provider_id) is distinct from
     (select count(*) from pipeline.english_comparison_baselines where provider_id=f.provider_id) then raise exception 'Incomplete or duplicated admitted cohort'; end if;
  answer:=security.engine_module_observation_v1(c,f.mapping,f.output,'page_text_v1');
  if security.engine_module_comparison_v1('band_compare',c.expected,answer)->>'verdict' is distinct from 'agree' then raise exception 'Admitted HDR band failed independent source comparison: %',answer; end if;
  m:=jsonb_set(f.mapping,'{english,levels,HDR,IELTS,overall}','8');
  if security.engine_module_observation_v1(c,m,f.output,'page_text_v1') is not null then raise exception 'Unprinted configured band was accepted'; end if;
end $english$;

do $grade$
declare sample text:='Occupational English Test overall grade C+ reading grade C+ writing grade B listening grade B speaking grade C+';
        mixed text:='IELTS and Duolingo English Test overall score 7 reading 7'; got jsonb;
begin
  got:=security.engine_english_policy_observation_v1(sample,sample,'OET');
  if got->>'score_grade' is distinct from 'C+' or got#>>'{subtest_grades,writing}' is distinct from 'B' or got ? 'overall' then raise exception 'Grade-only evidence was changed'; end if;
  if security.engine_english_policy_observation_v1(mixed,mixed,'IELTS') is not null then raise exception 'Mixed test passage accepted'; end if;
end $grade$;
