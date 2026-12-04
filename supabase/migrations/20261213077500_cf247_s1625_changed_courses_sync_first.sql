-- CF-247 s1625 (S2-Build, 5 Dec 2026; COORD-20261205-024, Platform Admin 07:13): changed courses sync first.
--   Website v2 and Zoho serve stored items (pipeline.website_sync_items, pipeline.zoho_sync_items) that rolling scans rebuild: website-sync-check
--   600 items a minute over about 38,000 courses plus providers and logos (about one pass an hour), then zoho-sync-check, which reuses the stored
--   website item. A pilot change therefore reached Zoho one to two hours late (UOW 120535D's Zoho item still had the old link at 07:15 although the
--   catalogue, the projection and api.website_v2_course_item already had the new one).
--   (a) pipeline.sync_priority_events: a course is queued when its catalogue row changes (catalogue.courses), when its projection row is added,
--       changed or removed (search.course_documents), and on every pilot_write_v1 receipt that names it (pipeline.admin_control_events). Receipts are
--       lane 0 and served first; catalogue and projection changes are lane 1. Timestamps alone are not a change. The triggers are statement-level,
--       append-only and never fail the write that fired them (a failure is a warning; the rolling scan stays the safety net).
--   (b) security.sync_priority_drain_v1(consumer, limit): each website-sync-check and zoho-sync-check run first rebuilds the queued courses, at most
--       batch.sync_priority a run, in queue order; the rolling scan carries on with the rest of the run's budget. Zoho serves a queued course only
--       after the website has rebuilt it, so the website item Zoho reuses is the new one. Each consumer keeps its own cursor per lane.
--   (c) pipeline.sync_priority_runs: per run with work, the courses rebuilt, the events served, the lag from change to stored item (largest and
--       median, seconds), and what is still waiting.
--   (d) security.sync_item_readback_v1(course ids): the stored-item read-back. Each course's stored website and Zoho items are compared with a build
--       made now from the live builders: showing (hashes equal), stale, missing, or not published / not in scope; and whether a change is queued.
--   Settings: sync.priority_on (switch, on), batch.sync_priority (courses a run, 200), sync.priority_keep_hours (served events kept, 24).
-- Replaces: security.website_sync_check_v1(integer) (md5 f8095625…) and security.zoho_sync_check_v1(integer) (md5 ea89266f…), in place: two exact
--   replacements each, found once; nothing else in them changes.
-- Retires: waiting for the rolling scan to reach a course a pilot changed before Website v2 and Zoho show the change.
-- No new cron job (the drains run inside the two existing jobs). Nothing dropped or deleted by this migration. Consumer API shapes untouched (G3):
--   the three triggers add no column and change no column.

do $pre$
begin
  if md5(pg_get_functiondef('security.website_sync_check_v1(integer)'::regprocedure)) <> 'f8095625ca8c09526900c78c73a21a91' then
    raise exception 's1625 pre-check: security.website_sync_check_v1'; end if;
  if md5(pg_get_functiondef('security.zoho_sync_check_v1(integer)'::regprocedure)) <> 'ea89266fb8d0bccb6226b463b92aac4e' then
    raise exception 's1625 pre-check: security.zoho_sync_check_v1'; end if;
  if md5(pg_get_functiondef('security.website_sync_item_v1(text,uuid,text)'::regprocedure)) <> 'cd15a2cb4c5cdb72c19c7792d9db430f' then
    raise exception 's1625 pre-check: security.website_sync_item_v1'; end if;
  if md5(pg_get_functiondef('security.zoho_sync_item_v1(text,uuid,text)'::regprocedure)) <> 'a4dce41ec4fd06e5262fdc7eb3e851d0' then
    raise exception 's1625 pre-check: security.zoho_sync_item_v1'; end if;
end $pre$;

