-- CF-247 s2316 Intakes-RelookAfterCopyRead (approved by name, COORD-S1 release 510 §2, 30 Dec 2026; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, word or date.
--   The calendar writer asks the fill gate before each start. When the row's own copy has no page reading yet, the gate answers INTAKE_EVIDENCE_NOT_READ and the writer stores the row as
--   looked at, with no revisit time. The reading is not one of the planner's inputs, so when it arrives the row stays asleep for good.
--   Now a row held for that one reason is looked at once more when its own copy has a good fields_v1 reading newer than the hold. Every other hold sleeps as before.
--   The gate, the start rules and the writer are unchanged: a woken row is judged again by every one of them.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.intake_dates_plan_v3 (one place edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2316-intakes-relook-after-copy-read-contract.spec.mjs; rolled-back database test supabase/tests/s2316_intakes_relook_after_copy_read.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from '7d5a4f09b98106e96192d147049ed96e' then
    raise exception 's2316 pre-flight: security.intake_dates_plan_v3 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.intake_dates_plan_v3(uuid[],integer)'::regprocedure); a text; b text;
begin
  a := $a$                          and (d.next_revisit_at is null or d.next_revisit_at > now()))
    ) q0) q
$a$;
  b := $b$                          and (d.next_revisit_at is null or d.next_revisit_at > now())
                          -- s2316: "the copy is not read yet" is a passing state, not a decision: once the row's own copy has a good page reading (the one the fill gate takes) newer than
                          -- that hold, the row is looked at once more. Each look stores its own time, so only a newer reading wakes it again. The gate decides as before
                          and not (d.reason = 'held by the reader path gate: INTAKE_EVIDENCE_NOT_READ'
                                   and exists (select 1 from pipeline.reader_job_item_results z
                                                where z.evidence_id = i.evidence_id and z.route = 'fields_v1' and z.status = 'ok' and z.recorded_at > d.applied_at)))
    ) q0) q
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2316: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from '7d983542c825a0f560fbd10eb9e73359' then
    raise exception 's2316 read-back: security.intake_dates_plan_v3 is not the definition of this change'; end if;
end $post$;
