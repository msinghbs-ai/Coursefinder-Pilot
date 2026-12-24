-- T10, fees: 500 disposable pages in one job, one of them with an amount that is no number. On top of fee.sql.
create function fx.fees_of(p text, j text) returns void language plpgsql as $$
declare q text := 'International tuition ' || fx.yr() || ': A$43,210 per year';
begin
  perform fx.fee_provider(p), fx.job(p, j);
  for n in 1 .. 500 loop
    perform fx.fee_course(p, p || '-' || n);
    perform fx.fee_page(p, j, p || '-' || n, 'pg-' || p || '-' || n, q, case when n = 250 then 'about 43,000' else '43210' end);
  end loop;
end $$;
create function fx.live_n(p text) returns text language sql stable as $$
  select count(*)::text from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = fx.id(p) and f.status = 'active' $$;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'd74.field_rows_per_batch', 'fixture', 'number', '200');
create function fx.drain(p text, j text) returns int language plpgsql as $$
declare r jsonb; n int := 0; begin
  loop r := security.d74_fee_batch_v1(fx.id(p), fx.id(j), fx.yr(), 200); exit when r->>'state' = 'done' and coalesce(r->>'written', '0') = '0' and r->>'batch' is null or n >= 9; n := n + 1; end loop; return n; end $$;
create function fx.now(j text) returns text language plpgsql as $$
begin return security.reader_job_admit_fees_v1(fx.id(j))->>'counts'; exception when others then return 'the job failed: ' || split_part(sqlerrm, ':', 1); end $$;

\if :d74
select fx.fees_of('p1', 'j1');
select fx.is('T10.5 D74 finishes the fee job in batches', (fx.drain('p1', 'j1') between 3 and 8)::text, 'true');
select fx.is('T10.5 499 fees are live and the malformed one is held once', fx.live_n('p1') || ' ' || (select string_agg(reason || ' ' || n, ', ' order by reason) from (select reason, count(*) n from pipeline.d74_row_dispositions group by 1) x),
  '499 ADMITTED 499, AUD_VALUE_NOT_IN_QUOTE 1');
select fx.is('T10.5 both consumers answer a sibling; the malformed one shows no fee', concat_ws(' / ', fx.website('p1-249'), fx.zoho('p1-251'), fx.website('p1-250')), '0 AUD 43210 annual / 0 AUD 43210 annual / no-fee');
\endif
select fx.fees_of('p2', 'j2');
\if :isolates
  select fx.is('T10.6 Admit now writes the 499', fx.now('j2') || ' ' || fx.live_n('p2'), '{"admitted": 499} 0');
  select fx.is('T10.6 they are live, and the malformed page is named', fx.live_n('p2') || ' ' || (security.reader_job_admit_fees_v1(fx.id('j2'))->>'malformed_readings'), '499 ' || jsonb_build_array(fx.id('pg-p2-250'))::text);
\else
  -- GAP on main, reported to S1-Build (proposed-sql/t10-admit-now-malformed-fee.sql)
  select fx.is('T10.6 GAP: one malformed amount fails the whole job', fx.now('j2'), 'the job failed: invalid input syntax for type numeric');
  select fx.is('T10.6 GAP: none of the 499 is written', fx.live_n('p2'), '0');
\endif
