-- CF-247 s2168 Coverage freshness and the reporting-year rule (COORD-S1 release 149 item 2 and release 150, P0 telemetry, 24 Dec 2026), rolled
-- back, on live rows chosen by rule (no named university or course):
--   (1) setup: course A holds an active provider tuition row but no reporting-year international one; course B holds active intake rows, none
--       with a start date; course C holds a reporting-year international provider tuition row; each is active and its provider has active courses;
--   (2) marks: a statement on catalogue.course_links marks the link's provider; an archive row marks its provider; an Admit now unit settling
--       marks its provider (each by its own trigger);
--   (3) the build takes the marked providers first (A's, B's and C's providers in the chunk), settles the marks it read, and writes:
--       A provider_tuition other_year (never admitted), B intakes undated, C provider_tuition admitted; no reporting-year rule breach in the chunk
--       (no admitted provider_tuition without a reporting-year international row, no admitted intakes without a dated reporting-year start);
--   (4) the completeness map: other_year is stale, undated is ambiguous.
-- A missing prerequisite fails the test (s2168-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_yr int := security.d74_reporting_year_v1(); a uuid; b uuid; c uuid; pa uuid; pb uuid; pc uuid; l record; n int; r jsonb; s text; u uuid;
begin
  -- (1)
  select co.id, co.provider_id into a, pa from catalogue.courses co
   where co.lifecycle_status = 'active'
     and exists (select 1 from catalogue.course_fees f where f.course_id = co.id and f.status = 'active' and f.fee_type = 'provider_current_tuition')
     and not exists (select 1 from catalogue.course_fees f where f.course_id = co.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                       and f.audience = 'international' and f.fee_year = v_yr)
   order by co.id limit 1;
  select co.id, co.provider_id into b, pb from catalogue.courses co
   where co.lifecycle_status = 'active'
     and exists (select 1 from catalogue.course_intakes i where i.course_id = co.id and coalesce(i.status, 'active') = 'active')
     and not exists (select 1 from catalogue.course_intakes i where i.course_id = co.id and coalesce(i.status, 'active') = 'active' and i.start_date is not null)
   order by co.id limit 1;
  select co.id, co.provider_id into c, pc from catalogue.courses co
   where co.lifecycle_status = 'active'
     and exists (select 1 from catalogue.course_fees f where f.course_id = co.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                   and f.audience = 'international' and f.fee_year = v_yr)
   order by co.id limit 1;
  if a is null or b is null or c is null then raise exception 's2168-setup: courses A %, B %, C %', a, b, c; end if;

  -- (2)
  select k.id, k.course_id, co.provider_id into l from catalogue.course_links k join catalogue.courses co on co.id = k.course_id
   where co.lifecycle_status = 'active' and not exists (select 1 from pipeline.course_coverage_marks m where m.provider_id = co.provider_id)
   order by k.id limit 1;
  update catalogue.course_links set updated_at = updated_at where id = l.id;
  if not exists (select 1 from pipeline.course_coverage_marks m where m.provider_id = l.provider_id and m.source = 'course_links:update') then
    raise exception '(2) a statement on course_links marked no provider'; end if;
  insert into pipeline.course_archives (course_id, provider_id, source, reason, previous_lifecycle, new_lifecycle, actor_label)
  values (a, pa, 'coordination', 's2168 rolled-back test', 'active', 'archived', 's2168-test');
  if not exists (select 1 from pipeline.course_coverage_marks m where m.provider_id = pa and m.source = 'course_archives:insert') then
    raise exception '(2) an archive marked no provider'; end if;
  select id into u from pipeline.admit_now_units where finished_at is not null order by created_at desc limit 1;
  if u is not null then
    update pipeline.admit_now_units set finished_at = null where id = u;
    delete from pipeline.course_coverage_marks where source = 'admit_now_units:update';
    update pipeline.admit_now_units set finished_at = now() where id = u;
    if not exists (select 1 from pipeline.course_coverage_marks m where m.source = 'admit_now_units:update') then
      raise exception '(2) a settled Admit now unit marked no provider'; end if;
  end if;
  insert into pipeline.course_coverage_marks (provider_id, source) values (pb, 's2168-test'), (pc, 's2168-test');

  -- (3)
  r := security.course_coverage_build_v1();
  if (r->>'reporting_year')::int <> v_yr then raise exception '(3) the build reported year %', r->>'reporting_year'; end if;
  if exists (select 1 from pipeline.course_coverage_marks m where m.provider_id in (pa, pb, pc)) then
    raise exception '(3) marks of the built providers were not settled: %', r; end if;
  select state into s from pipeline.course_attribute_coverage where course_id = a and attribute = 'provider_tuition';
  if s is distinct from 'other_year' then raise exception '(3) course A provider_tuition is % (expected other_year): %', s, r; end if;
  select state into s from pipeline.course_attribute_coverage where course_id = b and attribute = 'intakes';
  if s is distinct from 'undated' then raise exception '(3) course B intakes is % (expected undated)', s; end if;
  select state into s from pipeline.course_attribute_coverage where course_id = c and attribute = 'provider_tuition';
  if s is distinct from 'admitted' then raise exception '(3) course C provider_tuition is % (expected admitted)', s; end if;
  select count(*) into n from pipeline.course_attribute_coverage x
   where x.provider_id in (pa, pb, pc) and x.attribute = 'provider_tuition' and x.state = 'admitted'
     and not exists (select 1 from catalogue.course_fees f where f.course_id = x.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                       and f.audience = 'international' and f.fee_year = v_yr);
  if n > 0 then raise exception '(3) % admitted provider_tuition rows without a reporting-year international fee', n; end if;
  select count(*) into n from pipeline.course_attribute_coverage x
   where x.provider_id in (pa, pb, pc) and x.attribute = 'intakes' and x.state = 'admitted'
     and not exists (select 1 from catalogue.course_intakes i where i.course_id = x.course_id and coalesce(i.status, 'active') = 'active'
                       and i.intake_year = v_yr and i.start_date is not null);
  if n > 0 then raise exception '(3) % admitted intakes rows without a dated reporting-year start', n; end if;

  -- (4)
  if security.coverage_completeness_state('other_year') <> 'stale' or security.coverage_completeness_state('undated') <> 'ambiguous' then
    raise exception '(4) the completeness state map'; end if;
  raise exception 'CF-DBTEST-PASSED s2168: %', r;
end $t$;
