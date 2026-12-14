CREATE OR REPLACE FUNCTION security.d74_row_judgement_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b record;
begin
  select x.provider_id,x.job_id,x.field,x.reporting_year into b from pipeline.d74_field_batches x where x.id=new.batch_id;
  if b.provider_id is null or b.field not in ('fees','english','intakes') or new.evidence_id is null or new.row_number is null then return new; end if;
  insert into pipeline.d74_row_judgements(provider_id,field,reporting_year,evidence_id,row_number,judgement_key,reason,batch_id,judged_at)
  values(b.provider_id,b.field,b.reporting_year,new.evidence_id,new.row_number,
    security.d74_judgement_key_v1(b.provider_id,b.job_id,b.field,b.reporting_year,new.evidence_id,new.row_number,new.course_id,new.quote),new.reason,new.batch_id,now())
  on conflict (provider_id,field,reporting_year,evidence_id,row_number) do update
    set judgement_key=excluded.judgement_key,reason=excluded.reason,batch_id=excluded.batch_id,judged_at=excluded.judged_at;
  return new;
end $function$
