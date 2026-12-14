CREATE OR REPLACE FUNCTION security.d74_official_link_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.status='active' and new.link_type in ('official_course','official')
    and (tg_op='INSERT' or (old.course_id,old.url,old.status,old.link_type,old.evidence_id)
      is distinct from (new.course_id,new.url,new.status,new.link_type,new.evidence_id)) then
    perform security.d74_enqueue_official_link_recheck_v1(new.id);
  end if;
  return new;
end $function$
