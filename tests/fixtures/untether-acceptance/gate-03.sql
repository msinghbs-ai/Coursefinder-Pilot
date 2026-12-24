-- GATE-03 (source join): a course page's term joined to the university's central dates, on the two live joins:
--   the approved calendar  security.d74_intake_proofs_v1 (start dates; Rule B)
--   the central dates page security.d74_deadline_central_proofs_v1 (closing dates)
select fx.provider('p1'), fx.job('p1', 'j1');
select fx.course('p1', 'same', 'Fixture award in joining'), fx.course('p1', 'edition', 'Fixture award in editions'), fx.course('p1', 'closing', 'Fixture award in closings'),
  fx.course('p1', 'stream', 'Fixture award in joining (Evening Stream)'), fx.course('p1', 'home', 'Fixture award in home views'),
  fx.course('p1', 'other', 'Fixture award in other levels', 'other_level'), fx.course('p1', 'paused', 'Fixture award in pauses', lifecycle => 'suspended');

create function fx.body(k text, term text, start date) returns text language sql stable as $$
  select concat_ws(E'\n', 'Key dates', 'Terms on offer', term || ': ' || fx.say(start), 'Offering code', upper(k), 'End of key dates') $$;
create function fx.fact(k text, term text, start date) returns jsonb language sql stable as $$
  select jsonb_build_object('cricos', fx.reg(k), 'international_view', true, 'intakes', jsonb_build_array(
    jsonb_build_object('kind', 'period', 'period', term, 'date', start, 'year', extract(year from start)::int, 'campus', '', 'quote', term || ': ' || fx.say(start)))) $$;
select fx.page('pg-' || k, fx.id(k), 'https://p1.example.test/courses/' || k || case when k = 'home' then '?view=home' else '' end,
               fx.body(k, t, d), 'j1', fx.fact(k, t, d))
  from (values ('same', 'Term One', fx.d(3, 1)), ('closing', 'Term Two', fx.d(7, 1)), ('stream', 'Term One', fx.d(3, 1)), ('home', 'Term One', fx.d(3, 1)),
               ('other', 'Term One', fx.d(3, 1)), ('paused', 'Term One', fx.d(3, 1))) v(k, t, d);
-- the domestic view of the course is its stored official address too, so only the audience is wrong
update catalogue.course_links set url = url || '?view=home' where course_id = fx.id('home');
-- edition only: the page names the edition year and gives no start; and a start of the year before under the edition's heading
select fx.page('pg-edition', fx.id('edition'), 'https://p1.example.test/courses/edition', 'Course guide ' || fx.yr() || E'\nTerm One: ' || fx.say((fx.d(3, 1) - interval '1 year')::date), 'j1',
  jsonb_build_object('cricos', fx.reg('edition'), 'international_view', true, 'intakes', jsonb_build_array(
    jsonb_build_object('kind', 'dated', 'period', 'Course guide', 'year', fx.yr(), 'campus', '', 'quote', 'Course guide ' || fx.yr()),
    jsonb_build_object('kind', 'dated', 'period', 'Term One', 'date', (fx.d(3, 1) - interval '1 year')::date, 'year', fx.yr() - 1, 'campus', '',
                       'quote', 'Term One: ' || fx.say((fx.d(3, 1) - interval '1 year')::date)))));

create function fx.start_reason(k text, n int default 1) returns text language sql stable as $$
  select coalesce((select reason from security.d74_intake_proofs_v1(fx.id('p1'), fx.id('j1'), fx.yr()) where evidence_id = fx.id('pg-' || k) and row_number = n), 'NO_ROW') $$;
create function fx.close_reason(k text) returns text language sql stable as $$
  select coalesce((select reason from security.d74_deadline_central_proofs_v1(fx.id('p1'), fx.id('j1'), fx.yr()) where evidence_id = fx.id('pg-' || k)), 'NO_ROW') $$;

-- A. start dates: the page names the term, the approved calendar gives its date
select fx.rule('p1', 'intakes', 'calendar_sources', '["approved_decision"]');
insert into pipeline.calendar_qualify_decisions (proposal_id, provider_id, fact_source_id, rule, verdict, reason, actor, settings_fp, edition_year, quotes)
values (fx.id('cal'), fx.id('p1'), fx.id('src'), 'fixture', 'held', 'awaiting_review', 'fixture', 'fx', fx.yr(),
  jsonb_build_array(jsonb_build_object('period', 'Term One', 'date', fx.d(3, 1), 'quote', 'Term One starts ' || fx.say(fx.d(3, 1)))));
select fx.is('GATE-03.1 start: same offering is held before the calendar is approved', fx.start_reason('same'), 'RULE_B_APPROVED_CALENDAR_REQUIRED');
update pipeline.calendar_qualify_decisions set verdict = 'approved', approved_at = now();
select fx.is('GATE-03.2 start: same offering passes after approval', fx.start_reason('same'), 'ROW_VERIFIED');
select fx.is('GATE-03.3 start: edition year with no start fails', fx.start_reason('edition', 1), 'TARGET_YEAR_UNPROVED');
select fx.is('GATE-03.3 start: a start of another year under the edition heading fails', fx.start_reason('edition', 2), 'TARGET_YEAR_UNPROVED');
select fx.is('GATE-03.4 start: domestic view fails', fx.start_reason('home'), 'DOMESTIC_VIEW_SELECTED');
select fx.is('GATE-03.5 start: a term the calendar does not date fails', fx.start_reason('closing'), 'RULE_B_NO_MATCHING_START');

