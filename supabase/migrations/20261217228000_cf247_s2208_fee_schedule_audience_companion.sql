-- CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 section 2, 26 Dec 2026 22:08 AEDT; name approved by COORD-S1 under the Platform
-- Admin's 26 Dec 2026 item 2 delegation; general engine fix). Generic engine; no university, source, address, course code, amount or year in this file.
-- A fee list that never says who pays may name ONE stored copy of the university's own page that does, with the verbatim line. It proves the
-- audience only, never the year, amount or code. It counts only when (checked when the list is read, in fee-schedule-etl, against the stored text):
--   * the page is on the provider's own site (public.svc_provider_url_own_v1, at setting and at reading);
--   * the line is on that stored copy (its own bytes, sha-256 checked), not trusted from the registration;
--   * it names international students under the existing audience rules (fees.schedule_document_audience_patterns, none of
--     fees.schedule_other_audience_patterns) and prints no other year;
--   * it links this list, or prints the list's exact title and year;
--   * the list itself names no other audience.
-- Here:
--   1. pipeline.fee_schedule_registrations.audience_companion (new column beside the others; null for every registration today);
--   2. security.fee_schedule_audience_companion_set_v1: the one logged route that sets or clears it, with a reason;
--   3. public.svc_fee_schedule_audience_companion_v1: the reader's read of it (the copy's stored path and sha-256, and the own-site answer);
--   4. public.svc_fee_schedule_apply_verified_v1: when the read proved the audience by the companion line, every receipt cites both copies.
-- Neither is a looser check: a missing or wrong proof is refused with its own reason (release 261 section 3).
-- G3 untouched (no consumer object reads the registrations). Nothing dropped or deleted. No job or setting. No temporary objects.
-- The validator's own functions (security.pilot_write_validator_md5_v1) are not touched. Spend: none.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 body (s2209 form, md5 a8a554bd; same signature): receipts cite the audience companion copy when it proved the audience
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2208-fee-schedule-audience-companion-contract.spec.mjs; rolled-back database test supabase/tests/s2208_fee_schedule_audience_companion.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new column and definitions

do $pre$
begin
  -- today's live body (s2209 form, read live 27 Dec 2026 07:2x AEDT at migration head 20261217227990); this file carries s2209's change unchanged
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure))
       <> 'a8a554bd2f0037007b3df331152da434' then
    raise exception 's2208: svc_fee_schedule_apply_verified_v1 is not the expected body (s2209 form)'; end if;
end $pre$;

alter table pipeline.fee_schedule_registrations add column if not exists audience_companion jsonb;
comment on column pipeline.fee_schedule_registrations.audience_companion is
  'CF-247 s2208 FeeSchedule-AudienceCompanion: {evidence_id, quote, set_at, reason, actor}: one stored copy of the university''s own page that proves who pays for this list, with the verbatim line. Proves the audience only. Set or cleared only through security.fee_schedule_audience_companion_set_v1; checked against the stored text when the list is read.';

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
  v_companion jsonb;  -- CF-247 s2208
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

  -- CF-247 s2208 FeeSchedule-AudienceCompanion (release 261 section 2): when the read proved the audience by the registration's companion line (the
  -- year context's first line is that line), every receipt cites the companion copy beside the list's own copy; it proves the audience only
  if reg.audience_companion is not null and split_part(p_year_context, E'\n', 1) = reg.audience_companion->>'quote' then
    select jsonb_build_object('evidence_id', e.id, 'quote', reg.audience_companion->>'quote', 'url', e.source_url, 'sha256', e.content_hash,
                              'storage_path', e.storage_path, 'proves', 'audience')
      into v_companion from pipeline.evidence_artifacts e where e.id = (reg.audience_companion->>'evidence_id')::uuid and e.valid_to is null;
    if v_companion is null then raise exception 'AUDIENCE_COMPANION_COPY_GONE: the companion copy named by the registration is not held' using errcode = '22023'; end if;
  end if;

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
      || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208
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

