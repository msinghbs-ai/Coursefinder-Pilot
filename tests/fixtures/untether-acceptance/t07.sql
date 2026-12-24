-- T07 (one international fee, from the page to both consumers): a course page prints next year's annual international fee. Each writer stores exactly
-- that amount with its proof, and the Website and Zoho answer the same amount, year, currency and basis.
create function fx.q(a text, y int default fx.yr()) returns text language sql stable as $$ select 'International tuition ' || y || ': A$' || a || ' per year' $$;

select fx.fee_provider('p1'), fx.job('p1', 'j1'), fx.fee_course('p1', 'c1');
select fx.is('T07.1 before the write neither consumer shows a fee', fx.website('c1') || ' / ' || fx.zoho('c1'), 'no-fee / no-fee');
select fx.fee_page('p1', 'j1', 'c1', 'c1-a', fx.q('43,210'), '43210');
select fx.is('T07.2 D74 writes the printed fee', (fx.fee_write('p1', 'j1'))->>'written', '1');
select fx.is('T07.2 one live fee', fx.fee_kept('c1'), '0 AUD 43210 annual international');
select fx.is('T07.3 the receipt keeps the quote, the amount and the page', (select concat_ws(' | ', e.detail->>'quote', e.detail#>>'{after,amount}', (e.detail#>>'{evidence,id}')::uuid = fx.id('c1-a'), e.detail#>>'{evidence,sha256}' = fx.sha('c1-a'))
  from pipeline.admin_control_events e where e.action = 'pilot_write_v1' and e.detail->>'course_id' = fx.id('c1')::text), fx.q('43,210') || ' | 43210 | t | t');
select fx.is('T07.4 the Website answers that fee', fx.website('c1'), '0 AUD 43210 annual');
select fx.is('T07.4 Zoho answers the same', fx.zoho('c1'), fx.website('c1'));
select fx.is('T07.4 the writer''s own read-back sees both', (select publication->>'readback' from pipeline.d74_field_batches order by created_at desc limit 1), '{"sampled": 1, "by_class": {"showing": 1}}');
create function fx.rows(k text) returns text language sql stable as $$
  select concat_ws(' ', (select count(*) from catalogue.course_fees where course_id = fx.id(k)), (select count(*) from pipeline.admin_control_events where detail->>'course_id' = fx.id(k)::text and detail->>'contract' = 'pilot_write_v1')) $$;
select fx.fee_write('p1', 'j1');
select fx.is('T07.5 the same page again changes nothing: one row, one receipt', fx.rows('c1'), '1 1');

-- Admit now
select fx.fee_provider('p2'), fx.job('p2', 'j2'), fx.fee_course('p2', 'c2');
select fx.fee_page('p2', 'j2', 'c2', 'c2-a', fx.q('43,210'), '43210');
select fx.is('T07.6 Admit now writes the printed fee', (fx.fee_admit('j2'))->>'counts', '{"admitted": 1}');
select fx.is('T07.6 the same live fee as D74 keeps', fx.fee_kept('c2'), fx.fee_kept('c1'));
select fx.is('T07.6 both consumers answer it', fx.website('c2') || ' / ' || fx.zoho('c2'), '0 AUD 43210 annual / 0 AUD 43210 annual');
select fx.is('T07.6 again: nothing written', (fx.fee_admit('j2'))->>'counts', '{"unchanged": 1}');
select fx.job('p1', 'j1b');
insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (fx.id('j1b'), fx.id('c1-a'), 'fields_v1', 'fx-reader', 'reused', 'ok', true);
select fx.is('T07.7 a fee D74 wrote is recognised by Admit now', (fx.fee_admit('j1b'))->>'counts', '{"unchanged": 1}');

-- the university prints a new amount
select fx.job('p1', 'j3'), fx.fee_page('p1', 'j3', 'c1', 'c1-b', fx.q('44,320'), '44320');
\if :replaces
  select fx.is('T07.8 D74 replaces the old amount', (fx.fee_write('p1', 'j3'))->>'written', '1');
  select fx.is('T07.8 one live fee, the new one', fx.fee_kept('c1'), '0 AUD 44320 annual international');
  select fx.is('T07.8 both consumers move to it', fx.website('c1') || ' / ' || fx.zoho('c1'), '0 AUD 44320 annual / 0 AUD 44320 annual');
  select fx.is('T07.8 the old amount is kept in the lineage', (select (s.before->0->>'amount')::float8 || ' ' || (f.status) from pipeline.field_supersessions s join catalogue.course_fees f on f.id = s.superseded_row_ids[1] where s.course_id = fx.id('c1')), '43210 superseded');
\else
  -- GAP on main, reported to S1-Build: the proved new amount is never written (proposed-sql/t07-d74-fee-replace-after-slot-rule.sql)
  select fx.is('T07.8 GAP: D74 proves the new amount and writes nothing', (fx.fee_write('p1', 'j3'))->>'written', '0');
  select fx.is('T07.8 GAP: undone by its own second replacement', fx.fee_last('c1'), 'SUPERSEDE_ROLLED_BACK');
  select fx.is('T07.8 the old amount stays live, whole', fx.fee_kept('c1') || ' / ' || fx.website('c1'), '0 AUD 43210 annual international / 0 AUD 43210 annual');
\endif
select fx.job('p2', 'j4'), fx.fee_page('p2', 'j4', 'c2', 'c2-b', fx.q('44,320'), '44320');
select fx.is('T07.9 Admit now replaces the old amount', (fx.fee_admit('j4'))->>'counts', '{"admitted": 1}');
select fx.is('T07.9 one live fee, and both consumers move to it', concat_ws(' / ', fx.fee_kept('c2'), fx.website('c2'), fx.zoho('c2')), '0 AUD 44320 annual international / 0 AUD 44320 annual / 0 AUD 44320 annual');

-- pages that do not prove the fee: nothing is written, each with its own reason
select fx.fee_provider('p3'), fx.job('p3', 'j5');
select fx.fee_course('p3', 'r' || n) from generate_series(1, 7) n;
select fx.fee_page('p3', 'j5', 'r1', 'r1', 'International tuition ' || fx.yr() || ': USD 43,210 per year', '43210');
select fx.fee_page('p3', 'j5', 'r2', 'r2', fx.q('43,210', fx.yr() - 1), '43210', 'year', fx.yr() - 1);
select fx.fee_page('p3', 'j5', 'r3', 'r3', 'International tuition ' || fx.yr() || ': A$43,210 for the whole course', '43210', 'total');
select fx.fee_page('p3', 'j5', 'r4', 'r4', fx.q('43,210'), '43210', 'year', fx.yr(), 'Tuition is published later.');
select fx.fee_page('p3', 'j5', 'r5', 'r5', fx.q('43,210'), '43120');
select fx.fee_page('p3', 'j5', 'r6', 'r6', fx.q('43,210'), '43210', 'year', fx.yr(), null, false);
select fx.fee_page('p3', 'j5', 'r7', 'r7', 'International tuition: A$43,210 per year', '43210');
select fx.is('T07.10 none is written', (fx.fee_write('p3', 'j5'))->>'written', '0');
select fx.is('T07.10 each page has its own reason', (select string_agg(k || ' ' || fx.fee_last(k), ', ' order by k) from (select 'r' || n k from generate_series(1, 7) n) x),
  'r1 AUD_VALUE_NOT_IN_QUOTE, r2 FEE_YEAR_NOT_PUBLISHED, r3 FEE_BASIS_UNPROVED, r4 QUOTE_NOT_ON_PAGE, r5 AUD_VALUE_NOT_IN_QUOTE, r6 INTERNATIONAL_VIEW_UNPROVED, r7 TARGET_YEAR_UNPROVED');
select fx.is('T07.10 no consumer shows a fee', (select string_agg(distinct fx.website(k) || ' ' || fx.zoho(k), ',') from (select 'r' || n k from generate_series(1, 7) n) x), 'no-fee no-fee');

-- a domestic student price on a page the reader marked international, far below the level's band (a live course has one)
create function fx.domestic(p text, j text, k text) returns void language sql as $$
  select fx.fee_provider(p), fx.job(p, j), fx.fee_course(p, k);
  select fx.fee_page(p, j, k, k, 'Estimated tuition fee ' || fx.yr() || ': A$9,100 per year', '9100', 'year', fx.yr(), 'Estimated tuition fee ' || fx.yr() || ': A$9,100 per year - home student place') $$;
select fx.domestic('p4', 'j6', 'c4');
select fx.fee_write('p4', 'j6');
select fx.is('T07.11 D74 holds it', fx.fee_last('c4') || ' ' || fx.fee_kept('c4'), 'FEE_OUTSIDE_LEVEL_BAND no-fee');
create table fx.band as select fx.fee_admit('j6') r;
\if :band
  select fx.is('T07.11 Admit now holds it, with the same reason', (select concat_ws(' ', r->>'counts', r#>>'{page_fee_year_held,0,reason}') from fx.band), '{} FEE_OUTSIDE_LEVEL_BAND');
  select fx.is('T07.11 no consumer shows it', fx.website('c4') || ' / ' || fx.zoho('c4'), 'no-fee / no-fee');
\else
  -- GAP on main, reported to S1-Build and COORD-S1 (proposed-sql/t07-admit-now-fee-level-band.sql)
  select fx.is('T07.11 GAP: Admit now writes it', (select r->>'counts' from fx.band), '{"admitted": 1}');
  select fx.is('T07.11 GAP: both consumers show it as the international fee', fx.website('c4') || ' / ' || fx.zoho('c4'), '0 AUD 9100 annual / 0 AUD 9100 annual');
\endif
