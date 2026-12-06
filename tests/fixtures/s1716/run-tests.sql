-- CF-247 s1716. Rolled back on the authorised project. The model response is a fixture, with no vendor or network call.
do $cases$
declare win uuid; n int; p pipeline.field_extract_pages; r pipeline.field_extract_reads;
 lease_id uuid:=gen_random_uuid(); ticket uuid:=gen_random_uuid(); answer jsonb; input jsonb; doc text:=repeat('sample evidence ',1400);
begin
 if (security.field_extract_tick_v1()->>'state') is distinct from 'off' then raise exception 'paid reader should be off'; end if;
 select id into strict win from pipeline.on_demand_requests where expires_at>now() and state='open' and 'central'=any(purpose_groups)
   and cardinality(provider_ids)>0 order by cardinality(provider_ids) desc limit 1;
 n:=security.field_extract_sample_v1(win);
 if n<>200 or security.field_extract_sample_v1(win)<>0 then raise exception 'sample not idempotent %',n; end if;
 select * into strict p from pipeline.field_extract_pages where reference_values<>'{}' and priority limit 1;
 update pipeline.field_extract_pages set state='preparing',lease=lease_id where id=p.id;
 if public.svc_field_extract_prepare_v1(p.id,gen_random_uuid(),p.page_sha256,doc,null)
 or not public.svc_field_extract_prepare_v1(p.id,lease_id,p.page_sha256,doc,null) then raise exception 'lease failed'; end if;
 if (select max(first_char+char_count-1) from pipeline.field_extract_reads where page_id=p.id)<>char_length(doc)
 or (select count(*) from pipeline.field_extract_reads where page_id=p.id)<2 then raise exception 'lost page tail'; end if;
 update pipeline.platform_toolset_settings set value='1'::jsonb where toolset_key='pipeline' and key='ai_reader.on';
 select * into strict r from pipeline.field_extract_reads where page_id=p.id and part=1;
 update pipeline.field_extract_reads set state='reserved',fields=array['entry'],cap_usd=0.02,reserved_at=now(),ticket_hash=sha256(convert_to(ticket::text,'UTF8')) where id=r.id;
 input:=public.field_extract_gateway_claim_v1(r.id,ticket);
 if input->>'context' is distinct from substr(doc,1,r.char_count) or input->>'page_sha256' is distinct from p.page_sha256
 or input ? 'reference_values' or public.field_extract_gateway_claim_v1(r.id,ticket) is not null then raise exception 'one-use evidence claim failed'; end if;
 answer:=jsonb_build_object('id',r.id,'model',r.model,'cost',0.001,'page_sha256',p.page_sha256,'prompt_version',p.prompt_version,
 'results',jsonb_build_object('entry',jsonb_build_object('proposals','[]'::jsonb,'invalid',1)));
 if public.svc_field_extract_answer_v1(r.id,answer)->>'held' is distinct from 'false' then raise exception 'valid fixture response rejected'; end if;
 if public.svc_field_extract_answer_v1(r.id,answer)->>'already_recorded' is distinct from 'true' then raise exception 'double settlement'; end if;
 if exists(select from unnest(security.field_extract_fields_v1()) f where f='entry') then raise exception 'invalid field did not stop'; end if;
 if (select count(*) from pipeline.ai_spend_ledger where source='field_extract_ai_v1' and source_id=r.id::text and cost_usd=0.001)<>1 then raise exception 'ledger mismatch'; end if;
 if security.field_extract_coverage_v1('all',win)<>0 then raise exception 'coverage opened without independent field verdicts'; end if;
 insert into pipeline.field_extract_verdicts(page_id,field,verifier_version,verdict,evidence)
 select p0.id,f,'rollback-fixture',case when f='fee' then 'agree' else 'disagree' end,'{"fixture":true}' from pipeline.field_extract_pages p0
 cross join lateral unnest(p0.reference_fields) f where p0.phase='sample';
 if (select array_agg(field order by field) from security.field_extract_agreement_v1() where eligible) is distinct from array['fee'] then
   raise exception 'independent sample denominator failed'; end if;
 if security.field_extract_coverage_v1('sample',win)<>0 or security.field_extract_coverage_v1('priority',win)=0 then raise exception 'scoped coverage did not dispatch'; end if;
 if exists(select from pipeline.field_extract_pages p0 where p0.phase='coverage' and (not p0.priority or p0.requested_fields<>array['fee']))
 then raise exception 'unqualified field or university enqueued'; end if;
 if exists(select from pipeline.field_extract_pages c where phase='coverage' and cardinality(security.field_extract_dispatch_fields_v1(c.id))>0)
 then raise exception 'scope revoked before claim but a paid coverage field survived'; end if;
end $cases$;
