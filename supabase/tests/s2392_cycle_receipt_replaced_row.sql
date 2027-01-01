-- CF-247 s2392 CycleReceipt-ReplacedRow, rolled back. Universities and courses are picked at run time: four that hold an earlier fee beside the live one, of two countries, and one course without any earlier fee. Where the earlier fee is of an ended year, one of them is given the live fee's year and one keeps its own.
--   Each is given the state of a write that happens now: its live fee made in this write and, for the four, its earlier fee superseded in the same write.
--   (1) the four receipts say replace and keep the earlier fee under "before" with its amount; the way back names it only when its year has not ended; (2) the fourth says insert, nothing before, as it always did;
--   (3) the validator takes each as a receipt and finds its row; (4) the way back, carried out as the receipt says it: each earlier fee whose year has not ended is shown again on Website v3 and Zoho v3; after the
--   first fill, and where the earlier fee's year has ended, no fee of the university is left;
--   (5) a row superseded earlier than this write is never named; (6) a second call files nothing.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_cy uuid; v_job uuid; x record; e record; v jsonb; v_cases jsonb := '[]'::jsonb; v_n integer; v_cc text[] := '{}'; k jsonb; v_new uuid;
begin
  select w.cycle_id, w.job_id into v_cy, v_job from pipeline.mdg_cycle_writes w where w.domain = 'fees' order by w.written_at desc limit 1;
  if v_job is null then raise exception 'test setup: no cycle wrote a fee'; end if;
  for x in
    with c as materialized (
      select f.id new_id, f.course_id, c.provider_id, c.country, o.id old_id, o.amount old_amount, f.fee_year new_year, o.fee_year old_year,
             row_number() over (partition by c.provider_id order by f.created_at desc, f.id) rn
        from catalogue.course_fees f join (select c0.id, c0.provider_id, k0.iso_alpha2 country from catalogue.courses c0 join catalogue.providers p0 on p0.id = c0.provider_id and p0.lifecycle_status = 'active'
                                             join ref.countries k0 on k0.id = p0.country_id where c0.lifecycle_status = 'active') c on c.id = f.course_id
        join lateral (select o0.* from catalogue.course_fees o0 where o0.course_id = f.course_id and o0.id <> f.id and o0.status = 'superseded' and o0.fee_type = f.fee_type and o0.audience is not distinct from f.audience
                         and o0.campus_id is not distinct from f.campus_id and o0.fee_year <= f.fee_year and o0.amount is distinct from f.amount and o0.evidence_id is not null order by o0.updated_at desc limit 1) o on true
       where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.evidence_id is not null
         and f.fee_year = security.d74_reporting_year_v1() and not exists (select 1 from catalogue.course_fees f2 where f2.course_id = f.course_id and f2.id <> f.id and f2.status = 'active' and f2.fee_type = f.fee_type and f2.audience = f.audience)
         and not exists (select 1 from pipeline.manual_locks l where l.entity_id = f.course_id)),
    one as (select c.*, row_number() over (partition by c.country order by c.provider_id) cn from c where c.rn = 1)
    select one.*, one.country <> first_value(one.country) over (order by one.country) other from one where one.cn <= 2 and one.country in (select z.country from one z where z.cn = 2 order by z.country limit 2) order by one.country, one.cn loop
    update catalogue.course_fees set created_at = now() where id = x.new_id;
    -- the first of each country has an earlier fee of the live fee's year (given to it when it has none); the second keeps the year it has
    if x.cn = 1 then x.old_year := x.new_year; end if;
    update catalogue.course_fees set updated_at = now(), fee_year = x.old_year where id = x.old_id;
    insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, row_id, course_id, written_at) values (v_cy, v_job, 'fees', x.new_id, x.course_id, now()) on conflict do nothing;
    v_cases := v_cases || jsonb_build_object('new', x.new_id, 'old', x.old_id, 'amount', x.old_amount, 'course', x.course_id, 'back', x.old_year >= extract(year from now() at time zone 'Australia/Melbourne')); v_cc := v_cc || x.country;
  end loop;
  if jsonb_array_length(v_cases) <> 4 or (select count(distinct z) from unnest(v_cc) z) < 2 then raise exception 'test setup: two universities of each of two countries with an earlier fee are needed, found %', v_cc; end if;
  if (select count(distinct c->'back') from jsonb_array_elements(v_cases) c) <> 2 then raise exception 'test setup: no earlier fee of an ended year'; end if;
  select f.id into v_new from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active'
   where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.evidence_id is not null
     and not exists (select 1 from catalogue.course_fees o where o.course_id = f.course_id and o.id <> f.id and o.fee_type = f.fee_type) and not exists (select 1 from pipeline.manual_locks l where l.entity_id = f.course_id) order by f.id limit 1;
  if v_new is null then raise exception 'test setup: no course without an earlier fee'; end if;
  update catalogue.course_fees set created_at = now() where id = v_new;
  insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, row_id, course_id, written_at) select v_cy, v_job, 'fees', f.id, f.course_id, now() from catalogue.course_fees f where f.id = v_new on conflict do nothing;

  v_n := security.mdg_cycle_receipts_v1(v_cy, v_job);
  for k in select value from jsonb_array_elements(v_cases) loop
    select * into e from pipeline.admin_control_events z where z.created_at >= now() and z.action = 'mdg_cycle_write' and z.detail->>'row_id' = k->>'new';
    if e.id is null or e.detail->>'write' is distinct from 'replace' then raise exception '(1) the receipt says %', e.detail->>'write'; end if;
    if jsonb_array_length(e.detail->'before') <> 1 then raise exception '(5) % rows are named, one was superseded in this write', jsonb_array_length(e.detail->'before'); end if;
    if e.detail #>> '{before,0,fee_id}' is distinct from k->>'old' or (e.detail #>> '{before,0,amount}')::numeric is distinct from (k->>'amount')::numeric then raise exception '(1) the earlier fee is not kept: %', e.detail->'before'; end if;
    if e.detail #> '{reverse,reactivate}' is distinct from (case when (k->>'back')::boolean then jsonb_build_array(k->'old') else '[]'::jsonb end) or e.detail->'superseded_row_ids' <> jsonb_build_array(k->'old') or e.detail #>> '{reverse,status}' <> 'inactive' or not (e.detail->>'reversible')::boolean then raise exception '(1) the way back says %', e.detail->'reverse'; end if;
    v := security.pilot_write_validate_v1(e.id, 0, true);
    if v->>'code' in ('NOT_FOUND', 'NOT_A_RECEIPT') or coalesce(v->>'reason', '') in ('no_row_named', 'no_route', 'row_missing', 'no_evidence_cited') then raise exception '(3) the validator says %', v; end if;
  end loop;
  select * into e from pipeline.admin_control_events z where z.created_at >= now() and z.action = 'mdg_cycle_write' and z.detail->>'row_id' = v_new::text;
  if e.detail->>'write' is distinct from 'insert' or e.detail->'before' <> 'null'::jsonb or e.detail->'reverse' <> '{"status": "inactive"}'::jsonb or e.detail ? 'superseded_row_ids' then raise exception '(2) a first fill says %', e.detail - 'after'; end if;

  -- (4) word for word what the receipts say: the written row gets reverse.status, the rows under reverse.reactivate become active
  for e in select z.detail from pipeline.admin_control_events z where z.created_at >= now() and z.action = 'mdg_cycle_write' and (z.detail->>'row_id' = v_new::text or z.detail->>'row_id' in (select c->>'new' from jsonb_array_elements(v_cases) c)) loop
    update catalogue.course_fees set status = e.detail #>> '{reverse,status}', updated_at = now() where id = (e.detail->>'row_id')::uuid;
    update catalogue.course_fees set status = 'active', updated_at = now() where id::text in (select jsonb_array_elements_text(coalesce(e.detail #> '{reverse,reactivate}', '[]'::jsonb)));
  end loop;
  perform security.gdam_publish_v1(array(select (c->>'course')::uuid from jsonb_array_elements(v_cases) c), 'courses', 'fees');  -- as security.value_restore_v1 publishes
  for k in select value from jsonb_array_elements(v_cases) loop
    if not (k->>'back')::boolean then
      if exists (select 1 from catalogue.course_fees f where f.course_id::text = k->>'course' and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international') then raise exception '(4) a fee of an ended year is live'; end if;
      continue;
    end if;
    if not exists (select 1 from catalogue.course_fees f where f.id::text = k->>'old' and f.status = 'active') or exists (select 1 from catalogue.course_fees f where f.id::text = k->>'new' and f.status = 'active') then
      raise exception '(4) the earlier fee is not live again'; end if;
    if exists (select 1 from catalogue.courses c cross join lateral (values (public.website_v3_course(c.stable_key)), (public.zoho_v3_course(c.stable_key, null))) y(j)
                where c.id::text = k->>'course' and (y.j #>> '{item,tuition,amount}')::numeric is distinct from (k->>'amount')::numeric) then
      raise exception '(4) a feed does not show the earlier fee: %', (select jsonb_build_array(c.stable_key, k->'amount', public.website_v3_course(c.stable_key) #> '{item,tuition}', public.zoho_v3_course(c.stable_key, null) #> '{item,tuition}') from catalogue.courses c where c.id::text = k->>'course'); end if;
  end loop;
  if exists (select 1 from catalogue.course_fees f0 join catalogue.course_fees f on f.course_id = f0.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' where f0.id = v_new) then
    raise exception '(4) a first fill taken back leaves a fee'; end if;

  if security.mdg_cycle_receipts_v1(v_cy, v_job) <> 0 then raise exception '(6) a second call files a receipt again'; end if;
  raise exception 'CF-DBTEST-PASSED s2392: four replaced fees of % keep the earlier one, one first fill does not, % receipts in the job; the way back shows % earlier fees on both feeds again, and none for an ended year or after the first fill', v_cc, v_n, (select count(*) from jsonb_array_elements(v_cases) c where (c->>'back')::boolean);
end $t$;
