-- CF-247 s2206 FeeSchedule-BasisAsRegistered (COORD-S1 release 265 sections 2 and 3, 26 Dec 2026 23:06 AEDT; name approved by COORD-S1 under the Platform
-- Admin's 26 Dec 2026 item 2 delegation; general engine fix). Generic engine; no university, source, address, course code, amount or year in this file.
-- The fault: public.svc_fee_schedule_apply stored 'annual' for every list of the annual family, so a list registered 'indicative_annual' was written
-- as 'annual' with the note "annual fee for one full-time year".
--   1. public.svc_fee_schedule_apply stores the registration's own basis (security.fee_schedule_expected_basis_v1, kept inside the family) and a note
--      that matches it. The fee key still uses the family, so the existing row of either label is found: no second live fee for one course.
--   2. public.svc_fee_schedule_apply_verified_v1's same-copy evidence refresh finds the active row of either label of the family (it compared the
--      exact label). Nothing else in it changes.
--   3. security.fee_schedule_basis_as_registered_v1: the governed, logged route for rows already written with the wrong label of the family. Rows are
--      named one by one; preview by default; refused with a reason per row; a new receipt cites the one it corrects; the course refresh is queued.
-- annual and indicative_annual stay one family (security.fee_basis_family_v1, unchanged) for every comparison, so nothing else moves.
-- G3 untouched: the consumer functions already read indicative_annual. Nothing dropped or deleted. No table, job or setting. No temporary objects.
-- The validator's own functions (security.pilot_write_validator_md5_v1) are not touched. Spend: none.
-- Replaces: public.svc_fee_schedule_apply body (stored basis as registered); public.svc_fee_schedule_apply_verified_v1 body (same-copy match by family)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2206-fee-schedule-basis-as-registered-contract.spec.mjs; rolled-back database test supabase/tests/s2206_fee_schedule_basis_as_registered.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '8281cb2179c59418ded40bc464ff5304' then
    raise exception 's2206: svc_fee_schedule_apply is not the expected live body'; end if;
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '26c2bcdd3a90602390f9913e0e4a8d2b' then
    raise exception 's2206: svc_fee_schedule_apply_verified_v1 is not the expected live body'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply(p_provider_cricos text, p_fee_year integer, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'public', 'search'
AS $function$
declare v_reg pipeline.fee_schedule_registrations; v_basis text; v_row_basis text; v_source uuid; v_provider uuid; p_evidence_id uuid; r record; v_res jsonb; v_applied int:=0; v_super int:=0; v_skipped jsonb:='[]'::jsonb; v_courses uuid[]:=array[]::uuid[]; v_n int;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  -- PR-A A5/A9: the registration gives the printed period; the source is the provider's own qualified list at the registration's address
  -- (a provider may register several lists), else, for a request naming no registered address, the provider's single CRICOS-keyed source
  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key=p_schedule and fr.fee_year=p_fee_year
     and upper(btrim(fr.provider_cricos))=upper(btrim(p_provider_cricos));  -- v7.2 close (COORD addition): alias fr, not the loop variable r (42702)
  -- CF-247 s2026 Engine-AuthorisedKeyScope: a restricted list is written only by the verified apply, under its current scope, for listed courses
  if coalesce(v_reg.authorised_scope_required, false) then
    if nullif(current_setting('cf.authorised_scope_commit', true), '') is null
       or not exists (select 1 from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || v_reg.schedule_key and s.state = 'active'
                        and s.expires_at > now() and s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)) then
      raise exception 'AUTHORISED_SCOPE_REQUIRED: a restricted fee list is written only by the verified apply under its current scope' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x
                where not exists (select 1 from pipeline.authorised_key_scopes s where s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)
                                    and (x->>'course_id') = any (s.keys::text[]))) then
      raise exception 'OUT_OF_AUTHORISED_SCOPE: a row names a course the scope does not list' using errcode = '42501';
    end if;
  end if;
  v_basis:=case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(v_reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(v_reg)) end;  -- CF-247 s2021
  -- CF-247 s2206 FeeSchedule-BasisAsRegistered: the row stores the registration's own basis (security.fee_schedule_expected_basis_v1), never a label of
  -- another family; v_basis (the family) still forms the fee key, so the existing row of either label is found and no second live fee is written
  v_row_basis:=coalesce(security.fee_schedule_expected_basis_v1(v_reg), v_basis);
  if security.fee_basis_family_v1(v_row_basis) is distinct from security.fee_basis_family_v1(v_basis) then v_row_basis:=v_basis; end if;
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.status='active' and s.url=coalesce(v_reg.url,p_url)
     and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
       and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if v_source is null then
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=upper(btrim(p_provider_cricos))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  end if;
  if v_source is null then raise exception 'no qualified fee schedule source for provider %', p_provider_cricos; end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(v_provider));
  if coalesce(btrim(p_storage_path),'')='' or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'stored schedule file and its SHA-256 are required'; end if;
  p_evidence_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173 (release 163 §2)
  if p_evidence_id is null then
  select e.id into p_evidence_id from pipeline.evidence_artifacts e where e.source_id=v_source and e.content_hash=p_sha256 limit 1;
  end if;
  if p_evidence_id is null then
    p_evidence_id:=public.svc_coursefacts_register_evidence(v_source,p_url,p_storage_path,p_sha256,case when p_storage_path ~* '\.html?$' then 'text/html' when p_storage_path ~* '\.md(\.gz)?$' then 'text/markdown' else 'application/pdf' end /* s1327 */,
      jsonb_build_object('layer',2,'kind','provider_fee_schedule','schedule',p_schedule,'fee_year',p_fee_year,'worker','fee-schedule-etl','decision','Decision 162'));
  end if;
  for r in
    with x as (select coalesce(nullif(upper(btrim(e->>'course_cricos')), ''),  -- s1990: a row with a blank CRICOS column is keyed by its title
                               'T:' || lower(regexp_replace(coalesce(e->>'title', ''), '[^[:alnum:]]', '', 'g'))) code,
                      e->>'title' title, (e->>'amount')::numeric amount from jsonb_array_elements(p_rows) e),
         g as (select code, min(title) title, min(amount) amount, count(distinct amount) amounts from x group by code)
    select g.*, cr.course_id, cr.course_cricos, cr.bound_by, cr.conflict, cr.conflict_course, (select jsonb_build_object('amount',f.amount,'fee_year',f.fee_year) from catalogue.course_fees f
            where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active' order by f.fee_year desc nulls last limit 1) cur
      from g left join lateral security.fee_schedule_bind_v1(v_provider, case when g.code like 'T:%' then '' else g.code end, g.title) cr on true  -- s1990  -- s1804: CRICOS, else the university's own course code
  loop
    -- s1804: an identity conflict is never bound; it is kept for a person (Layer 4)
    if r.conflict is not null then
      insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, evidence_id, detail)
      values (v_provider, p_schedule, r.code, r.title, r.conflict, r.conflict_course, p_evidence_id, jsonb_build_object('fee_year', p_fee_year, 'amount', r.amount, 'change_ref', 'CF-247 s1804'))
      on conflict do nothing;
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','identity conflict (Layer 4): '||r.conflict); continue;
    end if;
    if r.course_id is null then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','not bound'); continue; end if;
    if r.amounts>1 then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','listed twice with different fees'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int > p_fee_year then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','newer fee year already current'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year and (r.cur->>'amount')::numeric<>r.amount then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','same fee year, different amount (Layer 4)','schedule',r.amount,'current',r.cur); continue; end if;
    begin
    v_res:=public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),p_schedule||':'||r.code||':'||p_fee_year,p_url,p_sha256,
      jsonb_build_object('fee_amount',r.amount,'fee_year',p_fee_year,'fee_basis',v_row_basis,'currency_code','AUD','audience','international',
        'fee_key',lower(case when r.code like 'T:%' then coalesce(r.course_cricos, r.course_id::text) else r.code end)||':international:'||p_fee_year||':'||v_basis,'fee_notes','Decision 162 provider fee schedule '||p_schedule||'; '||case when v_basis='annual' then replace(v_row_basis,'_',' ')||' fee for one full-time year'
          when v_basis='first_year' then 'first-year fee as printed (never annualised; CF-247 s2021)'
          else 'fee per '||v_basis||' as printed (not converted; PR-A A5)' end,
        'identity_match',true,'extraction_worker','fee-schedule-etl','course_title_in_schedule',r.title,'bound_by',r.bound_by,'schedule_code',r.code),true);
    exception when others then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason',left(sqlerrm,200)); continue;
    end;
    v_applied:=v_applied+1; v_courses:=v_courses||r.course_id;
    update catalogue.course_fees f set status='superseded', updated_at=now(),
           notes=coalesce(f.notes,'')||' | superseded by the '||p_fee_year||' provider fee schedule (Decision 132/162) '||to_char(now(),'YYYY-MM-DD')
     where f.course_id=r.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active'
       and f.source_id is distinct from v_source and coalesce(f.fee_year,0)<p_fee_year;
    get diagnostics v_n=row_count; v_super:=v_super+v_n;
  end loop;
  if cardinality(v_courses)>0 then perform search.refresh_course_enrichment_scoped_v1(v_courses,true); end if;
  return jsonb_build_object('applied',v_applied,'superseded_older',v_super,'skipped',jsonb_array_length(v_skipped),'skipped_detail',v_skipped,'source_id',v_source,'evidence_id',p_evidence_id);
