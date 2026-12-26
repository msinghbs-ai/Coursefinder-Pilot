-- CF-247 s2210 AER-CourseEntryRowWithdraw with ValueWithdraw-EnglishRows (COORD-S1 release 281 §2 and §3, 27 Dec 2026 06:24 AEDT; release 266 §4;
-- release 262 §2 and §3; names approved by COORD-S1 under the Platform Admin's 26 Dec 2026 22:44 delegation, item 2; general engine fixes).
-- Generic engine; no university, row id, address, code, amount or year in this file.
-- Values proven wrong come down at once (Platform Admin, 27 Dec 2026 06:00). No governed route could withdraw one course entry row
-- (catalogue.course_entry_requirements) or one English row (catalogue.course_english_requirements): security.value_withdraw_v1 (s2181) takes fees and
-- intakes only, security.entry_matrix_row_withdraw_v1 (s2203) the provider matrix only. This adds, with release 262 §2's contract from the start:
--   1. security.course_entry_row_withdraw_v1 / course_entry_row_restore_v1: named course entry rows to inactive and back;
--   2. security.course_english_row_withdraw_v1 / course_english_row_restore_v1: named English rows to withdrawn and back (the table's own word);
--      contract for both pairs:
--        * rows named one by one, under a row lock and a status check; one stored evidence copy named per call; a reason and an actor (for a
--          delegated decision the caller passes "COORD-S1 (delegated)"); above govern.withdraw_max_rows an approval reference (the existing G2 setting);
--        * a course manual lock on the table's own lock fields refuses the row (entry: entry_requirements or all; English: english or all, as
--          security.manual_fact_guard holds them); a row the write fence holds for another owner is not written and is named;
--        * one receipt a row (admin_control_events, area entry or english) with the whole row before and the whole row after; never a delete;
--        * restore by receipt: refuses a row that differs in any column from the receipt's after-row, a receipt older than a later withdrawal of the
--          same row (stale), a locked row and a receipt already restored; puts back the old status and, where the table has one, the old reason;
--        * the course is republished (security.gdam_publish_v1, scope entry or english);
--        * a new G2 switch govern.value_row_withdraw_on (default 1) turns all four routes off at once.
--   3. AER-MatrixRowWithdraw (s2203) restore contract (release 262 §2, inside the same name): the withdrawal receipt's after-state is the whole row;
--      restore refuses a row that differs from the after-state in any column ((b); for the 27 receipts written before this, which hold the whole
--      before-row and the after status only, every column but the status, its two reason fields and updated_at must equal the before-row), checks
--      manual locks ((c)), puts back the old status_reason and withdrawal_reason ((d)), and refuses a stale receipt ((e)).
--   4. Govern-KeepLastActor (release 262 §3): security.entry_row_keep_last_v1 writes null into admin_control_events.actor (a uuid column) and keeps
--      'engine' in the detail. The rows it keeps are unchanged.
-- Service or Platform Admin only. G3 untouched (no consumer object changed; the routes write the catalogue rows the consumers already read). Nothing
-- dropped or deleted. One new setting; no table or job. No temporary objects. Spend: none. First use is COORD-S1's (release 281 §2), after S1-Acceptance.
-- Replaces: security.entry_matrix_row_withdraw_v1 and security.entry_matrix_row_restore_v1 bodies (s2203; same signatures); security.entry_row_keep_last_v1 body (s2203; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2210-aer-course-entry-row-withdraw-contract.spec.mjs; rolled-back database test supabase/tests/s2210_aer_course_entry_row_withdraw.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

-- the live bodies are the s2203 ones this replaces (read live 27 Dec 2026)
do $pre$
begin
  if md5(pg_get_functiondef('security.entry_row_keep_last_v1()'::regprocedure)) <> 'ed861fee90ec70624f866a77713b669b' then
    raise exception 's2210 pre-check: the live keep-last trigger function is not the s2203 one'; end if;
  if md5(pg_get_functiondef('security.entry_matrix_row_withdraw_v1(uuid[],text,text,text,uuid)'::regprocedure)) <> '00606db2c763b00fc9b43e95f2b60709' then
    raise exception 's2210 pre-check: the live matrix withdrawal is not the s2203 one'; end if;
  if md5(pg_get_functiondef('security.entry_matrix_row_restore_v1(bigint[],text,text)'::regprocedure)) <> '539bac1fb55761f6e9841d2f829499c6' then
    raise exception 's2210 pre-check: the live matrix restore is not the s2203 one'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'govern.value_row_withdraw_on', 'Withdrawal routes for course entry and English rows: on',
        '1: named course entry rows and English rows can be withdrawn and restored through their governed routes. 0: all four routes refuse at once.',
        'number', '1'::jsonb, 0, 1, 'switch', 3996, 'CF-247 s2210 AER-CourseEntryRowWithdraw and ValueWithdraw-EnglishRows (COORD-S1 release 281 §2 and §3)',
        'Governance', 'security.course_entry_row_withdraw_v1, course_entry_row_restore_v1, course_english_row_withdraw_v1, course_english_row_restore_v1 (s2210)')
on conflict (toolset_key, key) do nothing;
update pipeline.platform_toolset_settings
   set used_by = used_by || ', security.entry_matrix_row_withdraw_v1 (s2203), course_entry_row_withdraw_v1 and course_english_row_withdraw_v1 (s2210)'
 where toolset_key = 'pipeline' and key = 'govern.withdraw_max_rows' and position('s2210' in coalesce(used_by, '')) = 0;

-- 1. course entry rows -------------------------------------------------------------------------------------------------------------------------
create or replace function security.course_entry_row_withdraw_v1(p_row_ids uuid[], p_reason text, p_actor text, p_evidence uuid, p_approved_ref text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ref text := nullif(btrim(coalesce(p_approved_ref, '')), '');
  v_ids uuid[]; v_id uuid; er catalogue.course_entry_requirements; v_after jsonb; v_why text; v_event bigint;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then
    raise exception 'OFF: govern.value_row_withdraw_on is 0; the course entry and English withdrawal routes are switched off' using errcode = '22023';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the withdrawal' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who withdraws' using errcode = '22023'; end if;
  if p_evidence is null or not exists (select from pipeline.evidence_artifacts a where a.id = p_evidence) then
    raise exception 'INVALID_INPUT: name the one stored evidence copy this call rests on' using errcode = '22023';
  end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_row_ids, '{}'::uuid[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the rows to withdraw' using errcode = '22023'; end if;
  if cardinality(v_ids) > greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer) and v_ref is null then
    raise exception 'INVALID_INPUT: % rows is more than govern.withdraw_max_rows; a recorded approval reference is required', cardinality(v_ids) using errcode = '22023';
  end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; er := null; v_after := null;
    begin
      select * into er from catalogue.course_entry_requirements where id = v_id for update;
      if er.id is null then v_why := 'unknown_row';
      elsif er.status is distinct from 'active' then v_why := 'not_active';
      elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = er.course_id and l.field in ('entry_requirements', 'all')) then
        v_why := 'locked';
      else
        update catalogue.course_entry_requirements x set status = 'inactive', updated_at = now(),
               status_reason = left('withdrawn by course_entry_row_withdraw_v1 (s2210): ' || v_reason, 500)  -- fixed: the column's own width
         where x.id = v_id and x.status = 'active'
        returning to_jsonb(x) into v_after;
        if v_after is null then
          v_why := 'held_or_changed_while_withdrawing';  -- the write fence holds the course for another owner, or the row changed
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'course_entry_row_withdraw', v_id::text,
                  jsonb_build_object('contract', 'course_entry_row_withdraw_v1', 'table', 'catalogue.course_entry_requirements', 'row_id', v_id,
                                     'course_id', er.course_id, 'before', to_jsonb(er), 'after', v_after, 'reason', v_reason, 'actor', v_actor,
                                     'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,
                                     'restore', 'security.course_entry_row_restore_v1(array[<receipt id>], <reason>, <actor>)',
                                     'decision', 'COORD-S1 release 281 §2 AER-CourseEntryRowWithdraw (release 266 §4)'),
                  auth.uid())
          returning id into v_event;
          v_courses := v_courses || er.course_id;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('row_id', v_id, 'course_id', er.course_id, 'withdrawn', v_event is not null, 'receipt_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry'));
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'withdrawn', (select count(*) from jsonb_array_elements(v_res) x where (x->>'withdrawn')::boolean), 'rows', v_res, 'publish', v_pub);
end $function$;
comment on function security.course_entry_row_withdraw_v1(uuid[], text, text, uuid, text) is 'CF-247 s2210 AER-CourseEntryRowWithdraw (COORD-S1 release 281 §2, release 266 §4): takes named live course entry rows out of service (to inactive) with reason, actor, one stored evidence copy and, above govern.withdraw_max_rows, an approval reference; one receipt a row with the whole row before and after; refuses unknown, not-live and locked rows; never deletes; republishes the course. Off with govern.value_row_withdraw_on. Reversed by security.course_entry_row_restore_v1.';
revoke all on function security.course_entry_row_withdraw_v1(uuid[], text, text, uuid, text) from public, anon, authenticated;
grant execute on function security.course_entry_row_withdraw_v1(uuid[], text, text, uuid, text) to service_role;

