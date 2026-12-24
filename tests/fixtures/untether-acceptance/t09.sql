-- T09 (fees on settings version 1, start dates on version 2): one page prints a fee and a start date. Each field may be written only from a reading made
-- with its own active settings; a missing pointer, reading record or stored copy stops that field and authorises nothing else.
-- On top of fee.sql. Stand-ins: the start date proof selection (as in writer.sql) and the start date writer's consumer read-back.
create function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql as $$ select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year) $$;
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;
create trigger manual_lock_guard before insert or delete or update on catalogue.course_intakes for each row execute function security.manual_fact_guard();
create trigger mdg_write_fence before insert or delete or update on catalogue.course_intakes for each row execute function security.mdg_write_fence_trg_v1();
create trigger course_intake_same_month_guard before insert or update on catalogue.course_intakes for each row execute function security.course_intake_same_month_guard();

-- a university with two versions whose fee and start date settings both differ: fees use version f, start dates version i (null: no pointer)
create function fx.split(p text, f int, i int) returns void language plpgsql as $$
begin
  perform fx.fee_provider(p);
  delete from pipeline.mapping_module_state where provider_id = fx.id(p);
  delete from pipeline.uni_adapter_mapping_versions where provider_id = fx.id(p);
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason) values
    (fx.id(p), 1, '{"fee": {"layout": "one"}, "intakes": {"layout": "one"}, "rules": {"fees": {"basis_patterns": ["per[[:space:]]+year"]}, "intakes": {"date_formats": ["YYYY/MM/DD"]}}}', 'active', 'fixture'),
    (fx.id(p), 2, '{"fee": {"layout": "two"}, "intakes": {"layout": "two"}, "rules": {"fees": {"basis_patterns": ["per[[:space:]]+decade"]}, "intakes": {"date_formats": ["FMDD FMMonth YYYY"]}}}', 'qualified', 'fixture');
  insert into pipeline.mapping_module_state (provider_id, module, active_version) select fx.id(p), m, v from (values ('fees', f), ('intakes', i)) x(m, v) where v is not null;
end $$;
-- course k and one stored copy of its page, printing a fee and a start date
create function fx.both(p text, k text) returns void language plpgsql as $$
declare q text := 'International tuition ' || fx.yr() || ': A$43,210 per year'; s text := 'Starts ' || fx.say(fx.d(3, 1));
begin
  perform fx.fee_course(p, k);
  perform fx.fee_page(p, 'read-' || k, k, 'pg-' || k, q, '43210', 'year', fx.yr(), q || ' ' || s);
  update pipeline.reader_job_results set output = output || jsonb_build_object('intake_status', 'read', 'intakes', jsonb_build_array(jsonb_build_object('kind', 'dated', 'period', 'Start', 'date', fx.d(3, 1), 'year', fx.yr(),
    'campus', '', 'quote', s))) where evidence_id = fx.id('pg-' || k) and route = 'fields_v1';
end $$;
-- a finished job of university p that read copy k with version v (null: the job records no version)
create function fx.read_with(p text, j text, k text, v int) returns void language plpgsql as $$
begin
  perform fx.job(p, j);
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('provider_id', fx.id(p), 'mapping_version', v))) where job_id = fx.id(j);
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (fx.id(j), fx.id('pg-' || k), 'fields_v1', 'fx-reader', 'reused', 'ok', true);
end $$;
-- what each D74 writer did with a job: written, or the reason it stopped
create function fx.fees(p text, j text) returns text language sql as $$ select coalesce(r->>'reason', r->>'written') from security.d74_fee_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40) r $$;
create function fx.dates(p text, j text) returns text language sql as $$ select coalesce(r->>'reason', r->>'written') from security.d74_intake_batch_v1(fx.id(p), fx.id(j), fx.yr(), 40) r $$;
create function fx.live(k text) returns text language sql stable as $$
  select fx.fee_kept(k) || ' + ' || coalesce((select string_agg(start_date::text, ',') from catalogue.course_intakes where course_id = fx.id(k) and status = 'active'), 'no-start') $$;

select fx.split('p1', 1, 2), fx.both('p1', 'c1');
select fx.read_with('p1', 'v1', 'c1', 1), fx.read_with('p1', 'v2', 'c1', 2);
select fx.is('T09.1 each field reads the rules of its own version', (security.reader_rule_v1(fx.id('p1'), 'fees', 'basis_patterns')->>0) || ' | ' || (security.reader_rule_v1(fx.id('p1'), 'intakes', 'date_formats')->>0),
  'per[[:space:]]+year | FMDD FMMonth YYYY');
