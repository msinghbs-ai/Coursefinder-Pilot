-- CF-247 s2161 The intake writers take signed reads of the switched-on intakes module's declared view of the course's bound page (COORD-S1
-- release 142, P0, 22 Dec 2026 18:54), rolled back, on the two signed fields_v1 jobs release 142 names (by id prefix: 6282db02 and 2ee1ff61).
--   (1) setup: both jobs exist, ran fields_v1 and hold signed intake reads of copies that are not bound pages;
--   (2) security.intake_view_bound_course_v1 names one course for most of those reads; each named course's bound page is another copy, the copy
--       is its declared view (security.d74_same_course_page_v2) and the read names the course; a bound page's own read, a read that is not the
--       international view, and the read under another job are named for no course;
--   (3) security.intake_view_reads_v1 returns, for a named course, a signed read of a view copy that names it;
--   (4) Admit now's insert path (security.admit_now_intakes_v1) on courses with no active intake row and a view read that read intakes writes
--       rows whose evidence is the view copy (filled > 0);
--   (5) security.reader_job_admit_intakes_governed_v2 on each job is governed (no longer "no intake readings") and its writer reports rows;
--       no active row of the university is written with a date off the read.
-- A missing prerequisite fails the test (s2161-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jobs uuid[]; j uuid; v_prov uuid; n_reads int; n_named int; n_bad int; r jsonb; c1 uuid; v_ev uuid; v_out jsonb; v_bound_ev uuid;
        v_nr uuid[]; v_res text := ''; n_rows int; n_view int; v_before uuid[];
begin
  -- (1)
  select array_agg(x.id order by x.created_at) into jobs from pipeline.reader_jobs x
   where left(x.id::text, 8) in ('6282db02', '2ee1ff61') and x.route = 'fields_v1';
  if cardinality(jobs) is distinct from 2 then raise exception 's2161-setup: % of the two named jobs found', coalesce(cardinality(jobs), 0); end if;
  select count(*) into n_reads from pipeline.reader_job_item_results r
   where r.job_id = any (jobs) and r.status = 'ok' and r.output->>'intake_status' = 'read'
     and not exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = r.evidence_id and b.status = 'bound');
  if n_reads < 50 then raise exception 's2161-setup: only % intake reads of unbound copies in the two jobs', n_reads; end if;

  -- (2)
  select count(*) filter (where cid is not null),
         count(*) filter (where cid is not null and (g.evidence_id = x.evidence_id or not security.d74_same_course_page_v2(g.provider_id, g.url, a.source_url)
                                                     or not security.intake_read_names_course_v1(cid, c.course_code, x.output, g.url)))
    into n_named, n_bad
    from (select r.job_id, r.evidence_id, r.output, security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output) cid
            from pipeline.reader_job_item_results r
           where r.job_id = any (jobs) and r.status = 'ok' and r.output->>'intake_status' = 'read') x
    join pipeline.evidence_artifacts a on a.id = x.evidence_id
    left join pipeline.coverage_course_pages g on g.course_id = x.cid and g.status = 'bound'
    left join catalogue.courses c on c.id = x.cid;
  if n_named < n_reads * 0.9 then raise exception '(2) only % of % view reads were named for a course', n_named, n_reads; end if;
  if n_bad > 0 then raise exception '(2) % named reads fail the view, own-page or identity proof', n_bad; end if;
  v_res := v_res || format('(2) %s of %s view reads named for one course; ', n_named, n_reads);
  -- negatives
  select r.job_id, r.evidence_id, r.output, security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output)
    into j, v_ev, v_out, c1
    from pipeline.reader_job_item_results r where r.job_id = any (jobs) and r.status = 'ok' and r.output->>'intake_status' = 'read'
     and security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output) is not null limit 1;
  if security.intake_view_bound_course_v1(j, v_ev, v_out || jsonb_build_object('international_view', false)) is not null then
    raise exception '(2) a read that is not the international view was named'; end if;
  if security.intake_view_bound_course_v1(gen_random_uuid(), v_ev, v_out) is not null then
    raise exception '(2) a copy was named under a job that did not read it'; end if;
  select g.evidence_id into v_bound_ev from pipeline.coverage_course_pages g where g.course_id = c1 and g.status = 'bound';
  if security.intake_view_bound_course_v1(j, v_bound_ev, v_out) is not null then raise exception '(2) a bound page was named as a view copy'; end if;
  select c.provider_id into v_prov from catalogue.courses c where c.id = c1;
  v_before := array(select i.id from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_prov where i.status = 'active');

  -- (3)
  select count(*) into n_view from security.intake_view_reads_v1(c1) v
   where security.intake_view_bound_course_v1(v.job_id, v.evidence_id, v.output) = c1;
  if n_view <> 1 then raise exception '(3) the newest view read of a named course was not returned (% rows)', n_view; end if;

  -- (4) Admit now's insert path on named courses with no active intake row
  v_nr := array(select distinct x.cid from (select security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output) cid
                                              from pipeline.reader_job_item_results r
                                             where r.job_id = any (jobs) and r.status = 'ok' and r.output->>'intake_status' = 'read') x
                 where x.cid is not null
                   and not exists (select 1 from catalogue.course_intakes i where i.course_id = x.cid and i.status = 'active')
                   and exists (select 1 from security.intake_view_reads_v1(x.cid) v where v.output->>'intake_status' = 'read'));
  if coalesce(cardinality(v_nr), 0) > 0 then
    r := security.admit_now_intakes_v1(v_prov, v_nr, gen_random_uuid(), null);
    select count(*) into n_rows from catalogue.course_intakes i
     where i.course_id = any (v_nr) and i.status = 'active'
       and not exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = i.evidence_id and b.status = 'bound');
    if n_rows = 0 then raise exception '(4) Admit now wrote no row from a view read for % courses: %', cardinality(v_nr), left(r::text, 600); end if;
    v_res := v_res || format('(4) Admit now: %s courses, %s rows from view copies, counts %s; ', cardinality(v_nr), n_rows, left((r - 'receipts')::text, 300));
  else
    v_res := v_res || '(4) no named course without an active intake row; ';
  end if;

  -- (5) the governed route on each job
  foreach j in array jobs loop
    r := security.reader_job_admit_intakes_governed_v2(j, 's2161-test', null);
    if (r->>'governed') is distinct from 'true' then raise exception '(5) job % not governed: %', left(j::text, 8), left(r::text, 400); end if;
    v_res := v_res || format('(5) %s claimed %s held %s rows %s; ', left(j::text, 8), r->>'claimed', r->>'held',
                             coalesce(jsonb_array_length(case when jsonb_typeof(r->'admit'->'rows') = 'array' then r->'admit'->'rows' end), 0));
  end loop;
  select count(*) into n_rows from catalogue.course_intakes i
    join catalogue.courses c on c.id = i.course_id and c.provider_id = v_prov
   where i.status = 'active' and i.start_date is not null and not i.id = any (v_before)
     and not exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = i.evidence_id and b.status = 'bound')
     and not exists (select 1 from pipeline.reader_job_item_results r, jsonb_array_elements(case when jsonb_typeof(r.output->'intakes') = 'array' then r.output->'intakes' else '[]'::jsonb end) e
                      where r.evidence_id = i.evidence_id and r.status = 'ok' and (e->>'date' = i.start_date::text or e->>'date' is null));
  if n_rows > 0 then raise exception '(5) % written rows carry a date their evidence read does not print', n_rows; end if;
  select count(*) into n_rows from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_prov
   where i.status = 'active' and not i.id = any (v_before);
  v_res := v_res || format('rows written in the test: %s', n_rows);
  raise exception 'CF-DBTEST-PASSED s2161: %', v_res;
end $t$;
