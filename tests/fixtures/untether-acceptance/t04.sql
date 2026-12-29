-- T04 (multiple international views): of the stored views of a course, only the one with the matching university, course, campus, audience, edition and
-- pinned copy is used. Every view here prints the same start wording, so nothing but the view decides.
select fx.provider('p1'), fx.job('p1', 'j1'), fx.provider('p2');
-- this university shows its international view with a query on the course address
update pipeline.uni_adapter_mapping_versions set mapping = '{"page_view": {"type": "query", "query": "for=overseas"}}' where provider_id = fx.id('p1');
insert into catalogue.campuses (id, stable_key, provider_id, name, country_id) values (fx.id('north'), 'fx-north', fx.id('p1'), 'North', fx.id('country')), (fx.id('south'), 'fx-south', fx.id('p1'), 'South', fx.id('country')),
  (fx.id('east'), 'fx-east', fx.id('p2'), 'East', fx.id('country'));
select fx.course('p1', 'c1', 'Fixture award in views'), fx.course('p1', 'c2', 'Fixture award beside it');

create function fx.view(k text, code text, url text, start date, campus text, international boolean default true) returns uuid language sql as $$
  select fx.page(k, fx.id('c1'), url, 'Starts ' || fx.say(start) || coalesce(' at ' || campus, ''), 'j1', jsonb_build_object('cricos', fx.reg(code), 'international_view', international, 'intakes',
    jsonb_build_array(jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', start, 'year', extract(year from start)::int, 'campus', coalesce(campus, ''), 'quote', 'Starts ' || fx.say(start))))) $$;
select fx.view('right', 'c1', 'https://p1.example.test/courses/c1?for=overseas', fx.d(3, 1), 'North'),
  fx.view('home', 'c1', 'https://p1.example.test/courses/c1?view=home', fx.d(3, 2), 'North'),
  fx.view('unmarked', 'c1', 'https://p1.example.test/courses/c1', fx.d(3, 3), 'North', false),
  fx.view('other-course', 'c2', 'https://p1.example.test/courses/c1?for=overseas&c=2', fx.d(3, 4), 'North'),
  fx.view('other-address', 'c1', 'https://p1.example.test/archive/c1?for=overseas', fx.d(3, 5), 'North'),
  fx.view('other-university', 'c1', 'https://p2.example.test/courses/c1?for=overseas', fx.d(3, 6), 'North'),
  fx.view('other-campus', 'c1', 'https://p1.example.test/courses/c1?for=overseas#east', fx.d(3, 7), 'East'),
  fx.view('last-edition', 'c1', 'https://p1.example.test/courses/c1?for=overseas#last', (fx.d(3, 8) - interval '1 year')::date, 'North'),
  fx.view('replaced-copy', 'c1', 'https://p1.example.test/courses/c1?for=overseas#old', fx.d(3, 9), 'North');
update pipeline.evidence_artifacts set content_hash = fx.sha('a later copy') where id = fx.id('replaced-copy');

create function fx.reason(k text) returns text language sql stable as $$
  select coalesce((select reason from security.d74_intake_proofs_v1(fx.id('p1'), fx.id('j1'), fx.yr()) where evidence_id = fx.id(k)), 'NO_ROW') $$;
select fx.is('T04.1 the matching view is proved', fx.reason('right'), 'ROW_VERIFIED');
select fx.is('T04.2 university: another university''s address is not read', fx.reason('other-university'), 'NO_ROW');
select fx.is('T04.3 course: a view that prints another course''s code is not bound', fx.reason('other-course'), 'OFFICIAL_COURSE_BINDING_MISSING');
select fx.is('T04.3 course: nor is an address that is not the course''s own', fx.reason('other-address'), 'OFFICIAL_COURSE_BINDING_MISSING');
select fx.is('T04.4 campus: a campus the university does not have is refused', fx.reason('other-campus'), 'CAMPUS_UNPROVED');
select fx.is('T04.5 audience: the domestic view is refused', fx.reason('home'), 'DOMESTIC_VIEW_SELECTED');
select fx.is('T04.5 audience: so is a view not marked international', fx.reason('unmarked'), 'INTERNATIONAL_VIEW_UNPROVED');
select fx.is('T04.6 edition: last year''s view is refused', fx.reason('last-edition'), 'TARGET_YEAR_UNPROVED');
select fx.is('T04.7 pinned copy: a copy replaced since it was read is refused', fx.reason('replaced-copy'), 'RETAINED_HASH_MISMATCH');

select fx.is('T04.8 one start is written from nine views', (fx.write('p1', 'j1'))->>'written', '1');
select fx.is('T04.8 with the matching view''s date, campus and copy', (select concat_ws(' ', start_date, campus_id = fx.id('north'), evidence_id = fx.id('right')) from catalogue.course_intakes where status = 'active'), fx.d(3, 1) || ' t t');
select fx.is('T04.8 and its receipt names that copy', (select concat_ws(' ', detail#>>'{evidence,id}' = fx.id('right')::text, detail#>>'{evidence,sha256}' = fx.sha('right')) from pipeline.admin_control_events), 't t');
select fx.is('T04.8 the course beside it gets nothing', fx.kept('c2'), 'no-start receipts 0 downstream 0');

-- several starts in one month: kept when one page prints them as different periods, which real pages do
select fx.provider('p3'), fx.job('p3', 'j3'), fx.job('p3', 'j4'), fx.job('p3', 'j5');
update pipeline.uni_adapter_mapping_versions set mapping = '{"page_view": {"type": "query", "query": "for=overseas"}}' where provider_id = fx.id('p3');
create function fx.read(k text, period text, start date) returns jsonb language sql stable as $$
  select jsonb_build_object('kind', 'dated', 'period', period, 'date', start, 'year', fx.yr(), 'campus', '', 'quote', period || ' ' || fx.say(start)) $$;
create function fx.copy(e text, k text, tail text, j text, body text, rows jsonb) returns uuid language sql as $$
  select fx.page(e, fx.id(k), 'https://p3.example.test/courses/' || k || tail, body, j, jsonb_build_object('cricos', fx.reg(k), 'international_view', true, 'intakes', rows)) $$;
select fx.course('p3', 'c3', 'Fixture award with two periods'), fx.course('p3', 'c4', 'Fixture award with two views'), fx.course('p3', 'c5', 'Fixture award with two views at once');
select fx.copy('c3-a', 'c3', '', 'j3', 'Period A ' || fx.say(fx.d(8, 14)) || E'\nPeriod B ' || fx.say(fx.d(8, 21)), jsonb_build_array(fx.read('c3', 'Period A', fx.d(8, 14)), fx.read('c3', 'Period B', fx.d(8, 21))));
select fx.is('T04.9 one page, two periods in one month: both are kept', (fx.write('p3', 'j3'))->>'written' || '', '2');

-- two matching views that disagree on the same period, read one after the other: the live start stays and a person decides (s2180)
create function fx.waiting(k text) returns text language sql stable as $$
  select count(*)::text from pipeline.layer4_review_items l where l.entity_id = fx.id(k) and l.field_code = 'intakes' and l.status = 'pending' $$;
select fx.copy('c4-a', 'c4', '', 'j4', 'Period A ' || fx.say(fx.d(8, 14)), jsonb_build_array(fx.read('c4', 'Period A', fx.d(8, 14))));
select fx.write('p3', 'j4');
select fx.copy('c4-b', 'c4', '?for=overseas', 'j5', 'Period A ' || fx.say(fx.d(8, 21)), jsonb_build_array(fx.read('c4', 'Period A', fx.d(8, 21))));
select fx.write('p3', 'j5');
select fx.is('T04.10 a second view with another date for the same period: the live start stays', split_part(fx.kept('c4'), ' ', 1), fx.d(8, 14)::text);
select fx.is('T04.10 and the second view waits for a person', fx.last('c4') || ' ' || fx.waiting('c4'), 'INTAKE_VIEWS_DISAGREE 1');
select fx.write('p3', 'j4');
select fx.write('p3', 'j5');
select fx.is('T04.10 repeating both runs changes nothing and asks once', fx.kept('c4') || ' ' || fx.waiting('c4'), fx.d(8, 14) || ' receipts 1 downstream 4 1');
-- read in one run, neither view is preferred: neither date is written and one item names both copies (s2180)
select fx.job('p3', 'j6');
select fx.copy('c5-a', 'c5', '', 'j6', 'Period A ' || fx.say(fx.d(8, 14)), jsonb_build_array(fx.read('c5', 'Period A', fx.d(8, 14))));
select fx.copy('c5-b', 'c5', '?for=overseas', 'j6', 'Period A ' || fx.say(fx.d(8, 21)), jsonb_build_array(fx.read('c5', 'Period A', fx.d(8, 21))));
select fx.write('p3', 'j6');
select fx.is('T04.11 two views read in one run: neither date is written', split_part(fx.kept('c5'), ' ', 1) || ' ' || fx.last('c5'), 'no-start INTAKE_VIEWS_DISAGREE');
select fx.is('T04.11 one item for a person, naming both copies', fx.waiting('c5') || ' ' || (select jsonb_array_length(l.layer2_state->'evidence_ids')::text from pipeline.layer4_review_items l where l.entity_id = fx.id('c5')), '1 2');
-- two views in one run, and one view's date was already withdrawn from that very copy: it is no view any more, so the other page's date is written (s2282)
select fx.course('p3', 'c6', 'Fixture award with a withdrawn view'), fx.job('p3', 'j7');
select fx.copy('c6-a', 'c6', '', 'j7', 'Period A ' || fx.say(fx.d(8, 14)), jsonb_build_array(fx.read('c6', 'Period A', fx.d(8, 14))));
select fx.copy('c6-b', 'c6', '?for=overseas', 'j7', 'Period A ' || fx.say(fx.d(8, 21)), jsonb_build_array(fx.read('c6', 'Period A', fx.d(8, 21))));
insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, status, evidence_id) values (fx.id('c6'), fx.yr(), 'Period A', fx.d(8, 14), 'withdrawn', fx.id('c6-a'));
select fx.write('p3', 'j7');
select fx.is('T04.12 the withdrawn view does not keep the other date out', split_part(fx.kept('c6'), ' ', 1) || ' ' || fx.waiting('c6'), fx.d(8, 21) || ' 0');
