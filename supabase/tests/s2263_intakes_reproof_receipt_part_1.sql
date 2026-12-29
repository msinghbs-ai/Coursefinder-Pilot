-- Guards: CF-247 s2263 Intakes-ReproofReceiptOnUnchanged (COORD-S1 releases 431 section 7 and 432 section 3), university 1 of 5. Run after its migration
-- (and s2240, which it is built on) in one transaction, then rolled back. For each course the newest stored read of its bound page
-- that was read with the switched-on intakes setup (a trial with a draft setup is not one) is given to the intake writer again, claimed and scoped as Admit now does; no page is fetched and nothing is read again.
--   (A) no live start changes in any column but its evidence; each re-proof receipt names its row, this read's copy with the copy's own hash, and the
--       row's date, and passes the receipt rule of Deadline-JoinByAdmittedStart (s2243); (B) the same reads a second time leave no receipt on a start that
--       was live before or already has one;
--   (C) a start under a manual lock has none, nor does any of the seven starts release 432 names;
--   (D) after the courses are published again, every sampled start with a receipt that both feeds showed before is still shown by both.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_p uuid := 'e55396d2-869a-46ef-9d17-841c7eab1313'; v_year int := security.d74_reporting_year_v1(); v_out_ids uuid[] := string_to_array('8345328f-5b1d-44ba-9308-541e09b41541,5077a4c3-e6c8-423c-b7c6-1a6b456feb2f,e7564817-0976-4a86-ba8b-1f4e1afefdd4,1740d9d8-ef8b-4cdf-a1f5-1fed2514500a,553e87ca-3664-488d-8970-a68b4fc435ce,aad78179-f5ed-43ca-82bb-0dd9cfef50fb,1d3be047-eb11-45d8-9507-cafea3805531', ',')::uuid[];
        v_jobs jsonb; j record; v_before jsonb; v_max bigint; v_mid bigint; v_f jsonb; v_c uuid[]; v_a jsonb; v_counts jsonb := '[]'::jsonb; pass int; v_bad int; v_rc int; v_rows int; v_co int;
        v_dated int; v_moved int; v_twice int; v_refused jsonb := '{}'::jsonb; v_val jsonb := '{}'::jsonb; e record; k text; v_seven int; v_with int := 0; v_act uuid[]; v_new int; v_ids uuid[]; v_cs uuid[]; v_shown uuid[]; v_lost int; v_t0 timestamptz := clock_timestamp();
