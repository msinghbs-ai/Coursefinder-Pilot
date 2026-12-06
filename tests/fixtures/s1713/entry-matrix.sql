-- Prove native identity, a verified same-copy submission, and a no-write scoped refusal in rollback.
do $entry_case$
declare p uuid; pname text; lvl text; url text; h text:=repeat('d',64); build text; ver text;
 w uuid; eid uuid; read_job uuid; sid uuid; token uuid:=gen_random_uuid(); text_out text; scope text;
 quote text:='India Senior School Certificate 65%'; output jsonb; result jsonb; candidate pipeline.structured_intake_items;
begin
 select provider.id,coalesce(provider.display_name,provider.canonical_name),l.name,'https://'||security.site_host_v1(provider.website)||'/rollback-entry-c74'
 into strict p,pname,lvl,url from catalogue.providers provider join catalogue.courses c on c.provider_id=provider.id and c.lifecycle_status='active'
 join ref.study_levels l on l.id=c.study_level_id and l.status='active' where security.small_provider_eligible_v1(provider.id)
 and security.provider_page_host_v1(provider.id,provider.website)='own' and length(coalesce(provider.display_name,provider.canonical_name)) between 2 and 120 limit 1;
 scope:='All international '||lvl||' courses offered by '||pname;
 text_out:=scope||' '||quote;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(p,'scheduled','Stream B C74 rollback','provider.small',1,'source',p,4) returning id into w;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(w,p,1);
 insert into pipeline.evidence_artifacts(evidence_type,source_url,storage_path,content_hash,mime_type,metadata)
 values('source_snapshot',url,'rollback/'||h||'.html.gz',h,'text/html',jsonb_build_object('provider_id',p)) returning id into eid;
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 values(w,p,'entry_policy',url,eid,h,'text/html','owned_site_map');
 perform security.small_provider_read_stage_v1(w,'small_provider_read','{}');
 select d.job_id,d.build into strict read_job,build from pipeline.small_provider_reads d where d.run_id=w and d.route='page_text_v1';
 select m.reader_version into strict ver from pipeline.reader_job_manifests m where m.job_id=read_job;
 insert into pipeline.reader_jobs(id,route,reader_version,settings_sha256,slot,items_total,state,requested_by,reason,reader_build)
 values(read_job,'page_text_v1',ver,h,'s1713-rollback',1,'done','rollback','Synthetic C74 callback',build);
 insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256,reader_build,settings_sha256)
 values(eid,'page_text_v1',ver,read_job,'ok',jsonb_build_object('text',text_out),h,build,h);
 insert into pipeline.reader_job_items(job_id,evidence_id,route,result_reader_version,outcome,status,fenced) values(read_job,eid,'page_text_v1',ver,'new','ok',true);
 select id into strict sid from pipeline.small_provider_structures where provider_id=p and evidence_id=eid;
 update pipeline.small_provider_structures set state='reading',dispatch=token where id=sid;

 output:=jsonb_build_object('version','provider-document-v1','complete',true,'scope_caveats',false,'tables','[]'::jsonb,'accordions','[]'::jsonb,
    'matrix',jsonb_build_array(jsonb_build_object('country','India','qualification','Senior School Certificate','grade','65%','value',65,'level',lvl,
    'quote',quote,'scope_quote',scope,'provider',pname,'international',true)));
 perform public.svc_small_provider_structure_record_v1(sid,token,h,output,null);
 perform security.small_provider_read_stage_v1(w,'small_provider_read','{}');
 if security.small_provider_intakes_v1(w)->>'reason' is distinct from 'CURRENT_APPROVED_CALENDAR_REQUIRED' then raise exception 'Rule B used an entry page as a calendar'; end if;
 result:=security.small_provider_entry_submit_v1(w);
 if result->>'submitted' is distinct from '1' then raise exception 'C74 failed native submission %, %',result,(select outcome from pipeline.small_provider_document_outcomes where run_id=w); end if;
 select * into strict candidate from pipeline.structured_intake_items where batch_ref='provider.small:'||w and submitter='native-l1-small-entry';
 if candidate.status<>'received' or candidate.candidate#>>'{facts,rows,0,country_code}' is distinct from 'IN'
    or candidate.candidate#>>'{proof,1,quote}' is distinct from quote or candidate.candidate#>>'{proof,0,sha256}' is distinct from h
    or candidate.candidate#>>'{facts,rows,0,grade_scale}' is distinct from 'percentage'
    or exists(select from catalogue.provider_entry_matrix where evidence_id=eid) then raise exception 'C74 proof or admission boundary lost'; end if;
 if security.small_provider_entry_submit_v1(w)->>'submitted' is distinct from '0' then raise exception 'C74 duplicated intake'; end if;
 update pipeline.university_runs set sandbox=true where id=w;
 if security.small_provider_entry_submit_v1(w)->>'reason' is distinct from 'PROVIDER_SMALL_OUT_OF_SCOPE' then raise exception 'Sandbox escape'; end if;
end $entry_case$;