-- (a) the queue
create table pipeline.sync_priority_events (
  id bigint generated always as identity primary key,
  course_id uuid not null,
  lane smallint not null check (lane in (0, 1)),
  reason text not null,
  queued_at timestamptz not null default clock_timestamp()
);
comment on table pipeline.sync_priority_events is 'CF-247 s1625: courses whose Website v2 and Zoho stored items are rebuilt first (lane 0 pilot_write_v1 receipts, lane 1 catalogue or projection changes); served events are removed after sync.priority_keep_hours';
create index sync_priority_events_lane_id on pipeline.sync_priority_events (lane, id);
create index sync_priority_events_course on pipeline.sync_priority_events (course_id);
alter table pipeline.sync_priority_events enable row level security;
revoke all on pipeline.sync_priority_events from public, anon, authenticated;
grant select, insert, delete on pipeline.sync_priority_events to service_role;

create table pipeline.sync_priority_cursors (
  consumer text not null check (consumer in ('website', 'zoho')),
  lane smallint not null check (lane in (0, 1)),
  last_id bigint not null default 0,
  updated_at timestamptz not null default now(),
  primary key (consumer, lane)
);
comment on table pipeline.sync_priority_cursors is 'CF-247 s1625: per consumer and lane, the last sync priority event whose course has been rebuilt into the stored items';
alter table pipeline.sync_priority_cursors enable row level security;
revoke all on pipeline.sync_priority_cursors from public, anon, authenticated;
grant select on pipeline.sync_priority_cursors to service_role;
insert into pipeline.sync_priority_cursors (consumer, lane) values ('website', 0), ('website', 1), ('zoho', 0), ('zoho', 1);

create table pipeline.sync_priority_runs (
  id bigint generated always as identity primary key,
  consumer text not null,
  run_at timestamptz not null default now(),
  courses integer not null,
  events integer not null,
  lag_max_s numeric,
  lag_p50_s numeric,
  waiting integer not null,
  oldest_wait_s numeric
);
comment on table pipeline.sync_priority_runs is 'CF-247 s1625: one row per sync run that served or still holds queued courses: courses rebuilt, events served, lag from change to stored item (largest, median), events waiting';
create index sync_priority_runs_at on pipeline.sync_priority_runs (run_at);
alter table pipeline.sync_priority_runs enable row level security;
revoke all on pipeline.sync_priority_runs from public, anon, authenticated;
grant select on pipeline.sync_priority_runs to service_role;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'sync.priority_on', 'Website and Zoho sync: changed courses first', 'Lets the website and Zoho sync runs rebuild the stored items of changed courses before their rolling scan.',
   'number', to_jsonb(1), 0, 1, 'switch', 109, 'Job sizes', 'security.sync_priority_drain_v1 in website-sync-check and zoho-sync-check (s1625)', 'CF-247 s1625 (COORD-20261205-024)'),
  ('pipeline', 'batch.sync_priority', 'Website and Zoho sync: changed courses a run', 'At most this many changed courses are rebuilt first in each website and each Zoho sync run; the rolling scan uses the rest of the run.',
   'number', to_jsonb(200), 10, 1000, 'courses', 110, 'Job sizes', 'security.sync_priority_drain_v1 in website-sync-check and zoho-sync-check (s1625)', 'CF-247 s1625 (COORD-20261205-024)'),
  ('pipeline', 'sync.priority_keep_hours', 'Website and Zoho sync: hours served changes are kept', 'A queued change both consumers have served is kept this long for the lag report, then removed.',
   'number', to_jsonb(24), 1, 168, 'hours', 111, 'Job sizes', 'security.sync_priority_drain_v1 (s1625)', 'CF-247 s1625 (COORD-20261205-024)')
on conflict do nothing;

