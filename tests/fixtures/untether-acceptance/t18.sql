-- T18 (one annual fee everywhere): a course page prints an annual international fee. The search card, the course page and Zoho answer the same amount, currency,
-- year and basis as the page; and when the stored fee or a published answer no longer agrees with the page, the mismatch is seen. On top of fee.sql.
-- Real: both writers, the document build, the search card and the course answer of both consumers, the read-back. Stand-in: no course has a scholarship.
create function public.zoho_v3_scholarships_top(uuid[]) returns table(course_id uuid, top jsonb) language sql as $$ select null::uuid, null::jsonb where false $$;
create function fx.prints(p text, j text, k text, c text, a int) returns void language plpgsql as $$
begin
  perform fx.job(p, j), fx.fee_page(p, j, k, c, 'International tuition ' || fx.yr() || ': A$' || to_char(a, 'FM99,999') || ' per year', a::text);
  update pipeline.reader_job_results set output = jsonb_set(output, '{fee}', output->'fee' || jsonb_build_object('amount', a, 'year', fx.yr())) || '{"fee_status": "read"}'
   where evidence_id = fx.id(c) and route = 'fields_v1';
end $$;
create function fx.now(j text) returns text language sql as $$ select security.reader_job_admit_fees_v1(fx.id(j))->>'counts' $$;
create function fx.card(k text) returns text language sql as $$ select fx.price(jsonb_build_object('item', public.website_v3_course_search(jsonb_build_object('keyword', fx.reg(k)), 1, 5, null::text) #> '{items,0}')) $$;
create function fx.crm_card(k text) returns text language sql as $$ select fx.price(jsonb_build_object('item', public.zoho_v3_course_search(jsonb_build_object('keyword', fx.reg(k)), 1, 5, null::text) #> '{items,0}')) $$;
create function fx.four(k text) returns text language sql as $$ select string_agg(distinct x, ' <> ') from unnest(array[fx.card(k), fx.website(k), fx.crm_card(k), fx.zoho(k)]) x $$;
create function fx.readback(k text) returns text language sql as $$ select security.fee_readback_v2((select id from catalogue.course_fees where course_id = fx.id(k) and status = 'active'))->>'class' $$;
-- someone changes a published answer, or the stored fee, by hand
create function fx.publish_as(k text, f text, v jsonb) returns void language sql as $$
  update search.course_documents set provider_tuition_options = jsonb_set(provider_tuition_options, array['0', f], v) where course_id = fx.id(k) $$;
create function fx.store_as(k text, f text, v text) returns void language plpgsql as $$
begin
  execute format('update catalogue.course_fees set %I = %s where course_id = $1 and status = ''active''', f, v) using fx.id(k);
  perform search.refresh_course_enrichment_scoped_v1(array[fx.id(k)], true);
end $$;

select fx.fee_provider('p1'), fx.fee_course('p1', 'c1'), fx.fee_course('p1', 'c2'), fx.prints('p1', 'j1', 'c1', 'c1-a', 41000), fx.prints('p1', 'j2', 'c2', 'c2-a', 41000);
select fx.fee_write('p1', 'j1'), fx.now('j2');
select fx.is('T18.1 written by D74: card, course page and Zoho give the printed fee', fx.four('c1'), '0 AUD 41000 annual');
select fx.is('T18.1 written by Admit now: the same', fx.four('c2'), '0 AUD 41000 annual');
select fx.is('T18.1 and the record names the page that prints it', (select concat_ws(' ', amount::float8, basis, evidence_id = fx.id('c1-a')) from catalogue.course_fees where course_id = fx.id('c1')), '41000 annual t');
select fx.is('T18.1 the read-back agrees', fx.readback('c1') || ' ' || fx.readback('c2'), 'showing showing');
-- the whole-course total of the register, kept beside it, never takes its place
insert into catalogue.course_fees (course_id, fee_type, audience, amount, currency_code, basis, status) values (fx.id('c1'), 'tuition', 'international', 90000, 'AUD', 'registered_total_course', 'active');
select search.refresh_course_enrichment_scoped_v1(array[fx.id('c1')], true);
select fx.is('T18.2 the registered total does not replace the annual fee', fx.four('c1'), '0 AUD 41000 annual');

-- a published answer that no longer agrees with the record
create table fx.wrong (n int, f text, v jsonb, back jsonb);
insert into fx.wrong values (1, 'amount', '40000', '41000'), (2, 'currency', '"NZD"', '"AUD"'), (3, 'basis', '"total"', '"annual"'), (4, 'fee_year', to_jsonb(fx.yr() - 1), to_jsonb(fx.yr()));
create function fx.seen(w fx.wrong) returns text language plpgsql as $$
declare r text;
begin
  perform fx.publish_as('c2', w.f, w.v);
  r := w.f || ' ' || fx.readback('c2');
  perform fx.publish_as('c2', w.f, w.back);
  return r;
end $$;
select fx.is('T18.3 a wrong published amount, currency, basis or year is seen', (select string_agg(fx.seen(w), ', ' order by n) from fx.wrong w),
  'amount not_showing, currency not_showing, basis not_showing, fee_year not_showing');
select fx.is('T18.3 put right, it reads back as showing', fx.readback('c2'), 'showing');

-- a stored fee that no longer agrees with the page: the next reading of the page
select fx.fee_course('p1', 'd' || n), fx.prints('p1', 'd' || n || 'j', 'd' || n, 'd' || n || '-a', 41000) from generate_series(1, 6) n;
select fx.now('d' || n || 'j') from generate_series(1, 6) n;
select fx.store_as('d1', 'amount', '39000'), fx.store_as('d2', 'amount', '39000'), fx.store_as('d3', 'fee_year', 'fee_year - 1'), fx.store_as('d4', 'fee_year', 'fee_year - 1'),
  fx.store_as('d5', 'basis', '''total'''), fx.store_as('d6', 'basis', '''total''');
select fx.prints('p1', 'd' || n || 'k', 'd' || n, 'd' || n || '-b', 41000) from generate_series(1, 6) n;
select fx.is('T18.4 a wrong amount is put right by D74', (fx.fee_write('p1', 'd1k'))->>'written', '1');
select fx.is('T18.4 and by Admit now', fx.now('d2k'), '{"admitted": 1}');
select fx.is('T18.4 a wrong year is put right by D74', (fx.fee_write('p1', 'd3k'))->>'written', '1');
select fx.is('T18.4 and by Admit now', fx.now('d4k'), '{"admitted": 1}');
-- s2323: D74 writes the printed year as a row of its own (d3), so the fee stored under the earlier year stays active beside it, and nothing on it says
-- that its year was a mistake; Admit now meets its own key and puts the row itself right (d4). The feeds answer the year the course starts in: the
-- earlier year while no start says otherwise, the printed year for a course that starts in that year
select fx.is('T18.4 the earlier year is answered while no start says otherwise', fx.four('d3') || ' ; ' || fx.four('d4'), '-1 AUD 41000 annual ; 0 AUD 41000 annual');
insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date) values (fx.id('d3'), fx.yr(), 'Start', fx.d(2, 20));
select fx.is('T18.4 everywhere', (select string_agg(distinct fx.four('d' || n), ' ; ') from generate_series(1, 4) n), '0 AUD 41000 annual');
select fx.is('T18.5 stored for the whole course, a yearly fee is answered as a third a year on a three-year course', (public.website_v3_course(fx.reg('d5'), 'AU') #>> '{item,tuition,annual_amount}')::numeric::int::text, '13667');
select fx.is('T18.5 Admit now puts the basis right', fx.now('d6k') || ' ', '{"admitted": 1} ');
select fx.is('T18.5 everywhere', fx.four('d6'), '0 AUD 41000 annual');
select fx.is('T18.5 D74 writes nothing', (fx.fee_write('p1', 'd5k'))->>'written', '0');
select fx.is('T18.5 but holds it with its reason', fx.fee_last('d5'), 'FEE_BASIS_CONFLICT');
-- a course shorter than a year keeps its fee for the whole course on purpose; the page's annual amount is the same fee, not a mismatch
select fx.fee_course('p1', 's1'), fx.prints('p1', 's1j', 's1', 's1-a', 41000);
update catalogue.courses set duration_value = 26, duration_unit = 'weeks' where id = fx.id('s1');
select fx.fee_write('p1', 's1j'), fx.store_as('s1', 'basis', '''total'''), fx.prints('p1', 's1k', 's1', 's1-b', 41000);
select fx.is('T18.6 D74 writes nothing on a course under a year', (fx.fee_write('p1', 's1k'))->>'written', '0');
select fx.is('T18.6 and calls its whole-course fee already filled', fx.fee_last('s1'), 'FIELD_ALREADY_FILLED');
