-- T19 (nothing to say, said precisely): a course with no page, a page not read, a page whose fields the settings cannot find, a value with no year, an older
-- year only, and a page that simply does not state the field. Each keeps its own reason; no date, fee or entry minimum is made up. On top of fee.sql and entry.sql.
-- Stand-ins as in t09.sql and gate-04.sql: the start date proof selection and read-back; no university list is checked and no re-capture is due.
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;
create function security.declared_view_capture_due_v1(uuid, text, integer) returns boolean language sql as 'select false';
create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
insert into search.enrichment_gates (projection_code, domain_code, gate_status, approval_ref) values ('courses', 'course_intake', 'approved', 'fixture');
-- the fields, absence classes and reason actions as main holds them
insert into pipeline.closure_fields (field, attribute, label, d74_field, year_list) values ('fees', 'provider_tuition', 'Fee', 'fees', true), ('intakes', 'intakes', 'Start dates', 'intakes', true);
insert into pipeline.field_absence_classes (code, label, meaning, reeval_trigger, verified_negative) select c, 'fixture', 'fixture', 'none', c in ('not_on_this_page', 'not_published_for_year')
  from unnest(array['evidence_pending', 'not_on_this_page', 'not_published_for_year', 'identity_unresolved']) c;
insert into pipeline.gap_reason_actions (reason, action, absence_class, note) values ('FEE_YEAR_NOT_PUBLISHED', 'closed', 'not_published_for_year', 'fixture'), ('TARGET_YEAR_UNPROVED', 'queue_read', null, 'fixture'),
  ('REPORTING_YEAR_PAGE_UNPROVED', 'queue_read', null, 'fixture');
insert into pipeline.field_source_order (field, rank, source) values ('*', 1, 'stored_page');

-- course k's page c, stored; read by job j with the fields given
create function fx.stored(p text, k text, c text, body text, j text default null, reading jsonb default null) returns void language plpgsql as $$
begin
  perform fx.page(c, fx.id(k), 'https://' || p || '.example.test/courses/' || k, body, j, jsonb_build_object('cricos', fx.reg(k), 'cricos_codes', jsonb_build_array(fx.reg(k)), 'international_view', true) || reading);
  update catalogue.course_links set evidence_id = fx.id(c) where course_id = fx.id(k);
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id) values (fx.id(k), fx.id(p), 'https://' || p || '.example.test/courses/' || k, 'bound', fx.id(c))
    on conflict (course_id) do update set evidence_id = excluded.evidence_id;
end $$;
create function fx.why(k text, attribute text) returns text language sql as $$
  select concat_ws(' | ', d->>'action', d->>'class', d->>'reason') from security.gap_decide_v1(fx.id(k), attribute, fx.yr(), '{}') d $$;
create function fx.kept(k text) returns text language sql stable as $$
  select (select count(*) from catalogue.course_fees where course_id = fx.id(k)) || ' fees ' || (select count(*) from catalogue.course_intakes where course_id = fx.id(k)) || ' starts' $$;