create function security.sync_priority_enqueue_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
-- s1625: statement-level, append-only; never fails the write that fired it
begin
  begin
    if tg_table_schema = 'pipeline' and tg_table_name = 'admin_control_events' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select distinct (n.detail->>'course_id')::uuid, 0, left('receipt:' || coalesce(n.action, ''), 120)
        from new_rows n
       where (n.detail->>'contract' = 'pilot_write_v1' or n.action = 'pilot_write_v1') and n.detail->>'course_id' ~ '^[0-9a-f-]{36}$';
    elsif tg_table_schema = 'catalogue' and tg_table_name = 'courses' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select n.id, 1, 'catalogue'
        from new_rows n join old_rows o on o.id = n.id
       where (to_jsonb(n) - 'updated_at' - 'last_verified_at') is distinct from (to_jsonb(o) - 'updated_at' - 'last_verified_at');
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'INSERT' then
      insert into pipeline.sync_priority_events (course_id, lane, reason) select n.course_id, 1, 'projection_added' from new_rows n where n.course_id is not null;
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'UPDATE' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select n.course_id, 1, 'projection_changed'
        from new_rows n join old_rows o on o.course_id = n.course_id
       where (to_jsonb(n) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')
             is distinct from (to_jsonb(o) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv');
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'DELETE' then
      insert into pipeline.sync_priority_events (course_id, lane, reason) select o.course_id, 1, 'projection_removed' from old_rows o where o.course_id is not null;
    end if;
  exception when others then
    raise warning 's1625 sync priority enqueue skipped (%): %', tg_table_name, sqlerrm;
  end;
  return null;
end $function$;
comment on function security.sync_priority_enqueue_v1() is 'CF-247 s1625: queues changed courses for Website v2 and Zoho stored-item rebuild (receipts lane 0; catalogue and projection lane 1); never fails the firing write';
revoke all on function security.sync_priority_enqueue_v1() from public, anon, authenticated;

create trigger s1625_sync_priority_receipt after insert on pipeline.admin_control_events
  referencing new table as new_rows for each statement execute function security.sync_priority_enqueue_v1();
create trigger s1625_sync_priority_catalogue after update on catalogue.courses
  referencing new table as new_rows old table as old_rows for each statement execute function security.sync_priority_enqueue_v1();
create trigger s1625_sync_priority_projection_add after insert on search.course_documents
  referencing new table as new_rows for each statement execute function security.sync_priority_enqueue_v1();
create trigger s1625_sync_priority_projection_change after update on search.course_documents
  referencing new table as new_rows old table as old_rows for each statement execute function security.sync_priority_enqueue_v1();
create trigger s1625_sync_priority_projection_remove after delete on search.course_documents
  referencing old table as old_rows for each statement execute function security.sync_priority_enqueue_v1();

-- (b) the drain: one stored course item, built and stored exactly as the rolling scans do
create function security.sync_store_course_v1(p_consumer text, p_key text, p_ref uuid)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare v jsonb; h text; w pipeline.website_sync_items%rowtype; z pipeline.zoho_sync_items%rowtype;
begin
  if p_key is null then return 'no_key'; end if;
  if p_consumer = 'website' then
    v := security.website_sync_item_v1('course', p_ref, p_key);
    h := case when v is null then null else md5((v - 'generated_at' - 'freshness')::text) end;  -- as website_sync_check_v1
    select * into w from pipeline.website_sync_items where entity = 'course' and item_key = p_key;
    if w.item_key is null then
      if v is null then return 'none'; end if;
      insert into pipeline.website_sync_items(entity, item_key, ref_id, hash, seq, item) values ('course', p_key, p_ref, h, nextval('pipeline.website_sync_seq'), v);
      return 'new';
    elsif v is null then
      if w.removed_at is not null then return 'same'; end if;
      update pipeline.website_sync_items set removed_at = now(), hash = null, item = null, seq = nextval('pipeline.website_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'removed';
    elsif w.removed_at is not null then
      update pipeline.website_sync_items set removed_at = null, hash = h, item = v, ref_id = p_ref, seq = nextval('pipeline.website_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'new';
    elsif w.hash is null or w.hash <> h then
      update pipeline.website_sync_items set hash = h, item = v, ref_id = p_ref, seq = nextval('pipeline.website_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'changed';
    elsif w.item is null then
      update pipeline.website_sync_items set item = v where entity = 'course' and item_key = p_key;
    end if;
    return 'same';
  elsif p_consumer = 'zoho' then
    v := security.zoho_sync_item_v1('course', p_ref, p_key);
    h := case when v is null then null else md5((v - 'generated_at' - 'freshness')::text) end;  -- as zoho_sync_check_v1
    select * into z from pipeline.zoho_sync_items where entity = 'course' and item_key = p_key;
    if z.item_key is null then
      if v is null then return 'none'; end if;
      insert into pipeline.zoho_sync_items(entity, item_key, ref_id, hash, seq, item) values ('course', p_key, p_ref, h, nextval('pipeline.zoho_sync_seq'), v);
      return 'new';
    elsif v is null then
      if z.removed_at is not null then return 'same'; end if;
      update pipeline.zoho_sync_items set removed_at = now(), hash = null, item = null, seq = nextval('pipeline.zoho_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'removed';
    elsif z.removed_at is not null then
      update pipeline.zoho_sync_items set removed_at = null, hash = h, item = v, ref_id = p_ref, seq = nextval('pipeline.zoho_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'new';
    elsif z.hash is null or z.hash <> h then
      update pipeline.zoho_sync_items set hash = h, item = v, ref_id = p_ref, seq = nextval('pipeline.zoho_sync_seq'), seq_at = now() where entity = 'course' and item_key = p_key;
      return 'changed';
    elsif z.item is null then
      update pipeline.zoho_sync_items set item = v where entity = 'course' and item_key = p_key;
    end if;
    return 'same';
  end if;
  raise exception 'INVALID_INPUT: consumer must be website or zoho' using errcode = '22023';
end $function$;
comment on function security.sync_store_course_v1(text, text, uuid) is 'CF-247 s1625: rebuild one course''s stored Website v2 or Zoho item, the same build, hash and store rules as the rolling sync checks';
revoke all on function security.sync_store_course_v1(text, text, uuid) from public, anon, authenticated;

create function security.sync_priority_drain_v1(p_consumer text, p_limit integer)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_left int := coalesce(p_limit, 0); v_lane int; v_cur bigint; v_cap bigint; e record; v_seen uuid[] := '{}'; v_key text; v_out text;
        v_lags numeric[] := '{}'; v_courses int := 0; v_events int := 0; v_last bigint; v_stored jsonb := '{}'::jsonb; v_wait int := 0; v_oldest numeric;
        v_keep int;
begin
  if p_consumer not in ('website', 'zoho') then raise exception 'INVALID_INPUT: consumer must be website or zoho' using errcode = '22023'; end if;
  if security.pipeline_num_v1('sync.priority_on', 1) < 1 or v_left < 1 then return jsonb_build_object('courses', 0, 'off', true); end if;
  foreach v_lane in array array[0, 1] loop
    select c.last_id into v_cur from pipeline.sync_priority_cursors c where c.consumer = p_consumer and c.lane = v_lane for update;
    -- Zoho reuses the stored website item, so it serves only what the website has already rebuilt
    v_cap := case when p_consumer = 'zoho' then (select c.last_id from pipeline.sync_priority_cursors c where c.consumer = 'website' and c.lane = v_lane) end;
    v_last := v_cur;
    if v_left > 0 then
      for e in select q.id, q.course_id, q.queued_at from pipeline.sync_priority_events q
                where q.lane = v_lane and q.id > v_cur and (v_cap is null or q.id <= v_cap) order by q.id limit 5000 loop  -- fixed: one read's bound
        if not (e.course_id = any(v_seen)) then
          exit when v_left <= 0;
          v_key := coalesce((select d.course_stable_key from search.course_documents d where d.course_id = e.course_id),
                            (select i.item_key from pipeline.website_sync_items i where i.entity = 'course' and i.ref_id = e.course_id limit 1),
                            (select c.stable_key from catalogue.courses c where c.id = e.course_id));
          v_out := security.sync_store_course_v1(p_consumer, v_key, e.course_id);
          v_stored := v_stored || jsonb_build_object(v_out, coalesce((v_stored->>v_out)::int, 0) + 1);
          v_seen := v_seen || e.course_id; v_courses := v_courses + 1; v_left := v_left - 1;
        end if;
        v_events := v_events + 1; v_last := e.id;
        v_lags := v_lags || extract(epoch from clock_timestamp() - e.queued_at)::numeric;
      end loop;
    end if;
    if v_last > v_cur then update pipeline.sync_priority_cursors set last_id = v_last, updated_at = now() where consumer = p_consumer and lane = v_lane; end if;
    select v_wait + count(*), greatest(v_oldest, max(extract(epoch from clock_timestamp() - q.queued_at)))
      into v_wait, v_oldest
      from pipeline.sync_priority_events q where q.lane = v_lane and q.id > v_last;
  end loop;
  if p_consumer = 'zoho' then
    -- served by both consumers and older than the keep window: removed (a consumed queue)
    v_keep := security.pipeline_num_v1('sync.priority_keep_hours', 24)::int;
    delete from pipeline.sync_priority_events q
     where q.queued_at < now() - make_interval(hours => v_keep)
       and q.id <= (select min(c.last_id) from pipeline.sync_priority_cursors c where c.lane = q.lane);
  end if;
  if v_events > 0 or v_wait > 0 then
    insert into pipeline.sync_priority_runs (consumer, courses, events, lag_max_s, lag_p50_s, waiting, oldest_wait_s)
    select p_consumer, v_courses, v_events, round(max(x), 1), round(percentile_cont(0.5) within group (order by x)::numeric, 1), v_wait, round(v_oldest, 1)
      from unnest(case when cardinality(v_lags) > 0 then v_lags else array[null::numeric] end) x;
  end if;
  return jsonb_build_object('courses', v_courses, 'events', v_events, 'stored', v_stored, 'waiting', v_wait,
                            'lag_max_s', (select round(max(x), 1) from unnest(v_lags) x));
end $function$;
comment on function security.sync_priority_drain_v1(text, integer) is 'CF-247 s1625: rebuild the stored Website v2 or Zoho items of queued changed courses first (receipts, then catalogue and projection changes), Zoho after the website; logs lag per run';
revoke all on function security.sync_priority_drain_v1(text, integer) from public, anon, authenticated;

-- the two rolling checks drain the queue first, inside their own one-run-at-a-time lock, then scan with what is left of the run
do $s1625$
declare d text; o text;
begin
  d := pg_get_functiondef('security.website_sync_check_v1(integer)'::regprocedure);
  o := $o$v_ren int; v_renew interval;
begin$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1625: website declare not found once'; end if;
  d := replace(d, o, $n$v_ren int; v_renew interval; v_pri jsonb;
begin$n$);
  o := $o$  if not pg_try_advisory_xact_lock(hashtext('website-sync-check')) then return jsonb_build_object('skipped', 'another run is working'); end if;  -- fixed: one run at a time$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1625: website lock not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1625: changed courses first (at most batch.sync_priority), then the rolling scan with the rest of the run
  v_pri := security.sync_priority_drain_v1('website', least(v_left, security.pipeline_num_v1('batch.sync_priority', 200)::int));
  v_left := v_left - coalesce((v_pri->>'courses')::int, 0);
  v_out := v_out || jsonb_build_object('priority', v_pri);$n$);
  execute d;

  d := pg_get_functiondef('security.zoho_sync_check_v1(integer)'::regprocedure);
  o := $o$v_ren int; v_renew interval;
begin$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1625: zoho declare not found once'; end if;
  d := replace(d, o, $n$v_ren int; v_renew interval; v_pri jsonb;
begin$n$);
  o := $o$  if not pg_try_advisory_xact_lock(hashtext('zoho-sync-check')) then return jsonb_build_object('skipped', 'another run is working'); end if;  -- fixed: one run at a time$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1625: zoho lock not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1625: changed courses first (at most batch.sync_priority; only those the website has rebuilt), then the rolling scan
  v_pri := security.sync_priority_drain_v1('zoho', least(v_left, security.pipeline_num_v1('batch.sync_priority', 200)::int));
  v_left := v_left - coalesce((v_pri->>'courses')::int, 0);
  v_out := v_out || jsonb_build_object('priority', v_pri);$n$);
  execute d;
end $s1625$;

-- (d) the stored-item read-back
create function security.sync_item_readback_v1(p_courses uuid[])
returns table (course_id uuid, item_key text, website text, zoho text, website_stored_at timestamptz, zoho_stored_at timestamptz, queued boolean)
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare c uuid; v_key text; vw jsonb; vz jsonb; hw text; hz text; w pipeline.website_sync_items%rowtype; z pipeline.zoho_sync_items%rowtype; v_in_scope boolean;
begin
  foreach c in array coalesce(p_courses, '{}'::uuid[]) loop
    v_key := coalesce((select d.course_stable_key from search.course_documents d where d.course_id = c),
                      (select i.item_key from pipeline.website_sync_items i where i.entity = 'course' and i.ref_id = c limit 1));
    w := null; z := null;
    select * into w from pipeline.website_sync_items i where i.entity = 'course' and i.item_key = v_key;
    select * into z from pipeline.zoho_sync_items i where i.entity = 'course' and i.item_key = v_key;
    -- what each consumer should hold now, built from the live builders (Zoho's from the live website item, never the stored one)
    vw := case when v_key is null then null else security.website_sync_item_v1('course', c, v_key) end;
    vz := case when exists (select 1 from search.course_documents d where d.course_id = c)
               then security.zoho_v2_course_extra_v1(api.website_v2_course_item(c, null, null), c) end;
    v_in_scope := vz is not null and vz->>'country_code' in (select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                    where s.toolset_key = 'pipeline' and s.key = 'zoho.sync_countries'), '["AU"]'::jsonb)));
    if not v_in_scope then vz := null; end if;
    hw := case when vw is null then null else md5((vw - 'generated_at' - 'freshness')::text) end;
    hz := case when vz is null then null else md5((vz - 'generated_at' - 'freshness')::text) end;
    course_id := c; item_key := v_key;
    website := case when hw is null then case when w.item_key is null or w.removed_at is not null then 'not_published' else 'stale' end
                    when w.item_key is null or w.removed_at is not null then 'missing'
                    when w.hash = hw then 'showing' else 'stale' end;
    zoho := case when hz is null then case when z.item_key is null or z.removed_at is not null then 'not_in_scope' else 'stale' end
                 when z.item_key is null or z.removed_at is not null then 'missing'
                 when z.hash = hz then 'showing' else 'stale' end;
    website_stored_at := w.seq_at; zoho_stored_at := z.seq_at;
    queued := exists (select 1 from pipeline.sync_priority_events q join pipeline.sync_priority_cursors k on k.lane = q.lane
                       where q.course_id = c and q.id > k.last_id);
    return next;
  end loop;
end $function$;
comment on function security.sync_item_readback_v1(uuid[]) is 'CF-247 s1625: per course, whether the stored Website v2 and Zoho items equal a build made now (showing, stale, missing, not published / not in scope) and whether a change is queued';
revoke all on function security.sync_item_readback_v1(uuid[]) from public, anon, authenticated;
grant execute on function security.sync_item_readback_v1(uuid[]) to service_role;
