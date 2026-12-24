-- MAINT-06 (failure isolation): a lost apply, a lease held by someone else and a partial publication neither repeat a write nor hold up unrelated work.
select fx.provider('p1'), fx.job('p1', 'j1');
select fx.dated('p1', 'j1', 'c1', fx.d(3, 1)), fx.dated('p1', 'j1', 'c2', fx.d(3, 1));

-- A. lost apply
do $$ begin perform fx.write('p1', 'j1'); raise exception 'connection lost before commit'; exception when others then
  if sqlerrm <> 'connection lost before commit' then raise; end if; end $$;
select fx.is('MAINT-06.1 lost before commit: nothing is kept', fx.kept('c1') || ' / ' || fx.kept('c2'), 'no-start receipts 0 downstream 0 / no-start receipts 0 downstream 0');
select fx.is('MAINT-06.2 the retry writes each start once', (fx.write('p1', 'j1'))->>'written', '2');
select fx.is('MAINT-06.2 one start, one receipt, one request for each next step', fx.kept('c1'), fx.d(3, 1) || ' receipts 1 downstream 4');
select fx.is('MAINT-06.3 answer lost after commit: the same call again writes nothing', (fx.write('p1', 'j1'))->>'written', '0');
select fx.is('MAINT-06.3 and changes nothing kept', fx.kept('c1') || ' / ' || fx.kept('c2'), fx.d(3, 1) || ' receipts 1 downstream 4 / ' || fx.d(3, 1) || ' receipts 1 downstream 4');

-- B. contention
select fx.provider('p2'), fx.job('p2', 'j2'), fx.provider('p3'), fx.job('p3', 'j3');
select fx.dated('p2', 'j2', 'c3', fx.d(3, 1)), fx.dated('p2', 'j2', 'c4', fx.d(3, 1)), fx.dated('p3', 'j3', 'c5', fx.d(3, 1));
select fx.other_do('begin');
select fx.other(format('select pg_advisory_xact_lock(hashtext(%L))::text', 'd74-intakes:' || fx.id('p2')));
select fx.is('MAINT-06.4 a second run of the same university steps aside', (fx.write('p2', 'j2'))->>'state', 'busy');
select fx.is('MAINT-06.4 and writes nothing', fx.kept('c3'), 'no-start receipts 0 downstream 0');
select fx.is('MAINT-06.4 another university is not held up', (fx.write('p3', 'j3'))->>'written', '1');
select fx.other_do('commit');


-- a lease on one course's start dates, held by another worker
create function fx.try_write(p text, j text) returns text language plpgsql as $$
begin return coalesce((fx.write(p, j))->>'written', '0'); exception when others then return split_part(sqlerrm, ':', 1); end $$;
create table fx.lease (n int, l jsonb);
insert into fx.lease select 1, security.mdg_resource_claim_v1(security.mdg_fence_key_v1(fx.id('c3'), 'intakes'), 'canonical_field', 'another worker');
\if :isolated
  select fx.is('MAINT-06.5 the healthy sibling is written while the lease is held', fx.try_write('p2', 'j2'), '1');
  select fx.is('MAINT-06.5 the leased course waits with its own reason', fx.last('c3') || ' / ' || fx.last('c4'), 'NATIVE_FENCE_OR_DUPLICATE / ADMITTED');
  select fx.is('MAINT-06.5 nothing is kept for the leased course', fx.kept('c3'), 'no-start receipts 0 downstream 0');
\else
  -- GAP on main, reported to S1-Build: the write is refused, but the healthy sibling is lost with it (proposed-sql/maint-06-intake-lease-isolation.sql)
  select fx.is('MAINT-06.5 the lease is never overwritten', fx.try_write('p2', 'j2'), 'UNFENCED_GOVERNED_WRITE');
  select fx.is('MAINT-06.5 GAP: the whole batch stops, nothing half-written', fx.kept('c3') || ' / ' || fx.kept('c4'), 'no-start receipts 0 downstream 0 / no-start receipts 0 downstream 0');
\endif
-- a writer outside governed work is turned away too, and the attempt is recorded
insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date) values (fx.id('c3'), fx.yr(), 'Start', fx.d(5, 1));
select fx.is('MAINT-06.6 an unclaimed write during the lease is not stored', fx.kept('c3'), 'no-start receipts 0 downstream 0');
select fx.is('MAINT-06.6 and is recorded', (select string_agg(event, ',') from pipeline.mdg_fence_events), 'fenced');

-- the holder stops answering: its lease runs out, someone else takes over, and the first holder can no longer write or settle
update pipeline.work_resource_claims set lease_until = clock_timestamp() - interval '1 second' where owner = 'another worker';
insert into fx.lease select 2, security.mdg_resource_claim_v1(security.mdg_fence_key_v1(fx.id('c3'), 'intakes'), 'canonical_field', 'next worker');
select fx.is('MAINT-06.7 the lease passes on once, with a new generation', (select string_agg(l->>'claimed' || ' ' || (l->>'generation'), ', ' order by n) from fx.lease), 'true 1, true 2');
select fx.is('MAINT-06.7 the first holder cannot settle it', (select security.mdg_resource_settle_v1(l->>'resource_key', (l->>'claim_id')::uuid, (l->>'generation')::bigint, 'late')->>'code' from fx.lease where n = 1), 'STALE_CLAIM');
create function fx.stale_write() returns text language plpgsql as $$
begin
  perform security.mdg_present_v1(jsonb_build_object('claims', (select jsonb_build_object(l->>'resource_key', jsonb_build_object('claim_id', l->>'claim_id', 'generation', l->'generation')) from fx.lease where n = 1)));
  insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date) values (fx.id('c3'), fx.yr(), 'Start', fx.d(5, 1));
  return 'written';
