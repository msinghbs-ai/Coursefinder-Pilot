-- CF-247 s1845 (8 Dec 2026, S1-Portal; COORD-20261208-464: Platform Admin decisions given in the COORD chat at 14:30 on 8 Dec). Portal reads only.
-- (1) D-FB-SCHOL (88 register items, "scholarship details not shown with the course"): scholarships appear in Course details as "Scholarships at
--     this university", filtered to those open to the course's level and intake, read live from the scholarship tables. New read
--     public.portal_course_scholarships_v1(course): the provider's published scholarships (not blocked at Layer 4) that are mapped to the course
--     (scholarship.course_mappings, mapping_state mapped: built from each scholarship's level, field and course scopes), and, for intake, a
--     scholarship that states a year (its study start date, else a year in its intake label, else its academic year) only when the course has an
--     intake in that year (when the course has no dated intake, this year or later); one stating no year is kept. Open now first, then opening
--     later, dates not published, closed. The list size is a new setting, portal.course_scholarships_max (G2).
-- (2) D-FB-CAREER (13 items): career outcomes stay university-level; when the course's own cohort (UG, PGC, PGR) has no employment or salary rows at
--     the provider, the all-graduates (ALL) rows are shown, else the provider's other cohort, so the section is not empty when the university
--     publishes results. Each row already carries its cohort; the Portal labels it "University-wide (all graduates)" with the source and years.
-- Guards: portal.course_detail_v1 is md5-checked first and its one edit must be found exactly once. G1: no job. G2: the list size is a setting;
-- the Melbourne calendar day, the rank floor and the status words are marked fixed. G3: no consumer object (the website and Zoho reads are not
-- touched; the Portal reads its own server reads). No spend. No reader or container build. Nothing is dropped or deleted.
-- Replaces: portal.course_detail_v1 as live (prosrc md5 d32a9484be026516b978e291601aba73): the career-outcome cohort choice
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'course_scholarships_max', 'Course details: scholarships listed',
   'How many scholarships the "Scholarships at this university" list in Course details shows (open now first). The count of all that fit is said beside it.',
   'number', to_jsonb(20), 5, 100, 'scholarships', 6021, 'Portal', 'public.portal_course_scholarships_v1', 'CF-247 s1845 (COORD-20261208-464, D-FB-SCHOL)')
on conflict do nothing;

