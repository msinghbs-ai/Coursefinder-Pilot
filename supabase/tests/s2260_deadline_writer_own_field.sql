-- Guards: CF-247 s2260 Deadline-WriterChecksOwnField (COORD-S1 release 430 section 2). Run after its migration in one transaction, then rolled back.
--   (A) the finished reader job COORD-S1 names (read with the switched-on starts setup of a university whose fees run at another version): the
--       all-module rule refuses it; the closing-date writer now takes it, writes every row the job's own proof calls verified, once, each with its
--       receipt, gives every other row its proof's own reason, and changes no other start of the university and no other column;
--   (B) a finished job no switched-on version qualifies: all three writers still hold it by MAPPING_VERSION_NOT_QUALIFIED;
--   (C) a university whose modules all run at one version: all three writers pass the gate as before;
--   (D) every finished job of the look-back: none that passed the all-module rule on the running build is refused by a new gate; none with no matching
--       module passes one; for duration and delivery a job of an older build no longer passes (COORD-S1, 29 Dec 20:30), counted.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_year int := security.d74_reporting_year_v1(); v_job uuid := '34095e52-b695-48a2-9050-a98fb2be130f'; v_pid uuid; v_proof jsonb; v_want int; v_all int; b jsonb;
        v_batch uuid; v_before jsonb; v_after jsonb; v_dates jsonb; j record; f text; v_jobs int; v_old int; v_dl int; v_any int; v_lost int; v_leak int; v_seen int; v_older int; v_build text := security.reader_build_intended_v1() ->> 'build';
