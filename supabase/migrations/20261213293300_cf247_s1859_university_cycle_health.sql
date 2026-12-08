-- CF-247 s1859 (S2-Dev-B, 8 Dec 2026; COORD-20261208-485 item 1, Platform Admin 18:43: the engine carries the work by itself): a university cycle
--   health check. Every university with an active mapping version should complete its cycle at least weekly: a stored capture of its course
--   pages, a page_text_v1 reading, a fields_v1 reading, a D74 batch, and the read-back of every batch that wrote rows. The check records, for each
--   university, when each stage last completed and which stages have stalled, and raises one Platform health issue a stalled university
--   (resolved by itself once the university moves again).
--   Measured 8 Dec (46 universities, 7 days): capture stalled at 3, page text at 6, fields at 2, D74 at 0; every batch that wrote rows was read back.
--   Shown with no screen change: the Platform health page lists the check row "university_cycle" (detail: the stalled universities) and its issues.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: job university-cycle-health (rollup target, daily) catalogued. G2: the stall days, read-back hours and look-back window are settings.
-- G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the DDL

create table if not exists pipeline.university_cycle_health (
  provider_id uuid primary key references catalogue.providers(id),
  checked_at timestamptz not null default now(),
  captured_at timestamptz,
  page_text_at timestamptz,
  fields_at timestamptz,
  d74_at timestamptz,
  readback_at timestamptz,
  unread_batches integer not null default 0,
  stalled text[] not null default '{}',
  stalled_since timestamptz
);
comment on table pipeline.university_cycle_health is 'CF-247 s1859 (COORD-20261208-485 item 1): for each university with an active mapping version, when each cycle stage last completed (capture, page text, fields, D74 batch, read-back), the batches that wrote rows and are not read back, and the stages that have stalled. Written by security.university_cycle_health_v1 (job university-cycle-health).';
alter table pipeline.university_cycle_health enable row level security;
revoke all on pipeline.university_cycle_health from public, anon, authenticated;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','health.university_cycle_days','University cycle: days before a stage counts as stalled',
  'A university whose capture, page text, fields or D74 stage has not completed for this many days is flagged on Platform health.',
  'number','7',1,60,'days',3691,'Health','security.university_cycle_health_v1 (job university-cycle-health)','s1859 COORD-20261208-485'),
('pipeline','health.university_cycle_readback_hours','University cycle: hours a written batch may wait for its read-back',
  'A D74 batch that wrote rows and has not been read back after this many hours flags its university.',
  'number','24',1,336,'hours',3692,'Health','security.university_cycle_health_v1','s1859 COORD-20261208-485'),
('pipeline','health.university_cycle_lookback_days','University cycle: days of history read',
  'How far back the check looks for each stage. A stage with nothing in this window counts as stalled.',
  'number','30',7,120,'days',3693,'Health','security.university_cycle_health_v1','s1859 COORD-20261208-485')
on conflict do nothing;

