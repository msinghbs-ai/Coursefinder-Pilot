-- T08 (entry policy for two home countries): one university publishes a minimum for students from India (IN) and another for Nepal (NP), each on its own
-- scale. A student is told only their own country's row, for the right level and audience; where the page prints no minimum, none is made up.
select fx.fee_provider('p1'), fx.entry_course('p1', 'ba', 'bachelor'), fx.entry_course('p1', 'ma', 'masters');
select fx.entry_read('p1', 'a', 'Country table');
select fx.entry_row('a', 'in-ba', 'IN', 'bachelor', 'Board certificate A', '65%', 65, 'percentage', 'Board certificate A: overall 65% in best four subjects'),
  fx.entry_row('a', 'np-ba', 'NP', 'bachelor', 'Board certificate B', '2.8', 2.8, 'gpa', 'Board certificate B: grade point average 2.8'),
  fx.entry_row('a', 'np-ma', 'NP', 'masters', 'Four year degree', '60%', 60, 'percentage', 'Four year degree from a recognised university'),
  fx.entry_row('a', 'in-ma', 'IN', 'masters', 'Three year degree', '55%', 55, 'percentage', 'Three year degree with 155% workload'),
  fx.entry_row('a', 'in-low', 'IN', 'masters', 'Other degree', '58%', 58, 'percentage', 'Other degree with 58% overall', 0.6);
select fx.is('T08.1 before the decision nothing is told', fx.web('ba', 'IN') || ' / ' || fx.web('ba', 'NP'), 'contact_provider / contact_provider');
select fx.is('T08.2 the machine admits the two proved rows', fx.entry_admit('a'), 'admitted 2');
select fx.is('T08.2 a minimum the quote does not print, or a reading not sure enough, is left out',
  (select string_agg(k || ' ' || fx.entry_status(k), ', ') from unnest(array['in-ba', 'np-ba', 'np-ma', 'in-ma', 'in-low']) k), 'in-ba active, np-ba active, np-ma inactive, in-ma inactive, in-low inactive');
select fx.is('T08.2 with the reason for each', (select (checks->'held_back_by_rule')::text from pipeline.aer_matrix_machine_admissions where outcome = 'admitted'), '{"low_confidence": 1, "minimum_not_in_quote": 2}');
select fx.is('T08.3 a student from India: the Indian qualification on its own scale', fx.web('ba', 'IN'), 'minimum_published: Board certificate A 65% percentage');
select fx.is('T08.3 a student from Nepal: the Nepalese one', fx.web('ba', 'NP'), 'minimum_published: Board certificate B 2.8 gpa');
select fx.is('T08.3 Zoho answers the same for both', fx.crm('ba', 'IN') || ' / ' || fx.crm('ba', 'NP'), fx.web('ba', 'IN') || ' / ' || fx.web('ba', 'NP'));
select fx.is('T08.4 a third country gets neither', fx.web('ba', 'BT') || ' / ' || fx.crm('ba', 'BT'), 'contact_provider / contact_provider');
select fx.is('T08.5 another level gets no borrowed minimum', fx.web('ma', 'IN') || ' / ' || fx.web('ma', 'NP'), 'contact_provider / contact_provider');
select fx.fee_provider('p2'), fx.entry_course('p2', 'other', 'bachelor');
select fx.is('T08.5 nor does another university', fx.web('other', 'IN') || ' / ' || fx.web('other', 'NP'), 'contact_provider / contact_provider');

-- audience: a minimum for home students in Australia is never told to a student from abroad, whichever country the row names
select fx.fee_provider('p3'), fx.entry_course('p3', 'dom', 'bachelor'), fx.entry_read('p3', 'd', 'Country table');
select fx.entry_row('d', 'dom-in', 'IN', 'bachelor', 'Board certificate A', '50%', 50, 'percentage', 'Domestic applicants: Board certificate A 50%', 0.95, 'domestic');
select fx.is('T08.6 the row is admitted as a domestic one', fx.entry_admit('d') || ' ' || (select audience from catalogue.provider_entry_matrix where id = fx.id('dom-in')), 'admitted 1 domestic');
select fx.is('T08.6 a student from India is not told it', fx.web('dom', 'IN'), 'contact_provider');

