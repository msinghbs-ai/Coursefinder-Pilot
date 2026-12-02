-- CF-247 s1544 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, F7). The fee completeness scope gains the fee type.
-- Replaces: security.mdg_fees_capture_trg_v1 (s1538; the scope it marks becomes v2).
-- Retires: security.mdg_fee_scope_v1 as the scope the capture trigger writes (kept for reading the v1 rows, which leave the evaluation schedule; nothing is deleted).
--
-- Found (rolled-back probe, 3 Dec 2026 01:30 AEDT): the s1538 scope (course x fee year x audience x currency x basis) has no fee type. Active AU courses
-- carry three regulatory rows with no year (tuition 25,583, non_tuition 25,583, estimated_total_course_cost 25,761) beside the provider's own price
-- (provider_current_tuition: AU 9,230, NZ 1,659, CA 739). A regulatory total therefore marked AU courses covered, and no scope asked for the
-- provider's current tuition for the next year.
-- Fix:
--   1. Scope v2 = fee type x audience x fee year x currency x basis ({"v": 2, ...}, ledger scope_version 2). The capture trigger marks v2 from now on.
--   2. Backfill v2 for every active fee row, grouped as before plus the fee type, so a regulatory total is its own scope.
--   3. Seed the missing scope "provider_current_tuition, international, next year (Melbourne)" for every active course open to international students
--      that has no active provider_current_tuition row for that year (the 2027 refresh). Rolling year: the current Melbourne year + 1, never a written year.
--   4. The v1 rows are taken off the evaluation schedule (dirty, ready, next evaluation and freshness cleared, provenance marked); nothing is deleted.
-- No canonical change: catalogue.course_fees is read only. Locks, G3 75/48 and the cron row count are checked.
set local lock_timeout = '5s';  -- fixed: lock wait for the trigger replace

create temp table s1544_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from catalogue.course_fees) fee_rows, (select max(f.updated_at) from catalogue.course_fees f) fee_changed,
       (select sum(f.amount) from catalogue.course_fees f where f.status = 'active') fee_sum;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1544 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.mdg_fees_capture_trg_v1()'::regprocedure)) <> '1e4919373b09441f652da4a644139738' then
    raise exception 's1544 pre-check: mdg_fees_capture_trg_v1 is not the s1538 definition';
  end if;
end $pre$;

-- 1. scope v2 and the capture trigger
create or replace function security.mdg_fee_scope_v2(p_fee_type text, p_audience text, p_year integer, p_currency text, p_basis text)
returns jsonb language sql immutable set search_path = '' as $function$
  select jsonb_build_object('v', 2, 'fee_type', p_fee_type, 'audience', p_audience, 'fee_year', p_year, 'currency', p_currency, 'basis', p_basis);
$function$;
revoke execute on function security.mdg_fee_scope_v2(text, text, integer, text, text) from public, anon, authenticated;

create or replace function security.mdg_fees_capture_trg_v1()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare v_country uuid; v_course uuid := coalesce(new.course_id, old.course_id); v_scope jsonb;
begin
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = v_course;
  -- s1544 (F7): scope v2 carries the fee type, so a regulatory total and the provider's own tuition are separate scopes
  if tg_op in ('INSERT', 'UPDATE') then
    v_scope := security.mdg_fee_scope_v2(new.fee_type, new.audience, new.fee_year, new.currency_code::text, new.basis);
    perform security.mdg_completeness_mark_v1('course', new.course_id, 'fees', v_scope, v_country, 7, 7, 'course_fees:' || tg_op || ':' || new.id::text);
    update pipeline.entity_completeness e set scope_version = 2
     where e.entity_type = 'course' and e.entity_id = new.course_id and e.domain = 'fees' and e.scope_key = security.mdg_scope_key_v1(v_scope) and e.scope_version <> 2;
  end if;
  if tg_op = 'DELETE' or (tg_op = 'UPDATE' and (old.course_id, old.fee_type, old.audience, old.fee_year, old.currency_code, old.basis)
                                               is distinct from (new.course_id, new.fee_type, new.audience, new.fee_year, new.currency_code, new.basis)) then
    v_scope := security.mdg_fee_scope_v2(old.fee_type, old.audience, old.fee_year, old.currency_code::text, old.basis);
    perform security.mdg_completeness_mark_v1('course', old.course_id, 'fees', v_scope, v_country, 7, 7, 'course_fees:' || tg_op || ':' || old.id::text);
    update pipeline.entity_completeness e set scope_version = 2
     where e.entity_type = 'course' and e.entity_id = old.course_id and e.domain = 'fees' and e.scope_key = security.mdg_scope_key_v1(v_scope) and e.scope_version <> 2;
  end if;
  return null;
end $function$;