begin
  select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
  select jsonb_object_agg(i.id, to_jsonb(i) - 'evidence_id' - 'updated_at') into v_before
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = v_p and i.status = 'active';
  select count(*) into v_dated from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
   where c.provider_id = v_p and i.status = 'active' and i.intake_year = v_year and i.start_date is not null;
  v_act := array(select q.id from (select distinct rj.id from pipeline.reader_jobs rj join pipeline.reader_job_manifests m on m.job_id = rj.id
                    cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) map
                   where rj.route = 'fields_v1' and rj.state = 'done' and map->>'provider_id' = v_p::text offset 0) q where security.d74_job_mapping_active_v1(v_p, q.id, 'intakes'));
  -- the newest signed read of each course's bound page, by job; the starts named in release 432 section 3 are left out by name
  select coalesce(jsonb_agg(jsonb_build_object('job', z.job_id, 'courses', z.cs)), '[]'::jsonb) into v_jobs from (
    select n.job_id, jsonb_agg(n.course_id) cs from (
      select distinct on (g.course_id) g.course_id, r.job_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.provider_id = v_p
        join pipeline.evidence_artifacts ev on ev.id = g.evidence_id
        join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = ev.content_hash and r.job_id = any (v_act)
       where g.status = 'bound' and exists (select 1 from catalogue.course_intakes i where i.course_id = g.course_id and i.status = 'active' and i.start_date is not null)
         and not exists (select 1 from catalogue.course_intakes i where i.course_id = g.course_id and i.id = any (v_out_ids))
       order by g.course_id, r.recorded_at desc) n group by n.job_id) z;
  for pass in 1..2 loop
    for j in select (x->>'job')::uuid job, array(select y::uuid from jsonb_array_elements_text(x->'courses') y) cs from jsonb_array_elements(v_jobs) x loop
      v_f := security.mdg_governed_begin_v1('s2263-test:' || j.job || ':' || pass, j.cs, array['intakes'], null);
      v_c := array(select x::uuid from jsonb_array_elements_text(coalesce(v_f->'claimed', '[]'::jsonb)) x);
      if cardinality(v_c) > 0 then
        v_a := security.reader_job_admit_intakes_v1(j.job, v_f || jsonb_build_object('scope_courses', to_jsonb(v_c)));
        if pass = 1 then
          v_counts := v_counts || jsonb_build_array(v_a->'counts');
          for e in select x->>'reproof_refused' why, count(*) n from jsonb_array_elements(v_a->'rows') x where x ? 'reproof_refused' group by 1 loop
            v_refused := v_refused || jsonb_build_object(left(e.why, 60), e.n); end loop;
        end if;
      end if;
      perform security.mdg_governed_end_v1(v_f, 's2263_test');
    end loop;
    if pass = 1 then select coalesce(max(id), 0) into v_mid from pipeline.admin_control_events; end if;
  end loop;
  -- a start the first pass itself wrote (not live before) has no start receipt from this writer yet, so its first one may come now: counted apart
  select count(*) filter (where v_before ? (a.detail->>'row_id') or exists (select 1 from pipeline.admin_control_events f where f.id > v_max and f.id < a.id and f.action = 'intake_reproof'
                                                                               and f.detail->>'row_id' = a.detail->>'row_id')),
         count(*) filter (where not (v_before ? (a.detail->>'row_id'))) into v_twice, v_new
    from pipeline.admin_control_events a where a.id > v_mid and a.action = 'intake_reproof';
  if v_twice <> 0 then raise exception 's2263 (B): the same reads left % more receipts', v_twice; end if;
  -- (A)
  select count(*) into v_bad from catalogue.course_intakes i where v_before ? i.id::text and (to_jsonb(i) - 'evidence_id' - 'updated_at') is distinct from v_before->(i.id::text);
  if v_bad <> 0 then raise exception 's2263 (A): % live starts changed beyond their evidence', v_bad; end if;
  select count(*), count(distinct a.detail->>'row_id'), count(distinct a.detail->>'course_id'), count(*) filter (where a.detail#>>'{before,evidence_id}' is distinct from a.detail#>>'{after,evidence_id}'),
         count(*) filter (where not coalesce(i.status = 'active' and i.evidence_id::text = a.detail#>>'{evidence,id}' and i.start_date::text = a.detail#>>'{after,start_date}'
                                     and i.start_date::text = v_before->(i.id::text)->>'start_date' and se.content_hash = a.detail#>>'{evidence,sha256}' and se.storage_path is not null
                                     and security.provider_page_host_v1(v_p, se.source_url) = 'own' and a.target = i.id::text, false))
    into v_rc, v_rows, v_co, v_moved, v_bad
    from pipeline.admin_control_events a left join catalogue.course_intakes i on i.id::text = a.detail->>'row_id' left join pipeline.evidence_artifacts se on se.id = i.evidence_id
   where a.id > v_max and a.action = 'intake_reproof' and v_before ? (a.detail->>'row_id');
  if v_bad <> 0 or v_rc <> v_rows then raise exception 's2263 (A): % receipts, % rows, % not naming their row, copy and date', v_rc, v_rows, v_bad; end if;
  if exists (select 1 from pipeline.admin_control_events a join pipeline.manual_locks m on m.entity = 'course' and m.entity_id::text = a.detail->>'course_id' and m.field in ('intakes', 'all')
              where a.id > v_max and a.action = 'intake_reproof') then raise exception 's2263 (C): a locked start has a receipt'; end if;
  -- the seven starts of release 432 section 3: none has a receipt above; then, as information, how many would get one if their courses were not left out
  select count(*) into v_seven from pipeline.admin_control_events a where a.id > v_max and a.action = 'intake_reproof' and a.detail->>'row_id' = any (array(select x::text from unnest(v_out_ids) x));
  if v_seven <> 0 then raise exception 's2263: % of the seven named starts have a re-proof receipt', v_seven; end if;
  for j in select n.job_id job, array_agg(n.course_id) cs from (
      select distinct on (g.course_id) g.course_id, r.job_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts ev on ev.id = g.evidence_id
        join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = ev.content_hash
       where g.status = 'bound' and g.course_id in (select i.course_id from catalogue.course_intakes i where i.id = any (v_out_ids)) order by g.course_id, r.recorded_at desc) n group by 1 loop
    v_f := security.mdg_governed_begin_v1('s2263-test:named:' || j.job, j.cs, array['intakes'], null);
    v_a := security.reader_job_admit_intakes_v1(j.job, v_f || jsonb_build_object('scope_courses', v_f->'claimed'));
    v_with := v_with + (select count(*) from jsonb_array_elements(v_a->'rows') x where x ? 'reproof_receipt' and (x->>'intake_id')::uuid = any (v_out_ids));
    perform security.mdg_governed_end_v1(v_f, 's2263_test');
  end loop;
  -- (D) a sample of the starts with a receipt: shown by both feeds before (the stored items are not rebuilt yet), and again after a publish
  v_ids := array(select x.id from (select (a.detail->>'row_id')::uuid id from pipeline.admin_control_events a where a.id > v_max and a.action = 'intake_reproof' order by a.id limit 8) x);
  v_shown := array(select x from unnest(v_ids) x where security.intake_readback_v1(x)->>'class' = 'showing');
  if cardinality(v_shown) > 0 then
    v_cs := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (v_shown));
    perform security.gdam_publish_v1(v_cs, 'courses', 'intakes');
    v_lost := (select count(*) from unnest(v_shown) x where security.intake_readback_v1(x)->>'class' is distinct from 'showing');
    if v_lost <> 0 then raise exception 's2263 (D): % of % starts with a receipt are no longer shown after a publish', v_lost, cardinality(v_shown); end if;
  end if;
  -- the write validator's own answer on up to 12 of them (information, not a condition: its on-demand change is s2250)
  for e in select a.id from pipeline.admin_control_events a where a.id > v_max and a.action = 'intake_reproof' order by a.id limit 12 loop
    exit when clock_timestamp() > v_t0 + interval '80 seconds';
    begin v_a := security.pilot_write_validate_v1(e.id); k := coalesce(v_a->>'outcome', v_a->>'state', '?') || coalesce(':' || (v_a->>'reason'), '');
    exception when others then k := 'error:' || left(sqlerrm, 80); end;
    v_val := v_val || jsonb_build_object(k, coalesce((v_val->>k)::int, 0) + 1);
  end loop;
  raise exception 'CF-DBTEST-PASSED s2263 university 1: % dated starts, % receipts on % courses (% took a newer copy), 0 repeated on the second pass (% first receipts on starts the first pass wrote), refused %, named starts 0 of 7 left out by name and % of 7 if they were not, % of % sampled shown before and after a publish, validator %, writer counts %', v_dated, v_rc, v_co, v_moved, v_new, v_refused, v_with, coalesce(cardinality(v_shown), 0), coalesce(cardinality(v_ids), 0), v_val,
    (select jsonb_object_agg(x.key, x.n) from (select t.key, sum(t.value::int) n from jsonb_array_elements(v_counts) c, jsonb_each_text(c) t group by 1) x);
end $t$;