end $function$;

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
    select distinct on (f.id) f.*,x.quote into_witness
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.storage_path=retained.storage_path and e.source_url=reg.url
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
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',retained.storage_path))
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

-- The label route (release 265 section 3): rows named one by one; preview by default.
create or replace function security.fee_schedule_basis_as_registered_v1(p_rows uuid[], p_reason text, p_apply boolean default false, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id uuid; f catalogue.course_fees; rc record; reg record; v_exp text; v_why text; v_note text; v_out jsonb := '[]'::jsonb; v_done int := 0;
        v_lock_fields text[]; v_courses uuid[] := '{}'::uuid[]; v_new bigint; v_actor text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if p_rows is null or cardinality(p_rows) = 0 then raise exception 'INVALID_INPUT: name the fee rows'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: give a reason'; end if;
  v_actor := coalesce(nullif(btrim(p_actor), ''), 'service_role');
  select t.lock_fields into v_lock_fields from pipeline.pilot_write_validator_targets t where t.table_name = 'catalogue.course_fees';
  foreach v_id in array (select array_agg(distinct x order by x) from unnest(p_rows) x) loop
    v_why := null; v_exp := null; rc := null; reg := null; f := null;
    select * into f from catalogue.course_fees where id = v_id;
    if f.id is null then v_why := 'row_missing'; end if;
    if v_why is null then
      perform pg_advisory_xact_lock(security.course_fee_writer_key_v1((select s.provider_id from pipeline.sources s where s.id = f.source_id)));
      select * into f from catalogue.course_fees where id = v_id for update;  -- re-read under the writer lock
      select e.id, e.created_at, e.detail into rc from pipeline.admin_control_events e
       where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text order by e.id desc limit 1;
      select r.state, r.fee_year, r.schedule_key, security.fee_schedule_expected_basis_v1(r) expected_basis, count(*) over () n into reg
        from pipeline.fee_schedule_registrations r where r.schedule_key = rc.detail->>'schedule'
       order by (r.fee_year = f.fee_year) desc, r.updated_at desc limit 1;
      v_exp := reg.expected_basis;
      v_why := case
        when f.status <> 'active' or f.fee_type <> 'provider_current_tuition' then 'row_not_active_tuition'
        when not exists (select 1 from pipeline.sources s where s.id = f.source_id and s.source_type = 'provider_fee_schedule') then 'not_a_fee_list_row'
        when rc.id is null then 'no_receipt'
        when coalesce(rc.detail->>'method', '') <> 'schedule_verified' or rc.detail->>'source_id' is distinct from f.source_id::text then 'receipt_not_a_fee_list_write'
        when f.updated_at > rc.created_at then 'changed_after_receipt'
        when jsonb_typeof(rc.detail->'after') is distinct from 'object'
          or (rc.detail->'after'->>'amount')::numeric is distinct from f.amount
          or (rc.detail->'after'->>'fee_year')::int is distinct from f.fee_year
          or rc.detail->'after'->>'basis' is distinct from f.basis
          or rc.detail->'after'->>'audience' is distinct from f.audience
          or rc.detail->'after'->>'course_id' is distinct from f.course_id::text
          or rc.detail->'after'->>'evidence_id' is distinct from f.evidence_id::text then 'differs_from_receipt'
        when reg.n is null then 'registration_missing'
        when reg.n > 1 then 'registration_ambiguous'
        when reg.state is distinct from 'active' then 'registration_' || coalesce(reg.state, 'unknown')
        when f.fee_year is distinct from reg.fee_year then 'year_not_registered'
        when v_exp is null then 'registered_basis_missing'
        when f.basis is not distinct from v_exp then 'already_as_registered'
        when security.fee_basis_family_v1(f.basis) is distinct from security.fee_basis_family_v1(v_exp) then 'other_family'  -- a label, never a period change
        when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id
                       and l.field = any (coalesce(v_lock_fields, '{}'::text[]))) then 'manually_locked'
      end;
    end if;
    if v_why is not null or not coalesce(p_apply, false) then
      v_out := v_out || jsonb_build_object('fee_id', v_id, 'course_id', f.course_id, 'from', f.basis, 'to', v_exp, 'receipt', rc.id,
                                           'outcome', coalesce(v_why, 'would_correct'));
      continue;
    end if;
    v_note := 'Decision 162 provider fee schedule ' || reg.schedule_key || '; ' || replace(v_exp, '_', ' ') || ' fee for one full-time year';
    update catalogue.course_fees set basis = v_exp, notes = v_note, updated_at = now() where id = f.id;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('fees', 'pilot_write_v1', f.id::text,
            (rc.detail - 'after' - 'before') || jsonb_build_object(
              'write', 'basis_as_registered', 'corrects_event', rc.id, 'by', 'CF-247 s2206 FeeSchedule-BasisAsRegistered',
              'reason', left(p_reason, 500), 'actor', v_actor,
              'before', jsonb_build_object('basis', f.basis, 'notes', f.notes),
              'after', (rc.detail->'after') || jsonb_build_object('basis', v_exp)),
            v_actor)
    returning id into v_new;
    v_courses := v_courses || f.course_id; v_done := v_done + 1;
    v_out := v_out || jsonb_build_object('fee_id', v_id, 'course_id', f.course_id, 'from', f.basis, 'to', v_exp, 'receipt', v_new, 'corrects', rc.id,
                                         'outcome', 'corrected');
  end loop;
  if v_done > 0 then perform search.course_refresh_request_v1(v_courses, 'fee basis as registered (s2206)'); end if;
  return jsonb_build_object('applied', coalesce(p_apply, false), 'corrected', v_done, 'rows', v_out);
