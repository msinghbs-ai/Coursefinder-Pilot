-- CF-247 s2203 AER-MatrixRowWithdraw (COORD-S1 release 256 §1), rolled back. No university, row id, address, code or amount is written here: the
-- entry rows used are live active ones, taken by query; every change is rolled back.
--   (a) refused: a missing actor, a blank reason, more rows than govern.withdraw_max_rows without an approval reference;
--   (b) control: a machine path's withdrawal of a last row does not stand when the keep-last trigger fires (deferred trigger fired with SET CONSTRAINTS);
--   (c) a provider-level row is withdrawn: inactive with its reason, one receipt holding the whole old row, its courses queued for the refresh, and it
--       stands when the keep-last trigger fires;
--   (d) the same row again: not_active;
--   (e) a row under a provider entry lock: locked, unchanged;
--   (f) the receipt is restored exactly (status back, the old reason fields back since s2210); a second restore: already_restored;
--   (g) a course-level row is withdrawn and restored, its course republished through gdam_publish_v1;
--   (h) no row deleted.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r1 catalogue.provider_entry_matrix; r2 catalogue.provider_entry_matrix; r3 catalogue.provider_entry_matrix; v_snap jsonb; v_res jsonb; v_err text;
        v_receipt bigint; v_receipt2 bigint; v_n_before bigint; v_max int; v_detail jsonb; v_status text;
