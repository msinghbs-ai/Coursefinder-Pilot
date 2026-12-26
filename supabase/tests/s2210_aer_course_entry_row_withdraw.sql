-- CF-247 s2210 AER-CourseEntryRowWithdraw, ValueWithdraw-EnglishRows, the AER-MatrixRowWithdraw restore contract and Govern-KeepLastActor
-- (COORD-S1 release 281 §2 and §3, release 266 §4, release 262 §2 and §3), rolled back. No university, row id, address, code or amount is written
-- here: the rows used are live active ones, taken by query; every change is rolled back.
--   (A) refused: the routes switched off (govern.value_row_withdraw_on 0), no evidence copy, a blank reason, a missing actor, more rows than
--       govern.withdraw_max_rows without an approval reference;
--   (B) a course entry row: inactive with its reason, one receipt with the whole row before and after, the course republished; again: not_active;
--   (C) a course entry row under a course entry lock: locked, unchanged;
--   (D) course entry restore: a row changed since the withdrawal is refused; put back as it was, it restores (old status and status_reason back);
--       a second restore: already_restored; a receipt older than a later withdrawal of the row: stale_receipt; a locked row: locked;
--   (E) an English row: withdrawn, whole-row receipt, course republished; a locked one refused; a changed one refused; restored (old status back);
--   (F) matrix (release 262 §2): the receipt holds the whole row after; a changed row is refused (b); a locked row is refused (c); restore puts back
--       the old status_reason and withdrawal_reason (d); a stale receipt is refused (e); a receipt in the form written before s2210 (after status only)
--       still restores when the row is unchanged;
--   (G) Govern-KeepLastActor (release 262 §3): a machine transaction takes the last active row of a hash out; at commit (deferred trigger fired with
--       SET CONSTRAINTS) the row is kept, and its event has a null actor and 'engine' in the detail; no 22P02;
--   (H) no row deleted in the three tables.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare e1 catalogue.course_entry_requirements; e2 catalogue.course_entry_requirements; n1 catalogue.course_english_requirements; n2 catalogue.course_english_requirements;
        m1 catalogue.provider_entry_matrix; m3 catalogue.provider_entry_matrix; v_ev uuid; v_res jsonb; v_err text; v_max int; v_detail jsonb; v_ra bigint; v_rb bigint;
        v_n_entry bigint; v_n_english bigint; v_n_matrix bigint; v_conf numeric; v_ev_id bigint; v_after jsonb;
