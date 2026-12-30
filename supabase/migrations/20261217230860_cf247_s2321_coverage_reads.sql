-- CF-247 s2321: the server reads of UI-CompletenessReasons (Pilot #2699) and UI-UniversityClaims (Pilot #2700). Both names approved by the Platform Admin, 30 Dec 2026, about 08:31;
-- the reads given to S1-Build-2 by COORD-S1 release 519 section 2.
--   * public.admin_coverage_reasons_v1(): why each missing value of Coverage & completeness is missing, counted for each course group and provider. The courses and the seven tests are those of
--     the coverage section (security.admin_course_delivery_v1), so the missing counts are the screen's own. Each missing value has one reason, the first that holds:
--       withdrawn       a value was live and was taken down, and nothing has replaced it. Fees and academic entry by the withdrawal receipt (their row state also covers replaced rows)
--       held            a value reached a check that did not accept it (the ledger's held outcome of a batch, a bulk admission or the validator), or an item waits for a person in Layer 4
--       not_published   a reader read a stored page and the value was not on it: the ledger's absent_on_page, or, where the ledger has no row, an open absence record. For fees and start dates the
--                       record must be for the reporting year; for the other fields a record without a year counts too
--       not_fetched     everything else, a reader or a capture that found nothing included
--     not_published_recorded says for which fields that outcome is recorded at all. not_published_check_again: a newer copy of the course's page is stored than the one checked.
--   * public.admin_university_claims_v1(): the open claims, which lane works which university, on which field and since when.
--   * pipeline.university_claims with security.university_claim_open_v1 and security.university_claim_close_v1: each lane records its claim when it posts its line. A claim is a note for people:
--     no job, reader or writer asks it, and it stops nothing.
-- Reads only, apart from the claims table. No value, setting, job, frozen API, screen or existing function changes. No university, course, lane or field name is written here.
-- Replaces: nothing (new functions and one new table)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2321-coverage-reads-contract.spec.mjs; rolled-back database test supabase/tests/s2321_coverage_reads.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new table and its foreign key

do $pre$
begin
  if to_regprocedure('public.admin_coverage_reasons_v1()') is not null or to_regprocedure('public.admin_university_claims_v1()') is not null or to_regclass('pipeline.university_claims') is not null then
    raise exception 's2321 pre-flight: a read or the table already exists'; end if;
  if (select md5(p.prosrc) from pg_catalog.pg_proc p where p.oid = 'security.admin_course_delivery_v1(text)'::regprocedure) is distinct from 'b58ff0b72c7b82de0787b2d14af33337' then
    raise exception 's2321 pre-flight: the coverage section is not the one these counts follow; compare the two before this goes live'; end if;
end $pre$;

-- 1. The reasons
create function security.admin_coverage_reasons_v1() returns jsonb
 language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then  -- the coverage section's own rank
    raise exception using errcode = '42501', message = 'Access to this report section is not permitted';
  end if;
  return (
  with params as (select (extract(year from (now() at time zone 'Australia/Melbourne'))::integer
          + coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.intake_reporting_year_ahead'), 1)::integer) as yr, (now() at time zone 'Australia/Melbourne')::date as today),
  base as materialized (  -- the courses and the seven tests of the coverage section (security.admin_course_delivery_v1), in its order
    select c.id, c.provider_id, pt.code as kind, c.open_to_international, q.yr,
      array[nullif(btrim(c.description), '') is not null,
        exists (select 1 from catalogue.course_links x where x.course_id=c.id and x.link_type='official_course'
           and x.status='active' and (x.audience='international' or x.audience is null) and x.url ~* '^https?://'
           and (x.valid_from is null or x.valid_from<=q.today) and (x.valid_to is null or x.valid_to>=q.today)),
        exists (select 1 from catalogue.course_fees x where x.course_id=c.id and x.status='active' and x.fee_year=q.yr),
        exists (select 1 from catalogue.course_intakes x where x.course_id=c.id and x.status='active' and x.intake_year=q.yr and x.start_date is not null),
        exists (select 1 from catalogue.course_entry_requirements x where x.course_id=c.id and x.status='active'),
        exists (select 1 from catalogue.course_english_requirements x where x.course_id=c.id and x.status='active'),
        exists (select 1 from search.course_documents x where x.course_id=c.id and x.has_scholarship)] as has
    from catalogue.courses c
    join catalogue.providers p on p.id=c.provider_id
    join ref.provider_types pt on pt.id=p.provider_type_id
    join ref.countries co on co.id=p.country_id
    cross join params q
    where co.student_search_enabled and co.course_ingestion_enabled and pt.code in ('university','university_college')
      and c.lifecycle_status='active' and p.lifecycle_status='active'
  ),
  gap as materialized (select b.id, b.yr, f.i, f.field, f.absence, f.yearly from base b
    join (values (1,'description','description',false), (2,'official_link','official_url',false), (3,'fees','fees',true), (4,'intakes','intakes',true),
                 (5,'entry','entry_requirements',false), (6,'english','english',false), (7,'scholarships','scholarships',false)) f(i, field, absence, yearly) on not b.has[f.i]),
  -- a value that was live and was taken down (nothing has replaced it: the value is missing). Fees and entry: the withdrawal receipt, because their row state also covers replaced rows
  down as materialized (
    select a.course_id, 1 as i from pipeline.course_description_machine_admissions a where a.withdrawn_at is not null
    union select x.course_id, 2 from catalogue.course_links x where x.link_type='official_course' and x.status='inactive'
    union select (e.detail->'before'->>'course_id')::uuid, 3 from pipeline.admin_control_events e, params q where e.area='fees' and e.action='value_withdraw' and e.detail->'before'->>'fee_year'=q.yr::text
    union select x.course_id, 4 from catalogue.course_intakes x, params q where x.status='withdrawn' and x.intake_year=q.yr
    union select coalesce(e.detail->'after'->>'course_id', e.detail->'before'->>'course_id')::uuid, 5 from pipeline.admin_control_events e where e.area='entry' and e.action='course_entry_row_withdraw'
    union select x.course_id, 6 from catalogue.course_english_requirements x where x.status='withdrawn'
  ),
  person as materialized (  -- waiting for a person in the Layer 4 Inbox
    select distinct r.entity_id as course_id, k.i from pipeline.layer4_review_items r
      join (values ('course_description_first_read',1), ('official_course_link',2), ('official_course_url',2), ('course_link',2), ('provider_current_tuition',3), ('provider_current_tuition_validation',3),
                   ('intakes',4), ('course_entry_first_read',5), ('course_english',6)) k(code, i) on k.code=r.field_code
     where r.status='pending' and r.entity_type='course'
  ),
  told as materialized (
    select g.id, g.i,
      exists (select 1 from pipeline.coverage_course_pages y where y.course_id=g.id and y.status='bound' and y.evidence_id is not null)
        or exists (select 1 from pipeline.course_page_cycle_state y where y.course_id=g.id and y.evidence_id is not null) as stored,  -- a copy of the course's own page
      case when d.course_id is not null then 'withdrawn'
           when h.course_id is not null or (l.outcome='held' and l.source_kind in ('d74_batch','bulk_admit','validator_outcome')) then 'held'  -- a value reached a check; a reader or a capture that found nothing did not
           when l.outcome='absent_on_page' then 'not_published'
           when l.outcome is null and a.course_id is not null then 'not_published'
           else 'not_fetched' end as why,
      coalesce(l.last_checked_at, a.classified_at) as checked_at
    from gap g
    left join pipeline.field_check_ledger l on l.course_id=g.id and l.field=g.field and l.reporting_year=g.yr
    left join pipeline.course_field_absence a on a.course_id=g.id and a.field=g.absence and a.resolved_at is null
         and a.absence_class in ('not_published_for_year','not_on_this_page','explicitly_not_stated') and (a.reporting_year=g.yr or (a.reporting_year is null and not g.yearly))
    left join down d on d.course_id=g.id and d.i=g.i
    left join person h on h.course_id=g.id and h.i=g.i
  ),
  seen as materialized (  -- a value not found, whose page has a newer stored copy than the one checked; worked out in place, never by a join (the planner expects one row here)
    select t.*, case when t.why='not_published' then exists (select 1 from pipeline.evidence_artifacts e where e.storage_path is not null and e.captured_at>t.checked_at
      and e.id in ((select y.evidence_id from pipeline.coverage_course_pages y where y.course_id=t.id and y.status='bound'), (select y.evidence_id from pipeline.course_page_cycle_state y where y.course_id=t.id))) else false end as again
    from told t
  ),
  recorded as (select array_agg(exists (select 1 from told t where t.i=n and t.why='not_published') order by n) as r from generate_series(1,7) n),
  counted as (
    select s.scope, b.provider_id, b.yr, t.i, count(*) as missing, count(*) filter (where t.why='not_published') as np, count(*) filter (where t.again) as again,
           count(*) filter (where t.why='held') as held, count(*) filter (where t.why='withdrawn') as gone, count(*) filter (where t.why='not_fetched') as nf,
           count(*) filter (where t.why='not_fetched' and t.stored) as stored, min(t.checked_at) filter (where t.why='not_published') as oldest
      from seen t join base b on b.id=t.id cross join lateral (values ('dashboard',b.kind='university'),('international',b.open_to_international is true)) s(scope,keep) where s.keep group by 1,2,3,4
  ),
  whole as (select s.scope, b.provider_id, b.yr, count(*)::integer as courses from base b cross join lateral (values ('dashboard',b.kind='university'),('international',b.open_to_international is true)) s(scope,keep) where s.keep group by 1,2,3)
  select coalesce(jsonb_agg(to_jsonb(r) order by r.scope, r.provider_id), '[]'::jsonb) from (
    select w.scope, w.provider_id, w.yr, w.courses, to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as measured_at, count(*) over ()::integer as report_rows,
      array_agg(coalesce(k.missing,0) order by n) as missing, array_agg(coalesce(k.np,0) order by n) as not_published, array_agg(coalesce(k.again,0) order by n) as not_published_check_again,
      array_agg(coalesce(k.held,0) order by n) as held, array_agg(coalesce(k.gone,0) order by n) as withdrawn, array_agg(coalesce(k.nf,0) order by n) as not_fetched,
      array_agg(coalesce(k.stored,0) order by n) as not_fetched_page_stored, (select r from recorded) as not_published_recorded, min(k.oldest) as oldest_not_published_check
    from whole w cross join generate_series(1,7) n left join counted k on k.scope=w.scope and k.provider_id=w.provider_id and k.i=n
    group by w.scope, w.provider_id, w.yr, w.courses) r
  );
end $function$;
comment on function security.admin_coverage_reasons_v1() is 'CF-247 s2321 UI-CompletenessReasons: why each missing value of Coverage & completeness is missing (rank 3 and above); reads only';

create function public.admin_coverage_reasons_v1() returns jsonb
 language sql stable set search_path to ''
 set statement_timeout to '20s'  -- fixed: API time-out of this one read, as public.admin_intake_progress_v1: it is asked only when a person opens Why missing, and a first read from disk takes some seconds
as $function$
  select security.admin_coverage_reasons_v1();
$function$;
comment on function public.admin_coverage_reasons_v1() is 'CF-247 s2321 UI-CompletenessReasons: the screen''s read of security.admin_coverage_reasons_v1';

-- 2. Who works a university now
create table pipeline.university_claims (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  lane text not null check (btrim(lane) <> '' and length(lane) <= 120),
  field text not null check (btrim(field) <> '' and length(field) <= 120),
  claimed_at timestamptz not null default now(),
  released_at timestamptz check (released_at is null or released_at >= claimed_at),
  outcome text check (outcome is null or length(outcome) <= 500),
  constraint university_claims_closed_with_outcome check ((released_at is null) = (outcome is null))
);
create unique index university_claims_one_open_idx on pipeline.university_claims (provider_id, lower(lane), lower(field)) where released_at is null;
alter table pipeline.university_claims enable row level security;
revoke all on pipeline.university_claims from public, anon, authenticated;
comment on table pipeline.university_claims is 'CF-247 s2321 UI-UniversityClaims: which lane works which university, on which field, from when to when. A note for people; no job or writer asks it';

create function security.university_claim_open_v1(p_provider uuid, p_lane text, p_field text) returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
declare v pipeline.university_claims; v_lane text := btrim(coalesce(p_lane, '')); v_field text := btrim(coalesce(p_field, ''));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_lane = '' or v_field = '' then raise exception 'INVALID_INPUT: a claim names its lane and its field' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active') then raise exception 'INVALID_INPUT: no active provider with this id' using errcode = '22023'; end if;
  insert into pipeline.university_claims (provider_id, lane, field) values (p_provider, v_lane, v_field)
    on conflict (provider_id, lower(lane), lower(field)) where released_at is null do nothing returning * into v;
  if v.id is not null then return jsonb_build_object('claim_id', v.id, 'claimed_at', v.claimed_at, 'opened', true); end if;
  select c.* into v from pipeline.university_claims c where c.provider_id = p_provider and lower(c.lane) = lower(v_lane) and lower(c.field) = lower(v_field) and c.released_at is null;
  return jsonb_build_object('claim_id', v.id, 'claimed_at', v.claimed_at, 'opened', false);  -- the same claim was open already
end $function$;
comment on function security.university_claim_open_v1(uuid, text, text) is 'CF-247 s2321: a lane records that it works a university on a field; asked again while open, it answers the open claim';

create function security.university_claim_close_v1(p_claim bigint, p_outcome text) returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
declare v pipeline.university_claims;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if btrim(coalesce(p_outcome, '')) = '' then raise exception 'INVALID_INPUT: closing a claim says how it ended' using errcode = '22023'; end if;
  update pipeline.university_claims c set released_at = greatest(now(), c.claimed_at), outcome = btrim(p_outcome) where c.id = p_claim and c.released_at is null returning * into v;
  if v.id is null then raise exception 'INVALID_INPUT: no open claim with this id' using errcode = '22023'; end if;
  return jsonb_build_object('claim_id', v.id, 'released_at', v.released_at, 'outcome', v.outcome);
end $function$;
comment on function security.university_claim_close_v1(bigint, text) is 'CF-247 s2321: a lane closes its claim and says how it ended (closed, handed on, stopped); the row is kept';

create function security.admin_university_claims_v1() returns jsonb
 language plpgsql stable security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then  -- the coverage section's own rank
    raise exception using errcode = '42501', message = 'Access to this report section is not permitted';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('provider_id', c.provider_id, 'lane', c.lane, 'field', c.field, 'claimed_at', c.claimed_at) order by c.claimed_at, c.id), '[]'::jsonb)
            from pipeline.university_claims c where c.released_at is null);
end $function$;
comment on function security.admin_university_claims_v1() is 'CF-247 s2321 UI-UniversityClaims: the open claims (rank 3 and above); reads only';

create function public.admin_university_claims_v1() returns jsonb
 language sql stable set search_path to ''
as $function$
  select security.admin_university_claims_v1();
$function$;
comment on function public.admin_university_claims_v1() is 'CF-247 s2321 UI-UniversityClaims: the screen''s read of security.admin_university_claims_v1';

revoke all on function security.admin_coverage_reasons_v1(), public.admin_coverage_reasons_v1(), security.admin_university_claims_v1(), public.admin_university_claims_v1(),
  security.university_claim_open_v1(uuid, text, text), security.university_claim_close_v1(bigint, text) from public, anon, authenticated;
grant execute on function security.admin_coverage_reasons_v1(), public.admin_coverage_reasons_v1(), security.admin_university_claims_v1(), public.admin_university_claims_v1() to authenticated;
grant execute on function security.university_claim_open_v1(uuid, text, text), security.university_claim_close_v1(bigint, text) to service_role;

do $post$
begin
  if exists (select 1 from pg_catalog.pg_proc p where p.oid in ('security.admin_coverage_reasons_v1()'::regprocedure, 'public.admin_coverage_reasons_v1()'::regprocedure, 'security.admin_university_claims_v1()'::regprocedure,
       'public.admin_university_claims_v1()'::regprocedure) and (p.provolatile <> 's' or pg_catalog.has_function_privilege('anon', p.oid, 'execute') or not pg_catalog.has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 's2321 read-back: a read is not a read, or its access is not the coverage section''s'; end if;
  if pg_catalog.has_function_privilege('authenticated', 'security.university_claim_open_v1(uuid,text,text)', 'execute') or pg_catalog.has_table_privilege('authenticated', 'pipeline.university_claims', 'select') then
    raise exception 's2321 read-back: the claims are open to a browser'; end if;
  if (select count(*) from pipeline.university_claims) <> 0 then raise exception 's2321 read-back: the table is not empty'; end if;
end $post$;
