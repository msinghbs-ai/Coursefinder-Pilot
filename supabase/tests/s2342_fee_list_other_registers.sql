-- Guards: CF-247 s2342 FeeSchedule-RegisterWithoutCricos, part (a) (COORD-S1 release 573 section 5). Run after the migration's file in one transaction, then rolled back.
-- (1) Every list held today reads and writes as before: the worker's answer, the binding and the preview, today's own definitions side by side with the new ones, on every active list's university;
--     and fees of three lists already written, taken back and written again by both routes: the same rows.
-- (2) A list of another register is refused at its registration until the Platform Admin's paste; with it (the same statement, in this transaction) the list is registered under its own
--     register, read back with its country and currency, and a university of a country with no active register stays refused.
-- (3) Its rows, from the list's own stored text, by name: each row that is one printed line with one amount for each year of its heading goes to the one course of that exact title; written in
--     the country's currency for the named year, one receipt each, and the receipts validate.
-- (4) Refused or held, each with its reason: last year's amount, a range, words after the name, a table with the year twice, a missing cell, a name on two rows, a code beside a name list, a
--     course of another university. Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
CREATE OR REPLACE FUNCTION security.t2342_old_fee_schedule_bind_v1(p_provider uuid, p_code text, p_title text)
 RETURNS TABLE(course_id uuid, course_cricos text, bound_by text, conflict text, conflict_course uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1804: bind one schedule row to one active course of the provider: by CRICOS, else by the university's own course code read from the course's bound official
-- page address (identity.course_code_pattern). A conflict is returned, never bound.
declare v_code text := upper(btrim(coalesce(p_code, ''))); v_title text := lower(regexp_replace(coalesce(p_title, ''), '[^[:alnum:]]', '', 'g'));
        v_re text := security.mapping_course_code_pattern_v1(p_provider); v_n int; v_c uuid; v_t uuid; v_other text;
begin
  -- the course whose title the row prints (exact letters and digits), when exactly one
  if length(v_title) >= 8 then  -- fixed: a title of fewer than eight letters and digits is too short to name one course
    select (array_agg(c.id))[1] into v_t from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
  end if;
  -- s1990: a row with no code binds by its exact title, unique among the university's active courses
  if v_code = '' then
    if v_t is not null then
      return query select v_t, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos'
                                  and coalesce(cr.status, 'active') = 'active' order by cr.registration_code limit 1), 'exact_title'::text, null::text, null::uuid;
    end if;
    return;
  end if;
  if v_code ~ '^[0-9]{6}[0-9A-Z]$' then
    select count(distinct c.id), (array_agg(distinct c.id))[1] into v_n, v_c from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = v_code;
    if v_n = 1 then
      if v_t is not null and v_t <> v_c then return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, v_t; return; end if;
      return query select v_c, v_code, 'cricos'::text, null::text, null::uuid; return;
    end if;
    if v_n = 0 and v_t is not null and exists (select 1 from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos') then
      return query select null::uuid, null::text, null::text, 'cricos_differs_from_course_page'::text, v_t; return;
    end if;
    return;
  end if;
  if v_re is null then return; end if;
  -- the university's own course code, as the bound official page address prints it
  select count(distinct l.course_id), (array_agg(distinct l.course_id))[1] into v_n, v_c
    from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
   where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
     and upper(substring(l.url from v_re)) = v_code;
  if v_n > 1 then return query select null::uuid, null::text, null::text, 'code_on_several_course_pages'::text, null::uuid; return; end if;
  if v_n = 1 then
    -- the course's own pages must not print a different code, and the row's title must not name another course
    select string_agg(distinct upper(substring(l.url from v_re)), ',') into v_other from catalogue.course_links l
     where l.course_id = v_c and l.status = 'active' and l.link_type in ('official_course', 'official') and upper(substring(l.url from v_re)) <> v_code;
    if v_other is not null or (v_t is not null and v_t <> v_c) then
      return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, coalesce(v_t, v_c); return;
    end if;
    return query select v_c, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_c and lower(cr.scheme) = 'cricos'
                               order by cr.registration_code limit 1), 'course_code'::text, null::text, null::uuid;
    return;
  end if;
  if v_t is not null and exists (select 1 from catalogue.course_links l where l.course_id = v_t and l.status = 'active' and l.link_type in ('official_course', 'official')
                                    and substring(l.url from v_re) is not null) then
    return query select null::uuid, null::text, null::text, 'code_differs_from_course_page'::text, v_t; return;
  end if;
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_preview(p_provider_cricos text, p_fee_year integer, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'ref'
AS $function$
declare v_provider uuid; v_out jsonb;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  if jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>3000 then raise exception 'rows must be an array of at most 3000'; end if;
  select pr.provider_id into v_provider from catalogue.provider_registrations pr join catalogue.providers p on p.id=pr.provider_id join ref.countries c on c.id=p.country_id
   where c.iso_alpha2='AU' and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)) limit 1;
  if v_provider is null then raise exception 'provider CRICOS not resolved'; end if;
  with r as (
    select upper(btrim(x->>'course_cricos')) code, x->>'title' title, (x->>'amount')::numeric amount, ord
      from jsonb_array_elements(p_rows) with ordinality z(x,ord)
  ), b as (
    select r.*, cr.course_id, cr.conflict cr_conflict, cr.bound_by, c.canonical_title, c.lifecycle_status,
           (select jsonb_build_object('amount',f.amount,'fee_year',f.fee_year,'basis',f.basis) from catalogue.course_fees f
             where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active'
             order by f.fee_year desc nulls last limit 1) cur,
           (select f.amount from catalogue.course_fees f where f.course_id=cr.course_id and f.fee_type='tuition' and f.basis='registered_total_course' and coalesce(f.status,'active')='active' limit 1) cricos_total
      from r left join lateral security.fee_schedule_bind_v1(v_provider, r.code, r.title) cr on true  -- s1804: CRICOS, else the university's own course code
      left join catalogue.courses c on c.id=cr.course_id
  ), d as (
    select b.*, case
      when cr_conflict is not null then 'identity_conflict'
      when course_id is null then 'unbound'
      when lifecycle_status<>'active' then 'course_not_active'
      when cur is null then 'insert'
      when (cur->>'fee_year')::int is null or (cur->>'fee_year')::int < p_fee_year then 'replace_older_year'
      when (cur->>'fee_year')::int > p_fee_year then 'newer_exists'
      when (cur->>'amount')::numeric = amount then 'same'
      else 'conflict_same_year' end action
    from b
  )
  select jsonb_build_object(
    'provider_id',v_provider,'fee_year',p_fee_year,'rows',(select count(*) from d),
    'bound',(select count(*) from d where course_id is not null),
    'bound_by',(select jsonb_object_agg(coalesce(bound_by, 'none'), n) from (select bound_by, count(*) n from d group by 1) z),
    'identity_conflicts',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title,'conflict',cr_conflict)),'[]'::jsonb) from (select * from d where cr_conflict is not null order by ord limit 20) u),
    'actions',(select jsonb_object_agg(action,n) from (select action,count(*) n from d group by 1) a),
    'duplicate_codes',(select count(*) from (select code from d group by code having count(*)>1) q),
    'provider_active_courses',(select count(*) from catalogue.courses c where c.provider_id=v_provider and c.lifecycle_status='active'),
    'amount_range',(select jsonb_build_object('min',min(amount),'max',max(amount)) from d),
    'annual_vs_cricos_total_ratio',(select jsonb_build_object('min',round(min(cricos_total/nullif(amount,0)),2),'max',round(max(cricos_total/nullif(amount,0)),2)) from d where cricos_total is not null),
    'unbound_sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title)),'[]'::jsonb) from (select * from d where action='unbound' order by ord limit 10) u),
    'conflict_sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'schedule',amount,'current',cur)),'[]'::jsonb) from (select * from d where action in ('conflict_same_year','newer_exists') order by ord limit 10) u),
    'sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title,'amount',amount,'action',action,'catalogue_title',canonical_title)),'[]'::jsonb) from (select * from d order by ord limit 8) u)
  ) into v_out;
  return v_out;
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_registrations_v2(p_include_held boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url, 'fee_year', r.fee_year,
           'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end, 'amountHeader', r.amount_header_quote, 'codes', to_jsonb(r.codes),
           'captureOnly', case when r.capture_only then true end, 'fee_period', security.fee_schedule_period_v1(r), 'periods_per_year', r.periods_per_year,
           'held', case when r.state = 'held' then true end,
           'rowCode', case when r.row_code <> 'registry' then r.row_code end, 'amountByHeader', case when r.amount_by_header then true end,  -- CF-247 s2225
           'tableHeading', r.table_heading,  -- CF-247 s2234: present only when the registration names its table
           'groupRows', case when security.fee_basis_family_v1(r.basis) = 'total' then true end)))  -- CF-247 s2238: a whole-course total list is read by its group rows
     from pipeline.fee_schedule_registrations r where r.state = 'active' or (p_include_held and r.state = 'held')), '{}'::jsonb);
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_coursefacts_apply_record(p_source_id uuid, p_evidence_id uuid, p_provider_cricos text, p_course_cricos text, p_source_record_id text, p_source_url text, p_content_hash text, p_payload jsonb, p_apply boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_provider uuid;v_course uuid;v_record uuid;v_test uuid;r jsonb;
 v_fee_year int;v_amount numeric;v_currency text;v_basis text;v_fee_key text;v_audience text;
 v_links int:=0;v_fees int:=0;v_intakes int:=0;v_english int:=0;
begin
 if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required';end if;
 select pr.provider_id into v_provider from catalogue.provider_registrations pr join catalogue.providers p on p.id=pr.provider_id join ref.countries c on c.id=p.country_id where c.iso_alpha2='AU' and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)) and coalesce(pr.status,'active') not in ('inactive','cancelled','archived') order by pr.checked_at desc nulls last limit 1;
 if v_provider is null then raise exception 'provider CRICOS not resolved';end if;
 select cr.course_id into v_course from catalogue.course_registrations cr join catalogue.courses c on c.id=cr.course_id where c.provider_id=v_provider and lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(btrim(p_course_cricos)) limit 1;
 if v_course is null then raise exception 'course CRICOS not resolved';end if;
 if p_apply and security.layer4_entity_or_parent_blocked('course',v_course,'operational') then raise exception 'course operationally blocked by Layer 4' using errcode='42501'; end if;
 if coalesce(btrim(p_source_record_id),'')='' or coalesce(btrim(p_source_url),'')='' or coalesce(btrim(p_content_hash),'')='' then raise exception 'source identity/evidence fields required';end if;
 if not exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=p_source_id and q.provider_cricos=upper(btrim(p_provider_cricos)) and q.qualification_status in ('qualified','bounded')) then raise exception 'source not qualified for AU course facts';end if;
 if not p_apply then return jsonb_build_object('resolved',true,'provider_id',v_provider,'course_id',v_course,'would_apply_link',nullif(btrim(p_payload->>'course_url'),'') is not null,'would_apply_fee',p_payload ? 'fee_amount','would_apply_intakes',coalesce(jsonb_array_length(coalesce(p_payload->'intakes','[]'::jsonb)),0),'would_apply_english',coalesce(jsonb_array_length(coalesce(p_payload->'english_requirements','[]'::jsonb)),0));end if;
 insert into pipeline.course_fact_source_records(source_id,source_record_id,source_url,provider_cricos,course_cricos,content_hash,evidence_id,parsed_payload,status,observed_at)
 values(p_source_id,p_source_record_id,p_source_url,upper(btrim(p_provider_cricos)),upper(btrim(p_course_cricos)),p_content_hash,p_evidence_id,p_payload,'observed',now())
 on conflict(source_id,source_record_id,content_hash) do update set evidence_id=coalesce(excluded.evidence_id,pipeline.course_fact_source_records.evidence_id),parsed_payload=excluded.parsed_payload,observed_at=now(),error_text=null returning id into v_record;
 if nullif(btrim(p_payload->>'course_url'),'') is not null then
   insert into catalogue.course_links(course_id,link_type,url,audience,label,is_primary,status,source_id,evidence_id,confidence,last_verified_at,updated_at)
   values(v_course,coalesce(nullif(btrim(p_payload->>'link_type'),''),'official_course'),btrim(p_payload->>'course_url'),coalesce(nullif(btrim(p_payload->>'audience'),''),'international'),'Official provider course page',false,'active',p_source_id,p_evidence_id,1,now(),now())
   on conflict(course_id,link_type,url) do update set audience=excluded.audience,label=excluded.label,status='active',source_id=excluded.source_id,evidence_id=excluded.evidence_id,confidence=1,last_verified_at=now(),updated_at=now();
   v_links:=1;
 end if;
 if p_payload ? 'fee_amount' then
   v_fee_year:=nullif(p_payload->>'fee_year','')::int;v_amount:=nullif(p_payload->>'fee_amount','')::numeric;v_currency:=security.fee_currency_resolve_v1(v_provider,p_payload->>'currency_code');v_basis:=nullif(btrim(p_payload->>'fee_basis'),'');v_audience:=coalesce(nullif(btrim(p_payload->>'audience'),''),'international');v_fee_key:=coalesce(nullif(btrim(p_payload->>'fee_key'),''),lower(upper(btrim(p_course_cricos))||':'||v_audience||':'||coalesce(v_fee_year::text,'current')||':'||coalesce(v_basis,'tuition')));
   if v_amount is null or v_amount<=0 then raise exception 'positive fee amount required';end if;
   if v_currency is null then raise exception 'currency not known: % (not an active ISO currency code, and the provider country has no default currency)',coalesce(nullif(btrim(p_payload->>'currency_code'),''),'none given');end if;
   insert into catalogue.course_fees(course_id,fee_year,audience,fee_type,amount,currency_code,basis,notes,source_id,evidence_id,confidence,campus_id,source_fee_key,status,last_verified_at,source_snapshot_at,updated_at)
   values(v_course,v_fee_year,v_audience,'provider_current_tuition',v_amount,v_currency,v_basis,p_payload->>'fee_notes',p_source_id,p_evidence_id,1,null,v_fee_key,'active',now(),now(),now())
   on conflict(course_id,source_id,source_fee_key) where source_id is not null and source_fee_key is not null do update set fee_year=excluded.fee_year,audience=excluded.audience,fee_type=excluded.fee_type,amount=excluded.amount,currency_code=excluded.currency_code,basis=excluded.basis,notes=excluded.notes,evidence_id=excluded.evidence_id,confidence=1,status='active',last_verified_at=now(),source_snapshot_at=now(),updated_at=now();
   v_fees:=1;
 end if;
 for r in select value from jsonb_array_elements(coalesce(p_payload->'intakes','[]'::jsonb)) loop
   if nullif(btrim(r->>'intake_label'),'') is null then raise exception 'intake_label required';end if;
   insert into catalogue.course_intakes as ci(course_id,intake_year,intake_label,start_date,application_deadline,campus_id,status,source_id,evidence_id,confidence,source_intake_key)
   values(v_course,nullif(r->>'intake_year','')::int,r->>'intake_label',nullif(r->>'start_date','')::date,nullif(r->>'application_deadline','')::date,null,coalesce(nullif(r->>'status',''),'active'),p_source_id,p_evidence_id,1,coalesce(nullif(r->>'source_intake_key',''),lower(upper(btrim(p_course_cricos))||':'||coalesce((r->>'intake_year'),'current')||':'||(r->>'intake_label'))))
   on conflict(course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null do update set intake_year=case when excluded.intake_year is null or excluded.intake_year<ci.intake_year then ci.intake_year else excluded.intake_year end,intake_label=excluded.intake_label,
     start_date=case when excluded.intake_year>ci.intake_year then excluded.start_date when excluded.intake_year<ci.intake_year then ci.start_date else coalesce(excluded.start_date,ci.start_date) end,
     application_deadline=case when excluded.intake_year>ci.intake_year then excluded.application_deadline when excluded.intake_year<ci.intake_year then ci.application_deadline else coalesce(excluded.application_deadline,ci.application_deadline) end,
     status=excluded.status,evidence_id=excluded.evidence_id,confidence=1;
   v_intakes:=v_intakes+1;
 end loop;
 for r in select value from jsonb_array_elements(coalesce(p_payload->'english_requirements','[]'::jsonb)) loop
   select id into v_test from ref.english_tests where code=upper(btrim(r->>'test_code')) limit 1;
   if v_test is null then raise exception 'english test not seeded: %',r->>'test_code';end if;
   insert into catalogue.course_english_requirements(course_id,english_test_id,overall_score,component_scores,notes,source_id,evidence_id,confidence,source_requirement_key,status,valid_from,valid_to,last_verified_at)
   values(v_course,v_test,nullif(r->>'overall_score','')::numeric,coalesce(r->'component_scores','{}'::jsonb),r->>'notes',p_source_id,p_evidence_id,1,coalesce(nullif(r->>'source_requirement_key',''),lower(upper(btrim(p_course_cricos))||':'||upper(btrim(r->>'test_code')))),coalesce(nullif(r->>'status',''),'active'),nullif(r->>'valid_from','')::date,nullif(r->>'valid_to','')::date,now())
   on conflict(course_id,english_test_id) do update set overall_score=excluded.overall_score,component_scores=excluded.component_scores,notes=excluded.notes,source_id=excluded.source_id,evidence_id=excluded.evidence_id,confidence=1,source_requirement_key=excluded.source_requirement_key,status=excluded.status,valid_from=excluded.valid_from,valid_to=excluded.valid_to,last_verified_at=now();
   v_english:=v_english+1;
 end loop;
 update pipeline.course_fact_source_records set status='applied',applied_at=now() where id=v_record;
 return jsonb_build_object('resolved',true,'provider_id',v_provider,'course_id',v_course,'links_applied',v_links,'fees_applied',v_fees,'intakes_applied',v_intakes,'english_applied',v_english,'source_record_id',v_record);
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_apply(p_provider_cricos text, p_fee_year integer, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'public', 'search'
AS $function$
declare v_reg pipeline.fee_schedule_registrations; v_basis text; v_row_basis text; v_source uuid; v_provider uuid; p_evidence_id uuid; r record; v_res jsonb; v_hold jsonb; v_applied int:=0; v_super int:=0; v_skipped jsonb:='[]'::jsonb; v_courses uuid[]:=array[]::uuid[]; v_n int;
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
            where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and f.audience='international' and coalesce(f.status,'active')='active' order by f.fee_year desc nulls last limit 1) cur  -- s2223: the exact international slot only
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
    -- CF-247 s2221 FeeSlot-NewestHeldCopy (release 269 §3): a slot with no value of this year is not filled from a list copy older than the newest
    -- copy held for the slot with another value (the shared test of every fee writer); an equal value of the same year is re-confirmed as before
    -- CF-247 s2223 (release 319 §2): an active row with no year is "no matching year", so the shared test runs (never skipped as unknown)
    if not coalesce(r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year, false) then
      v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year, 'international', 'provider_current_tuition', p_evidence_id, r.amount, v_row_basis);
      if v_hold is not null then v_skipped:=v_skipped||(jsonb_build_object('code',r.code)||(v_hold-'outcome')); continue; end if;
    end if;
    begin
    v_res:=security.t2342_old_svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),p_schedule||':'||r.code||':'||p_fee_year,p_url,p_sha256,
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
     where f.course_id=r.course_id and f.fee_type='provider_current_tuition' and f.audience='international' and coalesce(f.status,'active')='active'  -- s2223
       and f.source_id is distinct from v_source and coalesce(f.fee_year,0)<p_fee_year;
    get diagnostics v_n=row_count; v_super:=v_super+v_n;
  end loop;
  if cardinality(v_courses)>0 then perform search.refresh_course_enrichment_scoped_v1(v_courses,true); end if;
  return jsonb_build_object('applied',v_applied,'superseded_older',v_super,'skipped',jsonb_array_length(v_skipped),'skipped_detail',v_skipped,'source_id',v_source,'evidence_id',p_evidence_id);
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_apply_verified_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_evidence_id uuid, p_sha256 text, p_year_context text, p_rows jsonb)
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
  v_comp_id text; v_comp_sha text;  -- CF-247 s2208 release 288 section 3 (ii): the companion copy the reader checked
  v_rules_digest text;  -- CF-247 s2042
  v_read jsonb;  -- CF-247 s2197 release 332 §2: the read that produced these rows (route, operation, build, rule digest, stored copy)
  v_search_gate jsonb;  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate
  v_scope jsonb;  -- CF-247 s2024  -- v7.2 close item 3: the list's declared currency header is printed and names the currency
  v_bound jsonb;  -- CF-247 s2169 Engine-EvidenceRefresh: every bound, quoted, unlocked, in-scope row of this read
  v_basis text; v_refresh jsonb; v_refresh_problem text; v_moved jsonb; v_old uuid[]; v_closed integer := 0;  -- CF-247 s2169
  v_own boolean := false; v_own_held jsonb := '[]'::jsonb; v_own_proof jsonb := '{}'::jsonb;  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage
  v_total boolean := false; v_group_held jsonb := '[]'::jsonb; v_group_rows jsonb; v_chk jsonb; v_x jsonb; v_cids uuid[]; v_list_text text;  -- CF-247 s2238 FeeSchedule-GroupRow
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only
    -- CF-247 s2021: an annual list as before; a first-year list only with basis and period both first_year
    and ((r.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(r) is distinct from 'first_year')
         or (r.basis = 'first_year' and security.fee_schedule_period_v1(r) = 'first_year')
         -- CF-247 s2238: a whole-course total list (basis of the total family, its period the course), read by its group rows only
         or (security.fee_basis_family_v1(r.basis) = 'total' and security.fee_schedule_period_v1(r) = 'course')) for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or not (replace(p_year_context,'_',' ') ~* '\minternational\M' and replace(p_year_context,'_',' ') ~* '\m(tuition|fees?)\M'  -- CF-247 s2207 release 286 section 2: an underscore separates words, as the reader reads it
      and replace(p_year_context,'_',' ') ~ ('\m'||p_fee_year||'\M'))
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
  -- CF-247 s2238: a whole-course total list: the effective fees.period_patterns entry for course (read now) must match the proved table heading
  v_total := security.fee_basis_family_v1(reg.basis) = 'total';
  if v_total and not exists (
      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null)) = 'array'
                                                 then security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
       where btrim(split_part(e, '=', 1)) = 'course' and btrim(substr(e, strpos(e, '=') + 1)) <> ''
         and p_year_context ~* btrim(substr(e, strpos(e, '=') + 1))) then
    return jsonb_build_object('applied',0,'reason','COURSE_PERIOD_UNPROVED');
  end if;
  -- CF-247 s2042: the fee-schedule Acceptance Rules the rows were read under must be the current ones (one digest on every row)
  select min(x->>'rules_digest') into v_rules_digest from jsonb_array_elements(p_rows) x
   having count(distinct x->>'rules_digest') = 1 and count(x->>'rules_digest') = count(*);
  if v_rules_digest is null then return jsonb_build_object('applied',0,'reason','FEE_RULES_DIGEST_MISSING'); end if;
  if v_rules_digest is distinct from security.fee_schedule_rules_digest_v1(fee_source.provider_id) then
    return jsonb_build_object('applied',0,'reason','FEE_RULES_CHANGED_SINCE_READ','rules_digest',v_rules_digest);
  end if;
  -- CF-247 s2197 Untether-Cutover (COORD-S1 release 332 §2): a read that names itself (row key read_route) names one read for every row, with
  -- its route, operation, build and rule digest, and the stored copy it read, which must be the copy this apply cites. It is kept on every
  -- receipt (detail.read), so the rollback and the audit can tell which build wrote a value. One that is incomplete or differs refuses the list.
  if exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'read_route') then
    select (array_agg(x->'read_route'))[1] into v_read from jsonb_array_elements(p_rows) x  -- jsonb has no min(); every row's read is equal here
     having count(distinct x->'read_route') = 1 and count(x->'read_route') = count(*);
    if v_read is null or jsonb_typeof(v_read) <> 'object' or coalesce(v_read->>'route','') not in ('old','core')
       or coalesce(btrim(v_read->>'operation'),'') = '' or coalesce(btrim(v_read->>'build'),'') = '' or coalesce(btrim(v_read->>'rule_digest'),'') = ''
       or (v_read->>'evidence_id') is distinct from p_evidence_id::text or lower(v_read->>'sha256') is distinct from lower(p_sha256) then
      return jsonb_build_object('applied',0,'reason','FEE_READ_ROUTE_INCOMPLETE');
    end if;
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(fee_source.provider_id,e.source_url)='own'));  -- s1993
  -- CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1): a whole-course total list carries group rows only, and a group row only such a list.
  -- Each group row is proved for its one course (security.fee_schedule_group_row_check_v1: the course is configured for that row, the quote is the
  -- printed row with the amount in its column, the column is configured for the course's registered length, and the course's own bound page prints
  -- that group and no other). A row that fails is held with its reason and never written; the proof rides on the row to its receipt.
  if v_total and exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(x->>'group_row', '') = '') then
    return jsonb_build_object('applied',0,'reason','TOTAL_LIST_GROUP_ROWS_ONLY');
  end if;
  if not v_total and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'group_row' or x ? 'group_proof') then
    return jsonb_build_object('applied',0,'reason','GROUP_ROWS_NEED_TOTAL_LIST');
  end if;
  if v_total then
    -- the list's own stored copy as read (its page text reading of these bytes): the printed row and column header must be on it
    select r.output->>'text' into v_list_text from pipeline.reader_job_results r
     where r.evidence_id = retained.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha256
       and coalesce(r.output->>'text_truncated', 'false') <> 'true' order by r.recorded_at desc limit 1;
    v_group_rows := '[]'::jsonb;
    for v_x in select x from jsonb_array_elements(p_rows) x loop
      select array_agg(distinct c.id) into v_cids from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' and c.provider_id = fee_source.provider_id
       where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(coalesce(v_x->>'course_cricos', '')));
      if coalesce(cardinality(v_cids), 0) <> 1 then
        v_group_held := v_group_held || jsonb_build_array(jsonb_build_object('code', v_x->>'course_cricos', 'reason', 'NOT_ONE_ACTIVE_COURSE')); continue;
      end if;
      v_chk := security.fee_schedule_group_row_check_v1(fee_source.provider_id, v_cids[1], v_x - 'group_proof', v_list_text);
      if v_chk->>'reason' is not null then
        v_group_held := v_group_held || jsonb_build_array(jsonb_build_object('code', v_x->>'course_cricos', 'course_id', v_cids[1], 'reason', v_chk->>'reason')
                                                          || coalesce(v_chk->'detail', '{}'::jsonb)); continue;
      end if;
      v_group_rows := v_group_rows || jsonb_build_array((v_x - 'group_proof') || jsonb_build_object('group_proof', v_chk->'proof'));
    end loop;
    if jsonb_array_length(v_group_rows) = 0 then return jsonb_build_object('applied',0,'reason','GROUP_ROWS_ALL_HELD','group_held',v_group_held); end if;
    p_rows := v_group_rows;
  end if;
  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1): a list whose rows carry only the university's own course code (row code own_code) gives a row
  -- to the one course whose bound, signed page prints that code and the course's own registry code as one pair; checked again here, on the signed readings, before anything is
  -- written. A row that fails is held with its reason; the proof is kept on the receipt. Every other list: no such row, and nothing changes
  v_own := reg.row_code = 'own_code';
  if not v_own and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'own_code') then
    return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_NEED_OWN_CODE_LIST');
  end if;
  if v_own then
    if v_total or coalesce(cardinality(reg.codes),0) > 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_FORM_NOT_BUILT'); end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(btrim(x->>'own_code'),'') = '') then return jsonb_build_object('applied',0,'reason','OWN_CODE_MISSING_ON_ROW'); end if;
    -- the list was read by the container operation, of this copy (checked above), and that run is on the reader's own ledger, answered ok by the same build
    if v_read->>'route' is distinct from 'core' or not exists (select 1 from pipeline.cloudflare_reader_runs k join pipeline.evidence_artifacts ke on ke.id = k.evidence_id and ke.content_hash = p_sha256
         where k.status = 'done' and k.result->>'request_id' = v_read->>'request_id' and k.result->>'verdict' = 'ok' and k.result->>'build' = v_read->>'build') then
      return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_READ_NOT_ON_LEDGER');
    end if;
    v_chk := security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, true);
    v_own_held := v_chk->'held'; p_rows := v_chk->'rows'; v_own_proof := v_chk->'proofs';
    if jsonb_array_length(p_rows) = 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_ALL_HELD','own_code_held',v_own_held); end if;
  end if;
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
      x.amount printed_amount,  -- PR-A A5: the amount is the printed one (never converted)
      x.group_proof  -- CF-247 s2238: the proved group row (null for every other list)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text,group_proof jsonb) cross join scoped
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
      and not (coalesce(cardinality(reg.codes),0)=0 and x.course_cricos = any (scoped.codes))  -- s1990: that registration's row only
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id,i.group_proof
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,i.group_proof having count(distinct c.id)=1
  ), title_bound as (  -- s1990: a row with a blank CRICOS column binds by its exact title, unique among the university's active courses
    select ''::text course_cricos,x.title,x.amount,x.quote,x.amount printed_amount,(array_agg(c.id))[1] course_id,null::jsonb group_proof
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    join catalogue.courses c on c.provider_id=fee_source.provider_id and c.lifecycle_status='active'
      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))
    where nullif(btrim(coalesce(x.course_cricos,'')),'') is null and length(lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')))>=8
      and x.amount>0 and x.amount<'Infinity'::numeric and coalesce(x.quote,'') !~ '\m[0-9]{6}[0-9A-Z]\M'
      and not v_total  -- CF-247 s2238: a total list binds by its configured codes only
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
  where (x.course_cricos = '' or x.quote ~ ('\m'||x.course_cricos||'\M') or (v_total and x.group_proof is not null) or (v_own and v_own_proof ? x.course_cricos)) and (replace(x.quote,',','') ~  -- CF-247 s2238: a group row's code is its configuration, proved above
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

  -- CF-247 s2208 FeeSchedule-AudienceCompanion (release 261 section 2; release 288 section 3 (ii)): when the read proved the audience by the
  -- registration's companion line (the year context's first line is that line), or any row says it did, every row carries the companion copy the
  -- reader checked: its evidence id and sha-256, one pair for the whole read. That copy is cited, never a fresh lookup: it must still be the copy the
  -- registration names, still held, with the same bytes; otherwise nothing is written and the reason is named. It proves the audience only.
  if (reg.audience_companion is not null and split_part(p_year_context, E'\n', 1) = reg.audience_companion->>'quote')
     or exists (select from jsonb_array_elements(p_rows) x where x ? 'companion_evidence_id' or x ? 'companion_sha256') then
    select min(x->>'companion_evidence_id'), min(x->>'companion_sha256') into v_comp_id, v_comp_sha from jsonb_array_elements(p_rows) x
     having count(distinct x->>'companion_evidence_id') = 1 and count(distinct x->>'companion_sha256') = 1
        and count(x->>'companion_evidence_id') = count(*) and count(x->>'companion_sha256') = count(*);
    if v_comp_id is null or v_comp_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(v_comp_sha, '') !~ '^[0-9a-f]{64}$' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_NOT_FROM_READING');
    end if;
    if reg.audience_companion is null or lower(reg.audience_companion->>'evidence_id') is distinct from lower(v_comp_id)
       or split_part(p_year_context, E'\n', 1) is distinct from reg.audience_companion->>'quote' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_CHANGED_SINCE_READ','companion_evidence_id',v_comp_id);
    end if;
    select jsonb_build_object('evidence_id', e.id, 'quote', reg.audience_companion->>'quote', 'url', e.source_url, 'sha256', e.content_hash,
                              'storage_path', e.storage_path, 'proves', 'audience', 'from', 'reading')
      into v_companion from pipeline.evidence_artifacts e where e.id = v_comp_id::uuid and e.valid_to is null;
    if v_companion is null then raise exception 'AUDIENCE_COMPANION_COPY_GONE: the companion copy named by the registration is not held' using errcode = '22023'; end if;
    if v_companion->>'sha256' is distinct from v_comp_sha then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_COPY_CHANGED','companion_evidence_id',v_comp_id);
    end if;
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
        'quote', m.quote, 'year_context', p_year_context, 'rules_digest', v_rules_digest, 'read', v_read,  -- CF-247 s2197 release 332 §2
        'value', jsonb_build_object('amount', m.amount, 'fee_year', m.fee_year, 'basis', m.basis, 'currency_code', 'AUD', 'audience', 'international'),
        'before', jsonb_build_object('evidence_id', m.old_evidence), 'after', jsonb_build_object('evidence_id', retained.id),
        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208 release 288 section 3 (ii)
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
  native_result:=security.t2342_old_svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  perform set_config('cf.authorised_scope_commit', '', true);  -- CF-247 s2026
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness,e.storage_path ev_path,x.group_proof grp  -- CF-247 s2209: the cited copy's own stored path; s2238: the group proof
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text,group_proof jsonb)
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
      'quote',f.into_witness,'year_context',p_year_context,'authorised_scope',case when v_scope is not null then jsonb_build_object('id',v_scope->'id','digest',v_scope->>'digest','authority',v_scope->>'authority','config_digest',v_scope->>'config_digest') end,  /* CF-247 s2024 */'amount_header',case when v_hdr_ok then reg.amount_header_quote end,'rules_digest',v_rules_digest,'read',v_read,  -- CF-247 s2042  -- v7.2 close item 3  -- CF-247 s2197 release 332 §2
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',f.ev_path))
      || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208
      || case when f.grp is not null then jsonb_build_object('group', f.grp) else '{}'::jsonb end  -- CF-247 s2238: the group row, its column and length, and the course's own page that prints the group
      || case when v_own then jsonb_build_object('own_code', (select p.value from jsonb_each(v_own_proof) p where p.value->>'course_id' = f.course_id::text limit 1)) else '{}'::jsonb end  -- CF-247 s2288: the pair on the course's own page
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate: the source's search gate opens on its first validated apply, then the written courses refresh
  -- CF-247 s2071 (PC AU53-36): the gate opens after each receipt's validation outcome (trigger fee_schedule_gate_on_validation), not at write time
  if cardinality(courses) > 0 then v_search_gate := jsonb_build_object('outcome', 'after_validation'); end if;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,'search_gate',v_search_gate,
    'authorised_scope',v_scope,'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end,
    'evidence_refresh',v_refresh)  -- CF-247 s2169
    || case when v_own then jsonb_build_object('own_code_held', v_own_held) else '{}'::jsonb end  -- CF-247 s2288
    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;  -- CF-247 s2238
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_fee_schedule_source_register_v1(p_schedule text, p_config jsonb, p_evidence uuid, p_sha256 text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 reg pipeline.fee_schedule_registrations; provider catalogue.providers; artifact pipeline.evidence_artifacts;
 src pipeline.sources; qual pipeline.course_fact_source_qualifications; system_id uuid; preview jsonb;
 threshold numeric:=greatest(0.95,security.pipeline_num_v1('mapping.activate_min_agree',0.95));
 v_route text:='same_year_agreement';  -- s1804
 v_parent jsonb;  -- CF-247 s2012
begin
 select * into strict reg from pipeline.fee_schedule_registrations where schedule_key=p_schedule for share;
 if reg.state<>'active' or reg.capture_only or (public.svc_fee_schedule_registrations_v2(false)->p_schedule) is distinct from p_config
    or not ((reg.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(reg) is distinct from 'first_year')
            or (reg.basis = 'first_year' and security.fee_schedule_period_v1(reg) = 'first_year') /* CF-247 s2021 */
            or (security.fee_basis_family_v1(reg.basis) = 'total' and security.fee_schedule_period_v1(reg) = 'course')) /* CF-247 s2238: a whole-course total list */ or coalesce(btrim(security.fee_schedule_period_v1(reg)),'')='' then
   raise exception 'Registration is held, changed or names no printed fee period'; end if;  -- PR-A A5: a per-period list is kept as printed
 select distinct p.* into strict provider from catalogue.providers p join catalogue.provider_registrations r on r.provider_id=p.id
 join ref.countries c on c.id=p.country_id where c.iso_alpha2='AU' and lower(r.registration_scheme)='cricos'
   and upper(btrim(r.registration_code))=upper(btrim(reg.provider_cricos));
 select * into strict artifact from pipeline.evidence_artifacts e where e.id=p_evidence and e.storage_path is not null
   and e.content_hash=p_sha256 and p_sha256 ~ '^[0-9a-f]{64}$' and e.source_url=reg.url
   and (e.entity_id=provider.id or e.metadata->>'provider_id'=provider.id::text
        or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(provider.id,e.source_url)='own'));  -- s1993
 if security.provider_page_host_v1(provider.id,reg.url) is distinct from 'own' then raise exception 'Schedule host is not provider-owned'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 3000 then raise exception 'Empty or invalid schedule'; end if;
 if exists(select from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric) where x.course_cricos is null or x.amount is null
    or not(x.amount>0 and x.amount<'Infinity'::numeric) or (cardinality(reg.codes)>0 and not(x.course_cricos=any(reg.codes)))) then raise exception 'Unusable or outside-scope fee'; end if;
 with codes as (select upper(btrim(x.course_cricos)) code,min(x.amount) amount from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric)
    group by upper(btrim(x.course_cricos)) having count(*)=1),
 bound as (select b.code,b.amount,x.course_id course from codes b cross join lateral security.fee_schedule_bind_v1(provider.id,b.code,null) x  -- s1804
    where x.course_id is not null and x.conflict is null),
 matches as (select b.code,bool_and(coalesce(f.currency_code='AUD' and f.amount>0 and (
    (security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) and f.amount=b.amount)  -- PR-A A5: same period only
    or (security.fee_basis_family_v1(security.fee_schedule_period_v1(reg))='annual' and f.basis in ('total','total_indicative') and y.years>0 and y.years<1 and
       (f.amount=b.amount or abs(f.amount-b.amount*y.years)<=1))
    -- v7.2 close (COORD addition iii): an annual admitted fee and a per-period list fee agree through the registration's periods_per_year (the check only;
    -- fees stay as printed)
    or (security.fee_basis_family_v1(f.basis)='annual' and security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) is distinct from 'annual'
        and coalesce(reg.periods_per_year,0)>0 and abs(f.amount-b.amount*reg.periods_per_year)<=1)),false)) agreed
    from bound b join catalogue.courses c on c.id=b.course
    cross join lateral (select case lower(c.duration_unit) when 'weeks' then c.duration_value/52.0 when 'months' then c.duration_value/12.0
       when 'semesters' then c.duration_value/2.0 when 'years' then c.duration_value end years) y
    join catalogue.course_fees f on f.course_id=b.course and f.fee_type='provider_current_tuition' and f.fee_year=reg.fee_year
       and f.audience='international' and coalesce(f.status,'active')='active' group by b.code)
 select jsonb_build_object('rows',jsonb_array_length(p_rows),'bound',(select count(*) from bound),'compared',count(*),
    'agreed',count(*) filter(where agreed),'agreement',(count(*) filter(where agreed))::numeric/nullif(count(*),0),'minimum',threshold)
 into preview from matches;
 -- CF-247 s2012: a scoped registration with nothing comparable may inherit the identical document's qualification (fail closed)
 if (preview->>'compared')::int=0 then v_parent:=security.fee_schedule_scoped_inherit_v1(p_schedule,provider.id,artifact.id,p_sha256,p_rows,preview); end if;
 -- s1804 (COORD-20261208-429): a schedule-only university (no same-year fee to compare) is registered on its bound rows, read from the retained bytes
 if (preview->>'compared')::int=0 and security.pipeline_num_v1('mapping.schedule_only_on',1)>=1
    and coalesce((preview->>'bound')::int,0)>=security.schedule_only_min_rows_v1(provider.id) /* CF-247 s2068 */
    and coalesce((preview->>'bound')::numeric,0)/greatest((preview->>'rows')::numeric,1)>=security.pipeline_num_v1('mapping.schedule_only_min_share',0.3) then
   v_route:='schedule_only_bound_rows';
 elsif v_parent is not null then
   v_route:='scoped_inherited_qualification';  -- CF-247 s2012
 elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then
   return jsonb_build_object('registered',false,'reason','insufficient same-year fee agreement','preview',preview); end if;
 perform pg_advisory_xact_lock(hashtextextended(provider.id::text||':'||reg.url,0));

 begin
   select s.* into strict src from pipeline.sources s where s.source_type='provider_fee_schedule' and s.provider_id=provider.id and s.url=reg.url for update;
 exception when no_data_found then
   select distinct s.system_id into strict system_id from pipeline.sources s where s.source_type='provider_fee_schedule' and s.metadata->>'decision'='Decision 162' and s.system_id is not null;
   insert into pipeline.sources(source_type,system_id,provider_id,country_id,url,label,trust_rank,status,metadata)
   values('provider_fee_schedule',system_id,provider.id,provider.country_id,reg.url,reg.label,95,'active',jsonb_build_object(
     'provider_cricos',reg.provider_cricos,'schedule_key',reg.schedule_key,'scope_codes',reg.codes,'decision','Decision 162',
     'facts',jsonb_build_array('international_fee'),'course_identity','exact CRICOS course code within the provider'))
   returning * into src;
 end;
 if src.status<>'active' then raise exception 'Recorded source is held'; end if;
 begin
   select q.* into strict qual from pipeline.course_fact_source_qualifications q where q.source_id=src.id for update;
   if qual.qualification_status<>'qualified' or not('international_fee'=any(qual.admitted_domains)) or qual.provider_cricos is distinct from reg.provider_cricos then
     raise exception 'Existing source qualification requires review'; end if;
   -- s1842 (COORD-20261208-455): the preview just computed is kept on the existing qualification, so the fee schedule route can read it
   update pipeline.course_fact_source_qualifications q
      set metadata = (coalesce(q.metadata, '{}'::jsonb) - 'inherited_from') || case when v_parent is not null then jsonb_build_object('inherited_from', v_parent) else '{}'::jsonb end  -- CF-247 s2012
                     || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,
                     'evidence_id', artifact.id, 'sha256', p_sha256, 'preview_written_at', now())
    where q.id = qual.id;
   insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_preview_refresh','pipeline.sources:'||src.id,
     jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview,'route',v_route,
       'before',jsonb_build_object('preview',qual.metadata->'preview','route',qual.metadata->'route')));
   return jsonb_build_object('registered',true,'existing',true,'source_id',src.id,'qualification_id',qual.id,'preview',preview,'preview_written',true);
 exception when no_data_found then
   insert into pipeline.course_fact_source_qualifications(country_id,source_id,source_key,authority_name,source_class,provider_cricos,
     mapping_strategy,evidence_strategy,qualification_status,admitted_domains,notes,metadata)
   values(provider.country_id,src.id,'fee_schedule_'||src.id,provider.canonical_name,'provider_first_party',reg.provider_cricos,
     'Exact CRICOS course code within the provider','Retained schedule bytes and same-year basis-aware fee preview','qualified',
     array['international_fee'],'Decision 162, C77 basis-aware registration',jsonb_build_object('gate','Decision-162-fee-schedule','identity_authority',false,
     'apply_admitted',true,'search_admitted',false,'scope_codes',reg.codes,'schedule_key',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'preview',preview,'route',v_route))
   returning * into qual;
 end;
 insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_source_register','pipeline.sources:'||src.id,
   jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview));
 return jsonb_build_object('registered',true,'existing',false,'source_id',src.id,'qualification_id',qual.id,'preview',preview);
