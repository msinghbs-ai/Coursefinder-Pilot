-- Guards: CF-247 s2263 Intakes-ReproofReceiptOnUnchanged, widened by COORD-S1 release 437 section 3: a new dated start keeps its own receipt. Run after its
-- migration in one transaction, then rolled back. The universities are named here only as test data: those whose starts S1-UniAdmit wrote on 29 December.
-- Their live dated starts from the page writer are set aside inside this transaction (inactive, another key), and the newest stored read of each
-- start's own copy, read with the switched-on setup, is given to the writer again under the course's fence. Nothing is fetched and nothing is read again.
--   (A) every start the writer adds leaves exactly one dated_insert receipt naming its row, copy, hash and date, reversible; no start without one;
--   (B) each added start has the date and the copy of one that was set aside (nothing new is invented by the replay);
--   (C) the same reads a second time add no start and leave no receipt of any kind;
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_ps uuid[] := array['39301fa8-bff2-4389-bbcd-32d8415fae04', '248374d1-0629-41cd-a6f4-0804c422a4ff', '34616965-b2b7-42a7-8da7-50ffbf120958']::uuid[]; v_p uuid; v_name text;
        v_max bigint; v_mid bigint; v_jobs jsonb; j record; v_f jsonb; v_c uuid[]; v_a jsonb; v_old jsonb; v_n int; v_add int; v_rc int; v_bad int; v_again int; v_co int; v_out text := ''; v_held jsonb; pass int;
begin
  foreach v_p in array v_ps loop
    select left(p.display_name, 40) into v_name from catalogue.providers p where p.id = v_p;
    select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
    select coalesce(jsonb_object_agg(i.id, jsonb_build_object('c', i.course_id, 'd', i.start_date, 'e', i.evidence_id)), '{}'::jsonb), count(*) into v_old, v_n
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
     where c.provider_id = v_p and i.status = 'active' and i.start_date is not null and strpos(coalesce(i.source_intake_key, ''), ':page:') > 0;
    if v_n = 0 then raise exception 's2263 part 6 setup: no page writer start at %', v_name; end if;
    -- the newest read of each start's own copy with the switched-on setup, by job; a course goes with one job
    select coalesce(jsonb_agg(jsonb_build_object('job', z.job_id, 'courses', z.cs)), '[]'::jsonb) into v_jobs from (
      select n.job_id, jsonb_agg(n.course_id) cs from (
        select distinct on (g.course_id) g.course_id, r.job_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts ev on ev.id = g.evidence_id
          join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.status = 'ok' and r.evidence_sha256 = ev.content_hash and r.output ->> 'intake_status' = 'read'
          join pipeline.reader_jobs rj on rj.id = r.job_id and rj.route = 'fields_v1' and rj.state = 'done'
         where g.status = 'bound' and g.course_id in (select (x.value ->> 'c')::uuid from jsonb_each(v_old) x) and security.d74_job_mapping_active_v1(v_p, r.job_id, 'intakes')
         order by g.course_id, r.recorded_at desc, r.job_id) n group by n.job_id) z;
    v_held := '{}'::jsonb;
    for pass in 1..2 loop
      for j in select (x ->> 'job')::uuid job, array(select y::uuid from jsonb_array_elements_text(x -> 'courses') y) cs from jsonb_array_elements(v_jobs) x loop
        v_f := security.mdg_governed_begin_v1('s2263-test6:' || j.job || ':' || pass, j.cs, array['intakes'], null);
        v_c := array(select x::uuid from jsonb_array_elements_text(coalesce(v_f -> 'claimed', '[]'::jsonb)) x);
        perform security.mdg_present_v1(v_f);
        if pass = 1 then
          update catalogue.course_intakes i set status = 'inactive', source_intake_key = i.source_intake_key || ':s2263-test' where v_old ? i.id::text and i.course_id = any (v_c);
        end if;
        v_a := security.reader_job_admit_intakes_v1(j.job, v_f || jsonb_build_object('scope_courses', to_jsonb(v_c)));
        if pass = 1 then
          select v_held || coalesce(jsonb_object_agg(t.key, coalesce((v_held ->> t.key)::int, 0) + t.value::int), '{}'::jsonb) into v_held from jsonb_each_text(v_a -> 'counts') t;
        end if;
        perform security.mdg_governed_end_v1(v_f, 's2263_test');
      end loop;
      if pass = 1 then select coalesce(max(id), 0) into v_mid from pipeline.admin_control_events; end if;
    end loop;
    -- (A)
    select count(*), count(distinct i.course_id), count(*) filter (where 1 <> (select count(*) from pipeline.admin_control_events a join pipeline.evidence_artifacts e on e.id = i.evidence_id
                  where a.id > v_max and a.id <= v_mid and a.area = 'intakes' and a.action = 'dated_insert' and a.target = i.id::text and a.detail ->> 'row_id' = i.id::text and a.detail ->> 'contract' = 'pilot_write_v1'
                    and a.detail #>> '{after,start_date}' = i.start_date::text and a.detail #>> '{evidence,id}' = i.evidence_id::text and a.detail #>> '{evidence,sha256}' = e.content_hash
                    and a.detail #>> '{reverse,deactivate}' = i.id::text and a.detail ->> 'reversible' = 'true' and coalesce(a.detail ->> 'reader_build', '') <> '')),
           -- (B)
           count(*) filter (where not exists (select 1 from jsonb_each(v_old) o where o.value ->> 'c' = i.course_id::text and o.value ->> 'd' = i.start_date::text))
      into v_add, v_co, v_bad, v_rc
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
     where c.provider_id = v_p and i.status = 'active' and i.start_date is not null and strpos(coalesce(i.source_intake_key, ''), ':page:') > 0 and not (v_old ? i.id::text);
    if v_add = 0 or v_bad <> 0 then raise exception 's2263 part 6 (A): % of % added starts at % without exactly one receipt of their own; counts %', v_bad, v_add, v_name, v_held; end if;
    if (select count(*) from pipeline.admin_control_events a where a.id > v_max and a.id <= v_mid and a.action = 'dated_insert') <> v_add then raise exception 's2263 part 6 (A): receipts and added starts differ at %', v_name; end if;
    -- (C)
    select count(*) into v_again from pipeline.admin_control_events a where a.id > v_mid and a.action in ('dated_insert', 'intake_reproof');
    if v_again <> 0 then raise exception 's2263 part 6 (C): the same reads left % more receipts at %', v_again, v_name; end if;
    v_out := v_out || case when v_out = '' then '' else '; ' end || v_name || ' ' || v_n || ' set aside, ' || v_add || ' added again on ' || v_co || ' courses, each with one receipt, ' || v_rc || ' with another date, counts ' || v_held::text;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2263 new starts: %; 0 receipts on the second pass', v_out;
end $t$;
