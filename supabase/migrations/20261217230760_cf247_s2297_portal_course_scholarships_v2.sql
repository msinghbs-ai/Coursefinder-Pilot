-- CF-247 s2297 Portal-StudentCountryScholarships, the server read (approved by name by the Platform Admin, 27 Dec 2026 10:17 AEDT; COORD-S1 release 472 section 2:
-- S1-Build adds it beside v1 in #2608). Author of the proposal: S2-Build-UI; S1-Build numbers, tests, merges and deploys.
-- public.portal_course_scholarships_v2(p_course_id, p_country): the same list as public.portal_course_scholarships_v1, for the student's country of education.
--   No country: v1's answer unchanged, with "country": null. A country: an ISO alpha-2 code held in ref.countries, else refused (22023).
--   Each scholarship's country rule is read from both places that hold it: its own list (scholarship.scholarships.nationalities) and its active nationality
--   criteria (scholarship.criteria). A region's countries come from ref.regions and ref.countries only. Each scholarship is then one of:
--     named (the country, or a region holding it, is named), open (no country rule recorded), check (a code that is neither a held country nor a region
--     with countries held), other (only other countries named). Order: named, open, check, then other; inside each the v1 status order and name.
--   Other countries are counted and listed after the rest; none is dropped from the counts. Each part is cut at the Portal setting course_scholarships_max.
--   Every line carries its closing date and its active minimum scores (none stored = an empty list; the screen says "Minimum score not recorded").
-- v1 keeps the sign-in check (Viewer and above), the course check, the intake years and the totals; v2 calls it first.
-- Consumer API: untouched (G3): no website, Zoho or api object is read into or changed. No table, job, schedule, setting or rule value.
-- No catalogue value: no country, university, course, word list or amount. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed.
-- Replaces: nothing (v2 is beside public.portal_course_scholarships_v1, which stays as it is)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2297-portal-course-scholarships-v2-contract.spec.mjs; rolled-back database test supabase/tests/s2297_portal_course_scholarships_v2.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  -- v2 reads v1's answer (provider, intake years, totals): it is built on v1 as it is live (functiondef md5 8136a2b3, 30 Dec 2026 08:31 and 09:58)
  if (select md5(prosrc) from pg_proc where oid = 'public.portal_course_scholarships_v1(uuid)'::regprocedure) is distinct from '1644ac75fbcfd08219072d9e4271b44e' then
    raise exception 's2297 pre-flight: public.portal_course_scholarships_v1 is not the live definition v2 is built on';
  end if;
  if to_regprocedure('public.portal_course_scholarships_v1(uuid)') is null or to_regprocedure('security.portal_setting_v1(text)') is null
     or to_regclass('ref.regions') is null or to_regclass('ref.nationality_terms') is null
     or to_regprocedure('public.portal_course_scholarships_v2(uuid,text)') is not null then
    raise exception 's2297 pre-flight: v1, its setting reader or the country tables are missing, or v2 is already there';
  end if;
end $pre$;

create or replace function public.portal_course_scholarships_v2(p_course_id uuid, p_country text default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare
  v_max integer := security.portal_setting_v1('course_scholarships_max');
  v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: Melbourne calendar day (as portal_course_scholarships_v1)
  v_country text := nullif(upper(btrim(p_country)), '');
  v_base jsonb; v_items jsonb; v_counts jsonb;
begin
  -- v1 keeps the sign-in check, the course check, the intake years and the totals
  v_base := public.portal_course_scholarships_v1(p_course_id);
  if v_country is null then return v_base || jsonb_build_object('country', null); end if;
  if not exists (select 1 from ref.countries c where c.iso_alpha2 = v_country) then
    raise exception 'country not found' using errcode = '22023';
  end if;
  with fit as (
    select s.*,
           case when s.application_open_date is null and s.application_close_date is null then 'dates_not_published'
                when s.application_open_date is not null and s.application_open_date > v_today then 'opens_later'
                when s.application_close_date is not null and s.application_close_date < v_today then 'closed'
                else 'open_now' end as st,  -- fixed: the Scholarships screen's status words (as portal_course_scholarships_v1)
           coalesce(extract(year from s.study_start_date)::integer,
                    ((pg_catalog.regexp_match(coalesce(s.study_start_label, ''), '\m((19|20)[0-9]{2})\M'))[1])::integer,  -- fixed: a four-digit year (grammar)
                    s.academic_year) as yr
      from scholarship.scholarships s
     where s.provider_id = (v_base->>'provider_id')::uuid and s.lifecycle_status = 'active' and s.publication_status = 'published'
       and not exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = s.id)
       and exists (select 1 from scholarship.course_mappings m where m.scholarship_id = s.id and m.course_id = p_course_id and m.mapping_state = 'mapped')
  ), this_year as (select extract(year from v_today)::integer y
  ), yrs as (select coalesce(array_agg(x::integer), '{}') a from jsonb_array_elements_text(v_base->'course_intake_years') x
  ), lim as (
    -- the country rule from both places that hold it: the scholarship's own list and its active nationality criteria
    select f.*, (select coalesce(array_agg(distinct upper(btrim(l))) filter (where btrim(l) <> ''), '{}') from (
                   select unnest(f.nationalities) l
                   union all select unnest(k.value_codes) from scholarship.criteria k
                    where k.scholarship_id = f.id and k.criterion_type = 'nationality' and k.status = 'active') z) as codes
      from fit f, yrs, this_year t
     where f.yr is null or (cardinality(yrs.a) > 0 and f.yr = any (yrs.a)) or (cardinality(yrs.a) = 0 and f.yr >= t.y)
  ), ruled as (
    select l.*,
           case when cardinality(l.codes) = 0 then 'open'
                when v_country = any (l.codes) then 'named'
                -- a region: its countries come from ref.countries only; a region with no country held is "check"
                when exists (select 1 from unnest(l.codes) q join ref.regions r on r.code = q join ref.countries c on r.id in (c.region_id, c.subregion_id) where c.iso_alpha2 = v_country) then 'named'
                when exists (select 1 from unnest(l.codes) q where not exists (select 1 from ref.countries c where c.iso_alpha2 = q)
                               and not exists (select 1 from ref.regions r join ref.countries c on r.id in (c.region_id, c.subregion_id) where r.code = q)) then 'check'
                else 'other' end as country_fit
      from lim l
  ), ranked as (
    select r.*, row_number() over (partition by r.country_fit = 'other' order by array_position(array['named','open','check','other'], r.country_fit),
             array_position(array['open_now','opens_later','dates_not_published','closed'], r.st), lower(r.name), r.id) as n
      from ruled r
  )
  select (select jsonb_object_agg(k, (select count(*) from ruled r where r.country_fit = k)) from unnest(array['named','open','check','other']) k),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', g.id, 'name', g.name, 'audience', g.audience, 'award_value_type', g.award_value_type, 'award_percentage', g.award_percentage, 'award_amount', g.award_amount,
           'award_currency_code', g.award_currency_code, 'award_applies_to_fee_type', g.award_applies_to_fee_type, 'award_value_is_maximum', g.award_value_is_maximum,
           'study_start_label', g.study_start_label, 'application_open_date', g.application_open_date, 'application_close_date', g.application_close_date,
           'application_open_precision', g.application_open_precision, 'application_close_precision', g.application_close_precision,
           'application_required', g.application_required, 'source_url', g.source_url, 'status', g.st, 'year', g.yr,
           'earlier_year', g.yr < extract(year from v_today)::integer + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer,
           'country_fit', g.country_fit,
           'countries', (select coalesce(jsonb_agg(jsonb_build_object('code', c.iso_alpha2, 'name', c.name) order by c.name), '[]') from ref.countries c where c.iso_alpha2 = any (g.codes)),
           'regions', (select coalesce(jsonb_agg(jsonb_build_object('code', q, 'name', coalesce(split_part(t.names, '|', 1), q)) order by q), '[]')
                         from unnest(g.codes) q left join ref.nationality_terms t on t.code = q where not exists (select 1 from ref.countries c where c.iso_alpha2 = q)),
           'minimums', (select coalesce(jsonb_agg(jsonb_build_object('measure', k.value_text, 'score', k.value_number, 'text', k.human_text) order by k.value_text, k.value_number), '[]')
                          from scholarship.criteria k where k.scholarship_id = g.id and k.criterion_type = 'academic_minimum' and k.status = 'active' and k.value_number is not null)
         ) order by g.country_fit = 'other', g.n), '[]'::jsonb)
    into v_counts, v_items
    from ranked g where g.n <= v_max;
  return v_base || jsonb_build_object('country', v_country, 'country_counts', v_counts, 'shown', jsonb_array_length(v_items), 'items', v_items);
end $function$;
revoke all on function public.portal_course_scholarships_v2(uuid, text) from public, anon;
grant execute on function public.portal_course_scholarships_v2(uuid, text) to authenticated, service_role;
comment on function public.portal_course_scholarships_v2(uuid, text) is 'Portal-StudentCountryScholarships (Platform Admin, 27 Dec 2026 10:17; s2297): portal_course_scholarships_v1 for the student''s country of education.';
