-- Guards: CF-247 s2380 CycleWrite-StandardReceipt (rehearsal 1, fault F2). Run after its own migration, then rolled back.
-- No university, course or value is written here: the newest cycle jobs that wrote fees and starts are picked at run time.
--   (A) one receipt for each row the job wrote, on the right table, with the course, the copy and its hash;
--   (B) a second call files none: a row receipted in this same write is not receipted twice;
--   (C) the validator takes each as a receipt, finds the row, and finds the copy and its hash;
--   (D) an older row says update and does not claim it can be undone; a row created by this write says insert and how to undo it;
--   (E) the cycle calls it after it records the rows; callers without the service role are refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare d text; v_cy uuid; v_job uuid; v_rows int; v_n int; r record; v jsonb; v_say text := ''; v_row uuid;
begin
  foreach d in array array['fees', 'intakes'] loop
    select w.cycle_id, w.job_id into v_cy, v_job from pipeline.mdg_cycle_writes w where w.domain = d group by 1, 2 having count(*) >= 3 order by max(w.written_at) desc limit 1;
    if v_job is null then raise exception 's2380 setup: no cycle job wrote %', d; end if;
    select count(*) into v_rows from pipeline.mdg_cycle_writes w where w.cycle_id = v_cy and w.job_id = v_job
       and (exists (select 1 from catalogue.course_fees f where f.id = w.row_id) or exists (select 1 from catalogue.course_intakes i where i.id = w.row_id));
    -- (D) one row as if this write had created it
    select w.row_id into v_row from pipeline.mdg_cycle_writes w where w.cycle_id = v_cy and w.job_id = v_job and w.domain = d limit 1;
    if d = 'fees' then update catalogue.course_fees set created_at = now() where id = v_row; else update catalogue.course_intakes set created_at = now() where id = v_row; end if;
    -- (A)
    v_n := security.mdg_cycle_receipts_v1(v_cy, v_job);
    if v_n <> v_rows then raise exception 's2380 (A) %: % receipts for % rows', d, v_n, v_rows; end if;
    -- (B)
    if security.mdg_cycle_receipts_v1(v_cy, v_job) <> 0 then raise exception 's2380 (B) %: a row was receipted twice', d; end if;
    -- (C)
    for r in select e.id, e.detail from pipeline.admin_control_events e where e.created_at >= now() and e.action = 'mdg_cycle_write' and e.detail ->> 'field' = d order by e.id limit 5 loop
      v := security.pilot_write_validate_v1(r.id, 0, false);
      if v ->> 'code' in ('NOT_FOUND', 'NOT_A_RECEIPT') then raise exception 's2380 (C) %: not taken as a receipt: %', d, v; end if;
      if v #>> '{checks,evidence}' is distinct from 'matches' then raise exception 's2380 (C) %: the copy is not matched: %', d, v; end if;
      if coalesce(v ->> 'reason', '') in ('no_row_named', 'no_route', 'row_missing', 'no_evidence_cited') then raise exception 's2380 (C) %: the row is not found: %', d, v; end if;
      v_say := v_say || ' ' || d || ':' || coalesce(v ->> 'state', '?') || '/' || coalesce(v ->> 'reason', '-');
    end loop;
    -- (D)
    if not exists (select 1 from pipeline.admin_control_events e where e.created_at >= now() and e.action = 'mdg_cycle_write' and e.detail ->> 'row_id' = v_row::text
                      and e.detail ->> 'write' = 'insert' and e.detail #>> '{reverse,status}' = 'inactive') then raise exception 's2380 (D) %: a new row does not say insert', d; end if;
    if exists (select 1 from pipeline.admin_control_events e where e.created_at >= now() and e.action = 'mdg_cycle_write' and e.detail ->> 'field' = d and e.detail ->> 'row_id' <> v_row::text
                  and (e.detail ->> 'write' <> 'update' or (e.detail ->> 'reversible')::boolean)) then raise exception 's2380 (D) %: an older row claims it can be undone', d; end if;
  end loop;
  -- (E)
  if (select strpos(prosrc, 'insert into pipeline.mdg_cycle_writes') < strpos(prosrc, 'security.mdg_cycle_receipts_v1(') from pg_proc where oid = 'security.mdg_cycle_admit_v1(uuid)'::regprocedure) is not true then
    raise exception 's2380 (E): the cycle does not call it after recording the rows'; end if;
  if has_function_privilege('authenticated', 'security.mdg_cycle_receipts_v1(uuid,uuid)', 'execute') then raise exception 's2380 (E): open to signed-in users'; end if;
  raise exception 'CF-DBTEST-PASSED s2380:%', v_say;
end $t$;
