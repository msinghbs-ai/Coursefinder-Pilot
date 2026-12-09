-- CF-247 v7.2 PR-A item A5 (9 Dec 2026, PR-A fees build for COORD; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT).
-- Fees are kept as printed. A fee printed per semester, per session, per trimester, per term or for the whole course is stored with its own
-- period as its basis (catalogue.course_fees.basis, for example 'semester') and its printed amount, never converted to a year (the 8 Dec rules
-- forbid converting a fee period; decisions D78 and C44 are superseded). An annual fee is stored as before.
-- The Website API v2 shape does not change: api.website_v2_fee_basis already reads such a basis as per_session or course_total, and
-- api.website_v2_annual gives no annual figure for a per-session fee, so a v2 reader is never shown a converted amount (platform items G5, P4).
-- What changes:
--   1. security.fee_annualise_v1: a fee per study period is returned as printed with its period as basis (the per_period_x_periods conversion
--      is retired); no list of period words is written here.
--   2. Fee schedules (pipeline.fee_schedule_registrations): a registration whose fee_period is not 'year' is registered and applied with that
--      period. security.fee_schedule_source_register_v1 no longer refuses it for lacking periods_per_year and compares it only with same-period
--      fees (a list with no same-period fee to compare goes by the existing schedule-only route); public.svc_fee_schedule_apply writes the
--      printed period as the basis; public.svc_fee_schedule_apply_verified_v1 checks the printed amount itself (no division by periods_per_year).
--      periods_per_year is no longer read by the apply path (the column stays).
--   3. A9 chain: both apply functions choose the fee source by the provider (its own CRICOS registration) and the registration's own address,
--      so a provider with two lists (undergraduate and postgraduate) is applied list by list; before, the source was chosen by the CRICOS code
--      in its metadata alone. The registration is compared with public.svc_fee_schedule_registrations_v2 (what fee-schedule-etl now reads).
--   4. D74 fee proof: security.d74_fee_proofs_v2 also returns the period the reader gave. A period of the annual family is proved by the reader
--      rule fees.basis_patterns as before; any other period must be in fees.allowed_periods and proved by its own wording in the new reader
--      rule fees.period_patterns ("period=pattern" rows; a missing rule row means no proof, FEE_BASIS_UNPROVED). The level band check reads
--      pipeline settings d74.fee_level.<level>.<period>.min and .max for a non-annual period (missing: FEE_LEVEL_BAND_MISSING). The fee batch
--      writes the row with its own period and records it in the receipt and the disposition. security.d74_fee_proofs_v1 keeps its shape and
--      reads v2.
-- Guards: each live body is md5-checked first (d74_fee_proofs_v1 as left by 20261214011100); each edit point must be found exactly once.
-- G1: no new job. G2: no operational value in code (band limits are settings, wording is reader rule rows). G3: no consumer object is changed.
-- No spend. No catalogue value: no university, address, code, word list, pattern, amount, date or period phrase. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 18:45 AEDT): security.fee_annualise_v1(numeric,text,numeric,numeric) 7a8d3b46f4d84b496f7fb339a40e98b3;
--   security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb) 4b82be7648d220a4cd6c06a98bc2a618;
--   public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb) 9e5166d4d84b13a8d701c5fb31217445;
--   public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb) 3320ad5534aa133608e3e425e11c0226;
--   security.d74_fee_proofs_v1(uuid,uuid,integer) 48df816a88b761f85f0ff528b9e5f302 (before 20261214011100);
--   security.d74_fee_level_reason_v1(uuid,numeric) 6f596c079a14e1586b21f3e312fbe9b9 (unchanged; v2 beside it);
--   security.d74_fee_batch_v1(uuid,uuid,integer,integer) 7f7603a87de17cf89409b4388c1c1487.
-- Replaces: security.fee_annualise_v1 (per-period fees kept as printed); security.fee_schedule_source_register_v1, public.svc_fee_schedule_apply,
--   public.svc_fee_schedule_apply_verified_v1 (printed period; source by provider and address); security.d74_fee_proofs_v1 (reads v2);
--   security.d74_fee_batch_v1 (writes the printed period)
-- Retires: the per_period_x_periods conversion of security.fee_annualise_v1 and the periods_per_year division in
--   public.svc_fee_schedule_apply_verified_v1 (decisions D78 and C44, superseded 8 Dec 2026)
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
declare
  a4_old constant text := 'security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,f.quote,f.source_url,f.printed)';
  a4_new constant text := 'security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed)';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_annualise_v1(numeric,text,numeric,numeric)'::regprocedure) <> '7a8d3b46f4d84b496f7fb339a40e98b3' then
    raise exception 'A5: security.fee_annualise_v1 is not the expected live body'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) <> '4b82be7648d220a4cd6c06a98bc2a618' then
    raise exception 'A5: security.fee_schedule_source_register_v1 is not the expected live body'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure) <> '9e5166d4d84b13a8d701c5fb31217445' then
    raise exception 'A5: public.svc_fee_schedule_apply is not the expected live body'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) <> '3320ad5534aa133608e3e425e11c0226' then
    raise exception 'A5: public.svc_fee_schedule_apply_verified_v1 is not the expected live body'; end if;
  if (select md5(replace(prosrc, a4_new, a4_old)) from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure) <> '48df816a88b761f85f0ff528b9e5f302'
     or position(a4_new in (select prosrc from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 'A5: security.d74_fee_proofs_v1 is not the body left by 20261214011100 (A4)'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> '7f7603a87de17cf89409b4388c1c1487' then
    raise exception 'A5: security.d74_fee_batch_v1 is not the expected live body'; end if;
end
$do$;

-- ---------------------------------------------------------------------------------------------------------------------------------------------
-- 1. A fee per study period is kept as printed
create or replace function security.fee_annualise_v1(p_amount numeric, p_period text, p_periods_per_year numeric, p_course_years numeric)
 returns jsonb
 language plpgsql
 immutable
 set search_path to ''
as $function$
-- s1567 (C26); PR-A A5 (9 Dec 2026): a fee is never converted to another period (D78 and C44 superseded 8 Dec). A fee per study period is kept
-- as printed, with its own period as its basis; p_periods_per_year is no longer read. An annual or first-year amount keeps its annual basis
-- (s1829), a whole-course amount is 'total'.
declare v_period text := lower(btrim(coalesce(p_period, '')));
begin
  if p_amount is null or p_amount <= 0 then return jsonb_build_object('amount', null, 'basis', null, 'held', 'no_amount'); end if;
  if v_period in ('year', 'annual', 'first_year') then
    return jsonb_build_object('amount', p_amount, 'basis', case when v_period = 'first_year' then 'indicative_annual' else 'annual' end, 'rule', 'annual');
  elsif v_period in ('total', 'course') then
    return jsonb_build_object('amount', p_amount, 'basis', 'total', 'rule', 'whole_course');
  elsif v_period ~ '^[a-z][a-z_]{1,39}$' then
    return jsonb_build_object('amount', p_amount, 'basis', v_period, 'rule', 'as_printed');
  end if;
  return jsonb_build_object('amount', null, 'basis', null, 'held', 'fee_period_unknown');
end $function$;

-- the family a basis belongs to: annual, total, or its own period
create or replace function security.fee_basis_family_v1(p_basis text)
 returns text
 language sql
 immutable
 set search_path to ''
as $function$
  -- PR-A A5: the annual family is the bases security.fee_annualise_v1 writes for a year (and the legacy annual wording); total for a whole course;
  -- any other basis is its own period
  select case when lower(btrim(coalesce(p_basis, ''))) in ('annual', 'year', 'per_year', 'indicative_annual', 'first_year',
                                                            'current indicative annual international tuition') then 'annual'
              when lower(btrim(coalesce(p_basis, ''))) in ('total', 'course', 'total_indicative') then 'total'
              else nullif(lower(btrim(coalesce(p_basis, ''))), '') end
$function$;
comment on function security.fee_basis_family_v1(text) is
  'CF-247 PR-A A5: annual, total or the printed period itself; used to compare a fee only with fees of its own period (never converted).';

-- ---------------------------------------------------------------------------------------------------------------------------------------------
-- 2. The new reader rule key: the wording that proves a printed fee period (rows set per university or globally; none is written here)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'period_patterns', 'Fee period wording',
   'Each entry is period=pattern (a regular expression fragment, case ignored; [[:space:]]+ for a space). A fee the reader gives with a period '
   || 'outside the annual family (for example semester, session, trimester, term or total) is proved only when its quote or period quote matches '
   || 'a pattern of that period; it is then stored with that period, as printed, never converted. With no entry for the period the row is held '
   || 'FEE_BASIS_UNPROVED. The period must also be in Fee periods accepted.',
   'text_list', null, 0, 'pairs', 'security.d74_fee_proofs_v2, security.d74_fee_period_proved_v1', true, 17, 'CF-247 PR-A A5')
on conflict do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'fees', 'period_patterns', '[]'::jsonb, 'CF-247 PR-A A5 seed: no period wording globally until a rule row is set', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'fees' and r.rule_key = 'period_patterns' and r.state = 'active');

