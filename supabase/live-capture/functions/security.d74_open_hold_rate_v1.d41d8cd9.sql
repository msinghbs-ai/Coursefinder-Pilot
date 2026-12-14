CREATE OR REPLACE FUNCTION security.d74_open_hold_rate_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  written integer;
  invalid integer;
  opened_gap bigint;
  flag jsonb;
  evidence jsonb;
begin
  select count(d.receipt_id),count(*) filter(where o.state='invalid') into written,invalid
  from pipeline.d74_row_dispositions d
  left join lateral(select v.state from pipeline.pilot_write_outcomes v
    where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
  where d.batch_id=new.id;
  if not security.d74_batch_must_stop_v1(written,invalid) then return new; end if;
  evidence:=jsonb_build_object('class_key','hold_rate','batch_id',new.id,'provider_id',new.provider_id,
    'reader_job_id',new.job_id,'field',new.field,'reporting_year',new.reporting_year,
    'receipts',written,'invalid',invalid);
  flag:=security.flag_raise_v1('provider',new.provider_id::text,new.provider_id,new.field,
    'd74_hold_rate_'||new.id,'Write-check invalid share crossed the limit in a single batch.',
    'hard','d74-batch-readback','auto',evidence,new.id::text,null);
  opened_gap:=security.engine_gap_open_v1('d68_roadblock','university',new.provider_id::text,new.provider_id,
    new.field,evidence||jsonb_build_object('flag_id',flag->'id'),'brain-detector','d74-hold-rate:'||new.id);
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select opened_gap,(flag->>'id')::bigint,p.class_key,p.version
  from pipeline.brain_playbooks p where p.class_key='hold_rate' and p.active
  on conflict(gap_id) do nothing;
  return new;
end $function$
