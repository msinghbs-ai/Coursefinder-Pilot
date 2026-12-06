-- COORD-286. Rolled-back syntax proof. It keeps the existing exact quote and selector guards.
do $patch$
declare
  body text:=pg_get_functiondef('security.engine_english_policy_observation_v1(text,text,text)'::regprocedure);
  total_old text:=$old$(?:overall(?: score)?|total score)$old$;
  total_new text:=$new$(?:overall(?: band score| score)?|total score)$new$;
  floor_old text:=$old$  select array_agg(distinct m[1]) into floor from regexp_matches(snippet,'(?:no (?:individual )?(?:score|band|component) (?:below|less than|lower than)|minimum(?: score)? in each (?:band|component)(?: of)?)[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;$old$;
  floor_new text:=$new$  select array_agg(distinct scores.value) into floor from (
    select m[1] value from regexp_matches(snippet,'(?:no (?:individual )?(?:score|band|component) (?:below|less than|lower than)|minimum(?: score)? in each (?:band|component)(?: of)?)[ :]+([0-9]+(?:[.][0-9]+)?)','g') m
    union all
    select m[1] from regexp_matches(snippet,'minimum score of[ :]+([0-9]+(?:[.][0-9]+)?) in each of the (?:bands|components)\M','g') m
  ) scores;$new$;
begin
  if md5(body)<>'e36200e5f299bff2885b79c51ba72837'
    or (length(body)-length(replace(body,total_old,'')))/length(total_old)<>1
    or (length(body)-length(replace(body,floor_old,'')))/length(floor_old)<>1 then
    raise exception 'DEVC: the reviewed English parser definition changed';
  end if;
  execute replace(replace(body,total_old,total_new),floor_old,floor_new);
end $patch$;

do $proof$
declare
  source_text text;
  mapping jsonb;
  sample pipeline.module_comparison_cases;
  observation jsonb;
  course_title text:='Bachelor of Science and Master of Nutrition and Dietetics';
  nutrition text:='Bachelor of Science and Master of Nutrition and Dietetics IELTS: Overall band score of 7.0 or better with a minimum score of 6.5 in each of the components';
  veterinary text:='Bachelor of Veterinary Biology and Doctor of Veterinary Medicine IELTS: Overall band score of 7.0 or better with a minimum score of 7.0 in each of the components';
  legacy text:='IELTS: Overall score of 7.0 and no component below 6.5';
  conflicting text:='IELTS: Overall band score of 7.0, no component below 6.0 and a minimum score of 6.5 in each of the components';
  unrelated text:='IELTS: An overall test limit of 7.0 could be exceeded by up to 1 point';
begin
  select r.output->>'text',v.mapping into strict source_text,mapping
  from pipeline.workflow_requalifications q join pipeline.reader_job_item_results r on r.job_id=q.job_id
  join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(q.provider_id,q.draft_version)
  where q.run_id='f82c6695-961e-4685-bb42-97c42b47ad97' and r.outcome='new'
    and r.stored_by_job=r.job_id and r.status='ok';

  observation:=security.engine_english_policy_observation_v1(source_text,nutrition,'IELTS');
  if observation->'overall' is distinct from '7.0'::jsonb or observation->'min_each' is distinct from '6.5'::jsonb then
    raise exception 'DEVC: the retained Nutrition source did not yield its exact printed pair'; end if;
  observation:=security.engine_english_policy_observation_v1(source_text,veterinary,'IELTS');
  if observation->'overall' is distinct from '7.0'::jsonb or observation->'min_each' is distinct from '7.0'::jsonb then
    raise exception 'DEVC: the retained Veterinary source did not yield its exact printed pair'; end if;
  if security.engine_english_policy_observation_v1(legacy,legacy,'IELTS')->'min_each' is distinct from '6.5'::jsonb
    or security.engine_english_policy_observation_v1(conflicting,conflicting,'IELTS') is not null
    or security.engine_english_policy_observation_v1(unrelated,unrelated,'IELTS') is not null
    or security.engine_english_policy_observation_v1(nutrition||' aside '||nutrition,nutrition,'IELTS') is not null
    or security.engine_english_policy_observation_v1(source_text,nutrition,'TOEFL_IBT') is not null then
    raise exception 'DEVC: legacy support or a comparison refusal changed'; end if;

  select c.* into strict sample from pipeline.module_comparison_cases c
  join catalogue.courses course on course.id=(c.expected->>'course_id')::uuid
  where c.module='english' and c.expected->>'policy_rule'='USYD-NAMED' and c.expected->>'test'='IELTS'
    and course.canonical_title=course_title;
  if security.engine_module_observation_v1(sample,mapping,jsonb_build_object('text',source_text),'page_text_v1') is not null then
    raise exception 'DEVC: a missing programme selector was accepted'; end if;
  -- Simulate only the corrected literal evidence and selector. The live draft remains as saved.
  mapping:=jsonb_set(mapping,'{english,rules}',jsonb_build_array(jsonb_build_object('rule_id','USYD-NAMED',
    'precedence',2,'match',jsonb_build_object('exact_titles',jsonb_build_array(course_title)),'level','7.0/6.5')));
  mapping:=jsonb_set(mapping,'{english,levels,7.0/6.5,quote}',to_jsonb(nutrition));
  observation:=security.engine_module_observation_v1(sample,mapping,jsonb_build_object('text',source_text),'page_text_v1');
  if security.engine_module_comparison_v1('band_compare',sample.expected,observation)->>'verdict' is distinct from 'agree' then
    raise exception 'DEVC: the exact corrected selector and quote did not meet the existing comparison'; end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC English syntax (exact source phrase, conflict refusals, unchanged selector gate)'; end $done$;