create or replace function security.d74_fee_period_proved_v1(p_provider uuid, p_period text, p_quote text, p_period_quote text)
 returns boolean
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- PR-A A5: true when an entry "period=pattern" of the reader rule fees.period_patterns for this period matches the fee's quote or period quote.
-- A pattern that does not compile proves nothing.
declare x text; v_period text := lower(btrim(coalesce(p_period, ''))); v_text text := coalesce(p_quote, '') || ' ' || coalesce(p_period_quote, '');
begin
  if v_period = '' then return false; end if;
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
  loop
    if strpos(x, '=') < 2 or lower(btrim(left(x, strpos(x, '=') - 1))) <> v_period or btrim(substr(x, strpos(x, '=') + 1)) = '' then continue; end if;
    begin
      if v_text ~* ('\m(' || substr(x, strpos(x, '=') + 1) || ')\M') then return true; end if;
    exception when invalid_regular_expression then
      continue;
    end;
  end loop;
  return false;
end $function$;
revoke all on function security.d74_fee_period_proved_v1(uuid,text,text,text) from public, anon, authenticated, service_role;

-- the level band for a fee of its own period: the annual settings for the annual family, else d74.fee_level.<level>.<period>.min and .max
create or replace function security.d74_fee_level_reason_v2(p_course uuid, p_amount numeric, p_period text)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  select case when coalesce(security.fee_basis_family_v1(p_period), 'annual') = 'annual' then security.d74_fee_level_reason_v1(p_course, p_amount)
    else coalesce((
      select case
        when b.floor is null or b.ceiling is null or b.floor > b.ceiling then 'FEE_LEVEL_BAND_MISSING'
        when p_amount not between b.floor and b.ceiling then 'FEE_OUTSIDE_LEVEL_BAND'
        else 'OK' end
      from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id
      cross join lateral (
        select security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(p_period) || '.min', null) floor,
               security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(p_period) || '.max', null) ceiling
      ) b
      where c.id = p_course), 'FEE_LEVEL_BAND_MISSING') end
