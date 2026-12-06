do $test$
declare
  original pipeline.admin_control_events;
  admitted pipeline.admin_control_events;
  rejected bigint[];
  receipt bigint;
  course uuid;
  expected_key text;
begin
  select * into strict original from pipeline.admin_control_events where id=110850 and action='course_link_update';
  course:=(original.detail->>'course_id')::uuid;
  expected_key:='link:'||(original.detail->>'row_id')||':'||(original.detail#>>'{evidence,sha256}');

  with events as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    values(original.area,original.action,original.target,jsonb_set(original.detail,'{evidence,sha256}',to_jsonb(repeat('0',64)))),
      (original.area,original.action,original.target,jsonb_set(original.detail,'{after,url}',to_jsonb('https://example.invalid/'::text))),
      (original.area,original.action,original.target,original.detail-'contract')
    returning id
  ) select array_agg(id) into rejected from events;
  if exists(select from pipeline.d74_downstream_requests where receipt_event_id=any(rejected)) then
    raise exception 'D-8: a native lookalike without the retained official link proof was queued';
  end if;

  insert into pipeline.admin_control_events(area,action,target,detail)
  values(original.area,original.action,original.target,original.detail) returning id into receipt;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values(original.area,original.action,original.target,original.detail);
  perform security.d74_record_downstream_receipt_v1(receipt);
  if (select count(*) from pipeline.d74_downstream_requests q
    where q.course_id=course and q.input_key=expected_key and q.receipt_event_id=receipt
      and q.evidence_id=(original.detail#>>'{evidence,id}')::uuid)<>4
    or (select count(*) from pipeline.d74_downstream_requests q
      where q.course_id=course and q.input_key=expected_key)<>4 then
    raise exception 'D-8: native QUT receipt did not atomically produce four deduplicated SHA-bound requests';
  end if;

  select * into strict admitted from pipeline.admin_control_events where id=112047;
  if (select count(*) from pipeline.d74_downstream_requests q
    where q.course_id=(admitted.detail->>'course_id')::uuid and q.input_key=
      'admission:'||coalesce(admitted.detail->>'batch',
      (admitted.detail->>'schedule')||':'||(admitted.detail#>>'{evidence,sha256}'),admitted.id::text))<>4
    or has_function_privilege('authenticated','security.d74_record_downstream_receipt_v1(bigint)','execute') then
    raise exception 'D-8: the original Canberra admission was not recovered or the helper is callable publicly';
  end if;

  raise exception 'CF-DBTEST-PASSED s1747 captures native QUT link receipts once per exact link and SHA, refuses malformed proof, and recovers prior D74 admissions';
end $test$;
