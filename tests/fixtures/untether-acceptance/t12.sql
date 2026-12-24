-- T12 (supersession and rollback): a university changes a printed fee. A valid change is applied once; a replacement that fails at any step leaves the old
-- value and its history as they were; and each governed way back returns exactly the value it names, once. On top of fee.sql.
create function fx.q(a text) returns text language sql stable as $$ select 'International tuition ' || fx.yr() || ': A$' || a || ' per year' $$;
-- course k's page now prints amount a, read by a new job j (copy c); the reader gives the amount as a number
create function fx.prints(p text, j text, k text, c text, a int) returns void language plpgsql as $$
begin
  perform fx.job(p, j), fx.fee_page(p, j, k, c, fx.q(to_char(a, 'FM99,999')), a::text);
  update pipeline.reader_job_results set output = jsonb_set(output, '{fee}', output->'fee' || jsonb_build_object('amount', a, 'year', fx.yr())) || '{"fee_status": "read"}'
   where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
-- the course's fee rows, oldest first, and how many change records and supersessions it has
create function fx.history(k text) returns text language sql stable as $$
  select (select string_agg(amount::float8 || ' ' || status, ', ' order by amount) from catalogue.course_fees where course_id = fx.id(k)) || ' | supersessions ' ||
    (select count(*) from pipeline.field_supersessions where course_id = fx.id(k)) || ' records ' || (select count(*) from pipeline.admin_control_events where detail->>'course_id' = fx.id(k)::text) $$;
create function fx.both(k text) returns text language sql as $$ select fx.website(k) || ' / ' || fx.zoho(k) $$;
create function fx.row_of(k text, a int) returns uuid language sql stable as $$ select id from catalogue.course_fees where course_id = fx.id(k) and amount = a $$;
create function fx.now(j text) returns text language sql as $$ select security.reader_job_admit_fees_v1(fx.id(j))->>'counts' $$;
create function fx.last_and(k text) returns text language sql stable as $$ select fx.fee_last(k) || ' | ' || fx.history(k) $$;
-- planned failures of one amount: when its row is written, or when it is retired
create table fx.fails (amount numeric, at_step text);
create function fx.fail_tg() returns trigger language plpgsql as $$
begin
  if exists (select from fx.fails f where f.amount = new.amount and f.at_step = case when tg_op = 'UPDATE' and new.status = 'superseded' then 'retire' else 'write' end) then
    raise exception 'planned failure'; end if;
  return new;
end $$;
create trigger zz_planned_failure before insert or update on catalogue.course_fees for each row execute function fx.fail_tg();

select fx.fee_provider('p1'), fx.fee_course('p1', 'c1'), fx.prints('p1', 'j1', 'c1', 'c1-a', 41000);
select fx.fee_write('p1', 'j1');
select fx.prints('p1', 'j2', 'c1', 'c1-b', 42000);
select fx.is('T12.1 a valid change is applied', (fx.fee_write('p1', 'j2'))->>'written', '1');
select fx.is('T12.1 the old amount is retired, not lost, with one supersession', fx.history('c1'), '41000 superseded, 42000 active | supersessions 1 records 3');
select fx.is('T12.1 both consumers move to it', fx.both('c1'), '0 AUD 42000 annual / 0 AUD 42000 annual');
select fx.fee_write('p1', 'j2'), fx.now('j2');
select fx.is('T12.2 the same change again, by either writer, is applied once', fx.history('c1'), '41000 superseded, 42000 active | supersessions 1 records 3');

