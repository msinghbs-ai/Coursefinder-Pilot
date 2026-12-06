-- CF-247 s1736 (D74 D-7): preserve current facts and manual locks when a newer exact source prints a different value.
-- Replaces: treating every proved difference as already filled without recording a source change.
-- Retires: none.

alter table pipeline.d74_row_dispositions add column proposed_value jsonb;

create table pipeline.d74_source_changes (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  batch_id uuid not null references pipeline.d74_field_batches(id),
  field text not null references pipeline.module_registry(module),
  reporting_year integer not null,
  previous_row_id uuid not null,
  previous_evidence_id uuid not null references pipeline.evidence_artifacts(id),
  new_evidence_id uuid not null references pipeline.evidence_artifacts(id),
  previous_value jsonb not null,
  proposed_value jsonb not null,
  previous_quote text,
  new_quote text not null,
  previous_sha256 text not null,
  new_sha256 text not null,
  manual_lock boolean not null,
  review_id uuid references pipeline.layer4_review_items(id),
  created_at timestamptz not null default now(),
  unique(course_id,field,previous_row_id,new_sha256,proposed_value)
);
comment on table pipeline.d74_source_changes is 'D74 source changes preserve both evidence objects and any previously recorded verbatim quote until Layer 4 decides the new value.';
alter table pipeline.d74_source_changes enable row level security;
revoke all on pipeline.d74_source_changes from public,anon,authenticated,service_role;

create function security.d74_source_change_record_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
declare
  batch pipeline.d74_field_batches;
  incumbent record;
  previous pipeline.evidence_artifacts;
  observed pipeline.evidence_artifacts;
  old_quote text;
  old_table text;
  field_code text;
  lock_fields text[];
  locked boolean;
  changed uuid;
  review uuid;
  conflict_payload jsonb;
