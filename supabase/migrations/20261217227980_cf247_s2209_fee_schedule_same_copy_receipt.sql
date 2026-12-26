-- CF-247 s2209 FeeSchedule-RegistrationState part 3 (COORD-S1 release 264 section 2, release 271 section 6; a fix inside the approved name
-- FeeSchedule-RegistrationState, release 254; S1-UniAdmit 22:38, 086030E, request 1321217). Generic engine; no university, source, address, course
-- code, amount or year in this file.
-- The fault: where one registered address has two stored copies with the same sha-256, public.svc_fee_schedule_apply cites the oldest readable copy
-- (security.fee_schedule_same_copy_v1, s2173), but public.svc_fee_schedule_apply_verified_v1 looked for the written fees under the copy named in the
-- request, so it answered applied 0 while the fee was written: no receipt, never validated, never published. Release 257's dry-run capture makes
-- such second copies.
--   1. The verified apply finds the written fees under the copy the writer itself cited (the writer's own answer, evidence_id), which is the same
--      bytes at the same registered address; each receipt names that copy and its own stored path.
--   2. public.svc_fee_schedule_capture_v1 (the dry-run capture path) reuses an existing readable copy of the same bytes at the registered address
--      (security.fee_schedule_same_copy_v1) instead of adding a second evidence row.
-- Neither is a looser check: the bytes (sha-256), the address and the course binding are compared as before.
-- G3 untouched. Nothing dropped or deleted. No table, job or setting. No temporary objects. The validator is not touched. Spend: none.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 body (s2206 form; same signature): fees found under the copy the writer cited; public.svc_fee_schedule_capture_v1 body (same signature): a same-bytes copy at the address is reused
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2209-fee-schedule-same-copy-receipt-contract.spec.mjs; rolled-back database test supabase/tests/s2209_fee_schedule_same_copy_receipt.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '1528d4679376e7b4d4e552815b6c0572' then
    raise exception 's2209: svc_fee_schedule_apply_verified_v1 is not the expected live body (s2206 form)'; end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)'::regprocedure)) <> 'c94bbc9e4fe70dc3b048dbc69236eb56' then
    raise exception 's2209: svc_fee_schedule_capture_v1 is not the expected live body'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply_verified_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_evidence_id uuid, p_sha256 text, p_year_context text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  reg pipeline.fee_schedule_registrations;
  retained pipeline.evidence_artifacts;
  fee_source pipeline.sources;
  native_result jsonb;
  eligible jsonb;
  written jsonb;
  courses uuid[];
  v_hdr_ok boolean := false;
  v_rules_digest text;  -- CF-247 s2042
  v_search_gate jsonb;  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate
  v_scope jsonb;  -- CF-247 s2024  -- v7.2 close item 3: the list's declared currency header is printed and names the currency
  v_bound jsonb;  -- CF-247 s2169 Engine-EvidenceRefresh: every bound, quoted, unlocked, in-scope row of this read
  v_basis text; v_refresh jsonb; v_refresh_problem text; v_moved jsonb; v_old uuid[]; v_closed integer := 0;  -- CF-247 s2169
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only
    -- CF-247 s2021: an annual list as before; a first-year list only with basis and period both first_year
    and ((r.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(r) is distinct from 'first_year')
         or (r.basis = 'first_year' and security.fee_schedule_period_v1(r) = 'first_year')) for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or not (p_year_context ~* '\minternational\M' and p_year_context ~* '\m(tuition|fees?)\M'
      and p_year_context ~ ('\m'||p_fee_year||'\M'))
    or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;

  -- The existing writer selects by provider CRICOS. Require that its qualified source is unique and exactly this URL.
  -- PR-A A9: the provider's own qualified list at the registration's address (a provider may register several lists)
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.url=reg.url
    and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if fee_source.status<>'active' or fee_source.url is distinct from reg.url
    or security.provider_page_host_v1(fee_source.provider_id,reg.url) is distinct from 'own' then
    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  -- CF-247 s2021: a first-year list: the effective fees.period_patterns for first_year (read now) must match the proved table heading
  if reg.basis = 'first_year' and not exists (
      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null)) = 'array'
                                                 then security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
       where btrim(split_part(e, '=', 1)) = 'first_year' and btrim(substr(e, strpos(e, '=') + 1)) <> ''
         and p_year_context ~* btrim(substr(e, strpos(e, '=') + 1))) then
    return jsonb_build_object('applied',0,'reason','FIRST_YEAR_PERIOD_UNPROVED');
  end if;
  -- CF-247 s2042: the fee-schedule Acceptance Rules the rows were read under must be the current ones (one digest on every row)
  select min(x->>'rules_digest') into v_rules_digest from jsonb_array_elements(p_rows) x
   having count(distinct x->>'rules_digest') = 1 and count(x->>'rules_digest') = count(*);
  if v_rules_digest is null then return jsonb_build_object('applied',0,'reason','FEE_RULES_DIGEST_MISSING'); end if;
  if v_rules_digest is distinct from security.fee_schedule_rules_digest_v1(fee_source.provider_id) then
    return jsonb_build_object('applied',0,'reason','FEE_RULES_CHANGED_SINCE_READ','rules_digest',v_rules_digest);
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(fee_source.provider_id,e.source_url)='own'));  -- s1993
  if not exists(select from pipeline.course_fact_source_qualifications q where q.source_id=fee_source.id
    and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
    and (
      (q.metadata->>'sha256'=p_sha256 and q.metadata->>'evidence_id'=retained.id::text
        and q.metadata->>'schedule_key'=p_schedule)
      or exists(select from pipeline.brain_fee_schedule_work w join pipeline.gap_register g on g.id=w.gap_id
        where g.state='open' and (w.provider_id,w.schedule_key,w.evidence_id,w.sha256)
          =(fee_source.provider_id,p_schedule,retained.id,p_sha256)
          and w.preview is not null and w.year_context=p_year_context
          and w.registration->'registered'='true'::jsonb and w.registration->>'qualification_id'=q.id::text)
    )) then
    return jsonb_build_object('applied',0,'reason','EXACT_SCHEDULE_QUALIFICATION_MISSING');
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
    return jsonb_build_object('applied',0,'reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  -- CF-247 s2024 Engine-AuthorisedKeyScope: a restricted registration applies only listed keys under its current scope (never unrestricted)
  if reg.authorised_scope_required then
    v_scope := security.authorised_key_scope_check_v1(fee_source.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, retained.id, p_sha256);
    if v_scope->>'problem' is not null then return jsonb_build_object('applied',0,'reason',v_scope->>'problem'); end if;
  end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));

  -- v7.2 close item 3: a registration that declares bare amounts under a currency header reads a row's amount without "$" only when every row carries
  -- the header the reader found printed on the same stored document (amount_header), equal to the declared one, and it names the currency by the
  -- provider's reader rule fees.schedule_currency_header_patterns and names no foreign currency code
  v_hdr_ok := coalesce(reg.bare_amounts, false) and reg.amount_header_quote is not null
    and coalesce(security.fee_schedule_header_currency_ok_v1(fee_source.provider_id, reg.amount_header_quote,
          (select min(x->>'amount_header') from jsonb_array_elements(p_rows) x
            having count(distinct x->>'amount_header') = 1 and count(x->>'amount_header') = count(*))), false);
  with scoped as (  -- s1990: the codes other active registrations of this list and year list (each with its stated period)
    select coalesce(array_agg(distinct upper(btrim(k))), '{}'::text[]) codes
      from pipeline.fee_schedule_registrations o cross join lateral unnest(coalesce(o.codes, '{}'::text[])) k
     where o.schedule_key <> reg.schedule_key and o.state = 'active' and o.url = reg.url and o.fee_year = reg.fee_year
  ), inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount  -- PR-A A5: the amount is the printed one (never converted)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text) cross join scoped
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
      and not (coalesce(cardinality(reg.codes),0)=0 and x.course_cricos = any (scoped.codes))  -- s1990: that registration's row only
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount having count(distinct c.id)=1
  ), title_bound as (  -- s1990: a row with a blank CRICOS column binds by its exact title, unique among the university's active courses
    select ''::text course_cricos,x.title,x.amount,x.quote,x.amount printed_amount,(array_agg(c.id))[1] course_id
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    join catalogue.courses c on c.provider_id=fee_source.provider_id and c.lifecycle_status='active'
      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))
    where nullif(btrim(coalesce(x.course_cricos,'')),'') is null and length(lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')))>=8
      and x.amount>0 and x.amount<'Infinity'::numeric and coalesce(x.quote,'') !~ '\m[0-9]{6}[0-9A-Z]\M'
    group by x.title,x.amount,x.quote having count(*)=1
  ), title_scoped as (  -- s1990: the registration's code list, or for a general registration none another registration of the list lists
    select t.* from title_bound t cross join scoped
     where (coalesce(cardinality(reg.codes),0)=0
            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                             and upper(btrim(cr.registration_code)) = any (scoped.codes)))
        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                    and upper(btrim(cr.registration_code)) = any (reg.codes))
  ), bound as (select * from uniquely_bound union all select * from title_scoped)
  select jsonb_agg(to_jsonb(x) order by x.course_cricos, x.title) into v_bound  -- CF-247 s2169: the bound rows first; eligible below
  from bound x
  where (x.course_cricos = '' or x.quote ~ ('\m'||x.course_cricos||'\M')) and (replace(x.quote,',','') ~
    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))
    -- v7.2 close item 3: a bare amount standing alone, under the declared and printed currency header
    or (v_hdr_ok and replace(x.quote,',','') ~ ('(^|[^0-9.])'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))))
    and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=x.course_id
      and l.field in ('fee','fees','tuition','course_fees'))
    and (v_scope is null or x.course_id::text in (select jsonb_array_elements_text(v_scope->'keys')))  /* CF-247 s2024: OUT_OF_AUTHORISED_SCOPE rows are never written */;
  -- CF-247 s2169: written, as before, only where the course has no active fee of this year or a later one
  select jsonb_agg(b.x order by b.x->>'course_cricos', b.x->>'title') into eligible from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
   where not exists(select from catalogue.course_fees f where f.course_id=(b.x->>'course_id')::uuid and f.status='active'
      and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year);

  -- CF-247 s2169 Engine-EvidenceRefresh (COORD-S1 release 159 item 3, release 158 item 4): a course whose active fee of this year already holds the
  -- value this newer stored copy of the same registered address prints (same amount, the basis this route writes, AUD, international) keeps its
  -- value and moves its evidence to this copy; the evidence links follow through the existing trigger. Only when the copy reads back (its stored
  -- object is present), is in the registration's own form, and no held fees golden page covers the university; a course listed with two amounts,
  -- a governed write without the course's claim, or a fee whose copy is not an older one of this address is not moved. Its own receipt
  -- (evidence_refresh_v1, fill false), never a pilot_write_v1 fill. An older copy left backing nothing is closed (valid_to), never deleted.
  v_basis := case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) end;  -- the basis family security.svc_fee_schedule_apply writes (s2021, s2206)
  v_refresh_problem := coalesce(security.evidence_object_readback_v1(retained.id),
    case when retained.valid_to is not null then 'EVIDENCE_CLOSED' end,  -- CF-247 s2170 (release 163 §5): a closed copy is never chosen
    case when not security.fee_schedule_copy_form_ok_v1(reg.format, retained.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,
    case when exists (select from pipeline.module_golden_pages g where g.retired_at is null and g.module = 'fees' and g.held
                       and g.provider_id = fee_source.provider_id) then 'GOLDEN_PAGE_HOLD' end);
  if v_refresh_problem is null then
    with one_amount as (
      select (b.x->>'course_id')::uuid course_id, min((b.x->>'printed_amount')::numeric) amount, min(b.x->>'quote') quote
        from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
       group by 1 having count(distinct (b.x->>'printed_amount')::numeric) = 1
    ), cand as (
      select distinct on (f.id) f.id, f.evidence_id old_evidence, o.quote
        from one_amount o
        join catalogue.course_fees f on f.course_id = o.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
         and f.audience = 'international' and f.currency_code = 'AUD' and f.fee_year = p_fee_year and f.amount = o.amount and security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(v_basis)  -- CF-247 s2206: either label of the family
         and f.evidence_id <> retained.id
        join pipeline.evidence_artifacts oe on oe.id = f.evidence_id and oe.source_url = reg.url and oe.captured_at < retained.captured_at
       where coalesce(current_setting('mdg.governed', true), '') <> 'on'
          or coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb ? security.mdg_fence_key_v1(f.course_id, 'fees'), false)
       order by f.id
    ), moved as (
      update catalogue.course_fees f set evidence_id = retained.id, updated_at = now()
        from cand where f.id = cand.id and f.evidence_id = cand.old_evidence
      returning f.id, f.course_id, f.source_id, f.amount, f.fee_year, f.basis, cand.old_evidence, cand.quote
    ), receipts as (
      insert into pipeline.admin_control_events(area, action, target, detail)
      select 'fees', 'evidence_refresh_v1', m.id::text, jsonb_build_object('contract', 'evidence_refresh_v1', 'by', 'D74', 'method', 'schedule_verified',
        'table', 'catalogue.course_fees', 'row_id', m.id, 'provider_id', fee_source.provider_id, 'course_id', m.course_id, 'source_id', m.source_id,
        'schedule_source_id', fee_source.id, 'schedule', p_schedule, 'write', 'evidence_refresh', 'fill', false, 'value_changed', false,
        'quote', m.quote, 'year_context', p_year_context, 'rules_digest', v_rules_digest,
        'value', jsonb_build_object('amount', m.amount, 'fee_year', m.fee_year, 'basis', m.basis, 'currency_code', 'AUD', 'audience', 'international'),
        'before', jsonb_build_object('evidence_id', m.old_evidence), 'after', jsonb_build_object('evidence_id', retained.id),
        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        from moved m returning id, (detail#>>'{before,evidence_id}')::uuid old_evidence
    )
    select coalesce(jsonb_agg(r.id order by r.id), '[]'::jsonb), coalesce(array_agg(distinct r.old_evidence), '{}'::uuid[]) into v_moved, v_old from receipts r;
    update pipeline.evidence_artifacts e set valid_to = now(),
           metadata = coalesce(e.metadata, '{}'::jsonb) || jsonb_build_object('closed_by', 'evidence_refresh_v1', 'superseded_by', retained.id)
     where e.id = any (v_old) and e.valid_to is null
       and not exists (select from pipeline.evidence_entity_links l where l.evidence_id = e.id);
    get diagnostics v_closed = row_count;
  end if;
  v_refresh := jsonb_build_object('moved', jsonb_array_length(coalesce(v_moved, '[]'::jsonb)), 'receipts', coalesce(v_moved, '[]'::jsonb), 'closed', v_closed)
    || case when v_refresh_problem is not null then jsonb_build_object('refused', v_refresh_problem) else '{}'::jsonb end;

  if eligible is null then return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','evidence_refresh',v_refresh); end if;

  -- CF-247 s2026: the scope bound to the work at preview must still be the current one
  if v_scope is not null then
    if not exists (select from pipeline.brain_fee_schedule_work w where (w.provider_id, w.schedule_key, w.evidence_id, w.sha256) = (fee_source.provider_id, p_schedule, retained.id, p_sha256)
                   and w.authorised_scope->>'id' = v_scope->>'id' and w.authorised_scope->>'digest' = v_scope->>'digest') then
      return jsonb_build_object('applied',0,'reason','AUTHORISED_SCOPE_NOT_BOUND_AT_PREVIEW');
    end if;
    perform set_config('cf.authorised_scope_commit', (v_scope->>'id') || ':' || (v_scope->>'digest'), true);
  end if;
  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  perform set_config('cf.authorised_scope_commit', '', true);  -- CF-247 s2026
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness,e.storage_path ev_path  -- CF-247 s2209: the cited copy's own stored path
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.id=coalesce((native_result->>'evidence_id')::uuid, retained.id) and e.source_url=reg.url  -- CF-247 s2209: the copy the writer cited (same bytes, same address)
    order by f.id,x.quote
  ), receipts as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    select 'fees','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
      'method','schedule_verified','table','catalogue.course_fees','row_id',f.id,'provider_id',fee_source.provider_id,
      'course_id',f.course_id,'source_id',f.source_id,'schedule',p_schedule,'write','insert',
      'quote',f.into_witness,'year_context',p_year_context,'authorised_scope',case when v_scope is not null then jsonb_build_object('id',v_scope->'id','digest',v_scope->>'digest','authority',v_scope->>'authority','config_digest',v_scope->>'config_digest') end,  /* CF-247 s2024 */'amount_header',case when v_hdr_ok then reg.amount_header_quote end,'rules_digest',v_rules_digest,  -- CF-247 s2042  -- v7.2 close item 3
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',f.ev_path))
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate: the source's search gate opens on its first validated apply, then the written courses refresh
  -- CF-247 s2071 (PC AU53-36): the gate opens after each receipt's validation outcome (trigger fee_schedule_gate_on_validation), not at write time
  if cardinality(courses) > 0 then v_search_gate := jsonb_build_object('outcome', 'after_validation'); end if;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,'search_gate',v_search_gate,
    'authorised_scope',v_scope,'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end,
    'evidence_refresh',v_refresh);  -- CF-247 s2169