-- a replacement that fails when the new amount is written
insert into fx.fails values (43000, 'write');
select fx.prints('p1', 'j3', 'c1', 'c1-c', 43000);
select fx.is('T12.3 D74: the new amount cannot be written', (fx.fee_write('p1', 'j3'))->>'written', '0');
select fx.is('T12.3 Admit now: the same', fx.now('j3'), '{"failed:planned failure": 1}');
select fx.is('T12.3 the old amount and its history are as they were', fx.last_and('c1'), 'NATIVE_FEE_ROW_REFUSED | 41000 superseded, 42000 active | supersessions 1 records 3');
-- a replacement that fails when the old amount is retired: the new one was already written inside the same step
insert into fx.fails values (42000, 'retire');
select fx.prints('p1', 'j4', 'c1', 'c1-d', 44000);
select fx.is('T12.4 D74: the old amount cannot be retired', (fx.fee_write('p1', 'j4'))->>'written', '0');
select fx.is('T12.4 Admit now: the same', fx.now('j4'), '{"failed:planned failure": 1}');
select fx.is('T12.4 the new amount is gone too; the old one and its history stand', fx.last_and('c1'), 'NATIVE_FEE_ROW_REFUSED | 41000 superseded, 42000 active | supersessions 1 records 3');
select fx.is('T12.4 both consumers still answer the old amount', fx.both('c1'), '0 AUD 42000 annual / 0 AUD 42000 annual');
delete from fx.fails;
select fx.is('T12.5 once the cause is gone the change goes through', fx.now('j4'), '{"admitted": 1}');
select fx.is('T12.5 for both consumers', fx.both('c1'), '0 AUD 44000 annual / 0 AUD 44000 annual');
select fx.is('T12.5 one live amount', fx.history('c1'), '41000 superseded, 42000 superseded, 44000 active | supersessions 1 records 4');

-- an older stored copy of the same page is read again after the newer one
select fx.fee_provider('p2'), fx.fee_course('p2', 'c2'), fx.prints('p2', 'k1', 'c2', 'c2-a', 41000);
select fx.prints('p2', 'k2', 'c2', 'c2-b', 42000);
update pipeline.evidence_artifacts set created_at = now() - interval '60 days' where id = fx.id('c2-a');
select fx.fee_write('p2', 'k2');
select fx.fee_write('p2', 'k1');
select fx.fee_course('p2', 'c5'), fx.prints('p2', 'k3', 'c5', 'c5-a', 41000);
select fx.prints('p2', 'k4', 'c5', 'c5-b', 42000);
update pipeline.evidence_artifacts set created_at = now() - interval '60 days' where id = fx.id('c5-a');
select fx.now('k4');
update pipeline.coverage_course_pages set evidence_id = fx.id('c5-a') where course_id = fx.id('c5');  -- the course is still bound to the older copy
update pipeline.reader_job_results set recorded_at = clock_timestamp() where evidence_id = fx.id('c5-a');  -- and that copy is read again today
\if :newest
  select fx.is('T12.6 D74 keeps the amount of the newer copy', fx.both('c2') || ' ' || fx.fee_last('c2'), '0 AUD 42000 annual / 0 AUD 42000 annual FIELD_ALREADY_FILLED');
  select fx.is('T12.6 Admit now keeps it too', fx.now('k3'), '{"unchanged:newer_copy_kept": 1}');
  select fx.is('T12.6 and so do both consumers', fx.both('c5'), '0 AUD 42000 annual / 0 AUD 42000 annual');
\else
  -- GAP on main, reported to S1-Build and COORD-S1 (proposed-sql/t12-older-copy-never-replaces-newer.sql)
  select fx.is('T12.6 GAP: D74 puts the amount of the older copy back', fx.both('c2'), '0 AUD 41000 annual / 0 AUD 41000 annual');
  select fx.is('T12.6 GAP: Admit now does too', fx.now('k3'), '{"admitted": 1}');
  select fx.is('T12.6 GAP: and both consumers answer it', fx.both('c5'), '0 AUD 41000 annual / 0 AUD 41000 annual');
\endif

