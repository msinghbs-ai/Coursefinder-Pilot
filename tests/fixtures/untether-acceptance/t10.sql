-- T10 (one malformed reading among 500): a job reads 500 disposable course pages. 499 are in five ordinary states and each reaches its own outcome; one
-- carries a date that is no date. It stays on its own, once, and costs no sibling its answer.
create function security.intake_readback_v1(uuid) returns jsonb language sql as $$ select '{"class": "fixture"}'::jsonb $$;  -- stand-in: the consumer read-back is not part of this case

-- 500 pages of university p in job j; page 250 is the malformed one
create function fx.many(p text, j text) returns void language plpgsql as $$
declare k text; n int;
begin
  perform fx.provider(p), fx.job(p, j);
  for n in 1 .. 500 loop
    k := p || '-' || n;
    perform fx.dated(p, j, k, fx.d(3, 1));
    if n = 250 then update pipeline.reader_job_results set output = jsonb_set(output, '{intakes,0,date}', '"31 of March"') where evidence_id = fx.id('pg-' || k) and route = 'fields_v1';
    elsif n % 25 = 1 then  -- 20 pages whose quote is not on the page
      update pipeline.reader_job_results set output = jsonb_set(output, '{intakes,0,quote}', '"Starts some other day"') where evidence_id = fx.id('pg-' || k) and route = 'fields_v1';
    elsif n % 25 = 2 then update pipeline.evidence_artifacts set content_hash = fx.sha('changed ' || k) where id = fx.id('pg-' || k);  -- 20 changed copies
    elsif n % 25 = 3 then update pipeline.reader_job_results set output = output || '{"international_view": false}' where evidence_id = fx.id('pg-' || k) and route = 'fields_v1';  -- 20 domestic views
    elsif n % 25 = 4 then update catalogue.courses set lifecycle_status = 'suspended' where id = fx.id(k);  -- 20 suspended courses
    end if;
  end loop;
end $$;
create function fx.live_n(p text) returns text language sql stable as $$
  select count(*)::text from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = fx.id(p) and i.status = 'active' $$;
create function fx.outcomes(p text) returns text language sql stable as $$
  select string_agg(reason || ' ' || n, ', ' order by reason) from (select d.reason, count(*) n from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
    where b.provider_id = fx.id(p) group by 1) x $$;
-- D74 writes in batches (200 rows here): run it until it has nothing left
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'd74.field_rows_per_batch', 'fixture', 'number', '200');
create function fx.drain(p text, j text) returns int language plpgsql as $$
declare r jsonb; n int := 0; begin
  loop r := security.d74_intake_batch_v1(fx.id(p), fx.id(j), fx.yr(), 200); exit when r->>'state' = 'done' and coalesce(r->>'written', '0') = '0' and r->>'batch' is null or n >= 9; n := n + 1; end loop; return n; end $$;

\if :d74
select fx.many('p1', 'j1');
select fx.is('T10.1 D74 finishes the job in batches', (fx.drain('p1', 'j1') between 3 and 8)::text, 'true');
select fx.is('T10.2 499 reach their own outcome and the malformed one is held once', fx.outcomes('p1'),
  'ADMITTED 419, COURSE_SUSPENDED 20, INTERNATIONAL_VIEW_UNPROVED 20, QUOTE_NOT_ON_PAGE 20, RETAINED_HASH_MISMATCH 20, TARGET_YEAR_UNPROVED 1');
select fx.is('T10.2 every admitted course is live once', fx.live_n('p1'), '419');
select fx.is('T10.2 the malformed page wrote nothing', fx.last('p1-250') || ' ' || fx.kept('p1-250'), 'TARGET_YEAR_UNPROVED no-start receipts 0 downstream 0');
create table fx.before as select fx.outcomes('p1') o, (select count(*) from pipeline.admin_control_events) e;
select fx.drain('p1', 'j1');
select fx.is('T10.3 the whole job again: no page is written or judged twice', (select (o = fx.outcomes('p1') and e = (select count(*) from pipeline.admin_control_events))::text from fx.before), 'true');

\endif
-- Admit now reads the same kind of job in one step: 500 good pages, one of them made malformed
create function fx.now(p text, j text) returns text language plpgsql as $$
begin return security.reader_job_admit_intakes_v1(fx.id(j))->>'counts'; exception when others then return 'the job failed: ' || split_part(sqlerrm, ':', 1); end $$;
create function fx.plain(p text, j text) returns void language plpgsql as $$
begin
  perform fx.provider(p), fx.job(p, j);
  for n in 1 .. 500 loop perform fx.dated(p, j, p || '-' || n, fx.d(3, 1)); end loop;
  update catalogue.courses c set course_code = r.registration_code from catalogue.course_registrations r where r.course_id = c.id and c.provider_id = fx.id(p);
  update pipeline.reader_job_results set output = output || '{"intake_status": "read"}' where job_id = fx.id(j) and route = 'fields_v1';
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id)
    select c.id, c.provider_id, e.source_url, 'bound', e.id from catalogue.courses c join pipeline.evidence_artifacts e on e.entity_id = c.id where c.provider_id = fx.id(p);
end $$;
select fx.plain('p2', 'j2');
update pipeline.reader_job_results set output = jsonb_set(output, '{intakes,0,date}', '"31 of March"') where evidence_id = fx.id('pg-p2-250') and route = 'fields_v1';
\if :isolates
  select fx.is('T10.4 Admit now writes the 499 and holds the malformed one', fx.now('p2', 'j2'), '{"admitted": 499, "held:malformed_reading": 1}');
  select fx.is('T10.4 the 499 are live', fx.live_n('p2') || ' ' || fx.kept('p2-250'), '499 no-start receipts 0 downstream 0');
  select fx.is('T10.4 again: nothing is written twice', fx.now('p2', 'j2') || ' ' || fx.live_n('p2'), '{"unchanged": 499, "held:malformed_reading": 1} 499');
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t10-admit-now-malformed-date.sql)
  select fx.is('T10.4 GAP: one malformed date fails the whole job', fx.now('p2', 'j2'), 'the job failed: invalid input syntax for type date');
  select fx.is('T10.4 GAP: none of the 499 is written', fx.live_n('p2'), '0');
\endif