create or replace function security.university_cycle_health_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_days numeric := security.pipeline_num_v1('health.university_cycle_days', 7);
  v_rb_hours numeric := security.pipeline_num_v1('health.university_cycle_readback_hours', 24);
  v_look numeric := security.pipeline_num_v1('health.university_cycle_lookback_days', 30);
  v_cut timestamptz; v_n integer := 0; v_stalled jsonb; v_t0 timestamptz := clock_timestamp(); u_rec record;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.university_cycle_health')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;
  v_cut := now() - make_interval(days => v_days::int);

  create temp table if not exists pg_temp.s1859_u (provider_id uuid primary key, captured_at timestamptz, page_text_at timestamptz, fields_at timestamptz,
                                           d74_at timestamptz, readback_at timestamptz, unread_batches integer) on commit drop;
  truncate pg_temp.s1859_u;
  insert into pg_temp.s1859_u
  with u as (select distinct m.provider_id from pipeline.uni_adapter_mapping_versions m where m.state = 'active'),
  ev as materialized (
    select c.provider_id, e.id, e.captured_at from pipeline.evidence_artifacts e
      join catalogue.courses c on c.id = e.entity_id join u on u.provider_id = c.provider_id
     where e.storage_path is not null and e.captured_at > now() - make_interval(days => v_look::int)),
  rr as (
    select ev.provider_id, r.route, max(r.recorded_at) at from ev
      join pipeline.reader_job_results r on r.evidence_id = ev.id and r.status = 'ok' and r.route in ('page_text_v1', 'fields_v1')
                                          and r.recorded_at > now() - make_interval(days => v_look::int)
     group by 1, 2)
  select u.provider_id,
         (select max(ev.captured_at) from ev where ev.provider_id = u.provider_id),
         (select rr.at from rr where rr.provider_id = u.provider_id and rr.route = 'page_text_v1'),
         (select rr.at from rr where rr.provider_id = u.provider_id and rr.route = 'fields_v1'),
         (select max(b.created_at) from pipeline.d74_field_batches b where b.provider_id = u.provider_id and b.created_at > now() - make_interval(days => v_look::int)),
         (select max(b.last_readback_at) from pipeline.d74_field_batches b where b.provider_id = u.provider_id),
         (select count(*) from pipeline.d74_field_batches b
           where b.provider_id = u.provider_id and b.last_readback_at is null and b.created_at > now() - make_interval(days => v_look::int)
             and b.created_at < now() - make_interval(hours => v_rb_hours::int)
             and exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null))
    from u;

  for u_rec in
    select s.*, array_remove(array[
             case when s.captured_at is null or s.captured_at < v_cut then 'capture' end,
             case when s.page_text_at is null or s.page_text_at < v_cut then 'page_text' end,
             case when s.fields_at is null or s.fields_at < v_cut then 'fields' end,
             case when s.d74_at is null or s.d74_at < v_cut then 'd74' end,
             case when s.unread_batches > 0 then 'read_back' end], null) st,
           coalesce(p.short_name, p.display_name, p.canonical_name) nm
      from pg_temp.s1859_u s join catalogue.providers p on p.id = s.provider_id
  loop
    v_n := v_n + 1;
    insert into pipeline.university_cycle_health as h (provider_id, checked_at, captured_at, page_text_at, fields_at, d74_at, readback_at, unread_batches, stalled, stalled_since)
    values (u_rec.provider_id, now(), u_rec.captured_at, u_rec.page_text_at, u_rec.fields_at, u_rec.d74_at, u_rec.readback_at, u_rec.unread_batches, u_rec.st, case when cardinality(u_rec.st) > 0 then now() end)
    on conflict (provider_id) do update set checked_at = excluded.checked_at, captured_at = excluded.captured_at, page_text_at = excluded.page_text_at,
      fields_at = excluded.fields_at, d74_at = excluded.d74_at, readback_at = excluded.readback_at, unread_batches = excluded.unread_batches,
      stalled = excluded.stalled, stalled_since = case when cardinality(excluded.stalled) = 0 then null else coalesce(h.stalled_since, now()) end;
    if cardinality(u_rec.st) > 0 then
      insert into pipeline.platform_issues as i (check_key, severity, area, title, detail, first_seen, last_seen, occurrences)
      values ('university_cycle:' || u_rec.provider_id, 'warning', 'coverage sweep', u_rec.nm || ': cycle stalled (' || array_to_string(u_rec.st, ', ') || ')',
              jsonb_build_object('provider_id', u_rec.provider_id, 'stalled', u_rec.st, 'captured_at', u_rec.captured_at, 'page_text_at', u_rec.page_text_at,
                                 'fields_at', u_rec.fields_at, 'd74_at', u_rec.d74_at, 'readback_at', u_rec.readback_at, 'unread_batches', u_rec.unread_batches,
                                 'days', v_days, 'by', 'security.university_cycle_health_v1 (s1859)'), now(), now(), 1)
      on conflict (check_key) where resolved_at is null do update set title = excluded.title, detail = excluded.detail, last_seen = now(), occurrences = i.occurrences + 1;
    else
      update pipeline.platform_issues set resolved_at = now() where check_key = 'university_cycle:' || u_rec.provider_id and resolved_at is null;
    end if;
  end loop;
  -- a university that no longer has an active mapping version leaves the check, and its issue closes
  update pipeline.platform_issues i set resolved_at = now()
   where i.check_key like 'university_cycle:%' and i.resolved_at is null
     and not exists (select 1 from pg_temp.s1859_u s where 'university_cycle:' || s.provider_id = i.check_key);

  select coalesce(jsonb_agg(jsonb_build_object('provider_id', h.provider_id, 'university', coalesce(p.short_name, p.display_name, p.canonical_name),
                                               'stalled', h.stalled, 'since', h.stalled_since) order by coalesce(p.short_name, p.display_name, p.canonical_name)), '[]'::jsonb)
    into v_stalled
    from pipeline.university_cycle_health h join catalogue.providers p on p.id = h.provider_id
   where cardinality(h.stalled) > 0 and h.provider_id in (select provider_id from pg_temp.s1859_u);

  insert into pipeline.platform_health_checks as c (key, area, label, status, detail, checked_at, duration_ms, cadence_minutes, slow, sort_order)
  values ('university_cycle', 'coverage sweep', 'Universities complete their cycle weekly: capture, page text, fields, D74, read-back',
          case when jsonb_array_length(v_stalled) > 0 then 'warning' else 'ok' end,
          jsonb_build_object('universities', v_n, 'stalled', v_stalled, 'days', v_days, 'readback_hours', v_rb_hours),
          now(), (extract(epoch from clock_timestamp() - v_t0) * 1000)::int, 1440, false, 175)
  on conflict (key) do update set status = excluded.status, detail = excluded.detail, checked_at = excluded.checked_at, duration_ms = excluded.duration_ms;

  return jsonb_build_object('universities', v_n, 'stalled', jsonb_array_length(v_stalled), 'list', v_stalled);
