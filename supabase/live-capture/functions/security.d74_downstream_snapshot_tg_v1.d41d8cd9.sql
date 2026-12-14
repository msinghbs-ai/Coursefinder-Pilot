CREATE OR REPLACE FUNCTION security.d74_downstream_snapshot_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  course uuid;
  provider uuid;
begin
  if new.content_hash !~ '^[0-9a-f]{64}$' then return new; end if;
  select c.id,c.provider_id into course,provider from catalogue.courses c
  where c.lifecycle_status='active'
    and c.id=coalesce(case when pg_input_is_valid(new.metadata->>'course_id','uuid') then (new.metadata->>'course_id')::uuid end,new.entity_id);
  if course is null or split_part(new.storage_path,'/',2) is distinct from provider::text
    or not exists(select from catalogue.course_links l where l.course_id=course and l.status='active'
      and l.link_type in ('official_course','official') and l.url=new.source_url) then return new; end if;
  perform security.d74_queue_downstream_v1(course,new.id,null,'capture:'||new.content_hash);
  return new;
end $function$
