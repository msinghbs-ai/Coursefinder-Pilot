-- Synthetic retained document and signed-reader ledger rows, confined to the forced rollback.
do $c91_case$
declare p uuid; pname text; lvl text; level_id uuid; test_id uuid; url text; h text:=repeat('b',64); build text; ver text;
 w uuid; eid uuid; read_job uuid; sid uuid; token uuid:=gen_random_uuid(); text_out text; scope text; quote text:='Minimum IELTS Academic overall score of 6.5 with no band below 6.0.';
 request_id uuid; known uuid:=gen_random_uuid(); claim jsonb; answer jsonb; actual numeric; expected_count int; written int; output jsonb;
begin
 select id into strict test_id from ref.english_tests where code='IELTS' and status='active';
 with small as materialized (select provider_id from catalogue.courses where lifecycle_status='active' group by provider_id having count(*) between 2 and 6)
 select provider.id,coalesce(provider.display_name,provider.canonical_name),l.name,l.id,'https://'||security.site_host_v1(provider.website)||'/rollback-english-policy'
 into strict p,pname,lvl,level_id,url from small join catalogue.providers provider on provider.id=small.provider_id
 join catalogue.courses c on c.provider_id=provider.id and c.lifecycle_status='active' and c.open_to_international
 join ref.study_levels l on l.id=c.study_level_id and l.status='active'
 where security.small_provider_eligible_v1(provider.id) and security.provider_page_host_v1(provider.id,provider.website)='own'
 and nullif(coalesce(provider.display_name,provider.canonical_name),'') is not null
 and not exists(select from catalogue.course_english_requirements e where e.course_id=c.id and e.english_test_id=test_id)
 and exists(select from catalogue.courses c2 where c2.provider_id=c.provider_id and c2.lifecycle_status='active' and c2.study_level_id<>c.study_level_id) limit 1;
 select count(*) into expected_count from catalogue.courses c where c.provider_id=p and c.study_level_id=level_id and c.lifecycle_status='active' and c.open_to_international
 and not exists(select from catalogue.course_english_requirements e where e.course_id=c.id and e.english_test_id=test_id);
 scope:='All international '||lvl||' courses offered by '||pname;
 text_out:=scope||chr(10)||quote;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(p,'scheduled','Stream B C91 rollback','provider.small',1,'source',p,4) returning id into w;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(w,p,expected_count);
 insert into pipeline.evidence_artifacts(evidence_type,source_url,storage_path,content_hash,mime_type,metadata)
 values('source_snapshot',url,'rollback/'||h||'.html.gz',h,'text/html',jsonb_build_object('provider_id',p)) returning id into eid;
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 values(w,p,'english_policy',url,eid,h,'text/html','owned_site_map');
 perform security.small_provider_read_stage_v1(w,'small_provider_read','{}');
 select d.job_id,d.build into strict read_job,build from pipeline.small_provider_reads d where d.run_id=w and d.route='page_text_v1';
 select m.reader_version into strict ver from pipeline.reader_job_manifests m where m.job_id=read_job;
 insert into pipeline.reader_jobs(id,route,reader_version,settings_sha256,slot,items_total,state,requested_by,reason,reader_build)
 values(read_job,'page_text_v1',ver,h,'s1713-rollback',1,'done','rollback','Synthetic C91 callback',build);
 insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256,reader_build,settings_sha256)
 values(eid,'page_text_v1',ver,read_job,'ok',jsonb_build_object('text',text_out,'text_truncated',false),h,build,h);
 insert into pipeline.reader_job_items(job_id,evidence_id,route,result_reader_version,outcome,status,fenced) values(read_job,eid,'page_text_v1',ver,'new','ok',true);
 select id into strict sid from pipeline.small_provider_structures where provider_id=p and evidence_id=eid;
 update pipeline.small_provider_structures set state='reading',dispatch=token where id=sid;
 output:=jsonb_build_object('version','provider-document-v1','complete',true,'scope_caveats',false,'tables',jsonb_build_array(),'accordions',jsonb_build_array(),
   'english',jsonb_build_array(jsonb_build_object('provider',pname,'level',lvl,'international',true,'test','IELTS','overall',6.5,
    'components',jsonb_build_object('reading',6,'writing',6,'speaking',6,'listening',6),'scope_quote',scope,'quote',quote)));
 perform public.svc_small_provider_structure_record_v1(sid,token,h,jsonb_set(output,'{english}','[]'),null);
 perform security.small_provider_read_stage_v1(w,'small_provider_read','{}');
 select id into strict request_id from pipeline.small_provider_quote_reads where run_id=w and class_key='english_policy';
 -- No HTTP leaves the rolled-back transaction. Give the gateway fixture a
 -- known ticket even if the real vendor's global daily budget is already held.
 update pipeline.small_provider_quote_reads set state='reserved',ticket_hash=sha256(convert_to(known::text,'UTF8')),
  cap_usd=0.02,actual_usd=null where id=request_id;
 if public.small_provider_gateway_claim_v1(request_id,gen_random_uuid()) is not null then raise exception 'Wrong ticket claimed'; end if;
 claim:=public.small_provider_gateway_claim_v1(request_id,known);
 if claim->>'context' is distinct from text_out or claim->>'class_key' is distinct from 'english_policy' or (claim->>'cap_usd')::numeric<>0.02 then raise exception 'Claim lost document, class or cap'; end if;
 if public.small_provider_gateway_claim_v1(request_id,known) is not null then raise exception 'Ticket replayed'; end if;
 answer:=jsonb_build_object('id',request_id,'model','qwen/qwen3-30b-a3b-instruct-2507','cost',0.0001,
   'facts',output-'version','quotes',jsonb_build_array(jsonb_build_object('quote',quote,'scope_quote',scope)));
 if public.svc_small_provider_quote_answer_v1(request_id,answer)->'held' is distinct from 'false'::jsonb then raise exception 'Valid quote answer held'; end if;
 if public.svc_small_provider_quote_answer_v1(request_id,answer)->'already_recorded' is distinct from 'true'::jsonb then raise exception 'Billed duplicate callback'; end if;
 select actual_usd into strict actual from pipeline.small_provider_quote_reads where id=request_id and state='done';
 if actual<>0.0001 then raise exception 'Cost settlement drift'; end if;
 written:=security.small_provider_english_apply_v1(w);
 if written is distinct from expected_count or written<1 then raise exception 'Expected % C91 writes, got %',expected_count,written; end if;
 if exists(select from pipeline.small_provider_write_receipts r join catalogue.courses c on c.id=r.course_id
     where r.run_id=w and (c.provider_id<>p or c.study_level_id is distinct from level_id or c.open_to_international is not true)) then raise exception 'C91 escaped scope'; end if;
 if (select count(*) from pipeline.small_provider_write_receipts r join pipeline.admin_control_events e on e.id=r.event_id
     where r.run_id=w and e.detail->>'scope_quote'=scope and e.detail->>'quote'=quote and e.detail#>>'{evidence,sha256}'=h and e.detail->>'contract'='pilot_write_v1')<>written
 then raise exception 'C91 write has no D57 evidence'; end if;
 if security.small_provider_english_apply_v1(w)<>0 then raise exception 'C91 retry wrote again'; end if;
end $c91_case$;
