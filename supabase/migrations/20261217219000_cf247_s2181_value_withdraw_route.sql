-- CF-247 s2181 Untether-Core / UniGovern (COORD-S1 release 186 item 2 (P0), as answered by release 188; Platform Admin decision 25 Dec 2026 05:29,
-- admin #5141): a governed withdrawal route for a wrong live value written by any writer, and its restore.
--   security.d74_receipt_withdraw_v1 withdraws only rows with a D74 write receipt, and security.write_receipt_reverse_v1 only reversible page-write
--   receipts; a wrong active fee or start written by an older loader or by Admit now (no such receipt) had no governed way out.
--   * security.value_withdraw_v1(p_table, p_row_ids, p_reason, p_actor, p_approved_ref, p_evidence): for catalogue.course_fees and
--     catalogue.course_intakes rows that are active. Under the course's field fence (mdg_governed_begin_v1, as the D74 and receipt routes), each row
--     is taken out of service, never deleted (a fee becomes inactive: the table has no withdrawn status; a start becomes withdrawn, as the receipt
--     routes do), with one receipt per row in pipeline.admin_control_events (action value_withdraw) that keeps the whole old row, the reason, the
--     actor, the approval reference and the evidence named. A row under a manual lock, not active, or of a course another writer holds is left as it
--     is with its reason. The consumer projection follows (security.gdam_publish_v1 per field, as the receipt routes). A batch larger than the
--     setting govern.withdraw_max_rows needs a recorded approval reference.
--   * security.value_restore_v1(p_receipt_ids, p_reason, p_actor): reverses a withdrawal exactly: the row goes back to the status the receipt kept,
--     only while it still has the status the withdrawal gave it and no newer active row of the same slot exists; one receipt each (value_restore);
--     a receipt is restored once.
--   Callers: the service (postgres or service_role) or the Platform Admin (rank 6). People run it; no job calls it.
-- No catalogue value: no university, row id, address, course code, amount, date or year (the rows are named by the caller). G3 untouched: the
-- consumer objects are read only through the existing publisher. Nothing dropped or deleted (rows change status only). No temporary objects.
-- Replaces: nothing (a new route beside security.d74_receipt_withdraw_v1 and security.write_receipt_reverse_v1, which stay for their receipts)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2181-value-withdraw-route-contract.spec.mjs; rolled-back database test supabase/tests/s2181_value_withdraw.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'govern.withdraw_max_rows', 'Withdrawal route: rows withdrawn in one call without an approval reference',
        'A call of the governed withdrawal route that names more rows than this needs a recorded Platform Admin approval reference.',
        'number', '20'::jsonb, 1, 500, 'rows', 3995, 'CF-247 s2181 (COORD-S1 releases 186 item 2 and 188 §3)', 'Governance', 'security.value_withdraw_v1')
on conflict (toolset_key, key) do nothing;

