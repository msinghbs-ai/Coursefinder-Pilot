-- CF-247 s1563 (S1-Build, 3 Dec 2026). v7.1 item 2, capture before cutover (Platform Admin direction 13:15 AEDT, Stage 1, part B): ledger backfill.
-- Replaces: the fee completeness rows of scope v1 and v2 (kept, moved out of the fees domain); the intake ledger masks computed by the s1533 seed.
-- Retires: fee scope v1 and v2 ledger rows (domain fees_v2_retired: inert, no due time, nothing deleted).
--
-- Needs s1562 (20261213030000) live: mdg_fee_scope_v3, mdg_backfill_v1. Event capture is already enabled (s1533/s1538, made material-only by s1562) before
-- this backfill, as the design requires (§3.3.5). The backfill inserts only missing keys (an existing key, being newer, is never overwritten).
--   1. Fee rows of scope v1 and v2 move to domain fees_v2_retired with no due or freshness time, so no queue, evaluator or screen counts them.
--   2. Keyset backfill of fees: every active fee scope (fee type, audience, year) and the next-year international tuition target of every active course open
--      to international students, inserted already evaluated (mdg_backfill_v1, 5,000 courses a batch).
--   3. Intake rows (one per active course, from s1533) are recomputed set-based with the s1562 semantics (label, future start date, locks, Layer 4, ready),
--      at their own revision; a missing course is backfilled.
-- No dispatcher route, cron, job or setting is switched on. Nothing dropped or deleted.

-- 1. retire the fee scope v1/v2 rows
update pipeline.entity_completeness
   set domain = 'fees_v2_retired', dirty_mask = 0, ready_mask = 0, next_evaluate_at = null, next_freshness_at = null,
       provenance_ref = 'retired by s1562/s1563: fee scope v2 kept currency and basis in the scope (now field bits); replaced by scope v3', updated_at = now()
 where domain = 'fees' and scope_version < 3;

-- 2. keyset backfill of fees (5,000 courses a batch)
do $bf$
declare v_after uuid := null; r jsonb; v_total int := 0; v_batches int := 0;
begin
  loop
    r := security.mdg_backfill_v1('fees', v_after, 5000);
    v_total := v_total + coalesce((r->>'inserted')::int, 0); v_batches := v_batches + 1;
    exit when coalesce((r->>'done')::boolean, true);
    v_after := (r->>'next_after')::uuid;
    exit when v_batches > 50;  -- fixed: a safety stop well above the active course count / 5,000
  end loop;
  raise notice 's1563: fees backfill inserted % keys in % batches', v_total, v_batches;
end $bf$;

-- 3. intakes: recompute existing rows (set-based, at their own revision) and backfill missing courses
with m as (
  select co.id course_id,
         (case when co.lifecycle_status = 'active' and coalesce(co.open_to_international, false) then 3 else 0 end)::bigint applicable,
         ((case when a.lab then 1 else 0 end) | (case when a.first_start is not null then 2 else 0 end))::bigint verified,
         (case when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id and l.field in ('intakes', 'all')) then 3 else 0 end)::bigint locked,
         (case when exists (select 1 from pipeline.layer4_review_items r where r.entity_id = co.id and r.status = 'pending' and r.field_code like '%intake%') then 3 else 0 end)::bigint l4,
         case when a.first_start is not null then make_timestamptz(extract(year from a.first_start)::int, extract(month from a.first_start)::int,
                                                                    extract(day from a.first_start)::int, 0, 0, 0, 'Australia/Melbourne') + interval '1 day' end next_fresh  -- fixed: a start date passes at midnight after it
    from catalogue.courses co
    left join (select i.course_id, bool_or(i.intake_label is not null) lab,
                      min(i.start_date) filter (where i.start_date >= (now() at time zone 'Australia/Melbourne')::date) first_start  -- fixed: the calendar day in Australia
                 from catalogue.course_intakes i where i.status = 'active' group by 1) a on a.course_id = co.id)
update pipeline.entity_completeness e
   set applicability_known_mask = 3, applicable_mask = m.applicable, verified_mask = m.verified, fresh_mask = m.verified, partial_mask = 0, absence_verified_mask = 0,
       locked_mask = m.locked, l4_pending_mask = m.l4, dirty_mask = 0, ready_mask = m.applicable & ~m.verified & ~m.locked & ~m.l4,
       last_evaluated_revision = e.revision, next_evaluate_at = null, next_freshness_at = m.next_fresh, updated_at = now()
  from m
 where e.entity_type = 'course' and e.domain = 'intakes' and e.entity_id = m.course_id;

do $bi$
declare v_after uuid := null; r jsonb; v_total int := 0; v_batches int := 0;
begin
  loop
    r := security.mdg_backfill_v1('intakes', v_after, 10000);
    v_total := v_total + coalesce((r->>'inserted')::int, 0); v_batches := v_batches + 1;
    exit when coalesce((r->>'done')::boolean, true);
    v_after := (r->>'next_after')::uuid;
    exit when v_batches > 20;  -- fixed: a safety stop well above the active course count / 10,000
  end loop;
  raise notice 's1563: intakes backfill inserted % keys in % batches', v_total, v_batches;
end $bi$;

do $post$
declare v_fees int; v_targets int; v_intl int;
begin
  select count(*) into v_fees from pipeline.entity_completeness where domain = 'fees' and scope_version < 3;
  if v_fees > 0 then raise exception 's1563 post-check: % fee rows of scope v1/v2 remain in the fees domain', v_fees; end if;
  select count(*) into v_targets from pipeline.entity_completeness e where e.domain = 'fees' and e.scope_payload->>'fee_type' = 'provider_current_tuition'
     and e.scope_payload->>'audience' = 'international' and (e.scope_payload->>'fee_year')::int = extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;
  select count(*) into v_intl from catalogue.courses c where c.lifecycle_status = 'active' and coalesce(c.open_to_international, false);
  if v_targets < v_intl then raise exception 's1563 post-check: % next-year tuition targets for % international courses', v_targets, v_intl; end if;
  raise notice 's1563 post-check: next-year targets %, international courses %', v_targets, v_intl;
end $post$;
