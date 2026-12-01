-- CF-247 s1520 (S1-Build; Platform Admin decision 1 Dec 2026 22:21 AEDT: "Build the bounded re-offer job (following the s1364 pattern)
-- restricted strictly to courses whose page has since been proven ... do not blindly retry unproven pages or weaken E13/E16"; SS-Programme-
-- Control 22:43 overnight pass item 2).
-- 4,161 courses have a course-description item skipped by E16 ("no proven course page"); a sample of 60 showed about 1 in 60 now proven.
-- security.cdesc_e16_reoffer_v1 walks those skipped items oldest first (a cursor, batch.cdesc_e16_reoffer items a run), leaves out a course that
-- has a newer description item, already holds a description or is not active, and asks the same proof the reader uses
-- (security.course_page_proven_v1, unchanged). Only a proven course is offered again, through the existing on-demand description path
-- (security.cdesc_on_demand_v1 'start', mode fill: its own gates, locks, day ceiling enrich.course_text_items_per_day and cohort cap
-- run_now.pilot_cap decide; the engine's E16 check runs again when the item is read). Nothing is admitted here; Layer 4 and E13/E16 are unchanged.
-- It runs hourly at :46 as a target of the existing rollup dispatcher (no new cron job). One pass ends when the cursor wraps.
-- G1: a dispatcher target (pipeline.rollup_targets), no cron row. G2: the batch is a setting. G3: not the consumer API; 75/48 checked.
-- Locks, Layer 4 and cron checked. Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new objects

create temp table s1520_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from cron.job where active) cron_active,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('v_mode not in (''fill'', ''recheck'')' in pg_get_functiondef('security.cdesc_on_demand_v1(text,jsonb,integer,uuid)'::regprocedure)) = 0 then
    raise exception 'pre-check: cdesc_on_demand_v1 no longer takes mode fill';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.cdesc_e16_reoffer', 'Course descriptions: E16 re-offer, items checked a run',
   'How many course-description items skipped by the course page check (E16) are looked at in one hourly run. Each is checked with the reader''s own page proof (about 0.7 s); only a course whose page is now proven is offered again.',
   'number', to_jsonb(25), 1, 60, 'items', 2320, 'Course descriptions', 'security.cdesc_e16_reoffer_v1 (rollup target cdesc-e16-reoffer)', 'CF-247 s1520 (Platform Admin 1 Dec 2026 22:21)')
on conflict do nothing;

create table if not exists pipeline.cdesc_e16_reoffer_state (
  id integer primary key default 1 check (id = 1),
  cursor_item bigint not null default 0,
  passes integer not null default 0,
  checked integer not null default 0,
  offered integer not null default 0,
  updated_at timestamptz not null default now()
);
comment on table pipeline.cdesc_e16_reoffer_state is 'CF-247 s1520: the cursor of the E16 re-offer of course descriptions (the last skipped field_enrich_items id looked at), with running counts of pages checked and courses offered again.';
alter table pipeline.cdesc_e16_reoffer_state enable row level security;
revoke all on table pipeline.cdesc_e16_reoffer_state from public, anon, authenticated;
insert into pipeline.cdesc_e16_reoffer_state (id) values (1) on conflict do nothing;

create or replace function security.cdesc_e16_reoffer_v1() returns jsonb
language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1520: re-offer a course description only when the course page that E16 refused is now proven
declare
  v_lim int := security.pipeline_num_v1('batch.cdesc_e16_reoffer', 25)::int;
  v_max int := greatest(security.pipeline_num_v1('run_now.pilot_cap', 20)::int, 1);
  v_cur bigint; v_last bigint; v_seen int := 0; v_checked int := 0; v_ids uuid[] := '{}'; v_chunk uuid[]; v_res jsonb := '[]'::jsonb; r record; i int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cdesc_e16_reoffer')) then return jsonb_build_object('skipped', 'a run is already going'); end if;
  select s.cursor_item into v_cur from pipeline.cdesc_e16_reoffer_state s where s.id = 1 for update;
  for r in select f.id, f.course_id from pipeline.field_enrich_items f
            where f.id > v_cur and f.field = 'description' and f.state = 'skipped' and f.reason like '%(E16)%'
            order by f.id limit v_lim loop
    v_seen := v_seen + 1; v_last := r.id;
    continue when r.course_id = any (v_ids);
    continue when exists (select 1 from pipeline.field_enrich_items n where n.course_id = r.course_id and n.field = 'description' and n.id > r.id);
    continue when not exists (select 1 from catalogue.courses c where c.id = r.course_id and c.lifecycle_status = 'active' and nullif(btrim(c.description), '') is null);
    v_checked := v_checked + 1;
    if security.course_page_proven_v1(r.course_id) then v_ids := v_ids || r.course_id; end if;
  end loop;
  if cardinality(v_ids) > 0 then
    for i in 0 .. (cardinality(v_ids) - 1) / v_max loop
      v_chunk := v_ids[i * v_max + 1 : (i + 1) * v_max];
      begin
        v_res := v_res || security.cdesc_on_demand_v1('start',
          jsonb_build_object('mode', 'fill', 'course_ids', to_jsonb(v_chunk), 'reason', 'E16 re-offer (s1520): the course page E16 refused is now proven',
                             'idempotency_key', 'cdesc-e16-reoffer:' || md5(array_to_string(v_chunk, ','))),
          5, security.system_actor_id());  -- fixed: the platform's own role for a scheduled request (Pipeline Operator or above)
      exception when others then
        v_res := v_res || jsonb_build_object('courses', to_jsonb(v_chunk), 'not_offered', left(sqlerrm, 200));  -- fixed: the length of a recorded refusal
      end;
    end loop;
  end if;
  update pipeline.cdesc_e16_reoffer_state
     set cursor_item = case when v_seen = 0 then 0 else v_last end, passes = passes + case when v_seen = 0 then 1 else 0 end,
         checked = checked + v_checked, offered = offered + cardinality(v_ids), updated_at = now()
   where id = 1;
  return jsonb_build_object('scanned', v_seen, 'checked', v_checked, 'proven', cardinality(v_ids), 'offered', v_res, 'cursor', coalesce(v_last, 0));
end $f$;
comment on function security.cdesc_e16_reoffer_v1() is 'CF-247 s1520: hourly, batch.cdesc_e16_reoffer course-description items skipped by E16 are looked at; a course with no newer item, no description, active, whose page security.course_page_proven_v1 now proves, is offered again through security.cdesc_on_demand_v1 (mode fill). Nothing is admitted here.';
revoke all on function security.cdesc_e16_reoffer_v1() from public, anon, authenticated;

insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('cdesc-e16-reoffer', null, $c$select security.cdesc_e16_reoffer_v1()$c$, md5($c$select security.cdesc_e16_reoffer_v1()$c$),
        '46 * * * *', 'A', 50, true, 'live', 25000,
        's1520 (1 Dec 2026): offers again, through the on-demand description path, the E16-skipped course descriptions whose page is now proven; batch.cdesc_e16_reoffer items a run')
on conflict (target_code) do nothing;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1520_before;
  if (select count(*) from pipeline.rollup_targets where target_code = 'cdesc-e16-reoffer' and enabled and mode = 'live') <> 1 then raise exception 'post-check: target missing'; end if;
  if (select count(*) from pipeline.cdesc_e16_reoffer_state) <> 1 then raise exception 'post-check: state missing'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
end $post$;
