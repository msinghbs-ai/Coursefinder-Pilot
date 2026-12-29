-- Guards: CF-247 s2270 Intakes-PlanAcceptsOwnCopyIdentity (COORD-S1 release 439 section 5). Run after its migration in one transaction, then rolled back.
-- The one university named is test data (S1-UniAdmit 29 December 21:24 section 5); every other row is taken by query. Nothing is fetched or read again.
--   (A) that university: every undated intake whose address check is "unproven" while its own copy proves exactly this course is no longer skipped as "page not
--       proved"; one whose copy proves no course, or another, still is;
--   (B) everywhere (every unproven row, a sample of the refused): of the rows skipped earlier as "page not proved", those whose address check refuses are skipped as before, whatever their copy proves; the
--       opened rows are counted by outcome, and each planned fill is put to the fill gate, by university (what the calendar step would write in time);
--   (C) where the plan and the gate would write an opened row of that university, up to three courses are written by security.intake_dates_apply_v1: each
--       filled row has the planned date and an event. On 29 December there is none: every opened row stops at the plan's next rule, which the counts name.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  t0 timestamptz := clock_timestamp(); v_p uuid; v_rows jsonb := '{}'::jsonb; q record; v_ids uuid[]; v_fams text[]; v_gate jsonb; v_out jsonb := '{}'::jsonb; v_k text; v_open int := 0; v_ref int := 0; v_ref_ok int := 0; v_none int := 0;
  v_bad text := ''; v_seen int := 0; v_write uuid[] := '{}'; v_plan jsonb := '{}'::jsonb; r jsonb; v_n int; v_chg int; v_part uuid[]; i int; v_left int := 0; v_w jsonb := '{}'::jsonb;
