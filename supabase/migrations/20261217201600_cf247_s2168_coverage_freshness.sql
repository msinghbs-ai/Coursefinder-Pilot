-- CF-247 s2168 Engine-CoverageFreshness: Coverage & completeness shows a university's result the same hour, and counts a fee or a start date only
-- under the reporting-year rule (COORD-S1 release 149 item 2 and release 150, P0 telemetry, 24 Dec 2026 03:46 and 04:10 AEDT).
--   * Fault 1 (release 149, live 24 Dec 2026 04:00 AEDT). security.course_coverage_build_v1 rebuilds the providers whose coverage rows are oldest,
--     a batch at a time, so a value written by Admit now, an archive or a governed writer shows only when the provider's turn comes (rows up to
--     2 days old; La Trobe fees written 23 Dec 20:35 still shown as missing). Item 1 (the batch, a setting) was changed on 24 Dec 04:23 to restore
--     a full refresh within about 3 hours; this migration is item 2.
--   * Fault 2 (release 150, live 24 Dec 2026 04:10 AEDT). provider_tuition counts any active provider tuition row as admitted (an earlier-year fee
--     shows as admitted), intakes counts any active intake row (an undated label shows as admitted), deadline counts a deadline of any year.
--     security.field_closure_admitted_v1 and security.gap_closure_summary_v1 count only the reporting year (security.d74_reporting_year_v1).
--   * Fix:
--       - pipeline.course_coverage_marks: an append-only mark per provider written since its last coverage build (no update, so writers never wait
--         on each other for a mark). Marked by statement triggers on the four tables governed writers write (catalogue.course_fees,
--         course_intakes, course_links, course_english_requirements; insert, update, delete), by a row trigger on pipeline.course_archives (an
--         archive applied or restored) and by a row trigger on pipeline.admit_now_units when a unit settles (finished_at set).
--       - security.course_coverage_build_v1 takes the marked providers first in its chunk (then the oldest, as before), and settles exactly the
--         marks it read before reading the chunk's values (a later mark waits for the next run). Two runs an hour (2,32), so a written provider
--         shows within the hour.
--       - The same build counts provider_tuition only for an active international provider tuition row of the reporting year, intakes only for an
--         active intake row of the reporting year with a start date, and deadline only for a reporting-year deadline. A value held outside the
--         rule is its own state, never admitted: other_year (a fee of another year or audience, a dated start or a deadline of another year) or
--         undated (an intake row with no start date).
--       - security.coverage_completeness_state maps other_year to stale and undated to ambiguous (both already shown by the screen).
--   * Live definitions edited (read 24 Dec 2026 04:20 AEDT; the migration stops if any differs):
--       security.course_coverage_build_v1()           definition md5 a22cbcb614edbb5f9eb70be520ac6ed3
--       security.coverage_completeness_state(text)    definition md5 f8ec9495a56835e99bfba020e5922242
--     The build keeps its own temporary tables and its existing register branch unchanged (counted by the phase 7 literal guard); nothing new of
--     either kind is added.
-- No catalogue value: no university, address, course code, amount, date or year in this file (the year is security.d74_reporting_year_v1). G3
-- untouched (no consumer function or relation is edited; the coverage table is not on the consumer surface). Nothing dropped or deleted. No job,
-- schedule or setting (the build's job and its batch setting are unchanged).
-- Replaces: the oldest-first-only chunk order and the any-year fee, intake and deadline counts in security.course_coverage_build_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2168-coverage-freshness-contract.spec.mjs; rolled-back database test supabase/tests/s2168_coverage_freshness.sql

do $pre$
begin
  if md5(pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure)) <> 'a22cbcb614edbb5f9eb70be520ac6ed3' then
    raise exception 's2168 pre-flight: security.course_coverage_build_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.coverage_completeness_state(text)'::regprocedure)) <> 'f8ec9495a56835e99bfba020e5922242' then
    raise exception 's2168 pre-flight: security.coverage_completeness_state differs from the definition read'; end if;
end $pre$;