create or replace function security.course_entry_row_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[]; v_id bigint; e pipeline.admin_control_events; er catalogue.course_entry_requirements; v_row uuid; v_why text; v_event bigint; v_after jsonb;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then
    raise exception 'OFF: govern.value_row_withdraw_on is 0; the course entry and English withdrawal routes are switched off' using errcode = '22023';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the restore' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who restores' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_receipt_ids, '{}'::bigint[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the withdrawal receipts' using errcode = '22023'; end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; v_row := null; e := null; er := null; v_after := null;
    begin
      select * into e from pipeline.admin_control_events where id = v_id and area = 'entry' and action = 'course_entry_row_withdraw';
      if e.id is null then v_why := 'not_a_withdrawal_receipt';
      else
        v_row := (e.detail->>'row_id')::uuid;
        select * into er from catalogue.course_entry_requirements where id = v_row for update;
        if exists (select from pipeline.admin_control_events r where r.area = 'entry' and r.action = 'course_entry_row_restore' and r.detail->>'receipt_id' = v_id::text) then
          v_why := 'already_restored';
        elsif exists (select from pipeline.admin_control_events w where w.area = 'entry' and w.action = 'course_entry_row_withdraw' and w.target = e.target and w.id > e.id) then
          v_why := 'stale_receipt';  -- a later withdrawal of the same row exists: restore by that receipt
        elsif er.id is null then v_why := 'unknown_row';
        elsif to_jsonb(er) is distinct from e.detail->'after' then v_why := 'row_changed_since_withdrawal';
        elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = er.course_id and l.field in ('entry_requirements', 'all')) then
          v_why := 'locked';
        else
          update catalogue.course_entry_requirements x set status = e.detail#>>'{before,status}', status_reason = e.detail#>>'{before,status_reason}', updated_at = now()
           where x.id = v_row and x.status = er.status
          returning to_jsonb(x) into v_after;
          if v_after is null then v_why := 'held_or_changed_while_restoring'; end if;
        end if;
        if v_why is null then
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'course_entry_row_restore', v_row::text,
                  jsonb_build_object('contract', 'course_entry_row_withdraw_v1', 'receipt_id', v_id, 'row_id', v_row, 'course_id', er.course_id,
                                     'before', to_jsonb(er), 'after', v_after, 'reason', v_reason, 'actor', v_actor),
                  auth.uid())
          returning id into v_event;
          v_courses := v_courses || er.course_id;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('receipt_id', v_id, 'row_id', v_row, 'restored', v_event is not null, 'event_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry'));
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'restored', (select count(*) from jsonb_array_elements(v_res) x where (x->>'restored')::boolean), 'receipts', v_res, 'publish', v_pub);
end $function$;
comment on function security.course_entry_row_restore_v1(bigint[], text, text) is 'CF-247 s2210 AER-CourseEntryRowWithdraw: reverses course_entry_row_withdraw_v1 receipts once, putting back the old status and status_reason, unless the row differs from the receipt''s after-row, a later withdrawal of the row exists (stale), or the row is locked; one receipt a restore; republishes the course. Off with govern.value_row_withdraw_on.';
revoke all on function security.course_entry_row_restore_v1(bigint[], text, text) from public, anon, authenticated;
grant execute on function security.course_entry_row_restore_v1(bigint[], text, text) to service_role;