begin
  if new.reason not in ('FIELD_ALREADY_FILLED','MANUAL_LOCK') or new.course_id is null
    or new.proposed_value is null or nullif(btrim(new.quote),'') is null then return new; end if;
  select * into strict batch from pipeline.d74_field_batches b where b.id=new.batch_id;
  select * into strict observed from pipeline.evidence_artifacts e where e.id=new.evidence_id;
  if observed.content_hash is distinct from new.sha256 or observed.storage_path is null then return new; end if;
  case batch.field
    when 'fees' then
      field_code:='provider_current_tuition';
      old_table:='catalogue.course_fees';
      lock_fields:=array['fee','fees','tuition','course_fees','provider_current_tuition'];
      select f.id,f.evidence_id,count(*) over () matches,
        jsonb_build_object('amount',f.amount,'currency_code',f.currency_code,'fee_year',f.fee_year,'basis',f.basis,
          'audience',f.audience,'fee_type',f.fee_type,'status',f.status) val
      into incumbent
      from catalogue.course_fees f where f.course_id=new.course_id and f.status='active'
        and f.fee_year=batch.reporting_year and f.audience='international' and f.fee_type='provider_current_tuition'
        and f.currency_code='AUD' and f.basis in ('annual','indicative_annual')
      order by f.id limit 1;
      if incumbent.val->'amount' is not distinct from new.proposed_value->'amount' then return new; end if;
    when 'intakes' then
      field_code:='intakes';
      old_table:='catalogue.course_intakes';
      lock_fields:=array['intake','intakes','course_intakes'];
      select f.id,f.evidence_id,count(*) over () matches,
        jsonb_build_object('start_date',f.start_date,'intake_year',f.intake_year,'intake_label',f.intake_label,
          'campus_id',f.campus_id,'status',f.status) val
      into incumbent
      from catalogue.course_intakes f where f.course_id=new.course_id and f.status='active'
        and f.intake_year=batch.reporting_year and f.start_date is not null
        and f.campus_id is not distinct from (new.proposed_value->>'campus_id')::uuid
        and lower(btrim(f.intake_label))=lower(btrim(new.proposed_value->>'intake_label'))
      order by f.id limit 1;
      if incumbent.val->'start_date' is not distinct from new.proposed_value->'start_date' then return new; end if;
    when 'english' then
      field_code:='course_english';
      old_table:='catalogue.course_english_requirements';
      lock_fields:=array['english','course_english','english_requirements'];
      select f.id,f.evidence_id,count(*) over () matches,
        jsonb_build_object('test_code',t.code,'overall_score',f.overall_score,'component_scores',f.component_scores,'status',f.status) val
      into incumbent
      from catalogue.course_english_requirements f join ref.english_tests t on t.id=f.english_test_id
      where f.course_id=new.course_id and f.status='active' and t.code='IELTS'
      order by f.id limit 1;
      if incumbent.val->'overall_score' is not distinct from new.proposed_value->'overall_score'
        and not exists(select from jsonb_each(coalesce(new.proposed_value->'component_scores','{}')) b
          where coalesce(incumbent.val->'component_scores'->b.key,incumbent.val#>'{component_scores,minimum_each}') is not null
          and coalesce(incumbent.val->'component_scores'->b.key,incumbent.val#>'{component_scores,minimum_each}')
            is distinct from b.value) then return new; end if;
    else return new;
  end case;
  if incumbent.id is null then return new; end if;
  if incumbent.matches<>1 then
    new.reason:='PREVIOUS_FIELD_VALUE_AMBIGUOUS';
    return new;
  end if;
  select * into previous from pipeline.evidence_artifacts e where e.id=incumbent.evidence_id;
  if previous.id is null or previous.content_hash is null or previous.captured_at is null then
    new.reason:='PREVIOUS_FIELD_EVIDENCE_UNPROVED';
    return new;
  end if;
  if observed.content_hash=previous.content_hash then
    new.reason:='CONFLICTING_READ_SAME_BYTES';
    return new;
  end if;
  if observed.captured_at is null or observed.captured_at<=previous.captured_at then return new; end if;
  select e.detail->>'quote' into old_quote from pipeline.admin_control_events e
  where e.action='pilot_write_v1' and e.detail->>'table'=old_table and e.detail->>'row_id'=incumbent.id::text
    and e.detail#>>'{evidence,id}'=previous.id::text and e.detail#>>'{evidence,sha256}'=previous.content_hash
    and nullif(btrim(e.detail->>'quote'),'') is not null
  order by e.id desc limit 1;
  locked:=new.reason='MANUAL_LOCK' or exists(select from pipeline.manual_locks l where l.entity='course'
    and l.entity_id=new.course_id and l.field=any(lock_fields));
  new.reason:=case when locked then 'MANUAL_LOCK' when old_quote is null then 'SOURCE_CHANGED_PRIOR_QUOTE_MISSING'
    else 'SOURCE_VALUE_CHANGED' end;
  insert into pipeline.d74_source_changes(provider_id,course_id,batch_id,field,reporting_year,
    previous_row_id,previous_evidence_id,new_evidence_id,previous_value,proposed_value,previous_quote,new_quote,
    previous_sha256,new_sha256,manual_lock)
  values(batch.provider_id,new.course_id,batch.id,batch.field,batch.reporting_year,incumbent.id,previous.id,observed.id,
    incumbent.val,new.proposed_value,old_quote,new.quote,previous.content_hash,new.sha256,locked)
  on conflict(course_id,field,previous_row_id,new_sha256,proposed_value) do nothing returning id into changed;
  if changed is null then return new; end if;
  conflict_payload:=jsonb_strip_nulls(jsonb_build_object('prior_quote',old_quote,'prior_sha256',previous.content_hash,
    'prior_evidence_id',previous.id,'new_quote',new.quote,'new_sha256',new.sha256,'new_evidence_id',observed.id));
  insert into pipeline.layer4_review_items(entity_type,entity_id,field_code,evidence_id,before_value,proposed_value,
    layer2_state,escalation_reason,change_control_ref)
  values('course',new.course_id,field_code,observed.id,incumbent.val,
    case when batch.field='english' then jsonb_build_object('english_requirements',
      jsonb_build_array(new.proposed_value||jsonb_build_object('test_code','IELTS'))) else new.proposed_value end,
    jsonb_build_object('source','D74','source_change_id',changed,'manual_lock',locked,
      'reason',new.reason,'both_sources',conflict_payload),
    case when locked then 'The newer official page differs from the value locked by hand.'
      when old_quote is null then 'The official page changed. The earlier evidence is held and its verbatim quote must be checked.'
      else 'The newer official page prints a different requirement for the same scope.' end,
    'COORD-20261207-311')
  returning id into review;
  update pipeline.d74_source_changes s set review_id=review where s.id=changed;
  return new;
end $fn$;
revoke all on function security.d74_source_change_record_v1() from public,anon,authenticated,service_role;

create trigger d74_disposition_source_change before insert on pipeline.d74_row_dispositions
for each row execute function security.d74_source_change_record_v1();

do $record_values$
declare
  target record;
  d text;
  anchor text:=$old$    insert into pipeline.d74_row_dispositions values(batch,item.evidence_id,item.row_number,item.course_id,
      item.quote,item.sha256,disposition,event_id,item.reason='ROW_VERIFIED');$old$;
begin
  for target in select * from (values
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)',
      $intakes$jsonb_build_object('intake_year',p_year,'intake_label',item.intake_label,'campus_id',item.campus_id,'start_date',item.start_date,'status','active')$intakes$),
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
      $fees$jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code','AUD','basis','annual','audience','international','fee_type','provider_current_tuition','status','active')$fees$),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)',
      $english$jsonb_build_object('overall_score',item.overall,'component_scores',jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band))$english$)
  ) values_to_record(function_name,value_sql)
  loop
    d:=pg_get_functiondef(target.function_name::regprocedure);
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 's1736: D74 disposition writer changed for %',target.function_name;
    end if;
    execute replace(d,anchor,$new$    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),$new$||target.value_sql||');');
  end loop;
end $record_values$;