end $function$;
comment on function security.fee_schedule_basis_as_registered_v1(uuid[], text, boolean, text) is
  'CF-247 s2206 FeeSchedule-BasisAsRegistered (COORD-S1 release 265 section 3): preview (default) or correct the basis label of named fee-list rows to the registration''s own basis, within the same basis family only; each row''s latest receipt must be the list''s own verified write and equal the row, the registration active and of the row''s year, no manual lock. Writes a new schedule-verified pilot_write_v1 receipt (write basis_as_registered, corrects_event, before and after) so the validator judges the row again, and queues the course refresh. Amounts, years, evidence and status are never changed.';
revoke all on function security.fee_schedule_basis_as_registered_v1(uuid[], text, boolean, text) from public, anon, authenticated;
grant execute on function security.fee_schedule_basis_as_registered_v1(uuid[], text, boolean, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_basis_as_registered_v1', 'L2 write', 'Fees',
   'Governed, logged correction of a fee-list row''s basis label to the registration''s own basis, same family only (s2206)', 'active', '{}'::text[], 's2206',
   'FeeSchedule-BasisAsRegistered, COORD-S1 release 265 section 3')
on conflict do nothing;

-- read-back
do $rb$
declare a text := pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure);
        b text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2206 read-back: the validator md5 changed'; end if;
  if position('''fee_basis'',v_row_basis' in a) = 0 or position('fee_schedule_expected_basis_v1(v_reg)' in a) = 0 then
    raise exception 's2206 read-back: the writer does not store the registered basis'; end if;
  if position('security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(v_basis)' in b) = 0 then
    raise exception 's2206 read-back: the same-copy match is not by family'; end if;
  if security.fee_basis_family_v1('indicative_annual') is distinct from security.fee_basis_family_v1('annual') then
    raise exception 's2206 read-back: the family changed'; end if;
  if to_regprocedure('security.fee_schedule_basis_as_registered_v1(uuid[],text,boolean,text)') is null then raise exception 's2206 read-back: no label route'; end if;
end $rb$;
