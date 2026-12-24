-- GATE-04 (isolation) on the gap controller: security.gap_controller_tick_v2 with its real decisions, read contracts, receipts and settling.
-- Stand-ins: the read submission (makes the job and manifest the live route makes, or refuses a university named in fx.refused), the university lists
-- (none checked), and the flag and re-capture routes, which no step here should reach.
create table fx.refused (provider_id uuid);
create table fx.submitted (n serial, provider_id uuid, job_id uuid, ids uuid[]);
create function public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_ids uuid[], p_x jsonb, p_mapping jsonb, p_year integer, p_reason text) returns jsonb language plpgsql as $$
declare j uuid := gen_random_uuid(); v record;
begin
  if exists (select from fx.refused r where r.provider_id = p_provider) then raise exception 'planned refusal: malformed settings'; end if;
  select s.active_version ver, m.mapping into v from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on (m.provider_id, m.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider order by s.module limit 1;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, p_route, 'fx-reader', 'fx', cardinality(p_ids), 'running', 'fixture', p_reason);
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, fee_year, mappings, items, items_count, settings_json_sha256)
  values (j, p_route, '{}', 'fx-reader', p_year, jsonb_build_array(jsonb_build_object('provider_id', p_provider, 'mapping_version', v.ver, 'mapping_sha256', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'))),
    (select jsonb_agg(jsonb_build_object('evidence_id', x)) from unnest(p_ids) x), cardinality(p_ids), 'fx');
  insert into fx.submitted (provider_id, job_id, ids) values (p_provider, j, p_ids);
  return jsonb_build_object('jobs', jsonb_build_array(j));
end $$;
create function security.gap_provider_lists_v1(uuid, integer) returns jsonb language sql as $$ select '{}'::jsonb $$;
create function security.declared_view_capture_due_v1(uuid, text, integer) returns boolean language sql as 'select false';

insert into pipeline.closure_fields (field, attribute, label, d74_field) values ('intakes', 'intakes', 'Start dates', 'intakes'), ('english', 'english', 'English', 'english');
insert into pipeline.field_absence_classes (code, label, meaning, reeval_trigger) values ('evidence_pending', 'fixture', 'fixture', 'none'), ('not_on_this_page', 'fixture', 'fixture', 'page_change');
insert into pipeline.field_source_order (field, rank, source) values ('*', 1, 'stored_page');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'cycle.intended_reader_build', 'fixture', 'text', '"aaaaaaaaaaaa"'),
  ('pipeline', 'd74.intake_reporting_year_ahead', 'fixture', 'number', '2');
insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, items_done, state, requested_by, reason, reader_build)
values (fx.id('any earlier job'), 'fields_v1', 'fx-reader', 'fx', 1, 1, 'done', 'fixture', 'fixture', 'aaaaaaaaaaaa');

-- a course with a stored page and no value for either field
create function fx.gap(p text, k text) returns void language plpgsql as $$
begin
  perform fx.course(p, k, 'Fixture award ' || k), fx.page('pg-' || k, fx.id(k), 'https://' || p || '.example.test/courses/' || k, 'Nothing is stated here');
  update catalogue.courses set open_to_international = true where id = fx.id(k);
  update catalogue.course_links set evidence_id = fx.id('pg-' || k) where course_id = fx.id(k);
  insert into pipeline.course_completeness (course_id, provider_id, attributes, admitted, accounted, completeness, accounted_pct, missing) values (fx.id(k), fx.id(p), 2, 0, 0, 0, 0, '{intakes,english}');
end $$;
-- job j answers for a page: read on the intended build, nothing found
create function fx.answer(j uuid, k text, version text default 'fx-reader') returns void language sql as $$
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, reader_build)
  select fx.id('pg-' || k), 'fields_v1', version, j, 'ok', '{"intake_status": "no_match", "fee_status": "no_match"}', fx.sha('pg-' || k), 'aaaaaaaaaaaa';
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (j, fx.id('pg-' || k), 'fields_v1', version, 'new', 'ok', true) $$;
create function fx.job_of(k text) returns uuid language sql stable as $$ select job_id from pipeline.gap_read_receipts where evidence_id = fx.id('pg-' || k) order by created_at, contract_key limit 1 $$;
create function fx.receipts(k text) returns text language sql stable as $$
  select string_agg(distinct state || coalesce(' ' || nullif(split_part(reason, ':', 1), ''), ''), ', ') from pipeline.gap_read_receipts where evidence_id = fx.id('pg-' || k) $$;
