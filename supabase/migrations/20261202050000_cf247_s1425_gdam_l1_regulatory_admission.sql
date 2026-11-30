-- CF-247 s1425 (30 Nov 2026, S2-RM-Design; Platform Admin 11:40 AEDT, PC-20261130-NATIVE-GDAM DW-06.N1, globalED PIM v7.0): native GDAM onboarding
-- and L1 regulatory admission, country-neutral. The register facts writer becomes security.layer1_regulatory_admit_v1; the existing service
-- entrypoint public.svc_layer1_apply_course_regulatory_facts keeps its signature, grants and service-role check and hands the call to it.
-- Qualified by rolled-back rehearsals 46327437734 and 46327788159 (AU CRICOS 106405J positive, replay and negatives; protected departures held).
--   1. Fee currency: security.fee_currency_resolve_v1 (the record's fee_currency, else the provider country's currency), never a fixed AUD; a fee
--      whose currency does not resolve is counted (fee_currency_unresolved) and not written.
--   2. Provider and course schemes: a record may name its provider_scheme (CA: ircc_dli providers, mtcu courses); without it the course scheme is
--      used, as before. The course must still belong to the provider the provider code names.
--   3. Search refresh: an applied call queues the courses whose current facts or registered fees changed for the scoped search refresh
--      (search.course_refresh_request_v1, drained every minute by search-course-refresh), so the website and Zoho read the admitted facts.
--   4. Historical editions: a replayed edition older than one already held never supersedes the newer edition; it is kept as history (superseded,
--      valid_to = the next edition) and its fees are not rewritten. Only strictly older current rows and fees are superseded. A row is unchanged
--      when its stored values are the same; its stored content hash is then kept (a replay changes nothing but the verification time).
--   5. ASCED secondary fields are mapped only for CRICOS; another scheme's field codes are counted as unmapped, never read as ASCED.
--   6. Destination gate: an applied call is admitted only for a country in layer1.regulatory_admission_countries (new G2 list, default AU); a dry
--      run (p_apply = false) is open to every country so NZ and CA can be qualified without being activated.
-- Not changed: the edge function layer1-au-cricos-facts, departures (security.layer1_plan_finish_v1 and its approval hold), manual locks (the
-- table guards on catalogue.courses and catalogue.course_fees still apply), Layer 4, tables, jobs and the consumer API.
-- Replaces: public.svc_layer1_apply_course_regulatory_facts (its body; the entrypoint stays)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$
begin
  if md5(pg_get_functiondef('public.svc_layer1_apply_course_regulatory_facts(text,uuid,uuid,text,timestamp with time zone,jsonb,boolean)'::regprocedure)) <> 'eb7f2b9ccb5006cc11a25ebd45e1b878' then
    raise exception 'CF-247 s1425: public.svc_layer1_apply_course_regulatory_facts is not the expected live definition (md5 eb7f2b9c)';
  end if;
  if md5(pg_get_functiondef('security.fee_currency_resolve_v1(uuid,text)'::regprocedure)) is null
     or md5(pg_get_functiondef('search.course_refresh_request_v1(uuid[],text)'::regprocedure)) is null then
    raise exception 'CF-247 s1425: security.fee_currency_resolve_v1 or search.course_refresh_request_v1 is missing';
  end if;
end $g$;

create temporary table s1425_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before;

-- G2: the destination gate for applied regulatory admission
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason) values
  ('pipeline', 'layer1.regulatory_admission_countries', 'Register facts: countries admitted automatically',
   'The destination countries (ISO two-letter codes) whose regulator register facts (course facts and registered fees) are written by the L1 regulatory admission. A dry run is open to every country; an applied run for a country not in this list is refused and nothing is written. Add a country only after its register adapter is qualified.',
   'list', '["AU"]'::jsonb, 'countries', 1596, 'Services & limits',
   'security.layer1_regulatory_admit_v1', 'CF-247 s1425, Platform Admin 30 Nov 2026 11:40 AEDT (PC-20261130-NATIVE-GDAM DW-06.N1)')
on conflict do nothing;

create function security.layer1_regulatory_admit_v1(p_country_code text, p_source_id uuid, p_evidence_id uuid, p_registration_scheme text,
                                                    p_source_snapshot_at timestamptz, p_records jsonb, p_apply boolean)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, extensions, pg_temp
