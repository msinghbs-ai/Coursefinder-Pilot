-- CF-247 s2380 CycleWrite-StandardReceipt (rehearsal 1, fault F2; COORD-S1 release 665 §2). A row an update cycle writes takes the same receipt as every other write.
--   * Gap: security.mdg_cycle_admit_v1 records the rows its fee and start writers wrote in pipeline.mdg_cycle_writes only. The validator
--     (security.pilot_write_validate_v1) reads receipts in pipeline.admin_control_events, so it cannot check those rows.
--   * Fix: security.mdg_cycle_receipts_v1(cycle, job) files one pilot_write_v1 receipt for each row of that job which has none from this same write, and
--     mdg_cycle_admit_v1 calls it straight after it records the rows. Rows and receipts stand or fall together: they are one transaction.
--   * A fee created by this write says insert, and how to undo it (its status). Any other row says write and before_known false: a fee that stood before,
--     and every start (a start row keeps no time of creation). What it held before is not known here, so the receipt does not claim it can be undone.
--   * Earlier rows are not filled in: a receipt written afterwards would carry a time and a content that are not those of the write.
-- G3 untouched. Nothing dropped or deleted. No new table, job, schedule or setting.
-- Replaces: security.mdg_cycle_admit_v1 (source md5 613434bb), by one exact replacement, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2380-cycle-write-standard-receipt-contract.spec.mjs; rolled-back database test supabase/tests/s2380_cycle_write_standard_receipt.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create function security.mdg_cycle_receipts_v1(p_cycle uuid, p_job uuid)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2380: the standard write receipt for each row this job of the cycle wrote and no writer has receipted in this same transaction
declare v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  with w as (
    select w.domain, w.row_id, w.course_id, 'catalogue.course_fees'::text tbl, to_jsonb(f) j, f.created_at
      from pipeline.mdg_cycle_writes w join catalogue.course_fees f on f.id = w.row_id
     where w.cycle_id = p_cycle and w.job_id = p_job and w.domain = 'fees'
    union all
    select w.domain, w.row_id, w.course_id, 'catalogue.course_intakes', to_jsonb(i), null::timestamptz
      from pipeline.mdg_cycle_writes w join catalogue.course_intakes i on i.id = w.row_id
     where w.cycle_id = p_cycle and w.job_id = p_job and w.domain = 'intakes')
  insert into pipeline.admin_control_events (area, action, target, detail)
  select w.domain, 'mdg_cycle_write', w.row_id::text,
         jsonb_build_object('contract', 'pilot_write_v1', 'by', 'mdg_cycle', 'table', w.tbl, 'field', w.domain, 'row_id', w.row_id, 'course_id', w.course_id,
                            'provider_id', c.provider_id, 'after', w.j, 'source_id', w.j -> 'source_id', 'evidence_id', w.j -> 'evidence_id',
                            'evidence', jsonb_build_object('id', a.id, 'sha256', a.content_hash, 'storage_path', a.storage_path, 'url', a.source_url),
                            'cycle_id', p_cycle, 'reader_job_id', p_job, 'decision', 'CF-247 s2380: a row written by an update cycle')
         || case when w.created_at >= now()
                 then jsonb_build_object('write', 'insert', 'before', null, 'reversible', true, 'reverse', jsonb_build_object('status', 'inactive'))
                 else jsonb_build_object('write', 'write', 'before_known', false, 'reversible', false) end
    from w join catalogue.courses c on c.id = w.course_id
    left join pipeline.evidence_artifacts a on a.id = nullif(w.j ->> 'evidence_id', '')::uuid
   where not exists (select 1 from pipeline.admin_control_events e
                      where e.created_at >= now() and e.detail ->> 'contract' = 'pilot_write_v1' and e.detail ->> 'row_id' = w.row_id::text);
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
revoke all on function security.mdg_cycle_receipts_v1(uuid, uuid) from public, anon, authenticated;
comment on function security.mdg_cycle_receipts_v1(uuid, uuid) is
  'CF-247 s2380: files one pilot_write_v1 receipt for each fee or start row a job of an update cycle wrote (pipeline.mdg_cycle_writes) that has none from the same write; called by security.mdg_cycle_admit_v1.';

do $edit$
declare d text := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
  a constant text := $a$    on conflict do nothing;
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'fees',$a$;
  b constant text := $b$    on conflict do nothing;
    perform security.mdg_cycle_receipts_v1(p_cycle, jb::uuid);  -- CF-247 s2380: the standard receipt for each of those rows
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'fees',$b$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_cycle_admit_v1(uuid)'::regprocedure) is distinct from '613434bb9d411a2b34f537a631da59ec' then
    raise exception 's2380 pre-flight: security.mdg_cycle_admit_v1 is not the live definition this change edits'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2380 pre-flight: the place in mdg_cycle_admit_v1 is not found exactly once'; end if;
  execute replace(d, a, b);
end $edit$;

do $post$
begin
  if (select count(*) from pg_proc where oid = 'security.mdg_cycle_admit_v1(uuid)'::regprocedure and prosrc like '%security.mdg_cycle_receipts_v1(p_cycle, jb::uuid)%') <> 1 then
    raise exception 's2380 read-back: the cycle does not file receipts'; end if;
  if has_function_privilege('anon', 'security.mdg_cycle_receipts_v1(uuid,uuid)', 'execute') or has_function_privilege('authenticated', 'security.mdg_cycle_receipts_v1(uuid,uuid)', 'execute') then
    raise exception 's2380 read-back: the function is open to a caller without the service role'; end if;
end $post$;