-- 2 and 3. backfill v2 for active fee rows, and seed the missing next-year provider tuition scope
insert into pipeline.entity_completeness (entity_type, entity_id, domain, scope_key, scope_version, scope_payload, country_id, target_mask, applicability_known_mask, applicable_mask,
                                          verified_mask, fresh_mask, dirty_mask, ready_mask, locked_mask, revision, last_evaluated_revision, next_evaluate_at, next_freshness_at, provenance_ref)
select 'course', g.course_id, 'fees', security.mdg_scope_key_v1(g.scope), 2, g.scope, g.country_id, 7, 7, 7, g.vm, g.vm, 0,
       case when g.locked then 0 else 7 & ~g.vm end, case when g.locked then 7 else 0 end, 1, 1,
       case when g.locked or g.vm = 7 then null else now() end,
       case when g.vm > 0 then now() + interval '30 days' end,  -- fixed: the 30-day source obligation (design section 6), as in s1538
       g.prov
  from (
    select f.course_id, p.country_id, security.mdg_fee_scope_v2(f.fee_type, f.audience, f.fee_year, f.currency_code::text, f.basis) scope,
           (case when bool_and(f.amount is not null) then 1 else 0 end) | (case when bool_and(f.currency_code is not null) then 2 else 0 end)
             | (case when bool_and(nullif(btrim(f.basis), '') is not null) then 4 else 0 end) vm,
           exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = f.course_id and m.field in ('tuition', 'all')) locked,
           'backfill:s1544' prov
      from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' join catalogue.providers p on p.id = c.provider_id
     where f.status = 'active'
     group by f.course_id, p.country_id, f.fee_type, f.audience, f.fee_year, f.currency_code, f.basis
    union all
    select c.id, p.country_id,
           security.mdg_fee_scope_v2('provider_current_tuition', 'international', extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1, null, null), 0,  -- fixed: next Melbourne year
           exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field in ('tuition', 'all')),
           'seed:s1544 next-year provider tuition missing'
      from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
     where c.lifecycle_status = 'active' and coalesce(c.open_to_international, false)
       and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                          and f.audience = 'international' and f.fee_year = extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)) g
on conflict do nothing;  -- a row the capture trigger already wrote is newer and is kept

-- 4. the v1 rows leave the evaluation schedule (kept, not deleted)
update pipeline.entity_completeness e
   set dirty_mask = 0, ready_mask = 0, next_evaluate_at = null, next_freshness_at = null,
       provenance_ref = left(coalesce(e.provenance_ref, '') || ' | superseded:s1544 (fee scope v2 adds the fee type)', 500)
 where e.domain = 'fees' and coalesce(e.scope_payload->>'v', '1') = '1';

comment on function security.mdg_fee_scope_v2(text, text, integer, text, text) is 'CF-247 s1544 (F7): fee completeness scope v2 = fee type x audience x fee year x currency x basis; a regulatory total and the provider''s own tuition are separate scopes.';

-- 5. post-check: no canonical change; v2 reproduces the 2027 baseline; regulatory totals are their own scopes
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); v_y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1; v_cov int; v_miss int; v_reg int;
begin
  select * into b from s1544_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1544 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1544 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1544 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fee_rows
     or (select max(f.updated_at) from catalogue.course_fees f) is distinct from b.fee_changed
     or (select sum(f.amount) from catalogue.course_fees f where f.status = 'active') is distinct from b.fee_sum then
    raise exception 's1544 post-check: a canonical fee row changed';
  end if;
  select count(distinct e.entity_id) filter (where e.verified_mask & 1 = 1), count(distinct e.entity_id) filter (where e.verified_mask = 0)
    into v_cov, v_miss
    from pipeline.entity_completeness e
   where e.domain = 'fees' and e.scope_version = 2 and e.scope_payload->>'fee_type' = 'provider_current_tuition'
     and e.scope_payload->>'audience' = 'international' and (e.scope_payload->>'fee_year')::int = v_y;
  if v_cov < 1 or v_miss < 1 then raise exception 's1544 post-check: next-year provider tuition scopes not seeded (covered %, missing %)', v_cov, v_miss; end if;
  select count(*) into v_reg from pipeline.entity_completeness e
   where e.domain = 'fees' and e.scope_version = 2 and e.scope_payload->>'fee_type' in ('tuition', 'non_tuition', 'estimated_total_course_cost');
  if v_reg < 1 then raise exception 's1544 post-check: regulatory totals have no scope of their own'; end if;
  if exists (select 1 from pipeline.entity_completeness e where e.domain = 'fees' and coalesce(e.scope_payload->>'v', '1') = '1' and (e.dirty_mask <> 0 or e.next_evaluate_at is not null)) then
    raise exception 's1544 post-check: a v1 fee scope is still scheduled';
  end if;
  raise notice 's1544: next-year provider tuition scopes: covered %, missing %; regulatory scopes %', v_cov, v_miss, v_reg;
end $post$;
