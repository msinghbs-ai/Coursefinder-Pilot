-- CF-247 s2146 Engine-CourseArchive (with UI-CourseArchive): courses are archived the way providers are (COORD-S1 release 123 and its addendum,
-- P0, Platform Admin 22 Dec 2026 04:14 and 04:34; release 114b and UI-32; Platform Admin 21 Dec 2026 20:32: "If courses are removed from cricos
-- and uni, it should be archived not parked under layer 4. Like provider are archived, make sure courses are achived in same manner.").
--   * One audit record per archive (pipeline.course_archives): source, reason, actor, previous and new status; restore closes it with its own
--     source, note and actor. Nothing is deleted: a restored record stays as history.
--   * Layer 4: every pending Layer 4 item of the course is closed with the outcome "course archived" (status superseded, decided now) and listed
--     against the archive (pipeline.course_archive_layer4); restoring the course reopens those items (an item that already has a newer pending
--     twin stays closed, with that reason recorded).
--   * One rule for every route. A row trigger on catalogue.courses records the archive whenever a course leaves 'active' and closes the record
--     when it returns to 'active': the register sync (Layer 1 retirement and its reactivation), the country scope gate, the course drawer
--     (admin_course_edit archive/restore) and the archive route below all go through it, so no route can skip the Layer 4 closure.
--   * The archive route (preview, apply, restore) sets lifecycle_status 'archived' (as providers), which no sync reactivates; the register sync
--     keeps its own 'inactive' and is recorded with source register_sync. Sources: manual (Catalogue screens), coordination and university_sync
--     (service route; university_sync = the course is no longer advertised on the university's own site), register_sync, status_change.
--   * Telemetry: coverage already counts active courses only; the derived coverage rows of an archived course are removed at once (rebuilt by
--     the hourly builder after a restore), and the archived count per provider is read beside the total (admin_course_archive_counts_v1).
--   * The existing non-active courses get their records and Layer 4 closure only when course_archive_reconcile_v1(true) is called (a service
--     call; this migration writes no row).
-- No catalogue value. G3 untouched (search documents already list active courses only). Nothing dropped or deleted by this migration; no job,
-- schedule or setting.
-- Replaces: the course drawer's archive without an audit record or Layer 4 closure (admin_course_edit archive still works and is now recorded)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2146-course-archive-contract.spec.mjs; rolled-back database test supabase/tests/s2146_course_archive.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the trigger on catalogue.courses

create table pipeline.course_archives (
  id bigint generated always as identity primary key,
  course_id uuid not null,
  provider_id uuid not null,
  source text not null check (source in ('manual', 'coordination', 'university_sync', 'register_sync', 'status_change')),
  reason text not null,
  previous_lifecycle text,
  new_lifecycle text not null,
  archived_by uuid,
  actor_label text,
  archived_at timestamptz not null default now(),
  restored_at timestamptz,
  restored_by uuid,
  restore_source text,
  restore_note text
);
create unique index course_archives_open_idx on pipeline.course_archives (course_id) where restored_at is null;
create index course_archives_provider_idx on pipeline.course_archives (provider_id, archived_at desc);
alter table pipeline.course_archives enable row level security;
comment on table pipeline.course_archives is 'CF-247 s2146 Engine-CourseArchive: one row per course archive (source, reason, actor, previous and new status) and its restore; the open row (restored_at null) is the course''s current archive. Written only by the course archive trigger.';

create table pipeline.course_archive_layer4 (
  archive_id bigint not null references pipeline.course_archives (id),
  review_item_id uuid not null,
  field_code text,
  outcome text not null default 'course archived',
  source text not null,
  reason text not null,
  closed_at timestamptz not null default now(),
  reopened_at timestamptz,
  reopen_result text,
  primary key (archive_id, review_item_id)
);
create index course_archive_layer4_item_idx on pipeline.course_archive_layer4 (review_item_id);
alter table pipeline.course_archive_layer4 enable row level security;
comment on table pipeline.course_archive_layer4 is 'CF-247 s2146 Engine-CourseArchive: the pending Layer 4 items closed with the outcome "course archived" when their course was archived (source, reason, archive id), and whether each was reopened when the course was restored.';

-- the archive record and the Layer 4 closure (called by the trigger when a course leaves 'active')
create or replace function security.course_archive_record_v1(p_course uuid, p_provider uuid, p_old text, p_new text)
returns bigint
language plpgsql
security definer
set search_path to ''
as $function$
declare v_src text := nullif(current_setting('cf.course_archive_source', true), ''); v_reason text; v_actor uuid; v_label text; v_ret text; v_id bigint;
begin
  if v_src is not null then
    v_reason := coalesce(nullif(current_setting('cf.course_archive_reason', true), ''), 'Archived');
    v_actor := nullif(current_setting('cf.course_archive_actor', true), '')::uuid;
    v_label := nullif(current_setting('cf.course_archive_label', true), '');
  elsif coalesce(current_setting('cf.manual_edit', true), '') = 'on' then
    v_src := 'manual'; v_reason := 'Archived by hand'; v_actor := auth.uid();
  else
    select r.reason into v_ret from pipeline.layer1_course_retirements r where r.course_id = p_course and r.reactivated_at is null order by r.retired_at desc limit 1;
    if v_ret is not null then v_src := 'register_sync'; v_reason := v_ret;
    else
      -- a course archived by hand before these records began (the course drawer's log)
      select case when h.action = 'archive' then coalesce(nullif(h.reason, ''), 'Archived by hand') end, case when h.action = 'archive' then h.actor end
        into v_ret, v_actor from pipeline.manual_edit_log h
       where h.entity = 'course' and h.entity_id = p_course and h.field = 'lifecycle_status' and h.action in ('archive', 'restore') order by h.at desc limit 1;
      if v_ret is not null then v_src := 'manual'; v_reason := v_ret;
      else v_src := 'status_change'; v_reason := 'Course status changed to ' || coalesce(p_new, 'none'); end if;
    end if;
  end if;
  select a.id into v_id from pipeline.course_archives a where a.course_id = p_course and a.restored_at is null;
  if v_id is null then
    insert into pipeline.course_archives (course_id, provider_id, source, reason, previous_lifecycle, new_lifecycle, archived_by, actor_label)
    values (p_course, p_provider, v_src, left(v_reason, 500), p_old, coalesce(p_new, 'none'), v_actor, v_label)
    returning id into v_id;
  end if;
  with i as (update pipeline.layer4_review_items x set status = 'superseded', decided_at = now()
              where x.entity_type = 'course' and x.entity_id = p_course and x.status = 'pending'
             returning x.id, x.field_code)
  insert into pipeline.course_archive_layer4 (archive_id, review_item_id, field_code, source, reason)
  select v_id, i.id, i.field_code, v_src, left(v_reason, 500) from i
  on conflict (archive_id, review_item_id) do nothing;
  return v_id;
end $function$;
revoke all on function security.course_archive_record_v1(uuid, uuid, text, text) from public, anon, authenticated;
comment on function security.course_archive_record_v1(uuid, uuid, text, text) is 'CF-247 s2146: records a course archive (source from the archive route''s settings, a hand edit, the register retirement, else a status change) and closes the course''s pending Layer 4 items with the outcome "course archived".';

-- the restore: the open record is closed and the Layer 4 items it closed are reopened (called by the trigger when a course returns to 'active')
create or replace function security.course_archive_close_v1(p_course uuid)
returns bigint
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id bigint; v_src text := nullif(current_setting('cf.course_restore_source', true), ''); v_note text; v_actor uuid; r record; n int;
begin
  select a.id into v_id from pipeline.course_archives a where a.course_id = p_course and a.restored_at is null for update;
  if v_id is null then return null; end if;
  if v_src is not null then
    v_note := nullif(current_setting('cf.course_restore_note', true), ''); v_actor := nullif(current_setting('cf.course_restore_actor', true), '')::uuid;
  elsif coalesce(current_setting('cf.manual_edit', true), '') = 'on' then
    v_src := 'manual'; v_note := 'Restored by hand'; v_actor := auth.uid();
  else
    v_src := 'status_change'; v_note := 'Course returned to active (register or scope sync)';
  end if;
  for r in select l.review_item_id from pipeline.course_archive_layer4 l where l.archive_id = v_id and l.reopened_at is null loop
    begin
      update pipeline.layer4_review_items x set status = 'pending', decided_at = null where x.id = r.review_item_id and x.status = 'superseded';
      get diagnostics n = row_count;
      update pipeline.course_archive_layer4 set reopened_at = now(), reopen_result = case when n = 1 then 'reopened' else 'decided_since' end
       where archive_id = v_id and review_item_id = r.review_item_id;
    exception when unique_violation then
      update pipeline.course_archive_layer4 set reopened_at = now(), reopen_result = 'newer_pending_item'
       where archive_id = v_id and review_item_id = r.review_item_id;
    end;
  end loop;
  update pipeline.course_archives set restored_at = now(), restored_by = v_actor, restore_source = v_src, restore_note = left(coalesce(v_note, 'Restored'), 500)
   where id = v_id;
  return v_id;
end $function$;
revoke all on function security.course_archive_close_v1(uuid) from public, anon, authenticated;
comment on function security.course_archive_close_v1(uuid) is 'CF-247 s2146: closes a course''s open archive record when it returns to active and reopens the Layer 4 items the archive closed.';

create or replace function security.course_archive_lifecycle_trg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if old.lifecycle_status = 'active' and new.lifecycle_status is distinct from 'active' then
    perform security.course_archive_record_v1(new.id, new.provider_id, old.lifecycle_status, new.lifecycle_status);
  elsif old.lifecycle_status is distinct from 'active' and new.lifecycle_status = 'active' then
    perform security.course_archive_close_v1(new.id);
  end if;
  return null;
end $function$;
revoke all on function security.course_archive_lifecycle_trg_v1() from public, anon, authenticated;
comment on function security.course_archive_lifecycle_trg_v1() is 'CF-247 s2146: every route that takes a course out of active records the archive and closes its Layer 4 items; every route back restores it.';

create trigger course_archive_lifecycle after update of lifecycle_status on catalogue.courses
  for each row when (old.lifecycle_status is distinct from new.lifecycle_status)
  execute function security.course_archive_lifecycle_trg_v1();

-- what archiving would do, course by course
create or replace function security.course_archive_preview_v1(p_course_ids uuid[])
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with ids as (select distinct u.id from unnest(coalesce(p_course_ids, '{}'::uuid[])) u(id)),
  c as (
    select i.id, co.id found, coalesce(co.display_title, co.canonical_title) title, co.course_code code, co.lifecycle_status, co.provider_id,
           coalesce(p.display_name, p.canonical_name) provider,
           (select count(*) from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = i.id and x.status = 'pending') l4,
           exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = i.id and l.field = 'lifecycle_status') locked
      from ids i left join catalogue.courses co on co.id = i.id left join catalogue.providers p on p.id = co.provider_id)
  select jsonb_build_object(
    'courses', coalesce((select jsonb_agg(jsonb_build_object('course_id', c.id, 'title', c.title, 'code', c.code, 'provider_id', c.provider_id,
                 'provider', c.provider, 'lifecycle_status', c.lifecycle_status, 'layer4_pending', c.l4,
                 'will', case when c.found is null then 'skip_not_found' when c.lifecycle_status is distinct from 'active' then 'skip_not_active'
                              when c.locked then 'skip_locked' else 'archive' end) order by c.provider, c.title) from c), '[]'::jsonb),
    'will_archive', (select count(*) from c where c.found is not null and c.lifecycle_status = 'active' and not c.locked),
    'layer4_to_close', (select coalesce(sum(c.l4), 0) from c where c.found is not null and c.lifecycle_status = 'active' and not c.locked),
    'effects', jsonb_build_array(
      'Each course is set to Archived: it leaves search, the website, Wix and Zoho, and background work stops picking it up. The record is kept.',
      'Its pending Layer 4 items are closed with the outcome "course archived" and listed against it on Catalogue › Courses › Archived courses.',
      'Coverage and completeness count it no more; it is shown beside the total as archived.',
      'Restore brings it back as it was and reopens those Layer 4 items.'))
$function$;
revoke all on function security.course_archive_preview_v1(uuid[]) from public, anon, authenticated;
comment on function security.course_archive_preview_v1(uuid[]) is 'CF-247 s2146: what archiving would do to each course (skipped when not found, not active or locked by hand), with the Layer 4 items it would close.';

-- archive: lifecycle 'archived'; the trigger records it and closes Layer 4
create or replace function security.course_archive_apply_v1(p_course_ids uuid[], p_source text, p_reason text, p_actor uuid, p_actor_label text, p_manual boolean)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_reason text := nullif(btrim(coalesce(p_reason, '')), ''); v_prev_manual text := coalesce(current_setting('cf.manual_edit', true), '');
        v_id uuid; v_life text; v_now text; v_arch bigint; v_done uuid[] := '{}'; v_out jsonb := '[]'::jsonb; v_skip jsonb := '[]'::jsonb; v_l4 int := 0; n int;
begin
  if p_source is null or p_source not in ('manual', 'coordination', 'university_sync') then raise exception 'INVALID_INPUT: source must be manual, coordination or university_sync'; end if;
  if v_reason is null then raise exception 'INVALID_INPUT: a reason is required to archive a course'; end if;
  if coalesce(cardinality(p_course_ids), 0) = 0 then raise exception 'INVALID_INPUT: no course given'; end if;
  perform set_config('cf.course_archive_source', p_source, true);
  perform set_config('cf.course_archive_reason', left(v_reason, 500), true);
  perform set_config('cf.course_archive_actor', coalesce(p_actor::text, ''), true);
  perform set_config('cf.course_archive_label', coalesce(p_actor_label, ''), true);
  if p_manual then perform set_config('cf.manual_edit', 'on', true); end if;
  for v_id in select distinct u.id from unnest(p_course_ids) u(id) loop
    select co.lifecycle_status into v_life from catalogue.courses co where co.id = v_id for update;
    if not found then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'not_found'); continue; end if;
    if v_life is distinct from 'active' then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'not_active', 'status', v_life); continue; end if;
    update catalogue.courses set lifecycle_status = 'archived', updated_at = now() where id = v_id;
    select co.lifecycle_status into v_now from catalogue.courses co where co.id = v_id;
    if v_now is distinct from 'archived' then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'kept_by_hand'); continue; end if;
    select a.id into v_arch from pipeline.course_archives a where a.course_id = v_id and a.restored_at is null;
    select count(*) into n from pipeline.course_archive_layer4 l where l.archive_id = v_arch;
    v_l4 := v_l4 + n; v_done := v_done || v_id;
    v_out := v_out || jsonb_build_object('course_id', v_id, 'archive_id', v_arch, 'layer4_closed', n);
  end loop;
  perform set_config('cf.course_archive_source', '', true);
  perform set_config('cf.course_archive_reason', '', true);
  perform set_config('cf.course_archive_actor', '', true);
  perform set_config('cf.course_archive_label', '', true);
  perform set_config('cf.manual_edit', v_prev_manual, true);
  if cardinality(v_done) > 0 then
    -- derived coverage rows of an archived course go at once (the hourly builder rebuilds them after a restore)
    delete from pipeline.course_completeness where course_id = any (v_done);
    delete from pipeline.course_attribute_coverage where course_id = any (v_done);
    insert into search.refresh_requests (requested_by) values (format('%s course(s) archived (%s)', cardinality(v_done), p_source));
    perform search.refresh_course_enrichment_scoped_v1(v_done, true);
  end if;
  return jsonb_build_object('status', 'done', 'source', p_source, 'archived', cardinality(v_done), 'layer4_closed', v_l4, 'courses', v_out, 'skipped', v_skip);