-- 2. English rows ------------------------------------------------------------------------------------------------------------------------------
create or replace function security.course_english_row_withdraw_v1(p_row_ids uuid[], p_reason text, p_actor text, p_evidence uuid, p_approved_ref text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ref text := nullif(btrim(coalesce(p_approved_ref, '')), '');
  v_ids uuid[]; v_id uuid; en catalogue.course_english_requirements; v_after jsonb; v_why text; v_event bigint;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then
    raise exception 'OFF: govern.value_row_withdraw_on is 0; the course entry and English withdrawal routes are switched off' using errcode = '22023';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the withdrawal' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who withdraws' using errcode = '22023'; end if;
  if p_evidence is null or not exists (select from pipeline.evidence_artifacts a where a.id = p_evidence) then
    raise exception 'INVALID_INPUT: name the one stored evidence copy this call rests on' using errcode = '22023';
  end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_row_ids, '{}'::uuid[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the rows to withdraw' using errcode = '22023'; end if;
  if cardinality(v_ids) > greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer) and v_ref is null then
    raise exception 'INVALID_INPUT: % rows is more than govern.withdraw_max_rows; a recorded approval reference is required', cardinality(v_ids) using errcode = '22023';
  end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; en := null; v_after := null;
    begin
      select * into en from catalogue.course_english_requirements where id = v_id for update;
      if en.id is null then v_why := 'unknown_row';
      elsif en.status is distinct from 'active' then v_why := 'not_active';
      elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = en.course_id and l.field in ('english', 'all')) then
        v_why := 'locked';
      else
        update catalogue.course_english_requirements x set status = 'withdrawn'
         where x.id = v_id and x.status = 'active'
        returning to_jsonb(x) into v_after;
        if v_after is null then
          v_why := 'held_or_changed_while_withdrawing';  -- a manual lock or the row changed under the update
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'course_english_row_withdraw', v_id::text,
                  jsonb_build_object('contract', 'course_english_row_withdraw_v1', 'table', 'catalogue.course_english_requirements', 'row_id', v_id,
                                     'course_id', en.course_id, 'before', to_jsonb(en), 'after', v_after, 'reason', v_reason, 'actor', v_actor,
                                     'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,
                                     'restore', 'security.course_english_row_restore_v1(array[<receipt id>], <reason>, <actor>)',
                                     'decision', 'COORD-S1 release 281 §3 ValueWithdraw-EnglishRows'),
                  auth.uid())
          returning id into v_event;
          v_courses := v_courses || en.course_id;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('row_id', v_id, 'course_id', en.course_id, 'withdrawn', v_event is not null, 'receipt_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'english'));
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'withdrawn', (select count(*) from jsonb_array_elements(v_res) x where (x->>'withdrawn')::boolean), 'rows', v_res, 'publish', v_pub);
end $function$;
comment on function security.course_english_row_withdraw_v1(uuid[], text, text, uuid, text) is 'CF-247 s2210 ValueWithdraw-EnglishRows (COORD-S1 release 281 §3): takes named live English rows out of service (to withdrawn) with reason, actor, one stored evidence copy and, above govern.withdraw_max_rows, an approval reference; one receipt a row with the whole row before and after; refuses unknown, not-live and locked rows; never deletes; republishes the course. Off with govern.value_row_withdraw_on. Reversed by security.course_english_row_restore_v1.';
revoke all on function security.course_english_row_withdraw_v1(uuid[], text, text, uuid, text) from public, anon, authenticated;
grant execute on function security.course_english_row_withdraw_v1(uuid[], text, text, uuid, text) to service_role;