begin
  select * into e1 from catalogue.course_entry_requirements m where m.status = 'active'
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id)
     and not exists (select 1 from pipeline.work_resource_claims c where c.resource_key = security.mdg_fence_key_v2('course', m.course_id, 'aer') and c.state = 'active')
   order by m.id limit 1;
  select * into e2 from catalogue.course_entry_requirements m where m.status = 'active' and m.course_id <> e1.course_id
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id)
     and not exists (select 1 from pipeline.work_resource_claims c where c.resource_key = security.mdg_fence_key_v2('course', m.course_id, 'aer') and c.state = 'active')
   order by m.id desc limit 1;
  select * into n1 from catalogue.course_english_requirements m where m.status = 'active'
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id)
   order by m.id limit 1;
  select * into n2 from catalogue.course_english_requirements m where m.status = 'active' and m.course_id <> n1.course_id
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id)
   order by m.id desc limit 1;
  select * into m1 from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is not null
     and not exists (select 1 from pipeline.manual_locks l where l.entity in ('provider', 'course') and l.entity_id in (m.provider_id, m.course_id))
   order by m.id limit 1;
  select * into m3 from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is null
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = m.provider_id)
     and not exists (select 1 from catalogue.provider_entry_matrix x where x.provider_id = m.provider_id and x.row_hash = m.row_hash and x.id <> m.id and x.status = 'active')
   order by m.id desc limit 1;
  select a.id into v_ev from pipeline.evidence_artifacts a where a.storage_path is not null order by a.id limit 1;
  if e1.id is null or e2.id is null or n1.id is null or n2.id is null or m1.id is null or m3.id is null or v_ev is null then
    raise exception 's2210: two course entry rows, two English rows, a course-level and a last provider-level matrix row and a stored copy are needed (fixture)'; end if;
  select count(*) into v_n_entry from catalogue.course_entry_requirements;
  select count(*) into v_n_english from catalogue.course_english_requirements;
  select count(*) into v_n_matrix from catalogue.provider_entry_matrix;

  -- (A)
  update pipeline.platform_toolset_settings set value = '0'::jsonb where toolset_key = 'pipeline' and key = 'govern.value_row_withdraw_on';
  begin perform security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test', 's2210 test', v_ev); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'OFF:%' then raise exception 's2210 (A): the switched-off entry route did not refuse (%)', v_err; end if;
  begin perform security.course_english_row_restore_v1(array[1::bigint], 's2210 rolled-back test', 's2210 test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'OFF:%' then raise exception 's2210 (A): the switched-off English restore did not refuse (%)', v_err; end if;
  update pipeline.platform_toolset_settings set value = '1'::jsonb where toolset_key = 'pipeline' and key = 'govern.value_row_withdraw_on';
  begin perform security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test', 's2210 test', null); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT: name the one stored evidence copy%' then raise exception 's2210 (A): no evidence copy was not refused (%)', v_err; end if;
  begin perform security.course_english_row_withdraw_v1(array[n1.id], '   ', 's2210 test', v_ev); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT%' then raise exception 's2210 (A): a blank reason was not refused (%)', v_err; end if;
  begin perform security.course_english_row_withdraw_v1(array[n1.id], 's2210 rolled-back test', ' ', v_ev); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT: name who withdraws%' then raise exception 's2210 (A): a missing actor was not refused (%)', v_err; end if;
  v_max := greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer);
  begin perform security.course_entry_row_withdraw_v1(array(select gen_random_uuid() from generate_series(1, v_max + 1)), 's2210 rolled-back test', 's2210 test', v_ev); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT:%approval reference is required%' then raise exception 's2210 (A): too many rows without a reference were not refused (%)', v_err; end if;

  -- (B)
  v_res := security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test: wrong registration', 'COORD-S1 (delegated)', v_ev);
  if (v_res->>'withdrawn')::int <> 1 or (v_res->'publish'->'courses_published'->>'courses')::int <> 1 then raise exception 's2210 (B): not withdrawn and republished: %', v_res; end if;
  v_ra := (v_res->'rows'->0->>'receipt_id')::bigint;
  select detail into v_detail from pipeline.admin_control_events where id = v_ra and area = 'entry' and action = 'course_entry_row_withdraw';
  if v_detail->'before' is distinct from to_jsonb(e1) or v_detail->'after' is distinct from (select to_jsonb(x) from catalogue.course_entry_requirements x where x.id = e1.id)
     or v_detail#>>'{after,status}' <> 'inactive' or v_detail->>'actor' <> 'COORD-S1 (delegated)' or v_detail->>'evidence_id' <> v_ev::text then
    raise exception 's2210 (B): the receipt does not hold the whole row before and after, the actor and the copy'; end if;
  if (select status_reason from catalogue.course_entry_requirements where id = e1.id) not like 'withdrawn by course_entry_row_withdraw_v1 (s2210): s2210 rolled-back test%' then
    raise exception 's2210 (B): no reason on the row'; end if;
  v_res := security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test', 's2210 test', v_ev);
  if v_res->'rows'->0->>'why' <> 'not_active' then raise exception 's2210 (B): a row that is not live was not refused: %', v_res; end if;

  -- (C)
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', e2.course_id, 'entry_requirements', 'value');
  v_res := security.course_entry_row_withdraw_v1(array[e2.id], 's2210 rolled-back test', 's2210 test', v_ev);
  if v_res->'rows'->0->>'why' <> 'locked' or (select status from catalogue.course_entry_requirements where id = e2.id) <> 'active' then
    raise exception 's2210 (C): a locked row was not refused: %', v_res; end if;

  -- (D) restore
  select confidence into v_conf from catalogue.course_entry_requirements where id = e1.id;
  update catalogue.course_entry_requirements set confidence = coalesce(v_conf, 0) + 0.01 where id = e1.id;
  v_res := security.course_entry_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'row_changed_since_withdrawal' then raise exception 's2210 (D): a changed row was not refused: %', v_res; end if;
  update catalogue.course_entry_requirements set confidence = v_conf, updated_at = (v_detail#>>'{after,updated_at}')::timestamptz where id = e1.id;
  v_res := security.course_entry_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if not (v_res->'receipts'->0->>'restored')::boolean then raise exception 's2210 (D): the receipt was not restored: %', v_res; end if;
  if (select status is distinct from e1.status or status_reason is distinct from e1.status_reason from catalogue.course_entry_requirements where id = e1.id) then
    raise exception 's2210 (D): the old status and status_reason did not come back'; end if;
  v_res := security.course_entry_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'already_restored' then raise exception 's2210 (D): a second restore was not refused: %', v_res; end if;
  -- stale: withdrawn (a), made live again outside the route, withdrawn (b); (a) is stale, (b) restores
  v_ra := (security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test: stale a', 's2210 test', v_ev)->'rows'->0->>'receipt_id')::bigint;
  update catalogue.course_entry_requirements set status = 'active', status_reason = e1.status_reason where id = e1.id;
  v_rb := (security.course_entry_row_withdraw_v1(array[e1.id], 's2210 rolled-back test: stale b', 's2210 test', v_ev)->'rows'->0->>'receipt_id')::bigint;
  v_res := security.course_entry_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'stale_receipt' then raise exception 's2210 (D): a stale receipt was not refused: %', v_res; end if;
  begin  -- the lock and the refused call are undone by their own marker
    insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', e1.course_id, 'all', 'value');
    v_err := security.course_entry_row_restore_v1(array[v_rb], 's2210 rolled-back test: restore', 's2210 test')->'receipts'->0->>'why';
    raise exception 'S2210_UNDO';
  exception when others then if sqlerrm <> 'S2210_UNDO' then raise; end if;
  end;
  if v_err is distinct from 'locked' then raise exception 's2210 (D): a locked restore was not refused: %', v_err; end if;
  v_res := security.course_entry_row_restore_v1(array[v_rb], 's2210 rolled-back test: restore', 's2210 test');
  if not (v_res->'receipts'->0->>'restored')::boolean or (select status from catalogue.course_entry_requirements where id = e1.id) <> 'active' then
    raise exception 's2210 (D): the newest receipt did not restore: %', v_res; end if;

  -- (E) English
  v_res := security.course_english_row_withdraw_v1(array[n1.id], 's2210 rolled-back test: wrong registration', 'COORD-S1 (delegated)', v_ev);
  if (v_res->>'withdrawn')::int <> 1 or (v_res->'publish'->'courses_published'->>'courses')::int <> 1
     or (select status from catalogue.course_english_requirements where id = n1.id) <> 'withdrawn' then raise exception 's2210 (E): not withdrawn and republished: %', v_res; end if;
  v_ra := (v_res->'rows'->0->>'receipt_id')::bigint;
  select detail into v_detail from pipeline.admin_control_events where id = v_ra and area = 'english' and action = 'course_english_row_withdraw';
  if v_detail->'before' is distinct from to_jsonb(n1) or v_detail->'after' is distinct from (select to_jsonb(x) from catalogue.course_english_requirements x where x.id = n1.id) then
    raise exception 's2210 (E): the receipt does not hold the whole row before and after'; end if;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', n2.course_id, 'english', 'value');
  v_res := security.course_english_row_withdraw_v1(array[n2.id], 's2210 rolled-back test', 's2210 test', v_ev);
  if v_res->'rows'->0->>'why' <> 'locked' or (select status from catalogue.course_english_requirements where id = n2.id) <> 'active' then
    raise exception 's2210 (E): a locked English row was not refused: %', v_res; end if;
  update catalogue.course_english_requirements set notes = coalesce(notes, '') || ' s2210' where id = n1.id;
  v_res := security.course_english_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'row_changed_since_withdrawal' then raise exception 's2210 (E): a changed English row was not refused: %', v_res; end if;
  update catalogue.course_english_requirements set notes = n1.notes where id = n1.id;
  v_res := security.course_english_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if not (v_res->'receipts'->0->>'restored')::boolean then raise exception 's2210 (E): the English row was not restored: %', v_res; end if;
  if (select status from catalogue.course_english_requirements where id = n1.id) not in (n1.status, 'unverified') then
    raise exception 's2210 (E): the old status did not come back'; end if;  -- the English bands gate may hold a machine write as unverified, as for any write
  v_res := security.course_english_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'already_restored' then raise exception 's2210 (E): a second English restore was not refused: %', v_res; end if;

  -- (F) matrix restore contract
  v_res := security.entry_matrix_row_withdraw_v1(array[m1.id], 's2210 rolled-back test: matrix', 's2210 test');
  v_ra := (v_res->'rows'->0->>'receipt_id')::bigint;
  select detail into v_detail from pipeline.admin_control_events where id = v_ra;
  if v_detail->'after' is distinct from (select to_jsonb(x) from catalogue.provider_entry_matrix x where x.id = m1.id) then
    raise exception 's2210 (F) (a): the matrix receipt does not hold the whole row after'; end if;
  update catalogue.provider_entry_matrix set withdrawal_reason = 's2210 changed' where id = m1.id;
  v_res := security.entry_matrix_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'row_changed_since_withdrawal' then raise exception 's2210 (F) (b): a changed row was not refused: %', v_res; end if;
  update catalogue.provider_entry_matrix set withdrawal_reason = v_detail#>>'{after,withdrawal_reason}', updated_at = (v_detail#>>'{after,updated_at}')::timestamptz where id = m1.id;
  begin  -- the lock and the refused call are undone by their own marker
    insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', m1.course_id, 'entry_requirements', 'value');
    v_err := security.entry_matrix_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test')->'receipts'->0->>'why';
    raise exception 'S2210_UNDO';
  exception when others then if sqlerrm <> 'S2210_UNDO' then raise; end if;
  end;
  if v_err is distinct from 'locked' then raise exception 's2210 (F) (c): a locked row was not refused: %', v_err; end if;
  v_res := security.entry_matrix_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if not (v_res->'receipts'->0->>'restored')::boolean then raise exception 's2210 (F): the matrix row was not restored: %', v_res; end if;
  if (select status is distinct from m1.status or status_reason is distinct from m1.status_reason or withdrawal_reason is distinct from m1.withdrawal_reason
        from catalogue.provider_entry_matrix where id = m1.id) then raise exception 's2210 (F) (d): the old reasons did not come back'; end if;
  -- (e) stale, and a receipt in the form written before s2210
  v_ra := (security.entry_matrix_row_withdraw_v1(array[m1.id], 's2210 rolled-back test: stale a', 's2210 test')->'rows'->0->>'receipt_id')::bigint;
  update catalogue.provider_entry_matrix set status = 'active', status_reason = m1.status_reason, withdrawal_reason = m1.withdrawal_reason where id = m1.id;
  v_rb := (security.entry_matrix_row_withdraw_v1(array[m1.id], 's2210 rolled-back test: stale b', 's2210 test')->'rows'->0->>'receipt_id')::bigint;
  v_res := security.entry_matrix_row_restore_v1(array[v_ra], 's2210 rolled-back test: restore', 's2210 test');
  if v_res->'receipts'->0->>'why' <> 'stale_receipt' then raise exception 's2210 (F) (e): a stale receipt was not refused: %', v_res; end if;
  update pipeline.admin_control_events set detail = jsonb_set(detail, '{after}', jsonb_build_object('status', 'inactive')) where id = v_rb;  -- the form before s2210
  v_res := security.entry_matrix_row_restore_v1(array[v_rb], 's2210 rolled-back test: restore', 's2210 test');
  if not (v_res->'receipts'->0->>'restored')::boolean or (select status from catalogue.provider_entry_matrix where id = m1.id) <> 'active' then
    raise exception 's2210 (F): a receipt in the form before s2210 did not restore an unchanged row: %', v_res; end if;

  -- (G) Govern-KeepLastActor
  select coalesce(max(id), 0) into v_ev_id from pipeline.admin_control_events;
  update catalogue.provider_entry_matrix set status = 'inactive', status_reason = 's2210 machine control', updated_at = now() where id = m3.id;
  set constraints catalogue.entry_row_keep_last immediate;
  set constraints catalogue.entry_row_keep_last deferred;
  if (select status from catalogue.provider_entry_matrix where id = m3.id) <> 'active' then raise exception 's2210 (G): the last row was not kept'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id > v_ev_id and e.area = 'entry_matrix' and e.action = 'keep_last_approved'
                   and e.detail->>'row' = m3.id::text and e.actor is null and e.detail->>'actor' = 'engine') then
    raise exception 's2210 (G): the keep event has no null actor with engine in the detail'; end if;

  -- (H)
  if (select count(*) from catalogue.course_entry_requirements) <> v_n_entry or (select count(*) from catalogue.course_english_requirements) <> v_n_english
     or (select count(*) from catalogue.provider_entry_matrix) <> v_n_matrix then raise exception 's2210 (H): a row count changed'; end if;

  raise exception 'CF-DBTEST-PASSED s2210: refusals and off switch; course entry and English rows withdrawn with whole-row receipts and restored with changed, stale, locked and repeat refusals; matrix restore contract (a) to (e) and the earlier receipt form; keep-last machine event with a null actor; nothing deleted';
end $t$;