create or replace function security.value_withdraw_v1(p_table text, p_row_ids uuid[], p_reason text, p_actor text,
                                                       p_approved_ref text default null, p_evidence uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ref text := nullif(btrim(coalesce(p_approved_ref, '')), '');
  v_field text;
  v_ids uuid[];
  v_courses uuid[];
  v_fence jsonb;
  v_claimed uuid[] := '{}';
  v_locked text[];
  v_id uuid;
  fr catalogue.course_fees;
  ir catalogue.course_intakes;
  v_course uuid; v_provider uuid; v_before jsonb; v_after text; v_why text; v_event bigint;
  v_res jsonb := '[]'::jsonb;
  v_done uuid[] := '{}';
  v_pub jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  v_field := case p_table when 'catalogue.course_fees' then 'fees' when 'catalogue.course_intakes' then 'intakes' end;
  if v_field is null then raise exception 'INVALID_INPUT: the table is catalogue.course_fees or catalogue.course_intakes' using errcode = '22023'; end if;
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
  v_locked := case v_field when 'fees' then array['tuition', 'fees', 'all'] else array['intakes', 'intake', 'all'] end;

  -- the courses of the rows, claimed under the field's fence
  if v_field = 'fees' then
    select array_agg(distinct f.course_id) into v_courses from catalogue.course_fees f where f.id = any (v_ids);
  else
    select array_agg(distinct i.course_id) into v_courses from catalogue.course_intakes i where i.id = any (v_ids);
  end if;
  if coalesce(cardinality(v_courses), 0) > 0 then
    v_fence := security.mdg_governed_begin_v1('value-withdraw:' || txid_current(), v_courses, array[v_field], null);
    v_claimed := array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x);
    perform security.mdg_present_v1(v_fence);
  end if;

  foreach v_id in array v_ids loop
    v_why := null; v_event := null; v_course := null; v_before := null; fr := null; ir := null;
    begin
      if v_field = 'fees' then
        select * into fr from catalogue.course_fees where id = v_id for update;
        v_course := fr.course_id; v_before := to_jsonb(fr); v_after := 'inactive';  -- fixed: course_fees has no withdrawn status (check constraint)
        if fr.id is null then v_why := 'unknown_row';
        elsif fr.status is distinct from 'active' then v_why := 'not_active';
        end if;
      else
        select * into ir from catalogue.course_intakes where id = v_id for update;
        v_course := ir.course_id; v_before := to_jsonb(ir); v_after := 'withdrawn';
        if ir.id is null then v_why := 'unknown_row';
        elsif ir.status is distinct from 'active' then v_why := 'not_active';
        end if;
      end if;
      if v_why is null and exists (select from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = v_course and m.field = any (v_locked)) then
        v_why := 'locked';
      elsif v_why is null and not (v_course = any (v_claimed)) then
        v_why := 'fenced';
      end if;
      if v_why is null then
        select c.provider_id into v_provider from catalogue.courses c where c.id = v_course;
        if v_field = 'fees' then
          update catalogue.course_fees set status = v_after, updated_at = now(),
                 notes = left(coalesce(notes, '') || ' | withdrawn by value_withdraw_v1 (s2181) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'), 1000)  -- fixed: the column's own width
           where id = v_id and status = 'active';
        else
          update catalogue.course_intakes set status = v_after where id = v_id and status = 'active';
        end if;
        if not found then
          v_why := 'changed_while_withdrawing';
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values (v_field, 'value_withdraw', v_id::text,
                  jsonb_build_object('contract', 'value_withdraw_v1', 'table', p_table, 'field', v_field, 'row_id', v_id, 'course_id', v_course,
                                     'provider_id', v_provider, 'before', v_before, 'after', jsonb_build_object('status', v_after),
                                     'reason', v_reason, 'actor', v_actor, 'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,
                                     'decision', 'COORD-S1 release 186 item 2: a wrong live value of any writer is taken out through one governed route'),
                  null)
          returning id into v_event;
          v_done := v_done || v_course;
        end if;
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('row_id', v_id, 'course_id', v_course, 'withdrawn', v_event is not null,
                                                           'receipt_id', v_event, 'why', v_why));
  end loop;

  if v_fence is not null then perform security.mdg_governed_end_v1(v_fence, 'value_withdraw'); end if;
  if cardinality(v_done) > 0 then
    v_pub := security.gdam_publish_v1(array(select distinct x from unnest(v_done) x), 'courses', v_field);
  end if;
  return jsonb_build_object('ok', true, 'table', p_table, 'asked', cardinality(v_ids),
                            'withdrawn', (select count(*) from jsonb_array_elements(v_res) x where (x->>'withdrawn')::boolean),
                            'rows', v_res, 'publish', v_pub);
end $function$;
revoke all on function security.value_withdraw_v1(text, uuid[], text, text, text, uuid) from public, anon, authenticated;
grant execute on function security.value_withdraw_v1(text, uuid[], text, text, text, uuid) to service_role;
comment on function security.value_withdraw_v1(text, uuid[], text, text, text, uuid) is
  'CF-247 s2181 (COORD-S1 release 186 item 2): take wrong active course fee or start rows of any writer out of service (never deleted), one receipt each with the old row; reversible with security.value_restore_v1.';