create or replace function security.fee_schedule_audience_companion_set_v1(p_schedule text, p_fee_year integer, p_evidence_id uuid, p_quote text,
                                                                         p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare reg pipeline.fee_schedule_registrations; ev pipeline.evidence_artifacts; v_quote text; v_after jsonb; v_event bigint; v_actor text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: give a reason'; end if;
  v_actor := coalesce(nullif(btrim(p_actor), ''), 'service_role');
  select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule and r.fee_year = p_fee_year for update;
  if reg.schedule_key is null then raise exception 'INVALID_INPUT: no such registration'; end if;
  if p_evidence_id is null then  -- clearing
    v_after := null;
  else
    v_quote := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g'));
    if length(v_quote) < 8 or length(v_quote) > 400 then  -- fixed: a quote is one short line, as a heading proof is
      raise exception 'INVALID_INPUT: the verbatim line must be one line of 8 to 400 characters'; end if;
    select * into ev from pipeline.evidence_artifacts e where e.id = p_evidence_id;
    if ev.id is null or ev.valid_to is not null or coalesce(ev.storage_path, '') = '' or coalesce(ev.content_hash, '') !~ '^[0-9a-f]{64}$' then
      raise exception 'AUDIENCE_COMPANION_COPY_NOT_HELD: name a held stored copy (open, with its stored file and sha-256)'; end if;
    if ev.source_url is not distinct from reg.url then raise exception 'AUDIENCE_COMPANION_IS_THE_LIST: the companion is another page, not the list itself'; end if;
    if not coalesce(public.svc_provider_url_own_v1(reg.provider_cricos, ev.source_url), false) then
      raise exception 'AUDIENCE_COMPANION_NOT_OWN_SITE: the page is not on the provider''s own site'; end if;
    v_after := jsonb_build_object('evidence_id', ev.id, 'quote', v_quote, 'url', ev.source_url, 'set_at', now(), 'reason', left(p_reason, 500), 'actor', v_actor);
  end if;
  update pipeline.fee_schedule_registrations set audience_companion = v_after, updated_at = now()
   where schedule_key = reg.schedule_key and fee_year = reg.fee_year;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('fees', 'fee_schedule_audience_companion_set', reg.schedule_key,
          jsonb_build_object('schedule', reg.schedule_key, 'fee_year', reg.fee_year, 'before', reg.audience_companion, 'after', v_after,
                             'reason', left(p_reason, 500), 'actor', v_actor, 'by', 'CF-247 s2208 FeeSchedule-AudienceCompanion',
                             'note', 'proves the audience only; the line is checked against the stored text when the list is read'))
  returning id into v_event;
  return jsonb_build_object('schedule', reg.schedule_key, 'fee_year', reg.fee_year, 'audience_companion', v_after, 'recorded', v_event);
end $function$;
comment on function security.fee_schedule_audience_companion_set_v1(text, integer, uuid, text, text, text) is
  'CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 section 2): sets (or, with no evidence id, clears) the one stored copy of the university''s own page that proves who pays for a fee list, with its verbatim line and a reason; the copy must be held, another page than the list, on the provider''s own site. Logged (area fees, action fee_schedule_audience_companion_set, before and after). Proves the audience only; the reader checks the line against the stored text.';
revoke all on function security.fee_schedule_audience_companion_set_v1(text, integer, uuid, text, text, text) from public, anon, authenticated;
grant execute on function security.fee_schedule_audience_companion_set_v1(text, integer, uuid, text, text, text) to service_role;

create or replace function public.svc_fee_schedule_audience_companion_v1(p_schedule text, p_fee_year integer)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select case when r.audience_companion is null then null else
           jsonb_build_object('evidence_id', e.id, 'quote', r.audience_companion->>'quote', 'source_url', e.source_url, 'storage_path', e.storage_path,
                              'content_hash', e.content_hash, 'held', e.id is not null and e.valid_to is null,
                              'own_site', coalesce(public.svc_provider_url_own_v1(r.provider_cricos, e.source_url), false)) end
    from pipeline.fee_schedule_registrations r
    left join pipeline.evidence_artifacts e on e.id = (r.audience_companion->>'evidence_id')::uuid
   where r.schedule_key = p_schedule and r.fee_year = p_fee_year
   limit 1
$function$;
comment on function public.svc_fee_schedule_audience_companion_v1(text, integer) is
  'CF-247 s2208: the fee reader''s read of a registration''s audience companion (stored path, sha-256, held, own site); null when none is set.';
revoke all on function public.svc_fee_schedule_audience_companion_v1(text, integer) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_audience_companion_v1(text, integer) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_audience_companion_set_v1', 'L2 write', 'Fees',
   'Sets or clears a fee list''s audience companion (one own-site stored page and its verbatim line), logged (s2208)', 'active', '{}'::text[], 's2208',
   'FeeSchedule-AudienceCompanion, COORD-S1 release 261 section 2'),
  ('function', 'public.svc_fee_schedule_audience_companion_v1', 'L2 read', 'Fees',
   'The fee reader''s read of a registration''s audience companion (s2208)', 'active', '{}'::text[], 's2208',
   'FeeSchedule-AudienceCompanion, COORD-S1 release 261 section 2')
on conflict do nothing;

-- read-back
do $rb$
declare b text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2208 read-back: the validator md5 changed'; end if;
  if position('jsonb_build_object(''audience_companion'', v_companion)' in b) = 0 then raise exception 's2208 read-back: receipts do not cite the companion'; end if;
  if position('e.id=coalesce((native_result->>''evidence_id'')::uuid, retained.id)' in b) = 0 or position('''storage_path'',f.ev_path' in b) = 0 then
    raise exception 's2208 read-back: s2209''s cited-copy change is not kept'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'pipeline' and table_name = 'fee_schedule_registrations' and column_name = 'audience_companion') then
    raise exception 's2208 read-back: no audience_companion column'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations where audience_companion is not null) then
    raise exception 's2208 read-back: a companion is set by the migration'; end if;
  if to_regprocedure('security.fee_schedule_audience_companion_set_v1(text,integer,uuid,text,text,text)') is null
     or to_regprocedure('public.svc_fee_schedule_audience_companion_v1(text,integer)') is null then raise exception 's2208 read-back: a route is missing'; end if;
end $rb$;
