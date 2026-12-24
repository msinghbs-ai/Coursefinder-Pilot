-- T17 (publication unavailable, then restored): the search document build that both consumers read is busy, or fails, while a fee is written. The value has one
-- receipt; nothing half-published is shown; when the build is back, both consumers answer the value and the waiting revision is closed. On top of fee.sql.
-- Real: both writers, the publisher, the revision records, the queue run, the document build of a course.
-- Stand-in: the queue's rebuild of every document is the real build run over every course (the register-side fields are not part of this case).
create function search.refresh_course_documents_v3(boolean) returns jsonb language plpgsql as $$
begin
  if exists (select from fx.build_fails) then raise exception 'planned build failure'; end if;
  perform search.refresh_course_enrichment_scoped_v1(array(select id from catalogue.courses), true);
  return '{"base": {"applied_rows": 1, "changed": 1, "generation": 1}}';
end $$;
create table fx.build_fails (why text);
create function fx.build_fail_tg() returns trigger language plpgsql as $$ begin if exists (select from fx.build_fails) then raise exception 'planned build failure'; end if; return new; end $$;
create trigger zz_planned_failure before update on search.course_documents for each row execute function fx.build_fail_tg();

create function fx.prints(p text, j text, k text, c text, a int) returns void language plpgsql as $$
begin
  perform fx.job(p, j), fx.fee_page(p, j, k, c, 'International tuition ' || fx.yr() || ': A$' || to_char(a, 'FM99,999') || ' per year', a::text);
  update pipeline.reader_job_results set output = jsonb_set(output, '{fee}', output->'fee' || jsonb_build_object('amount', a, 'year', fx.yr())) || '{"fee_status": "read"}'
   where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
