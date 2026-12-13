-- CF-247 gold1-fix items 4 and 5 (Platform Admin approval by name, 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent
-- stalls"). Generic engine work: no university, host, course, amount or year is written here (Rule 0).
--
-- Item 4, stuck items never surface. security.brain_tick_v1 only wrote pipeline.brain_hourly_digest, which nothing sends: on 9 Dec 2026 1,240 brain
-- items sat in state 'exception' (playbook gave up) and none had reached a person. Now each brain tick calls security.brain_exception_notify_v1:
-- once an hour it takes the items not yet surfaced (a playbook that gave up, or an item still queued past pipeline setting
-- brain.exception_alert_after_minutes), up to pipeline setting brain.exception_alert_batch, records each in pipeline.brain_exception_notices (once
-- per item and state), raises one platform alert per class for the hour (dedupe key), and posts one chat relay to COORD
-- (security.relay_post_v1) with the counts by class and by university and the backlog still to surface.
--
-- Item 5, superseded stalls. A stall flag on a workflow run stayed open after a newer run of the same university and template had finished.
--   security.brain_dispatch_progress_v1 now counts progress when a newer non-sandbox run (same university, same template) started after the flag and
--   is done. In the brain_tick_v1 stall loop, when the flagged run has ended and a newer gap exists for the same university and module, the step is
--   recorded with outcome 'superseded' (the item closes as solved: the newer gap carries the work).
--
-- Guards: each live body is md5-checked first and each edit point must be found exactly once. G1: no new job (the notice runs inside the existing
-- brain tick). G2: the alert age and batch are new pipeline settings with label, range, unit and used_by. G3: no consumer object. No spend.
-- Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 22:40 AEDT): security.brain_tick_v1() prosrc a606cab747690ca58a1e3853dd39caea;
--   security.brain_dispatch_progress_v1(bigint) prosrc c5fa6e60a4ab5b981c74ebcbe3a30eb6.
-- Replaces: security.brain_dispatch_progress_v1 (a newer finished run counts as progress); security.brain_tick_v1 (superseded outcome; calls the
--   exception notice)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table and function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.brain_tick_v1()'::regprocedure) <> 'a606cab747690ca58a1e3853dd39caea' then
    raise exception 'gold1-fix: security.brain_tick_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.brain_dispatch_progress_v1(bigint)'::regprocedure) <> 'c5fa6e60a4ab5b981c74ebcbe3a30eb6' then
    raise exception 'gold1-fix: security.brain_dispatch_progress_v1 is not the expected live body';
  end if;
end
$do$;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason)
values
  ('pipeline','brain.exception_alert_after_minutes','Surface a queued brain item after',
   'A brain item still queued this many minutes after it opened is surfaced to COORD (platform alert and chat relay), like an item whose playbook gave up.',
   'number','60'::jsonb,5,10080,'minutes','Job sizes','security.brain_exception_notify_v1 (from security.brain_tick_v1)',3548,'CF-247 gold1-fix item 4'),
  ('pipeline','brain.exception_alert_batch','Brain items surfaced per hour',
   'The most stuck brain items one hourly notice records and counts; the rest are counted as backlog and surfaced in the next hours.',
   'number','200'::jsonb,1,5000,'items','Job sizes','security.brain_exception_notify_v1 (from security.brain_tick_v1)',3549,'CF-247 gold1-fix item 4')
on conflict (toolset_key,key) do nothing;

create table if not exists pipeline.brain_exception_notices (
  gap_id bigint not null,
  state text not null check (state in ('queued','exception')),
  class_key text not null,
  provider_id uuid,
  opened_at timestamptz,
  hour timestamptz not null,
  alert_dedupe text,
  relay_msg_id text,
  noticed_at timestamptz not null default now(),
  primary key (gap_id, state)
);
comment on table pipeline.brain_exception_notices is 'CF-247 gold1-fix item 4: each stuck brain item (playbook gave up, or still queued past brain.exception_alert_after_minutes) surfaced to COORD, once per item and state, with the hour, the platform alert dedupe key and the chat relay message id. Written by security.brain_exception_notify_v1.';
alter table pipeline.brain_exception_notices enable row level security;
revoke all on table pipeline.brain_exception_notices from public, anon, authenticated;

