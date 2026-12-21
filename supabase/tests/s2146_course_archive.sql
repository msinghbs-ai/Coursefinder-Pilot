-- CF-247 s2146 Engine-CourseArchive (COORD-S1 release 123 and addendum, P0), rolled back. One active course of an active provider with pending
-- Layer 4 items and a coverage row (a bounded sample; the first that fits):
--   (1) preview: will archive, with its pending Layer 4 count;
--   (2) refusals: no reason, a source the route does not take;
--   (3) service archive (university_sync): lifecycle archived; one open record with source, reason and label; every pending item superseded and
--       listed with the outcome "course archived"; its coverage rows gone; counted beside the total, not in it; a second call skips it (not_active);
--   (4) restore: active again; the record closed with its restore source; the same items pending again (reopened);
--   (5) the register sync path: an open retirement and lifecycle inactive set directly (no route) is recorded register_sync with the retirement's
--       reason and closes the items; back to active reopens them;
--   (6) a hand edit (cf.manual_edit on) is recorded manual;
--   (7) a hand lock on lifecycle_status: preview skip_locked, apply kept_by_hand, nothing closed;
--   (8) restore while the provider is archived is skipped (provider_archived);
--   (9) the Layer 4 Review list: no pending item of an archived course.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; n int; n0 int; r jsonb; a record; k int;
begin
  select co.id, co.provider_id, (select count(*) from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = co.id and x.status = 'pending')
    into c, p, n0
    from catalogue.courses co join catalogue.providers pv on pv.id = co.provider_id and pv.lifecycle_status = 'active'
   where co.lifecycle_status = 'active'
     and exists (select 1 from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = co.id and x.status = 'pending')
     and exists (select 1 from pipeline.course_completeness cc where cc.course_id = co.id)
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
     and not exists (select 1 from pipeline.course_archives ar where ar.course_id = co.id)
   limit 1;
  if c is null then raise exception 's2146-setup: no active course with pending Layer 4 items and a coverage row'; end if;

  -- (1) preview
  r := security.course_archive_service_v1(array[c], 'preview', 'university_sync', true);
  if (r ->> 'will_archive')::int <> 1 or (r -> 'courses' -> 0 ->> 'will') <> 'archive' or (r -> 'courses' -> 0 ->> 'layer4_pending')::int <> n0 then
    raise exception '(1) preview: %', left(r::text, 400); end if;
  if (select lifecycle_status from catalogue.courses where id = c) <> 'active' then raise exception '(1) the preview changed the course'; end if;

  -- (2) refusals
  begin perform security.course_archive_service_v1(array[c], '  ', 'university_sync', false); raise exception '(2) no reason was taken';
  exception when others then if sqlerrm not like 'INVALID_INPUT: a reason%' then raise; end if; end;
  begin perform security.course_archive_service_v1(array[c], 'r', 'register_sync', false); raise exception '(2) source register_sync was taken';
  exception when others then if sqlerrm not like 'INVALID_INPUT: source%' then raise; end if; end;

  -- (3) archive
  r := security.course_archive_service_v1(array[c], 's2146 not advertised on the university''s own site', 'university_sync', false, 's2146 test');
  if (r ->> 'archived')::int <> 1 or (r ->> 'layer4_closed')::int <> n0 then raise exception '(3) apply: %', left(r::text, 400); end if;
  if (select lifecycle_status from catalogue.courses where id = c) <> 'archived' then raise exception '(3) not archived'; end if;
  select * into a from pipeline.course_archives where course_id = c and restored_at is null;
  if a.id is null or a.source <> 'university_sync' or a.reason <> 's2146 not advertised on the university''s own site' or a.actor_label <> 's2146 test'
     or a.previous_lifecycle <> 'active' or a.new_lifecycle <> 'archived' then raise exception '(3) record: %', to_jsonb(a); end if;
  select count(*) into n from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c and x.status = 'pending';
  if n <> 0 then raise exception '(3) % Layer 4 items still pending', n; end if;
  select count(*) into n from pipeline.course_archive_layer4 l join pipeline.layer4_review_items x on x.id = l.review_item_id
   where l.archive_id = a.id and l.outcome = 'course archived' and x.status = 'superseded' and l.source = 'university_sync';
  if n <> n0 then raise exception '(3) % of % items listed as course archived', n, n0; end if;
  if exists (select 1 from pipeline.course_completeness where course_id = c) or exists (select 1 from pipeline.course_attribute_coverage where course_id = c) then
    raise exception '(3) coverage rows kept'; end if;
  r := security.course_archive_counts_v1(p);
  if (r -> 'by_provider' ->> p::text)::int < 1 or (r ->> 'active')::int <> (select count(*) from catalogue.courses where provider_id = p and lifecycle_status = 'active') then
    raise exception '(3) counts: %', left(r::text, 300); end if;
  if exists (select 1 from security.gap_closure_summary_v1(p) g where g.courses > (select count(*) from catalogue.courses where provider_id = p and lifecycle_status = 'active')) then
    raise exception '(3) the gap summary counts more than the active courses'; end if;
  r := security.course_archive_service_v1(array[c], 'again', 'university_sync', false);
  if (r ->> 'archived')::int <> 0 or (r -> 'skipped' -> 0 ->> 'why') <> 'not_active' then raise exception '(3) second call: %', left(r::text, 300); end if;
  -- (9) nothing of an archived course waits in Layer 4
  if exists (select 1 from pipeline.layer4_review_items x join catalogue.courses co on co.id = x.entity_id
              where x.entity_type = 'course' and x.status = 'pending' and co.id = c) then raise exception '(9) pending item on an archived course'; end if;

  -- (4) restore
  r := security.course_restore_service_v1(array[c], 's2146 back on the site', 'university_sync');
  if (r ->> 'restored')::int <> 1 or (r ->> 'layer4_reopened')::int <> n0 then raise exception '(4) restore: %', left(r::text, 400); end if;
  if (select lifecycle_status from catalogue.courses where id = c) <> 'active' then raise exception '(4) not active'; end if;
  if not exists (select 1 from pipeline.course_archives where id = a.id and restored_at is not null and restore_source = 'university_sync' and restore_note = 's2146 back on the site') then
    raise exception '(4) record not closed'; end if;
  select count(*) into n from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c and x.status = 'pending';
  if n <> n0 then raise exception '(4) % of % items pending again', n, n0; end if;

  -- (5) the register sync path, no route
  insert into pipeline.layer1_course_retirements (course_id, provider_id, previous_status, reason) values (c, p, 'active', 's2146 not in the register');
  update catalogue.courses set lifecycle_status = 'inactive', updated_at = now() where id = c;
  select * into a from pipeline.course_archives where course_id = c and restored_at is null;
  if a.source is distinct from 'register_sync' or a.reason is distinct from 's2146 not in the register' then raise exception '(5) record: %', to_jsonb(a); end if;
  select count(*) into n from pipeline.course_archive_layer4 where archive_id = a.id;
  if n <> n0 or exists (select 1 from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c and x.status = 'pending') then
    raise exception '(5) % of % items closed by the sync path', n, n0; end if;
  update catalogue.courses set lifecycle_status = 'active', updated_at = now() where id = c;
  if not exists (select 1 from pipeline.course_archives where id = a.id and restored_at is not null and restore_source = 'status_change') then raise exception '(5) not closed'; end if;
  select count(*) into n from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c and x.status = 'pending';
  if n <> n0 then raise exception '(5) % of % reopened by the sync path', n, n0; end if;
  update pipeline.layer1_course_retirements set reactivated_at = now() where course_id = c and reactivated_at is null;

  -- (6) a hand edit
  perform set_config('cf.manual_edit', 'on', true);
  update catalogue.courses set lifecycle_status = 'inactive', updated_at = now() where id = c;
  if (select source from pipeline.course_archives where course_id = c and restored_at is null) is distinct from 'manual' then raise exception '(6) not recorded manual'; end if;
  update catalogue.courses set lifecycle_status = 'active', updated_at = now() where id = c;
  perform set_config('cf.manual_edit', '', true);

  -- (7) a hand lock
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', c, 'lifecycle_status', 'value');
  r := security.course_archive_service_v1(array[c], 'locked', 'university_sync', true);
  if (r -> 'courses' -> 0 ->> 'will') <> 'skip_locked' then raise exception '(7) preview: %', left(r::text, 300); end if;
  r := security.course_archive_service_v1(array[c], 'locked', 'university_sync', false);
  if (r ->> 'archived')::int <> 0 or (r -> 'skipped' -> 0 ->> 'why') <> 'kept_by_hand' then raise exception '(7) apply: %', left(r::text, 300); end if;
  select count(*) into n from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c and x.status = 'pending';
  if n <> n0 or (select lifecycle_status from catalogue.courses where id = c) <> 'active' then raise exception '(7) a locked course changed'; end if;
  delete from pipeline.manual_locks where entity = 'course' and entity_id = c and field = 'lifecycle_status';

  -- (8) provider archived: restore skipped
  perform security.course_archive_service_v1(array[c], 's2146 again', 'coordination', false);
  update catalogue.providers set lifecycle_status = 'archived' where id = p;
  r := security.course_restore_service_v1(array[c], 'no', 'coordination');
  if (r ->> 'restored')::int <> 0 or (r -> 'skipped' -> 0 ->> 'why') <> 'provider_archived' then raise exception '(8) restore: %', left(r::text, 300); end if;

  -- the reconcile preview answers
  r := security.course_archive_reconcile_v1(false);
  if r ->> 'mode' <> 'preview' or (r ->> 'courses_without_record') is null then raise exception 'reconcile preview: %', r; end if;
  select count(*) into k from pipeline.course_archives where course_id = c;
  raise exception 'CF-DBTEST-PASSED s2146 (course %, % Layer 4 items closed and reopened, % archive records; reconcile preview %)', c, n0, k, r::text;
end $t$;