end $function$;

do $t$
declare
  v_ev uuid := '1be6f057-9623-4071-b677-a900d5995483'; u uuid; v_sha text; v_url text; v_txt text; v_reg jsonb; v_key text; v_rows jsonb; v_all jsonb; v_code text; v_src jsonb; v_app jsonb; v_in jsonb; v_ctx text; v_dig text;
  v_hdr text := '2027 Estimated Fees'; v_h text := 'Course 2026 Fees 2027 Fees'; n int; m int; b int := 0; k int; x jsonb; r record; q record; v_ref text; v_bad int := 0; v_held jsonb; v_t timestamptz; v_ms int; v_val jsonb; v_ex text; v_other uuid; v_paths text; v_say text := ''; v_or jsonb; v_nr jsonb; v_of jsonb; v_nf jsonb; v_os jsonb; v_ns jsonb; o_two jsonb;
begin
  select e.content_hash, e.source_url, pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_sha, v_url, u from pipeline.evidence_artifacts e where e.id = v_ev;
  select z.output->>'text' into v_txt from pipeline.reader_job_results z where z.evidence_id = v_ev and z.route = 'page_text_v1' and z.status = 'ok' and z.evidence_sha256 = v_sha order by z.recorded_at desc limit 1;
  -- (1)
  v_t := clock_timestamp();
  if public.svc_fee_schedule_registrations_v2(true) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true)
     or public.svc_fee_schedule_registrations_v2(false) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(false) then raise exception 's2342 (1): a list held today reads differently'; end if;
  for r in select distinct s.provider_cricos, pr.provider_id from pipeline.fee_schedule_registrations s join catalogue.provider_registrations pr on lower(pr.registration_scheme) = 'cricos' and pr.registration_code = s.provider_cricos and pr.status = 'active' where s.state = 'active' loop
    select coalesce(jsonb_agg(jsonb_build_object('course_cricos', y.code, 'title', y.t, 'amount', 30000 + y.o)), '[]'::jsonb) into x from (
      select z.*, row_number() over () o from (select c.course_code code, c.canonical_title t from catalogue.courses c where c.provider_id = r.provider_id and c.lifecycle_status = 'active' order by c.id limit 12) z
      union all select '', z.t, 100 + row_number() over () from (select c.canonical_title t from catalogue.courses c where c.provider_id = r.provider_id and c.lifecycle_status = 'active' order by c.id desc limit 12) z
      union all select 'ZZ99', 'No such course at all', 900 union all select '999999Z', 'No such course', 901) y;
    if public.svc_fee_schedule_preview(r.provider_cricos, 2027, x) is distinct from security.t2342_old_svc_fee_schedule_preview(r.provider_cricos, 2027, x) then raise exception 's2342 (1): the preview differs for %', r.provider_cricos; end if;
    for q in select y->>'course_cricos' c, y->>'title' t from jsonb_array_elements(x) y loop
      if (select jsonb_agg(to_jsonb(z)) from security.fee_schedule_bind_v1(r.provider_id, q.c, q.t) z) is distinct from (select jsonb_agg(to_jsonb(z)) from security.t2342_old_fee_schedule_bind_v1(r.provider_id, q.c, q.t) z) then
        raise exception 's2342 (1): % "%" binds differently', q.c, q.t; end if;
      b := b + 1;
    end loop;
  end loop;
  v_ms := round(1000 * extract(epoch from clock_timestamp() - v_t));
  -- (1) the writer: on lists already written, up to ten fees each are taken back (in this transaction) and written again from their own receipts' rows, by today's route and by the new one
  for r in select z.* from (select f.schedule_key, f.provider_cricos, f.fee_year, qq.metadata->>'evidence_id' ev, qq.metadata->>'sha256' sha, s.provider_id pid,
                   (select jsonb_agg(y) from (select e.detail->>'course_id' course, e.target fee, e.detail->>'quote' quote, e.detail->'after'->>'amount' amount, e.detail->>'year_context' ctx, c.course_code code, c.canonical_title t
                       from pipeline.admin_control_events e join catalogue.course_fees cf on cf.id::text = e.target and cf.status = 'active' join catalogue.courses c on c.id = cf.course_id
                      where e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'schedule' = f.schedule_key and e.detail->'evidence'->>'id' = qq.metadata->>'evidence_id' order by e.id limit 10) y) rec
              from pipeline.fee_schedule_registrations f join pipeline.sources s on s.source_type = 'provider_fee_schedule' and s.url = f.url join pipeline.course_fact_source_qualifications qq on qq.source_id = s.id and qq.metadata->>'schedule_key' = f.schedule_key
             where f.state = 'active' and not f.capture_only and f.row_code = 'registry' and f.audience_companion is null and not f.authorised_scope_required) z where z.rec is not null order by z.schedule_key limit 3 loop
    select jsonb_agg(jsonb_build_object('course_cricos', y->>'code', 'title', y->>'t', 'amount', (y->>'amount')::numeric, 'quote', y->>'quote', 'rules_digest', security.fee_schedule_rules_digest_v1(r.pid))) into x from jsonb_array_elements(r.rec) y;
    update catalogue.course_fees f set status = 'inactive' where f.id::text in (select y->>'fee' from jsonb_array_elements(r.rec) y);
    begin
      v_or := security.t2342_old_svc_fee_schedule_apply_verified_v1(r.provider_cricos, r.fee_year, r.schedule_key, r.ev::uuid, r.sha, r.rec->0->>'ctx', x);
      select jsonb_agg(jsonb_build_array(f.course_id, f.amount, f.currency_code, f.basis, f.fee_year, f.audience, f.fee_type, f.status, f.source_id, f.evidence_id, f.notes) order by f.course_id) into v_of from catalogue.course_fees f where f.id::text in (select e.target from pipeline.admin_control_events e where e.id in (select y::bigint from jsonb_array_elements_text(v_or->'receipts') y));
      v_os := security.t2342_old_fee_schedule_source_register_v1(r.schedule_key, public.svc_fee_schedule_registrations_v2(false)->r.schedule_key, r.ev::uuid, r.sha, x);
      raise exception 'back' using errcode = 'P2342';
    exception when sqlstate 'P2342' then null; end;
    begin
      v_nr := public.svc_fee_schedule_apply_verified_v1(r.provider_cricos, r.fee_year, r.schedule_key, r.ev::uuid, r.sha, r.rec->0->>'ctx', x);
      select jsonb_agg(jsonb_build_array(f.course_id, f.amount, f.currency_code, f.basis, f.fee_year, f.audience, f.fee_type, f.status, f.source_id, f.evidence_id, f.notes) order by f.course_id) into v_nf from catalogue.course_fees f where f.id::text in (select e.target from pipeline.admin_control_events e where e.id in (select y::bigint from jsonb_array_elements_text(v_nr->'receipts') y));
      v_ns := security.fee_schedule_source_register_v1(r.schedule_key, public.svc_fee_schedule_registrations_v2(false)->r.schedule_key, r.ev::uuid, r.sha, x);
      raise exception 'back' using errcode = 'P2342';
    exception when sqlstate 'P2342' then null; end;
    if v_of is distinct from v_nf or v_or->'native_result' is distinct from v_nr->'native_result' or v_or->>'reason' is distinct from v_nr->>'reason' or v_os is distinct from v_ns then
      raise exception 's2342 (1): the list % is written differently: % % and % %', r.schedule_key, left(v_or::text, 500), left(v_of::text, 300), left(v_nr::text, 500), left(v_nf::text, 300); end if;
    v_say := v_say || format(' %s %s of %s%s;', r.schedule_key, coalesce(jsonb_array_length(v_nf), 0), jsonb_array_length(x), coalesce(' ' || (v_nr->>'reason'), ''));
  end loop;
  if v_say !~ ' [1-9][0-9]* of ' then raise exception 's2342 (1): no list was written again:%', v_say; end if;
  -- (2)
  begin perform security.fee_schedule_register_v1(u, v_url, 2027, 'annual', 'year', 's2342 rolled-back proof', 's2342 rolled-back proof', 'active', 'html'); v_ref := null; exception when check_violation then v_ref := sqlerrm; end;
  if v_ref is null then raise exception 's2342 (2): a code of another register passed before the paste'; end if;
  alter table pipeline.fee_schedule_registrations drop constraint fee_schedule_registrations_provider_cricos_check, add constraint fee_schedule_registrations_provider_cricos_check check (case when provider_register = 'cricos' then provider_cricos ~ '^[0-9]{5}[A-Z]$' else provider_cricos ~ '^[0-9A-Z]{2,40}$' end);
  v_reg := security.fee_schedule_register_v1(u, v_url, 2027, 'annual', 'year', 's2342 rolled-back proof', 's2342 rolled-back proof', 'active', 'html'); v_key := v_reg->>'schedule_key';
  if v_reg->>'registered' is distinct from 'true' then raise exception 's2342 (2): %', v_reg; end if;
  select s.provider_cricos into v_code from pipeline.fee_schedule_registrations s where s.schedule_key = v_key and s.provider_register = any (security.provider_register_schemes_v1(u));
  begin perform security.fee_schedule_registration_rows_by_title_set_v1(v_key, true, 's2342 rolled-back proof'); v_ref := null; exception when others then v_ref := sqlerrm; end;
  if v_ref is null or v_ref not like '%own column first%' then raise exception 's2342 (2): by name without the year''s column: %', v_ref; end if;
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, v_hdr, 's2342 rolled-back proof: header');
  perform security.fee_schedule_registration_rows_by_title_set_v1(v_key, true, 's2342 rolled-back proof: rows by name');
  x := public.svc_fee_schedule_registrations_v2(true)->v_key;
  if x->>'rowsByTitle' is distinct from 'true' or x->>'country' is distinct from (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = u)
     or x->>'currency' is distinct from (select c.default_currency_code from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = u) or x->>'register' is null then raise exception 's2342 (2): read back %', x; end if;
  v_paths := 'layer2/' || (x->>'country') || '/fee-schedules/' || v_code || '/2027/' || v_sha || '.html';
  if (public.svc_fee_schedule_capture_v1(v_code, 2027, v_paths, v_url, v_sha, v_key, 1, 'text/html')->>'evidence_id')::uuid is distinct from v_ev then raise exception 's2342 (2): the stored copy of the same bytes is not reused'; end if;
  if (public.svc_fee_schedule_registrations_v2(true) - v_key) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true) - v_key then raise exception 's2342 (2): another list reads differently'; end if;
  -- (3) every printed line that ends in amounts, the name in front, the last amount of the line's second half's first cell: what a reader hands on, right or wrong
  perform security.reader_rule_set_v1('provider', u, 'all', 'identity_title_ignore_patterns', '["\\s*\\(Level [0-9]+\\)\\s*$", "\\s+\\((B|M)[A-Z][A-Za-z]*\\)\\s*$"]'::jsonb, 's2342 rolled-back proof');
  v_dig := security.fee_schedule_rules_digest_v1(u); v_ctx := 'International Tuition Fees and Costs' || E'\n' || 'Qualification 2026 Estimated Fees 2027 Estimated Fees';
  select jsonb_agg(jsonb_build_object('title', z.m[1], 'amount', translate(z.a[case when cardinality(z.a) >= 3 then 3 else cardinality(z.a) end], '$,', '')::numeric, 'quote', z.l, 'rules_digest', v_dig, 'course_cricos', '') order by z.o) into v_all
    from (select y.*, regexp_split_to_array(btrim(y.m[2]), ' ') a from (select l.x l, l.o o, regexp_match(l.x, '^([^$]+?)((?: [$][0-9,]+)+)$') m from regexp_split_to_table(v_txt, E'\n') with ordinality l(x, o)) y where y.m is not null) z;
  select jsonb_agg(y) into v_rows from jsonb_array_elements(v_all) y where security.fee_schedule_title_row_check_v1(v_txt, v_hdr, 2027, y->>'title', (y->>'amount')::numeric, y->>'quote') is null and (select f.course_id from security.fee_schedule_bind_v1(u, '', y->>'title') f) is not null;
  n := coalesce(jsonb_array_length(v_rows), 0); if n < 5 then raise exception 's2342 (3): only % of % rows are proved and named', n, jsonb_array_length(v_all); end if;
  v_src := security.fee_schedule_source_register_v1(v_key, public.svc_fee_schedule_registrations_v2(false)->v_key, v_ev, v_sha, v_rows);
  if v_src->>'registered' is distinct from 'true' then raise exception 's2342 (3): not qualified: % rows %', v_src, left(v_rows::text, 1500); end if;
  -- (4) before the write
  select y into x from jsonb_array_elements(v_rows) y where y->>'title' like 'Bachelor of%' limit 1;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(x || jsonb_build_object('amount', translate((regexp_match(x->>'quote', '[$][0-9,]+'))[1], '$,', '')::numeric)));
  if v_app->'title_held'->0->>'reason' is distinct from 'AMOUNT_NOT_IN_YEAR_COLUMN' then raise exception 's2342 (4): last year''s amount: %', left(v_app::text, 500); end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(x || jsonb_build_object('course_cricos', 'ZZ99')));
  if v_app->>'reason' is distinct from 'TITLE_LIST_FORM_NOT_BUILT' then raise exception 's2342 (4): a code on a list of names: %', left(v_app::text, 500); end if;
  -- a name the list prints on two rows, only one of them handed on
  select y into o_two from jsonb_array_elements(v_all) y where security.fee_schedule_title_row_check_v1(v_txt, v_hdr, 2027, y->>'title', (y->>'amount')::numeric, y->>'quote') is null
     and (select count(*) from jsonb_array_elements(v_all) w where w->>'title' = y->>'title') > 1 limit 1;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(o_two));
  if v_app->'title_held'->0->>'reason' is distinct from 'NAME_ON_TWO_ROWS' then raise exception 's2342 (4): a name on two rows: % for %', left(v_app::text, 500), o_two; end if;
  -- a list that prints no amount with a comma: its names cannot be counted, so no row of it is taken
  update pipeline.reader_job_results z set output = z.output || jsonb_build_object('text', v_hdr || E'\n' || 'Bachelor of Applied Computing $44006') where z.evidence_id = v_ev and z.route = 'page_text_v1' and z.status = 'ok';
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(jsonb_build_object('title', 'Bachelor of Applied Computing', 'amount', 44006, 'quote', 'Bachelor of Applied Computing $44006', 'rules_digest', v_dig, 'course_cricos', '')));
  if security.fee_schedule_title_row_check_v1(v_hdr || E'\nBachelor of Applied Computing $44006', v_hdr, 2027, 'Bachelor of Applied Computing', 44006, 'Bachelor of Applied Computing $44006') is not null
     or v_app->>'reason' is distinct from 'TITLE_ROWS_ALL_HELD' or v_app->'title_held'->0->>'reason' is distinct from 'NAME_ON_TWO_ROWS' then raise exception 's2342 (4): a list whose names cannot be counted: %', left(v_app::text, 500); end if;
  update pipeline.reader_job_results z set output = z.output || jsonb_build_object('text', v_txt) where z.evidence_id = v_ev and z.route = 'page_text_v1' and z.status = 'ok';
  for q in select * from (values
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', null),
      ('Course One', 44006, 'Course One | $ 41,910 | $ 44,006', v_h || E'\nCourse Two $1,910 $4,006\n\nCourse One  $41,910 $44,006', null),
      ('Course One', 41910, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', 'AMOUNT_NOT_IN_YEAR_COLUMN'),
      ('Course One', 44342, 'Course One $32,400 - $42,230 $34,020 - $44,342', v_h || E'\nCourse One $32,400 - $42,230 $34,020 - $44,342', 'WORDS_BESIDE_THE_AMOUNTS'),
      ('Course One', 44006, 'Course One all subjects $41,910 $44,006', v_h || E'\nCourse One all subjects $41,910 $44,006', 'WORDS_BESIDE_THE_AMOUNTS'),
      ('Course One', 44006, 'Course One $44,006', v_h || E'\nCourse One $44,006', 'CELLS_DO_NOT_MATCH_HEADING'),
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006\nHome students\nCourse One $41,910 $44,006', 'ROW_NOT_ONE_PRINTED_LINE'),
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse Two $41,910 $44,006\nHome students\nCourse One $41,910 $44,006', 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course One $41,910 $44,006\n' || v_h, 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course 2026 Fees 2027 Fees 2027 Fees\nCourse One $41,910 $44,006', 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course 2027 Total 2027 Fees\nCourse One $41,910 $44,006', 'YEAR_COLUMN_NOT_ONE'),
      ('One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', 'NAME_NOT_AT_ROW_START'),
      ('Course One', 44006, 'Course One $41,910 $44,006', '', 'LIST_TEXT_NOT_READ')) w(t, a, qt, txt, want) loop
    v_ref := security.fee_schedule_title_row_check_v1(q.txt, '2027 Fees', 2027, q.t, q.a, q.qt); k := coalesce(k, 0) + 1;
    if v_ref is distinct from q.want then raise exception 's2342 (4): case % gives % and not %', k, v_ref, q.want; end if;
  end loop;
  if security.fee_schedule_title_row_check_v1(v_h || E'\nCourse One $41,910 $44,006', 'Fees', 2027, 'Course One', 44006, 'Course One $41,910 $44,006') is distinct from 'YEAR_COLUMN_NOT_NAMED' then raise exception 's2342 (4): a column with no year'; end if;
  -- (3) the write: every row, the unproved ones too
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, v_all);
  n := coalesce((v_app->>'applied')::int, 0); if n < 1 then raise exception 's2342 (3): nothing written: % rows %', left(v_app::text, 1800), left(v_rows::text, 900); end if;
  select jsonb_object_agg(z.w, z.c) into v_held from (select h->>'reason' w, count(*) c from jsonb_array_elements(v_app->'title_held') h group by 1) z;
  select count(*), min(c.canonical_title || ' ' || f.amount || ' ' || f.currency_code || ' ' || f.fee_year || ' ' || f.basis) into m, v_ex from pipeline.admin_control_events e join catalogue.course_fees f on f.id::text = e.target join catalogue.courses c on c.id = f.course_id and c.provider_id = u
    join jsonb_array_elements(v_all) y on y->>'quote' = e.detail->>'quote'
   where e.id in (select y2::bigint from jsonb_array_elements_text(v_app->'receipts') y2) and f.status = 'active' and f.fee_year = 2027 and f.evidence_id = v_ev and f.amount = (y->>'amount')::numeric
     and f.currency_code = (select c2.default_currency_code from catalogue.providers p join ref.countries c2 on c2.id = p.country_id where p.id = u)
     and (select z.course_id from security.fee_schedule_bind_v1(u, '', y->>'title') z) = f.course_id
     and security.fee_schedule_title_row_check_v1(v_txt, v_hdr, 2027, y->>'title', f.amount, y->>'quote') is null;
  if m <> n then raise exception 's2342 (3): % of % receipts stand on their own printed row', m, n; end if;
  select jsonb_agg(security.pilot_write_validate_v1(y::bigint)) into v_val from (select y from jsonb_array_elements_text(v_app->'receipts') y limit 3) z;
  select x2.id into v_other from catalogue.courses x2 where x2.provider_id <> u and x2.lifecycle_status = 'active' limit 1;
  begin
    perform public.svc_coursefacts_apply_record((v_app->'native_result'->>'source_id')::uuid, v_ev, v_code, 'T:x', 's2342:x', v_url, v_sha, jsonb_build_object('fee_amount', 1000, 'fee_year', 2027, 'fee_basis', 'annual', 'currency_code', 'XXX', 'audience', 'international', 'identity_match', true, 'bound_course_id', v_other), false); v_ref := null;
  exception when others then v_ref := sqlerrm; end;
  if v_ref is null or v_ref not like '%course register code not resolved%' then raise exception 's2342 (4): a course of another university: %', v_ref; end if;
  if public.svc_fee_schedule_registrations_v2(true) - v_key is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true) - v_key then raise exception 's2342: another registered list reads differently'; end if;
  raise exception 'CF-DBTEST-PASSED s2342: every list held today reads as before, % bindings and every preview equal side by side (% ms); lists written again by both routes, the same fees:% another register refused before the paste, registered after it; % printed rows, held %, not of one course or already this year the rest; written % (for example %), qualified by % (compared %, agreed %); validated %; writer: %',
    b, v_ms, v_say, jsonb_array_length(v_all), v_held, n, v_ex, v_src->'preview'->>'bound', v_src->'preview'->>'compared', v_src->'preview'->>'agreed', left(v_val::text, 900), left((v_app->'native_result')::text, 700);
end $t$;