begin
  select * into r1 from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is null
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = m.provider_id and l.field in ('entry_matrix', 'entry_requirements', 'all'))
   order by m.id limit 1;
  select * into r3 from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is null and m.id <> r1.id
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = m.provider_id)
   order by m.id desc limit 1;
  select * into r2 from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is not null
     and not exists (select 1 from pipeline.manual_locks l where l.entity in ('provider', 'course') and l.entity_id in (m.provider_id, m.course_id))
   order by m.id limit 1;
  if r1.id is null or r2.id is null or r3.id is null then raise exception 's2203: two provider-level and one course-level active entry rows are needed'; end if;
  v_snap := to_jsonb(r1);
  select count(*) into v_n_before from catalogue.provider_entry_matrix;

  -- (a)
  begin perform security.entry_matrix_row_withdraw_v1(array[r1.id], 's2203 rolled-back test', ' '); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT: name who withdraws%' then raise exception 's2203 (a): a missing actor was not refused (%)', v_err; end if;
  begin perform security.entry_matrix_row_withdraw_v1(array[r1.id], '   ', 's2203 test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT%' then raise exception 's2203 (a): a blank reason was not refused (%)', v_err; end if;
  v_max := greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer);
  begin perform security.entry_matrix_row_withdraw_v1(array(select gen_random_uuid() from generate_series(1, v_max + 1)),
                                           's2203 rolled-back test', 's2203 test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT:%approval reference is required%' then raise exception 's2203 (a): too many rows without a reference were not refused (%)', v_err; end if;

  -- (b) control: a machine path's withdrawal of a last row does not stand at commit. Before s2210 the s1953 trigger raised when it put the row back
  -- (its receipt wrote a text actor into a uuid column); since s2210 (Govern-KeepLastActor) it keeps the row; either way the row stays active.
  begin
    update catalogue.provider_entry_matrix set status = 'inactive', status_reason = 's2203 control', updated_at = now() where id = r3.id;
    set constraints catalogue.entry_row_keep_last immediate;
    set constraints catalogue.entry_row_keep_last deferred;
    v_err := 'kept';
  exception when others then v_err := 'refused: ' || left(sqlerrm, 120);
  end;
  if (select status from catalogue.provider_entry_matrix where id = r3.id) <> 'active' then
    raise exception 's2203 (b): a machine path''s withdrawal of a last row stood (control, %)', v_err; end if;

  -- (c) a provider-level row through the governed route
  v_res := security.entry_matrix_row_withdraw_v1(array[r1.id], 's2203 rolled-back test: wrong country', 's2203 test', null, r1.evidence_id);
  if (v_res->>'withdrawn')::int <> 1 or not (v_res->'rows'->0->>'withdrawn')::boolean then raise exception 's2203 (c): the provider-level row was not withdrawn: %', v_res; end if;
  if not (v_res->'publish' ? 'provider_courses_queued') then raise exception 's2203 (c): the provider''s courses were not queued: %', v_res; end if;
  v_receipt := (v_res->'rows'->0->>'receipt_id')::bigint;
  select detail into v_detail from pipeline.admin_control_events where id = v_receipt and area = 'entry' and action = 'entry_row_withdraw';
  if v_detail is null or v_detail->'before' <> v_snap or v_detail#>>'{after,status}' <> 'inactive' or v_detail->>'reason' not like 's2203 rolled-back test%' then
    raise exception 's2203 (c): the receipt does not hold the whole old row, the after state and the reason'; end if;
  set constraints catalogue.entry_row_keep_last immediate;
  set constraints catalogue.entry_row_keep_last deferred;
  select status into v_status from catalogue.provider_entry_matrix where id = r1.id;
  if v_status <> 'inactive' then raise exception 's2203 (c): the governed withdrawal did not stand at the keep-last trigger (status %)', v_status; end if;
  if (select withdrawal_reason from catalogue.provider_entry_matrix where id = r1.id) is null then raise exception 's2203 (c): no withdrawal reason on the row'; end if;

  -- (d)
  v_res := security.entry_matrix_row_withdraw_v1(array[r1.id], 's2203 rolled-back test', 's2203 test');
  if v_res->'rows'->0->>'why' <> 'not_active' then raise exception 's2203 (d): a row that is not live was not refused: %', v_res; end if;

  -- (e)
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('provider', r3.provider_id, 'entry_matrix', 'value');
  v_res := security.entry_matrix_row_withdraw_v1(array[r3.id], 's2203 rolled-back test', 's2203 test');
  if v_res->'rows'->0->>'why' <> 'locked' or (select status from catalogue.provider_entry_matrix where id = r3.id) <> 'active' then
    raise exception 's2203 (e): a locked row was not refused: %', v_res; end if;

  -- (f)
  v_res := security.entry_matrix_row_restore_v1(array[v_receipt], 's2203 rolled-back test: restore', 's2203 test');
  if not (v_res->'receipts'->0->>'restored')::boolean then raise exception 's2203 (f): the receipt was not restored: %', v_res; end if;
  if (select status from catalogue.provider_entry_matrix where id = r1.id) <> 'active'
     or (select status_reason is distinct from r1.status_reason or withdrawal_reason is distinct from r1.withdrawal_reason from catalogue.provider_entry_matrix where id = r1.id) then  -- s2210 (release 262 §2 (d)): the old reasons come back
    raise exception 's2203 (f): the row did not go back exactly'; end if;
  v_res := security.entry_matrix_row_restore_v1(array[v_receipt], 's2203 rolled-back test: restore', 's2203 test');
  if v_res->'receipts'->0->>'why' <> 'already_restored' then raise exception 's2203 (f): a second restore was not refused: %', v_res; end if;

  -- (g) a course-level row
  v_res := security.entry_matrix_row_withdraw_v1(array[r2.id], 's2203 rolled-back test: course row', 's2203 test');
  if not (v_res->'rows'->0->>'withdrawn')::boolean or (v_res->'publish'->'courses_published'->>'courses')::int <> 1 then raise exception 's2203 (g): the course-level row was not withdrawn and republished: %', v_res; end if;
  v_receipt2 := (v_res->'rows'->0->>'receipt_id')::bigint;
  v_res := security.entry_matrix_row_restore_v1(array[v_receipt2], 's2203 rolled-back test: restore course row', 's2203 test');
  if not (v_res->'receipts'->0->>'restored')::boolean or (select status from catalogue.provider_entry_matrix where id = r2.id) <> 'active' then
    raise exception 's2203 (g): the course-level row was not restored: %', v_res; end if;

  -- (h)
  if (select count(*) from catalogue.provider_entry_matrix) <> v_n_before then raise exception 's2203 (h): the row count changed'; end if;

  raise exception 'CF-DBTEST-PASSED s2203: refusals, keep-last control, provider and course rows withdrawn with whole-row receipts and restored exactly, lock refused, nothing deleted';
end $t$;
