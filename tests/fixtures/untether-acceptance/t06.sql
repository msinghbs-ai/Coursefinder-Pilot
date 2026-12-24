-- T06 (application and event dates): a page prints two genuine starts, an application closing date and an event date. The reader (t06.mjs) reads all four
-- dates, and marks the last two as held for what they are. Only the genuine starts, the extra term included, may become starts.
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;  -- stand-in: the consumer read-back is not part of this case
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'typed.evidence_roles', 'fixture', 'list', '["page"]');
insert into pipeline.reader_build_confirmations (build, reason, confirmed_by) values ('aaaaaaaaaaaa', 'fixture', 'fixture');

-- the page as university p writes it: the reader's output, with this copy's own pins
create function fx.t06(p text, j text, k text) returns void language plpgsql as $$
declare v jsonb := (select r from fx.reading); o jsonb;
begin
  perform fx.provider(p), fx.job(p, j), fx.course(p, k, 'Fixture award in dates');
  update pipeline.uni_adapter_mapping_versions set mapping = v->'mapping' where provider_id = fx.id(p);
  update catalogue.courses set course_code = fx.reg(k) where id = fx.id(k);
  o := (v->'output') || jsonb_build_object('ok', true, 'cricos', fx.reg(k), 'typed_candidates', (
    select jsonb_agg(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(t, '{evidence,source_sha256}', to_jsonb(fx.sha('pg-' || k))),
             '{mapping,digest}', (select to_jsonb(encode(sha256(convert_to(mapping::text, 'UTF8')), 'hex')) from pipeline.uni_adapter_mapping_versions where provider_id = fx.id(p))),
             '{identity,provider_id}', to_jsonb(fx.id(p))), '{identity,course_id}', to_jsonb(fx.id(k))), '{evidence,evidence_id}', to_jsonb(fx.id('pg-' || k))),
             '{mapping,id}', to_jsonb(fx.id(p))), '{evidence,url}', to_jsonb('https://' || p || '.example.test/courses/' || k)) order by n)
      from jsonb_array_elements(v->'typed') with ordinality x(t, n)));
  perform fx.page('pg-' || k, fx.id(k), 'https://' || p || '.example.test/courses/' || k, v->>'text', j, o);
  update pipeline.reader_job_results set reader_build = 'aaaaaaaaaaaa' where evidence_id = fx.id('pg-' || k);
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id) values (fx.id(k), fx.id(p), 'https://' || p || '.example.test/courses/' || k, 'bound', fx.id('pg-' || k));
  update pipeline.reader_job_manifests set requested_fields = jsonb_build_array(jsonb_build_object('job_id', fx.id(j), 'evidence_id', fx.id('pg-' || k), 'variant', null, 'provider_id', fx.id(p),
    'course_id', fx.id(k), 'target_year', fx.yr()::text, 'fields', '["intakes"]'::jsonb)) where job_id = fx.id(j);
end $$;
create function fx.starts(k text) returns text language sql stable as $$ select split_part(fx.kept(k), ' ', 1) $$;
create function fx.genuine() returns text language sql stable as $$ select fx.d(3, 1) || ',' || fx.d(7, 5) $$;
create function fx.all_four() returns text language sql stable as $$ select fx.d(1, 21) || ',' || fx.d(1, 28) || ',' || fx.genuine() $$;
create function fx.typed_on(p text) returns void language sql as $$
  insert into pipeline.typed_admission_switches (provider_id, field, switched_on, reason, set_by) values (fx.id(p), 'intakes', true, 'fixture', 'fixture') $$;
create function fx.admit(j text) returns text language sql as $$ select (security.reader_job_admit_intakes_v1(fx.id(j))->'counts')::text $$;

-- Admit now, with the typed check live for the university's start dates
select fx.t06('p1', 'j1', 'c1'), fx.typed_on('p1');
-- the event date is also the approved calendar's start of a term: coinciding proves nothing
insert into pipeline.calendar_qualify_decisions (proposal_id, provider_id, fact_source_id, rule, verdict, reason, actor, settings_fp, edition_year, quotes)
values (fx.id('cal'), fx.id('p1'), fx.id('src'), 'fixture', 'approved', 'fixture', 'fixture', 'fx', fx.yr(), jsonb_build_array(jsonb_build_object('period', 'Term One', 'date', fx.d(1, 28), 'quote', 'Term One ' || fx.say(fx.d(1, 28)))));
select fx.is('T06.1 Admit now, check live: two dates are admitted', fx.admit('j1'), '{"admitted": 2}');
select fx.is('T06.1 the genuine starts, the extra term included', fx.starts('c1'), fx.genuine());
select fx.is('T06.2 the application and event dates are held as no start, also where the calendar has a term that day',
  (select string_agg(h->>'value' || ' ' || (h->'reasons' ? 'date_role_not_commencement'), ', ' order by h->>'value') from pipeline.typed_field_outcomes o, jsonb_array_elements(o.held) h), fx.d(1, 21) || ' true, ' || fx.d(1, 28) || ' true');
select fx.is('T06.3 a second run changes nothing', fx.admit('j1'), '{"unchanged": 2}');

-- GAP on main, put to S1-Build and COORD-S1: the check is a switch for each university, and without it all four dates are written
select fx.t06('p2', 'j2', 'c2');
select fx.is('T06.4 GAP: Admit now, check off: four dates are admitted', fx.admit('j2'), '{"admitted": 4}');
select fx.is('T06.4 GAP: the closing date and the event date among them', fx.starts('c2'), fx.all_four());

-- D74, with the check live
select fx.t06('p3', 'j3', 'c3'), fx.typed_on('p3');
\if :typed
  select fx.is('T06.5 D74, check live: two dates are written', (fx.write('p3', 'j3'))->>'written', '2');
  select fx.is('T06.5 the genuine starts, the extra term included', fx.starts('c3'), fx.genuine());
  select fx.is('T06.5 the other two are held with their own reason', (select count(*)::text from pipeline.d74_row_dispositions where course_id = fx.id('c3') and reason = 'TYPED_RECORD_HELD'), '2');
  select fx.t06('p4', 'j4', 'c4');
  select fx.is('T06.6 D74, check off: as today', (fx.write('p4', 'j4'))->>'written', '4');
\else
  -- GAP on main, reported to S1-Build: D74 never asks the check (proposed-sql/t06-d74-honours-typed-switch.sql)
  select fx.is('T06.5 GAP: D74, check live: four dates are written', (fx.write('p3', 'j3'))->>'written', '4');
  select fx.is('T06.5 GAP: the closing date and the event date among them', fx.starts('c3'), fx.all_four());
\endif