-- a course's own requirement for one country goes before the university's table there, and nowhere else
insert into catalogue.course_entry_requirements (course_id, kind, audience, country_id, description, min_grade, quote, source_url, evidence_id, status)
values (fx.id('ba'), 'override', 'international', fx.id('home'), 'Course rule', '72%', 'Applicants from the first home country need 72%', 'https://p1.example.test/courses/ba', fx.id('t-a'), 'active');
select fx.is('T08.7 the course''s own rule, for India only', fx.web('ba', 'IN') || ' / ' || fx.web('ba', 'NP'), 'minimum_published: Course rule 72% / minimum_published: Board certificate B 2.8 gpa');

-- the page asks for a qualification and prints no number
select fx.fee_provider('p4'), fx.entry_course('p4', 'open', 'bachelor'), fx.entry_read('p4', 'o', 'Country table');
select fx.entry_row('o', 'np-open', 'NP', 'bachelor', 'Board certificate B', null, null, null, 'Successful completion of Board certificate B');
select fx.is('T08.8 it is admitted with no number', fx.entry_admit('o') || ' ' || coalesce((select min_value::text from catalogue.provider_entry_matrix where id = fx.id('np-open')), 'no-number'), 'admitted 1 no-number');
select fx.is('T08.8 told as decided case by case', fx.web('open', 'NP') || ' / ' || fx.crm('open', 'NP'), 'case_by_case: Board certificate B / case_by_case: Board certificate B');

-- a table that prints the university's own rank beside the grade point average, and the reading took the rank
select fx.fee_provider('p5'), fx.entry_course('p5', 'rank', 'bachelor'), fx.entry_read('p5', 'k', 'Country table');
select fx.entry_row('k', 'np-rank', 'NP', 'bachelor', 'Board certificate B', '65', 65, 'gpa', 'Board certificate B with an average as indicated | 65 | 3.1'),
  fx.entry_row('k', 'in-fine', 'IN', 'bachelor', 'Board certificate A', '65%', 65, 'percentage', 'Board certificate A | 65%');
\if :possible
  select fx.is('T08.9 the highest values are registered empty', (select value::text from pipeline.platform_toolset_settings where key = 'entry.scale_max'), '[]');
  select fx.is('T08.9 while they are empty nothing is left out', (security.aer_matrix_machine_exclusions_v1(fx.id('r-k'))->'by_rule')::text, '{}');
  update pipeline.platform_toolset_settings set value = '["gpa=20", "percentage=100"]' where key = 'entry.scale_max';
  select fx.is('T08.9 the impossible average is left out, its sibling is admitted', fx.entry_admit('k'), 'admitted 1');
  select fx.is('T08.9 with its reason', (select (checks->'held_back_by_rule')::text from pipeline.aer_matrix_machine_admissions where provider_id = fx.id('p5')), '{"scale_out_of_range": 1}');
  select fx.is('T08.9 nothing is made up in its place', fx.web('rank', 'NP') || ' / ' || fx.web('rank', 'IN'), 'contact_provider / minimum_published: Board certificate A 65% percentage');
\else
  -- GAP on main, reported to S1-Build and COORD-S1 (proposed-sql/t08-entry-minimum-possible-on-its-scale.sql)
  select fx.is('T08.9 GAP: an impossible average is admitted', fx.entry_admit('k'), 'admitted 2');
  select fx.is('T08.9 GAP: and told to the student', fx.web('rank', 'NP') || ' / ' || fx.crm('rank', 'NP'), 'minimum_published: Board certificate B 65 gpa / minimum_published: Board certificate B 65 gpa');
\endif
