-- CF-247 s1799 (S1-Admin-UI, 7 Dec 2026; Platform Admin 21:53 AEDT via COORD-20261207-413 and -414): "Because India and Nepal some
--   provider are adhered to global qualifications like IB and students needs qualification for those. If source country is selected all
--   global qualifications should be displayed in admin ui view."
--   public.admin_aer_global_qualifications_v1(p_provider uuid, p_country text default null, p_course uuid default null) returns, for one
--   provider, its global qualification requirements (catalogue.provider_qualification_requirements, status active or proposed; inactive rows
--   are left out) with the reference label, family and awarding body from ref.aer_qualifications, and for the chosen student's country
--   whether each one applies:
--   - 'yes' when applicability is 'global' or 'all' with no country list, or the country is in applicable_countries;
--   - 'no' when the row names its countries (applicable_countries not empty) and this country is not among them, with the reason;
--   - 'unconfirmed' when applicability is 'unresolved' (the reader has not yet recorded which countries it covers; COORD-412 part three).
--   With p_course: the course's own rows and the university-wide rows (course_id null). Without: the university-wide rows, and a count of
--   course-level rows held for the provider. Also: the student's-country list the Admin pickers can offer (every country with an active
--   entry-matrix row, any provider, with its name; s930 live lookup).
--   Signed in with any StudySearch role (rank 1, the same as the admin_aer reads); executable by signed-in users, not by anon; read only.
-- Replaces: nothing (new read beside admin_aer; the admin_aer actions are unchanged).
-- Retires: nothing.
-- One read function and its component register row. No table, setting, job or write path. Nothing dropped or deleted. Consumer APIs
-- untouched (G3).

create or replace function public.admin_aer_global_qualifications_v1(p_provider uuid, p_country text default null, p_course uuid default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_rank integer := coalesce(security.current_role_rank(), 0);
  v_cc text := upper(nullif(btrim(coalesce(p_country, '')), ''));
begin
  if auth.uid() is null or v_rank < 1 then -- fixed: any assigned StudySearch role reads, as admin_aer
    raise exception 'assigned StudySearch role required' using errcode = '42501';
  end if;
  if p_provider is null then
    raise exception 'INVALID_INPUT: provider required' using errcode = '22023';
  end if;
  if v_cc is not null and v_cc !~ '^[A-Z]{2}$' then
    raise exception 'INVALID_INPUT: country must be a two-letter code' using errcode = '22023';
  end if;

  return (
    with q as (
      select r.id, r.qualification_code, r.qualification_label, r.applicability, coalesce(r.applicable_countries, '{}'::text[]) countries,
             r.level_label, r.min_grade, r.min_value, r.grade_scale, r.conditions, r.status, r.course_id, r.course_label,
             r.source_url, left(r.quote, 300) quote, r.confidence, r.updated_at,
             a.name ref_name, a.family, a.awarding_body,
             case
               when cardinality(coalesce(r.applicable_countries, '{}'::text[])) > 0 then
                 case when v_cc is null then 'listed' when v_cc = any (r.applicable_countries) then 'yes' else 'no' end
               when lower(coalesce(r.applicability, '')) in ('global', 'all') then 'yes'
               else 'unconfirmed'
             end applies
        from catalogue.provider_qualification_requirements r
        left join ref.aer_qualifications a on a.code = r.qualification_code
       where r.provider_id = p_provider and r.status in ('active', 'proposed')
         and (case when p_course is null then r.course_id is null else (r.course_id is null or r.course_id = p_course) end)
    )
    select jsonb_build_object(
      'observed_at', now(),
      'provider_id', p_provider,
      'provider_name', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = p_provider),
      'country', v_cc,
      'country_name', (select c.name from ref.countries c where c.iso_alpha2 = v_cc),
      'course_id', p_course,
      'course_rows_elsewhere', case when p_course is null then (select count(*) from catalogue.provider_qualification_requirements r
                                 where r.provider_id = p_provider and r.course_id is not null and r.status in ('active', 'proposed')) end,
      'counts', jsonb_build_object('yes', (select count(*) from q where applies = 'yes'), 'no', (select count(*) from q where applies = 'no'),
                                   'unconfirmed', (select count(*) from q where applies = 'unconfirmed'), 'listed', (select count(*) from q where applies = 'listed')),
      'rows', coalesce((select jsonb_agg(jsonb_build_object(
                 'id', q.id, 'code', q.qualification_code, 'label', coalesce(q.ref_name, q.qualification_label, q.qualification_code),
                 'printed_label', q.qualification_label, 'family', q.family, 'awarding_body', q.awarding_body,
                 'level', q.level_label, 'min_grade', q.min_grade, 'min_value', q.min_value, 'scale', q.grade_scale,
                 'no_printed_minimum', coalesce((q.conditions->>'no_printed_minimum')::boolean, false),
                 'subject_minimums', case when jsonb_typeof(q.conditions->'subject_minimums') = 'array' then q.conditions->'subject_minimums' else '[]'::jsonb end,
                 'status', q.status, 'applicability', q.applicability, 'applicable_countries', to_jsonb(q.countries), 'applies', q.applies,
                 'reason', case q.applies
                             when 'no' then 'The provider lists this qualification only for ' || array_to_string(q.countries, ', ') || '.'
                             when 'unconfirmed' then 'Which countries this applies to is not yet read from the provider''s page.'
                             when 'listed' then 'Listed for ' || array_to_string(q.countries, ', ') || '.'
                           end,
                 'course_id', q.course_id, 'course_label', q.course_label, 'source_url', q.source_url, 'quote', q.quote,
                 'confidence', q.confidence, 'updated_at', q.updated_at)
               order by case q.applies when 'yes' then 0 when 'listed' then 1 when 'unconfirmed' then 2 else 3 end,
                        q.course_id nulls last, coalesce(q.family, q.qualification_label), q.qualification_code, q.level_label nulls first) from q), '[]'::jsonb),
      'countries', coalesce((select jsonb_agg(jsonb_build_object('code', x.cc, 'name', coalesce(c.name, x.cc)) order by coalesce(c.name, x.cc))
                     from (select distinct m.country_code cc from catalogue.provider_entry_matrix m where m.status = 'active' and m.country_code ~ '^[A-Z]{2}$') x
                     left join ref.countries c on c.iso_alpha2 = x.cc), '[]'::jsonb)
    )
  );
end $function$;

comment on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) is
  'CF-247 s1799 (COORD-20261207-413): a provider''s global qualification requirements (IB, Cambridge, Pearson, AP and others) and, for the chosen student''s country, whether each applies (yes, no with reason, or not yet confirmed). Any StudySearch role; read only.';
revoke all on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) from public, anon;
grant execute on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_aer_global_qualifications_v1', 'Catalogue', 'Entry requirements', 'Signed read of a provider''s global qualification requirements and whether each applies to a student''s country (COORD-413)', 'active', 's1799', 'COORD-20261207-413')
on conflict do nothing;