end $function$;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_capture_v1(p_provider_cricos text, p_fee_year integer, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_pages integer, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_pid uuid; v_ev uuid; v_new boolean := false;
begin
  select r.provider_id into v_pid from catalogue.provider_registrations r
   where r.registration_scheme = 'cricos' and upper(r.registration_code) = upper(btrim(coalesce(p_provider_cricos, ''))) order by r.checked_at desc nulls last limit 1;
  if v_pid is null then raise exception 'INVALID_INPUT: unknown provider CRICOS code'; end if;
  if coalesce(p_url, '') !~ '^https://' or coalesce(p_sha256, '') !~ '^[0-9a-f]{64}$' or coalesce(p_mime, '') not in ('application/pdf', 'text/html')
     or coalesce(p_storage_path, '') <> 'layer2/AU/fee-schedules/' || upper(p_provider_cricos) || '/' || p_fee_year::text || '/' || p_sha256 || (case when p_mime = 'application/pdf' then '.pdf' else '.html' end) then  -- the CASE in brackets: PL/pgSQL ends the IF condition at the first THEN otherwise
    raise exception 'INVALID_INPUT: stored copy';
  end if;
  select e.id into v_ev from pipeline.evidence_artifacts e where e.content_hash = p_sha256 and e.storage_path = p_storage_path limit 1;
  -- CF-247 s2209 (release 264 section 2): an existing readable copy of the same bytes at the registered address is reused, never a second row
  if v_ev is null then v_ev := security.fee_schedule_same_copy_v1(v_pid, p_url, p_sha256); end if;
  if v_ev is null then
    insert into pipeline.evidence_artifacts (evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
    values ('source_snapshot', p_url, p_storage_path, p_sha256, p_mime, now(),
            jsonb_build_object('kind', 'fee_schedule_capture', 'provider_id', v_pid, 'provider_cricos', upper(p_provider_cricos), 'fee_year', p_fee_year,
                               'schedule', left(p_schedule, 80), 'pages', p_pages, 'read_via', 'direct', 'fees_written', false, 'change', 's1510'))
    returning id into v_ev;
    v_new := true;
  end if;
  return jsonb_build_object('evidence_id', v_ev, 'new', v_new, 'provider_id', v_pid);
end $function$;

-- read-back
do $rb$
declare b text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
        c text := pg_get_functiondef('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2209 read-back: the validator md5 changed'; end if;
  if position('e.id=coalesce((native_result->>''evidence_id'')::uuid, retained.id)' in b) = 0 or position('e.storage_path=retained.storage_path' in b) > 0 then
    raise exception 's2209 read-back: the verified apply does not look under the copy the writer cited'; end if;
  if position('v_ev := security.fee_schedule_same_copy_v1(v_pid, p_url, p_sha256);' in c) = 0 then
    raise exception 's2209 read-back: the capture does not reuse a same-bytes copy'; end if;
end $rb$;
