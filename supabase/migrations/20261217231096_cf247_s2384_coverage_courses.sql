-- CF-247 s2384: the server read of UI-CoverageToCourses (Platform Admin named approval, 1 Jan 2027 09:26; COORD-S1 release 670 section 2): the courses behind one number of Coverage & completeness.
--   * public.admin_coverage_courses_v1(p_args): one page of courses for a course group, a field and a count of the screen (missing, one short, or the same two of the priority checks), for the providers
--     named (all when none is named), and for one reason when asked. Its total is the number the screen shows when nothing changed between the two reads.
--   * The courses, the seven tests and the three priority checks are those of the coverage section (security.admin_course_delivery_v1); the reasons are those of security.admin_coverage_reasons_v1.
--     The database test compares every provider, field and reason with both reads.
--   * Each course: its code, the reason, the page checked and when. A priority check can fail on a course that holds a value: its reason is value_held.
-- Reads only. No value, setting, job, frozen API or existing function changes. No university, course or field value is written here.
-- Replaces: nothing (new functions beside the coverage reads)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2384-coverage-courses-contract.spec.mjs; rolled-back database test supabase/tests/s2384_coverage_courses.sql

set local lock_timeout = '10s';  -- fixed: lock wait of this file

do $pre$
begin
  if to_regprocedure('security.admin_coverage_reasons_v1()') is null then
    raise exception 'CF-247 s2384: the coverage reasons read (s2324) is not live; nothing changed';
  end if;
end $pre$;

create function security.admin_coverage_courses_v1(p_args jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb); v_scope text := a->>'scope'; v_field text := a->>'field'; v_count text := coalesce(a->>'count', 'missing'); v_reason text := nullif(a->>'reason', '');
  v_find text := lower(nullif(btrim(a->>'find'), '')); v_ids uuid[]; v_i int; v_c int; v_lim int; v_off int; v_rank int := coalesce(security.current_role_rank(), 0);