create or replace function security.value_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[];
  e pipeline.admin_control_events;
  v_id bigint; v_row uuid; v_course uuid; v_field text; v_status text; v_back text; v_why text; v_event bigint; v_fence jsonb;
  v_res jsonb := '[]'::jsonb;
  v_pub jsonb := '{}'::jsonb;
  v_scope text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'the service or the Platform Admin is required' using errcode = '42501';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the restore' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who restores' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_receipt_ids, '{}'::bigint[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the withdrawal receipts' using errcode = '22023'; end if;
  foreach v_id in array v_ids loop
    v_why := null; v_event := null; v_row := null; v_course := null; v_fence := null;
    begin
      select * into e from pipeline.admin_control_events where id = v_id and action = 'value_withdraw';
      if e.id is null then v_why := 'not_a_withdrawal_receipt';
      elsif exists (select from pipeline.admin_control_events r where r.action = 'value_restore' and r.detail->>'receipt_id' = v_id::text) then v_why := 'already_restored';
      else
        v_row := (e.detail->>'row_id')::uuid; v_course := (e.detail->>'course_id')::uuid; v_field := e.detail->>'field';
        v_status := e.detail#>>'{after,status}'; v_back := e.detail#>>'{before,status}';
        v_fence := security.mdg_governed_begin_v1('value-restore:' || v_id, array[v_course], array[v_field], null);
        if not (coalesce(v_fence->'claimed', '[]'::jsonb) ? v_course::text) then
          v_why := 'fenced';
        else
          perform security.mdg_present_v1(v_fence);
          if v_field = 'fees' then
            if exists (select from catalogue.course_fees x join catalogue.course_fees w on w.id = v_row
                        where x.course_id = w.course_id and x.id <> w.id and x.status = 'active' and x.audience is not distinct from w.audience
                          and x.fee_type = w.fee_type and x.fee_year is not distinct from w.fee_year and x.campus_id is not distinct from w.campus_id
                          and x.basis is not distinct from w.basis) then
              v_why := 'newer_active_row';
            else
              update catalogue.course_fees set status = v_back, updated_at = now(),
                     notes = left(coalesce(notes, '') || ' | restored by value_restore_v1 (s2181) of receipt ' || v_id, 1000)  -- fixed: the column's own width
               where id = v_row and status = v_status;
              if not found then v_why := 'row_changed_since_withdrawal'; end if;
            end if;
          else
            if exists (select from catalogue.course_intakes x join catalogue.course_intakes w on w.id = v_row
                        where x.course_id = w.course_id and x.id <> w.id and x.status = 'active' and x.intake_year is not distinct from w.intake_year
                          and x.campus_id is not distinct from w.campus_id and x.start_date is not distinct from w.start_date) then
              v_why := 'newer_active_row';
            else
              update catalogue.course_intakes set status = v_back where id = v_row and status = v_status;
              if not found then v_why := 'row_changed_since_withdrawal'; end if;
            end if;
          end if;
          if v_why is null then
            insert into pipeline.admin_control_events (area, action, target, detail, actor)
            values (v_field, 'value_restore', v_row::text,
                    jsonb_build_object('contract', 'value_withdraw_v1', 'receipt_id', v_id, 'table', e.detail->>'table', 'field', v_field, 'row_id', v_row,
                                       'course_id', v_course, 'before', jsonb_build_object('status', v_status), 'after', jsonb_build_object('status', v_back),
                                       'reason', v_reason, 'actor', v_actor), null)
            returning id into v_event;
            v_pub := jsonb_set(v_pub, array[v_field], coalesce(v_pub->v_field, '[]'::jsonb) || to_jsonb(v_course::text));
          end if;
        end if;
        perform security.mdg_governed_end_v1(v_fence, 'value_restore');
      end if;
    exception when others then
      v_why := left(sqlerrm, 300); v_event := null;
    end;
    v_res := v_res || jsonb_build_array(jsonb_build_object('receipt_id', v_id, 'row_id', v_row, 'restored', v_event is not null, 'event_id', v_event, 'why', v_why));
  end loop;
  foreach v_scope in array coalesce(array(select k from jsonb_object_keys(v_pub) k order by k), '{}'::text[]) loop
    v_pub := jsonb_set(v_pub, array[v_scope], security.gdam_publish_v1(array(select distinct (x #>> '{}')::uuid from jsonb_array_elements(v_pub->v_scope) x), 'courses', v_scope));
  end loop;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'restored', (select count(*) from jsonb_array_elements(v_res) x where (x->>'restored')::boolean), 'receipts', v_res, 'publish', v_pub);
end $function$;
revoke all on function security.value_restore_v1(bigint[], text, text) from public, anon, authenticated;
grant execute on function security.value_restore_v1(bigint[], text, text) to service_role;
comment on function security.value_restore_v1(bigint[], text, text) is
  'CF-247 s2181: reverse a value_withdraw_v1 receipt exactly (the row back to the status the receipt kept), once, only while the row is as the withdrawal left it and no newer active row of its slot exists.';
