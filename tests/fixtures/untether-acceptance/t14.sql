-- T14 (a date withdrawn because it is only for an offshore partner): the course page prints two sessions for everyone and a third start for one partner campus
-- abroad. The third was once read without its campus, written for the whole course, and withdrawn. It must not come back for the whole course; the two
-- sessions stay. On top of fee.sql. Stand-ins as in t09.sql: the start date proof selection and the consumer read-back.
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;
create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
create trigger course_intake_same_month_guard before insert or update on catalogue.course_intakes for each row execute function security.course_intake_same_month_guard();
insert into search.enrichment_gates (projection_code, domain_code, gate_status, approval_ref) values ('courses', 'course_intake', 'approved', 'fixture');

create function fx.start(period text, day date, campus text default '', q text default null) returns jsonb language sql stable as $$
  select jsonb_build_object('kind', 'dated', 'period', period, 'date', day, 'year', fx.yr(), 'campus', campus, 'quote', coalesce(q, period || ': ' || fx.say(day))) $$;
-- job j reads copy c of course k's page: two sessions, and the starts given
create function fx.reads(p text, j text, k text, c text, more jsonb) returns void language plpgsql as $$
declare rows jsonb := jsonb_build_array(fx.start('Session 1', fx.d(3, 1)), fx.start('Session 2', fx.d(7, 12))) || more;
begin
  perform fx.job(p, j), fx.page(c, fx.id(k), 'https://' || p || '.example.test/courses/' || k, (select string_agg(r->>'quote', E'\n') from jsonb_array_elements(rows) r), j,
    jsonb_build_object('cricos', fx.reg(k), 'cricos_codes', jsonb_build_array(fx.reg(k)), 'international_view', true, 'intake_status', 'read', 'intakes', rows));
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id) values (fx.id(k), fx.id(p), 'https://' || p || '.example.test/courses/' || k, 'bound', fx.id(c))
    on conflict (course_id) do update set evidence_id = excluded.evidence_id;
end $$;
create function fx.d74(p text, j text) returns text language sql as $$ select security.d74_intake_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40)->>'written' $$;
create function fx.now(j text) returns text language sql as $$ select security.reader_job_admit_intakes_v1(fx.id(j))->>'counts' $$;
-- the live starts of a course as month-day, with the campus where one is stored
create function fx.starts(k text) returns text language sql stable as $$
  select coalesce(string_agg(to_char(i.start_date, 'MM-DD') || coalesce(' ' || c.name, ''), ', ' order by i.start_date, c.name), 'none') from catalogue.course_intakes i left join catalogue.campuses c on c.id = i.campus_id
   where i.course_id = fx.id(k) and i.status = 'active' $$;
create function fx.withdraw(k text, day date) returns text language sql as $$
  select coalesce(security.value_withdraw_v1('catalogue.course_intakes', array[(select id from catalogue.course_intakes where course_id = fx.id(k) and start_date = day and status = 'active')], 'printed for a partner campus only', 'fixture')#>>'{rows,0,why}', 'withdrawn') $$;
create function fx.campus(p text, k text, name text) returns void language sql as $$
  insert into catalogue.campuses (id, stable_key, provider_id, name, country_id) values (fx.id(p || name), 'fx-' || p || name, fx.id(p), name, fx.id('country')) $$;

select fx.fee_provider('p1'), fx.fee_course('p1', 'c1');
insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) values ('courses', 'course_intake', fx.id('src-p1'), 'approved', 'fixture');
-- the first reading lost the campus of the third start
select fx.reads('p1', 'j1', 'c1', 'c1-a', jsonb_build_array(fx.start('August', fx.d(8, 30))));
select fx.d74('p1', 'j1');
select fx.is('T14.1 read without its campus, the third start was written for the whole course', fx.starts('c1'), '03-01, 07-12, 08-30');
select fx.is('T14.1 it is withdrawn', fx.withdraw('c1', fx.d(8, 30)), 'withdrawn');
select fx.is('T14.1 the two sessions stay', fx.starts('c1'), '03-01, 07-12');
select fx.d74('p1', 'j1');
select fx.is('T14.2 D74 reads the same copy again: it does not come back', fx.starts('c1'), '03-01, 07-12');
\if :scoped
  select fx.is('T14.3 Admit now reads it again: it does not come back either', fx.now('j1'), '{"unchanged": 2, "held:withdrawn_from_this_copy": 1}');
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t14-admit-now-campus-and-withdrawn-dates.sql)
  select fx.is('T14.3 GAP: Admit now writes it again from the copy it was withdrawn from', fx.now('j1'), '{"admitted": 1, "unchanged": 2}');
  select fx.is('T14.3 GAP: for the whole course', fx.starts('c1'), '03-01, 07-12, 08-30');
  select fx.withdraw('c1', fx.d(8, 30));
\endif
select fx.is('T14.3 the two sessions stay', fx.starts('c1'), '03-01, 07-12');

-- a newer copy, read well: the third start names a partner campus the university's list does not have
select fx.reads('p1', 'j2', 'c1', 'c1-b', jsonb_build_array(fx.start('August', fx.d(8, 30), 'Partner Abroad')));
select fx.is('T14.4 D74 cannot place the campus: nothing new', fx.d74('p1', 'j2'), '0');
select fx.is('T14.4 with its own reason', (select string_agg(distinct d.reason, ', ') from pipeline.d74_row_dispositions d where d.evidence_id = fx.id('c1-b') and d.proposed_value->>'start_date' = fx.d(8, 30)::text), 'CAMPUS_UNPROVED');
\if :scoped
  select fx.is('T14.5 nor can Admit now', fx.now('j2'), '{"unchanged": 2, "held:campus_unproved": 1}');
