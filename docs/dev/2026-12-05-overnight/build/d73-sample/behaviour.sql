do $test$
declare before_fill integer; sample_id uuid; historical uuid; attempt integer;
begin
 select count(page_id) into before_fill from pipeline.field_extract_sample_slots;
 if (select count(*) from pipeline.field_extract_sample_slots)<>200 or
    (select count(required_provider) from pipeline.field_extract_sample_slots)<>19 or before_fill<181 then
   raise exception 'incorrect sample size or provider count, filled %',before_fill; end if;
 if exists(select from pipeline.field_extract_sample_slots s join pipeline.field_extract_pages p on p.id=s.page_id
    where s.required_provider is not null and s.required_provider<>p.provider_id or s.course_id<>p.course_id) then
   raise exception 'a different institution or course filled a reserved place'; end if;
 attempt:=security.field_extract_sample_v1();
 if attempt<>0 or (select count(page_id) from pipeline.field_extract_sample_slots)<>before_fill then raise exception 'sample changed on immediate replay'; end if;
 select p.id into strict historical from pipeline.field_extract_pages p where p.phase='sample'
 and not exists(select from pipeline.field_extract_sample_slots s where s.page_id=p.id) limit 1;
 if cardinality(security.field_extract_dispatch_fields_v1(historical))<>0 then raise exception 'retired sample authorised'; end if;
 select s.page_id into strict sample_id from pipeline.field_extract_sample_slots s where s.required_provider is not null and s.page_id is not null limit 1;
 if cardinality(security.field_extract_dispatch_fields_v1(sample_id))=0 then raise exception 'named sample wrongly excluded'; end if;
 if exists(select from security.field_extract_agreement_v1() where eligible) then raise exception 'unassessed sample released coverage'; end if;
 if (select sum(expected) from security.field_extract_agreement_v1())<>(select sum(cardinality(p.reference_fields))
    from pipeline.field_extract_sample_slots s join pipeline.field_extract_pages p on p.id=s.page_id) then raise exception 'wrong verdict denominator'; end if;
 if exists(select from pipeline.ai_route_qualifications where service_code='field_extract_ai_v1' and status='qualified') then
   raise exception 'qualification already recorded, review current state before rehearsing'; end if;
 begin
   perform public.admin_ai_qualification_set_v1('field_extract_ai_v1','qwen3-30b','rollback access test','guard test');
   raise exception 'anonymous qualification accepted';
 exception when insufficient_privilege then null; end;
end $test$;

-- After all observed fields pass, missing named positions still block expansion.
-- The following controls are synthetic and run only inside the rollback transaction.
do $agreement_cases$
declare field_name text; old_total bigint; old_assessed bigint;
begin
 insert into pipeline.field_extract_verdicts(page_id,field,verifier_version,verdict,evidence)
 select s.page_id,f,'rollback-only','agree','{"fixture":true}' from pipeline.field_extract_sample_slots s
 join pipeline.field_extract_pages p on p.id=s.page_id cross join lateral unnest(p.reference_fields) f;
 if exists(select from pipeline.field_extract_sample_slots where page_id is null)
 and exists(select from security.field_extract_agreement_v1() where eligible) then raise exception 'missing named course released full coverage'; end if;
 -- Separately test the independent field threshold on a complete synthetic roster.
 update pipeline.field_extract_sample_slots s set page_id=spare.id, course_id=spare.course_id
 from (select slot,row_number() over(order by slot) seq from pipeline.field_extract_sample_slots where page_id is null) empty
 join (select p.id,p.course_id,row_number() over(order by p.id) seq from pipeline.field_extract_pages p where p.phase='sample'
    and not exists(select from pipeline.field_extract_sample_slots occupied where occupied.course_id=p.course_id)) spare using(seq)
 where s.slot=empty.slot;
 insert into pipeline.field_extract_verdicts(page_id,field,verifier_version,verdict,evidence)
 select s.page_id,f,'rollback-only','agree','{"fixture":true}' from pipeline.field_extract_sample_slots s
 join pipeline.field_extract_pages p on p.id=s.page_id cross join lateral unnest(p.reference_fields) f on conflict do nothing;
 update pipeline.field_extract_verdicts set verdict='disagree' where field='english';
 if exists(select from security.field_extract_agreement_v1() where eligible and field='english')
 or not exists(select from security.field_extract_agreement_v1() where field='fee' and eligible) then
  raise exception 'passing fees and failing English did not get independent decisions'; end if;
end $agreement_cases$;
