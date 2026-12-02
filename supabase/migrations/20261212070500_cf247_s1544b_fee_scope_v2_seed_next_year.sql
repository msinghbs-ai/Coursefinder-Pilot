-- CF-247 s1544b (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, F7, step 3). Seed of the missing next-year provider tuition scope.
-- Replaces: nothing (step 3 of s1544, split out so each migration runs inside the 60 s dry-run statement limit).
-- Retires: nothing.
--
-- Seeds the scope "provider_current_tuition, international, next year (Melbourne)" (scope v2, s1544) for every active course open to international
-- students that has no active provider_current_tuition row for that year. Rolling year: the current Melbourne year + 1, never a written year.
-- No canonical change: catalogue.course_fees is read only. Locks, G3 75/48 and the cron row count are checked.

create temp table s1544b_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from catalogue.course_fees) fee_rows;

do $pre$
begin
  if to_regprocedure('security.mdg_fee_scope_v2(text, text, integer, text, text)') is null then raise exception 's1544b pre-check: scope v2 (s1544) is not live'; end if;
end $pre$;

insert into pipeline.entity_completeness (entity_type, entity_id, domain, scope_key, scope_version, scope_payload, country_id, target_mask, applicability_known_mask, applicable_mask,
                                          verified_mask, fresh_mask, dirty_mask, ready_mask, locked_mask, revision, last_evaluated_revision, next_evaluate_at, next_freshness_at, provenance_ref)
select 'course', g.id, 'fees', security.mdg_scope_key_v1(g.scope), 2, g.scope, g.country_id, 7, 7, 7, 0, 0, 0,
       case when g.locked then 0 else 7 end, case when g.locked then 7 else 0 end, 1, 1,
       case when g.locked then null else now() end, null, g.prov
  from (
    select c.id, p.country_id,
           security.mdg_fee_scope_v2('provider_current_tuition', 'international', extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1, null, null) scope,  -- fixed: next Melbourne year
           exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field in ('tuition', 'all')) locked,
           'seed:s1544 next-year provider tuition missing' prov
      from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
     where c.lifecycle_status = 'active' and coalesce(c.open_to_international, false)
       and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                          and f.audience = 'international' and f.fee_year = extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)  ) g
on conflict do nothing;  -- a row the capture trigger already wrote is newer and is kept

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); v_y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1; v_miss int;
begin
  select * into b from s1544b_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1544b post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1544b post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1544b post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fee_rows then raise exception 's1544b post-check: a canonical fee row changed'; end if;
  select count(*) into v_miss from pipeline.entity_completeness e
   where e.domain = 'fees' and e.scope_version = 2 and e.provenance_ref = 'seed:s1544 next-year provider tuition missing'
     and (e.scope_payload->>'fee_year')::int = v_y and e.verified_mask = 0;
  if v_miss < 1 then raise exception 's1544b post-check: no missing next-year provider tuition scope was seeded'; end if;
  raise notice 's1544b: next-year provider tuition scopes seeded as missing: %', v_miss;
end $post$;