create or replace function security.course_english_row_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[]; v_id bigint; e pipeline.admin_control_events; en catalogue.course_english_requirements; v_row uuid; v_why text; v_event bigint; v_after jsonb;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if security.pipeline_num_v1('govern.value_row_withdraw_on', 1) < 1 then
    raise exception 'OFF: govern.value_row_withdraw_on is 0; the course entry and English withdrawal routes are switched off' using errcode = '22023';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the restore' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who restores' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_receipt_ids, '{}'::bigint[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the withdrawal receipts' using errcode = '22023'; end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; v_row := null; e := null; en := null; v_after := null;
    begin
      select * into e from pipeline.admin_control_events where id = v_id and area = 'english' and action = 'course_english_row_withdraw';
      if e.id is null then v_why := 'not_a_withdrawal_receipt';
      else
        v_row := (e.detail->>'row_id')::uuid;
        select * into en from catalogue.course_english_requirements where id = v_row for update;
        if exists (select from pipeline.admin_control_events r where r.area = 'english' and r.action = 'course_english_row_restore' and r.detail->>'receipt_id' = v_id::text) then
          v_why := 'already_restored';
        elsif exists (select from pipeline.admin_control_events w where w.area = 'english' and w.action = 'course_english_row_withdraw' and w.target = e.target and w.id > e.id) then
          v_why := 'stale_receipt';  -- a later withdrawal of the same row exists: restore by that receipt
        elsif en.id is null then v_why := 'unknown_row';
        elsif to_jsonb(en) is distinct from e.detail->'after' then v_why := 'row_changed_since_withdrawal';
        elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = en.course_id and l.field in ('english', 'all')) then
          v_why := 'locked';
        else
          -- the table holds no reason column: the old status is put back; the English bands gate judges the row as for any machine write
          update catalogue.course_english_requirements x set status = e.detail#>>'{before,status}'
           where x.id = v_row and x.status = en.status
          returning to_jsonb(x) into v_after;
          if v_after is null then v_why := 'held_or_changed_while_restoring'; end if;
        end if;
        if v_why is null then
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'course_english_row_restore', v_row::text,
                  jsonb_build_object('contract', 'course_english_row_withdraw_v1', 'receipt_id', v_id, 'row_id', v_row, 'course_id', en.course_id,
                                     'before', to_jsonb(en), 'after', v_after, 'reason', v_reason, 'actor', v_actor),
                  auth.uid())
          returning id into v_event;
          v_courses := v_courses || en.course_id;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('receipt_id', v_id, 'row_id', v_row, 'restored', v_event is not null, 'event_id', v_event,
                                                           'status', v_after->>'status', 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'english'));
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'restored', (select count(*) from jsonb_array_elements(v_res) x where (x->>'restored')::boolean), 'receipts', v_res, 'publish', v_pub);
end $function$;
comment on function security.course_english_row_restore_v1(bigint[], text, text) is 'CF-247 s2210 ValueWithdraw-EnglishRows: reverses course_english_row_withdraw_v1 receipts once, putting back the old status, unless the row differs from the receipt''s after-row, a later withdrawal of the row exists (stale), or the row is locked; one receipt a restore; republishes the course. Off with govern.value_row_withdraw_on.';
revoke all on function security.course_english_row_restore_v1(bigint[], text, text) from public, anon, authenticated;
grant execute on function security.course_english_row_restore_v1(bigint[], text, text) to service_role;