$function$;
revoke all on function security.d74_fee_level_reason_v2(uuid,numeric,text) from public, anon, authenticated, service_role;
comment on function security.d74_fee_level_reason_v2(uuid,numeric,text) is
  'CF-247 PR-A A5: the level band for a fee of its own printed period (annual settings for the annual family; d74.fee_level.<level>.<period>.min/.max otherwise; missing: FEE_LEVEL_BAND_MISSING). No amount is converted.';

-- ---------------------------------------------------------------------------------------------------------------------------------------------
-- 3. D74 fee proof with the printed period
create or replace function security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed.
  -- PR-A A5: also returns the period the reader gave; a period outside the annual family is proved by fees.period_patterns and banded by its own
  -- settings; a fee is compared only with live fees of its own period family (never converted). PR-A A4: the year proof has the reader job.
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount,
      coalesce(p.output#>>'{fee,period}',p.output->>'fee_period','') fee_period_read,
      p.output#>>'{fee,period_quote}' fee_period_quote
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then 'TARGET_YEAR_UNPROVED'
      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it
      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb)) dx
        where coalesce(f.printed, '') ~* replace(dx, '{year}', p_year::text)) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0); PR-A A5: a live tuition row of another period family (a course total, a semester fee) is a conflict for a
      -- person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.fee_period_read
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read) reason) band
  order by f.evidence_id