begin
  -- (A)
  select (map->>'provider_id')::uuid into v_pid from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.mappings) map
   where m.job_id = v_job and pg_input_is_valid(map->>'provider_id', 'uuid') limit 1;
  if v_pid is null then raise exception 's2260 (A): the named job is not held'; end if;
  if security.d74_job_mapping_qualified_v1(v_pid, v_job) then raise exception 's2260 (A): the all-module rule already passes this job; the case is gone'; end if;
  select coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb), count(*) filter (where p.reason = 'ROW_VERIFIED'), count(*) into v_proof, v_want, v_all
    from security.d74_deadline_proofs_pick_v1(v_pid, v_job, v_year) p;
  if v_want < 1 then raise exception 's2260 (A): the job proves no closing date now'; end if;
  select jsonb_object_agg(i.id, to_jsonb(i) - 'updated_at') into v_before from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = v_pid;
  b := security.d74_deadline_batch_v1(v_pid, v_job, v_year, 1000, null::uuid[]);
  if not pg_input_is_valid(b->>'batch', 'uuid') then raise exception 's2260 (A): the writer did not take the job: %', b; end if;
  v_batch := (b->>'batch')::uuid;
  if exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = v_batch
              and d.reason is distinct from (select case when x->>'reason' = 'ROW_VERIFIED' then 'ADMITTED' else x->>'reason' end from jsonb_array_elements(v_proof) x
                                              where (x->>'evidence_id')::uuid = d.evidence_id and (x->>'row_number')::bigint = d.row_number)) then
    raise exception 's2260 (A): a row''s result is not its proof''s own'; end if;
  select count(*) into v_seen from pipeline.d74_row_dispositions d where d.batch_id = v_batch;
  if v_seen <> least(v_all, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int) then raise exception 's2260 (A): % of % rows given a result', v_seen, v_all; end if;
  if (select count(distinct d.receipt_id) from pipeline.d74_row_dispositions d join pipeline.admin_control_events a on a.id = d.receipt_id
       where d.batch_id = v_batch and d.reason = 'ADMITTED' and a.action = 'pilot_write_v1' and a.detail->>'reader_job_id' = v_job::text
         and a.detail #>> '{evidence,sha256}' = d.sha256 and a.target = d.proposed_value->>'intake_id') <> v_want then
    raise exception 's2260 (A): not every written row has its own receipt'; end if;
  select jsonb_object_agg(i.id, to_jsonb(i) - 'updated_at') into v_after from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = v_pid;
  select jsonb_object_agg(d.proposed_value->>'intake_id', d.proposed_value->'application_deadline') into v_dates
    from pipeline.d74_row_dispositions d where d.batch_id = v_batch and d.reason = 'ADMITTED';
  if exists (select 1 from jsonb_each(v_after) a full join jsonb_each(v_before) o using (key)
              where a.value is distinct from case when v_dates ? key then o.value || jsonb_build_object('application_deadline', v_dates->key) else o.value end) then
    raise exception 's2260 (A): a start or a column outside the verified closing dates changed'; end if;

  -- (B) and (C)
  for j in
    select * from (
      (select 'B' part, q.pid, q.jid from (select distinct (map->>'provider_id')::uuid pid, r.id jid, r.finished_at from pipeline.reader_job_manifests m join pipeline.reader_jobs r on r.id = m.job_id
              cross join lateral jsonb_array_elements(m.mappings) map where r.state = 'done' and r.route = 'fields_v1' and r.finished_at > now() - interval '7 days'
               and pg_input_is_valid(map->>'provider_id', 'uuid')) q
        where exists (select 1 from pipeline.mapping_module_state s where s.provider_id = q.pid)
          and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = q.pid and security.d74_job_mapping_active_v1(q.pid, q.jid, s.module))
        order by q.finished_at desc limit 1)
      union all
      (select 'C', q.pid, q.jid from (select distinct (map->>'provider_id')::uuid pid, r.id jid, r.finished_at from pipeline.reader_job_manifests m join pipeline.reader_jobs r on r.id = m.job_id
              cross join lateral jsonb_array_elements(m.mappings) map where r.state = 'done' and r.route = 'fields_v1' and r.finished_at > now() - interval '7 days'
               and pg_input_is_valid(map->>'provider_id', 'uuid')) q
        where (select count(*) >= 2 and count(distinct s.active_version) = 1 from pipeline.mapping_module_state s where s.provider_id = q.pid)
          and security.d74_job_mapping_qualified_v1(q.pid, q.jid) and exists (select 1 from pipeline.reader_jobs rj where rj.id = q.jid and rj.reader_build = v_build)
        order by q.finished_at desc limit 1)) z
  loop
    foreach f in array string_to_array('deadline duration delivery', ' ') loop
      b := case f when 'deadline' then security.d74_deadline_batch_v1(j.pid, j.jid, v_year, 0, null::uuid[])
                  when 'duration' then security.d74_duration_batch_v1(j.pid, j.jid, v_year, 0)
                  else security.d74_delivery_batch_v1(j.pid, j.jid, v_year, 0) end;
      if (j.part = 'B') is distinct from (b->>'reason' is not distinct from 'MAPPING_VERSION_NOT_QUALIFIED') then
        raise exception 's2260 (%): % writer answered % for job %', j.part, f, b, j.jid; end if;
      v_leak := coalesce(v_leak, 0) + 1;
    end loop;
  end loop;
  if v_leak is distinct from 6 then raise exception 's2260 (B, C): % of 6 writer answers read', v_leak; end if;

  -- (D)
  select count(*), count(*) filter (where old_ok), count(*) filter (where dl_ok), count(*) filter (where any_ok), count(*) filter (where old_ok and not (dl_ok and (any_ok or not cur))),
         count(*) filter (where not any_mod and (dl_ok or any_ok)), count(*) filter (where old_ok and not cur)
    into v_jobs, v_old, v_dl, v_any, v_lost, v_leak, v_older
    from (select security.d74_job_mapping_qualified_v1(q.pid, q.jid) old_ok,
                 security.d74_job_mapping_qualified_v1(q.pid, q.jid, (select s.module from pipeline.mapping_module_state s where s.provider_id = q.pid and s.module = 'intakes')) dl_ok,
                 q.build is not distinct from v_build cur,
                 exists (select 1 from pipeline.mapping_module_state s where s.provider_id = q.pid and security.d74_job_mapping_qualified_v1(q.pid, q.jid, s.module)) any_mod,
                 exists (select 1 from pipeline.mapping_module_state s join pipeline.reader_jobs rj on rj.id = q.jid and rj.reader_build = v_build
                          where s.provider_id = q.pid and security.d74_job_mapping_qualified_v1(q.pid, q.jid, s.module)) any_ok
            from (select distinct (map->>'provider_id')::uuid pid, r.id jid, r.reader_build build from pipeline.reader_job_manifests m join pipeline.reader_jobs r on r.id = m.job_id
                    cross join lateral jsonb_array_elements(m.mappings) map where r.state = 'done' and r.route = 'fields_v1' and r.finished_at > now() - interval '7 days'
                     and pg_input_is_valid(map->>'provider_id', 'uuid')) q offset 0) x;
  if v_lost <> 0 or v_leak <> 0 or v_jobs = 0 then raise exception 's2260 (D): % jobs, % lost, % passing with no matching module', v_jobs, v_lost, v_leak; end if;

  raise exception 'CF-DBTEST-PASSED s2260: (A) % of % rows written with receipts, nothing else changed; (B) held by all three writers; (C) passed by all three; (D) % jobs: all-module % / closing date % / duration and delivery % (% passed before on an older build only), 0 lost',
    v_want, v_all, v_jobs, v_old, v_dl, v_any, v_older;
end $t$;
