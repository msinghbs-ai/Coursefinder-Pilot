-- GATE-01 (precedence) and GATE-05 (rollback) on the active mapping-version pointer of each field.
select fx.provider('p1');
delete from pipeline.uni_adapter_mapping_versions where provider_id = fx.id('p1');
insert into pipeline.uni_adapters (provider_id, reason) values (fx.id('p1'), 'fixture');
select fx.version('p1', 1, 'active', '{"layout": "one"}', '{"date_formats": ["FMDD FMMonth YYYY"]}');
select fx.version('p1', 2, 'qualified', '{"layout": "two"}', '{"date_formats": ["FMDD FMMonth YYYY"], "year_sources": ["quote"]}');
select fx.version('p1', 3, 'draft', '{"layout": "three"}', '{"date_formats": ["YYYY/MM/DD"]}');
select fx.version('p1', 4, 'qualified', '{"layout": "four"}', '{"date_formats": ["YYYY/MM/DD"]}', agree => 5);
select fx.job('p1', 'j1'), fx.job('p1', 'j2'), fx.job_version('j2', 'p1', 2);
select fx.dated('p1', 'j1', 'c1', fx.d(3, 1)), fx.dated('p1', 'j2', 'c2', fx.d(3, 1));
create function fx.formats() returns text language sql stable as $$ select security.reader_rule_v1(fx.id('p1'), 'intakes', 'date_formats')->>0 $$;

-- GATE-01: the active pointer decides, not the newest version
select fx.is('GATE-01.1 the active version is read, not the newer draft or qualified ones', fx.formats(), 'FMDD FMMonth YYYY');
select fx.is('GATE-01.2 a page read with the active version is written', (fx.write('p1', 'j1'))->>'written', '1');
select fx.is('GATE-01.3 a page read with a newer version that is not active is held', (fx.write('p1', 'j2'))->>'reason', 'MAPPING_VERSION_NOT_QUALIFIED');
select fx.is('GATE-01.3 and writes nothing', fx.kept('c2'), 'no-start receipts 0 downstream 0');
select fx.is('GATE-01.3 only that field is held: the other field''s settings are the same in both versions',
  security.d74_job_mapping_qualified_v1(fx.id('p1'), fx.id('j2'), 'intakes') || ' ' || security.d74_job_mapping_qualified_v1(fx.id('p1'), fx.id('j2'), 'fees'), 'false true');
select fx.is('GATE-01.4 a draft cannot be switched on', split_part(fx.switch('p1', 'intakes', 3)->>'refused', ':', 1), 'NOT_QUALIFIED');
select fx.is('GATE-01.4 nor a version that agrees too little', split_part(fx.switch('p1', 'intakes', 4)->>'refused', ':', 1), 'AGREEMENT_BELOW');
select fx.is('GATE-01.4 nor one that does not exist', fx.err('select fx.switch(''p1'', ''intakes'', 9)'), 'INVALID_INPUT');
select fx.is('GATE-01.4 nor an unknown field', fx.err('select fx.switch(''p1'', ''everything'', 2)'), 'INVALID_INPUT');
select fx.is('GATE-01.4 the refusals move no pointer', fx.pointer('p1', 'intakes') || ' ' || fx.pointer('p1', 'fees'), '1 1');

-- a version that tries to switch the protected checks off, made active directly: the checks do not read it
select fx.provider('p2'), fx.job('p2', 'j3');
select fx.dated('p2', 'j3', 'c3', fx.d(3, 1)), fx.dated('p2', 'j3', 'c4', fx.d(3, 1)), fx.dated('p2', 'j3', 'c5', fx.d(3, 1));
update pipeline.uni_adapter_mapping_versions set mapping = '{"skip_checks": true, "rules": {"intakes": {"check_hash": false, "check_binding": false, "check_quote": false, "protected_checks": "off"},
  "all": {"check_hash": false, "check_binding": false, "check_quote": false}}}' where provider_id = fx.id('p2');
update pipeline.evidence_artifacts set content_hash = fx.sha('changed since it was read') where id = fx.id('pg-c3');
delete from catalogue.course_links where course_id = fx.id('c4');
update pipeline.reader_job_results set output = jsonb_set(output, '{intakes,0,quote}', '"Starts some other day"') where evidence_id = fx.id('pg-c5') and route = 'fields_v1';
select fx.is('GATE-01.5 a version cannot switch off the stored copy, link or quote check',
  (select string_agg(reason, ', ' order by e.source_url) from security.d74_intake_proofs_v1(fx.id('p2'), fx.id('j3'), fx.yr()) r join pipeline.evidence_artifacts e on e.id = r.evidence_id),
  'RETAINED_HASH_MISMATCH, OFFICIAL_COURSE_BINDING_MISSING, QUOTE_NOT_ON_PAGE');