-- the ways back: withdraw a value, restore it
create function fx.why(r jsonb, part text) returns text language sql immutable as $$ select coalesce(r#>>array[part, '0', 'why'], 'done') $$;
create function fx.withdraw(k text, a int) returns text language sql as $$ select fx.why(security.value_withdraw_v1('catalogue.course_fees', array[fx.row_of(k, a)], 'the fixture withdraws it', 'fixture'), 'rows') $$;
create function fx.restore(k text) returns text language sql as $$ select fx.why(security.value_restore_v1(array[(select max(id) from pipeline.admin_control_events
  where action = 'value_withdraw' and detail->>'course_id' = fx.id(k)::text)], 'the fixture restores it', 'fixture'), 'receipts') $$;
select fx.is('T12.7 a value is withdrawn', fx.withdraw('c1', 44000), 'done');
select fx.is('T12.7 the consumers show a gap, never an older amount', fx.both('c1'), 'no-fee / no-fee');
select fx.is('T12.7 it cannot be withdrawn twice', fx.withdraw('c1', 44000), 'not_active');
select fx.is('T12.8 it is restored from its own record', fx.restore('c1'), 'done');
select fx.is('T12.8 exactly as it was, for both consumers', fx.fee_kept('c1') || ' | ' || fx.both('c1'), '0 AUD 44000 annual international | 0 AUD 44000 annual / 0 AUD 44000 annual');
select fx.is('T12.8 it cannot be restored twice', fx.restore('c1'), 'already_restored');
select fx.withdraw('c1', 44000);
select fx.prints('p1', 'j5', 'c1', 'c1-e', 45000);
select fx.now('j5');
select fx.is('T12.9 a withdrawn value never comes back over a newer one', fx.restore('c1'), 'row_changed_since_withdrawal');
select fx.is('T12.9 the newer one stands', fx.fee_kept('c1'), '0 AUD 45000 annual international');

-- back to the value before: only when the page no longer proves the new one
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'receipt_reverse.actions', 'fixture', 'list', '["fee_slot_replace"]');
select fx.fee_provider('p3'), fx.fee_course('p3', 'c3'), fx.prints('p3', 'm1', 'c3', 'c3-a', 51000);
select fx.fee_write('p3', 'm1');  -- the old value has its own row (D74 wrote it)
select fx.prints('p3', 'm2', 'c3', 'c3-b', 52000);
select fx.now('m2');
create function fx.reverse(k text default 'c3') returns text language sql as $$ select coalesce(r->>'refused', case when (r->>'already')::boolean then 'already' else 'reversed' end) from security.write_receipt_reverse_v1(
  (select max(id) from pipeline.admin_control_events where action = 'fee_slot_replace' and detail->>'course_id' = fx.id(k)::text), 'fixture', 'fixture') r $$;
select fx.is('T12.10 a change its page still proves is not reversed', fx.reverse() || ' ' || fx.fee_kept('c3'), 'no_fault_proved 0 AUD 52000 annual international');
update pipeline.reader_job_results set output = jsonb_set(output, '{fee,amount}', '51500') where evidence_id = fx.id('c3-b') and route = 'fields_v1';
select fx.is('T12.10 when a new reading no longer proves it, it is', fx.reverse(), 'reversed');
select fx.is('T12.10 exactly the value before is live again', fx.fee_kept('c3') || ' | ' || fx.both('c3'), '0 AUD 51000 annual international | 0 AUD 51000 annual / 0 AUD 51000 annual');
select fx.is('T12.10 a second call changes nothing', fx.reverse() || ' ' || fx.fee_kept('c3'), 'already 0 AUD 51000 annual international');
-- Admit now changing its own value writes over the same row: the record keeps the old amount, but this route does not put it back (withdrawing leaves a gap)
select fx.fee_course('p3', 'c6'), fx.prints('p3', 'm3', 'c6', 'c6-a', 51000);
select fx.now('m3');
select fx.prints('p3', 'm4', 'c6', 'c6-b', 52000);
select fx.now('m4');
select fx.is('T12.11 a value written over in place is refused, and stays', fx.reverse('c6') || ' ' || fx.fee_kept('c6'), 'restore_not_supported 0 AUD 52000 annual international');
select fx.is('T12.11 its old amount is on the record', (select detail#>>'{before,0,amount}' from pipeline.admin_control_events where action = 'fee_slot_replace' and detail->>'course_id' = fx.id('c6')::text)::numeric::float8::text, '51000');