create function fx.tick() returns jsonb language sql as $$ select security.gap_controller_tick_v2(p_seconds => 30) $$;
-- everything the controller decided or planned, without its clocks
create function fx.picture() returns text language sql stable as $$
  select md5(concat((select string_agg(concat_ws('|', course_id, attribute, action, outcome_class, reason, fingerprint, executed, decided_at), E'\n' order by course_id, attribute) from pipeline.gap_controller_state),
    (select string_agg(concat_ws('|', contract_key, state, token, job_id, attempts, reason, updated_at), E'\n' order by contract_key) from pipeline.gap_read_receipts),
    (select string_agg(concat_ws('|', contract_key, course_id, attribute, outcome, updated_at), E'\n' order by contract_key, course_id, attribute) from pipeline.gap_read_targets),
    (select string_agg(concat_ws('|', course_id, field, absence_class, classified_at), E'\n' order by course_id, field) from pipeline.course_field_absence), (select count(*) from fx.submitted))) $$;

select fx.provider('p1'), fx.provider('p2'), fx.provider('p3');
select fx.gap('p1', 'c1'), fx.gap('p1', 'c2'), fx.gap('p2', 'c3'), fx.gap('p3', 'c4');
insert into fx.refused values (fx.id('p2'));

-- a refused university does not hold up the others; one read serves both fields of a page
select fx.is('GATE-04.1 the run plans one read for each page', fx.tick()#>>'{progress,contracts_charged}', '4');
select fx.is('GATE-04.1 the refused university waits, the others are sent', (select string_agg(k || ' ' || fx.receipts(k), ', ' order by k) from unnest(array['c1', 'c2', 'c3', 'c4']) k),
  'c1 attached, c2 attached, c3 failed_backoff SUBMIT_REFUSED, c4 attached');
select fx.is('GATE-04.1 both fields wait on the same read', (select count(*) || ' of ' || count(distinct contract_key) from pipeline.gap_read_targets where course_id = fx.id('c1')), '2 of 2');

-- unchanged replay
create table fx.pic as select 1 n, fx.picture() p;
select fx.is('GATE-04.2 the same run again considers nothing', fx.tick()->>'considered', '0');
select fx.is('GATE-04.2 and writes nothing', (select (p = fx.picture())::text from fx.pic where n = 1), 'true');
-- the same after the daily re-check is due: looked at, nothing decided or sent again
update pipeline.gap_controller_state set checked_at = now() - interval '2 days' where executed->>'receipt_state' = 'attached';
insert into fx.pic select 2, fx.picture();
select fx.is('GATE-04.2 a due re-check sends nothing', (select t->>'considered' || ' looked at, ' || (t->>'skipped_unchanged') || ' unchanged, ' || jsonb_array_length(t->'submissions') || ' sent' from (select fx.tick() t offset 0) x), '6 looked at, 6 unchanged, 0 sent');
select fx.is('GATE-04.2 and writes nothing', (select (p = fx.picture())::text from fx.pic where n = 2), 'true');

-- lock: another run, then one receipt held by another session
select fx.other_do('begin');
select fx.other('select pg_advisory_xact_lock(hashtext(''gap-controller-tick''))::text');
select fx.is('GATE-04.3 a second run steps aside', fx.tick()->>'busy', 'true');
select fx.other_do('commit');
select fx.answer(fx.job_of('c1'), 'c1'), fx.answer(fx.job_of('c4'), 'c4');
select fx.other_do('begin');
select fx.other(format('select max(state) from (select state from pipeline.gap_read_receipts where evidence_id = %L for update) x', fx.id('pg-c1')));
select fx.is('GATE-04.4 with one page''s receipts locked, its sibling settles', security.gap_read_settle_v1()->>'done', '2');
select fx.is('GATE-04.4 the locked page waits, unharmed', fx.receipts('c1') || ' / ' || fx.receipts('c4'), 'attached / done');
select fx.other_do('commit');
select fx.is('GATE-04.4 and settles once the lock is gone', security.gap_read_settle_v1()->>'done', '2');

-- stale callbacks: an answer from a job that is not the receipt's own, then an answer for a page that has changed since
select fx.gap('p1', 'c5'), fx.gap('p1', 'c6');
select fx.is('GATE-04.5 two more pages are sent', fx.tick()#>>'{progress,contracts_charged}', '2');
insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (fx.id('stale job'), 'fields_v1', 'fx-old', 'fx', 1, 'done', 'fixture', 'fixture');
select fx.answer(fx.id('stale job'), 'c2', 'fx-old');
select fx.answer(fx.job_of('c5'), 'c5'), fx.answer(fx.job_of('c6'), 'c6');
update pipeline.evidence_artifacts set content_hash = fx.sha('new copy') where id = fx.id('pg-c5');
select fx.is('GATE-04.6 only the healthy sibling is counted', (select concat_ws(' ', 'done', s->>'done', 'superseded', s->>'superseded', 'waiting', s->>'waiting', 'errors', s->>'errors') from (select security.gap_read_settle_v1() s offset 0) x), 'done 2 superseded 2 waiting 2 errors 0');
select fx.is('GATE-04.6 another job''s answer does not settle this read', fx.receipts('c2'), 'attached');
select fx.is('GATE-04.6 an answer on an older copy is set aside', fx.receipts('c5'), 'superseded INPUT_CHANGED_IN_FLIGHT');
select fx.is('GATE-04.6 the sibling''s answer is kept', fx.receipts('c6'), 'done');
select fx.answer(fx.job_of('c2'), 'c2', 'fx-reader-2');
select fx.tick();
select fx.is('GATE-04.6 only the changed page is read again', (select ids::text from fx.submitted order by n desc limit 1), '{' || fx.id('pg-c5') || '}');

-- a changed active rule: only the pairs that read it are decided again
select fx.answer((select job_id from fx.submitted order by n desc limit 1), 'c5', 'fx-reader-3');
update pipeline.reader_job_results set evidence_sha256 = fx.sha('new copy') where evidence_id = fx.id('pg-c5') and reader_version = 'fx-reader-3';
select fx.tick();
select fx.tick();
update pipeline.gap_controller_state set checked_at = now() - interval '2 days', decided_at = now() - interval '2 days' where provider_id <> fx.id('p2');
select fx.rule('p1', 'english', 'fixture_rule', '["fixture"]');
select fx.is('GATE-04.7 a changed rule: every pair is looked at, the unaffected ones stay as they were',
  (select t->>'considered' || ' looked at, ' || (t->>'skipped_unchanged') || ' unchanged' from (select fx.tick() t offset 0) x), '10 looked at, 6 unchanged');
select fx.is('GATE-04.7 only that university''s pairs of that field are decided again', (select string_agg(distinct case provider_id when fx.id('p1') then 'p1' else 'other' end || ' ' || attribute, ', ')
  from pipeline.gap_controller_state where decided_at > now() - interval '1 day' and provider_id <> fx.id('p2')), 'p1 english');

-- a malformed child: the read record of one page names a version that is no number, met when its university's settings change
update pipeline.reader_job_manifests set mappings = jsonb_set(mappings, '{0,mapping_version}', '"not a number"') where job_id = fx.job_of('c4');
update pipeline.uni_adapter_mapping_versions set mapping = '{"intakes": {"layout": "new"}}' where provider_id = fx.id('p3');
update pipeline.gap_controller_state set checked_at = now() - interval '2 days' where provider_id = fx.id('p3');
select fx.gap('p1', 'c7');
create function fx.try_tick() returns text language plpgsql as $$
declare t jsonb; begin t := fx.tick(); return concat_ws(' ', 'errors', t#>>'{actions,error}', 'planned', t#>>'{progress,contracts_charged}'); exception when others then return 'the run failed'; end $$;
\if :isolated
  select fx.is('GATE-04.8 the malformed pairs stay on their own, the new page is sent', fx.try_tick(), 'errors 2 planned 1');
  select fx.is('GATE-04.8 the sibling is on its way', fx.receipts('c7'), 'attached');
  select fx.is('GATE-04.8 the run names what failed', (select count(*) || ' ' || bool_and(x->>'course_id' = fx.id('c4')::text) from
    (select progress from pipeline.gap_controller_runs order by id desc limit 1) r, jsonb_array_elements(r.progress->'pair_errors') x), '2 true');
\else
  -- GAP on main, reported to S1-Build: one malformed pair undoes the whole run, and the next run too (proposed-sql/gate-04-controller-pair-isolation.sql)
  select fx.is('GATE-04.8 GAP: one malformed pair fails the whole run', fx.try_tick(), 'the run failed');
  select fx.is('GATE-04.8 GAP: the sibling at another university is not sent', fx.receipts('c7'), null);
  select fx.is('GATE-04.8 GAP: the next run fails the same way', fx.try_tick(), 'the run failed');
\endif
select fx.is('GATE-04.8 the malformed page keeps the answer it had', fx.receipts('c4'), 'done');