end $function$;
revoke all on function security.course_archive_apply_v1(uuid[], text, text, uuid, text, boolean) from public, anon, authenticated;
comment on function security.course_archive_apply_v1(uuid[], text, text, uuid, text, boolean) is 'CF-247 s2146: archives active courses (lifecycle archived) with a source, reason and actor; the trigger records each archive and closes its pending Layer 4 items with the outcome "course archived". Skips courses not found, not active or kept by a hand lock.';

-- restore: back to active; the trigger closes the record and reopens the Layer 4 items
create or replace function security.course_archive_restore_v1(p_course_ids uuid[], p_source text, p_note text, p_actor uuid, p_manual boolean)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_prev_manual text := coalesce(current_setting('cf.manual_edit', true), ''); v_id uuid; v_life text; v_pstat text; v_now text; v_arch bigint;
        v_done uuid[] := '{}'; v_out jsonb := '[]'::jsonb; v_skip jsonb := '[]'::jsonb; n int; v_re int := 0;
begin
  if p_source is null or p_source not in ('manual', 'coordination', 'university_sync') then raise exception 'INVALID_INPUT: source must be manual, coordination or university_sync'; end if;
  if coalesce(cardinality(p_course_ids), 0) = 0 then raise exception 'INVALID_INPUT: no course given'; end if;
  perform set_config('cf.course_restore_source', p_source, true);
  perform set_config('cf.course_restore_note', left(coalesce(nullif(btrim(p_note), ''), 'Restored'), 500), true);
  perform set_config('cf.course_restore_actor', coalesce(p_actor::text, ''), true);
  if p_manual then perform set_config('cf.manual_edit', 'on', true); end if;
  for v_id in select distinct u.id from unnest(p_course_ids) u(id) loop
    select co.lifecycle_status, p.lifecycle_status into v_life, v_pstat from catalogue.courses co join catalogue.providers p on p.id = co.provider_id
     where co.id = v_id for update of co;
    if not found then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'not_found'); continue; end if;
    if v_life = 'active' then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'already_active'); continue; end if;
    if coalesce(v_pstat, 'active') <> 'active' then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'provider_archived'); continue; end if;
    select a.id into v_arch from pipeline.course_archives a where a.course_id = v_id and a.restored_at is null;
    update catalogue.courses set lifecycle_status = 'active', updated_at = now() where id = v_id;
    select co.lifecycle_status into v_now from catalogue.courses co where co.id = v_id;
    if v_now is distinct from 'active' then v_skip := v_skip || jsonb_build_object('course_id', v_id, 'why', 'kept_by_hand'); continue; end if;
    select count(*) into n from pipeline.course_archive_layer4 l where l.archive_id = v_arch and l.reopen_result = 'reopened';
    v_re := v_re + n; v_done := v_done || v_id;
    v_out := v_out || jsonb_build_object('course_id', v_id, 'archive_id', v_arch, 'layer4_reopened', n);
  end loop;
  perform set_config('cf.course_restore_source', '', true);
  perform set_config('cf.course_restore_note', '', true);
  perform set_config('cf.course_restore_actor', '', true);
  perform set_config('cf.manual_edit', v_prev_manual, true);
  if cardinality(v_done) > 0 then
    insert into search.refresh_requests (requested_by) values (format('%s course(s) restored (%s)', cardinality(v_done), p_source));
    perform search.refresh_course_enrichment_scoped_v1(v_done, true);
  end if;
  return jsonb_build_object('status', 'done', 'source', p_source, 'restored', cardinality(v_done), 'layer4_reopened', v_re, 'courses', v_out, 'skipped', v_skip);
