-- Guards: CF-247 s2002 Engine-ReaderGateMaintenance part 1 (v7.4.3 MAINT-01, admin #3498): cohort membership is configuration with a reason; each
-- member resolves to exactly one active provider or is shown missing; every course-level field of a member has a state; the first failed stage is
-- classified by the most specific record; an unknown combination is unclassified, never guessed. One rolled-back transaction after the migration.
begin;
do $o$ begin execute 'alter function security.maintenance_cohort_set_v1(text,text[],text,text) owner to postgres'; exception when others then null; end $o$;
do $t$
declare r jsonb; code text; c record;
begin
  select upper(btrim(pr.registration_code)) into code from catalogue.provider_registrations pr join catalogue.providers p on p.id = pr.provider_id
   where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and p.lifecycle_status = 'active'
   group by 1 having count(distinct p.id) = 1 order by 1 limit 1;
  -- 1. membership needs a reason; a missing code is shown, never substituted
  begin perform security.maintenance_cohort_set_v1('FX', array[code], ''); raise notice 'FAIL 1 no reason accepted';
  exception when others then
    r := security.maintenance_cohort_set_v1('FX', array[code, 'ZZZ999Z'], 's2002 fixture');
    if (select count(*) from security.maintenance_cohort_resolve_v1('FX') x where x.match_state = 'matched') = 1
       and (select count(*) from security.maintenance_cohort_resolve_v1('FX') x where x.code = 'ZZZ999Z' and x.match_state = 'missing' and x.provider_id is null) = 1
      then raise notice 'PASS 1 membership needs a reason; an unknown code is shown missing, never substituted'; else raise notice 'FAIL 1 %', r; end if;
  end;
  -- 2. a code left out is retired, not deleted
  r := security.maintenance_cohort_set_v1('FX', array[code], 's2002 fixture: drop the unknown code');
  if exists (select from pipeline.maintenance_cohorts m where m.cohort = 'FX' and m.code = 'ZZZ999Z' and m.state = 'retired')
    then raise notice 'PASS 2 a removed code is retired and kept'; else raise notice 'FAIL 2 %', r; end if;
  -- 3. classification: the most specific record wins; unknown is unclassified
  select * into c from security.maintenance_failure_category_v1('queue_read', 'evidence_pending', 'D74: DATE_NOT_IN_QUOTE');
  if c.category = 'gate_interpretation' and c.draftable
     and (select category from security.maintenance_failure_category_v1('rule_needed', 'evidence_pending', 'No qualified or active mapping')) = 'reader_interpretation'
     and (select category from security.maintenance_failure_category_v1('closed', 'not_on_this_page', null)) = 'absent_on_page'
     and (select category from security.maintenance_failure_category_v1('mystery', 'mystery', 'D74: SOMETHING_NEW')) = 'unclassified'
    then raise notice 'PASS 3 the D74 reason, then the outcome class, then the action; unknown stays unclassified'; else raise notice 'FAIL 3 %', c; end if;
  -- 4. every course-level field of a matched member has a row with a state
  r := security.reader_gate_maintenance_status_v1('FX', null, null, null);
  if (r->>'members_total')::int = 1 and (r->>'members_matched')::int = 1
     and jsonb_array_length(r->'rows') = (select count(*) from pipeline.field_register f where f.active and f.level = 'course')
     and not exists (select from jsonb_array_elements(r->'rows') x where coalesce(x->>'state', '') = '')
    then raise notice 'PASS 4 every course-level field of the member has a state (% rows)', jsonb_array_length(r->'rows'); else raise notice 'FAIL 4 %', left(r::text, 300); end if;
  -- 5. a provider-scoped read reads only that provider
  r := security.reader_gate_maintenance_status_v1('FX', gen_random_uuid(), null, null);
  if jsonb_array_length(r->'rows') = 0 and jsonb_array_length(r->'members') = 0 then raise notice 'PASS 5 a scoped read is scoped'; else raise notice 'FAIL 5'; end if;
end $t$;
rollback;