-- 3. AER-MatrixRowWithdraw restore contract (release 262 §2) -----------------------------------------------------------------------------------
create or replace function security.entry_matrix_row_withdraw_v1(p_row_ids uuid[], p_reason text, p_actor text, p_approved_ref text default null, p_evidence uuid default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ref text := nullif(btrim(coalesce(p_approved_ref, '')), '');
  v_ids uuid[]; v_id uuid; er catalogue.provider_entry_matrix; v_why text; v_event bigint; v_before jsonb; v_after jsonb;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_providers uuid[] := '{}'; v_pub jsonb := '{}'::jsonb; v_queued integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the withdrawal' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who withdraws' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_row_ids, '{}'::uuid[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the rows to withdraw' using errcode = '22023'; end if;
  if cardinality(v_ids) > greatest(1, security.pipeline_num_v1('govern.withdraw_max_rows', 20)::integer) and v_ref is null then
    raise exception 'INVALID_INPUT: % rows is more than govern.withdraw_max_rows; a recorded Platform Admin approval reference is required', cardinality(v_ids)
      using errcode = '22023';
  end if;
  if p_evidence is not null and not exists (select from pipeline.evidence_artifacts a where a.id = p_evidence) then
    raise exception 'INVALID_INPUT: the evidence named is not a stored copy' using errcode = '22023';
  end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; er := null; v_before := null; v_after := null;
    begin
      select * into er from catalogue.provider_entry_matrix where id = v_id for update;
      v_before := to_jsonb(er);
      if er.id is null then v_why := 'unknown_row';
      elsif er.status is distinct from 'active' then v_why := 'not_active';
      elsif exists (select from pipeline.manual_locks l where (l.entity = 'provider' and l.entity_id = er.provider_id or l.entity = 'course' and l.entity_id = er.course_id)
                      and l.field in ('entry_matrix', 'entry_requirements', 'all')) then
        v_why := 'locked';
      else
        update catalogue.provider_entry_matrix x set status = 'inactive', updated_at = now(),
               status_reason = left('withdrawn by entry_matrix_row_withdraw_v1 (s2203): ' || v_reason, 500), withdrawal_reason = left(v_reason, 500)  -- fixed: the columns' own width
         where x.id = v_id and x.status = 'active'
        returning to_jsonb(x) into v_after;  -- s2210 (release 262 §2 (a)): the receipt holds the whole row after the withdrawal
        if v_after is null then
          v_why := 'held_or_changed_while_withdrawing';  -- the write fence holds the provider for another owner, or the row changed
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'entry_row_withdraw', v_id::text,
                  jsonb_build_object('contract', 'entry_matrix_row_withdraw_v1', 'table', 'catalogue.provider_entry_matrix', 'row_id', v_id,
                                     'provider_id', er.provider_id, 'course_id', er.course_id, 'before', v_before, 'after', v_after,
                                     'reason', v_reason, 'actor', v_actor, 'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,
                                     'restore', 'security.entry_matrix_row_restore_v1(array[<receipt id>], <reason>, <actor>)',
                                     'decision', 'COORD-S1 release 256 §1 AER-MatrixRowWithdraw (Platform Admin 26 Dec 2026 20:32)'),
                  auth.uid())
          returning id into v_event;
          if er.course_id is not null then v_courses := v_courses || er.course_id; else v_providers := v_providers || er.provider_id; end if;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('row_id', v_id, 'provider_id', er.provider_id, 'course_id', er.course_id,
                                                           'withdrawn', v_event is not null, 'receipt_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := v_pub || jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry'));
  end if;
  if cardinality(v_providers) > 0 then
    v_queued := search.course_refresh_request_v1(array(select d.course_id from search.course_documents d join catalogue.courses c on c.id = d.course_id
                                                        where c.provider_id = any (v_providers)), 'entry_matrix_row_withdraw_v1 (s2203)');
    v_pub := v_pub || jsonb_build_object('provider_courses_queued', v_queued);
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'withdrawn', (select count(*) from jsonb_array_elements(v_res) x where (x->>'withdrawn')::boolean),
                            'rows', v_res, 'publish', v_pub);
