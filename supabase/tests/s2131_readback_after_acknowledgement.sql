-- CF-247 s2131 (COORD-S1 release 117 item 3, Western Sydney Admit now; MARATHON-PLAN §4 item 3), rolled back. Fixture cycles are written beside
-- a live cycle that has a ledgered intake write (its country, providers and job are copied; none named, taken from the live store):
--   row S: an active, dated intake row of a ledgered cycle whose two consumer payloads show it now (class showing);
--   row N: an active intake row with no start day of a course with its own code (class not_showing: no consumer shows a date for it);
--   revision R: a publish revision whose every course is acknowledged.
-- Each fixture cycle is held with the cycle's publish naming R and its own ledger row, then security.mdg_cycle_revision_recheck_v1 runs:
--   (1) predicate: HELD:WRONG_WRITE judged before the acknowledgement (acknowledged < courses) and HELD:REVISION_UNACKNOWLEDGED wait on the
--       publisher; HELD:WRONG_WRITE with every course acknowledged, another hold and no hold do not;
--   (2) pre_ack_showing: held HELD:WRONG_WRITE before the acknowledgement, ledger row S: the read-back is taken again and the cycle is admitted
--       (stop cleared, readback_not_showing 0, readback_rechecked true);
--   (3) pre_ack_missing: the same with ledger row N: held HELD:WRONG_WRITE after the publisher acknowledged (terminal: the predicate is false and a
--       second re-check answers 'not held for a revision');
--   (4) pending_flag: held HELD:REVISION_UNACKNOWLEDGED with c23.readback_pending (the new admit's mark), ledger row S: read back again, admitted;
--   (5) control_no_readback: held HELD:REVISION_UNACKNOWLEDGED with no read-back pending, ledger row N: admitted as before, no read-back taken;
--   (6) acknowledged_wrong_write: HELD:WRONG_WRITE with every course acknowledged is not re-checked and stays held.
-- A missing prerequisite fails the test (s2131-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

do $t$
declare src record; srow record; nrow record; s_ok boolean := false; n_ok boolean := false; rev bigint; p jsonb; b jsonb; k text; cy uuid; res jsonb; st text; rep jsonb; n int := 0;
begin
  -- row S: a dated, active intake row of a ledgered cycle that both consumers show now
  for srow in
    select w.cycle_id, w.job_id, w.course_id, w.row_id, c.course_code
      from pipeline.mdg_cycle_writes w
      join pipeline.mdg_cycles y on y.id = w.cycle_id
      join catalogue.course_intakes i on i.id = w.row_id and i.status = 'active' and i.start_date is not null
      join catalogue.courses c on c.id = w.course_id and c.course_code is not null
     where w.domain = 'intakes'
     order by w.written_at desc limit 15  -- fixed: fixture sample size
  loop
    n := n + 1;
    p := security.c23_course_payloads_v1(srow.course_code);
    b := security.c23_row_readback_v1('intakes', srow.row_id, p->'w', p->'z');
    if b->>'class' = 'showing' then s_ok := true; exit; end if;
  end loop;
  if not s_ok then raise exception 's2131-setup: no ledgered dated intake row the consumers show (looked at %)', n; end if;
  select * into src from pipeline.mdg_cycles where id = srow.cycle_id;

  -- row N: an active intake row with no start day (no consumer shows a date for it)
  for nrow in
    select i.id row_id, i.course_id, c.course_code
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.course_code is not null and c.lifecycle_status = 'active'
     where i.status = 'active' and i.start_date is null
     limit 5  -- fixed: fixture sample size
  loop
    p := security.c23_course_payloads_v1(nrow.course_code);
    b := security.c23_row_readback_v1('intakes', nrow.row_id, p->'w', p->'z');
    if b->>'class' like 'not_showing%' then n_ok := true; exit; end if;
  end loop;
  if not n_ok then raise exception 's2131-setup: no active intake row the consumers do not show'; end if;

  -- revision R: every course of it acknowledged
  select r.input_revision into rev from pipeline.refresh_revisions r
   group by r.input_revision having bool_and(r.acknowledged_at is not null) order by max(r.requested_at) desc limit 1;
  if rev is null then raise exception 's2131-setup: no acknowledged publish revision'; end if;

  -- (1) the predicate
  if not security.mdg_cycle_revision_pending_v1('{"stop":"HELD:WRONG_WRITE (x)","c23":{"revisions":{"courses":2,"acknowledged":0}}}'::jsonb)
     or not security.mdg_cycle_revision_pending_v1('{"stop":"HELD:REVISION_UNACKNOWLEDGED (1 admitted course(s))"}'::jsonb)
     or security.mdg_cycle_revision_pending_v1('{"stop":"HELD:WRONG_WRITE (x)","c23":{"revisions":{"courses":2,"acknowledged":2}}}'::jsonb)
     or security.mdg_cycle_revision_pending_v1('{"stop":"HELD:WRONG_WRITE (x)"}'::jsonb)
     or security.mdg_cycle_revision_pending_v1('{"stop":"HELD:SOURCE_OUTCOME_MISSING (1)","c23":{"revisions":{"courses":2,"acknowledged":0}}}'::jsonb)
     or security.mdg_cycle_revision_pending_v1('{}'::jsonb) then
    raise exception '(1) the predicate does not tell a cycle waiting on its publisher from a wrong write';
  end if;

  for k in select unnest(array['pre_ack_showing', 'pre_ack_missing', 'pending_flag', 'control_no_readback', 'acknowledged_wrong_write']) loop
    rep := jsonb_build_object('writes_ledger', true,
             'intakes', jsonb_build_array(jsonb_build_object('job', srow.job_id, 'publish', jsonb_build_object('revision', rev, 'courses', 1, 'acknowledged', 0, 'publisher', 'busy_queued'))),
             'stop', case when k in ('pre_ack_showing', 'pre_ack_missing', 'acknowledged_wrong_write') then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'
                          else 'HELD:REVISION_UNACKNOWLEDGED (1 admitted course(s) without an acknowledged revision)' end,
             'readback_not_showing', case when k in ('pre_ack_showing', 'pre_ack_missing', 'acknowledged_wrong_write') then 1 else 0 end,
             'c23', jsonb_build_object('passed', false,
                      'revisions', jsonb_build_object('courses', 1, 'acknowledged', case when k = 'acknowledged_wrong_write' then 1 else 0 end),
                      'readback_not_showing', case when k in ('pre_ack_showing', 'pre_ack_missing', 'acknowledged_wrong_write') then 1 else 0 end,
                      'readback_pending', k = 'pending_flag'));
    insert into pipeline.mdg_cycles (country_id, provider_ids, domains, reader_version, state, report, requested_by, reason, started_at, admitted_at)
    values (src.country_id, src.provider_ids, src.domains, src.reader_version, 'held', rep, 's2131 test', 's2131 test fixture ' || k, now(), now())
    returning id into cy;
    insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, course_id, row_id)
    select cy, srow.job_id, 'intakes', x.course_id, x.row_id
      from (select srow.course_id, srow.row_id where k in ('pre_ack_showing', 'pending_flag')
            union all select nrow.course_id, nrow.row_id where k in ('pre_ack_missing', 'control_no_readback', 'acknowledged_wrong_write')) x;

    res := security.mdg_cycle_revision_recheck_v1(cy);
    select y.state, y.report into st, rep from pipeline.mdg_cycles y where y.id = cy;

    if k = 'pre_ack_showing' then
      if res->>'recheck' <> 'acknowledged' or res->>'readback_rechecked' <> 'true' or st <> 'admitted' or rep->>'stop' is not null
         or (rep #>> '{c23,readback_not_showing}')::int <> 0 or rep->>'readback_not_showing' <> '0' then
        raise exception '(2) a read-back taken before the acknowledgement was not taken again and admitted: % / % / %', res, st, rep->'c23'; end if;
    elsif k = 'pre_ack_missing' then
      if res->>'recheck' <> 'wrong_write' or st <> 'held' or rep->>'stop' not like 'HELD:WRONG_WRITE%after the publisher acknowledged%'
         or (rep #>> '{c23,readback_not_showing}')::int < 1 or security.mdg_cycle_revision_pending_v1(rep) then
        raise exception '(3) a value the consumers do not show after the acknowledgement was not held as a wrong write: % / % / %', res, st, rep->'stop'; end if;
      res := security.mdg_cycle_revision_recheck_v1(cy);
      if res->>'recheck' <> 'not held for a revision' then raise exception '(3) a wrong write after the acknowledgement was re-checked again: %', res; end if;
    elsif k = 'pending_flag' then
      if res->>'recheck' <> 'acknowledged' or res->>'readback_rechecked' <> 'true' or st <> 'admitted' or rep #>> '{c23,readback_pending}' <> 'false' then
        raise exception '(4) a pending read-back was not taken again: % / % / %', res, st, rep->'c23'; end if;
    elsif k = 'control_no_readback' then
      if res->>'recheck' <> 'acknowledged' or res->>'readback_rechecked' <> 'false' or st <> 'admitted' then
        raise exception '(5) a revision wait with no read-back pending changed: % / %', res, st; end if;
    else
      if res->>'recheck' <> 'not held for a revision' or st <> 'held' or rep->>'stop' not like 'HELD:WRONG_WRITE%' then
        raise exception '(6) a wrong write after every acknowledgement was re-checked: % / %', res, st; end if;
    end if;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2131 (revision %, showing row from % candidates, 6 cases)', rev, n;
end $t$;
