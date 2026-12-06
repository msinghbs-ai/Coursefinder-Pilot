-- COORD-279 and COORD-285. All jobs, receipts and scheduler changes are rolled back.
do $english$
declare
  provider constant uuid:='f4ed3151-b81e-46d9-8a6c-d7e302ab63ae';
  previous_job constant uuid:='a9ca9390-55ac-47a9-b21b-495ef7d241bf';
  mapping jsonb;
  hash text;
  sample uuid[];
  duplicate_version int;
  answer jsonb;
  submitted uuid;
  manifest pipeline.reader_job_manifests;
begin
  select v.mapping into strict mapping from pipeline.uni_adapter_mapping_versions v
    where v.provider_id=provider and v.version=5 and v.mapping ? 'english';
  hash:=encode(sha256(convert_to(mapping::text,'UTF8')),'hex');
  select max(version)+1 into duplicate_version from pipeline.uni_adapter_mapping_versions where provider_id=provider;
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
    values(provider,duplicate_version,mapping,'draft','s1698 fixture duplicate','s1698-manifest','fixture');

  select array_agg((item->>'evidence_id')::uuid order by item->>'evidence_id') into sample
  from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) item
  where m.job_id=previous_job;
  if cardinality(sample) is distinct from 16 then raise exception 'Expected the retained 16-item Divinity sample'; end if;
  answer:=public.svc_ondemand_submit_v1(provider,'page_text_v1',sample,'module-qualification',mapping,null,
    'COORD-279 pinned workflow regression','page-text-v1');
  if jsonb_array_length(answer->'jobs') is distinct from 1 then raise exception 'Expected one Divinity job'; end if;
  submitted:=(answer#>>'{jobs,0}')::uuid;
  if (select mappings->0->>'mapping_version' from pipeline.reader_job_manifests where job_id=submitted)
      is distinct from duplicate_version::text then raise exception 'Test did not reproduce ambiguous version resolution'; end if;
  perform security.workflow_requalify_pin_v1(submitted,provider,5,hash);
  select * into strict manifest from pipeline.reader_job_manifests where job_id=submitted;
  if manifest.route<>'page_text_v1' or manifest.items_count<>16
    or not(manifest.mappings @> jsonb_build_array(jsonb_build_object('provider_id',provider,'mapping_version',5,'mapping_sha256',hash)))
    or not (array(select (item->>'evidence_id')::uuid from jsonb_array_elements(manifest.items) item) @> sample) then
    raise exception 'The pinned English manifest changed its provider, hash or cohort';
  end if;
end $english$;

do $workflow$
declare
  provider uuid;
  draft_number int;
  run uuid;
  answer jsonb;
  before_count int;
begin
  select p.id into strict provider from catalogue.providers p join ref.countries c on c.id=p.country_id
    join ref.provider_types t on t.id=p.provider_type_id
    where c.iso_alpha2='AU' and t.code='university' order by p.id limit 1;
  select coalesce(max(v.version),0)+1 into draft_number from pipeline.uni_adapter_mapping_versions v where v.provider_id=provider;
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
  values(provider,draft_number,'{"fee":{"fixture":"no course pattern"}}','draft','s1698 fixture','s1698-workflow','fixture');
  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,next_at,sandbox,mapping_versions)
  values(provider,'scheduled','s1698 rollback','fixture','university.requalify',1,'university',provider,1,now(),true,
    jsonb_build_object('fees',draft_number)) returning id into run;
  insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,run_id)
  select provider,draft_number,'fees',encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex'),run
  from pipeline.uni_adapter_mapping_versions v where v.provider_id=provider and v.version=draft_number;
  select count(*) into before_count from pipeline.mapping_module_activations;
  answer:=security.workflow_advance_v1(run);
  if answer->>'stage' is distinct from 'requalify' or answer#>>'{answer,reason}' is distinct from 'NO_COURSE_PAGE_PATTERN'
    or not exists(select from pipeline.workflow_requalifications w join pipeline.university_runs u on u.id=w.run_id
      where w.run_id=run and w.finished_at is not null and w.job_id is null and u.state='refused')
    or (select count(*) from pipeline.mapping_module_activations)<>before_count then
    raise exception 'Ordinary dispatch did not retain a scoped hold before D56: %',answer;
  end if;
end $workflow$;
do $english_workflow$
declare
  provider constant uuid:='f4ed3151-b81e-46d9-8a6c-d7e302ab63ae';
  mapping jsonb;
  hash text;
  draft_number int;
  base_number int;
  run uuid;
  job uuid;
  answer jsonb;
begin
  select v.mapping into strict mapping from pipeline.uni_adapter_mapping_versions v
  where v.provider_id=provider and v.version=5 and v.mapping ? 'english';
  hash:=encode(sha256(convert_to(mapping::text,'UTF8')),'hex');
  select max(v.version)+1 into draft_number from pipeline.uni_adapter_mapping_versions v where v.provider_id=provider;
  select active_version into base_number from pipeline.mapping_module_state where provider_id=provider and module='english';
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
  values(provider,draft_number,mapping,'draft','s1698 English fixture','s1698-dispatch','fixture');
  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,next_at,sandbox,mapping_versions)
  values(provider,'scheduled','s1698 English rollback','fixture','university.requalify',1,'university',provider,1,now(),true,
    jsonb_build_object('english',draft_number)) returning id into run;
  insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,base_version,run_id)
  values(provider,draft_number,'english',hash,base_number,run);

  answer:=security.workflow_advance_v1(run);
  select job_id into job from pipeline.workflow_requalifications where run_id=run;
  if answer->>'stage' is distinct from 'requalify' or answer#>>'{answer,status}' is distinct from 'wait'
    or not exists(select from pipeline.reader_job_manifests m where m.job_id=job and m.route='page_text_v1'
      and m.items_count>0 and m.mappings @> jsonb_build_array(jsonb_build_object('provider_id',provider,
        'mapping_version',draft_number,'mapping_state','draft','mapping_sha256',hash)))
    or security.workflow_advance_v1(run) ? 'skipped' then
    raise exception 'Ordinary requalify dispatch did not submit a pinned English job: %',answer;
  end if;
  if (select w.job_id from pipeline.workflow_requalifications w where w.run_id=run) is distinct from job
    then raise exception 'Polling created a duplicate English job'; end if;
end $english_workflow$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1698 (Divinity manifest, ordinary submission and scoped hold)'; end $done$;
