do $cases$ declare fee jsonb:='{"currency":"AUD","basis":"annual","year":2027,"amount":29800}';
 receipt jsonb:='{"currency_code":"AUD","basis":"annual","fee_year":2027,"audience":"international","amount":29800}';
 dates jsonb:='{"year":2027,"dates":["1 March 2027"]}'; stored jsonb:='{"intake_year":2027,"start_date":"2027-03-01"}';
begin
 if not security.brain_reader_gap_value_v1('fee',fee,receipt) then raise exception 'Equal fee refused'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"amount":29801}') then raise exception 'Different amount accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"audience":"domestic"}') then raise exception 'Domestic receipt accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee||'{"basis":"semester"}',receipt) then raise exception 'Unverified converted unit accepted'; end if;
 if not security.brain_reader_gap_value_v1('intakes',dates,stored) then raise exception 'Equal date refused'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"2027-03-02"}') then raise exception 'Different date accepted'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"not a date"}') then raise exception 'Invalid date accepted'; end if;
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_playbooks b using(class_key,version) join pipeline.brain_action_routes r using(action_kind,toolset_key) where s.class_key='reader_gap' and b.active and s.enabled and r.target is not null)<>2 then raise exception 'Enabled reader handlers missing'; end if;
 if not exists(select from pipeline.brain_action_routes where action_kind='ai_plan' and target='security.engine_pilot_start_v1()'::regprocedure) then raise exception 'D63 planner changed'; end if;
end $cases$;

-- Exercise the real queue against retained, scoped evidence without granting a qualification.
do $sample_gate$
declare sample record; gap bigint; flag bigint; answer jsonb; claims bigint; info jsonb;
begin
 select c.*,wanted.field into sample from pipeline.field_extract_sample_slots s
  join pipeline.field_extract_pages p on p.id=s.page_id
  cross join lateral security.field_extract_provider_frame_v1(p.provider_id) c
  cross join (values('fee'),('intakes'),('english')) wanted(field)
  where c.course_id=p.course_id and c.evidence_id=p.evidence_id and not wanted.field=any(string_to_array(c.refs,','))
   and not exists(select from security.field_extract_agreement_v1() a where a.field=wanted.field and a.eligible)
  limit 1;
 if not found then raise exception 'No retained sample course with an unqualified missing field available in rollback'; end if;
 info:=jsonb_build_object('class_key','reader_gap','field',sample.field,'course_id',sample.course_id,'evidence_id',sample.evidence_id);
 gap:=security.engine_gap_open_v1('d68_roadblock','university',sample.provider_id::text,sample.provider_id,sample.field,info,'brain-detector','reader-queue-rollback');
 insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
 values('course',sample.course_id::text,sample.provider_id,sample.field,'reader_gap','Rollback reader gap scope','rollback','soft',info) returning id into flag;
 insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version) values(gap,flag,'reader_gap',2);
 select count(*) into claims from pipeline.field_extract_reads where reserved_at is not null;
 answer:=security.brain_reader_gap_queue_v1(gap);
 if answer->>'reason' is distinct from 'D73_FIELD_SAMPLE_UNQUALIFIED' or exists(select from pipeline.brain_reader_gap_jobs where gap_id=gap) then
  raise exception 'Unqualified reader sample opened work: %',answer; end if;
 if (select count(*) from pipeline.field_extract_reads where reserved_at is not null)<>claims then raise exception 'Rollback unexpectedly reserved a reader call'; end if;
end $sample_gate$;
