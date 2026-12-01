-- CF-247 s1481 (30 Nov 2026, S2-Build, PC-20261130-WEEKEND-24X7-DELIVERY; Platform Admin decision P2 on admin #1452; contract: S1-Portal-Admin-Config design
-- v1.4 §24.8 (S7c), acceptance A14-A16, tests N63-N66; S2-Build retains the shared Portal database objects, admin #1293 comment 7276840462):
--   setting portal.activity_max_rows_per_person (200, 20-1000 rows);
--   security.portal_activity_trim_v1(uuid): after each write, the person's own oldest pipeline.portal_activity rows beyond the limit are removed, never a
--     row seen within portal.edit_lock_minutes (those feed the colleague notice on proposals); called by public.portal_activity_touch_v1 and the two proposal
--     functions that write activity (portal_proposal_save_v1, portal_proposal_get_v1), each by one md5-guarded exact-text edit after its activity write;
--   public.portal_activity_clear_v1(): Clear history for the signed-in person (Viewer and above, auth.uid() only): removes their activity rows except proposal
--     opens inside edit_lock_minutes, returns {removed}, and writes one admin_control_events row (area portal_activity, action cleared, detail {removed}).
-- Proposals, proposal versions, reports, preferences, settings, security and audit rows are never touched. No job and no schedule. The migration itself
-- removes no row: trimming happens only on a person's next write.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1481: consumer API is not 75/48 with no drift: %', v; end if;
  if to_regprocedure('public.portal_activity_clear_v1()') is not null or to_regprocedure('security.portal_activity_trim_v1(uuid)') is not null then raise exception 'CF-247 s1481: the activity functions already exist'; end if;
end $pre$;

create temp table s1481_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron, (select count(*) from pipeline.portal_activity) activity,
         (select count(*) from pipeline.portal_proposals) proposals, (select count(*) from pipeline.portal_user_prefs) prefs;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'activity_max_rows_per_person', 'Portal: recent activity kept per person',
   'Each person keeps at most this many recent-activity rows (searches, courses, providers, scholarships and proposals opened). The oldest beyond the limit are removed when the person next writes one; a proposal opened within the colleague-notice window is always kept. Proposals, reports and settings are never touched.',
   'number', to_jsonb(200), 20, 1000, 'rows', 6125, 'Portal', 'security.portal_activity_trim_v1 (public.portal_activity_touch_v1, portal_proposal_save_v1, portal_proposal_get_v1)', 'CF-247 s1481 S7c (Platform Admin decision P2, admin #1452)')
on conflict do nothing;

create or replace function security.portal_activity_trim_v1(p_uid uuid)
returns integer language plpgsql security definer set search_path = '' as $function$
declare
  v_max integer := greatest(coalesce(security.portal_setting_v1('activity_max_rows_per_person'), 200), 1);  -- fixed: the setting's own default
  v_lock integer := greatest(coalesce(security.portal_setting_v1('edit_lock_minutes'), 15), 1);  -- fixed: the setting's own default
  v_n integer;
begin
  if p_uid is null then return 0; end if;
  delete from pipeline.portal_activity a
   using (select kind, ref from pipeline.portal_activity where user_id = p_uid order by seen_at desc, kind, ref offset v_max) o
   where a.user_id = p_uid and a.kind = o.kind and a.ref = o.ref and a.seen_at <= now() - make_interval(mins => v_lock);
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
comment on function security.portal_activity_trim_v1(uuid) is 'CF-247 s1481 (S7c): removes one person''s oldest Portal activity rows beyond portal.activity_max_rows_per_person, never a row seen within portal.edit_lock_minutes; called after each activity write. Granted to nobody.';
revoke all on function security.portal_activity_trim_v1(uuid) from public, anon, authenticated;

create or replace function public.portal_activity_clear_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_uid uuid := auth.uid(); v_lock integer; v_n integer;
begin
  perform security.portal_rank_v1(1);  -- fixed: Viewer and above
  v_lock := greatest(coalesce(security.portal_setting_v1('edit_lock_minutes'), 15), 1);  -- fixed: the setting's own default
  delete from pipeline.portal_activity
   where user_id = v_uid and not (kind = 'proposal' and seen_at > now() - make_interval(mins => v_lock));
  get diagnostics v_n = row_count;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('portal_activity', 'cleared', null, jsonb_build_object('removed', v_n), v_uid);
  return jsonb_build_object('removed', v_n);
end $function$;
comment on function public.portal_activity_clear_v1() is 'CF-247 s1481 (S7c): Clear history. Removes the signed-in person''s Portal activity rows except proposal opens inside portal.edit_lock_minutes; returns {removed}; one admin_control_events row with the count only.';
revoke all on function public.portal_activity_clear_v1() from public, anon;
grant execute on function public.portal_activity_clear_v1() to authenticated;

do $w$
declare d text; f text; m text; a text; n int;
begin
  for f, m, a in values
    ('public.portal_activity_touch_v1(jsonb)', '94c71fa96d6b975acc03caa6c72d48a2',
     $o$on conflict (user_id, kind, ref) do update set label = excluded.label, state = excluded.state, seen_at = excluded.seen_at;$o$),
    ('public.portal_proposal_save_v1(jsonb)', 'a8c637e92f4a9ac1f8755d611cc1192c',
     $o$on conflict (user_id, kind, ref) do update set label = excluded.label, seen_at = excluded.seen_at;$o$),
    ('public.portal_proposal_get_v1(jsonb)', 'c6d02bd4ddae3da1911e5830b59561b5',
     $o$on conflict (user_id, kind, ref) do update set label = excluded.label, seen_at = excluded.seen_at;$o$)
  loop
    d := pg_get_functiondef(f::regprocedure);
    if md5(d) <> m then raise exception 'CF-247 s1481: % is not the live definition this edit was written against', f; end if;
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception 'CF-247 s1481: activity write in % found % times, not once', f, n; end if;
    execute replace(d, a, a || E'\n  perform security.portal_activity_trim_v1(v_uid);  -- s1481 (S7c)');
  end loop;
end $w$;

do $p$
declare v jsonb := security.consumer_api_check_v1(); b record; f text;
begin
  select * into b from s1481_before;
  foreach f in array array['public.portal_activity_touch_v1(jsonb)', 'public.portal_proposal_save_v1(jsonb)', 'public.portal_proposal_get_v1(jsonb)'] loop
    if position('perform security.portal_activity_trim_v1(v_uid);  -- s1481 (S7c)' in pg_get_functiondef(f::regprocedure)) = 0 then raise exception 'post-check: % does not trim', f; end if;
  end loop;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if (select count(*) from pipeline.portal_activity) <> b.activity or (select count(*) from pipeline.portal_proposals) <> b.proposals or (select count(*) from pipeline.portal_user_prefs) <> b.prefs then
    raise exception 'post-check: the migration changed Portal rows';
  end if;
  if pg_catalog.has_function_privilege('anon', 'public.portal_activity_clear_v1()'::regprocedure, 'execute') then raise exception 'post-check: anon can clear'; end if;
  if pg_catalog.has_function_privilege('authenticated', 'security.portal_activity_trim_v1(uuid)'::regprocedure, 'execute') or pg_catalog.has_function_privilege('anon', 'security.portal_activity_trim_v1(uuid)'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can run the trim';
  end if;
  if not pg_catalog.has_function_privilege('authenticated', 'public.portal_activity_clear_v1()'::regprocedure, 'execute') then raise exception 'post-check: a signed-in person cannot clear'; end if;
end $p$;
