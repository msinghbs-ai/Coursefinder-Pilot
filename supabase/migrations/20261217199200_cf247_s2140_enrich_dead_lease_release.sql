-- CF-247 s2140 Engine-ReaderGateMaintenance: an AI enrichment lease that ran out long ago, with nothing claiming it, is released with a reason
-- so Read now can start again (COORD-S1 release 115 §3 lease half, release 116 item 3; S3-Build QA HOLD on #2463 at 3692cd4c, 21 Dec 2026
-- 20:18:47, item 3; MARATHON-PLAN §4 item 5).
--   * Fault (live 22 Dec 2026 03:30 AEDT): 25 pipeline.field_enrich_items rows have been state leased since 3 Dec (lease 4 minutes, attempts 1,
--     e.g. UNSW 498596, entry_requirements). Only svc_enrich_ai_next re-claims an expired lease, and only while the AI worker runs; the
--     ops lifecycle close (security.ops_lease_orphan_close_v1) acts only at the attempt cap and is switched off (ops.lease_orphan_close_on 0,
--     job ops-job-lifecycle inactive); svc_ai_key_limit_release_v1 gives an item back as ai, which still counts as in flight. Read now counts
--     every leased row of the university as in flight (security.aer_read_now_plan_v1, public.admin_entry_requirements), so one dead lease
--     blocks the university's entry-requirements Read now for good.
--   * Fix:
--       - new G2 setting pipeline enrich.lease_dead_after_minutes (60): a lease that ran out this long ago is dead (the worker re-claims a
--         live one within minutes);
--       - security.enrich_lease_dead_release_v1(provider, field, reason, actor): one university (and one field, or all), only rows in state
--         leased whose lease ran out more than the setting ago: set failed with the reason, lease cleared, and one admin_control_events row
--         (enrich_lease_released) listing them. A live lease, a row waiting (queued, waiting, ai) and a reviewer packet (review) are never
--         touched. A reason is required;
--       - both Read now routes (security.aer_read_now_v1 before its plan; public.admin_entry_requirements before its in-flight check) release
--         the university's dead entry-requirements leases first, with the Read now reason.
-- No catalogue value. G3 untouched (neither route is a consumer API). Nothing dropped or deleted. No job or schedule; one setting.
-- Replaces: a dead enrichment lease counted as a read in flight for ever
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2140-enrich-dead-lease-release-contract.spec.mjs; rolled-back database test supabase/tests/s2140_enrich_dead_lease_release.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'enrich.lease_dead_after_minutes', 'AI reads: release a lease that ran out this long ago',
        'An AI read lease that ran out this long ago, with no worker claiming it again, is released as failed with a reason the next time Read now runs for that university, so the university''s Read now is no longer blocked. A live lease and a reviewer packet are never touched.',
        'number', to_jsonb(60), 10, 10080, 'minutes', 3816, 'CF-247 s2140 (release 115 §3, release 116 item 3)', 'Job sizes', 'security.enrich_lease_dead_release_v1 (s2140)')
on conflict (toolset_key, key) do nothing;

create or replace function security.enrich_lease_dead_release_v1(p_provider uuid, p_field text, p_reason text, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2140: one university's AI read leases that ran out more than enrich.lease_dead_after_minutes ago are released (failed, with the reason)
declare v_min int := greatest(10, security.pipeline_num_v1('enrich.lease_dead_after_minutes', 60)::int);  -- fixed: never below the setting's minimum
        v_ids bigint[]; v_ev bigint;
begin
  if p_provider is null then raise exception 'INVALID_INPUT: a university is required' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  with t as (select e.id from pipeline.field_enrich_items e
              where e.provider_id = p_provider and (p_field is null or e.field = p_field)
                and e.state = 'leased' and e.leased_until is not null and e.leased_until < now() - make_interval(mins => v_min)
              order by e.id for update skip locked),
  u as (update pipeline.field_enrich_items e set state = 'failed', leased_until = null, updated_at = now(),
               reason = left(coalesce(e.reason || '; ', '') || 'lease ran out ' || to_char(e.leased_until at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI')
                             || ' with no claim; released: ' || btrim(p_reason), 300)
          from t where e.id = t.id returning e.id)
  select array_agg(u.id order by u.id) into v_ids from u;
  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('released', 0, 'after_minutes', v_min); end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('enrich', 'enrich_lease_released', p_provider::text,
          jsonb_build_object('provider_id', p_provider, 'field', p_field, 'items', to_jsonb(v_ids), 'after_minutes', v_min, 'reason', left(btrim(p_reason), 300)), p_actor)
  returning id into v_ev;
  return jsonb_build_object('released', cardinality(v_ids), 'items', to_jsonb(v_ids), 'after_minutes', v_min, 'event', v_ev);
end $function$;
revoke all on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) from public, anon, authenticated;
comment on function security.enrich_lease_dead_release_v1(uuid, text, text, uuid) is
  'CF-247 s2140: releases one university''s AI read leases (one field or all) that ran out more than enrich.lease_dead_after_minutes ago: failed with the reason, logged as enrich_lease_released. Never a live lease, a waiting row or a reviewer packet.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2140 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2140 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure, '482ebe7a62a16b1968638a3583acc7c4',
  array[$oa$  v_plan := security.aer_read_now_plan_v1(p_provider, p_course);$oa$],
  array[$na$  -- CF-247 s2140: the university's dead entry-requirements leases are released first (they are no read in flight)
  perform security.enrich_lease_dead_release_v1(coalesce(p_provider, (select c.provider_id from catalogue.courses c where c.id = p_course)),
                                                'entry_requirements', v_reason, p_actor);
  v_plan := security.aer_read_now_plan_v1(p_provider, p_course);$na$]);

select pg_temp.cf_edit_def('public.admin_entry_requirements(text,jsonb)'::regprocedure, 'de75d0372c0e8a8b729bae69190211f0',
  array[$ob$    if exists (select 1 from pipeline.field_enrich_items f where f.course_id = v_cid and f.field = 'entry_requirements' and f.state in ('queued', 'waiting', 'ai', 'leased', 'review')) then
      raise exception 'a read of this course is already in progress or waits in Layer 4';$ob$],
  array[$nb$    -- CF-247 s2140: the university's dead entry-requirements leases are released first (they are no read in flight)
    perform security.enrich_lease_dead_release_v1((select c.provider_id from catalogue.courses c where c.id = v_cid), 'entry_requirements', v_reason, auth.uid());
    if exists (select 1 from pipeline.field_enrich_items f where f.course_id = v_cid and f.field = 'entry_requirements' and f.state in ('queued', 'waiting', 'ai', 'leased', 'review')) then
      raise exception 'a read of this course is already in progress or waits in Layer 4';$nb$]);

-- read-back
do $rb$
begin
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'enrich.lease_dead_after_minutes'
                   and label is not null and min_value is not null and max_value is not null and unit is not null and used_by is not null) then
    raise exception 's2140 read-back: the setting is missing or incomplete'; end if;
  if strpos(pg_get_functiondef('security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure), 'perform security.enrich_lease_dead_release_v1(') = 0
     or strpos(pg_get_functiondef('public.admin_entry_requirements(text,jsonb)'::regprocedure), 'perform security.enrich_lease_dead_release_v1(') = 0 then
    raise exception 's2140 read-back: a Read now route does not release dead leases first'; end if;
end $rb$;
