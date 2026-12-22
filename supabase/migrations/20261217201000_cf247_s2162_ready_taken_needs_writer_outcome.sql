-- CF-247 s2162 Engine-D74Checks: a READY fee or intake key counts as taken only when its cycle's writer returned an outcome row for the course
-- (COORD-S1 release 139, 22 Dec 2026 17:45; S1-Build NOTE of 22 Dec 17:08).
--   * Fault (found by the release 137 proof, Flinders combined pages). security.mdg_ready_taken_v1 (s2155) counts a READY check as taken when a
--     cycle holding it had the key in its cohort, was admitted with a write scope that includes the course and its writer did not fail for the
--     course. A writer that skipped the course's rows without any outcome (as the intake writers' primary-code test did before s2157) therefore
--     "took" the key: the same content then routes UNCHANGED_EVIDENCE for ever, no job reads it again, and security.mdg_stranded_reroute_v1
--     does not pick it.
--   * Fix: security.mdg_ready_taken_v1 keeps every s2155 condition and, for a cycle whose writer reports carry per-course outcome lists (s2117 on),
--     also needs an outcome row for the course in that domain (written, unchanged or a named refusal such as held:...; failed:... still means
--     not taken). Three bounded cases keep the s2155 test, so the change re-routes the stranded keys and does not start a re-read loop:
--       - a cycle whose reports carry no outcome lists (before s2117): the writer's per-course result is not recorded, so it cannot be read;
--       - the READY was itself the one retry (reason baseline_not_written): a second pass with no row is not retried again;
--       - the key's own scope already holds an active value (security.mdg_key_served_v1: the same test mdg_stranded_reroute_v1 uses).
--     The keys taken under the old test with no outcome row are then counted and re-routed once by the existing
--     security.mdg_stranded_reroute_v1 (unchanged), which now picks them; its receipt lists every key.
--   * Live definition replaced: security.mdg_ready_taken_v1, prosrc md5 5bb7e177932067233617e69dd989aa2b (read 22 Dec 2026 20:20 AEDT);
--     the migration stops if the live body differs.
-- No catalogue value: no university, address, course code, amount or date in this file. G3 untouched. Nothing dropped or deleted. No setting,
-- job or schedule.
-- Replaces: the s2155 taken test that counted a writer which returned no outcome row for the course (security.mdg_ready_taken_v1)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2162-ready-taken-writer-outcome-contract.spec.mjs; supabase/tests/s2162_ready_taken_writer_outcome.sql (rolled back)

do $g$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_ready_taken_v1(bigint)'::regprocedure)
     is distinct from '5bb7e177932067233617e69dd989aa2b' then
    raise exception 's2162: the live security.mdg_ready_taken_v1 is not the definition this migration replaces';
  end if;
end $g$;

