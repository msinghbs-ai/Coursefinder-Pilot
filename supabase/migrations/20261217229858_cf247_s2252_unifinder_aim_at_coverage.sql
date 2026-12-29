-- CF-247 s2252 UniFinder-AimAtCoverage: UniFinder chooses from what the catalogue lacks today, and can be aimed at one university and field (COORD-S1
-- release 426 §3; order of 428 §4 and S1-BUILD-2-STANDING-ORDER.md item 3; author lane S1-Build-2; S1-Build numbers, merges and deploys). General engine
-- change: no screen, no frozen API, no setting, no job, no run started, nothing deleted.
-- Read live on 29 Dec 2026: security.unifinder_candidates_v1 takes its groups from pipeline.gap_register, last written on 20 December, largest group 37;
-- the largest groups of courses that lack a value today and have a stored page to read hold hundreds of courses, most of them absent from that list.
--   (1) security.unifinder_candidates_v2(limit, university, field): one row per university and field, counted from the catalogue when it is asked:
--       - an active course not closed to international students lacks fees (no active provider fee of the reporting year), intakes (no active dated start
--         of the reporting year), english or entry (no active row); a university with no published scholarship lacks scholarships;
--       - with no university named, only the countries the pipeline works on (setting d74.countries, as the admission candidates): a draft for another
--         country could not be admitted. A university named is taken from any country;
--       - readable_gaps are those whose course has a bound page with a stored copy whose text is read, and is not known to lack the field on that page (the
--         three absence classes the page sample leaves out): what a run can sample and an authored rule could fill. A group with none is not offered;
--       - groups with no switched-on version of that field come first, then the largest; ties by id;
--       - a group already tried within unifinder.retry_hours waits, unless the cause of its gap changed since (as before). A group named by the caller,
--         university and field both, does not wait; pages that failed before on unchanged bytes are still left out by the run.
--   (2) security.unifinder_run_v2(university, field): the runner as it is, over those candidates. Both arguments are optional. An unknown university or a
--       field with no active module (pipeline.module_registry) is refused by name. The daily cap, the sample, the pages, the model lane, the submit and the receipt are
--       unchanged; the receipt also names what the caller asked for.
--   (3) security.unifinder_candidates_v1(limit) and security.unifinder_run_v1() keep their names and answers and call the new ones with nothing named, so
--       no caller changes and no second list remains.
-- pipeline.gap_register is no longer read by UniFinder; it is not changed or dropped.
-- Replaces: the bodies of security.unifinder_candidates_v1 (md5 16c77a09) and security.unifinder_run_v1 (md5 27fc6699)
-- Retires: UniFinder's use of pipeline.gap_register
-- Guards: tests/uat/cf-247-s2252-unifinder-aim-at-coverage-contract.spec.mjs; rolled-back database test supabase/tests/s2252_unifinder_aim_at_coverage.sql and s2252_unifinder_named_run.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.unifinder_candidates_v1(integer)'::regprocedure)) is distinct from '16c77a097cfd59be250c66d889f45180' then
    raise exception 's2252 pre-flight: security.unifinder_candidates_v1 is not the live definition this change replaces'; end if;
  if md5(pg_get_functiondef('security.unifinder_run_v1()'::regprocedure)) is distinct from '27fc6699da6945e339efe270d298044b' then
    raise exception 's2252 pre-flight: security.unifinder_run_v1 is not the live definition this change replaces'; end if;
end $pre$;