end $function$;

create or replace function security.entry_matrix_row_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[]; v_id bigint; e pipeline.admin_control_events; er catalogue.provider_entry_matrix; v_row uuid; v_course uuid; v_provider uuid; v_status text;
  v_back text; v_why text; v_event bigint; v_after jsonb;
  v_res jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_providers uuid[] := '{}'; v_pub jsonb := '{}'::jsonb; v_queued integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the restore' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who restores' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_receipt_ids, '{}'::bigint[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the withdrawal receipts' using errcode = '22023'; end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; v_row := null; v_course := null; v_provider := null; e := null; er := null; v_after := null;
    begin
      select * into e from pipeline.admin_control_events where id = v_id and area = 'entry' and action = 'entry_row_withdraw';
      if e.id is null then v_why := 'not_a_withdrawal_receipt';
      elsif exists (select from pipeline.admin_control_events r where r.area = 'entry' and r.action = 'entry_row_restore' and r.detail->>'receipt_id' = v_id::text) then
        v_why := 'already_restored';
      else
        v_row := (e.detail->>'row_id')::uuid; v_course := (e.detail->>'course_id')::uuid; v_provider := (e.detail->>'provider_id')::uuid;
        v_status := e.detail#>>'{after,status}'; v_back := e.detail#>>'{before,status}';
        select * into er from catalogue.provider_entry_matrix where id = v_row for update;
        -- s2210 (release 262 §2 (e)): a receipt older than a later withdrawal of the same row is stale
        if exists (select from pipeline.admin_control_events w where w.area = 'entry' and w.action = 'entry_row_withdraw' and w.target = e.target and w.id > e.id) then
          v_why := 'stale_receipt';
        elsif er.id is null then v_why := 'unknown_row';
        -- s2210 (release 262 §2 (b)): the row must equal the receipt's after-row in every column (source, value, reason); a receipt written before s2210
        -- holds the whole before-row and the after status only: every column but the status, its two reason fields and updated_at must equal the before-row
        elsif (e.detail->'after' ? 'id' and to_jsonb(er) is distinct from e.detail->'after')
           or (not (e.detail->'after' ? 'id') and (er.status is distinct from v_status or (to_jsonb(er) - 'status' - 'status_reason' - 'withdrawal_reason' - 'updated_at')
                                                  is distinct from ((e.detail->'before') - 'status' - 'status_reason' - 'withdrawal_reason' - 'updated_at'))) then
          v_why := 'row_changed_since_withdrawal';
        -- s2210 (release 262 §2 (c)): manual locks as the withdrawal checks them
        elsif exists (select from pipeline.manual_locks l where (l.entity = 'provider' and l.entity_id = er.provider_id or l.entity = 'course' and l.entity_id = er.course_id)
                        and l.field in ('entry_matrix', 'entry_requirements', 'all')) then
          v_why := 'locked';
        elsif exists (select from catalogue.provider_entry_matrix x where x.id <> er.id and x.status = 'active' and x.row_hash = er.row_hash) then
          v_why := 'newer_active_row';
        else
          -- s2210 (release 262 §2 (d)): the old status_reason and withdrawal_reason come back from the receipt, not null
          update catalogue.provider_entry_matrix x set status = v_back, status_reason = e.detail#>>'{before,status_reason}',
                 withdrawal_reason = e.detail#>>'{before,withdrawal_reason}', updated_at = now()
           where x.id = v_row and x.status = v_status
          returning to_jsonb(x) into v_after;
          if v_after is null then v_why := 'row_changed_since_withdrawal'; end if;
        end if;
        if v_why is null then
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'entry_row_restore', v_row::text,
                  jsonb_build_object('contract', 'entry_matrix_row_withdraw_v1', 'receipt_id', v_id, 'row_id', v_row, 'provider_id', v_provider, 'course_id', v_course,
                                     'before', to_jsonb(er), 'after', v_after, 'reason', v_reason, 'actor', v_actor),
                  auth.uid())
          returning id into v_event;
          if v_course is not null then v_courses := v_courses || v_course; else v_providers := v_providers || v_provider; end if;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('receipt_id', v_id, 'row_id', v_row, 'restored', v_event is not null, 'event_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then
    v_pub := v_pub || jsonb_build_object('courses_published', security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry'));
  end if;
  if cardinality(v_providers) > 0 then
    v_queued := search.course_refresh_request_v1(array(select d.course_id from search.course_documents d join catalogue.courses c on c.id = d.course_id
                                                        where c.provider_id = any (v_providers)), 'entry_matrix_row_restore_v1 (s2203)');
    v_pub := v_pub || jsonb_build_object('provider_courses_queued', v_queued);
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'restored', (select count(*) from jsonb_array_elements(v_res) x where (x->>'restored')::boolean), 'receipts', v_res, 'publish', v_pub);
end $function$;
comment on function security.entry_matrix_row_restore_v1(bigint[], text, text) is 'CF-247 s2203 AER-MatrixRowWithdraw, restore contract s2210 (release 262 §2): reverses entry_matrix_row_withdraw_v1 receipts once, putting back the old status, status_reason and withdrawal_reason, unless the row differs from the receipt''s after-row (or, for a receipt before s2210, from its before-row outside the status fields), a later withdrawal of the row exists (stale), the row is locked, or another live row has its row hash; one receipt a restore; republishes both consumers.';

-- 4. Govern-KeepLastActor (release 262 §3) -----------------------------------------------------------------------------------------------------
create or replace function security.entry_row_keep_last_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1953 Engine-EntryRowPersistence: an approved (active) provider entry row that a machine path took out of service is put back at commit
-- when no active row of the same identity (university and row: country, level, qualification, band) is left, so the last approved value
-- stays live until a replacement is admitted. A person's decision (a signed-in session) is never reverted, so approvals, rejections and
-- withdrawals by a person stand. Row values are never changed: only status, status_reason and a provenance marker.
begin
  if auth.uid() is not null then return null; end if;
  -- s2203 AER-MatrixRowWithdraw: a row taken out through the governed withdrawal route (its entry_row_withdraw receipt written in this transaction,
  -- with the reason, actor and approval reference) is an approved decision, as a person's is, so it stands and is not put back
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'entry' and e.created_at = now() and e.action = 'entry_row_withdraw'
                and e.target = new.id::text) then return null; end if;
  if security.pipeline_num_v1('aer.keep_last_approved_on', 1) < 1 then return null; end if;
  if exists (select 1 from catalogue.provider_entry_matrix x where x.id = new.id and x.status = 'active') then return null; end if;
  if exists (select 1 from catalogue.provider_entry_matrix x where x.provider_id = new.provider_id and x.row_hash = new.row_hash and x.status = 'active') then return null; end if;
  update catalogue.provider_entry_matrix x
     set status = 'active',
         status_reason = left('kept: last approved row until a replacement is admitted (was ' || coalesce(x.status, '') || ': ' || coalesce(x.status_reason, '') || ')', 500),
         provenance = coalesce(x.provenance, '{}'::jsonb) || jsonb_build_object('kept_last_approved', true, 'kept_at', now(), 'kept_from_status', x.status),
         updated_at = now()
   where x.id = new.id and x.status is distinct from 'active';
  if found then
    -- s2210 Govern-KeepLastActor (release 262 §3): the actor column holds a person's id; a machine keep records null there and 'engine' in the detail
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('entry_matrix', 'keep_last_approved', 'catalogue.provider_entry_matrix',
            jsonb_build_object('row', new.id, 'provider', new.provider_id, 'country', new.country_code, 'from_status', new.status, 'by', 's1953 Engine-EntryRowPersistence',
                               'actor', 'engine'), null);
  end if;
  return null;