as $function$
declare
  v_cc text := upper(btrim(coalesce(p_country_code, '')));
  v_country uuid; v_scheme text; v_snapshot_key text;
  v_records int := 0; v_matched int := 0; v_course_missing int := 0;
  v_fact_created int := 0; v_fact_updated int := 0; v_fact_unchanged int := 0; v_fact_superseded int := 0;
  v_fact_historical int := 0; v_fact_historical_kept int := 0;
  v_fee_observations int := 0; v_fee_created int := 0; v_fee_updated int := 0; v_fee_unchanged int := 0; v_fee_superseded int := 0;
  v_fee_historical int := 0; v_fee_currency_unresolved int := 0;
  v_secondary_field_mapped int := 0; v_secondary_field_unmapped int := 0;
  v_invalid_boolean int := 0; v_invalid_number int := 0; v_invalid_fee int := 0;
  v_refresh boolean := false; v_changed_ids uuid[] := '{}';
begin
  v_scheme := lower(nullif(btrim(p_registration_scheme), ''));
  if v_scheme is null then raise exception 'registration scheme required'; end if;
  if p_source_id is null then raise exception 'source_id required'; end if;
  if p_evidence_id is null then raise exception 'evidence_id required'; end if;
  if p_source_snapshot_at is null then raise exception 'source_snapshot_at required'; end if;
  select id into v_country from ref.countries where upper(btrim(iso_alpha2::text)) = v_cc limit 1;
  if v_country is null then raise exception 'country seed missing: %', p_country_code; end if;
  if not exists (select 1 from pipeline.sources where id = p_source_id) then raise exception 'source missing: %', p_source_id; end if;
  if not exists (select 1 from pipeline.evidence_artifacts where id = p_evidence_id and source_id = p_source_id) then raise exception 'evidence/source mismatch'; end if;
  -- the destination gate (G2): applied writes only for released countries; a dry run is open
  if p_apply and not (v_cc = any (security.pipeline_list_v1('layer1.regulatory_admission_countries', '["AU"]'::jsonb))) then
    raise exception 'HELD:DESTINATION_NOT_RELEASED: register facts for % are not admitted (setting layer1.regulatory_admission_countries); run it as a dry run', v_cc;
  end if;
  v_snapshot_key := to_char(p_source_snapshot_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS.US"Z"');

  drop table if exists pg_temp.cf_reg_fact_raw;
  drop table if exists pg_temp.cf_reg_fact_resolved;
  drop table if exists pg_temp.cf_reg_fee_grid;

  create temp table cf_reg_fact_raw on commit drop as
  select ord::int as ord,
         upper(nullif(btrim(value->>'provider_code'), '')) as provider_code,
         lower(coalesce(nullif(btrim(value->>'provider_scheme'), ''), v_scheme)) as provider_scheme,
         upper(nullif(btrim(value->>'course_code'), '')) as course_code,
         nullif(btrim(value->>'vet_national_code'), '') as vet_national_code,
         nullif(btrim(value->>'dual_qualification'), '') as dual_raw,
         nullif(btrim(value->>'foundation_studies'), '') as foundation_raw,
         nullif(btrim(value->>'work_component'), '') as work_raw,
         nullif(btrim(value->>'work_component_hours_per_week'), '') as work_hours_raw,
         nullif(btrim(value->>'work_component_weeks'), '') as work_weeks_raw,
         nullif(btrim(value->>'work_component_total_hours'), '') as work_total_raw,
         nullif(btrim(value->>'course_language'), '') as course_language,
         nullif(btrim(value->>'secondary_field_code'), '') as secondary_field_code,
         nullif(btrim(value->>'secondary_field_name'), '') as secondary_field_name,
         nullif(btrim(value->>'tuition_fee'), '') as tuition_raw,
         nullif(btrim(value->>'non_tuition_fee'), '') as non_tuition_raw,
         nullif(btrim(value->>'estimated_total_course_cost'), '') as total_cost_raw,
         nullif(btrim(value->>'fee_currency'), '') as fee_currency,
         coalesce(nullif(btrim(value->>'fee_audience'), ''), 'international') as fee_audience
    from jsonb_array_elements(coalesce(p_records, '[]'::jsonb)) with ordinality as x(value, ord);

  create temp table cf_reg_fact_resolved on commit drop as
  select i.*, p.id as provider_id, c.id as course_id,
         case lower(coalesce(i.dual_raw, '')) when 'yes' then true when 'true' then true when 'y' then true when '1' then true
                                               when 'no' then false when 'false' then false when 'n' then false when '0' then false end as dual_qualification,
         case lower(coalesce(i.foundation_raw, '')) when 'yes' then true when 'true' then true when 'y' then true when '1' then true
                                                     when 'no' then false when 'false' then false when 'n' then false when '0' then false end as foundation_studies,
         case lower(coalesce(i.work_raw, '')) when 'yes' then true when 'true' then true when 'y' then true when '1' then true
                                               when 'no' then false when 'false' then false when 'n' then false when '0' then false end as work_component,
         case when i.work_hours_raw ~ '^[0-9]+(\.[0-9]+)?$' then i.work_hours_raw::numeric end as work_component_hours_per_week,
         case when i.work_weeks_raw ~ '^[0-9]+(\.[0-9]+)?$' then i.work_weeks_raw::numeric end as work_component_weeks,
         case when i.work_total_raw ~ '^[0-9]+(\.[0-9]+)?$' then i.work_total_raw::numeric end as work_component_total_hours,
         null::timestamptz as newer_snapshot_at,
         null::text as fact_hash
    from cf_reg_fact_raw i
    left join catalogue.provider_registrations pr on lower(pr.registration_scheme) = i.provider_scheme and upper(pr.registration_code) = i.provider_code
    left join catalogue.providers p on p.id = pr.provider_id and p.country_id = v_country
    left join catalogue.course_registrations cr on lower(cr.scheme) = v_scheme and upper(cr.registration_code) = i.course_code and (cr.country_id is null or cr.country_id = v_country)
    left join catalogue.courses c on c.id = cr.course_id and c.provider_id = p.id;

  update cf_reg_fact_resolved r set fact_hash = encode(extensions.digest(jsonb_build_object(
      'vet_national_code', r.vet_national_code, 'dual_qualification', r.dual_qualification, 'foundation_studies', r.foundation_studies,
      'work_component', r.work_component, 'work_component_hours_per_week', r.work_component_hours_per_week,
      'work_component_weeks', r.work_component_weeks, 'work_component_total_hours', r.work_component_total_hours,
      'course_language', r.course_language)::text, 'sha256'), 'hex'),
    newer_snapshot_at = (select min(o.source_snapshot_at) from catalogue.course_regulatory_observations o
                          where o.course_id = r.course_id and o.source_id = p_source_id and o.scheme = v_scheme
                            and o.registration_code = r.course_code and o.source_snapshot_at > p_source_snapshot_at)
   where true;

  select count(*), count(*) filter (where course_id is not null), count(*) filter (where course_id is null),
         count(*) filter (where course_id is not null and newer_snapshot_at is not null)
    into v_records, v_matched, v_course_missing, v_fact_historical from cf_reg_fact_resolved;
  select count(*) filter (where dual_raw is not null and lower(dual_raw) not in ('yes','true','y','1','no','false','n','0'))
       + count(*) filter (where foundation_raw is not null and lower(foundation_raw) not in ('yes','true','y','1','no','false','n','0'))
       + count(*) filter (where work_raw is not null and lower(work_raw) not in ('yes','true','y','1','no','false','n','0')),
         count(*) filter (where work_hours_raw is not null and work_hours_raw !~ '^[0-9]+(\.[0-9]+)?$')
       + count(*) filter (where work_weeks_raw is not null and work_weeks_raw !~ '^[0-9]+(\.[0-9]+)?$')
       + count(*) filter (where work_total_raw is not null and work_total_raw !~ '^[0-9]+(\.[0-9]+)?$')
    into v_invalid_boolean, v_invalid_number from cf_reg_fact_resolved;

  -- the current edition path: rows with no newer edition held
  select count(*) filter (where o.id is null),
         count(*) filter (where o.id is not null and ((o.vet_national_code, o.dual_qualification, o.foundation_studies, o.work_component, o.work_component_hours_per_week,
                                                      o.work_component_weeks, o.work_component_total_hours, o.course_language)
                                                     is distinct from (r.vet_national_code, r.dual_qualification, r.foundation_studies, r.work_component, r.work_component_hours_per_week,
                                                      r.work_component_weeks, r.work_component_total_hours, r.course_language) or o.status <> 'current')),
         count(*) filter (where o.id is not null and o.status = 'current'
                            and (o.vet_national_code, o.dual_qualification, o.foundation_studies, o.work_component, o.work_component_hours_per_week,
                                 o.work_component_weeks, o.work_component_total_hours, o.course_language)
                                is not distinct from (r.vet_national_code, r.dual_qualification, r.foundation_studies, r.work_component, r.work_component_hours_per_week,
                                 r.work_component_weeks, r.work_component_total_hours, r.course_language))
    into v_fact_created, v_fact_updated, v_fact_unchanged
    from cf_reg_fact_resolved r
    left join catalogue.course_regulatory_observations o on o.course_id = r.course_id and o.source_id = p_source_id and o.scheme = v_scheme
                                                       and o.registration_code = r.course_code and o.source_snapshot_at = p_source_snapshot_at
   where r.course_id is not null and r.newer_snapshot_at is null;
  select count(*) into v_fact_superseded
    from catalogue.course_regulatory_observations o join cf_reg_fact_resolved r on r.course_id = o.course_id and r.course_code = o.registration_code
   where r.course_id is not null and r.newer_snapshot_at is null and o.source_id = p_source_id and o.scheme = v_scheme
     and o.source_snapshot_at < p_source_snapshot_at and o.status = 'current';
  -- the historical path: an older edition is kept as history only
  select count(*) into v_fact_historical_kept
    from cf_reg_fact_resolved r join catalogue.course_regulatory_observations o on o.course_id = r.course_id and o.source_id = p_source_id and o.scheme = v_scheme
                                                                             and o.registration_code = r.course_code and o.source_snapshot_at = p_source_snapshot_at
   where r.course_id is not null and r.newer_snapshot_at is not null;

  select count(*) filter (where (r.secondary_field_code is not null or r.secondary_field_name is not null) and v_scheme = 'cricos'
                            and r.secondary_field_code ~ '^[0-9]{4}$' and r.secondary_field_name is not null and b.id is not null),
         count(*) filter (where (r.secondary_field_code is not null or r.secondary_field_name is not null)
                            and not (v_scheme = 'cricos' and r.secondary_field_code ~ '^[0-9]{4}$' and r.secondary_field_name is not null and b.id is not null))
    into v_secondary_field_mapped, v_secondary_field_unmapped
    from cf_reg_fact_resolved r left join ref.fields_of_study b on b.code = 'asced-' || left(r.secondary_field_code, 2)
   where r.course_id is not null;

  create temp table cf_reg_fee_grid on commit drop as
  select r.course_id, r.course_code, r.newer_snapshot_at, r.fee_audience, x.fee_type, x.raw_value,
         case when x.raw_value is null then true when regexp_replace(x.raw_value, '[^0-9.-]', '', 'g') ~ '^-?[0-9]+(\.[0-9]+)?$' then true else false end as is_valid,
         case when x.raw_value is not null and regexp_replace(x.raw_value, '[^0-9.-]', '', 'g') ~ '^-?[0-9]+(\.[0-9]+)?$'
              then regexp_replace(x.raw_value, '[^0-9.-]', '', 'g')::numeric end as amount,
         security.fee_currency_resolve_v1(r.provider_id, r.fee_currency) as currency_code,
         v_scheme || ':' || lower(r.course_code) || ':' || x.fee_type || ':' || v_snapshot_key as source_fee_key
    from cf_reg_fact_resolved r
   cross join lateral (values ('tuition'::text, r.tuition_raw), ('non_tuition'::text, r.non_tuition_raw), ('estimated_total_course_cost'::text, r.total_cost_raw)) x(fee_type, raw_value)
   where r.course_id is not null;

  select count(*) filter (where raw_value is not null and is_valid), count(*) filter (where raw_value is not null and not is_valid),
         count(*) filter (where raw_value is not null and is_valid and currency_code is null),
         count(*) filter (where raw_value is not null and is_valid and newer_snapshot_at is not null)
    into v_fee_observations, v_invalid_fee, v_fee_currency_unresolved, v_fee_historical from cf_reg_fee_grid;
  select count(*) filter (where f.id is null),
         count(*) filter (where f.id is not null and (f.amount is distinct from g.amount or f.currency_code is distinct from g.currency_code or f.status <> 'active')),
         count(*) filter (where f.id is not null and f.amount is not distinct from g.amount and f.currency_code is not distinct from g.currency_code and f.status = 'active')
    into v_fee_created, v_fee_updated, v_fee_unchanged
    from cf_reg_fee_grid g
    left join catalogue.course_fees f on f.course_id = g.course_id and f.source_id = p_source_id and f.source_fee_key = g.source_fee_key
   where g.raw_value is not null and g.is_valid and g.currency_code is not null and g.newer_snapshot_at is null;
  select count(distinct f.id) into v_fee_superseded
    from catalogue.course_fees f join cf_reg_fee_grid g on g.course_id = f.course_id and g.fee_type = f.fee_type
   where g.newer_snapshot_at is null and g.raw_value is not null and g.is_valid and g.currency_code is not null
     and f.source_id = p_source_id and f.basis = 'registered_total_course' and f.source_snapshot_at < p_source_snapshot_at and f.status = 'active';

  -- the courses whose current facts or registered fees this call changes (for the scoped search refresh)
  v_changed_ids := array(
    select r.course_id from cf_reg_fact_resolved r
      left join catalogue.course_regulatory_observations o on o.course_id = r.course_id and o.source_id = p_source_id and o.scheme = v_scheme
                                                         and o.registration_code = r.course_code and o.source_snapshot_at = p_source_snapshot_at
     where r.course_id is not null and r.newer_snapshot_at is null
       and (o.id is null or o.status <> 'current'
            or (o.vet_national_code, o.dual_qualification, o.foundation_studies, o.work_component, o.work_component_hours_per_week,
                o.work_component_weeks, o.work_component_total_hours, o.course_language)
               is distinct from (r.vet_national_code, r.dual_qualification, r.foundation_studies, r.work_component, r.work_component_hours_per_week,
                r.work_component_weeks, r.work_component_total_hours, r.course_language))
    union
    select g.course_id from cf_reg_fee_grid g
      left join catalogue.course_fees f on f.course_id = g.course_id and f.source_id = p_source_id and f.source_fee_key = g.source_fee_key
     where g.raw_value is not null and g.is_valid and g.currency_code is not null and g.newer_snapshot_at is null
       and (f.id is null or f.status <> 'active' or f.amount is distinct from g.amount or f.currency_code is distinct from g.currency_code));

  if p_apply then
    -- current path: supersede strictly older current rows, then upsert this edition (stored hash kept when the values are the same)
    update catalogue.course_regulatory_observations o set status = 'superseded', valid_to = p_source_snapshot_at, updated_at = now()
      from cf_reg_fact_resolved r
     where r.course_id = o.course_id and r.course_code = o.registration_code and r.course_id is not null and r.newer_snapshot_at is null
       and o.source_id = p_source_id and o.scheme = v_scheme and o.source_snapshot_at < p_source_snapshot_at and o.status = 'current';
    insert into catalogue.course_regulatory_observations (
      course_id, scheme, registration_code, vet_national_code, dual_qualification, foundation_studies,
      work_component, work_component_hours_per_week, work_component_weeks, work_component_total_hours,
      course_language, source_id, evidence_id, source_snapshot_at, content_hash, status, valid_from, valid_to, observed_at, last_verified_at)
    select r.course_id, v_scheme, r.course_code, r.vet_national_code, r.dual_qualification, r.foundation_studies,
           r.work_component, r.work_component_hours_per_week, r.work_component_weeks, r.work_component_total_hours,
           r.course_language, p_source_id, p_evidence_id, p_source_snapshot_at, r.fact_hash, 'current', p_source_snapshot_at, null, now(), now()
      from cf_reg_fact_resolved r where r.course_id is not null and r.newer_snapshot_at is null
    on conflict on constraint course_regulatory_observations_snapshot_uq do update set
      content_hash = case when (catalogue.course_regulatory_observations.vet_national_code, catalogue.course_regulatory_observations.dual_qualification,
                                catalogue.course_regulatory_observations.foundation_studies, catalogue.course_regulatory_observations.work_component,
                                catalogue.course_regulatory_observations.work_component_hours_per_week, catalogue.course_regulatory_observations.work_component_weeks,
                                catalogue.course_regulatory_observations.work_component_total_hours, catalogue.course_regulatory_observations.course_language)
                               is not distinct from (excluded.vet_national_code, excluded.dual_qualification, excluded.foundation_studies, excluded.work_component,
                                excluded.work_component_hours_per_week, excluded.work_component_weeks, excluded.work_component_total_hours, excluded.course_language)
                          then catalogue.course_regulatory_observations.content_hash else excluded.content_hash end,
      vet_national_code = excluded.vet_national_code, dual_qualification = excluded.dual_qualification, foundation_studies = excluded.foundation_studies,
      work_component = excluded.work_component, work_component_hours_per_week = excluded.work_component_hours_per_week,
      work_component_weeks = excluded.work_component_weeks, work_component_total_hours = excluded.work_component_total_hours,
      course_language = excluded.course_language, evidence_id = excluded.evidence_id,
      status = 'current', valid_from = excluded.valid_from, valid_to = null, observed_at = now(), last_verified_at = now(), updated_at = now();
    -- historical path: an older edition not yet held is kept as history; one already held is left as it is
    insert into catalogue.course_regulatory_observations (
      course_id, scheme, registration_code, vet_national_code, dual_qualification, foundation_studies,
      work_component, work_component_hours_per_week, work_component_weeks, work_component_total_hours,
      course_language, source_id, evidence_id, source_snapshot_at, content_hash, status, valid_from, valid_to, observed_at, last_verified_at)
    select r.course_id, v_scheme, r.course_code, r.vet_national_code, r.dual_qualification, r.foundation_studies,
           r.work_component, r.work_component_hours_per_week, r.work_component_weeks, r.work_component_total_hours,
           r.course_language, p_source_id, p_evidence_id, p_source_snapshot_at, r.fact_hash, 'superseded', p_source_snapshot_at, r.newer_snapshot_at, now(), now()
      from cf_reg_fact_resolved r where r.course_id is not null and r.newer_snapshot_at is not null
    on conflict on constraint course_regulatory_observations_snapshot_uq do nothing;

    if v_scheme = 'cricos' then
      insert into ref.fields_of_study (code, name, parent_id, path, depth, status)
      select distinct 'asced-' || r.secondary_field_code, r.secondary_field_name, b.id,
             'asced/' || left(r.secondary_field_code, 2) || '/' || r.secondary_field_code, 1, 'active'
        from cf_reg_fact_resolved r join ref.fields_of_study b on b.code = 'asced-' || left(r.secondary_field_code, 2)
       where r.course_id is not null and r.newer_snapshot_at is null and r.secondary_field_code ~ '^[0-9]{4}$' and r.secondary_field_name is not null
      on conflict (code) do update set name = excluded.name, parent_id = excluded.parent_id, path = excluded.path, status = 'active', updated_at = now();
      insert into catalogue.course_field_observations (course_id, field_id, source_id, evidence_id, source_field_code, source_field_name, is_primary, status, observed_at, updated_at)
      select r.course_id, f.id, p_source_id, p_evidence_id, r.secondary_field_code, r.secondary_field_name, false, 'current', now(), now()
        from cf_reg_fact_resolved r join ref.fields_of_study f on f.code = 'asced-' || r.secondary_field_code
       where r.course_id is not null and r.newer_snapshot_at is null and r.secondary_field_code ~ '^[0-9]{4}$' and r.secondary_field_name is not null
      on conflict (course_id, source_id, source_field_code) do update set field_id = excluded.field_id, evidence_id = excluded.evidence_id,
        source_field_name = excluded.source_field_name, is_primary = (catalogue.course_field_observations.is_primary or excluded.is_primary),
        status = 'current', observed_at = now(), updated_at = now();
    end if;

    -- registered fees: current path only (an older edition's fees are history and are not rewritten)
    update catalogue.course_fees f set status = 'superseded', valid_to = p_source_snapshot_at::date, updated_at = now()
      from cf_reg_fee_grid g
     where g.course_id = f.course_id and g.fee_type = f.fee_type and g.newer_snapshot_at is null and g.raw_value is not null and g.is_valid and g.currency_code is not null
       and f.source_id = p_source_id and f.basis = 'registered_total_course' and f.source_snapshot_at < p_source_snapshot_at and f.status = 'active';
    insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, notes, valid_from, valid_to,
                                       source_id, evidence_id, confidence, source_fee_key, status, last_verified_at, source_snapshot_at)
    select g.course_id, null, g.fee_audience, g.fee_type, g.amount, g.currency_code, 'registered_total_course',
           upper(v_scheme) || ' registered total-course amount; source value=' || g.raw_value || '; not annualised.',
           p_source_snapshot_at::date, null, p_source_id, p_evidence_id, 1.0, g.source_fee_key, 'active', now(), p_source_snapshot_at
      from cf_reg_fee_grid g
     where g.raw_value is not null and g.is_valid and g.currency_code is not null and g.newer_snapshot_at is null
    on conflict (course_id, source_id, source_fee_key) where source_id is not null and source_fee_key is not null do update set
      amount = excluded.amount, currency_code = excluded.currency_code, audience = excluded.audience, fee_year = null,
      basis = 'registered_total_course', notes = excluded.notes, valid_from = excluded.valid_from, valid_to = null,
      evidence_id = excluded.evidence_id, confidence = 1.0, status = 'active', last_verified_at = now(),
      source_snapshot_at = excluded.source_snapshot_at, updated_at = now();

    -- search refresh: the courses whose current facts or fees changed are queued for the scoped search refresh (job search-course-refresh),
    -- the projection the website and Zoho read; history-only rows change nothing they read
    if cardinality(v_changed_ids) > 0 then
      perform search.course_refresh_request_v1(v_changed_ids, 'layer1 regulatory admission');
      v_refresh := true;
    end if;
  end if;

  return jsonb_build_object(
    'apply', p_apply, 'country', v_cc, 'scheme', v_scheme, 'records', v_records, 'matched', v_matched, 'course_missing', v_course_missing,
    'fact_created', v_fact_created, 'fact_updated', v_fact_updated, 'fact_unchanged', v_fact_unchanged, 'fact_superseded', v_fact_superseded,
    'fact_historical', v_fact_historical, 'fact_historical_kept', v_fact_historical_kept,
    'fee_observations', v_fee_observations, 'fee_created', v_fee_created, 'fee_updated', v_fee_updated, 'fee_unchanged', v_fee_unchanged,
    'fee_superseded', v_fee_superseded, 'fee_historical', v_fee_historical, 'fee_currency_unresolved', v_fee_currency_unresolved,
    'secondary_field_mapped', v_secondary_field_mapped, 'secondary_field_unmapped', v_secondary_field_unmapped,
    'invalid_boolean_values', v_invalid_boolean, 'invalid_numeric_values', v_invalid_number, 'invalid_fee_values', v_invalid_fee,
    'search_refresh_requested', v_refresh, 'search_refresh_courses', case when p_apply then cardinality(v_changed_ids) else 0 end,
    'source_snapshot_at', p_source_snapshot_at);
end
$function$;

comment on function security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean) is
  'CF-247 s1425 (GDAM DW-06.N1): country-neutral L1 regulatory admission of register course facts and registered fees. Lineage: source, evidence, snapshot and scheme:code. Currency resolved, schemes paired, older editions kept as history, changed courses queued for the scoped search refresh; applied only for layer1.regulatory_admission_countries. Called only by postgres-owned functions (public.svc_layer1_apply_course_regulatory_facts).';
