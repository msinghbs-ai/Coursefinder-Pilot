CREATE OR REPLACE FUNCTION security.d74_downstream_receipt_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  course uuid;
  artifact uuid;
begin
  if not pg_input_is_valid(new.detail->>'course_id','uuid') then return new; end if;
  course:=(new.detail->>'course_id')::uuid;
  if not security.d74_receipt_payload_active_v1(new.detail,course) then return new; end if;
  if pg_input_is_valid(new.detail#>>'{evidence,id}','uuid') then
    select e.id into artifact from pipeline.evidence_artifacts e
    where e.id=(new.detail#>>'{evidence,id}')::uuid and e.content_hash=new.detail#>>'{evidence,sha256}'
      and e.storage_path is not null;
  end if;
  perform security.d74_queue_downstream_v1(course,artifact,new.id,'admission:'||coalesce(new.detail->>'batch',
    (new.detail->>'schedule')||':'||(new.detail#>>'{evidence,sha256}'),new.id::text));
  return new;
end $function$