create or replace function security.mdg_key_served_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text)
returns boolean language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2162: the fee or intake key's own scope already holds an active value (the test security.mdg_stranded_reroute_v1 uses):
-- fees, an active fee of the key's audience, fee type and year (no year in the scope: any year); intakes, an active intake in the reporting year.
-- plpgsql so its plans are kept across the many calls of one pass (a SQL function is planned again on every call)
begin
  if p_domain = 'fees' then
    return exists (select 1 from pipeline.entity_completeness e
                     join catalogue.course_fees f on f.course_id = e.entity_id and f.status = 'active'
                      and f.audience is not distinct from (e.scope_payload ->> 'audience')
                      and f.fee_type is not distinct from (e.scope_payload ->> 'fee_type')
                      and (e.scope_payload ->> 'fee_year' is null or f.fee_year = (e.scope_payload ->> 'fee_year')::int)
                    where e.entity_type = p_entity_type and e.entity_id = p_entity_id and e.domain = p_domain and e.scope_key = p_scope_key);
  elsif p_domain = 'intakes' then
    return p_entity_type = 'course'
       and exists (select 1 from catalogue.course_intakes i
                    where i.course_id = p_entity_id and i.status = 'active'
                      and i.intake_year = extract(year from (now() at time zone 'Australia/Melbourne'))::int  -- fixed: the platform's reporting clock (as s2155)
                                          + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
  end if;
  return false;
end $f$;
comment on function security.mdg_key_served_v1(text, uuid, text, text) is
  'CF-247 s2162: whether a fee or intake completeness key''s own scope already holds an active value (release 139).';
revoke all on function security.mdg_key_served_v1(text, uuid, text, text) from public, anon, authenticated;

create or replace function security.mdg_ready_taken_v1(p_outcome bigint)
returns boolean language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2155, s2162: the READY check was taken by a writer: a cycle whose window holds it has the key in its burst cohort for the domain, and
  -- is still running, or was admitted with a write scope that allows the domain and includes the course (no scope: every course), its writer did
  -- not fail for the course and (s2162, release 139) returned an outcome row for the course, unless the cycle's reports carry no outcome lists,
  -- the READY was itself the one retry, or the key's scope already holds an active value
  select exists (
    select 1 from pipeline.source_check_outcomes o
      join pipeline.mdg_cycles y on y.started_at <= o.recorded_at and o.recorded_at <= coalesce(y.ended_at, 'infinity'::timestamptz)
                                and pg_input_is_valid(y.bursts -> o.domain ->> 'burst_id', 'uuid')
      join pipeline.mdg_burst_cohort k on k.burst_id = (y.bursts -> o.domain ->> 'burst_id')::uuid and k.entity_type = o.entity_type
                                      and k.entity_id = o.entity_id and k.domain = o.domain and k.scope_key = o.scope_key
      left join lateral (select case when jsonb_typeof(u.stage_state -> 'ondemand' -> 'write_scope') = 'object' then u.stage_state -> 'ondemand' -> 'write_scope' end ws
                           from pipeline.university_runs u
                          where u.stage_state ? 'cycle' and u.stage_state ->> 'cycle' = y.id::text and jsonb_typeof(u.stage_state -> 'ondemand') = 'object'
                          order by u.started_at desc limit 1) w on true
      -- the cycle's writer reports for the domain: whether they carry outcome lists, and the course's failed and other outcome rows
      cross join lateral (select coalesce(bool_or(jsonb_typeof(j -> 'outcomes') = 'array'), false) lists,
                                 coalesce(bool_or(oc ->> 'course_id' = o.entity_id::text and oc ->> 'key' like 'failed:%'), false) failed,
                                 coalesce(bool_or(oc ->> 'course_id' = o.entity_id::text and oc ->> 'key' not like 'failed:%'), false) has_row
                            from jsonb_array_elements(case when jsonb_typeof(y.report -> o.domain) = 'array' then y.report -> o.domain else '[]'::jsonb end) j
                            left join lateral jsonb_array_elements(case when jsonb_typeof(j -> 'outcomes') = 'array' then j -> 'outcomes' else '[]'::jsonb end) oc on true) wr
     where o.id = p_outcome and o.routed = 'READY'
       and (y.ended_at is null
            or (y.admitted_at is not null and security.ondemand_write_scope_allows_v1(w.ws, o.domain)
                and coalesce(o.entity_id = any (security.ondemand_write_scope_courses_v1(w.ws, o.domain)), true)
                -- a write that failed (the writer raised for the course) is not an outcome: the key is tried again
                and not wr.failed
                -- s2162: a writer that returned no outcome row for the course did not take the key
                and (wr.has_row
                     or not wr.lists                            -- reports from before s2117 record no per-course outcome
                     or o.reason = 'baseline_not_written'       -- the one retry was given: a second silent pass is not retried again
                     or security.mdg_key_served_v1(o.entity_type, o.entity_id, o.domain, o.scope_key)))))
$f$;
comment on function security.mdg_ready_taken_v1(bigint) is
  'CF-247 s2155, s2162: whether a READY source check was taken by a cycle writer (an outcome row for the course; release 136 (a), release 139).';
revoke all on function security.mdg_ready_taken_v1(bigint) from public, anon, authenticated;