revoke all on function security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean) from public, anon, authenticated, service_role;

create or replace function public.svc_layer1_apply_course_regulatory_facts(p_country_code text, p_source_id uuid, p_evidence_id uuid, p_registration_scheme text,
                                                                           p_source_snapshot_at timestamp with time zone, p_records jsonb, p_apply boolean default false)
returns jsonb language plpgsql security definer
set search_path = public, catalogue, ref, pipeline, extensions, pg_temp
as $function$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  -- CF-247 s1425: the register facts are admitted by the country-neutral L1 regulatory admission
  return security.layer1_regulatory_admit_v1(p_country_code, p_source_id, p_evidence_id, p_registration_scheme, p_source_snapshot_at, p_records, p_apply);
end
$function$;

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1425_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if has_function_privilege('service_role', 'security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean)', 'execute')
     or has_function_privilege('authenticated', 'security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean)', 'execute')
     or has_function_privilege('anon', 'security.layer1_regulatory_admit_v1(text,uuid,uuid,text,timestamptz,jsonb,boolean)', 'execute') then
    raise exception 'post-check: the L1 regulatory admission must not be callable by an API role';
  end if;
  if not has_function_privilege('service_role', 'public.svc_layer1_apply_course_regulatory_facts(text,uuid,uuid,text,timestamp with time zone,jsonb,boolean)', 'execute')
     or has_function_privilege('anon', 'public.svc_layer1_apply_course_regulatory_facts(text,uuid,uuid,text,timestamp with time zone,jsonb,boolean)', 'execute') then
    raise exception 'post-check: the service entrypoint grants changed';
  end if;
end $post$;