create or replace function security.unifinder_candidates_v2(p_limit integer, p_provider uuid default null, p_field text default null)
returns table(provider_id uuid, field text, readable_gaps bigint, open_gaps bigint, switched_on boolean)
language sql
stable security definer
set search_path to ''
as $function$
  with yr as materialized (select security.d74_reporting_year_v1() y),
  unis as materialized (  -- nothing named: the countries the pipeline works on (setting d74.countries, as the admission candidates); a named university: any country
    select p.id from catalogue.providers p join ref.countries k on k.id = p.country_id
     where case when p_provider is not null then p.id = p_provider
                else p.lifecycle_status = 'active'
                     and k.iso_alpha2 = any (array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)))) end),
  course as materialized (  -- readable: a bound page whose stored copy has its text read, which is what a run can sample
    select c.id, c.provider_id, coalesce(g.status = 'bound' and g.evidence_id is not null
             and exists (select from pipeline.reader_job_results x where x.evidence_id = g.evidence_id and x.route = 'page_text_v1' and x.status = 'ok'), false) readable
      from unis join catalogue.courses c on c.provider_id = unis.id left join pipeline.coverage_course_pages g on g.course_id = c.id
     where c.lifecycle_status = 'active' and c.open_to_international is not false),
  lacks as (
    select c.id, c.provider_id, 'fees' field, c.readable from course c
     where (p_field is null or p_field = 'fees')
       and not exists (select from catalogue.course_fees f where f.course_id = c.id and f.fee_year = (select y from yr) and f.status = 'active' and f.fee_type ~ '^provider_current_')
    union all
    select c.id, c.provider_id, 'intakes', c.readable from course c
     where (p_field is null or p_field = 'intakes')
       and not exists (select from catalogue.course_intakes i where i.course_id = c.id and i.intake_year = (select y from yr) and i.status = 'active' and i.start_date is not null)
    union all
    select c.id, c.provider_id, 'english', c.readable from course c
     where (p_field is null or p_field = 'english')
       and not exists (select from catalogue.course_english_requirements e where e.course_id = c.id and coalesce(e.status, 'active') = 'active')
    union all
    select c.id, c.provider_id, 'entry', c.readable from course c
     where (p_field is null or p_field = 'entry')
       and not exists (select from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
    union all
    select null::uuid, c.provider_id, 'scholarships', bool_or(c.readable) from course c
     where (p_field is null or p_field = 'scholarships')
       and not exists (select from scholarship.scholarships s where s.provider_id = c.provider_id and s.publication_status = 'published')
     group by c.provider_id),
  per as (  -- a course known to lack the field on its page is still open, but not readable: the page sample leaves it out too (security.field_sample_pick_v1)
    select l.provider_id, l.field, count(*) filter (where l.readable and not exists (
             select from pipeline.course_field_absence a where a.course_id = l.id and a.resolved_at is null
                and (a.field = l.field or (l.field = 'entry' and a.field = 'entry_requirements'))
                and a.absence_class in ('not_on_this_page', 'explicitly_not_stated', 'not_published_for_year'))) readable_gaps,  -- fixed: the absence classes the sample leaves out
           count(*) open_gaps from lacks l group by l.provider_id, l.field)
  select per.provider_id, per.field, per.readable_gaps, per.open_gaps, m.switched_on
    from per
   cross join lateral (select exists (select from pipeline.mapping_module_state s
                                       where s.provider_id = per.provider_id and s.module = per.field and s.active_version is not null) switched_on) m
   where per.readable_gaps > 0
     and ((p_provider is not null and p_field is not null)
          or not exists (select from pipeline.unifinder_runs u where u.provider_id = per.provider_id and u.field = per.field
                           and u.created_at > now() - make_interval(hours => security.pipeline_num_v1('unifinder.retry_hours', 24)::int)
                           and coalesce(security.gap_cause_changed_at_v1(per.provider_id, per.field), '-infinity'::timestamptz) <= u.created_at))
   order by m.switched_on, per.readable_gaps desc, per.provider_id, per.field
   limit greatest(coalesce(p_limit, 1), 1)
$function$;
comment on function security.unifinder_candidates_v2(integer, uuid, text) is
  'CF-247 s2252: the universities and fields UniFinder should author for, counted from live coverage: no switched-on version first, then the most courses with a stored page and no value. Reads only.';

do $s2252$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.unifinder_run_v1()'::regprocedure);
  o := $o$FUNCTION security.unifinder_run_v1()$o$;
  n := $n$FUNCTION security.unifinder_run_v2(p_provider uuid DEFAULT NULL::uuid, p_field text DEFAULT NULL::text)$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2252: name not found once'; end if;
  d := replace(d, o, n);
  o := $o$  if v_lane ? 'refused' then return jsonb_build_object('refused', v_lane->>'refused'); end if;$o$;
  n := $n$  -- s2252: what the caller named, checked first
  if p_field is not null and not exists (select from pipeline.module_registry m where m.module = p_field and m.state = 'active') then
    return jsonb_build_object('refused', 'UNIFINDER_FIELD_NOT_AUTHORED', 'field', p_field);
  end if;
  if p_provider is not null and not exists (select from catalogue.providers x where x.id = p_provider) then
    return jsonb_build_object('refused', 'UNIFINDER_PROVIDER_NOT_FOUND', 'provider_id', p_provider);
  end if;
  if v_lane ? 'refused' then return jsonb_build_object('refused', v_lane->>'refused'); end if;$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2252: lane check not found once'; end if;
  d := replace(d, o, n);
  o := $o$security.unifinder_candidates_v1(security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * 5) loop$o$;
  n := $n$security.unifinder_candidates_v2(security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * 5, p_provider, p_field) loop$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2252: candidates not found once'; end if;
  d := replace(d, o, n);
  o := $o$'submit', v_sub - 'mappings', 'spent_today', v_spent));$o$;
  n := $n$'submit', v_sub - 'mappings', 'spent_today', v_spent,
          'named', jsonb_strip_nulls(jsonb_build_object('provider_id', p_provider, 'field', p_field))));$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2252: receipt not found once'; end if;
  execute replace(d, o, n);
end $s2252$;
comment on function security.unifinder_run_v2(uuid, text) is
  'CF-247 s2252: one UniFinder run over live coverage, optionally for one university and one field. Drafts only; nothing is switched on.';

create or replace function security.unifinder_candidates_v1(p_limit integer)
returns table(provider_id uuid, field text, open_gaps bigint)
language sql
stable security definer
set search_path to ''
as $function$
  select v.provider_id, v.field, v.readable_gaps from security.unifinder_candidates_v2(p_limit) v  -- s2252: one list, from live coverage
$function$;

create or replace function security.unifinder_run_v1()
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select security.unifinder_run_v2(null, null)  -- s2252
$function$;

revoke all on function security.unifinder_candidates_v2(integer, uuid, text), security.unifinder_run_v2(uuid, text),
                       security.unifinder_candidates_v1(integer), security.unifinder_run_v1() from public, anon, authenticated, service_role;

do $post$
begin
  if exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'security' and p.proname like 'unifinder\_%' and p.prosrc like '%gap_register%') then
    raise exception 's2252 read-back: a UniFinder function still reads the gap register'; end if;
  if (select prosrc from pg_proc where oid = 'security.unifinder_run_v2(uuid,text)'::regprocedure) not like '%unifinder.daily_cap_usd%' then
    raise exception 's2252 read-back: the runner lost its daily cap'; end if;
end $post$;
