-- Use a forced-rollback source with a known fee on one code as the C77 anchor and a second code missing the fee.
do $fee_case$
declare p uuid; w uuid; eid uuid; token uuid:=gen_random_uuid(); sid uuid; keycode text; site text; ids uuid[]; codes text[];
 y int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
 h text:=repeat('c',64); head text; result jsonb; n int; fee uuid;
begin
 with scoped as materialized (
    select distinct c.provider_id,c.id course_id,upper(btrim(cr.registration_code)) code from catalogue.courses c
    join catalogue.course_registrations cr on cr.course_id=c.id and lower(cr.scheme)='cricos'
    where c.lifecycle_status='active' and upper(btrim(cr.registration_code)) ~ '^[0-9]{6,7}[A-Z]$'
      and not exists(select from catalogue.course_fees f where f.course_id=c.id and f.fee_type='provider_current_tuition' and f.fee_year=y and f.audience='international')
 ), ranked as (
    select s.provider_id,array_agg(s.course_id order by s.course_id) ids,array_agg(s.code order by s.course_id) codes
    from scoped s group by s.provider_id having count(*) between 2 and 8 and count(distinct s.code)=count(*) and count(distinct s.course_id)=count(*)
 )
 select x.provider_id,x.ids,x.codes,upper(btrim(pr.registration_code)),'https://'||security.site_host_v1(provider.website)||'/rollback-fees.html'
 into strict p,ids,codes,keycode,site from ranked x join catalogue.providers provider on provider.id=x.provider_id join catalogue.provider_registrations pr
   on pr.provider_id=provider.id and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code)) ~ '^[0-9]{5}[A-Z]$'
 where security.small_provider_eligible_v1(provider.id) and security.provider_page_host_v1(provider.id,provider.website)='own'
   and not security.layer4_entity_or_parent_blocked('course',x.ids[2],'operational')
   and not exists(select from catalogue.provider_registrations r where r.provider_id=provider.id and lower(r.registration_scheme)='cricos'
         and upper(btrim(r.registration_code))<>upper(btrim(pr.registration_code)) and coalesce(r.status,'active') not in ('inactive','cancelled','archived')) limit 1;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(p,'scheduled','Stream B C77 rollback','provider.small',1,'source',p,4) returning id into w;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(w,p,cardinality(ids));
 insert into pipeline.evidence_artifacts(evidence_type,source_url,storage_path,content_hash,mime_type,metadata)
 values('source_snapshot',site,'rollback/'||h||'.html.gz',h,'text/html',jsonb_build_object('provider_id',p)) returning id into eid;
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 values(w,p,'fee_schedule',site,eid,h,'text/html','owned_site_map');
 insert into pipeline.small_provider_structures(provider_id,evidence_id,sha256,version,state,dispatch) values(p,eid,h,'provider-document-v1','reading',token) returning id into sid;
 head:=y||' International annual tuition (AUD)';
 result:=jsonb_build_object('version','provider-document-v1','complete',true,'accordions','[]'::jsonb,'tables',jsonb_build_array(jsonb_build_object(
  'heading',head,'caption','','headerRows',jsonb_build_array(true,false,false),'cells',jsonb_build_array(jsonb_build_array('CRICOS course code','Tuition fee'),
   jsonb_build_array(codes[1],'20,000.00'),jsonb_build_array(codes[2],'25,000.00')))));
 perform public.svc_small_provider_structure_record_v1(sid,token,h,result,null);
 select count(*) into n from security.small_provider_fee_rows_v1(w);
 if n<>2 then raise exception 'Expected two code-keyed fees, got %',n; end if;
 if security.small_provider_fee_apply_v1(w)<>0 then raise exception 'Unanchored C77 source wrote fees'; end if;
 if exists(select from pipeline.fee_schedule_registrations where url=site) then raise exception 'Unqualified schedule left active'; end if;
 -- A second run reuses those bytes when a same-year basis has independent corroboration.
 insert into catalogue.course_fees(course_id,fee_year,audience,fee_type,amount,currency_code,basis,status) values(ids[1],y,'international','provider_current_tuition',20000,'AUD','annual','active');
 declare w2 uuid; begin
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(p,'scheduled','Stream B C77 anchored rollback','provider.small',1,'source',p,4) returning id into w2;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(w2,p,cardinality(ids));
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 values(w2,p,'fee_schedule',site,eid,h,'text/html','owned_site_map');
 n:=security.small_provider_fee_apply_v1(w2);
 if n<>1 then raise exception 'Expected one fee after C77 qualification, got % %',n,(select outcome from pipeline.small_provider_document_outcomes where run_id=w2); end if;
 if not exists(select from pipeline.small_provider_write_receipts r join catalogue.course_fees f on f.id=r.row_id join pipeline.admin_control_events e on e.id=r.event_id
    where r.run_id=w2 and r.course_id=ids[2] and f.course_id=ids[2] and f.amount=25000 and f.fee_year=y and f.evidence_id=eid
      and e.detail->>'contract'='pilot_write_v1' and e.detail#>>'{evidence,sha256}'=h) then raise exception 'Fee receipt or typed amount missing'; end if;
 if security.small_provider_fee_apply_v1(w2)<>0 then raise exception 'Fee retry wrote twice'; end if;
 end;
end $fee_case$;
