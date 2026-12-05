-- CF-247 s1671 (S2-Build, 6 Dec 2026; COORD-20261206-202 (1)): an admitted cycle's bursts settle their clean members and end 'drained'.
--   Found (COORD-202): daily cycle 44517841's bursts 0d5672d5 (fees) and 154ae8fe (intakes) sat at 2 and 50 delivered, 870 and 763 pending, from
--   03:35 to max_until (07:15): every pending member's completeness row was clean (dirty_mask 0) and evaluated, but 'ready' (applicable, no value),
--   so security.mdg_burst_step_v1 could neither deliver nor hold it, and a new start of the same domain and country was refused until max_until.
--   Fix: security.mdg_cycle_step_v1, for a cycle that has been admitted, steps each burst (which delivers and holds as before), then settles every
--   member still pending whose completeness row is clean and evaluated at or after its start revision: it is handed over at once (its row will not
--   change from this cycle), counted as unchanged (revision equal to the start) or ready (written but still missing a value); then steps the burst
--   again, so it ends 'drained' when no member is pending. The counts go into the cycle report (bursts.<domain>.settled_clean). A member that is
--   still dirty waits for job mdg-evaluate, as before. A cycle that is not admitted is unchanged.
--   The cohort state stays within its existing values (pending, delivered, held, handed_over); a separate 'unchanged' state would need a check
--   constraint change, which goes to the Platform Admin as a paste file if wanted.
-- Replaces: security.mdg_cycle_step_v1 (md5 633ab278…), in place: one exact replacement.
-- Retires: an admitted cycle's bursts waiting for max_until when nothing is left to settle.
-- No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure)) not like '633ab278%' then raise exception 's1671 pre-check: cycle step'; end if;
end $pre$;

do $s$
declare d text := pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure); o text;
begin
  o := $o$declare cy pipeline.mdg_cycles%rowtype; d text; v_steps jsonb := '{}'::jsonb; v_s jsonb; v_all_steady boolean := true;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1671: declare not found once'; end if;
  d := replace(d, o, o || $n$ v_unch int; v_ready int;$n$);
  o := $o$    v_s := security.mdg_burst_step_v1((cy.bursts->d->>'burst_id')::uuid);
$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1671: burst step not found once'; end if;
  d := replace(d, o, o || $n$    -- s1671 (COORD-202): once the cycle is admitted, a member still pending whose row is clean and evaluated since its start is handed over now
    if cy.state = 'admitted' and v_s->>'state' = 'draining' then
      with z as (update pipeline.mdg_burst_cohort k set state = 'handed_over', settled_at = clock_timestamp()
                   from pipeline.entity_completeness e
                  where k.burst_id = (cy.bursts->d->>'burst_id')::uuid and k.state = 'pending'
                    and e.entity_type = k.entity_type and e.entity_id = k.entity_id and e.domain = k.domain and e.scope_key = k.scope_key
                    and e.dirty_mask = 0 and e.last_evaluated_revision >= k.start_revision
                 returning e.revision = k.start_revision unch)
      select count(*) filter (where unch), count(*) filter (where not unch) into v_unch, v_ready from z;
      if v_unch + v_ready > 0 then
        v_s := security.mdg_burst_step_v1((cy.bursts->d->>'burst_id')::uuid) || jsonb_build_object('settled_clean', jsonb_build_object('unchanged', v_unch, 'ready', v_ready));
      end if;
    end if;
$n$);
  execute d;
end $s$;
