-- CF-247 s2381 AdmitNow-Scholarships (approved 21 December 2026 13:37; S2-BUILD-FINISH-V743 §8c item 3; COORD-S1 release 665 §2). One university's scholarships on demand.
--   * Gap: every scholarship job is off, and each step picks across all universities, so a lane cannot bring one university's awards up to date.
--   * Fix: public.svc_scholarships_admit_now_v1(lane, provider, step, preview), under the lane's own key, for one university:
--       - step read: its award pages that are due are asked for, at most scholarship setting read_limit at a time, and the existing worker mode
--         scholarship_read is asked for that many. The worker takes asked pages first (public.svc_scholarship_read_next) and records each through the
--         existing recorder;
--       - step publish: its awards that pass every existing publishing check (security.scholarship_publishability_for_v1), are not blocked in Layer 4 and
--         are not shown yet are published, only while the existing setting auto_publish is on. One standard receipt an award, with the way back.
--     Preview (the default) asks and writes nothing. Every answer counts what is due, what may be published and why each other award may not.
--   * Not started here, and said so in the answer: discovery (its picker takes no university) and the extraction of new pages (a paid model step). An
--     award already shown that no longer passes is counted, never taken off: that stays a person's decision.
-- G3 untouched. Nothing dropped or deleted. No new table, job, schedule or setting; no university, country or word of a page in the code.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2381-admit-now-scholarships-contract.spec.mjs; rolled-back database test supabase/tests/s2381_admit_now_scholarships.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create function public.svc_scholarships_admit_now_v1(p_lane text, p_provider uuid, p_step text default 'read', p_preview boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2381: one university's scholarships on demand, through the existing reader, recorder and publishing checks
declare v_actor uuid; v_lane text := lower(btrim(coalesce(p_lane, ''))); v_due uuid[]; v_wait int; v_stuck int; v_ok uuid[]; v_why jsonb; v_fail int; v_on boolean; v_done int := 0; v_ref text;
        v_new int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select x.actor_user_id into v_actor from pipeline.ondemand_api_actors x where x.lane = v_lane and x.enabled;
  if not found then raise exception 'not an on-demand lane' using errcode = '42501'; end if;
  if p_step is null or (p_step <> 'read' and p_step <> 'publish') then raise exception 'INVALID_INPUT: the step is read or publish' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active')
     or exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p_provider) then
    raise exception 'INVALID_INPUT: not an active, published university' using errcode = '22023'; end if;
  if security.provider_sch_search_off_v1(p_provider) then raise exception 'INVALID_INPUT: scholarships are switched off for this university' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('cf247_s2381_scholarships'), hashtext(p_provider::text));

  -- pages due, asked for and not read yet, and given up after the reader's own number of tries
  select coalesce(array_agg(g.scholarship_id order by g.read_at nulls first, g.scholarship_id) filter (where g.due and not g.asked and g.attempts < 5), '{}'),  -- fixed: the picker's own number of tries
         count(*) filter (where g.asked and g.attempts < 5), count(*) filter (where (g.due or g.asked) and g.attempts >= 5)
    into v_due, v_wait, v_stuck
    from (select sp.scholarship_id, sp.read_at, sp.attempts, coalesce(sp.next_read_at <= now(), false) due,
                 (sp.requested_at is not null and coalesce(sp.read_at, '-infinity') < sp.requested_at) asked
            from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id
           where s.provider_id = p_provider and s.lifecycle_status = 'active') g;
  -- what the existing checks say of each of its awards
  with c as materialized (
    select f.scholarship_id, f.publishable, f.missing, coalesce(s.publication_status, 'unpublished') = 'published' shown,
           exists (select 1 from security.layer4_search_blocked_scholarships b where b.scholarship_id = s.id) blocked
      from security.scholarship_publishability_for_v1(array(select s0.id from scholarship.scholarships s0 where s0.provider_id = p_provider and s0.lifecycle_status = 'active')) f
      join scholarship.scholarships s on s.id = f.scholarship_id)
  select coalesce((select array_agg(c.scholarship_id order by c.scholarship_id) from c where c.publishable and not c.shown and not c.blocked), '{}'),
         (select count(*) from c where c.shown and not c.publishable),
         coalesce((select jsonb_object_agg(z.m, z.n) from (select m, count(*) n from c, unnest(c.missing) m where not c.shown group by m) z), '{}'::jsonb)
         || case when exists (select 1 from c where c.publishable and not c.shown and c.blocked)
                 then jsonb_build_object('blocked in Layer 4', (select count(*) from c where c.publishable and not c.shown and c.blocked)) else '{}'::jsonb end
    into v_ok, v_fail, v_why;
  select count(*) into v_new from pipeline.scholarship_page_candidates k
   where k.provider_id = p_provider and k.admitted_scholarship_id is null and k.matched_scholarship_id is null
     and k.admit_status is null;
  v_on := security.scholarship_setting('auto_publish', 0) >= 1;

  if not p_preview and p_step = 'read' and cardinality(v_due) > 0 then
    v_due := v_due[1:greatest(1, least(security.scholarship_setting('read_limit', 20)::int, 40))];  -- fixed: the picker takes at most 40 at once
    update pipeline.scholarship_pages sp set requested_at = now() where sp.scholarship_id = any (v_due);
    v_done := cardinality(v_due);
    perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'scholarship_read', 'limit', v_done));
  elsif not p_preview and p_step = 'publish' and v_on and cardinality(v_ok) > 0 then
    v_ref := 'admit now ' || v_lane || ' ' || to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY HH24:MI');
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    select 'scholarships', 'scholarship_admit_now_publish', s.id::text,
           jsonb_build_object('contract', 'pilot_write_v1', 'by', v_lane, 'table', 'scholarship.scholarships', 'field', 'publication_status', 'write', 'update', 'row_id', s.id,
                              'provider_id', s.provider_id, 'source_id', s.source_id, 'evidence_id', s.evidence_id,
                              'before', jsonb_build_object('publication_status', s.publication_status), 'after', jsonb_build_object('publication_status', 'published'),
                              'reversible', true, 'reverse', jsonb_build_object('publication_status', s.publication_status), 'batch', v_ref,
                              'decision', 'CF-247 s2381: passes every publishing check; setting auto_publish is on'), v_actor
      from scholarship.scholarships s where s.id = any (v_ok);
    update scholarship.scholarships set publication_status = 'published', updated_at = now() where id = any (v_ok);
    insert into pipeline.scholarship_publication_batches (kind, approval_ref, scholarship_ids) values ('publish', v_ref, v_ok);
    insert into search.refresh_requests (requested_by) values (v_ref || ': ' || cardinality(v_ok) || ' published');
    v_done := cardinality(v_ok);
  end if;
  if not p_preview then
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('scholarships', 'scholarships_admit_now', p_provider::text, jsonb_build_object('lane', v_lane, 'step', p_step, 'done', v_done), v_actor);
  end if;
  return jsonb_build_object('provider_id', p_provider, 'lane', v_lane, 'step', p_step, 'preview', p_preview, 'done', v_done,
    'read', jsonb_build_object('due', case when p_preview or p_step <> 'read' then cardinality(v_due) else null end, 'asked', v_wait + case when p_step = 'read' then v_done else 0 end, 'given_up', v_stuck),
    'publish', jsonb_build_object('may_be_published', cardinality(v_ok), 'automatic_publishing', v_on, 'not_yet_because', v_why, 'shown_but_failing', v_fail),
    'not_started', jsonb_build_object('new_pages_to_extract', v_new, 'why', 'discovery and the paid extraction are not part of this call'));
end $function$;
revoke all on function public.svc_scholarships_admit_now_v1(text, uuid, text, boolean) from public, anon, authenticated;
comment on function public.svc_scholarships_admit_now_v1(text, uuid, text, boolean) is
  'CF-247 s2381 AdmitNow-Scholarships: one university''s scholarships on demand under a lane key. Step read asks the existing reader for its due award pages; step publish publishes its awards that pass every existing check, with a receipt each. Preview by default. Starts no discovery and no paid extraction; takes nothing off.';

do $post$
begin
  if has_function_privilege('anon', 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', 'execute')
     or has_function_privilege('authenticated', 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', 'execute') then
    raise exception 's2381 read-back: the function is open to a caller without the service role'; end if;
end $post$;
