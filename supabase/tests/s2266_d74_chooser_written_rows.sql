-- Guards: CF-247 s2266 D74-ChooserOwnField, S1-Acceptance's condition of 29 December 2026 21:53 section 7 and COORD-S1 release 439 section 3. Run after s2260 and
-- s2266 in one transaction, then rolled back. The tick picks a few jobs at a time; here every closing-date job of the four
-- universities S1-Acceptance counted new readings for, that passes the field's own rule, is given to the real writer to the end of its rows, as the tick
-- would do over time.
--   (A) the domestic pages of read 3d02d36a and course 031945E get no closing date;
--   (B) every date written is on a page of the course's own, with its receipt; the message lists each university's count and what was held, by reason.
-- The universities, the course and the read are named as test data only. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_ps text[] := array['36086f5e-9fe0-4878-aa40-1897a7d8cb24', 'de6d32b0-f91b-4dd0-a3da-a542f1aba5f2', '9cc8ef21-52ec-4c18-849a-598ba1072459', '8e1adb6c-e069-43db-9584-bd054255e702'];
        v_year int := security.d74_reporting_year_v1(); v_max bigint; c record; b jsonb; v_jobs int := 0; i int; v_bad int; v_no_receipt int; v_out jsonb; v_held jsonb; v_t timestamptz := clock_timestamp(); v_left int := 0; v_g int; v_seen int; v_b0 timestamptz := clock_timestamp();
begin
  select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
  for c in
    with j0 as materialized (
      select distinct (map ->> 'provider_id')::uuid pid, j.id jid, coalesce(j.finished_at, j.created_at) fin
        from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id cross join lateral jsonb_array_elements(m.mappings) map
       where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = v_year
         and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
         and map ->> 'provider_id' = any (v_ps)),
    j1 as materialized (select j0.* from j0 where exists (select 1 from (select 1 from pipeline.reader_job_item_results r where r.job_id = j0.jid and r.status = 'ok'
                                                            and jsonb_typeof(r.output -> 'closing_date') = 'object' limit 1) h))
    select j1.* from j1 where security.d74_job_mapping_qualified_v1(j1.pid, j1.jid, 'intakes') order by (j1.jid::text like '3d02d36a%') desc, j1.fin desc, j1.jid
  loop
    if clock_timestamp() > v_t + interval '85 seconds' then v_left := v_left + 1; continue; end if;
    v_jobs := v_jobs + 1;
    for i in 1..25 loop  -- fixed: test bound; a job ends when it has no row left
      b := security.d74_deadline_batch_v1(c.pid, c.jid, v_year, 40, null::uuid[]);
      exit when b ->> 'reason' = 'NO_STRUCTURED_DEADLINE_ROWS' or b ->> 'state' in ('held', 'busy');
    end loop;
    if b ->> 'reason' = 'MAPPING_VERSION_NOT_QUALIFIED' then raise exception 's2266 rows: the writer refuses job % that its own rule passes', c.jid; end if;
  end loop;
  -- (A)
  select count(*), count(*) filter (where d.reason = 'ADMITTED') into v_seen, v_g from pipeline.d74_row_dispositions d join pipeline.d74_field_batches fb on fb.id = d.batch_id
   where fb.job_id::text like '3d02d36a%' and fb.field = 'deadline' and fb.created_at >= v_b0 - interval '5 minutes';
  if v_seen = 0 then raise exception 's2266 rows (A): the read with the domestic pages was not judged, so nothing is shown'; end if;
  if v_g <> 0 then raise exception 's2266 rows (A): % domestic pages of the read 3d02d36a gave a closing date', v_g; end if;
  select count(*) into v_bad from pipeline.admin_control_events a join catalogue.courses k on k.id::text = a.detail ->> 'course_id'
   where a.id > v_max and a.action = 'pilot_write_v1' and a.detail ->> 'field' = 'application_deadline' and k.course_code = '031945E';
  if v_bad <> 0 then raise exception 's2266 rows (A): course 031945E got a closing date'; end if;
  -- (B)
  select count(*) into v_no_receipt from pipeline.admin_control_events a join pipeline.evidence_artifacts e on e.id::text = a.detail #>> '{evidence,id}'
   where a.id > v_max and a.action = 'pilot_write_v1' and a.detail ->> 'field' = 'application_deadline'
     and (security.provider_page_host_v1((a.detail ->> 'provider_id')::uuid, e.source_url) <> 'own' or security.d74_domestic_course_url_v2((a.detail ->> 'provider_id')::uuid, e.source_url)
          or e.source_url ~* '[?&]location=dom');
  if v_no_receipt <> 0 then raise exception 's2266 rows (B): % dates written from a page that is not the course''s own international one', v_no_receipt; end if;
  select coalesce(jsonb_object_agg(z.nm, z.l), '{}'::jsonb) into v_out from (
    select left(p.display_name, 30) nm, jsonb_agg(k.course_code || ' ' || (a.detail #>> '{after,application_deadline}') order by k.course_code) l
      from pipeline.admin_control_events a join catalogue.courses k on k.id::text = a.detail ->> 'course_id' join catalogue.providers p on p.id = k.provider_id
     where a.id > v_max and a.action = 'pilot_write_v1' and a.detail ->> 'field' = 'application_deadline' group by p.id, p.display_name) z;
  select coalesce(jsonb_object_agg(z.r, z.n), '{}'::jsonb) into v_held from (select d.reason r, count(*) n from pipeline.d74_row_dispositions d join pipeline.d74_field_batches fb on fb.id = d.batch_id
     where fb.field = 'deadline' and fb.created_at >= now() group by 1) z;
  raise exception 'CF-DBTEST-PASSED s2266 rows: % jobs judged to the end (% not reached in time); written %; all rows by outcome %; the domestic read: % rows judged, 0 written; 031945E: 0', v_jobs, v_left, v_out, v_held, v_seen;
end $t$;
