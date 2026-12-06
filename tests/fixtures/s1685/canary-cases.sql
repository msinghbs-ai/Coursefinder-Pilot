-- Run only in the rolled-back rehearsal. The callback fixture never submits a reader job or changes a catalogue record.
do $cases$
declare
  example record; v_specimen uuid; r uuid; j uuid:=gen_random_uuid(); answer jsonb; failed boolean:=false; n int;
  stamp text:='s1685-rollback-'||txid_current()::text; intended text; compare jsonb;
begin
  if security.page_site_fingerprint_v1('https://example.edu/course','["https://cdn.invalid/wp-content/themes/other/main.js","//cdn.invalid/theme.js"]') is not null
    or security.page_site_fingerprint_v1('https://example.edu/course','["/themes/custom/t/a.js","/themes/custom/u/b.js"]') is not null
    or security.page_site_fingerprint_v1('https://example.edu/course','["/wp-content/themes/study/main.js","https://example.edu/wp-content/themes/study/other.js"]') is distinct from '{"platform":"wordpress","template":"study"}'::jsonb
  then raise exception 'template markers did not isolate the first-party template'; end if;
  select s.provider_id,s.active_version,e.id eid,e.content_hash sha, c.id course_id, encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex') mh into strict example
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on (s.provider_id,s.active_version)=(m.provider_id,m.version)
    join catalogue.courses c on c.provider_id=s.provider_id join pipeline.evidence_artifacts e on e.entity_id=c.id
    where s.module='fees' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' limit 1;
  compare:='{"status":"read","value":12345}';
  v_specimen:=public.svc_module_golden_page_v1(example.provider_id,'fees',example.eid,2027,compare,'Rollback fixture');
  begin
    perform public.svc_module_golden_page_v1(gen_random_uuid(),'fees',example.eid,2027,compare,'Wrong university');
    raise exception 'foreign evidence accepted';
  exception when others then if sqlerrm<>'Specimen evidence belongs to another provider' then raise; end if; end;
  perform security.module_canary_start_v1();
  perform security.module_canary_start_v1();
  select count(*),min(run_id::text)::uuid into n,r from pipeline.module_canary_checks where module_canary_checks.specimen=v_specimen;
  if n<>1 then raise exception 'Expected one sandbox run, got %',n; end if;
  select build into intended from pipeline.university_runs where id=r and sandbox;
  insert into pipeline.reader_jobs(id,route,reader_version,slot,items_total,state,requested_by,reason) values(j,'fields_v1',stamp,'reader-01',1,'done',stamp,stamp);
  insert into pipeline.reader_job_manifests(job_id,route,domains,reader_version,mappings,items,items_count,settings_json_sha256)
   values(j,'fields_v1',array['fees'],stamp,jsonb_build_array(jsonb_build_object('provider_id',example.provider_id,'mapping_sha256',example.mh,'mapping_version',example.active_version)),
     jsonb_build_array(jsonb_build_object('evidence_id',example.eid,'sha256',example.sha)),1,repeat('1',64));
  insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256,reader_build)
    values(example.eid,'fields_v1',stamp,j,'ok','{"fee":{"amount":12000}}',example.sha,intended);
  insert into pipeline.reader_job_items(job_id,evidence_id,route,result_reader_version,outcome,status,fenced) values(j,example.eid,'fields_v1',stamp,'new','ok',true);
  update pipeline.module_canary_checks set job_id=j,mapping_version=example.active_version,mapping_hash=example.mh where run_id=r;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->>'reason' is distinct from 'FIELD_DRIFT' or not exists(select from pipeline.module_golden_pages where id=v_specimen and held)
    or not exists(select from pipeline.enrichment_flags where entity_key=v_specimen::text and state='raised')
    or not exists(select from pipeline.university_runs where id=r and state='failed')
  then raise exception 'No scoped operational hold for a verified mismatch: %', answer; end if;
  create temporary table canary_fence_probe(course_id uuid);
  create trigger verify_golden_fence before insert on canary_fence_probe for each row execute function security.mdg_write_fence_trg_v1();
  begin
    insert into canary_fence_probe values(example.course_id);
  exception when others then if sqlerrm not like 'GOLDEN_PAGE_HOLD:%' then raise; end if; failed:=true; end;
  if not failed then raise exception 'In-flight writer missed the hold'; end if;
  -- A different university can still write.
  insert into canary_fence_probe select id from catalogue.courses where provider_id<>example.provider_id limit 1;
  if (select count(*) from canary_fence_probe)<>1 then raise exception 'Hold escaped its university'; end if;
  -- A successful subsequent specimen releases this hold only after a fresh matching result.
  update pipeline.module_canary_checks set checked_at=null,outcome=null where run_id=r;
  update pipeline.reader_job_results set output='{"fee":{"amount":12345}}' where job_id=j;
  update pipeline.university_runs set state='reading',ended_at=null where id=r;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->'detail'->>'outcome' is distinct from 'PASS' or exists(select from pipeline.module_golden_pages where id=v_specimen and held)
    or exists(select from pipeline.enrichment_flags where entity_key=v_specimen::text and state='raised') then raise exception 'Passing reread did not release its specimen: %',answer; end if;
  update pipeline.module_canary_checks set checked_at=null,outcome=null where run_id=r;
  update pipeline.reader_job_items set outcome='reused' where job_id=j;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->>'reason' is distinct from 'READER_PROVENANCE_FAILED' then raise exception 'A cached result was accepted: %',answer; end if;
end $cases$;
