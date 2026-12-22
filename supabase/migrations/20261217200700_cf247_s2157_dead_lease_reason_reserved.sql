-- CF-247 s2157 Engine-ReaderGateMaintenance: a released dead lease keeps its release reason on the item even when the item's earlier reason is
-- already full (S3-Build QA HOLD on #2478 at 48c917a, 22 Dec 2026 04:20:52, both items; deferred QA list, COORD-S1 release 124 item 4 and
-- release 125 §2; MARATHON-PLAN §4).
--   * Fault (s2140, live since 22 Dec 2026 04:05): security.enrich_lease_dead_release_v1 wrote
--     reason = left(old || '; ' || 'lease ran out … released: ' || reason, 300). With 300 characters already in the item's reason (the column's
--     longest live value is 300), the cut removes the whole release marker and the supplied reason from the failed item; only the event keeps it.
--   * Fix: the release text is built first and kept whole (the supplied reason cut to 200 characters on the item; the event keeps up to 300 as
--     before), and the earlier reason gets only the room left, so the item always ends with "released: <reason>". Nothing else changes: the
--     same rows (one university, state leased, run out past enrich.lease_dead_after_minutes), the same failed state, lease cleared, the same
--     enrich_lease_released event. The function is replaced against the definition read live (md5 770228c4).
--   * Item 1 of the HOLD (the control exited at fixture setup): the rolled-back test supabase/tests/s2157_dead_lease_reason_reserved.sql keeps the
--     release helper and restores only the old Read now call path (the release line taken out of security.aer_read_now_v1, inside the test's own
--     undone block), and requires Read now then to stay in_progress because the dead lease still blocks queuing, beside the live path that queues.
-- No catalogue value. G3 untouched (not a consumer API). Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: a release reason cut off the item when its earlier reason was already full
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2157-dead-lease-reason-reserved-contract.spec.mjs; rolled-back database test supabase/tests/s2157_dead_lease_reason_reserved.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pc$
begin
  if md5(replace(pg_get_functiondef('security.enrich_lease_dead_release_v1(uuid,text,text,uuid)'::regprocedure), chr(13), '')) <> '770228c4ba3ce408586f738ccbc20e9b' then
    raise exception 's2157 pre-check: security.enrich_lease_dead_release_v1 changed since it was read';
  end if;
end $pc$;

create or replace function security.enrich_lease_dead_release_v1(p_provider uuid, p_field text, p_reason text, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2140: one university's AI read leases that ran out more than enrich.lease_dead_after_minutes ago are released (failed, with the reason)
-- CF-247 s2157: the release text is kept whole on the item; an earlier reason gets only the room left
declare v_min int := greatest(10, security.pipeline_num_v1('enrich.lease_dead_after_minutes', 60)::int);  -- fixed: never below the setting's minimum
        v_ids bigint[]; v_ev bigint;
begin
  if p_provider is null then raise exception 'INVALID_INPUT: a university is required' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  with t as (select e.id, 'lease ran out ' || to_char(e.leased_until at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI')
                          || ' with no claim; released: ' || left(btrim(p_reason), 200) rel  -- fixed: the supplied reason's room on the item
               from pipeline.field_enrich_items e
              where e.provider_id = p_provider and (p_field is null or e.field = p_field)
                and e.state = 'leased' and e.leased_until is not null and e.leased_until < now() - make_interval(mins => v_min)
              order by e.id for update skip locked),
  u as (update pipeline.field_enrich_items e set state = 'failed', leased_until = null, updated_at = now(),
               reason = case when coalesce(e.reason, '') = '' or 300 - length(t.rel) - 2 <= 0 then left(t.rel, 300)  -- fixed: the item reason's length
                             else left(e.reason, 300 - length(t.rel) - 2) || '; ' || t.rel end  -- fixed: the same length, less the separator
          from t where e.id = t.id returning e.id)
  select array_agg(u.id order by u.id) into v_ids from u;
  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('released', 0, 'after_minutes', v_min); end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('enrich', 'enrich_lease_released', p_provider::text,
          jsonb_build_object('provider_id', p_provider, 'field', p_field, 'items', to_jsonb(v_ids), 'after_minutes', v_min, 'reason', left(btrim(p_reason), 300)), p_actor)  -- fixed: the event reason's length (unchanged)
  returning id into v_ev;
  return jsonb_build_object('released', cardinality(v_ids), 'items', to_jsonb(v_ids), 'after_minutes', v_min, 'event', v_ev);
end $function$;
revoke all on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) from public, anon, authenticated;
comment on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) is
  'CF-247 s2140, s2157: releases one university''s AI read leases (one field or all) that ran out more than enrich.lease_dead_after_minutes ago: failed with the reason (kept whole on the item; an earlier reason gets the room left), logged as enrich_lease_released. Never a live lease, a waiting row or a reviewer packet.';

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.enrich_lease_dead_release_v1(uuid,text,text,uuid)'::regprocedure);
begin
  if strpos(d, 'else left(e.reason, 300 - length(t.rel) - 2) || ''; '' || t.rel end') = 0 then
    raise exception 's2157 read-back: the release text is not kept whole'; end if;
  if strpos(pg_get_functiondef('security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure), 'perform security.enrich_lease_dead_release_v1(') = 0
     or strpos(pg_get_functiondef('public.admin_entry_requirements(text,jsonb)'::regprocedure), 'perform security.enrich_lease_dead_release_v1(') = 0 then
    raise exception 's2157 read-back: a Read now route no longer releases dead leases first'; end if;
end $rb$;