begin
  select id into v_p from catalogue.providers where display_name = 'University of Waikato';
  -- undated rows skipped earlier for their page (the named university, then every other unproven one, then a sample of refusals), with the address check's answer and what its own copy proves
  for q in select n.id, n.course_id, n.provider_id, security.course_page_check_v1(n.course_id, n.source_url, null, null) ->> 'verdict' v,
                  coalesce((select count(*) = 1 and bool_and(x.course_id = n.course_id) from security.course_identity_v2(n.provider_id, n.evidence_id) x), false) own
             from (select i.id, i.course_id, c.provider_id, i.evidence_id, e.source_url from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active'
                     join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = i.evidence_id
                    where d.outcome = 'skipped' and d.reason like 'page not proved%' and (i.intake_year is null or i.start_date is null or i.application_deadline is null)
                    order by case when c.provider_id = v_p then 0 when d.reason like '%(E16 refuse)%' then 1 else 2 end, row_number() over (partition by d.reason like '%(E16 refuse)%' order by i.id) > 40, i.id limit 560) n loop
    if clock_timestamp() - t0 > interval '50 seconds' then v_left := 1; exit; end if;
    v_rows := v_rows || jsonb_build_object(q.id::text, jsonb_build_object('c', q.course_id, 'p', q.provider_id, 'v', q.v, 'own', q.own));
  end loop;
  -- their revisit date is brought forward inside this test only, so the plan looks at them today
  update pipeline.course_intake_dates d set next_revisit_at = now() - interval '1 day' where v_rows ? d.intake_id::text;
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '') from (select distinct z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved') pp
                    cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
  v_ids := array(select c from (select distinct (e.value ->> 'c')::uuid c, (e.value ->> 'p')::uuid = v_p w from jsonb_each(v_rows) e) z order by z.w desc, c);
  for i in 0 .. (cardinality(v_ids) - 1) / 40 loop
    if clock_timestamp() - t0 > interval '85 seconds' then v_left := v_left + 2; exit; end if;
    v_part := v_ids[i * 40 + 1 : i * 40 + 40];
    for q in select z.* from security.intake_dates_plan_v3(v_part, 5000) z where v_rows ? z.intake_id::text loop
      v_seen := v_seen + 1; r := v_rows -> q.intake_id::text;
      if r ->> 'v' = 'unproven' and (r ->> 'own')::boolean then
        v_open := v_open + 1;
        if coalesce(q.reason, '') like 'page not proved%' then v_bad := v_bad || ' own copy still refused ' || q.intake_id; end if;
        v_k := case when q.outcome = 'filled' then 'planned' else coalesce(q.outcome, '-') || ': ' || left(coalesce(q.reason, '-'), 110) end;
        if q.outcome = 'filled' then
          v_gate := security.intake_fill_gate_v2(q.intake_id, q.periods, q.page_quote, q.deadline_quote, q.new_deadline is not null, v_fams, coalesce(q.new_year, extract(year from q.new_start)::int));
          v_k := case when v_gate ? 'hold' then 'gate ' || (v_gate ->> 'hold') else 'would write' end;
          if v_k = 'would write' then
            v_w := jsonb_set(v_w, array[(select left(p.display_name, 24) from catalogue.providers p where p.id = q.provider_id)], to_jsonb(coalesce((v_w ->> (select left(p.display_name, 24) from catalogue.providers p where p.id = q.provider_id))::int, 0) + 1));
            if q.provider_id = v_p and q.new_start is not null and cardinality(v_write) < 3 and not q.course_id = any (v_write) then v_write := v_write || q.course_id; end if;
            if q.course_id = any (v_write) then v_plan := v_plan || jsonb_build_object(q.intake_id::text, q.new_start); end if;
          end if;
        end if;
        v_k := case when q.provider_id = v_p then 'named: ' else 'others: ' end || v_k;
        v_out := jsonb_set(v_out, array[v_k], to_jsonb(coalesce((v_out ->> v_k)::int, 0) + 1));
      elsif r ->> 'v' is distinct from 'pass' then
        if r ->> 'v' = 'refuse' then v_ref := v_ref + 1; if (r ->> 'own')::boolean then v_ref_ok := v_ref_ok + 1; end if; else v_none := v_none + 1; end if;
        if q.outcome = 'filled' then v_bad := v_bad || ' filled without proof ' || q.intake_id; end if;
        if coalesce(q.reason, '') not like 'page not proved%' and coalesce(q.reason, '') not in ('intakes locked by hand', 'course held', 'intake is not a month', 'page refused for this course')
           and coalesce(q.reason, '') not like 'no valid academic calendar%' then v_bad := v_bad || ' no longer refused ' || q.intake_id || ' ' || coalesce(q.reason, '-'); end if;
      end if;
    end loop;
  end loop;
  if v_bad <> '' then raise exception 's2270 (A/B):%', left(v_bad, 600); end if;
  if v_open = 0 or v_ref = 0 then raise exception 's2270 setup: nothing opened, or no refusal to compare: % % % refused %', v_open, v_out, v_w, v_ref; end if;
  -- (C)
  v_n := 0;
  if cardinality(v_write) > 0 then
    r := security.intake_dates_apply_v1(v_write, 200);
    select count(*), count(*) filter (where i.start_date is distinct from (v_plan ->> i.id::text)::date or not exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = i.id and w.outcome = 'filled' and w.run_at >= t0 - interval '1 minute'))
      into v_n, v_chg from catalogue.course_intakes i where v_plan ? i.id::text;
    if v_n = 0 or v_chg <> 0 or (r ->> 'filled')::int < v_n then raise exception 's2270 (C): % planned, % wrong, answer %', v_n, v_chg, r; end if;
  end if;
  raise exception 'CF-DBTEST-PASSED s2270: % rows looked at (stopped by time: %); opened % %; would write by university %; still refused % (% of them with a copy proving the course), still unproven %; written % rows on % courses; % s',
    v_seen, v_left, v_open, v_out, v_w, v_ref, v_ref_ok, v_none, v_n, cardinality(v_write), round(extract(epoch from clock_timestamp() - t0));
end $t$;