create or replace function security.brain_exception_notify_v1() returns jsonb
language plpgsql security definer set search_path to '' as $fn$
declare
  v_after integer := security.pipeline_num_v1('brain.exception_alert_after_minutes', 60)::integer;
  v_batch integer := security.pipeline_num_v1('brain.exception_alert_batch', 200)::integer;
  v_hour timestamptz := date_trunc('hour', now(), 'UTC');
  v_tag text := to_char(date_trunc('hour', now(), 'UTC'), 'YYYYMMDDHH24');
  v_msg text := 'BRAIN-EXC-' || to_char(date_trunc('hour', now(), 'UTC'), 'YYYYMMDDHH24');
  v_noticed integer;
  v_backlog integer;
  v_alerts integer := 0;
  v_by_class text;
  v_by_uni text;
  cls record;
begin
  if not pg_try_advisory_xact_lock(hashtext('security.brain_exception_notify_v1')) then return jsonb_build_object('busy', true); end if;
  -- once an hour: the hour's relay is the mark that this hour was surfaced
  if exists (select from pipeline.chat_relays r where r.msg_id = v_msg) then return jsonb_build_object('hour', v_hour, 'already', true); end if;

  insert into pipeline.brain_exception_notices (gap_id, state, class_key, provider_id, opened_at, hour, alert_dedupe, relay_msg_id)
  select s.gap_id, s.state, s.class_key, s.provider_id, s.opened_at, v_hour, 'brain-exception:' || s.class_key || ':' || v_tag, v_msg
    from (select a.gap_id, a.state, a.class_key, g.provider_id, a.opened_at
            from pipeline.brain_gap_progress a
            left join pipeline.gap_register g on g.id = a.gap_id
           where (a.state = 'exception' or (a.state = 'queued' and a.opened_at <= now() - make_interval(mins => v_after)))
             and not exists (select from pipeline.brain_exception_notices n where n.gap_id = a.gap_id and n.state = a.state)
           order by a.opened_at, a.gap_id
           limit v_batch) s
  on conflict (gap_id, state) do nothing;
  get diagnostics v_noticed = row_count;
  if v_noticed = 0 then return jsonb_build_object('hour', v_hour, 'noticed', 0); end if;

  select count(*) into v_backlog from pipeline.brain_gap_progress a
   where (a.state = 'exception' or (a.state = 'queued' and a.opened_at <= now() - make_interval(mins => v_after)))
     and not exists (select from pipeline.brain_exception_notices n where n.gap_id = a.gap_id and n.state = a.state);

  for cls in
    select n.class_key, count(*) n, count(*) filter (where n.state = 'exception') gave_up, count(*) filter (where n.state = 'queued') queued,
           count(distinct n.provider_id) unis
      from pipeline.brain_exception_notices n where n.relay_msg_id = v_msg group by n.class_key order by count(*) desc, n.class_key
  loop
    if security.platform_alerts_add_v1(null, 'brain_exceptions:' || cls.class_key, 'raised', 'warning',
         '[StudySearch] Brain: ' || cls.n || ' stuck item(s) in class ' || cls.class_key,
         cls.n || ' brain item(s) of class ' || cls.class_key || ' need a person (' || cls.gave_up || ' playbook gave up, ' || cls.queued
           || ' still queued past ' || v_after || ' minutes) across ' || cls.unis || ' university(ies). See pipeline.brain_exception_notices for hour ' || v_tag || ' UTC.',
         'brain-exception:' || cls.class_key || ':' || v_tag) then
      v_alerts := v_alerts + 1;
    end if;
  end loop;

  select string_agg(x.class_key || ' ' || x.n || ' (' || x.gave_up || ' gave up, ' || x.queued || ' queued)', '; ' order by x.n desc, x.class_key) into v_by_class
    from (select n.class_key, count(*) n, count(*) filter (where n.state = 'exception') gave_up, count(*) filter (where n.state = 'queued') queued
            from pipeline.brain_exception_notices n where n.relay_msg_id = v_msg group by n.class_key) x;
  select string_agg(x.name || ' ' || x.n || ' [' || x.classes || ']', '; ' order by x.n desc, x.name) into v_by_uni
    from (select coalesce(p.display_name, p.canonical_name, 'no university') name, count(*) n, string_agg(distinct n.class_key, ', ') classes
            from pipeline.brain_exception_notices n left join catalogue.providers p on p.id = n.provider_id
           where n.relay_msg_id = v_msg group by 1) x;

  perform security.relay_post_v1('BRAIN', 'COORD', v_msg, null, 'brain exceptions: ' || v_noticed || ' stuck item(s), hour ' || v_tag || ' UTC',
    'Brain items that need a person, surfaced for hour ' || v_tag || ' UTC: ' || v_noticed || ' item(s); ' || v_backlog
      || ' more wait for the next hours (pipeline setting brain.exception_alert_batch).' || E'\n'
      || 'By class: ' || coalesce(v_by_class, '-') || E'\n'
      || 'By university: ' || coalesce(v_by_uni, '-') || E'\n'
      || 'Detail: pipeline.brain_exception_notices where relay_msg_id = ''' || v_msg || '''; one platform alert per class (dedupe brain-exception:<class>:' || v_tag || ').');

  return jsonb_build_object('hour', v_hour, 'noticed', v_noticed, 'backlog', v_backlog, 'alerts', v_alerts, 'relay', v_msg);
end $fn$;
revoke all on function security.brain_exception_notify_v1() from public, anon, authenticated, service_role;

create or replace function security.brain_dispatch_progress_v1(p_flag bigint) returns boolean
language sql stable security definer set search_path='' as $fn$
  select coalesce((
    select case f.entity
      when 'job' then exists (
        select from pipeline.rollup_targets t where t.target_code=f.entity_key
          and t.last_status='succeeded' and t.last_finished_at > f.flagged_at
      )
      when 'workflow_run' then exists (
        select from pipeline.university_runs u
        where u.id=case when f.entity_key ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then f.entity_key::uuid end
          and (u.state='done' and u.ended_at > f.flagged_at
            or u.state not in ('done','failed','refused') and exists (
              select from pipeline.university_run_steps s
              where s.run_id=u.id and s.at > f.flagged_at and s.detail->>'status'='done'
            )
            -- gold1-fix item 5: a newer real (non-sandbox) run of the same university and template started after the flag and finished
            or exists (
              select from pipeline.university_runs n
              where n.provider_id=u.provider_id and n.template_key is not distinct from u.template_key and n.id<>u.id
                and not coalesce(n.sandbox,false) and n.started_at > f.flagged_at and n.state='done'
            ))
      )
      else false end
    from pipeline.enrichment_flags f where f.id=p_flag
  ),false)
$fn$;

-- gold1-fix item 5: the flagged run has ended and a newer gap is open for the same university and module
create or replace function security.brain_stall_superseded_v1(p_gap bigint, p_flag bigint) returns boolean
language sql stable security definer set search_path to '' as $fn$
  select exists (
    select from pipeline.enrichment_flags f
      join pipeline.university_runs u on u.id = case when f.entity_key ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then f.entity_key::uuid end
      join pipeline.gap_register g on g.id = p_gap
     where f.id = p_flag and f.entity = 'workflow_run' and u.state in ('done', 'failed', 'refused')
       and exists (select from pipeline.gap_register n
                    where n.id <> g.id and n.provider_id = coalesce(g.provider_id, u.provider_id)
                      and n.module is not distinct from g.module and n.opened_at > g.opened_at))
$fn$;
revoke all on function security.brain_stall_superseded_v1(bigint,bigint) from public, anon, authenticated, service_role;

do $do$
declare
  v_def text := pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  v_outcome text := E'    outcome := case when security.brain_dispatch_progress_v1(work.flag_id) then ''solved''\n';
  v_state text := E'    set state=case when outcome=''retry'' then ''queued'' else outcome end,\n';
  v_return text := E'  return jsonb_build_object(''opened'',opened_count,''checked'',checked_count,''hour'',bucket);\n';
  v_point text;
begin
  foreach v_point in array array[v_outcome, v_state, v_return] loop
    if (length(v_def) - length(replace(v_def, v_point, ''))) / length(v_point) <> 1 then
      raise exception 'gold1-fix items 4 and 5: an edit point of security.brain_tick_v1 is not found exactly once: %', v_point;
    end if;
  end loop;
  v_def := replace(v_def, v_outcome, v_outcome
    || E'      when security.brain_stall_superseded_v1(work.gap_id,work.flag_id) then ''superseded''  -- gold1-fix item 5\n');
  v_def := replace(v_def, v_state,
       E'    set state=case when outcome=''retry'' then ''queued'' when outcome=''superseded'' then ''solved'' else outcome end,  -- gold1-fix item 5\n');
  v_def := replace(v_def, v_return,
       E'  perform security.brain_exception_notify_v1();  -- gold1-fix item 4: stuck items reach COORD\n' || v_return);
  execute v_def;
  if position('security.brain_exception_notify_v1()' in (select prosrc from pg_proc where oid = 'security.brain_tick_v1()'::regprocedure)) = 0
     or position('security.brain_stall_superseded_v1(work.gap_id,work.flag_id)' in (select prosrc from pg_proc where oid = 'security.brain_tick_v1()'::regprocedure)) = 0 then
    raise exception 'gold1-fix items 4 and 5: security.brain_tick_v1 read-back failed';
  end if;
end
$do$;