create function fx.both(k text) returns text language sql as $$ select fx.website(k) || ' / ' || fx.zoho(k) $$;
create function fx.now(j text) returns text language sql as $$ select security.reader_job_admit_fees_v1(fx.id(j))->>'counts' $$;
-- the course's fee rows, and the D74 receipts that name the amount a (Admit now's own record is the fee row, which names its page)
create function fx.record(k text, a int) returns text language sql stable as $$
  select (select string_agg(amount::float8 || ' ' || status, ', ' order by amount) from catalogue.course_fees where course_id = fx.id(k)) || ' | receipts ' ||
    (select count(*) from pipeline.admin_control_events where action = 'pilot_write_v1' and detail->>'course_id' = fx.id(k)::text and (detail#>>'{after,amount}')::numeric = a) $$;
create function fx.revisions(k text) returns text language sql stable as $$
  select concat_ws(' ', (select string_agg(state, ',' order by input_revision) from pipeline.refresh_revisions where course_id = fx.id(k)), 'head',
    coalesce((select sum(generation) from pipeline.refresh_heads where course_id = fx.id(k)), 0)) $$;
create function fx.queue() returns text language sql as $$ select (r - 'base_applied')::text from (select security.search_refresh_requested_v1() r) x $$;

-- the build is busy: another session holds its lock
select fx.fee_provider('p1'), fx.fee_course('p1', 'c1'), fx.fee_course('p1', 'c2');
select fx.prints('p1', 'j1', 'c1', 'c1-a', 41000);
select fx.is('T17.1 with the build available, the first fee is written', (fx.fee_write('p1', 'j1'))->>'written', '1');
select fx.is('T17.1 shown by both, and its revision closed', fx.both('c1') || ' ' || fx.revisions('c1'), '0 AUD 41000 annual / 0 AUD 41000 annual acknowledged head 1');
select fx.other_do('begin');
select fx.other('select pg_advisory_xact_lock(hashtext(''cf247:search_course_documents_writer''))::text');
select fx.prints('p1', 'j2', 'c1', 'c1-b', 42000), fx.prints('p1', 'j3', 'c2', 'c2-a', 41000);
select fx.is('T17.2 D74 still writes a changed fee', (fx.fee_write('p1', 'j2'))->>'written', '1');
select fx.is('T17.2 Admit now still writes a new one', fx.now('j3'), '{"admitted": 1}');
select fx.is('T17.2 one record of the changed fee', fx.record('c1', 42000), '41000 superseded, 42000 active | receipts 1');
select fx.is('T17.2 one record of the new one', fx.record('c2', 41000), '41000 active | receipts 0');
select fx.is('T17.3 meanwhile both consumers agree on the last published answer', fx.both('c1') || ' ; ' || fx.both('c2'), '0 AUD 41000 annual / 0 AUD 41000 annual ; no-fee / no-fee');
select fx.is('T17.3 and each revision waits', fx.revisions('c1') || ' ; ' || fx.revisions('c2'), 'acknowledged,pending head 1 ; pending head 0');
select fx.is('T17.4 every writer again: nothing more is written', concat_ws(' ', (fx.fee_write('p1', 'j2'))->>'written', (fx.fee_write('p1', 'j3'))->>'written', fx.now('j2'), fx.now('j3')), '0 0 {"unchanged": 1} {"unchanged": 1}');
select fx.is('T17.4 still one record each', fx.record('c1', 42000) || ' ; ' || fx.record('c2', 41000), '41000 superseded, 42000 active | receipts 1 ; 41000 active | receipts 0');
select fx.is('T17.4 the queue run steps aside', fx.queue()::jsonb ? 'held' || '', 'true');
select fx.other_do('commit');

-- the build is available again
select fx.is('T17.5 the queue run catches up', fx.queue()::jsonb ? 'processed' || '', 'true');
select fx.is('T17.5 both consumers answer the values', fx.both('c1') || ' ; ' || fx.both('c2'), '0 AUD 42000 annual / 0 AUD 42000 annual ; 0 AUD 41000 annual / 0 AUD 41000 annual');
select fx.is('T17.5 with the one record each', fx.record('c1', 42000) || ' ; ' || fx.record('c2', 41000), '41000 superseded, 42000 active | receipts 1 ; 41000 active | receipts 0');
\if :closes
  select fx.is('T17.6 the waiting revisions are closed and their heads moved', fx.revisions('c1') || ' ; ' || fx.revisions('c2'), 'acknowledged,acknowledged head 2 ; acknowledged head 1');
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t17-queue-closes-waiting-revisions.sql)
  select fx.is('T17.6 GAP: shown, but the waiting revisions stay open', fx.revisions('c1') || ' ; ' || fx.revisions('c2'), 'acknowledged,pending head 1 ; pending head 0');
\endif
select fx.is('T17.6 a second queue run has nothing to do', fx.queue(), '{"pending": 0}');

-- the build fails outright: no writer keeps a value it could not publish
select fx.fee_provider('p2'), fx.fee_course('p2', 'c3'), fx.prints('p2', 'k1', 'c3', 'c3-a', 41000);
select fx.fee_write('p2', 'k1');
insert into fx.build_fails values ('planned');
select fx.prints('p2', 'k2', 'c3', 'c3-b', 43000);
create function fx.try(q text) returns text language plpgsql as $$ declare r text; begin execute q into r; return r; exception when others then return sqlerrm; end $$;
select fx.is('T17.7 D74 does not write it', (fx.fee_write('p2', 'k2'))->>'written', '0');
select fx.is('T17.7 with its reason', fx.fee_last('c3'), 'SUPERSEDE_ROLLED_BACK');
select fx.is('T17.7 Admit now fails whole', fx.try('select fx.now(''k2'')'), 'planned build failure');
select fx.is('T17.7 the old fee stands, in the record and for both consumers', fx.record('c3', 43000) || ' ; ' || fx.both('c3'), '41000 active | receipts 0 ; 0 AUD 41000 annual / 0 AUD 41000 annual');
delete from fx.build_fails;
select fx.is('T17.8 once the build works the change is written', (fx.fee_write('p2', 'k2'))->>'written', '1');
select fx.is('T17.8 once', fx.now('k2') || ' ' || fx.record('c3', 43000), '{"unchanged": 1} 41000 superseded, 43000 active | receipts 1');
select fx.is('T17.8 and both consumers answer it', fx.both('c3'), '0 AUD 43000 annual / 0 AUD 43000 annual');
select fx.is('T17.8 with every revision closed', fx.revisions('c3'), 'acknowledged,acknowledged head 2');