end $function$;
comment on function security.university_cycle_health_v1() is
  'CF-247 s1859 (COORD-20261208-485 item 1): for each university with an active mapping version, when capture, page text, fields, D74 and read-back last completed; flags stalled stages on Platform health (check university_cycle, one issue a stalled university).';
revoke all on function security.university_cycle_health_v1() from public, anon, authenticated;
grant execute on function security.university_cycle_health_v1() to service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('university-cycle-health',null,'select security.university_cycle_health_v1()',md5('select security.university_cycle_health_v1()'),
 '23 20 * * *','A',40,true,'live',10000,interval '26 hours','s1859 (COORD-485 item 1): university cycle health, daily before the 08:00 AEDT status.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('university-cycle-health','Platform upkeep',27,'University cycle health',
 'Daily: records when each university last completed capture, page text, fields, D74 and read-back, and flags a stalled university on Platform health.',6,false,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.university_cycle_health', 'Health', 'Platform upkeep', 'Last completion of each cycle stage a university, and its stalled stages', 'active', '{}'::text[], 's1859', 'COORD-20261208-485'),
  ('function', 'security.university_cycle_health_v1', 'Health', 'Platform upkeep', 'Computes university cycle health and raises or resolves its Platform health issues', 'active', '{}'::text[], 's1859', 'COORD-20261208-485'),
  ('job', 'university-cycle-health', 'Health', 'Platform upkeep', 'Rollup target: university cycle health, daily', 'active', '{}'::text[], 's1859', 'COORD-20261208-485'),
  ('setting', 'health.university_cycle_days', 'Health', 'Platform upkeep', 'Days before a cycle stage counts as stalled', 'active', '{}'::text[], 's1859', 'COORD-20261208-485'),
  ('setting', 'health.university_cycle_readback_hours', 'Health', 'Platform upkeep', 'Hours a written batch may wait for its read-back', 'active', '{}'::text[], 's1859', 'COORD-20261208-485'),
  ('setting', 'health.university_cycle_lookback_days', 'Health', 'Platform upkeep', 'Days of history the cycle check reads', 'active', '{}'::text[], 's1859', 'COORD-20261208-485')
on conflict do nothing;