create table pipeline.course_coverage_marks (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  source text not null,
  marked_at timestamptz not null default now()
);
create index course_coverage_marks_provider_idx on pipeline.course_coverage_marks (provider_id);
alter table pipeline.course_coverage_marks enable row level security;
comment on table pipeline.course_coverage_marks is 'CF-247 s2168 Engine-CoverageFreshness (release 149 item 2): one append-only mark per provider written since its last coverage build (governed writes to fees, intakes, links and English, an archive applied or restored, an Admit now unit settled). security.course_coverage_build_v1 builds marked providers first and settles the marks it read. Derived rows.';

create or replace function security.course_coverage_mark_new_v1() returns trigger
language plpgsql security definer set search_path to '' as $f$
begin
  -- CF-247 s2168: the providers of the courses this statement wrote (insert or update)
  insert into pipeline.course_coverage_marks (provider_id, source)
  select distinct c.provider_id, tg_table_name || ':' || lower(tg_op) from new_rows r join catalogue.courses c on c.id = r.course_id;
  return null;
end $f$;
revoke all on function security.course_coverage_mark_new_v1() from public, anon, authenticated;

create or replace function security.course_coverage_mark_old_v1() returns trigger
language plpgsql security definer set search_path to '' as $f$
begin
  -- CF-247 s2168: the providers of the courses this statement removed rows of (delete)
  insert into pipeline.course_coverage_marks (provider_id, source)
  select distinct c.provider_id, tg_table_name || ':' || lower(tg_op) from old_rows r join catalogue.courses c on c.id = r.course_id;
  return null;
end $f$;
revoke all on function security.course_coverage_mark_old_v1() from public, anon, authenticated;

create or replace function security.course_coverage_mark_row_v1() returns trigger
language plpgsql security definer set search_path to '' as $f$
begin
  -- CF-247 s2168: an archive applied or restored, or an Admit now unit settled, for this provider
  if new.provider_id is not null then
    insert into pipeline.course_coverage_marks (provider_id, source) values (new.provider_id, tg_table_name || ':' || lower(tg_op));
  end if;
  return null;
end $f$;
revoke all on function security.course_coverage_mark_row_v1() from public, anon, authenticated;

create trigger course_coverage_mark_ins after insert on catalogue.course_fees referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_upd after update on catalogue.course_fees referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_del after delete on catalogue.course_fees referencing old table as old_rows for each statement execute function security.course_coverage_mark_old_v1();
create trigger course_coverage_mark_ins after insert on catalogue.course_intakes referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_upd after update on catalogue.course_intakes referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_del after delete on catalogue.course_intakes referencing old table as old_rows for each statement execute function security.course_coverage_mark_old_v1();
create trigger course_coverage_mark_ins after insert on catalogue.course_links referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_upd after update on catalogue.course_links referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_del after delete on catalogue.course_links referencing old table as old_rows for each statement execute function security.course_coverage_mark_old_v1();
create trigger course_coverage_mark_ins after insert on catalogue.course_english_requirements referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_upd after update on catalogue.course_english_requirements referencing new table as new_rows for each statement execute function security.course_coverage_mark_new_v1();
create trigger course_coverage_mark_del after delete on catalogue.course_english_requirements referencing old table as old_rows for each statement execute function security.course_coverage_mark_old_v1();
create trigger course_coverage_mark after insert or update of restored_at on pipeline.course_archives for each row execute function security.course_coverage_mark_row_v1();
create trigger course_coverage_mark after update of finished_at on pipeline.admit_now_units for each row
  when (old.finished_at is null and new.finished_at is not null) execute function security.course_coverage_mark_row_v1();