create or replace function public.portal_course_scholarships_v1(p_course_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare
  v_max integer := security.portal_setting_v1('course_scholarships_max');
  v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: Melbourne calendar day (as portal_scholarships_v1)
  v_this_year integer := extract(year from (now() at time zone 'Australia/Melbourne'))::integer;  -- fixed: the same day's year
  v_provider uuid; v_provider_name text; v_years integer[]; v_provider_total integer; v_total integer; v_items jsonb;
begin
  perform security.portal_rank_v1(1);  -- fixed: Viewer and above
  if v_max is null then raise exception 'setting portal.course_scholarships_max is missing' using errcode = '22023'; end if;
  if p_course_id is null or not portal.course_in_scope_v1(p_course_id) then
    raise exception 'course not found' using errcode = 'P0002';
  end if;
  select c.provider_id, coalesce(nullif(p.display_name, ''), p.canonical_name) into v_provider, v_provider_name
    from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = p_course_id;
  -- the years of the course's intakes from this year on (a dated intake, a stated year, or a month at its next occurrence: s1800's helper)
  select coalesce(array_agg(distinct y order by y) filter (where y is not null), '{}') into v_years
    from (select extract(year from portal.intake_next_key_v1(i.intake_label, i.intake_year, i.start_date, v_today))::integer y
            from catalogue.course_intakes i where i.course_id = p_course_id and i.status = 'active') t
   where y >= v_this_year;
  with pub as (
    select s.id, s.name, s.audience, s.award_value_type, s.award_percentage, s.award_amount, s.award_currency_code, s.award_applies_to_fee_type,
           s.award_value_is_maximum, s.study_start_label, s.application_open_date, s.application_close_date, s.application_open_precision,
           s.application_close_precision, s.application_required, s.source_url,
           case when s.application_open_date is null and s.application_close_date is null then 'dates_not_published'
                when s.application_open_date is not null and s.application_open_date > v_today then 'opens_later'
                when s.application_close_date is not null and s.application_close_date < v_today then 'closed'
                else 'open_now' end as status,  -- fixed: the Scholarships screen's status words (portal_scholarships_v1)
           coalesce(extract(year from s.study_start_date)::integer,
                    ((pg_catalog.regexp_match(coalesce(s.study_start_label, ''), '\m((19|20)[0-9]{2})\M'))[1])::integer,  -- fixed: a four-digit year (grammar)
                    s.academic_year) as yr
      from scholarship.scholarships s
     where s.provider_id = v_provider and s.lifecycle_status = 'active' and s.publication_status = 'published'
       and not exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = s.id)
  ), fit as (
    select pub.* from pub
     where exists (select 1 from scholarship.course_mappings m where m.scholarship_id = pub.id and m.course_id = p_course_id and m.mapping_state = 'mapped')
       and (pub.yr is null
            or (cardinality(v_years) > 0 and pub.yr = any (v_years))
            or (cardinality(v_years) = 0 and pub.yr >= v_this_year))
  ), shown as (
    select fit.* from fit
     order by case fit.status when 'open_now' then 1 when 'opens_later' then 2 when 'dates_not_published' then 3 else 4 end, lower(fit.name), fit.id
     limit v_max
  )
  select (select count(*) from pub), (select count(*) from fit),
         coalesce((select jsonb_agg(to_jsonb(g) - 'yr' order by case g.status when 'open_now' then 1 when 'opens_later' then 2 when 'dates_not_published' then 3 else 4 end, lower(g.name), g.id)
                     from shown g), '[]'::jsonb)
    into v_provider_total, v_total, v_items;
  return jsonb_build_object('provider_id', v_provider, 'provider_name', v_provider_name, 'course_intake_years', to_jsonb(v_years),
                            'provider_total', v_provider_total, 'total', v_total, 'shown', jsonb_array_length(v_items), 'items', v_items);
end $f$;
comment on function public.portal_course_scholarships_v1(uuid) is
  'CF-247 s1845 (D-FB-SCHOL): Course details "Scholarships at this university": the provider''s published scholarships mapped to the course, kept when they state no year or a year the course has an intake in. Read only; Viewer and above.';
revoke all on function public.portal_course_scholarships_v1(uuid) from public, anon;
grant execute on function public.portal_course_scholarships_v1(uuid) to authenticated, service_role;

do $do$
declare
  v_src text := (select prosrc from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure);
  v_def text := pg_get_functiondef('portal.course_detail_v1(uuid)'::regprocedure);
  v_old text := $o$and m.category in ('employment', 'salary') and o.source_cohort_code = v_cohort),$o$;
  v_new text := $n$and m.category in ('employment', 'salary')
                           and o.source_cohort_code = (select o2.source_cohort_code from catalogue.provider_outcomes o2 join ref.outcome_metrics m2 on m2.id = o2.metric_id
                                                        where o2.provider_id = r.prov_id and o2.status = 'current' and o2.external_study_area_id is null
                                                          and m2.category in ('employment', 'salary')
                                                        order by case o2.source_cohort_code when v_cohort then 0 when 'ALL' then 1 else 2 end, o2.source_cohort_code
                                                        limit 1)),  /* s1845 (D-FB-CAREER): the course's cohort, else all graduates, else the provider's other cohort */$n$;
begin
  if md5(v_src) <> 'd32a9484be026516b978e291601aba73' then
    raise exception 's1845: portal.course_detail_v1 is not the expected live body (md5 %)', md5(v_src);
  end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1845: the career-outcome cohort clause is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);
end $do$;

-- read back
do $chk$
declare v jsonb;
begin
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'portal' and key = 'course_scholarships_max') then
    raise exception 's1845: setting missing';
  end if;
  if (select prosrc from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure) not like '%s1845 (D-FB-CAREER)%' then
    raise exception 's1845: career edit not applied';
  end if;
end $chk$;
