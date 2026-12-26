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
select fx.is('T17.6 the waiting revisions are closed and their heads moved', fx.revisions('c1') || ' ; ' || fx.revisions('c2'), 'acknowledged,acknowledged head 2 ; acknowledged head 1');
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

-- T17 (a) and (b) (s2187; COORD-S1 releases 209 §1 and 210 §1): a waiting revision is closed only when both consumers read back what they are meant
-- to show for its course (future intakes and the headline fee); the rest stay waiting and are listed; the backlog closes in batches of a setting
create function fx.rq(k text) returns bigint language plpgsql as $$
declare v bigint; s text;
begin
  select scope_key into s from pipeline.refresh_revisions where projection_contract = 'courses' and course_id = fx.id('c1') limit 1;
  select coalesce(max(input_revision), 0) + 1 into v from pipeline.refresh_revisions where course_id = fx.id(k) and projection_contract = 'courses' and scope_key = s;
  perform security.refresh_revision_request_v1(fx.id(k), 'courses', s, v);
  return v;
end $$;
create function fx.run() returns jsonb language sql as $$ select security.search_refresh_requested_v1() $$;
create function fx.held(k text) returns text language sql stable as $$
  select coalesce(string_agg(class || ':' || coalesce(reason, '') || case when parked then ' parked' else '' end, ',' order by input_revision), 'none')
    from pipeline.refresh_revision_holds where course_id = fx.id(k) $$;
create function fx.last_receipt(k text) returns jsonb language sql stable as $$
  select m.body from pipeline.refresh_revisions v join pipeline.refresh_manifests m on m.manifest_sha256 = v.manifest_sha256
   where v.course_id = fx.id(k) and v.projection_contract = 'courses' order by v.input_revision desc limit 1 $$;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'publish.revision_close_batch', 'fixture', 'number', '1');

select fx.rq('c1'), fx.rq('c2');
select fx.is('T17.9 with no refresh request one batch is read back without a rebuild, oldest first', (select (r ? 'processed')::text || ' ' || (r->'revisions'->>'read_back') || ' ' ||
  (r->'revisions'->>'acknowledged') || ' ' || (r->'revisions'->>'still_pending') from (select fx.run() r) x), 'false 1 1 1');