exception when others then return split_part(sqlerrm, ':', 1); end $$;
select fx.is('MAINT-06.7 the first holder cannot write', fx.stale_write(), 'STALE_CLAIM');
select fx.is('MAINT-06.7 the new holder settles', (select security.mdg_resource_settle_v1(l->>'resource_key', (l->>'claim_id')::uuid, (l->>'generation')::bigint, 'done')->>'ok' from fx.lease where n = 2), 'true');
select fx.is('MAINT-06.8 with the lease clear, what waited is written', fx.try_write('p2', 'j2'), case when :'isolated' = 'true' then '1' else '2' end);
select fx.is('MAINT-06.8 each start once', fx.kept('c3') || ' / ' || fx.kept('c4'), fx.d(3, 1) || ' receipts 1 downstream 4 / ' || fx.d(3, 1) || ' receipts 1 downstream 4');
select fx.is('MAINT-06.8 and a replay writes nothing', fx.try_write('p2', 'j2'), '0');

-- C. partial publication
create function fx.pub(k text) returns text language sql stable as $$
  select concat_ws(' ', coalesce((select starts from fx.shown where course_id = fx.id(k)), 'not-shown'), (select string_agg(state, ',' order by input_revision) from pipeline.refresh_revisions where course_id = fx.id(k)),
    'head', coalesce((select generation from pipeline.refresh_heads where course_id = fx.id(k)), 0)) $$;
select fx.provider('p4'), fx.job('p4', 'j4');
select fx.dated('p4', 'j4', 'c6', fx.d(3, 1));
select fx.other_do('begin');
select fx.other('select pg_advisory_xact_lock(hashtext(''cf247:search_course_documents_writer''))::text');
select fx.is('MAINT-06.9 the search build is busy: the start is kept once', (fx.write('p4', 'j4'))->>'written', '1');
select fx.is('MAINT-06.9 and its publication waits in the queue', (select publication->>'publisher' from pipeline.d74_field_batches where provider_id = fx.id('p4')) || ' ' || fx.pub('c6'), 'busy_queued not-shown pending head 0');
select fx.is('MAINT-06.9 a replay meanwhile writes nothing', (fx.write('p4', 'j4'))->>'written', '0');
select fx.is('MAINT-06.9 and queues nothing more', (select count(*)::text from search.refresh_requests), '1');
select fx.is('MAINT-06.9 the queue run steps aside while the build is busy', security.search_refresh_requested_v1()->>'held' is not null || '', 'true');
select fx.other_do('commit');
select fx.is('MAINT-06.10 the queue catches up once', security.search_refresh_requested_v1()->>'processed', '1');
select fx.is('MAINT-06.10 the start now shows', split_part(fx.pub('c6'), ' ', 1), fx.d(3, 1)::text);
select fx.is('MAINT-06.10 a second queue run has nothing to do', security.search_refresh_requested_v1()->>'pending', '0');
select fx.is('MAINT-06.10 and no second start, receipt or request exists', fx.kept('c6'), fx.d(3, 1) || ' receipts 1 downstream 4');
-- a later publication moves the head; the older revision, answered late, cannot move it back
select fx.is('MAINT-06.11 the next publication is acknowledged', security.gdam_publish_v1(array[fx.id('c6')], 'courses', 'intakes')->>'head_advanced', '1');
select fx.is('MAINT-06.11 a late answer for the older revision is kept out', (select security.refresh_revision_ack_v1(course_id, projection_contract, scope_key, input_revision, '{}', 1)->>'head'
  from pipeline.refresh_revisions where course_id = fx.id('c6') and state = 'pending'), 'late_kept_out');
select fx.is('MAINT-06.11 the head has moved once', fx.pub('c6'), fx.d(3, 1) || ' acknowledged,acknowledged head 1');
-- the search build fails outright: the batch is undone whole, other universities go on, and the retry writes once
select fx.provider('p5'), fx.job('p5', 'j5'), fx.provider('p6'), fx.job('p6', 'j6');
select fx.dated('p5', 'j5', 'c7', fx.d(3, 1)), fx.dated('p6', 'j6', 'c8', fx.d(3, 1));
insert into fx.publish_fails values (fx.id('c7'));
select fx.is('MAINT-06.12 a failed build undoes its own batch', fx.try_write('p5', 'j5'), 'planned publication failure');
select fx.is('MAINT-06.12 so nothing is kept unpublished', fx.kept('c7'), 'no-start receipts 0 downstream 0');
select fx.is('MAINT-06.12 another university is not held up', fx.try_write('p6', 'j6'), '1');
delete from fx.publish_fails;
select fx.is('MAINT-06.12 the retry writes once', fx.try_write('p5', 'j5'), '1');
select fx.is('MAINT-06.12 and it shows', fx.kept('c7') || ' ' || fx.pub('c7'), fx.d(3, 1) || ' receipts 1 downstream 4 ' || fx.d(3, 1) || ' acknowledged head 1');