end $function$;
revoke all on function security.course_archive_restore_v1(uuid[], text, text, uuid, boolean) from public, anon, authenticated;
comment on function security.course_archive_restore_v1(uuid[], text, text, uuid, boolean) is 'CF-247 s2146: restores archived or inactive courses to active (not while their provider is archived); the trigger closes the archive record and reopens the Layer 4 items it closed.';

-- the courses that were not active before archive records began: their records and Layer 4 closure, on a service call only
create or replace function security.course_archive_reconcile_v1(p_apply boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_n int := 0; v_l4 int := 0;
begin
  if not p_apply then
    return jsonb_build_object('mode', 'preview',
      'courses_without_record', (select count(*) from catalogue.courses co where co.lifecycle_status is distinct from 'active'
                                   and not exists (select 1 from pipeline.course_archives a where a.course_id = co.id and a.restored_at is null)),
      'layer4_pending_on_them', (select count(*) from pipeline.layer4_review_items x join catalogue.courses co on co.id = x.entity_id
                                  where x.entity_type = 'course' and x.status = 'pending' and co.lifecycle_status is distinct from 'active'));
  end if;
  -- one statement each (no loop): the record with its source (register retirement, the course drawer's log, else a status change), then the
  -- pending Layer 4 items closed and listed against it
  with c as (
    select co.id, co.provider_id, co.lifecycle_status,
           (select r0.reason from pipeline.layer1_course_retirements r0 where r0.course_id = co.id and r0.reactivated_at is null
             order by r0.retired_at desc limit 1) ret,
           (select jsonb_build_object('action', h.action, 'reason', h.reason, 'actor', h.actor) from pipeline.manual_edit_log h
             where h.entity = 'course' and h.entity_id = co.id and h.field = 'lifecycle_status' and h.action in ('archive', 'restore')
             order by h.at desc limit 1) hand
      from catalogue.courses co
     where co.lifecycle_status is distinct from 'active'
       and not exists (select 1 from pipeline.course_archives a where a.course_id = co.id and a.restored_at is null)),
  ins as (
    insert into pipeline.course_archives (course_id, provider_id, source, reason, previous_lifecycle, new_lifecycle, archived_by, actor_label)
    select c.id, c.provider_id,
           case when c.ret is not null then 'register_sync' when c.hand ->> 'action' = 'archive' then 'manual' else 'status_change' end,
           left(case when c.ret is not null then c.ret when c.hand ->> 'action' = 'archive' then coalesce(nullif(c.hand ->> 'reason', ''), 'Archived by hand')
                     else 'Course status changed to ' || coalesce(c.lifecycle_status, 'none') end, 500),
           null, coalesce(c.lifecycle_status, 'none'),
           case when c.ret is null and c.hand ->> 'action' = 'archive' then (c.hand ->> 'actor')::uuid end, 'record start'
      from c
    returning id, course_id, source, reason)
  select count(*) into v_n from ins;
  with i as (update pipeline.layer4_review_items x set status = 'superseded', decided_at = now()
               from pipeline.course_archives a
              where a.restored_at is null and x.entity_type = 'course' and x.entity_id = a.course_id and x.status = 'pending'
                and exists (select 1 from catalogue.courses co where co.id = a.course_id and co.lifecycle_status is distinct from 'active')
             returning x.id, x.field_code, a.id archive_id, a.source, a.reason),
  l as (insert into pipeline.course_archive_layer4 (archive_id, review_item_id, field_code, source, reason)
        select i.archive_id, i.id, i.field_code, i.source, i.reason from i on conflict (archive_id, review_item_id) do nothing returning 1)
  select count(*) into v_l4 from l;
  return jsonb_build_object('mode', 'apply', 'records', v_n, 'layer4_closed', v_l4);
end $function$;
revoke all on function security.course_archive_reconcile_v1(boolean) from public, anon, authenticated;
comment on function security.course_archive_reconcile_v1(boolean) is 'CF-247 s2146: gives every course already not active its archive record and closes its pending Layer 4 items with the outcome "course archived" (preview by default; a service call).';

-- the service route COORD-S1 calls (preview by default): university_sync for courses the university no longer advertises
create or replace function security.course_archive_service_v1(p_course_ids uuid[], p_reason text, p_source text default 'university_sync',
                                                             p_preview boolean default true, p_actor_label text default 'coordination')
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if p_preview then return security.course_archive_preview_v1(p_course_ids); end if;
  return security.course_archive_apply_v1(p_course_ids, p_source, p_reason, null, coalesce(nullif(btrim(p_actor_label), ''), 'coordination'), false);
end $function$;
revoke all on function security.course_archive_service_v1(uuid[], text, text, boolean, text) from public, anon, authenticated;
comment on function security.course_archive_service_v1(uuid[], text, text, boolean, text) is 'CF-247 s2146: the service route for archiving courses (preview by default; source university_sync or coordination; a reason is required).';

create or replace function security.course_restore_service_v1(p_course_ids uuid[], p_note text, p_source text default 'university_sync')
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select security.course_archive_restore_v1(p_course_ids, p_source, p_note, null, false)
$function$;
revoke all on function security.course_restore_service_v1(uuid[], text, text) from public, anon, authenticated;
comment on function security.course_restore_service_v1(uuid[], text, text) is 'CF-247 s2146: the service route for restoring archived courses.';

-- archived courses per provider, read beside the coverage totals (never added to them)
create or replace function security.course_archive_counts_v1(p_provider uuid default null)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select jsonb_build_object(
    'archived', (select count(*) from catalogue.courses co where co.lifecycle_status is distinct from 'active' and (p_provider is null or co.provider_id = p_provider)),
    'active', (select count(*) from catalogue.courses co where co.lifecycle_status = 'active' and (p_provider is null or co.provider_id = p_provider)),
    'by_provider', coalesce((select jsonb_object_agg(z.provider_id, z.n) from (
        select co.provider_id, count(*) n from catalogue.courses co where co.lifecycle_status is distinct from 'active'
           and (p_provider is null or co.provider_id = p_provider) group by 1) z), '{}'::jsonb))
$function$;
revoke all on function security.course_archive_counts_v1(uuid) from public, anon, authenticated;
comment on function security.course_archive_counts_v1(uuid) is 'CF-247 s2146: archived (not active) and active course counts, in all and per provider; archived courses are shown beside a total, never in it.';

-- the screens
create or replace function public.admin_course_archive_v1(p_course_ids uuid[], p_reason text default null, p_preview boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null or security.current_role_rank() < 5 then raise exception 'PIM Operator role or above required' using errcode = '42501'; end if;
  if p_preview then return security.course_archive_preview_v1(p_course_ids); end if;
  return security.course_archive_apply_v1(p_course_ids, 'manual', p_reason, auth.uid(), null, true);
end $function$;
revoke all on function public.admin_course_archive_v1(uuid[], text, boolean) from public, anon;
grant execute on function public.admin_course_archive_v1(uuid[], text, boolean) to authenticated;
comment on function public.admin_course_archive_v1(uuid[], text, boolean) is 'CF-247 s2146 UI-CourseArchive: preview, then archive courses by hand with a reason (PIM Operator and above).';

create or replace function public.admin_course_restore_v1(p_course_ids uuid[], p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null or security.current_role_rank() < 5 then raise exception 'PIM Operator role or above required' using errcode = '42501'; end if;
  return security.course_archive_restore_v1(p_course_ids, 'manual', coalesce(nullif(btrim(p_note), ''), 'Restored by hand'), auth.uid(), true);
end $function$;
revoke all on function public.admin_course_restore_v1(uuid[], text) from public, anon;
grant execute on function public.admin_course_restore_v1(uuid[], text) to authenticated;
comment on function public.admin_course_restore_v1(uuid[], text) is 'CF-247 s2146 UI-CourseArchive: restore archived courses by hand (PIM Operator and above); their Layer 4 items reopen.';

create or replace function public.admin_course_archive_read_v1(p_query text default null, p_source text default null, p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_rank int := security.current_role_rank(); v_q text := nullif(btrim(coalesce(p_query, '')), ''); v_src text := nullif(btrim(coalesce(p_source, '')), '');
        v_lim int := greatest(1, least(coalesce(p_limit, 50), 200));  -- fixed: page size bounds of a screen read
        v_off int := greatest(0, coalesce(p_offset, 0)); v_rows jsonb; v_total int;
begin
  if auth.uid() is null or v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
  with base as (
    select co.id, coalesce(co.display_title, co.canonical_title) title, co.course_code code, co.lifecycle_status, co.provider_id,
           coalesce(p.display_name, p.canonical_name) provider, p.lifecycle_status provider_status, a.id archive_id,
           coalesce(a.source, 'not_recorded') source, a.reason, a.archived_at, coalesce(u.email, a.actor_label) by_whom
      from catalogue.courses co join catalogue.providers p on p.id = co.provider_id
      left join pipeline.course_archives a on a.course_id = co.id and a.restored_at is null
      left join auth.users u on u.id = a.archived_by
     where co.lifecycle_status is distinct from 'active'
       and (v_src is null or coalesce(a.source, 'not_recorded') = v_src)
       and (v_q is null or co.canonical_title ilike '%' || v_q || '%' or co.display_title ilike '%' || v_q || '%' or co.course_code ilike v_q || '%'
            or p.canonical_name ilike '%' || v_q || '%' or p.display_name ilike '%' || v_q || '%'))
  select (select count(*) from base),
         coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'title', b.title, 'code', b.code, 'status', b.lifecycle_status, 'provider_id', b.provider_id,
           'provider', b.provider, 'provider_status', b.provider_status, 'archive_id', b.archive_id, 'source', b.source, 'reason', b.reason,
           'at', b.archived_at, 'by', b.by_whom,
           'layer4', coalesce((select jsonb_agg(jsonb_build_object('id', l.review_item_id, 'field_code', l.field_code, 'outcome', l.outcome, 'closed_at', l.closed_at)
                                                order by l.closed_at) from pipeline.course_archive_layer4 l where l.archive_id = b.archive_id), '[]'::jsonb))
           order by b.archived_at desc nulls last, b.provider, b.title), '[]'::jsonb)
    into v_total, v_rows
    from (select * from base order by archived_at desc nulls last, provider, title limit v_lim offset v_off) b;
  return jsonb_build_object('rows', v_rows, 'total', v_total, 'can_manage', v_rank >= 5,
    'counts', jsonb_build_object(
      'archived', (select count(*) from catalogue.courses co where co.lifecycle_status is distinct from 'active'),
      'by_source', coalesce((select jsonb_object_agg(z.s, z.n) from (select coalesce(a.source, 'not_recorded') s, count(*) n from catalogue.courses co
                              left join pipeline.course_archives a on a.course_id = co.id and a.restored_at is null
                             where co.lifecycle_status is distinct from 'active' group by 1) z), '{}'::jsonb),
      'layer4_closed', (select count(*) from pipeline.course_archive_layer4 l join pipeline.course_archives a on a.id = l.archive_id where a.restored_at is null)));
end $function$;
revoke all on function public.admin_course_archive_read_v1(text, text, integer, integer) from public, anon;
grant execute on function public.admin_course_archive_read_v1(text, text, integer, integer) to authenticated;
comment on function public.admin_course_archive_read_v1(text, text, integer, integer) is 'CF-247 s2146 UI-CourseArchive: Catalogue › Courses › Archived courses: every course not active with its archive source, reason, actor and time, and the Layer 4 items closed with the outcome "course archived".';

create or replace function public.admin_course_archive_counts_v1()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null then raise exception 'Sign in required' using errcode = '42501'; end if;
  return security.course_archive_counts_v1(null);
end $function$;
revoke all on function public.admin_course_archive_counts_v1() from public, anon;
grant execute on function public.admin_course_archive_counts_v1() to authenticated;
comment on function public.admin_course_archive_counts_v1() is 'CF-247 s2146 UI-CourseArchive: archived course counts per provider, shown beside the coverage totals.';

-- read-back
do $rb$
begin
  if not exists (select 1 from pg_trigger where tgname = 'course_archive_lifecycle' and tgrelid = 'catalogue.courses'::regclass) then
    raise exception 's2146 read-back: the course archive trigger is missing'; end if;
  if (security.course_archive_preview_v1(array[]::uuid[]) ->> 'will_archive')::int <> 0 then raise exception 's2146 read-back: empty preview'; end if;
end $rb$;
