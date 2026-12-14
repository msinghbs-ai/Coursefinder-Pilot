CREATE OR REPLACE FUNCTION security.d74_downstream_plan_link_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update pipeline.d74_downstream_requests d set plan_id=new.id
  where d.provider_id=new.provider_id and d.plan_id is null
    and exists(select from jsonb_array_elements(new.steps) s
      where s->>'status' in ('pending','waiting','running') and not coalesce((s->>'person')::boolean,false)
        and (d.domain in ('description','intakes') and s->>'step'='fields'
          or d.domain='academic_entry' and s->>'step'='academic_entry'
          or d.domain='scholarships' and s->>'step'='scholarships'));
  return new;
end $function$
