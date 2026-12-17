-- CF-247 s1993 Layer 4 official_course_link decision fix, and the fee-list stored-copy fallback (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT,
--   item 4; findings S2-Build-Reader S2BR-83/-85).
-- The faults:
--   a. security.layer4_review_decide_impl applied an approved course page only for items of kind official_course_url, so the 441 pending items of
--      kind official_course_link could never be decided.
--   b. The fee-list route (security.brain_fee_schedule_step_v1) took the newest stored copy of the registered list whatever its form, so a web-page
--      rendering hid the stored PDF that reads; and a stored copy of the registered address with no university tag (no entity, no provider in its
--      metadata) was refused by the step, by source registration and by the verified writer, although the registration itself fixes the university.
-- Change (five guarded text edits):
--   a. layer4_review_decide_impl: official_course_link items are applied by the same course page route as official_course_url (link guards, manual
--      locks and history unchanged).
--   b. brain_fee_schedule_step_v1, fee_schedule_source_register_v1 and svc_fee_schedule_apply_verified_v1: a stored copy of the registered address
--      counts for the university also when it carries no university tag at all and the address is on the university's own host; a copy tagged for
--      another university never counts. The step prefers a copy in the registration's own form (a PDF unless the registration is html), then the newest.
-- No catalogue value; no job; no setting.
-- Replaces: security.layer4_review_decide_impl(uuid, text, text, jsonb) (live md5 4b0debf34c520b78f15a0393a23eaf0b; one guarded edit);
--   security.brain_fee_schedule_step_v1(bigint, text) (live md5 35eab16ad77263465e08475763a5cd9d; one guarded edit);
--   security.fee_schedule_source_register_v1(text, jsonb, uuid, text, jsonb) (live md5 f11885d54010178976a07224b1c3a7dd; one guarded edit);
--   public.svc_fee_schedule_apply_verified_v1(text, integer, text, uuid, text, text, jsonb) (md5 928dac7d79d591cd7970cb1262f234bb after s1990; one guarded edit)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$    elsif v_item.field_code='official_course_url' then$o$;
        a_new constant text := $n$    elsif v_item.field_code in ('official_course_url','official_course_link') then  -- s1993: both kinds of course page item$n$;
begin
  if md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) <> '4b0debf34c520b78f15a0393a23eaf0b' then
    raise exception 's1993: security.layer4_review_decide_impl is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1993: decide anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure), chr(13), '');
        a_old constant text := $o$  select e.* into artifact from pipeline.evidence_artifacts e
  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text)
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by e.captured_at desc,e.id limit 1;$o$;
        a_new constant text := $n$  select e.* into artifact from pipeline.evidence_artifacts e
  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text
         -- s1993: a copy of the registered address with no university tag, on the university's own host
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(gap.provider_id,e.source_url)='own'))
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by (case when coalesce(reg.format,'pdf')='html' then coalesce(e.mime_type,'') like 'text/html%'
                 else coalesce(e.mime_type,'')='application/pdf' end) desc,  -- s1993: the registration's own form first
           e.captured_at desc,e.id limit 1;$n$;
begin
  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> '35eab16ad77263465e08475763a5cd9d' then
    raise exception 's1993: security.brain_fee_schedule_step_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1993: step anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$   and (e.entity_id=provider.id or e.metadata->>'provider_id'=provider.id::text);$o$;
        a_new constant text := $n$   and (e.entity_id=provider.id or e.metadata->>'provider_id'=provider.id::text
        or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(provider.id,e.source_url)='own'));  -- s1993$n$;
begin
  if md5(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) <> 'f11885d54010178976a07224b1c3a7dd' then
    raise exception 's1993: security.fee_schedule_source_register_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1993: source register anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text);$o$;
        a_new constant text := $n$    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(fee_source.provider_id,e.source_url)='own'));  -- s1993$n$;
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '928dac7d79d591cd7970cb1262f234bb' then
    raise exception 's1993: public.svc_fee_schedule_apply_verified_v1 is not the s1990 body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1993: verified anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure) !~ 'field_code in \(''official_course_url'',''official_course_link''\)' then raise exception 's1993 read-back: decide'; end if;
  if pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure) !~ 's1993: the registration''s own form first' then raise exception 's1993 read-back: step'; end if;
  if pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) !~ 'provider_page_host_v1\(provider\.id,e\.source_url\)=''own''' then raise exception 's1993 read-back: register'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) !~ 'provider_page_host_v1\(fee_source\.provider_id,e\.source_url\)=''own''' then raise exception 's1993 read-back: verified'; end if;
end $rb$;
