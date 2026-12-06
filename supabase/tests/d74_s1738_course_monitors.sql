do $test$
declare
  receipt constant bigint:=112047;
  seen_hash constant text:=repeat('a',64);
  changed_hash constant text:=repeat('b',64);
  evidence_hash constant text:=repeat('c',64);
  lease_id uuid:=gen_random_uuid();
  event pipeline.admin_control_events;
  scope record;
  answer jsonb;
  artifact uuid;
  path text;
begin
  select * into strict event from pipeline.admin_control_events where id=receipt;
  select s.* into strict scope from security.d74_course_monitor_scopes_v1() s
    join pipeline.evidence_artifacts e on e.source_url=s.source_url
    where s.course_id=(event.detail->>'course_id')::uuid and e.id=(event.detail#>>'{evidence,id}')::uuid
    order by s.link_id limit 1;
  insert into pipeline.d74_course_monitors(link_id,source_url,ticket,lease_until)
    values(scope.link_id,scope.source_url,lease_id,now()+interval '10 minutes');
  answer:=public.svc_d74_course_monitor_record_v1(scope.link_id,lease_id,'read',null,seen_hash);
  if answer->>'status' is distinct from 'baseline' then
    raise exception 'D-9 did not establish a first baseline %',answer;
  end if;
  answer:=public.svc_d74_course_monitor_record_v1(scope.link_id,lease_id,'read',null,changed_hash,evidence_hash);
  if answer->>'reason' is distinct from 'EXPIRED_OR_CONSUMED_LEASE' then
    raise exception 'D-9 accepted a duplicate lease %',answer;
  end if;
  lease_id:=gen_random_uuid();
  update pipeline.d74_course_monitors set ticket=lease_id,lease_until=now()+interval '10 minutes'
    where link_id=scope.link_id;
  answer:=public.svc_d74_course_monitor_record_v1(scope.link_id,lease_id,'held','DIRECT_CHALLENGE');
  if answer->>'status' is distinct from 'held' or not exists(
    select from pipeline.d74_course_monitors w where w.link_id=scope.link_id
      and w.last_reason='DIRECT_CHALLENGE' and w.fingerprint=seen_hash) then
    raise exception 'D-9 did not retain the last good baseline on a challenge %',answer;
  end if;
  lease_id:=gen_random_uuid();
  update pipeline.d74_course_monitors set ticket=lease_id,lease_until=now()+interval '10 minutes'
    where link_id=scope.link_id;
  answer:=public.svc_d74_course_monitor_record_v1(scope.link_id,lease_id,'read',null,changed_hash,evidence_hash);
  if answer->>'reason' is distinct from 'MISSING_EXACT_CAPTURE' then
    raise exception 'D-9 queued a change with no stored capture %',answer;
  end if;
  path:='aer-artifacts/'||scope.provider_id||'/d74-monitor/'||scope.course_id||'/'||evidence_hash||'.html.gz';
  insert into storage.objects(bucket_id,name) values('evidence',path);
  answer:=public.svc_d74_course_monitor_record_v1(scope.link_id,lease_id,'read',null,changed_hash,evidence_hash);
  artifact:=(answer->>'evidence_id')::uuid;
  if answer->>'status' is distinct from 'changed' or not exists(select from pipeline.evidence_artifacts e
    where e.id=artifact and e.entity_id=scope.course_id and e.source_url=scope.source_url
      and e.content_hash=evidence_hash and e.storage_path=path) then
    raise exception 'D-9 did not retain the scoped source change %',answer;
  end if;
  if (select count(*) from pipeline.d74_downstream_requests r where r.evidence_id=artifact)<>4 then
    raise exception 'D-9 shifted the official capture away from its four native downstream requests';
  end if;
  answer:=security.d74_course_monitor_recheck_v1();
  if (answer->>'submitted')::integer<1 or not exists(
    select from pipeline.d74_course_monitor_changes c
    join pipeline.reader_job_manifests m on m.job_id=c.text_job
    where c.evidence_id=artifact and c.state='reading_text' and c.previous_fingerprint=seen_hash
      and c.observed_fingerprint=changed_hash and m.route='page_text_v1'
      and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',artifact,'sha256',evidence_hash))) then
    raise exception 'D-9 did not dispatch a pinned reread %',answer;
  end if;
  if has_function_privilege('authenticated','public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text)','execute') then
    raise exception 'D-9 allowed an unprivileged page result';
  end if;
  raise exception 'CF-DBTEST-PASSED s1738 real Canberra link, baseline, challenge, exact changed capture, scoped downstream and pinned text reread';
end $test$;
