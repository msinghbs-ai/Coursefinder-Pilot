-- CF-247 s1747 (D74 D-8, COORD-321 and Charter 10.3): queue downstream work from native official-link receipts.
-- Replaces: the downstream receipt filter that only recognises the action pilot_write_v1.
-- Retires: none. The existing enrichment planner retains ownership of the four domains.

create function security.d74_record_downstream_receipt_v1(p_event bigint) returns void
language plpgsql security definer set search_path='' as $fn$
declare
  receipt pipeline.admin_control_events;
  course uuid;
  artifact uuid;
  input_key text;
  is_native_link boolean;
begin
  select * into receipt from pipeline.admin_control_events where id=p_event;
  if not found or (receipt.detail->>'contract') is distinct from 'pilot_write_v1'
    or pg_input_is_valid(receipt.detail->>'course_id','uuid') is not true then return; end if;

  course:=(receipt.detail->>'course_id')::uuid;
  if not security.d74_receipt_payload_active_v1(receipt.detail,course) then return; end if;
  is_native_link:=receipt.action='course_link_update' and receipt.detail->>'table'='catalogue.course_links';
  if (is_native_link or (receipt.action='pilot_write_v1' and
      (receipt.detail->>'table'='catalogue.course_links' or
        (receipt.detail->>'by'='D74' and receipt.detail->>'method' in ('row_verified','schedule_verified')))))
    is not true then return; end if;

  if pg_input_is_valid(receipt.detail#>>'{evidence,id}','uuid') then
    select e.id into artifact from pipeline.evidence_artifacts e
    where e.id=(receipt.detail#>>'{evidence,id}')::uuid and e.content_hash=receipt.detail#>>'{evidence,sha256}'
      and e.storage_path is not null
      and (not is_native_link or e.source_url=receipt.detail#>>'{after,url}');
  end if;
  if is_native_link then
    if artifact is null or not exists(select from catalogue.course_links l
      where l.id=(receipt.detail->>'row_id')::uuid and l.evidence_id=artifact) then return; end if;
    input_key:='link:'||(receipt.detail->>'row_id')||':'||(receipt.detail#>>'{evidence,sha256}');
  else
    input_key:='admission:'||coalesce(receipt.detail->>'batch',
      (receipt.detail->>'schedule')||':'||(receipt.detail#>>'{evidence,sha256}'),receipt.id::text);
  end if;
  perform security.d74_queue_downstream_v1(course,artifact,receipt.id,input_key);
end $fn$;
revoke all on function security.d74_record_downstream_receipt_v1(bigint) from public,anon,authenticated,service_role;

create or replace function security.d74_downstream_receipt_tg_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
begin
  perform security.d74_record_downstream_receipt_v1(new.id);
  return new;
end $fn$;

create or replace trigger d74_queue_downstream_from_receipt after insert on pipeline.admin_control_events
for each row when (new.detail->>'contract'='pilot_write_v1' and
  (new.action='course_link_update' and new.detail->>'table'='catalogue.course_links'
    or new.action='pilot_write_v1' and (new.detail->>'table'='catalogue.course_links'
      or (new.detail->>'by'='D74' and new.detail->>'method' in ('row_verified','schedule_verified')))))
execute function security.d74_downstream_receipt_tg_v1();

-- Recover already admitted D74 fields through the same checks and existing deduplication key.
-- Earlier link receipts have their own capture and relink history. This replay does not enrol them.
do $replay$
declare receipt_id bigint;
begin
  for receipt_id in
    select id from pipeline.admin_control_events where action='pilot_write_v1'
      and detail->>'contract'='pilot_write_v1' and detail->>'by'='D74'
      and detail->>'method' in ('row_verified','schedule_verified')
      and detail->>'table' in ('catalogue.course_intakes','catalogue.course_fees','catalogue.course_english_requirements')
    order by id
  loop
    perform security.d74_record_downstream_receipt_v1(receipt_id);
  end loop;
end $replay$;