select fx.is('T09.2 read with version 2: the fee is held', fx.fees('p1', 'v2'), 'MAPPING_VERSION_NOT_QUALIFIED');
select fx.is('T09.2 read with version 1: the start date is held', fx.dates('p1', 'v1'), 'MAPPING_VERSION_NOT_QUALIFIED');
select fx.is('T09.2 nothing was written', fx.live('c1'), 'no-fee + no-start');
select fx.is('T09.3 read with version 1: the fee is written', fx.fees('p1', 'v1'), '1');
select fx.is('T09.3 and only the fee', fx.live('c1'), '0 AUD 43210 annual international + no-start');
select fx.is('T09.3 read with version 2: the start date is written', fx.dates('p1', 'v2'), '1');
select fx.is('T09.3 both are live, each from its own version', fx.live('c1'), '0 AUD 43210 annual international + ' || fx.d(3, 1));

-- no pointer for one field: that field is held, the other goes on; the newest version is never used instead
select fx.split('p2', null, 2), fx.both('p2', 'c2'), fx.read_with('p2', 'w1', 'c2', 1), fx.read_with('p2', 'w2', 'c2', 2);
select fx.is('T09.4 no active version for fees: held with either reading', fx.fees('p2', 'w1') || ' ' || fx.fees('p2', 'w2'), 'MAPPING_VERSION_NOT_QUALIFIED MAPPING_VERSION_NOT_QUALIFIED');
select fx.is('T09.4 the start date goes on', fx.dates('p2', 'w2'), '1');
select fx.is('T09.4 no fee was made live', fx.live('c2'), 'no-fee + ' || fx.d(3, 1));

-- a reading that does not say which version made it
select fx.split('p3', 1, 2), fx.both('p3', 'c3'), fx.read_with('p3', 'x0', 'c3', null);
select fx.is('T09.5 a reading with no version on record writes neither field', fx.fees('p3', 'x0') || ' ' || fx.dates('p3', 'x0'), 'MAPPING_VERSION_NOT_QUALIFIED MAPPING_VERSION_NOT_QUALIFIED');
-- the right versions, but the stored copy is no longer the one that was read
select fx.read_with('p3', 'x1', 'c3', 1), fx.read_with('p3', 'x2', 'c3', 2);
update pipeline.evidence_artifacts set content_hash = fx.sha('changed since it was read') where id = fx.id('pg-c3');
select fx.is('T09.6 a changed stored copy proves neither field', fx.fees('p3', 'x1') || ' ' || fx.dates('p3', 'x2'), '0 0');
select fx.is('T09.6 with the reason on both', (select string_agg(b.field || ' ' || d.reason, ', ' order by b.field) from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id where d.course_id = fx.id('c3')),
  'fees RETAINED_HASH_MISMATCH, intakes RETAINED_HASH_MISMATCH');
select fx.is('T09.6 nothing was written', fx.live('c3'), 'no-fee + no-start');

-- Admit now, with the two readings the other way round
select fx.split('p4', 1, 2), fx.both('p4', 'c4'), fx.read_with('p4', 'y1', 'c4', 1), fx.read_with('p4', 'y2', 'c4', 2);
create function fx.now_fees(j text) returns text language sql as $$ select (security.reader_job_admit_fees_v1(fx.id(j))->'counts')::text $$;
create function fx.now_dates(j text) returns text language sql as $$ select (security.reader_job_admit_intakes_v1(fx.id(j))->'counts')::text $$;
\if :asks
  select fx.is('T09.7 Admit now leaves both out', fx.now_fees('y2') || ' ' || fx.now_dates('y1'), '{} {"held:module_not_active": 1}');
  select fx.is('T09.7 nothing was written', fx.live('c4'), 'no-fee + no-start');
  select fx.is('T09.7 the fee writer names the university it left out', security.reader_job_admit_fees_v1(fx.id('y2'))->>'mapping_version_held', jsonb_build_array(fx.id('p4'))::text);
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t09-admit-now-reading-made-with-active-version.sql)
  select fx.is('T09.7 GAP: Admit now writes the fee read with version 2', fx.now_fees('y2'), '{"admitted": 1}');
  select fx.is('T09.7 GAP: and the start date read with version 1', fx.now_dates('y1'), '{"admitted": 1}');
  select fx.is('T09.7 GAP: both are live', fx.live('c4'), '0 AUD 43210 annual international + ' || fx.d(3, 1));
\endif
select fx.split('p5', 1, 2), fx.both('p5', 'c5'), fx.read_with('p5', 'z1', 'c5', 1), fx.read_with('p5', 'z2', 'c5', 2);
select fx.is('T09.8 the right readings are admitted, each field from its own', fx.now_fees('z1') || ' ' || fx.now_dates('z2'), '{"admitted": 1} {"admitted": 1}');
select fx.is('T09.8 both are live', fx.live('c5'), '0 AUD 43210 annual international + ' || fx.d(3, 1));
select fx.split('p6', null, null), fx.both('p6', 'c6'), fx.read_with('p6', 'n1', 'c6', 1);
select fx.is('T09.9 with no active version for start dates Admit now holds them', fx.now_dates('n1'), '{"held:module_not_active": 1}');
\if :asks
  select fx.is('T09.9 and the fee', fx.now_fees('n1'), '{}');
\else
  select fx.is('T09.9 GAP: but writes the fee', fx.now_fees('n1'), '{"admitted": 1}');
\endif