$function$;
revoke all on function security.d74_fee_proofs_v2(uuid,uuid,integer) from public, anon, authenticated, service_role;
comment on function security.d74_fee_proofs_v2(uuid,uuid,integer) is
  'CF-247 PR-A A5: the D74 fee proof with the printed period (proved by fees.basis_patterns for the annual family, fees.period_patterns otherwise). v1 returns the same rows without the period.';

create or replace function security.d74_fee_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- PR-A A5: the same proof as security.d74_fee_proofs_v2, without the printed period (kept for the mapping census and sample readers)
  select v.evidence_id, v.row_number, v.course_id, v.amount, v.quote, v.sha256, v.reason from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v
$function$;

-- ---------------------------------------------------------------------------------------------------------------------------------------------
-- 4. Fee schedules: registered and applied with the printed period; the source is the provider's own list at the registration's address
do $do$
declare
  e record; v_def text;
begin
  for e in select * from (values
    -- register: compare with what fee-schedule-etl reads (v2); a per-period list needs only its printed period
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)',
      $o$(public.svc_fee_schedule_registrations_v1()->p_schedule) is distinct from p_config$o$,
      $n$(public.svc_fee_schedule_registrations_v2(false)->p_schedule) is distinct from p_config$n$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)',
      $o$or (reg.fee_period<>'year' and coalesce(reg.periods_per_year,0)<=0) then
   raise exception 'Registration is held, changed or lacks an annual conversion'; end if;$o$,
      $n$or coalesce(btrim(reg.fee_period),'')='' then
   raise exception 'Registration is held, changed or names no printed fee period'; end if;  -- PR-A A5: a per-period list is kept as printed$n$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)',
      $o$(f.basis in ('annual','indicative_annual','current indicative annual international tuition') and f.amount=b.amount)$o$,
      $n$(security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(reg.fee_period) and f.amount=b.amount)  -- PR-A A5: same period only$n$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)',
      $o$or (f.basis in ('total','total_indicative') and y.years>0 and y.years<1 and$o$,
      $n$or (security.fee_basis_family_v1(reg.fee_period)='annual' and f.basis in ('total','total_indicative') and y.years>0 and y.years<1 and$n$),
    -- apply (native writer): the source is the provider's own list at the registration's address; the basis is the printed period
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      $o$declare v_source uuid;$o$,
      $n$declare v_reg pipeline.fee_schedule_registrations; v_basis text; v_source uuid;$n$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      $o$  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=upper(btrim(p_provider_cricos))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));$o$,
      $n$  -- PR-A A5/A9: the registration gives the printed period; the source is the provider's own qualified list at the registration's address
  -- (a provider may register several lists), else, for a request naming no registered address, the provider's single CRICOS-keyed source
  select r.* into v_reg from pipeline.fee_schedule_registrations r where r.schedule_key=p_schedule and r.fee_year=p_fee_year
     and upper(btrim(r.provider_cricos))=upper(btrim(p_provider_cricos));
  v_basis:=case when security.fee_basis_family_v1(coalesce(v_reg.fee_period,'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(v_reg.fee_period) end;
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.status='active' and s.url=coalesce(v_reg.url,p_url)
     and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
       and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if v_source is null then
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=upper(btrim(p_provider_cricos))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  end if;$n$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      $o$'fee_basis','annual'$o$,
      $n$'fee_basis',v_basis$n$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      $o$'fee_key',lower(r.code)||':international:'||p_fee_year||':annual'$o$,
      $n$'fee_key',lower(r.code)||':international:'||p_fee_year||':'||v_basis$n$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      $o$'fee_notes','Decision 162 provider fee schedule '||p_schedule||'; annual fee for one full-time year'$o$,
      $n$'fee_notes','Decision 162 provider fee schedule '||p_schedule||'; '||case when v_basis='annual' then 'annual fee for one full-time year'
          else 'fee per '||v_basis||' as printed (not converted; PR-A A5)' end$n$),
    -- apply (verified route): the same source; the printed amount is checked as it is (no division by periods_per_year)
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
      $o$  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=p_provider_cricos
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));$o$,
      $n$  -- PR-A A9: the provider's own qualified list at the registration's address (a provider may register several lists)
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.url=reg.url
    and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));$n$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
      $o$      case when coalesce(reg.fee_period,'year')='year' then x.amount
        when reg.periods_per_year>0 then x.amount/reg.periods_per_year end printed_amount$o$,
      $n$      x.amount printed_amount  -- PR-A A5: the amount is the printed one (never converted)$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'A5: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
  end loop;
  if position('svc_fee_schedule_registrations_v2(false)' in (select prosrc from pg_proc where oid='security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) = 0
     or position('''fee_basis'',v_basis' in (select prosrc from pg_proc where oid='public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) = 0
     or position('x.amount printed_amount' in (select prosrc from pg_proc where oid='public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) = 0 then
    raise exception 'A5: a fee schedule edit was not applied';
  end if;
end
$do$;

-- ---------------------------------------------------------------------------------------------------------------------------------------------
-- 5. The D74 fee batch writes a fee with its own printed period (live body 7f7603a87de17cf89409b4388c1c1487; changes marked PR-A A5 / A4)
create or replace function security.d74_fee_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  batch uuid;
  selected jsonb;
  requests jsonb;
  written jsonb;
  fenced jsonb;
  source uuid;
  courses uuid[];
  item record;
  writer_row jsonb;
  event_id bigint;
  disposition text;
  expected jsonb;
  sup record; sup_result jsonb:='{}'::jsonb; sup_one jsonb; sup_before jsonb; sup_n integer;  -- s1805
begin
  if not pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='fees'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  with proofs as (
    select p.* from security.d74_fee_proofs_v2(p_provider,p_job,p_year) p  -- PR-A A5: with the printed period
      where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or not exists(select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
        where b.provider_id=p_provider and b.job_id=p_job and b.field='fees' and b.reporting_year=p_year
          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number))
  ), unique_fees as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,count(distinct p.amount) amounts
    from proofs p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id),
    array_agg(distinct p.course_id) filter(where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))
    into selected,courses
  from (select v.evidence_id,v.row_number,v.course_id,v.amount,v.quote,v.sha256,v.period,
    case when u.amounts>1 then 'CONFLICTING_VERIFIED_AMOUNTS'
      when u.chosen is distinct from v.evidence_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') then 'DUPLICATE_VERIFIED_FEE'
      else v.reason end reason
    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')
    order by v.evidence_id limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))) p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_FEE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'fees',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['fees'],null);
    source:=security.coverage_sweep_source(p_provider);
    -- PR-A A5: the fee is written with the period it was printed with (security.fee_annualise_v1 keeps it as printed)
    select jsonb_agg(jsonb_build_object('course_id',p.course_id,'amount',p.amount,'audience','international',
      'fee_type','provider_current_tuition','fee_year',p_year,'period',p.period,'currency_code','AUD',
      'source_id',source,'evidence_id',p.evidence_id,'row_text',p.quote,
      'source_fee_key',upper(c.course_code)||':d74:'||p_year,
      'notes',case when security.fee_basis_family_v1(p.period)='annual' then 'D74 quote-backed annual international fee'
        else 'D74 quote-backed international fee per '||security.fee_basis_family_v1(p.period)||', as printed' end,
      'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
      'course_years',case lower(c.duration_unit) when 'years' then c.duration_value
        when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
        when 'weeks' then c.duration_value/52 end) order by p.evidence_id)
      into requests
    from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
    join catalogue.courses c on c.id=p.course_id
    where p.reason='ROW_VERIFIED' and source is not null and c.course_code is not null
      and not exists(select from catalogue.course_fees f where f.course_id=p.course_id
        and (f.status='active' and f.audience='international' and f.fee_year=p_year
          or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year));
    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;
    -- s1805 (COORD-20261208-426 item 6): a different proven amount supersedes the live row. The new row is admitted under its own key, then the old row is
    -- superseded; if either step does not happen, both roll back (a live value is never removed without its replacement)
    for sup in select p.course_id,p.amount,p.evidence_id,p.quote,p.period,c.course_code,
        case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
          when 'weeks' then c.duration_value/52 end course_years
      from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
      join catalogue.courses c on c.id=p.course_id
      where p.reason='ROW_SUPERSEDES' and source is not null and c.course_code is not null
    loop
      begin
        select coalesce(jsonb_agg(to_jsonb(f) order by f.id),'[]'::jsonb) into sup_before from catalogue.course_fees f
          where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year and f.fee_type='provider_current_tuition';
        sup_one:=security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id',sup.course_id,'amount',sup.amount,'audience','international',
          'fee_type','provider_current_tuition','fee_year',p_year,'period',sup.period,'currency_code','AUD','source_id',source,'evidence_id',sup.evidence_id,
          'row_text',sup.quote,'source_fee_key',upper(sup.course_code)||':d74:'||p_year||':'||left(sup.evidence_id::text,8),
          'notes','D74 quote-backed international fee, as printed (supersedes a different live amount, s1805)',
          'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),'course_years',sup.course_years)),fenced,'d74:'||batch)->'rows'->0;
        if sup_one->>'outcome'='admitted' then
          update catalogue.course_fees f set status='superseded',updated_at=now(),
            notes=left(coalesce(f.notes,'')||' | superseded by D74 fee '||(sup_one->>'fee_id')||' (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
            where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year
              and f.fee_type='provider_current_tuition' and f.id<>(sup_one->>'fee_id')::uuid;
          get diagnostics sup_n=row_count;
          if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise exception 's1805: the live fee was not superseded'; end if;
          insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
            values('fees',p_provider,sup.course_id,batch,array(select (x->>'id')::uuid from jsonb_array_elements(sup_before) x),(sup_one->>'fee_id')::uuid,
                   'new_row',sup_before,sup.evidence_id,sup.quote);
        end if;
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,sup_one||jsonb_build_object('before',sup_before));
      exception when others then
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,jsonb_build_object('outcome','held','reason','supersede_rolled_back','detail',left(sqlerrm,200)));
      end;
    end loop;
    perform security.mdg_governed_end_v1(fenced,'d74_fees');
  end if;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    amount numeric,quote text,sha256 text,reason text,period text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_SUPERSEDES' then  -- s1805
      sup_one:=sup_result->(item.course_id::text);
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when sup_one is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when sup_one->>'outcome'='admitted' then 'ADMITTED'
        when sup_one->>'outcome'='unchanged' then 'FIELD_ALREADY_FILLED'
        when sup_one->>'reason'='supersede_rolled_back' then 'SUPERSEDE_ROLLED_BACK'
        when sup_one->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when sup_one->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when sup_one->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when sup_one->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',sup_one->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',sup_one->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,
            'before',sup_one->'before',
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',nf.amount,'basis',nf.basis,
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e join catalogue.course_fees nf on nf.id=(sup_one->>'fee_id')::uuid
          where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into event_id;
        if event_id is null then disposition:='SUPERSEDE_RECEIPT_MISSING'; end if;
      end if;
    end if;
    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x
        where x->>'course_id'=item.course_id::text;
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when writer_row is null and exists(select from catalogue.course_fees f
          where f.course_id=item.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year)
          then 'FIELD_ALREADY_FILLED'
        when writer_row is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when writer_row->>'outcome'='admitted' then 'ADMITTED'
        when writer_row->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when writer_row->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when writer_row->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        select security.fee_annualise_v1(item.amount,item.period,null,(x->>'course_years')::numeric)  -- PR-A A5: the printed period
          into strict expected from jsonb_array_elements(requests) x where x->>'course_id'=item.course_id::text;
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',writer_row->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',writer_row->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',expected->'amount','basis',expected->'basis',
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
      end if;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code','AUD',
        'basis',coalesce(security.fee_annualise_v1(item.amount,item.period,null,null)->>'basis','annual'),'period',item.period,
        'audience','international','fee_type','provider_current_tuition','status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v2(p_provider,p_job,'fees',p_year,item.evidence_id,item.quote)));  -- s1801 (R5); PR-A A4
  end loop;
  update pipeline.d74_field_batches b
    set publication=jsonb_build_object('readback',written->'readback','native_counts',written->'counts')
    where b.id=batch;
  return security.d74_batch_readback_v1(batch);
end $function$;