begin
  if auth.uid() is null or v_rank < 3 then  -- the coverage section's own rank
    raise exception using errcode = '42501', message = 'Access to this report section is not permitted';
  end if;
  begin
    if jsonb_typeof(a->'provider_ids') = 'array' then select coalesce(array_agg(x::uuid), '{}') into v_ids from jsonb_array_elements_text(a->'provider_ids') x; end if;
    v_lim := least(greatest(coalesce((a->>'limit')::int, 50), 1), 200);  -- fixed: page size bounds of the screen
    v_off := greatest(coalesce((a->>'offset')::int, 0), 0);
  exception when invalid_text_representation or numeric_value_out_of_range then
    raise exception 'INVALID_INPUT: provider_ids are ids; limit and offset are numbers' using errcode = '22023';
  end;
  -- the place of the field in the seven tests and in the three priority checks, in the order of the coverage section
  select x.i, x.c into v_i, v_c from (values ('description',1,null), ('official_link',2,1), ('fees',3,2), ('intakes',4,3), ('entry',5,null), ('english',6,null), ('scholarships',7,null)) x(field, i, c) where x.field = v_field;
  if v_scope is null or v_scope not in ('international', 'dashboard') or v_i is null then raise exception 'INVALID_INPUT: unknown course group or field' using errcode = '22023'; end if;
  if v_count not in ('missing', 'one_short', 'priority_missing', 'priority_one_short') or (v_count like 'priority%' and v_c is null) then raise exception 'INVALID_INPUT: unknown count for this field' using errcode = '22023'; end if;
  if v_reason is not null and v_reason not in ('not_published', 'not_fetched', 'held', 'withdrawn', 'value_held') then raise exception 'INVALID_INPUT: unknown reason' using errcode = '22023'; end if;
  return (
  with params as (select (extract(year from (now() at time zone 'Australia/Melbourne'))::integer
          + coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.intake_reporting_year_ahead'), 1)::integer) as yr, (now() at time zone 'Australia/Melbourne')::date as today),
  base as materialized (  -- the courses, the seven tests and the two priority tests of the coverage section
    select c.id, c.provider_id, p.display_name as provider, coalesce(c.display_title, c.canonical_title) as course, c.course_code, q.yr,
      array[nullif(btrim(c.description), '') is not null,
        exists (select 1 from catalogue.course_links x where x.course_id=c.id and x.link_type='official_course'
           and x.status='active' and (x.audience='international' or x.audience is null) and x.url ~* '^https?://'
           and (x.valid_from is null or x.valid_from<=q.today) and (x.valid_to is null or x.valid_to>=q.today)),
        exists (select 1 from catalogue.course_fees x where x.course_id=c.id and x.status='active' and x.fee_year=q.yr),
        exists (select 1 from catalogue.course_intakes x where x.course_id=c.id and x.status='active' and x.intake_year=q.yr and x.start_date is not null),
        exists (select 1 from catalogue.course_entry_requirements x where x.course_id=c.id and x.status='active'),
        exists (select 1 from catalogue.course_english_requirements x where x.course_id=c.id and x.status='active'),
        exists (select 1 from search.course_documents x where x.course_id=c.id and x.has_scholarship)] as has,
      exists (select 1 from catalogue.course_fees x where x.course_id=c.id and x.status='active' and x.fee_type='provider_current_tuition' and x.audience='international'
         and x.fee_year=q.yr and x.amount>0 and x.currency_code=co.default_currency_code and x.basis is not null and x.evidence_id is not null) as priority_fee,
      exists (select 1 from catalogue.course_intakes x where x.course_id=c.id and x.status='active' and x.intake_year=q.yr
         and x.start_date>=make_date(q.yr,1,1) and x.start_date<make_date(q.yr+1,1,1) and x.evidence_id is not null) as priority_intake
    from catalogue.courses c
    join catalogue.providers p on p.id=c.provider_id
    join ref.provider_types pt on pt.id=p.provider_type_id
    join ref.countries co on co.id=p.country_id
    cross join params q
    where co.student_search_enabled and co.course_ingestion_enabled and pt.code in ('university','university_college')
      and c.lifecycle_status='active' and p.lifecycle_status='active'
      and (v_ids is null or c.provider_id = any (v_ids))
      and case v_scope when 'dashboard' then pt.code='university' else c.open_to_international is true end
  ),
  tested as (select b.*, array[b.has[2], b.priority_fee, b.priority_intake] as core from base b),
  gap as materialized (select t.id, t.provider_id, t.provider, t.course, t.course_code, t.yr, t.has[f.i] as holds, f.i, f.field, f.absence, f.yearly from tested t
    join (values ('description','description',false,1), ('official_link','official_url',false,2), ('fees','fees',true,3), ('intakes','intakes',true,4),
                 ('entry','entry_requirements',false,5), ('english','english',false,6), ('scholarships','scholarships',false,7)) f(field, absence, yearly, i) on f.i = v_i
    where case v_count when 'missing' then not t.has[v_i]
                       when 'one_short' then not t.has[v_i] and cardinality(array_positions(t.has, true)) = 6
                       when 'priority_missing' then not t.core[v_c]
                       else not t.core[v_c] and cardinality(array_positions(t.core, true)) = 2 end),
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
    select g.*, h.course_id is not null as waits,
      (select y.evidence_id from pipeline.coverage_course_pages y where y.course_id=g.id and y.status='bound' and y.evidence_id is not null) as bound_copy,  -- a copy of the course's own page
      (select y.evidence_id from pipeline.course_page_cycle_state y where y.course_id=g.id and y.evidence_id is not null) as cycle_copy,
      case when g.holds then 'value_held'
           when d.course_id is not null then 'withdrawn'
           when h.course_id is not null or (l.outcome='held' and l.source_kind in ('d74_batch','bulk_admit','validator_outcome')) then 'held'  -- a value reached a check; a reader or a capture that found nothing did not
           when l.outcome='absent_on_page' then 'not_published'
           when l.outcome is null and a.course_id is not null then 'not_published'
           else 'not_fetched' end as why,
      coalesce(l.last_checked_at, a.classified_at) as checked_at, coalesce(l.evidence_id, a.evidence_id) as checked_copy
    from gap g
    left join pipeline.field_check_ledger l on l.course_id=g.id and l.field=g.field and l.reporting_year=g.yr
    left join pipeline.course_field_absence a on a.course_id=g.id and a.field=g.absence and a.resolved_at is null
         and a.absence_class in ('not_published_for_year','not_on_this_page','explicitly_not_stated') and (a.reporting_year=g.yr or (a.reporting_year is null and not g.yearly))
    left join down d on d.course_id=g.id and d.i=g.i
    left join person h on h.course_id=g.id and h.i=g.i
  ),
  kept as materialized (select t.* from told t where (v_reason is null or t.why = v_reason)
    and (v_find is null or position(v_find in lower(t.course)) > 0 or position(v_find in lower(coalesce(t.course_code, ''))) > 0)),
  page as materialized (select k.* from kept k order by k.provider, k.course, k.id limit v_lim offset v_off)
  select jsonb_build_object('scope', v_scope, 'field', v_field, 'count', v_count, 'reason', v_reason, 'yr', (select q.yr from params q),
    'measured_at', to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'), 'total', (select count(*) from kept), 'limit', v_lim, 'offset', v_off,
    'can_edit', v_rank >= 3,  -- fixed: the rank public.admin_course_edit asks for
    'items', coalesce((select jsonb_agg(jsonb_build_object('course_id', p.id, 'course', p.course, 'code', p.course_code, 'provider_id', p.provider_id, 'provider', p.provider, 'reason', p.why,
        'waits_for_person', p.waits, 'page_stored', coalesce(p.bound_copy, p.cycle_copy) is not null, 'checked_at', p.checked_at,
        'check_again', p.why='not_published' and exists (select 1 from pipeline.evidence_artifacts e where e.storage_path is not null and e.captured_at>p.checked_at and e.id in (p.bound_copy, p.cycle_copy)),
        'page_url', case when e.source_url ~* '^https?://' then e.source_url end, 'page_captured_at', e.captured_at) order by p.provider, p.course, p.id)
      from page p left join pipeline.evidence_artifacts e on e.id = coalesce(p.checked_copy, p.bound_copy, p.cycle_copy)), '[]'::jsonb))
  );
end $function$;
comment on function security.admin_coverage_courses_v1(jsonb) is 'CF-247 s2384 UI-CoverageToCourses: the courses behind one number of Coverage & completeness (rank 3 and above); reads only';

create function public.admin_coverage_courses_v1(p_args jsonb) returns jsonb
language sql stable set search_path to '' set statement_timeout to '20s'  -- fixed: the time limit of the coverage reads
as $function$
  select security.admin_coverage_courses_v1(p_args);
$function$;
comment on function public.admin_coverage_courses_v1(jsonb) is 'CF-247 s2384 UI-CoverageToCourses: the screen''s read of security.admin_coverage_courses_v1';

revoke all on function security.admin_coverage_courses_v1(jsonb), public.admin_coverage_courses_v1(jsonb) from public, anon;
grant execute on function security.admin_coverage_courses_v1(jsonb) to authenticated;
grant execute on function public.admin_coverage_courses_v1(jsonb) to authenticated, service_role;