\else
  -- GAP on main: a campus it cannot place is dropped, and the date is offered for the whole course; only the withdrawn row with the same key stops it here
  select fx.fee_course('p1', 'c2'), fx.reads('p1', 'j3', 'c2', 'c2-a', jsonb_build_array(fx.start('August', fx.d(8, 30), 'Partner Abroad')));
  select fx.is('T14.5 GAP: on a course with no such history Admit now writes the partner''s date', fx.now('j3'), '{"admitted": 3}');
  select fx.is('T14.5 GAP: for the whole course', fx.starts('c2'), '03-01, 07-12, 08-30');
\endif
select fx.is('T14.5 the two sessions stay', fx.starts('c1'), '03-01, 07-12');

-- a campus the list does have, printed by its short name
select fx.campus('p1', 'c3', 'Fixture University - North Campus'), fx.campus('p1', 'c3', 'Fixture University - South Campus');
select fx.fee_course('p1', 'c3'), fx.reads('p1', 'j4', 'c3', 'c3-a', jsonb_build_array(fx.start('September', fx.d(9, 20), 'North Campus')));
select fx.d74('p1', 'j4');
select fx.is('T14.6 D74 keeps the date with its campus', fx.starts('c3'), '03-01, 07-12, 09-20 Fixture University - North Campus');
select fx.fee_course('p1', 'c4'), fx.reads('p1', 'j5', 'c4', 'c4-a', jsonb_build_array(fx.start('September', fx.d(9, 20), 'North Campus')));
select fx.now('j5');
\if :scoped
  select fx.is('T14.6 so does Admit now', fx.starts('c4'), '03-01, 07-12, 09-20 Fixture University - North Campus');
\else
  select fx.is('T14.6 GAP: Admit now loses the campus', fx.starts('c4'), '03-01, 07-12, 09-20');
\endif

-- a later page prints the withdrawn date as a session for everyone: a new copy may prove it
select fx.reads('p1', 'j6', 'c1', 'c1-c', jsonb_build_array(fx.start('Session 3', fx.d(8, 30))));
\if :scoped
  select fx.is('T14.7 a new copy that prints it for everyone brings it back', fx.now('j6'), '{"admitted": 1, "unchanged": 2}');
  select fx.is('T14.7 beside the two sessions', fx.starts('c1'), '03-01, 07-12, 08-30');
\else
  -- GAP on main, follows from T14.3: the wrong row Admit now wrote and lost holds the key, so its own later, proper reading is refused, with no specific reason
  select fx.is('T14.7 GAP: a new copy cannot bring it back once Admit now''s own row was withdrawn', fx.now('j6'), '{"unchanged": 2, "held:refused_by_lock_fence_or_existing": 1}');
  select fx.is('T14.7 the two sessions stay', fx.starts('c1'), '03-01, 07-12');
\endif

-- the same for a fee: withdrawn because the page's amount was misread, then the very same copy is read again
create function fx.fee_out(k text) returns text language sql as $$
  select coalesce(security.value_withdraw_v1('catalogue.course_fees', array[(select id from catalogue.course_fees where course_id = fx.id(k) and status = 'active')], 'the page was misread', 'fixture')#>>'{rows,0,why}', 'withdrawn') $$;
create function fx.fee_reads(j text, k text, c text) returns void language plpgsql as $$
begin
  perform fx.job('p1', j), fx.fee_page('p1', j, k, c, 'International tuition ' || fx.yr() || ': A$41,000 per year', '41000');
  update pipeline.reader_job_results set output = jsonb_set(output, '{fee}', output->'fee' || jsonb_build_object('amount', 41000, 'year', fx.yr())) || '{"fee_status": "read"}'
   where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
select fx.fee_course('p1', 'f1'), fx.fee_course('p1', 'f2'), fx.fee_reads('n1', 'f1', 'f1-a'), fx.fee_reads('n2', 'f2', 'f2-a');
select security.reader_job_admit_fees_v1(fx.id('n1')), fx.fee_write('p1', 'n2');
select fx.is('T14.8 a fee is withdrawn, after Admit now and after D74', fx.fee_out('f1') || ' ' || fx.fee_out('f2'), 'withdrawn withdrawn');
select security.reader_job_admit_fees_v1(fx.id('n1')), fx.fee_write('p1', 'n2');
\if :scoped
  select fx.is('T14.8 the same copy read again does not bring it back, by either writer', fx.fee_kept('f1') || ' ' || fx.fee_kept('f2'), 'no-fee no-fee');
\else
  -- GAP on main
  select fx.is('T14.8 GAP: Admit now brings it back from the same copy; D74, asked again, does not', fx.fee_kept('f1') || ' ' || fx.fee_kept('f2'), '0 AUD 41000 annual international no-fee');
\endif
select fx.fee_reads('n3', 'f1', 'f1-b');
select security.reader_job_admit_fees_v1(fx.id('n3'));
select fx.is('T14.8 a new copy that prints it does', fx.fee_kept('f1'), '0 AUD 41000 annual international');