end $function$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.course_entry_row_withdraw_v1', 'L2 write', 'AER',
   'Governed, logged withdrawal of named course entry rows, with restore (s2210)', 'active', '{}'::text[], 's2210', 'AER-CourseEntryRowWithdraw, COORD-S1 release 281 §2'),
  ('function', 'security.course_entry_row_restore_v1', 'L2 write', 'AER',
   'Restore of a course entry row withdrawal by receipt (s2210)', 'active', '{}'::text[], 's2210', 'AER-CourseEntryRowWithdraw, COORD-S1 release 281 §2'),
  ('function', 'security.course_english_row_withdraw_v1', 'L2 write', 'English',
   'Governed, logged withdrawal of named English rows, with restore (s2210)', 'active', '{}'::text[], 's2210', 'ValueWithdraw-EnglishRows, COORD-S1 release 281 §3'),
  ('function', 'security.course_english_row_restore_v1', 'L2 write', 'English',
   'Restore of an English row withdrawal by receipt (s2210)', 'active', '{}'::text[], 's2210', 'ValueWithdraw-EnglishRows, COORD-S1 release 281 §3')
on conflict do nothing;

-- read-back
do $rb$
declare k text := pg_get_functiondef('security.entry_row_keep_last_v1()'::regprocedure);
        w text := pg_get_functiondef('security.entry_matrix_row_withdraw_v1(uuid[],text,text,text,uuid)'::regprocedure);
        r text := pg_get_functiondef('security.entry_matrix_row_restore_v1(bigint[],text,text)'::regprocedure);
        f text;