select fx.is('T17.9 the next run takes the next one', (select (r->'revisions'->>'acknowledged') || ' ' || (r->'revisions'->>'still_pending') from (select fx.run() r) x), '1 0');
select fx.is('T17.10 the receipt names the headline fee it read back and both payloads served',
  (select (b#>>'{readback,class}') || ' ' || ((b#>>'{readback,fee,id}') = (select id::text from catalogue.course_fees where course_id = fx.id('c2') and status = 'active' order by fee_year desc limit 1))::text
     || ' ' || length(b#>>'{readback,payload_sha256,website_v3}')::text || ' ' || length(b#>>'{readback,payload_sha256,zoho_v3}')::text from (select fx.last_receipt('c2') b) x), 'showing true 64 64');
insert into catalogue.course_intakes (course_id, intake_label, status, start_date) values (fx.id('c1'), 'Past', 'active', make_date(fx.yr() - 20, 2, 1));
select fx.rq('c1');
select fx.is('T17.11 a past intake is not required: closed', (fx.run()->'revisions'->>'acknowledged') || ' ' || fx.held('c1'), '1 none');
-- a future intake neither consumer shows (this case's document build carries no intakes): the revision waits and is listed, also after a rebuild;
-- once the intake is no longer active nothing is left that the consumers should show, and the revision is closed
insert into catalogue.course_intakes (course_id, intake_label, status, start_date) values (fx.id('c2'), 'Semester 1', 'active', make_date(fx.yr() + 1, 2, 20));
select fx.rq('c2');
select fx.is('T17.12 a future intake the consumers do not show holds the revision', fx.run()->'revisions'->>'acknowledged', '0');
select fx.is('T17.12 listed with its class and reason, not parked', fx.held('c2'), 'not_showing:future_intake_not_showing');
insert into search.refresh_requests (requested_by) values ('fixture request');
select fx.is('T17.12 a rebuild that still does not show it keeps the revision waiting', (select (r->>'processed') || ' ' || (r->'revisions'->>'acknowledged') from (select fx.run() r) x), '1 0');
update catalogue.course_intakes set status = 'withdrawn' where course_id = fx.id('c2') and intake_label = 'Semester 1';
select fx.is('T17.12 with no future intake and none shown, the revision is closed', fx.run()->'revisions'->>'acknowledged', '1');
select fx.is('T17.12 its hold is removed and the receipt lists no intake row', fx.held('c2') || ' ' || (fx.last_receipt('c2')#>>'{readback,intakes}'), 'none []');
-- condition 1 and 3: a code another course also holds is never closed by code; it is parked until the course or its provider changes
select fx.fee_provider('p4'), fx.fee_course('p4', 'c6');
update catalogue.courses set course_code = (select course_code from catalogue.courses where id = fx.id('c1')) where id = fx.id('c6');
select fx.rq('c1');
select fx.is('T17.13 a code on two courses holds the revision', fx.run()->'revisions'->>'acknowledged', '0');
select fx.is('T17.13 as ambiguous_code, parked', fx.held('c1'), 'ambiguous_code:code_on_more_than_one_course parked');
select fx.is('T17.13 a parked hold is not read again while nothing changed', (select (r->'revisions'->>'read_back') || ' ' || (r->'revisions'->>'parked') from (select fx.run() r) x), '0 1');
update catalogue.courses set course_code = fx.reg('c6') where id = fx.id('c6');
update catalogue.courses set updated_at = clock_timestamp() where id = fx.id('c1');
select fx.is('T17.14 once its course changed it is read again and closed', (select (r->'revisions'->>'acknowledged') || ' ' || (r->'revisions'->>'still_pending') from (select fx.run() r) x), '1 0');
select fx.is('T17.14 with no hold left', fx.held('c1'), 'none');

-- s2190 (COORD-S1 releases 215 §5 and 218 §3): the read-back checks the headline the consumers' rule picks. A course with no provider current
-- tuition whose consumers show its registered tuition (matched on amount, currency and basis) is held as registered_fee_only, and one with active
-- fee rows and no headline on either consumer as no_headline_served; both are parked, never headline_fee_not_showing. A registered tuition a
-- consumer shows differently stays not_showing.
select fx.fee_course('p4', 'c7'), fx.fee_course('p4', 'c8');
insert into catalogue.course_fees (course_id, audience, fee_type, amount, currency_code, basis, status, source_fee_key)
values (fx.id('c7'), 'international', 'tuition', 0, 'AUD', 'registered_total_course', 'active', 'fixture:c7:tuition'),
       (fx.id('c8'), 'international', 'tuition', 52000, 'AUD', 'registered_total_course', 'active', 'fixture:c8:tuition');
update search.course_documents set regulatory_tuition_amount = 0, regulatory_tuition_currency = 'AUD' where course_id = fx.id('c7');
update search.course_documents set regulatory_tuition_amount = 52000, regulatory_tuition_currency = 'AUD' where course_id = fx.id('c8');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'publish.revision_close_batch', 'fixture', 'number', '2')
  on conflict (toolset_key, key) do update set value = excluded.value;
select fx.rq('c7'), fx.rq('c8');
select fx.is('T17.15 active fees that no consumer shows a headline for, and a registered tuition both consumers show, close nothing', fx.run()->'revisions'->>'acknowledged', '0');
select fx.is('T17.15 each parked under its own class', fx.held('c7') || ' ; ' || fx.held('c8'),
  'no_headline_served:active_fees_but_no_headline_served parked ; registered_fee_only:consumers_show_the_registered_tuition_only parked');
select fx.is('T17.15 a parked hold is not read again while nothing changed', (select r->'revisions'->>'read_back' from (select fx.run() r) x), '0');
update search.course_documents set regulatory_tuition_amount = 53000 where course_id = fx.id('c8');
update catalogue.courses set updated_at = clock_timestamp() where id = fx.id('c8');
select fx.is('T17.16 a registered tuition a consumer shows with another amount closes nothing once read again', fx.run()->'revisions'->>'acknowledged', '0');
select fx.is('T17.16 it is not_showing, not parked', fx.held('c8'), 'not_showing:headline_fee_not_showing');

-- s2196 (COORD-S1 releases 235 §1 (d) and 237 §2; S3-Build QA HOLD on #2571, 26 Dec 10:18:52): a registered tuition that one consumer shows with
-- another amount, currency or basis, or leaves out, is not_showing on headline_fee_not_showing: not parked, and its revision is not acknowledged.
-- Stand-in: the read-back's payload pair (security.c23_course_payloads_v1) is main's own function, wrapped so that one field of one side can be set,
-- because both consumers read the same document here and only a stand-in can make them differ; everything else is main's own.
alter function security.c23_course_payloads_v1(text) rename to c23_course_payloads_main;
create table fx.one_side (code text, side text, field text, val jsonb);
create function security.c23_course_payloads_v1(p_code text) returns jsonb language plpgsql as $$
declare v jsonb := security.c23_course_payloads_main(p_code); o record;
begin
  for o in select * from fx.one_side where code = p_code loop v := jsonb_set(v, array[o.side, 'item', 'tuition', o.field], o.val); end loop;
  return v;
end $$;
-- the course's registered tuition shown again by both, then (side, field) set to val on one consumer only; the course changed, so its hold is read again
create function fx.one_sided(k text, s text, f text, val jsonb) returns text language plpgsql as $$
declare r jsonb;
begin
  delete from fx.one_side;
  update search.course_documents set regulatory_tuition_amount = 52000 where course_id = fx.id(k);
  if s is not null then insert into fx.one_side select c.course_code, s, f, val from catalogue.courses c where c.id = fx.id(k); end if;
  update catalogue.courses set updated_at = clock_timestamp() where id = fx.id(k);
  r := fx.run();  -- its own statement, so the hold it records is read after it
  return (r->'revisions'->>'acknowledged') || ' ' || fx.held(k);
end $$;
select fx.is('T17.16 one-sided control: both consumers show the registered tuition again, so it is parked as registered_fee_only',
  fx.one_sided('c8', null, null, null), '0 registered_fee_only:consumers_show_the_registered_tuition_only parked');
select fx.is('T17.16 one-sided: the Website alone shows another amount', fx.one_sided('c8', 'w', 'amount', '53000'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: Zoho alone shows another amount', fx.one_sided('c8', 'z', 'amount', '53000'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: the Website alone shows another currency', fx.one_sided('c8', 'w', 'currency', '"USD"'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: Zoho alone shows another currency', fx.one_sided('c8', 'z', 'currency', '"USD"'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: Zoho alone leaves the currency out', fx.one_sided('c8', 'z', 'currency', 'null'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: the Website alone shows another basis', fx.one_sided('c8', 'w', 'basis', '"annual"'), '0 not_showing:headline_fee_not_showing');
select fx.is('T17.16 one-sided: Zoho alone shows another basis', fx.one_sided('c8', 'z', 'basis', '"annual"'), '0 not_showing:headline_fee_not_showing');
