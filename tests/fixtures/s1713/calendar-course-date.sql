-- Replay one actual in-scope Rule B outcome with its previously approved calendar.
-- The live row remains untouched: the workflow and this fixture are rolled back together.
do $case$
declare x record; u uuid; rd record; ver text; out jsonb; utc_year int:=extract(year from now() at time zone 'Australia/Sydney')::int+1;
begin
 select d.intake_id,d.course_id,d.provider_id,i.start_date,i.application_deadline,d.before_value,d.start_quote,d.page_quote,pp.url,
   e.content_hash,e.id evidence_id,e.mime_type into strict x from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id=d.intake_id
 join pipeline.provider_policy_proposals pp on pp.id=d.proposal_id and pp.status='approved' join pipeline.evidence_artifacts e on e.id=pp.evidence_id
 where security.small_provider_eligible_v1(d.provider_id) and d.rule='calendar-v3-nearest-start' and d.outcome='filled' and i.status='active'
   and extract(year from i.start_date)=utc_year and d.page_quote !~* '^adapter pattern:' and d.start_quote ~* 'classes start'
   and d.before_value->>'start_date' is null and not security.layer4_entity_or_parent_blocked('course',d.course_id,'operational')
   and e.content_hash=pp.content_hash and security.provider_page_host_v1(d.provider_id,e.source_url)='own'
 order by d.course_id,d.intake_id limit 1;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(x.provider_id,'scheduled','Retained Rule B replay','provider.small',1,'source',x.provider_id,6) returning id into u;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(u,x.provider_id,1);
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 values(u,x.provider_id,'intake_calendar',x.url,x.evidence_id,x.content_hash,x.mime_type,'provider_fact_source');
 perform security.small_provider_read_stage_v1(u,'small_provider_read','{}');
 select * into strict rd from pipeline.small_provider_reads where run_id=u and route='page_text_v1';
 select m.reader_version into strict ver from pipeline.reader_job_manifests m where m.job_id=rd.job_id;
 insert into pipeline.reader_jobs(id,route,reader_version,settings_sha256,slot,items_total,state,requested_by,reason,reader_build)
 values(rd.job_id,rd.route,ver,x.content_hash,'s1713-rollback',1,'done','rollback','Retained calendar quote replay',rd.build);
 insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256,reader_build,settings_sha256)
 values(x.evidence_id,rd.route,ver,rd.job_id,'ok',jsonb_build_object('text',x.start_quote),x.content_hash,rd.build,x.content_hash);
 insert into pipeline.reader_job_items(job_id,evidence_id,route,result_reader_version,outcome,status,fenced) values(rd.job_id,x.evidence_id,rd.route,ver,'new','ok',true);
 perform security.small_provider_read_stage_v1(u,'small_provider_read','{}');
 update catalogue.course_intakes set start_date=null,intake_year=(x.before_value->>'year')::int where id=x.intake_id;
 update pipeline.course_intake_dates set next_revisit_at=now()-interval '1 day',inputs_fp='s1713-rollback' where intake_id=x.intake_id;
 out:=security.small_provider_intakes_v1(u);
 if (out->>'written')::int is distinct from 1 then raise exception 'Rule B replay %, reads %, planned %, printed %',out,
 (select jsonb_agg(jsonb_build_array(route,state,reason)) from pipeline.small_provider_reads where run_id=u),
 (select jsonb_agg(to_jsonb(j)-array['before_value','after_value']) from security.intake_dates_plan_v3(array[x.course_id],3000) j),
 security.small_provider_printed_date_v1(x.start_quote,x.start_date); end if;
 if not exists(select from pipeline.small_provider_write_receipts r join pipeline.admin_control_events a on a.id=r.event_id join catalogue.course_intakes i on i.id=r.row_id
 where r.run_id=u and r.row_id=x.intake_id and i.start_date=x.start_date and i.application_deadline is not distinct from x.application_deadline
   and a.detail#>>'{evidence,id}'=x.evidence_id::text and a.detail->>'course_quote'=x.page_quote) then raise exception 'Calendar receipt lost course wording or date identity'; end if;
 if security.small_provider_intakes_v1(u)->>'written' is distinct from '0' then raise exception 'Rule B retry duplicated its write'; end if;
 update pipeline.university_runs set stage_state=jsonb_build_object('d57_receipts',(select jsonb_agg(event_id order by event_id) from pipeline.small_provider_write_receipts where run_id=u)) where id=u;
 out:=security.small_provider_validate_v1(u,'small_provider_validate','{}');
 if out->>'status' is distinct from 'done' then raise exception 'D57 validation: %, %',out,(select jsonb_agg(jsonb_build_object('state',v.state,'reason',v.reason,'checks',v.checks)) from pipeline.pilot_write_outcomes v join pipeline.small_provider_write_receipts wr on wr.event_id=v.receipt_event_id where wr.run_id=u); end if;
 out:=security.small_provider_publish_stage_v1(u,'small_provider_publish','{}');
 if out->>'status' is distinct from 'done' or (out->>'n_out')::int<>0 or exists(select from pipeline.small_provider_publications where run_id=u) then raise exception 'Attempted publication of unserved course: %',out; end if;
 out:=security.small_provider_report_stage_v1(u,'small_provider_report','{}');
 if out->>'status' is distinct from 'done' or not exists(select from pipeline.small_provider_course_dispositions where run_id=u and course_id=x.course_id and class_key='intake_calendar' and disposition='operational_hold' and reason='FIELD_BATCH_CONTAINS_UNPUBLISHED_COURSE') then raise exception 'D57 intake readback: %, %',out, (select jsonb_agg(to_jsonb(d)) from pipeline.small_provider_consumer_results d join pipeline.small_provider_write_receipts wr using(event_id) where wr.run_id=u); end if;
end $case$;
