-- CF-247 PR O "Ready rows first". APPROVED BY NAME: Platform Admin, 10 Dec 2026 21:13 AEDT ("correct your mistakes and admit the data asap"),
-- relayed by COORD-S1 (relay 2509). Admin docs/platform/globaled-pim/v7.2/D74-READY-ROWS-FIRST.md. Generic engine work: no university, course,
-- address, pattern, amount, date or period wording is written here (RULE 0.5, 0.7). Admission rules do not change.
--
-- 1. Ready rows first: the D74 pickers (fees/English and intakes) order each university's jobs by the proved rows not yet written, counted from
--    PR L's stored page proofs (security.d74_ready_rows_v1: ROW_VERIFIED and ROW_SUPERSEDES rows of the job's current inputs key with no
--    disposition yet), ahead of never-batched jobs. A job with no stored proofs counts 0 and keeps its old place.
-- 2. G2: the intakes tick's fixed 15 s cutoff becomes the setting d74.intakes_tick_seconds (as d74.fields_tick_seconds for fees and English).
-- 3. A size change never voids the validator qualification again: security.pilot_write_validator_md5_v1 leaves out validator settings measured
--    in receipts or as a share (batch sizes, read-backs per run, oldest share), as it already leaves out the two switches; the validator's code,
--    targets, routes and every other validator setting stay in it. Because the md5 formula changes, the migration runs the existing 44-case
--    qualification (security.pilot_write_validator_qualify_v1) when, and only when, the validator was qualified just before, and fails unless it
--    passes; an unqualified validator stays unqualified.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 21:22 AEDT); each edit point is found exactly once. G1: no new job. G2:
-- d74.intakes_tick_seconds. G3: no consumer object. Nothing dropped or deleted.
-- live md5 before: security.d74_field_candidates_v1 286c7abaad62eac21e273d78616c137a; security.d74_intake_candidates_v1 ee5b2270a01aee7b266614b0c39bcd72;
--   security.d74_intakes_tick_v1 ac8ec319b82cc9f9fd9dc835c7f15357; security.pilot_write_validator_md5_v1 6c2991d10c85ad0867b3e65fff5cb9dd.
-- Replaces: security.d74_field_candidates_v1, security.d74_intake_candidates_v1 (job order), security.d74_intakes_tick_v1 (cutoff setting),
--   security.pilot_write_validator_md5_v1 (size settings left out); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'd74.intakes_tick_seconds', 'D74: intakes tick time', 'The intakes tick starts no new job after this many seconds (read-backs first, then jobs; their batches back to back).',
        'number', to_jsonb(30), 5, 100, 'seconds', 'D74 admission', 'security.d74_intakes_tick_v1', 3817, 'CF-247 PR O (Platform Admin approval 10 Dec 2026 21:13)')
on conflict (toolset_key, key) do nothing;

create or replace function security.d74_ready_rows_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
returns integer language sql stable security definer set search_path = '' as $fn$
  select count(*)::integer from pipeline.d74_proof_checkpoints c cross join lateral jsonb_array_elements(c.proof_rows) x
   where c.job_id = p_job and c.kind = p_field and c.reporting_year = p_year and c.inputs_key = p_key
     and x->>'reason' in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     and not exists (select from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id
                      where (b.reporting_year, b.field, b.provider_id) = (p_year, p_field, p_provider) and b.job_id = p_job
                        and d.evidence_id = c.evidence_id and d.row_number = (x->>'row_number')::bigint)
$fn$;
comment on function security.d74_ready_rows_v1(uuid, uuid, text, integer, text) is 'CF-247 PR O: the proved rows (ROW_VERIFIED, ROW_SUPERSEDES) of a job and field, from PR L''s stored page proofs of the current inputs key, that have no disposition yet.';

-- 3. the validator md5 without size settings, and the qualification carried by a real run when it was qualified just before
do $do$
declare v_old text; v_was boolean; v_def text; v_n int; v_new text;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.pilot_write_validator_md5_v1()'::regprocedure) <> '6c2991d10c85ad0867b3e65fff5cb9dd' then
    raise exception 'PR O: security.pilot_write_validator_md5_v1 is not the expected live body';
  end if;
  v_old := security.pilot_write_validator_md5_v1();
  v_was := (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1) is not distinct from v_old;
  v_def := pg_get_functiondef('security.pilot_write_validator_md5_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, $a$s.key not in ('validator.unattended_writes', 'validator.recovery_writes')$a$, ''))) / length($a$s.key not in ('validator.unattended_writes', 'validator.recovery_writes')$a$);
  if v_n <> 1 then raise exception 'PR O: the validator md5 edit is found % times, not once', v_n; end if;
  v_def := replace(v_def, $a$s.key not in ('validator.unattended_writes', 'validator.recovery_writes')$a$,
    $b$s.key not in ('validator.unattended_writes', 'validator.recovery_writes')
                           and coalesce(s.unit, '') not in ('receipts', 'share') /* CF-247 PR O: sizes (batch, read-backs, oldest share) never void a qualification */$b$);
  execute v_def;
  v_new := security.pilot_write_validator_md5_v1();
  if position('CF-247 PR O' in (select prosrc from pg_proc where oid = 'security.pilot_write_validator_md5_v1()'::regprocedure)) = 0 then
    raise exception 'PR O: security.pilot_write_validator_md5_v1 did not take the edit';
  end if;
  if v_was and v_new is distinct from v_old then
    perform security.pilot_write_validator_qualify_v1(null);
    if (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1) is distinct from v_new then
      raise exception 'PR O: the validator did not qualify under its new md5';
    end if;
  end if;
end
$do$;

do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_field_candidates_v1(integer,integer)', 'md5', '286c7abaad62eac21e273d78616c137a', 'pairs', jsonb_build_array(
      jsonb_build_array($a$      select u.jid, u.fin, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)$a$,
                        $b$      select u.jid, u.fin, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready,
             security.d74_ready_rows_v1(pair.pid, u.jid, pair.fld, p_year, v_key) ready_rows  -- CF-247 PR O: proved rows not yet written
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)$b$),
      jsonb_build_array($a$       order by ready desc, u.fin desc, u.jid$a$, $b$       order by ready desc, ready_rows desc, u.fin desc, u.jid$b$))),
    jsonb_build_object('fn', 'security.d74_intake_candidates_v1(integer,integer)', 'md5', 'ee5b2270a01aee7b266614b0c39bcd72', 'pairs', jsonb_build_array(
      jsonb_build_array($a$             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,$a$,
                        $b$             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,
             security.d74_ready_rows_v1(uni.pid, u.jid, 'intakes', p_year, v_key) ready_rows,  -- CF-247 PR O: proved rows not yet written$b$),
      jsonb_build_array($a$       order by ready desc, last_job_batch_at nulls first, u.fin desc, u.jid$a$,
                        $b$       order by ready desc, ready_rows desc, last_job_batch_at nulls first, u.fin desc, u.jid$b$))),
    jsonb_build_object('fn', 'security.d74_intakes_tick_v1()', 'md5', 'ac8ec319b82cc9f9fd9dc835c7f15357', 'pairs', jsonb_build_array(
      jsonb_build_array($a$cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin$a$,
                        $b$cutoff timestamptz:=clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.intakes_tick_seconds',15));  -- CF-247 PR O: a setting (G2)$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR O: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR O: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR O' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR O: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