create or replace function security.course_coverage_build_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'ref', 'security'
AS $function$
declare v_n int; v_t0 timestamptz:=clock_timestamp();
        v_batch int := greatest(1, security.pipeline_num_v1('batch.course_coverage_courses', 800)::int); v_chunk uuid[]; v_gone uuid[]; v_full boolean := false;  -- 20261119104500 (s720)
        v_yr int := security.d74_reporting_year_v1(); v_marks bigint[];  -- s2168: the reporting year (release 150); the marks this run settles (release 149)
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  -- 20261119104500 (s720): provider-chunked. Every provider with active courses and its country; the chunk is the providers whose coverage rows
  -- are oldest (never built first), up to batch.course_coverage_courses courses (always at least one provider)
  create temp table _pc on commit drop as
    select co.provider_id, min(k.iso_alpha2::text) country_code, count(*) n
      from catalogue.courses co join catalogue.providers p on p.id=co.provider_id join ref.countries k on k.id=p.country_id
     where co.lifecycle_status='active' group by co.provider_id;
  -- when each provider was last built: one row of each (a run writes one time per provider), found by the provider index
  create temp table _cp on commit drop as
    select pc.provider_id, (select x.computed_at from pipeline.course_attribute_coverage x where x.provider_id = pc.provider_id limit 1) last_at,
           exists (select 1 from pipeline.course_coverage_marks m where m.provider_id = pc.provider_id) dirty from _pc pc;  -- s2168: written since its last build
  select array_agg(z.provider_id) into v_chunk from (
    select q.provider_id, sum(q.n) over (order by q.dirty desc, q.last_at nulls first, q.provider_id) run_n,
           row_number() over (order by q.dirty desc, q.last_at nulls first, q.provider_id) rn  -- s2168: providers written since their last build first
      from (select pc.provider_id, pc.n, x.last_at, coalesce(x.dirty, false) dirty from _pc pc left join _cp x on x.provider_id = pc.provider_id) q) z
   where z.rn = 1 or z.run_n <= v_batch;
  -- providers whose rows remain but who have no active course left; their rows are removed in the same run
  v_gone := array(select p.id from catalogue.providers p
                   where not exists (select 1 from _pc pc where pc.provider_id = p.id)
                     and exists (select 1 from pipeline.course_attribute_coverage x where x.provider_id = p.id));
  -- s2168 (release 149 item 2): the marks this run settles, read before the chunk's values are read: the chunk's and the removed providers' marks,
  -- and marks of providers with no active course (nothing to build for them). A mark written after this read waits for the next run.
  v_marks := array(select m.id from pipeline.course_coverage_marks m
                    where m.provider_id = any (v_chunk || v_gone) or not exists (select 1 from _pc pc where pc.provider_id = m.provider_id));
  create temp table _c on commit drop as
    select co.id course_id, co.provider_id, co.duration_value, co.study_level_id, co.primary_field_id, co.delivery_mode, co.open_to_international,
           nullif(btrim(co.description),'') is not null has_description, k.iso_alpha2::text country_code
      from catalogue.courses co join catalogue.providers p on p.id=co.provider_id join ref.countries k on k.id=p.country_id
     where co.lifecycle_status='active' and co.provider_id = any(v_chunk); -- Decision 213: every country; 20261119104500: the chunk
  analyze _c;  -- s720: the chunk's statistics, so the per-course reads below use their indexes
  create temp table _tier on commit drop as
    select provider_id, case when rk<=10 then 'top_10' when rk<=40 then 'top_11_40' when rk<=100 then 'top_41_100' else 'rest' end tier
      from (select provider_id, row_number() over (partition by country_code order by n desc, provider_id) rk from _pc) x; -- tiers within each country (every provider, s720)
  create temp table _site on commit drop as
    select t.provider_id from _tier t join catalogue.providers p on p.id=t.provider_id
     where nullif(btrim(p.website),'') is not null or exists(select 1 from pipeline.provider_discovery_links l where l.provider_id=t.provider_id);
  create temp table _found on commit drop as
    select distinct course_id from pipeline.layer2_course_discovery_candidates where selected and course_id is not null and course_id in (select course_id from _c);
  create temp table _read on commit drop as
    select entity_id course_id, bool_or(status in ('resolved_l2','layer3_required')) read_ok, bool_or(status='blocked') blocked
      from pipeline.layer2_run_items where entity_type='course' and entity_id in (select course_id from _c) group by entity_id;
  create temp table _sw on commit drop as
    select course_id, status, read_status, identity_basis,
           (read_status='read' and identity_basis='cricos_code') verified,
           coalesce((candidates->'fee'->>'value') is not null,false) c_tuition,
           coalesce(candidates->'english' ? 'ielts_overall' or candidates->'english' ? 'pte_overall' or candidates->'english' ? 'toefl_overall',false) c_english,
           coalesce(jsonb_array_length(candidates->'intakes')>0,false) c_intakes
      from pipeline.coverage_course_pages where course_id in (select course_id from _c);
  -- AER v2 step 0 (Decision 276): admitted entry requirements count for academic_entry (resolver rules 1, 2 and 4)
  -- s720: the three rules of security.aer_covered_courses_v1, restricted to the chunk (the function itself reads every course, 4.8 s)
  create temp table _aer_cov on commit drop as
  with lv as (select l.id, array_remove(array[l.id] || array(select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                                                          join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2) where split_part(p, '=', 1) = l.short_code), null) ids
              from ref.study_levels l),
  pm as (select m.provider_id, array_agg(distinct x) levels
           from catalogue.provider_entry_matrix m
           cross join lateral unnest(array_remove(array[m.study_level_id], null) || coalesce(security.entry_label_levels_v1(m.level_label), '{}'::uuid[])) x
          where m.status = 'active' and m.course_id is null and m.matrix_kind = 'provider_minimum' and m.min_grade is not null and m.grade_scale is distinct from 'none'
            and m.provider_id = any(v_chunk)
          group by 1)
  select co.id course_id from catalogue.courses co join lv on lv.id = co.study_level_id join pm on pm.provider_id = co.provider_id and pm.levels && lv.ids
   where co.lifecycle_status = 'active' and co.provider_id = any(v_chunk)
  union
  select m.course_id from catalogue.provider_entry_matrix m
   where m.status = 'active' and m.course_id is not null and m.min_grade is not null and m.grade_scale is distinct from 'none' and m.course_id in (select course_id from _c)
  union
  select r.course_id from catalogue.course_entry_requirements r
   where r.status = 'active' and r.kind = 'override' and r.audience in ('international', 'all') and (r.min_grade is not null or r.min_entry_score is not null)
     and r.course_id in (select course_id from _c)
  union  -- s1000 (23 Nov 2026): rule 1 of the v3 resolver, the course page's own evidence-backed academic rows
  select r.course_id from catalogue.course_entry_requirements r
   where r.status = 'active' and r.kind in ('minimum_grade', 'prior_qualification', 'subject_prerequisite') and r.audience in ('international', 'all')
     and r.evidence_id is not null and nullif(btrim(r.quote), '') is not null
     and not (r.min_entry_score is not null and (coalesce(r.min_entry_score_basis, '') ~* '(\mage\M|years? (old|of age)|years (or|and) (over|older|above))' or r.quote ~* '(minimum age|years of age|years old)'))
     and r.course_id in (select course_id from _c);
  create temp table _val on commit drop as
    select c.course_id,
      exists(select 1 from catalogue.course_links l where l.course_id=c.course_id and l.status='active' and l.link_type='official_course') url,
      -- s2168 (release 150): the reporting-year rule of security.field_closure_admitted_v1: a fee counts only as the reporting year's
      -- international tuition; a start date only as a dated start in the reporting year; a deadline only in the reporting year
      exists(select 1 from catalogue.course_fees f where f.course_id=c.course_id and f.status='active' and f.fee_type='provider_current_tuition'
                and f.audience='international' and f.fee_year=v_yr) tuition,
      exists(select 1 from catalogue.course_fees f where f.course_id=c.course_id and f.status='active' and f.fee_type='provider_current_tuition') tuition_any,
      exists(select 1 from catalogue.course_english_requirements e where e.course_id=c.course_id and e.status='active') english,
      exists(select 1 from catalogue.course_intakes i where i.course_id=c.course_id and coalesce(i.status,'active')='active'
                and i.intake_year=v_yr and i.start_date is not null) intakes,
      exists(select 1 from catalogue.course_intakes i where i.course_id=c.course_id and coalesce(i.status,'active')='active' and i.start_date is not null) intakes_dated_any,
      exists(select 1 from catalogue.course_intakes i where i.course_id=c.course_id and coalesce(i.status,'active')='active') intakes_any,
      exists(select 1 from catalogue.course_fees f where f.course_id=c.course_id and f.status='active' and f.fee_type='tuition') reg_tuition,
      exists(select 1 from catalogue.course_campuses cc where cc.course_id=c.course_id) campus,
      -- CF-247 21 Oct 2026: the other course fields of the field register
      exists(select 1 from catalogue.course_campuses cc join catalogue.campuses k on k.id=cc.campus_id where cc.course_id=c.course_id and nullif(btrim(k.city),'') is not null) campus_city,
      exists(select 1 from catalogue.course_intakes i where i.course_id=c.course_id and coalesce(i.status,'active')='active' and i.application_deadline is not null
                and i.intake_year=v_yr) deadline,
      exists(select 1 from catalogue.course_intakes i where i.course_id=c.course_id and coalesce(i.status,'active')='active' and i.application_deadline is not null) deadline_any,
      (exists(select 1 from catalogue.course_academic_options a where a.course_id=c.course_id) or exists(select 1 from _aer_cov x where x.course_id=c.course_id)) academic
    from _c c;
  create temp table _l4 on commit drop as
    select entity_id course_id, case when field_code in ('official_course_url') then 'official_url'
                                     when field_code in ('provider_current_tuition_validation','provider_current_tuition') then 'provider_tuition'
                                     when field_code ilike '%english%' then 'english' when field_code ilike '%intake%' then 'intakes' end attribute
      from pipeline.layer4_review_items where entity_type='course' and status='pending' and entity_id in (select course_id from _c)
    union
    select entity_id, case when task_class='provider_current_tuition_validation' then 'provider_tuition' when task_class ilike '%english%' then 'english'
                           when task_class ilike '%intake%' then 'intakes' when task_class ilike '%url%' then 'official_url' end
      from pipeline.layer3_work_items where entity_type='course' and status='layer4_required' and entity_id in (select course_id from _c);
  create temp table _l3 on commit drop as
    select entity_id course_id, case when task_class='provider_current_tuition_validation' then 'provider_tuition' when task_class ilike '%english%' then 'english'
                                     when task_class ilike '%intake%' then 'intakes' when task_class ilike '%url%' then 'official_url' end attribute
      from pipeline.layer3_work_items where entity_type='course' and status in ('pending','reserved','failed','retry') and entity_id in (select course_id from _c);
  -- CF-247 21 Oct 2026: where the Enrich fields work is for each course and field (the latest item, any task)
  create temp table _ei on commit drop as
    select c.course_id, x.field, x.state from _c c
      cross join lateral (select distinct on (e.field) e.field, e.state from pipeline.field_enrich_items e where e.course_id = c.course_id order by e.field, e.id desc) x;  -- s720: course by course
  create temp table _reg on commit drop as select field attribute, reader from pipeline.field_register where level='course' and active;
  -- CF-247 Release B (D2): the open absence of each course field and the state its class shows
  create temp table _ab on commit drop as
    select a.course_id, a.field, a.absence_class, k.coverage_state,
           a.field = any (array(select jsonb_array_elements_text(case when jsonb_typeof(security.toolset_setting('pipeline','absence.coverage_fields'))='array'
                                                                      then security.toolset_setting('pipeline','absence.coverage_fields') else '[]'::jsonb end))) by_class
      from _c cc join pipeline.course_field_absence a on a.course_id = cc.course_id join pipeline.field_absence_classes k on k.code=a.absence_class where a.resolved_at is null;  -- s720: the chunk

  -- s720: the chunk's providers are rebuilt in place, and the rows of providers with no active course left are removed (derived rows)
  create index on _l4 (course_id, attribute); create index on _l3 (course_id, attribute);  -- s720: the review and Layer 3 checks are per row
  analyze _val; analyze _read; analyze _found; analyze _sw; analyze _l4; analyze _l3; analyze _ei; analyze _ab;  -- s720: the chunk's statistics for the write
  -- the counts of the rows removed are kept so the daily counts can move by this run's change
  create temp table _dold (country_code text, attribute text, state text, tier text, n int) on commit drop;
  with d as (delete from pipeline.course_attribute_coverage where provider_id = any(v_chunk || v_gone) returning country_code, attribute, state, tier)
  insert into _dold select country_code, attribute, state, tier, count(*)::int from d group by 1,2,3,4;
  insert into pipeline.course_attribute_coverage(course_id,provider_id,attribute,state,tier,computed_at,country_code,absence_class)
  select c.course_id, c.provider_id, a.attribute,
    case
      when a.l1 then case when a.has then 'admitted' else 'missing_l1' end
      when a.has then 'admitted'
      when a.held is not null then a.held  -- s2168 (release 150): a value held outside the reporting-year rule is its own state, never admitted
      when g.reader='none' then 'no_reader'
      when g.reader='enrich' and ei.state in ('queued','waiting','ai','leased') then 'in_queue'
      when g.reader='enrich' and ei.state='review' then 'in_review'
      when g.reader='enrich' and ei.state in ('skipped','failed') and ab.by_class
        then coalesce(ab.coverage_state, case when r.blocked or sw.read_status in ('blocked','robots_disallowed') then 'blocked'
                                              when f.course_id is not null or v.url or sw.status='bound' or sw.verified or r.read_ok then 'page_found'
                                              when s.provider_id is not null then 'site_known' else 'no_website' end)
      when g.reader='enrich' and ei.state in ('skipped','failed') then 'not_on_page'
      when g.reader='enrich' then case when r.blocked or sw.read_status in ('blocked','robots_disallowed') then 'blocked'
                                       when f.course_id is not null or v.url or sw.status='bound' or sw.verified or r.read_ok then 'page_found'
                                       when s.provider_id is not null then 'site_known' else 'no_website' end
      when exists(select 1 from _l4 x where x.course_id=c.course_id and x.attribute=a.attribute) then 'in_review'
      when exists(select 1 from _l3 x where x.course_id=c.course_id and x.attribute=a.attribute) then 'awaiting_l3'
      when sw.verified and (a.attribute='official_url' or (a.attribute='provider_tuition' and sw.c_tuition) or (a.attribute='english' and sw.c_english) or (a.attribute='intakes' and sw.c_intakes)) then 'candidate'
      when r.read_ok or sw.verified then 'not_on_page'
      when r.blocked or sw.read_status in ('blocked','robots_disallowed') then 'blocked'
      when f.course_id is not null or v.url or sw.status='bound' then 'page_found'
      when s.provider_id is not null then 'site_known'
      else 'no_website' end,
    t.tier, now(), c.country_code, case when not a.has then ab.absence_class end
  from _c c join _val v using (course_id) join _tier t using (provider_id)
  left join _read r using (course_id) left join _found f using (course_id) left join _sw sw using (course_id) left join _site s on s.provider_id=c.provider_id
  cross join lateral (values
    ('official_url', v.url, false, null::text),
    ('provider_tuition', v.tuition, false, case when v.tuition_any then 'other_year' end),  -- s2168: an earlier-year, other-audience fee
    ('english', v.english, false, null),
    ('intakes', v.intakes, false, case when v.intakes_dated_any then 'other_year' when v.intakes_any then 'undated' end),  -- s2168: dated elsewhere, or an undated label
    -- register (Layer 1) values in Australia only; registered tuition is a CRICOS value and is not counted elsewhere
    ('registered_tuition', v.reg_tuition, true, null), ('duration', c.duration_value is not null, c.country_code='AU', null), ('campus', v.campus, c.country_code='AU', null),
    ('level', c.study_level_id is not null, false, null), ('field_of_study', c.primary_field_id is not null, false, null),
    ('delivery', nullif(btrim(c.delivery_mode),'') is not null, false, null), ('campus_city', v.campus_city, false, null),
    ('international', c.open_to_international is not null, false, null),
    ('deadline', v.deadline, false, case when v.deadline_any then 'other_year' end),  -- s2168: a deadline of another year
    ('academic_entry', v.academic, false, null),
    ('description', c.has_description, false, null)) a(attribute, has, l1, held)
  join _reg g on g.attribute=a.attribute
  left join _ei ei on ei.course_id=c.course_id and ei.field=case a.attribute when 'campus_city' then 'campus' else a.attribute end
  left join _ab ab on ab.course_id=c.course_id and ab.field=a.attribute
  where a.attribute<>'registered_tuition' or c.country_code='AU';
  get diagnostics v_n=row_count;

  -- s720: the daily counts move by this run's change (the rows removed above and the rows written now); this function is the only writer of
  -- these rows. The first run of a day starts from the latest earlier day's counts, or counts the whole table once when there are none.
  if not exists (select 1 from pipeline.course_coverage_daily_by_country where snapshot_date = current_date) then
    if exists (select 1 from pipeline.course_coverage_daily_by_country where snapshot_date < current_date) then
      insert into pipeline.course_coverage_daily_by_country(snapshot_date,country_code,attribute,state,tier,courses)
      select current_date, country_code, attribute, state, tier, courses from pipeline.course_coverage_daily_by_country
       where snapshot_date = (select max(snapshot_date) from pipeline.course_coverage_daily_by_country where snapshot_date < current_date);
    else
      insert into pipeline.course_coverage_daily_by_country(snapshot_date,country_code,attribute,state,tier,courses)
      select current_date, country_code, attribute, state, tier, count(*) from pipeline.course_attribute_coverage group by 2,3,4,5;
      v_full := true;
    end if;
  end if;
  if not v_full then
    -- Decision 213: daily counts by country
    insert into pipeline.course_coverage_daily_by_country(snapshot_date,country_code,attribute,state,tier,courses)
    select current_date, country_code, attribute, state, tier, sum(n)::int from (
      select country_code, attribute, state, tier, -n n from _dold
      union all
      select country_code, attribute, state, tier, count(*)::int from pipeline.course_attribute_coverage where provider_id = any(v_chunk) group by 1,2,3,4) d
     group by 2,3,4,5
    on conflict (snapshot_date,country_code,attribute,state,tier) do update set courses = pipeline.course_coverage_daily_by_country.courses + excluded.courses, computed_at = now();
  end if; delete from pipeline.course_coverage_daily where snapshot_date=current_date;  -- the Australian daily counts are the Australian rows of the counts by country
  insert into pipeline.course_coverage_daily(snapshot_date,attribute,state,tier,courses)
  select current_date, attribute, state, tier, courses from pipeline.course_coverage_daily_by_country
   where snapshot_date = current_date and country_code = 'AU' and courses <> 0;
  -- s2168 (release 149 item 2): the marks this run read are settled (derived rows; a mark written since stays for the next run)
  delete from pipeline.course_coverage_marks where id = any (v_marks);
  return jsonb_build_object('reporting_year',v_yr,'marks',coalesce(cardinality(v_marks),0),'rows',v_n,'courses',(select count(*) from _c),'providers',cardinality(v_chunk),'gone',cardinality(v_gone),'batch',v_batch,'ms',round(extract(epoch from clock_timestamp()-v_t0)*1000));