create function fx.told_all(k text) returns text language sql as $$
  select concat_ws(' ', fx.price(w), jsonb_array_length(w #> '{item,intakes}'), 'starts', w #>> '{item,entry,resolution,outcome}') from (select public.website_v3_course(fx.reg(k), 'IN') w) x
  union select concat_ws(' ', fx.price(w), jsonb_array_length(w #> '{item,intakes}'), 'starts', w #>> '{item,entry,resolution,outcome}') from (select public.zoho_v3_course(fx.reg(k), 'IN') w) x $$;

select fx.fee_provider('p1'), fx.job('p1', 'j1');
insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref) values ('courses', 'course_intake', fx.id('src-p1'), 'approved', 'fixture');
update pipeline.reader_job_manifests set fee_year = fx.yr();
select fx.fee_course('p1', k) from unnest(array['nolink', 'nopage', 'unread', 'pattern', 'noyear', 'older', 'silent']) k;
update catalogue.course_links set status = 'inactive' where course_id = fx.id('nolink');
select fx.stored('p1', 'unread', 'c-unread', 'International tuition ' || fx.yr() || ': A$41,000 per year. Starts ' || fx.say(fx.d(3, 1)));
select fx.stored('p1', 'pattern', 'c-pattern', 'Fee table: see below', 'j1', '{"fee_status": "no_fee_pattern", "intake_status": "no_intake_pattern"}');
select fx.stored('p1', 'noyear', 'c-noyear', 'International tuition: A$41,000 per year. Starts 1 March', 'j1', jsonb_build_object('fee_status', 'read', 'intake_status', 'read', 'fee_period', 'year',
  'fee', jsonb_build_object('amount', 41000, 'period', 'year', 'year', null, 'quote', 'International tuition: A$41,000 per year'),
  'intakes', jsonb_build_array(jsonb_build_object('kind', 'month', 'period', 'Start', 'month', 3, 'date', null, 'year', null, 'campus', '', 'quote', 'Starts 1 March'))));
select fx.stored('p1', 'older', 'c-older', 'International tuition ' || fx.yr() - 1 || ': A$40,000 per year. Starts ' || fx.say((fx.d(3, 1) - interval '1 year')::date), 'j1', jsonb_build_object('fee_status', 'read', 'intake_status', 'read', 'fee_period', 'year',
  'fee', jsonb_build_object('amount', 40000, 'period', 'year', 'year', fx.yr() - 1, 'quote', 'International tuition ' || fx.yr() - 1 || ': A$40,000 per year'),
  'intakes', jsonb_build_array(jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', (fx.d(3, 1) - interval '1 year')::date, 'year', fx.yr() - 1, 'campus', '', 'quote', 'Starts ' || fx.say((fx.d(3, 1) - interval '1 year')::date)))));
select fx.stored('p1', 'silent', 'c-silent', 'Contact us for details', 'j1', '{"fee_status": "no_match", "intake_status": "no_match"}');

create table fx.answers as select security.reader_job_admit_fees_v1(fx.id('j1')) fees, security.reader_job_admit_intakes_v1(fx.id('j1')) starts, fx.fee_write('p1', 'j1') d74_fees, security.d74_intake_batch_v1(fx.id('p1'), fx.id('j1'), fx.yr(), 40) d74_starts;
select fx.is('T19.1 D74 writes nothing', (select concat_ws(' ', d74_fees->>'written', d74_starts->>'written') from fx.answers), '0 0');
select fx.is('T19.1 Admit now writes only what the older page prints, and holds the start with no year', (select concat_ws(' ', fees->>'counts', starts->>'counts') from fx.answers), '{"admitted": 1} {"admitted": 1, "held:no_date": 1}');
select fx.is('T19.2 no value is made up for the other six', (select string_agg(distinct fx.kept(k), ', ') from unnest(array['nolink', 'nopage', 'unread', 'pattern', 'noyear', 'silent']) k), '0 fees 0 starts');
select fx.is('T19.2 and neither consumer tells one', (select string_agg(distinct x, ', ') from unnest(array['nolink', 'nopage', 'unread', 'pattern', 'noyear', 'silent']) k, fx.told_all(k) x), 'no-fee 0 starts contact_provider');
select fx.is('T19.3 the older fee keeps its own year', fx.website('older') || ' / ' || fx.zoho('older'), '-1 AUD 40000 annual / -1 AUD 40000 annual');
select fx.is('T19.3 and the older start its own date', (select string_agg(start_date::text, ', ') from catalogue.course_intakes where course_id = fx.id('older')), (fx.d(3, 1) - interval '1 year')::date::text);
-- each course's own reason for the case year
select fx.is('T19.4 no page is bound', fx.why('nolink', a), 'refind_page | identity_unresolved | No own course page is bound: course-scoped re-find') from unnest(array['provider_tuition', 'intakes']) a;
select fx.is('T19.4 a page with no stored copy', fx.why('nopage', a), 'capture_needed | evidence_pending | Own page bound but no stored copy') from unnest(array['provider_tuition', 'intakes']) a;
select fx.is('T19.4 a stored copy not read', fx.why('unread', a), 'queue_read | evidence_pending | Own page stored, not read on the intended build and mapping for ' || fx.yr()) from unnest(array['provider_tuition', 'intakes']) a;
select fx.is('T19.5 the settings cannot find the field', fx.why('pattern', 'provider_tuition') || ' / ' || fx.why('pattern', 'intakes'), 'rule_needed | evidence_pending | The university''s settings have no working pattern for the field (no_fee_pattern)'
  || ' / rule_needed | evidence_pending | The university''s settings have no working pattern for the field (no_intake_pattern)');
select fx.is('T19.6 the page does not state it', fx.why('silent', a), 'closed | not_on_this_page | Read on the intended build: the page does not state it') from unnest(array['provider_tuition', 'intakes']) a;
select fx.is('T19.7 only an older year''s fee is printed', fx.why('older', 'provider_tuition'), 'closed | not_published_for_year | D74: FEE_YEAR_NOT_PUBLISHED');
\if :classed
  select fx.is('T19.7 a value with no year closes with a class too', fx.why('noyear', a), 'closed | not_published_for_year | D74: TARGET_YEAR_UNPROVED') from unnest(array['provider_tuition', 'intakes']) a;
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t19-unproved-year-keeps-a-class.sql)
  select fx.is('T19.7 GAP: a value with no year closes with no class, so no absence is recorded', fx.why('noyear', a), 'closed | D74: TARGET_YEAR_UNPROVED') from unnest(array['provider_tuition', 'intakes']) a;
\endif
select fx.is('T19.7 the reasons are all different', (select count(distinct fx.why(k, 'provider_tuition'))::text from unnest(array['nolink', 'nopage', 'unread', 'pattern', 'noyear', 'older', 'silent']) k), '7');

-- entry: a qualification with no printed minimum, and a country the page does not name
select fx.fee_provider('p2'), fx.entry_course('p2', 'open', 'bachelor'), fx.entry_read('p2', 'o', 'Country table');
select fx.entry_row('o', 'np-open', 'NP', 'bachelor', 'Board certificate B', null, null, null, 'Successful completion of Board certificate B');
select fx.entry_admit('o');
select fx.is('T19.8 no minimum printed, and no row at all, are told apart', fx.web('open', 'NP') || ' / ' || fx.web('open', 'IN'), 'case_by_case: Board certificate B / contact_provider');
select fx.is('T19.8 the same on Zoho', fx.crm('open', 'NP') || ' / ' || fx.crm('open', 'IN'), 'case_by_case: Board certificate B / contact_provider');