begin
  -- each new route present and closed to anon and authenticated
  if to_regprocedure('security.course_entry_row_withdraw_v1(uuid[],text,text,uuid,text)') is null or to_regprocedure('security.course_entry_row_restore_v1(bigint[],text,text)') is null
     or to_regprocedure('security.course_english_row_withdraw_v1(uuid[],text,text,uuid,text)') is null or to_regprocedure('security.course_english_row_restore_v1(bigint[],text,text)') is null then
    raise exception 's2210 read-back: a route is missing'; end if;
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'security' and p.proname ~ '^course_(entry|english)_row_(withdraw|restore)_v1$' loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2210 read-back: % is open', f; end if;
  end loop;
  if position('''actor'', ''engine''), null);' in k) = 0 or position('''by'', ''s1953 Engine-EntryRowPersistence''), ''engine'');' in k) > 0 then
    raise exception 's2210 read-back: the keep-last trigger still writes engine into the actor column'; end if;
  if position('e.action = ''entry_row_withdraw''' in k) = 0 then raise exception 's2210 read-back: the governed withdrawal no longer stands at keep-last'; end if;
  if position('returning to_jsonb(x) into v_after;' in w) = 0 or position('''after'', v_after,' in w) = 0 then
    raise exception 's2210 read-back: the matrix receipt does not hold the whole row after'; end if;
  if position('''stale_receipt''' in r) = 0 or position('withdrawal_reason = e.detail#>>''{before,withdrawal_reason}''' in r) = 0 then
    raise exception 's2210 read-back: the matrix restore contract is not in place'; end if;
  if (select (value)::text from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'govern.value_row_withdraw_on') is distinct from '1' then
    raise exception 's2210 read-back: the switch govern.value_row_withdraw_on is not 1'; end if;
end $rb$;