end $function$;

create or replace function security.coverage_completeness_state(p_state text)
 returns text
 language sql
 immutable parallel safe
 set search_path to 'pg_catalog'
as $function$
  select case p_state
    when 'admitted' then 'present'
    when 'not_on_page' then 'source_null'
    when 'missing_l1' then 'source_null'
    when 'candidate' then 'ambiguous'
    when 'awaiting_l3' then 'ambiguous'
    when 'in_review' then 'ambiguous'
    when 'other_year' then 'stale'      -- s2168: a value held for another year or audience
    when 'undated' then 'ambiguous'     -- s2168: an intake label with no start date
    else 'not_yet_enriched' end
$function$;

do $rb$
declare n int;
begin
  select count(*) into n from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace s on s.oid = c.relnamespace
   where not t.tgisinternal and t.tgname like 'course_coverage_mark%'
     and s.nspname || '.' || c.relname in ('catalogue.course_fees', 'catalogue.course_intakes', 'catalogue.course_links',
                                          'catalogue.course_english_requirements', 'pipeline.course_archives', 'pipeline.admit_now_units');
  if n <> 14 then raise exception 's2168 read-back: % coverage mark triggers, expected 14', n; end if;
  if security.coverage_completeness_state('other_year') <> 'stale' or security.coverage_completeness_state('undated') <> 'ambiguous' then
    raise exception 's2168 read-back: the completeness state map'; end if;
  if pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure) not like '%course_coverage_marks%'
     or pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure) not like '%f.fee_year=v_yr%' then
    raise exception 's2168 read-back: security.course_coverage_build_v1'; end if;
end $rb$;
