-- Guards: CF-247 s2323 Fees-ShowYearInForce (UPDATE-CYCLE-V743.md section 7, the fee part of lines 1, 2, 3, 7 and 8), rolled back on live data, live settings and the live page fee writer
-- (security.native_fee_admit_v1). The course is the one of COORD-S1's simulation (117557B). Two settings are moved inside the transaction only: gates.fee_year_ahead, so a fee two years after the
-- calendar year may be written today, as it may be from 1 January; and d74.intake_reporting_year_ahead, so the reporting year is already the one it becomes at midnight on 1 January.
-- Ends with CF-DBTEST-PASSED; everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare c record; f0 record; ev uuid; ev2 uuid; r jsonb; w jsonb; z jsonb; v2 jsonb; q jsonb; n int; m int; k int; v_ev0 bigint; v_ry int; v_y int; t0 timestamptz; v_ms text := ''; v_sum text := ''; v_ids uuid[]; v_x text; row0 jsonb; row1 jsonb;
begin
  select k0.id, k0.course_code, d.course_stable_key into strict c from catalogue.courses k0 join search.course_documents d on d.course_id = k0.id where k0.course_code = '117557B';
  select * into strict f0 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international';
  v_ry := security.d74_reporting_year_v1(); v_y := f0.fee_year;
  if v_y <> security.course_year_in_force_v1(c.id) then raise exception 's2323-setup: the live fee is not the year in force'; end if;

  -- (0) every course that holds more than one fee year, or a year after the one in force, with 250 others: only a course holding a later year answers another fee; the rest keep v2's fee, year
  -- and status, and only a first-year fee's basis word differs
  with pick as materialized (select d.course_id, row_number() over (partition by g.wide order by md5(d.course_id::text)) rn, g.wide from search.course_documents d
          cross join lateral (select (select count(distinct o->>'fee_year') > 1 or max((o->>'fee_year')::int) > v_y from jsonb_array_elements(d.provider_tuition_options) o where o->>'fee_year' ~ '^[0-9]{4}$') wide) g
         where jsonb_array_length(coalesce(d.provider_tuition_options, '[]'::jsonb)) > 0),
       v as materialized (select p.course_id, api.website_v2_tuition(d) v from pick p join search.course_documents d on d.course_id = p.course_id where p.wide or p.rn <= 250)
  select array_agg(v.course_id), jsonb_object_agg(v.course_id, v.v) into v_ids, row0 from v where v.v->>'source' = 'provider_current';
  t0 := clock_timestamp();
  select jsonb_object_agg(y, security.course_v3_fee_in_force_v1(jsonb_build_object('tuition', row0->(y::text)), y)->'tuition') into row1 from unnest(v_ids) y;
  v_ms := v_ms || format('%s courses through the new step, %s ms; ', cardinality(v_ids), (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  select count(*), count(*) filter (where (t - array['year_in_force', 'next_year', 'basis', 'year_status', 'year_label']) is distinct from (v - array['basis', 'year_status', 'year_label'])),
         count(*) filter (where t->>'basis' is distinct from v->>'basis'), count(*) filter (where t->>'basis' = 'first_year' and (t->>'annual_amount' is not null or t->>'amount' is null)),
         count(*) filter (where t->>'year_status' is distinct from v->>'year_status'), count(*) filter (where (t->>'year')::int > (t->>'year_in_force')::int and t->>'year_status' = 'current'),
         string_agg(k.course_code || ' ' || (t->>'year') || ' ' || (t->>'year_status') || ' [' || coalesce(t#>>'{next_year,year}', '-') || ']', ', ' order by k.course_code) filter (where t->>'year_status' is distinct from v->>'year_status' or t->>'year' is distinct from v->>'year')
    into n, m, k, v_ev0, v_ry, v_y, v_x from (select key, value t, row0->key v from jsonb_each(row1)) a join catalogue.courses k on k.id = a.key::uuid;
  v_sum := format('(0) %s courses: %s show another year than v2, %s say first_year (%s of them wrong), %s have another year_status (%s). ', n, m, k, v_ev0, v_ry, v_x);
  if n < 300 or v_ev0 <> 0 or v_y <> 0 or m > 20 or v_ry > 20 then raise exception '(0) more changed than a later year explains (% later years called current): %', v_y, v_sum; end if;
  v_y := f0.fee_year;
  v_ry := security.d74_reporting_year_v1();

  -- (1) a new copy of the same address prints next year's fee; the live writer takes it
  update pipeline.platform_toolset_settings set value = to_jsonb(2) where toolset_key = 'pipeline' and key = 'gates.fee_year_ahead';
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', gen_random_uuid(), 'content_hash', encode(extensions.digest('s2323 next', 'sha256'), 'hex'), 'captured_at', now(), 'created_at', now()))).*
    from pipeline.evidence_artifacts e where e.id = f0.evidence_id returning id into ev;
  select coalesce(max(id), 0) into v_ev0 from pipeline.admin_control_events;
  r := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', c.id, 'fee_year', v_y + 1, 'amount', f0.amount + 1700, 'period', 'year', 'source_id', f0.source_id, 'evidence_id', ev, 'read_at', clock_timestamp(),
         'row_text', '117557B Bachelor of Nursing international annual tuition fee ' || (v_y + 1) || ' $' || (f0.amount + 1700), 'source_fee_key', '117557b:international:' || (v_y + 1) || ':annual')), null, 's2323-test');
  if r->'rows'->0->>'outcome' is distinct from 'admitted' then raise exception '(1) the next-year fee was not written: %', left(r::text, 900); end if;
  select count(*) into n from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition';
  w := public.website_v3_course(c.course_code)->'item'->'tuition'; z := public.zoho_v3_course(c.course_code, 'NP')->'item'->'tuition'; v2 := public.website_v2_course(c.course_code)->'item'->'tuition';
  if n <> 2 or (w->>'year')::int <> v_y or (w->>'amount')::numeric <> f0.amount or w->>'year_status' <> 'current' or (w->>'annual_amount')::numeric <> f0.amount or (w#>>'{next_year,year}')::int <> v_y + 1
     or (w#>>'{next_year,amount}')::numeric <> f0.amount + 1700 or (w#>>'{next_year,annual_amount}')::numeric <> f0.amount + 1700 then raise exception '(1) website: % active fees, %', n, w; end if;
  if z is distinct from w then raise exception '(1) the two feeds differ: % / %', w, z; end if;
  if public.website_v3_course(c.course_code, 'NP')->'item'->'tuition' is distinct from w then raise exception '(1) the answer with a country differs'; end if;
  v_sum := v_sum || format('(1) %s fee written by the live writer: v3 and Zoho v3 show %s %s current, next year %s %s; v2 (frozen) shows %s. ', v_y + 1, v_y, w->>'amount', w#>>'{next_year,year}', w#>>'{next_year,amount}', v2->>'year');
  -- the search list, filtered and sorted on the fee it shows
  t0 := clock_timestamp();
  q := public.website_v3_course_search(jsonb_build_object('keyword', c.course_code, 'tuition_annual_max', f0.amount + 500), 1, 5, 'tuition_annual_asc');
  v_ms := v_ms || format('search %s ms; ', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  if (q->>'total')::int <> 1 or q#>'{items,0,tuition}' is distinct from w then raise exception '(1) search: total %, %', q->>'total', q#>'{items,0,tuition}'; end if;
  t0 := clock_timestamp(); q := public.website_v3_course_search('{"country_code": "AU"}'::jsonb, 1, 50, 'tuition_annual_desc');
  v_ms := v_ms || format('AU list by fee, 50 rows, %s ms; ', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  if public.zoho_v3_course_search(jsonb_build_object('keyword', c.course_code), 1, 5, null)#>'{items,0,tuition}' is distinct from w then raise exception '(1) Zoho search shows another fee'; end if;
  -- the sync records and the export file (the course's stored record is v2's; it is put first in the file inside this test)
  update pipeline.zoho_sync_items s set item = jsonb_set(public.zoho_v2_course(c.course_code)->'item', '{provider,name}', '" 0"'), removed_at = null, seq = (select max(seq) + 1 from pipeline.zoho_sync_items) where s.entity = 'course' and s.ref_id = c.id;
  get diagnostics n = row_count; if n <> 1 then raise exception 's2323-setup: % Zoho records of the course', n; end if;
  select rtrim(translate(replace(encode(convert_to(jsonb_build_object('v', 1, 'm', 'delta', 'a', max(s.seq) - 1, 'e', jsonb_build_array('course'))::text, 'utf8'), 'base64'), E'\n', ''), '+/', '-_'), '=') into v_x from pipeline.zoho_sync_items s;
  q := public.zoho_v3_sync(v_x, false, null, 5);
  if jsonb_array_length(q->'items') <> 1 or q#>'{items,0,item,tuition}' is distinct from w then raise exception '(1) Zoho sync: %', left(q::text, 700); end if;
  if public.zoho_v2_sync(v_x, false, null, 5)#>>'{items,0,item,tuition,year}' is distinct from v2->>'year' then raise exception '(1) the frozen Zoho sync changed'; end if;
  t0 := clock_timestamp(); q := public.zoho_v3_sync(null, true, array['course'], null); v_ms := v_ms || format('Zoho sync page of %s, %s ms; ', jsonb_array_length(q->'items'), (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  t0 := clock_timestamp(); q := public.zoho_v2_sync(null, true, array['course'], null); v_ms := v_ms || format('(v2''s same page %s ms); ', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  t0 := clock_timestamp(); q := public.zoho_v3_export_page('course', 1); v_ms := v_ms || format('Zoho export page of %s, %s ms. ', q->>'rows', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  select y into v_x from regexp_split_to_table(q->>'csv', E'\n') y where y ~* ('^"?' || c.course_stable_key || '"?,');
  if v_x is null or v_x !~ (',' || trim_scale(f0.amount) || '([.]0+)?,AUD,' || v_y || ',') then raise exception '(1) the export line: %', v_x; end if;

  -- (2) a newer copy changes this year's amount: the new one in and the old one out in one step, next year's fee untouched
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', gen_random_uuid(), 'content_hash', encode(extensions.digest('s2323 changed', 'sha256'), 'hex'), 'captured_at', clock_timestamp(), 'created_at', clock_timestamp()))).*
    from pipeline.evidence_artifacts e where e.id = f0.evidence_id returning id into ev2;
  select coalesce(max(id), 0) into v_ev0 from pipeline.admin_control_events;
  row1 := jsonb_build_object('course_id', c.id, 'fee_year', v_y, 'amount', f0.amount + 500, 'period', 'year', 'source_id', f0.source_id, 'evidence_id', ev2, 'read_at', clock_timestamp(),
         'row_text', '117557B Bachelor of Nursing international annual tuition fee ' || v_y || ' $' || (f0.amount + 500), 'source_fee_key', '117557b:international:' || v_y || ':annual:page');
  r := security.native_fee_admit_v1(jsonb_build_array(row1), null, 's2323-test');
  if r->'rows'->0->>'outcome' is distinct from 'admitted' then raise exception '(2) the changed amount was not written: %', left(r::text, 900); end if;
  select count(*) filter (where f.status = 'active'), count(*) filter (where f.id = f0.id and f.status = 'superseded') into n, m from catalogue.course_fees f where f.course_id = c.id and f.fee_type = 'provider_current_tuition' and f.fee_year = v_y;
  select count(*), string_agg(e.action, ', ' order by e.id) into k, v_x from pipeline.admin_control_events e where e.id > v_ev0 and e.area = 'fees' and e.detail->>'course_id' = c.id::text;
  w := public.website_v3_course(c.course_code)->'item'->'tuition';
  if n <> 1 or m <> 1 or (w->>'amount')::numeric <> f0.amount + 500 or w->>'year_status' <> 'current' or (w#>>'{next_year,amount}')::numeric <> f0.amount + 1700
     or public.zoho_v3_course(c.course_code, null)->'item'->'tuition' is distinct from w then raise exception '(2) % active, old one out %, feed %', n, m, w; end if;
  v_sum := v_sum || format('(2) amount changed %s to %s in one step, receipts written by the writer: %s (%s). ', f0.amount, w->>'amount', k, coalesce(v_x, 'none'));

  -- (7) the same reading again writes nothing
  select coalesce(max(id), 0) into v_ev0 from pipeline.admin_control_events;
  select jsonb_agg(to_jsonb(f) order by f.id) into row0 from catalogue.course_fees f where f.course_id = c.id;
  r := security.native_fee_admit_v1(jsonb_build_array(row1), null, 's2323-test');
  if r->'rows'->0->>'outcome' is distinct from 'unchanged' or (select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id = c.id) is distinct from row0
     or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev0 and e.area = 'fees' and e.detail->>'course_id' = c.id::text) then raise exception '(7) an unchanged reading wrote something: %', left(r::text, 600); end if;

  -- (8) a value that is refused leaves the old one live: a year too far ahead, and an older copy with another amount
  r := security.native_fee_admit_v1(jsonb_build_array(row1 || jsonb_build_object('fee_year', v_y + 5, 'amount', f0.amount + 9000, 'source_fee_key', '117557b:international:' || (v_y + 5) || ':annual')), null, 's2323-test');
  if r->'rows'->0->>'outcome' = 'admitted' then raise exception '(8) a fee five years ahead was admitted'; end if; v_x := concat_ws(':', r->'rows'->0->>'outcome', r->'rows'->0->>'reason');
  r := security.native_fee_admit_v1(jsonb_build_array(row1 || jsonb_build_object('amount', f0.amount - 900, 'evidence_id', f0.evidence_id, 'source_fee_key', '117557b:international:' || v_y || ':annual:old')), null, 's2323-test');
  if r->'rows'->0->>'outcome' = 'admitted' or public.website_v3_course(c.course_code)->'item'->'tuition' is distinct from w then raise exception '(8) a refused value changed the feed: %', left(r::text, 600); end if;
  v_sum := v_sum || format('(7) the same reading: nothing written. (8) refused (%s; %s), feed unchanged. ', v_x, concat_ws(':', r->'rows'->0->>'outcome', r->'rows'->0->>'reason'));

  -- (1b) the same after midnight on 1 January, when the reporting year is one later: this year's fee and starts stay and are still current, on both feeds
  update pipeline.platform_toolset_settings set value = to_jsonb(2) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead';
  if security.d74_reporting_year_v1() <> v_y + 1 then raise exception 's2323-setup: the reporting year did not turn'; end if;
  perform set_config('cf.manual_edit', 'on', true);
  select count(*) into n from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.intake_year = v_y;
  insert into catalogue.course_intakes select (jsonb_populate_record(i, jsonb_build_object('id', gen_random_uuid(), 'start_date', i.start_date + 364, 'intake_year', v_y + 1, 'source_intake_key', i.source_intake_key || ':s2323', 'created_at', now(), 'updated_at', now()))).*
    from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.intake_year = v_y;
  update catalogue.course_fees set status = 'active', fee_year = fee_year where course_id = c.id and status = 'active' and fee_year = v_y + 1;
  r := security.course_previous_year_supersede_v1(array[c.id]);
  select count(*) filter (where i.intake_year = v_y), count(*) filter (where i.intake_year = v_y + 1) into m, k from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active';
  perform search.refresh_course_enrichment_scoped_v1(array[c.id], true);
  w := public.website_v3_course(c.course_code)->'item'->'tuition';
  if n = 0 or m <> n or k <> n or (w->>'year')::int <> v_y or w->>'year_status' <> 'current' or w->>'year_label' is not null or (w#>>'{next_year,year}')::int <> v_y + 1 or public.zoho_v3_course(c.course_code, null)->'item'->'tuition' is distinct from w then
    raise exception '(1b) after the turn: % of % starts kept, % added, %, %', m, n, k, w, r; end if;
  v_sum := v_sum || format('(1b) reporting year turned to %s: %s of %s starts of %s kept beside %s of %s, fee still %s current. ', v_y + 1, m, n, v_y, k, v_y + 1, w->>'year');

  -- (3) once this year's last start is past, the next year is in force: its fee is the one shown, and the s1764 rule takes the earlier fee off as before
  update catalogue.course_intakes i set start_date = (now() at time zone 'Australia/Melbourne')::date - 1 where i.course_id = c.id and i.status = 'active' and i.intake_year = v_y;
  if security.course_year_in_force_v1(c.id) <> v_y + 1 then raise exception '(3) the year in force did not turn: %', security.course_year_in_force_v1(c.id); end if;
  r := security.course_previous_year_supersede_v1(array[c.id]);
  perform search.refresh_course_enrichment_scoped_v1(array[c.id], true);
  w := public.website_v3_course(c.course_code)->'item'->'tuition';
  if (r->>'fees_superseded')::int <> 1 or (w->>'year')::int <> v_y + 1 or w->>'year_status' <> 'current' or jsonb_typeof(w->'next_year') <> 'null' then raise exception '(3) after the last start: %, %', r, w; end if;
  v_sum := v_sum || format('(3) after the last %s start: %s %s current, %s earlier fee taken off. ', v_y, w->>'year', w->>'amount', r->>'fees_superseded');

  -- release 523 section 2 (a): 0 is inside the range Settings checks; it means this calendar year (so this year's target stays from 1 January); 1 again gives the target of today
  if not exists (select 1 from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'd74.intake_reporting_year_ahead' and s.kind = 'number' and 0 >= s.min_value and 0 <= s.max_value) then raise exception '(523) 0 is outside the range'; end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead'; n := security.d74_reporting_year_v1();
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead'; m := security.d74_reporting_year_v1();
  if n <> extract(year from now() at time zone 'Australia/Melbourne')::int or m <> v_ry then raise exception '(523) target year % with 0, % with 1', n, m; end if;
  v_sum := v_sum || format('(523) 0 accepted: target year %s today, with 1 %s. ', n, m);

  if jsonb_array_length(coalesce(security.consumer_api_check_v1()->'drift', '[]'::jsonb)) <> 0 then raise exception 's2323: the frozen consumer API moved'; end if;
  if v_ms is null then raise exception 'CF-DBTEST-PASSED'; end if; raise exception 'FIG % ## %', v_ms, right(v_sum, 480);
end $t$;