-- suspended: refused while suspended, and the same page passes once the course is active, so the suspension is the only cause. Today the reason
-- names the missing binding, not the suspension; proposed-sql/gate-03-inactive-course-reason.sql holds the specific reason for S1-Build.
select fx.is('GATE-03.6 start: suspended fails', fx.start_reason('paused'), :'suspended_start');
update catalogue.courses set lifecycle_status = 'active' where id = fx.id('paused');
select fx.is('GATE-03.6 start: control, the same page passes when the course is active', fx.start_reason('paused'), 'ROW_VERIFIED');
update catalogue.courses set lifecycle_status = 'suspended' where id = fx.id('paused');

-- B. closing dates: the course section proves the term and start, the central page gives the closing date for that term and start
insert into catalogue.course_intakes (id, course_id, intake_year, intake_label, start_date)
select fx.id('in-' || k), fx.id(k), fx.yr(), t, d from (values ('same', 'Term One', fx.d(3, 1)), ('closing', 'Term Two', fx.d(7, 1)), ('stream', 'Term One', fx.d(3, 1)),
  ('home', 'Term One', fx.d(3, 1)), ('other', 'Term One', fx.d(3, 1)), ('paused', 'Term One', fx.d(3, 1))) v(k, t, d);
select fx.page('central', fx.id('p1'), 'https://p1.example.test/dates', concat_ws(E'\n', 'Term One ' || fx.yr(), fx.say(fx.d(2, 1)) || ' | Applications close', fx.say(fx.d(3, 1)) || ' | Term starts',
  'Term Two ' || fx.yr(), fx.say(fx.d(6, 1)) || ' | Applications close', 'All applicants', 'Term One 15 January of that year', 'End of applicants', '# Starts ' || fx.yr(), 'Term One ' || fx.say(fx.d(3, 1))));
select fx.rule('p1', 'intakes', 'central_term_pages', '["/dates$"]'), fx.rule('p1', 'intakes', 'course_section_layout',
  '["open=Key dates", "close=End of key dates", "identity=Offering code", "table=Terms on offer", "separator=:", "row_order=term_date", "term=Term One", "term=Term Two"]');
select fx.is('GATE-03.7 closing: nothing is joined before the central layout is active', fx.close_reason('same'), 'NO_ROW');
select fx.rule('p1', 'intakes', 'central_term_layout', '["block_heading={term} {year}", "line_order=date_label", "separator=|", "deadline_label=Applications close", "start_label=Term starts",
  "term=Term One", "term=Term Two", "exclude_title=evening stream"]');
select fx.is('GATE-03.8 closing: same offering passes once the layout is active', fx.close_reason('same'), 'ROW_VERIFIED');
select fx.is('GATE-03.8 closing: the date is the central page''s own, quoted from both pages',
  (select deadline || ' ' || (quote like '%Term One: ' || fx.say(fx.d(3, 1)) || '%' and quote like '%' || fx.say(fx.d(2, 1)) || ' | Applications close%' and quote like '%[central ' || fx.id('central') || ' ' || fx.sha('central') || ']%')
     from security.d74_deadline_central_proofs_v1(fx.id('p1'), fx.id('j1'), fx.yr()) where evidence_id = fx.id('pg-same')), fx.d(2, 1) || ' true');
select fx.is('GATE-03.9 closing: a central term with a closing date and no start fails', fx.close_reason('closing'), 'CENTRAL_TERM_MISMATCH');
select fx.is('GATE-03.10 closing: wrong stream by title fails', fx.close_reason('stream'), 'CENTRAL_ALTERNATE_DATES');
select fx.is('GATE-03.11 closing: domestic view fails', fx.close_reason('home'), 'DOMESTIC_VIEW_SELECTED');
select fx.rule('p1', 'intakes', 'central_term_layout', '["audience_line=All applicants", "start_heading=# Starts {year}", "stop=End of applicants", "relative_term=Term One", "relative_offset=of that year|0",
  "term=Term One", "include_level=fixture_level"]');
select fx.is('GATE-03.12 closing: a level the layout names passes on relative dates', fx.close_reason('same'), 'ROW_VERIFIED');
select fx.is('GATE-03.12 closing: a level it does not name fails', fx.close_reason('other'), 'CENTRAL_LEVEL_NOT_CONFIGURED');


-- suspended: the closing join starts from active courses, so a suspended course gives no row; its healthy sibling still passes beside it
select fx.is('GATE-03.13 closing: suspended gives no row', fx.close_reason('paused'), 'NO_ROW');
select fx.is('GATE-03.13 closing: its healthy sibling still passes', fx.close_reason('same'), 'ROW_VERIFIED');
update catalogue.courses set lifecycle_status = 'active' where id = fx.id('paused');
select fx.is('GATE-03.13 closing: control, the same page passes when the course is active', fx.close_reason('paused'), 'ROW_VERIFIED');