-- the roll-back as main has it, or fenced by the version it leaves (proposed-sql/gate-05-rollback-expected-version.sql)
\if :fenced
  create function fx.rollback() returns jsonb language sql as $$ select security.mapping_module_rollback_v2(fx.id('p1'), 'intakes', 2, 'fixture') $$;
\else
  create function fx.rollback() returns jsonb language sql as $$ select security.mapping_module_rollback_v1(fx.id('p1'), 'intakes', 'fixture') $$;
\endif
-- GATE-05: switch to version 2, write with it, then roll back
create table fx.before as select security.mapping_module_digest_v1(fx.id('p1'), 1, 'intakes') digest;
select fx.is('GATE-05.1 a qualified version is switched on', fx.switch('p1', 'intakes', 2)->>'activated', 'true');
select fx.is('GATE-05.1 for that field only', fx.pointer('p1', 'intakes') || ' ' || fx.pointer('p1', 'fees'), '2 1');
select fx.is('GATE-05.1 answer lost: the same switch again changes nothing', fx.switch('p1', 'intakes', 2)->>'refused', 'ALREADY_ACTIVE');
select fx.is('GATE-05.1 one switch is on record', (select count(*)::text from pipeline.mapping_module_activations), '1');
select fx.is('GATE-05.2 the page held before is now written', (fx.write('p1', 'j2'))->>'written', '1');
select set_config('fx.user', '', false);
select fx.is('GATE-05.3 only the Platform Admin rolls back', fx.err('select fx.rollback()'), 'Platform Admin role required');
select set_config('fx.user', fx.id('admin')::text, false);
select fx.is('GATE-05.4 the roll-back returns to the version before', fx.rollback()->>'to_version', '1');
select fx.is('GATE-05.4 with the same settings digest', (select (digest = security.mapping_module_digest_v1(fx.id('p1'), fx.pointer('p1', 'intakes')::int, 'intakes'))::text from fx.before), 'true');
select fx.is('GATE-05.4 and the other field untouched', fx.pointer('p1', 'fees'), '1');
select fx.is('GATE-05.5 what was written stays, with its receipts', fx.kept('c1') || ' / ' || fx.kept('c2'), fx.d(3, 1) || ' receipts 1 downstream 4 / ' || fx.d(3, 1) || ' receipts 1 downstream 4');
select fx.is('GATE-05.5 the switch and the roll-back are both on record', (select string_agg(action, ',' order by id) from pipeline.mapping_module_activations), 'activate,rollback');
select fx.is('GATE-05.5 and cannot be edited', fx.err('update pipeline.mapping_module_activations set reason = ''x'' returning reason'), 'IMMUTABLE');
select fx.is('GATE-05.6 the version rolled back from no longer writes', (fx.write('p1', 'j2'))->>'reason', 'MAPPING_VERSION_NOT_QUALIFIED');
select fx.is('GATE-05.6 a replay with the restored version writes nothing twice', (fx.write('p1', 'j1'))->>'written', '0');
-- the roll-back's answer is lost and the same call is sent again
\if :fenced
  select fx.is('GATE-05.7 the same roll-back sent again is refused', fx.rollback()->>'refused', 'ACTIVE_VERSION_CHANGED');
  select fx.is('GATE-05.7 and the restored version stays active', fx.pointer('p1', 'intakes'), '1');
\else
  -- GAP on main, reported to S1-Build: the repeat rolls back again and leaves the field with no version
  select fx.is('GATE-05.7 GAP: the same roll-back sent again goes past the restored version', fx.rollback()->>'to_version', null);
  select fx.is('GATE-05.7 GAP: the field is left with no active version', fx.pointer('p1', 'intakes'), 'none');
\endif
select fx.is('GATE-05.7 what was written still stays', fx.kept('c1') || ' / ' || fx.kept('c2'), fx.d(3, 1) || ' receipts 1 downstream 4 / ' || fx.d(3, 1) || ' receipts 1 downstream 4');
