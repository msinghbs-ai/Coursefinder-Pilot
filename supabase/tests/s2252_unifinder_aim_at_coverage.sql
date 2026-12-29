-- Guards: CF-247 s2252 UniFinder-AimAtCoverage (COORD-S1 release 426 §3). Run after the migration, then rolled back. No run is started: the runner is called
-- only with names it refuses, so no page is chosen, no model is called and nothing is submitted.
--   (A) the list comes from live coverage: the first groups, beside the largest group of the old list; every group has a readable gap, no group of the
--       last unifinder.retry_hours is offered again without a changed cause, and groups with no switched-on version come first, each part by size;
--       and only universities of the countries the pipeline works on are offered;
--   (B) the counts are right: for the first five groups, counted again by hand from the catalogue;
--   (C) one university and one field: exactly that group is returned, also when it was tried today; a university alone gives only its own groups; one of another country
--       is found when it is named;
--   (D) the first candidates function gives the same groups in the same order; an unknown field and an unknown university are refused by name;
--   (E) the time one list takes.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare r record; v_out text := ''; v_n int := 0; v_prev_on boolean; v_prev_n bigint; v_hand bigint; v_ms int; t timestamptz; v_y int := security.d74_reporting_year_v1(); v_all jsonb; v_old jsonb; v_runs int; v jsonb; v_u record; v_old_max int; v_other uuid;
begin
  select count(*) into v_runs from pipeline.unifinder_runs;
  t := clock_timestamp();
  select jsonb_agg(to_jsonb(c) order by c.ord) into v_all from security.unifinder_candidates_v2(200) with ordinality c(provider_id, field, readable_gaps, open_gaps, switched_on, ord);
  v_ms := (extract(epoch from clock_timestamp() - t) * 1000)::int;
  for r in select * from jsonb_to_recordset(v_all) x(provider_id uuid, field text, readable_gaps bigint, open_gaps bigint, switched_on boolean, ord bigint) order by ord loop
    v_n := v_n + 1;
    if r.readable_gaps < 1 or r.open_gaps < r.readable_gaps then raise exception 's2252 (A): group % % has % readable of %', r.provider_id, r.field, r.readable_gaps, r.open_gaps; end if;
    if v_prev_on > r.switched_on or (v_prev_on = r.switched_on and v_prev_n < r.readable_gaps) then raise exception 's2252 (A): the order breaks at %', v_n; end if;
    if exists (select 1 from pipeline.unifinder_runs u where u.provider_id = r.provider_id and u.field = r.field
                 and u.created_at > now() - make_interval(hours => security.pipeline_num_v1('unifinder.retry_hours', 24)::int)
                 and coalesce(security.gap_cause_changed_at_v1(r.provider_id, r.field), '-infinity'::timestamptz) <= u.created_at) then raise exception 's2252 (A): a group tried today is offered again'; end if;
    v_prev_on := r.switched_on; v_prev_n := r.readable_gaps;
    if v_n <= 8 then v_out := v_out || format('%s %s %s of %s; ', (select left(p.canonical_name, 32) from catalogue.providers p where p.id = r.provider_id), r.field, r.readable_gaps, r.open_gaps); end if;
    if v_n <= 5 and r.field <> 'scholarships' then
      select count(*) into v_hand from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
       where (select count(*) from pipeline.reader_job_results t where t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok') > 0
         and (select count(*) from pipeline.course_field_absence a where a.course_id = c.id and a.resolved_at is null and a.field = case r.field when 'entry' then 'entry_requirements' else r.field end
                and a.absence_class in ('not_on_this_page', 'explicitly_not_stated', 'not_published_for_year')) = 0
         and c.provider_id = r.provider_id and c.lifecycle_status = 'active' and c.open_to_international is distinct from false
         and case r.field when 'fees' then not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_year = v_y and f.fee_type like 'provider_current_%')
                          when 'intakes' then not exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.intake_year = v_y and i.start_date is not null)
                          when 'english' then not exists (select 1 from catalogue.course_english_requirements e where e.course_id = c.id and (e.status is null or e.status = 'active'))
                          else not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active') end;
      if v_hand <> r.readable_gaps then raise exception 's2252 (B): % % counts %, by hand %', r.provider_id, r.field, r.readable_gaps, v_hand; end if;
    end if;
  end loop;
  if exists (select 1 from jsonb_array_elements(v_all) x join catalogue.providers p on p.id = (x->>'provider_id')::uuid join ref.countries k on k.id = p.country_id
              where not (security.toolset_setting('pipeline', 'd74.countries') ? k.iso_alpha2::text)) then raise exception 's2252 (A): a country the pipeline does not work on is offered with nothing named'; end if;
  if v_n < 20 then raise exception 's2252 (A): only % groups', v_n; end if;

  -- (C) the group tried most recently is still returned when it is named
  select u.provider_id, u.field into v_u from pipeline.unifinder_runs u
   where exists (select 1 from security.unifinder_candidates_v2(1, u.provider_id, u.field)) order by u.id desc limit 1;
  if v_u.provider_id is null then raise exception 's2252 (C): no tried group still has a readable gap'; end if;
  if (select count(*) filter (where c.provider_id = v_u.provider_id and c.field = v_u.field) = 1 and count(*) = 1 from security.unifinder_candidates_v2(20, v_u.provider_id, v_u.field) c) is not true then
    raise exception 's2252 (C): the named group is not the only one returned'; end if;
  if exists (select 1 from security.unifinder_candidates_v2(20, (v_all->0->>'provider_id')::uuid) c where c.provider_id <> (v_all->0->>'provider_id')::uuid) then raise exception 's2252 (C): another university is returned'; end if;

  -- (C) a university of a country outside the setting is found by its name, and only then
  v_hand := 0;
  for v_other in
    select g.provider_id from pipeline.coverage_course_pages g join catalogue.providers p on p.id = g.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
     where g.status = 'bound' and not (security.toolset_setting('pipeline', 'd74.countries') ? k.iso_alpha2::text)
       and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok')
     group by g.provider_id order by count(*) desc limit 5
  loop
    select count(*) into v_hand from security.unifinder_candidates_v2(20, v_other) c where c.provider_id = v_other;
    exit when v_hand > 0;
  end loop;
  if v_hand < 1 then raise exception 's2252 (C): no university outside the setting is found by name (last %)', v_other; end if;

  -- (D)
  select jsonb_agg(jsonb_build_array(c.provider_id, c.field, c.open_gaps) order by c.ord) into v_old from security.unifinder_candidates_v1(15) with ordinality c(provider_id, field, open_gaps, ord);
  if v_old is distinct from (select jsonb_agg(jsonb_build_array(x->'provider_id', x->'field', x->'readable_gaps') order by (x->>'ord')::int) from jsonb_array_elements(v_all) x where (x->>'ord')::int <= 15) then
    raise exception 's2252 (D): the first function gives another list'; end if;
  v := security.unifinder_run_v2(null, 'not_a_field');
  if v->>'refused' is distinct from 'UNIFINDER_FIELD_NOT_AUTHORED' then raise exception 's2252 (D): unknown field: %', v; end if;
  v := security.unifinder_run_v2(gen_random_uuid(), null);
  if v->>'refused' is distinct from 'UNIFINDER_PROVIDER_NOT_FOUND' then raise exception 's2252 (D): unknown university: %', v; end if;
  if (select count(*) from pipeline.unifinder_runs) <> v_runs then raise exception 's2252: a run was started'; end if;
  select max(q.n) into v_old_max from (select count(*) n from pipeline.gap_register g where g.state = 'open' and g.scope_kind = 'university' and g.module in ('fees', 'intakes', 'english', 'entry', 'entry_requirements', 'scholarships')
                                        group by g.provider_id, g.module) q;
  raise exception 'CF-DBTEST-PASSED s2252: % groups in % ms; first: % old list''s largest group %; named group returned although tried on this list''s wait; a named university outside the countries of the setting gives % groups; no run started', v_n, v_ms, v_out, v_old_max, v_hand;
end $t$;
