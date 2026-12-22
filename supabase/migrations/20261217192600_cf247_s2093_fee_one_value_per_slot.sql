-- CF-247 s2093 Engine-ReaderGateMaintenance / Admit now: one fee value per slot (COORD-S1 release 87 item 1, P0; S1-Build standing order v7.4.3 §2,
-- inside the approved on-demand engine item and Engine-ReaderGateMaintenance fixes; MANDATE-ONDEMAND-V743 §3.5).
--   * Defect: the native fee writer keys a row by (course, source, source_fee_key). A value read from the course page carries a different key from the
--     row it replaces (a fee-schedule or D74 key), so the old row stayed active beside the new one: two active 2027 international tuition rows with
--     different amounts in one slot, the consumers still showing the old value, and Admit now counting a "replacement" that never happened.
--   * Fix (generic, one writer): when security.native_fee_admit_v1 writes an active row, every other active row of the same slot (course, audience,
--     fee type, year, campus, basis) is superseded, whatever its source_fee_key, by the new security.fee_slot_supersede_v1. The old values (and a
--     changed value of the same key) are kept in a pilot_write_v1 receipt (pipeline.admin_control_events, action fee_slot_replace), reversible.
--     When the read value is already live (the s1601 unchanged path) but the slot still holds another active row, that row is superseded the same
--     way and the live row is re-confirmed, so a re-run leaves one active row. A slot that cannot be cleared (lock, fence) fails the row's step and
--     writes nothing (C31). A value written after the reading was taken is still kept (s1604 newer_value_kept).
--   * Admit now counts a fee as replaced only when that supersede happened (a fee_slot_replace receipt on the row); every other written row counts
--     as filled.
--   * No row is changed by this migration. The 7 courses that hold two active rows today are left for S3-UniAdmit's re-run (release 87 item 1).
-- G3 untouched. Nothing dropped. Spend: none.
-- Replaces: the same-key-only overwrite in security.native_fee_admit_v1, and Admit now's fee "replaced" count taken from earlier refresh revisions
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2093-fee-one-value-per-slot-contract.spec.mjs; rolled-back database test supabase/tests/s2093_fee_one_value_per_slot.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.fee_slot_supersede_v1(p_keep uuid, p_owner text, p_prev jsonb default null, p_quote text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2093: one value per slot. Supersedes every other active row of the kept row's slot (course, audience, fee type, year, campus, basis),
-- whatever its source key, and writes a reversible pilot_write_v1 receipt keeping the old values (p_prev: the kept row's own value before an
-- in-place change, when it was active and different). Returns null when nothing was replaced. Raises when the slot is not cleared (a locked or
-- fenced older row), so the caller's row step writes nothing.
declare k catalogue.course_fees; v_sup jsonb; v_before jsonb; v_event bigint;
begin
  select * into k from catalogue.course_fees x where x.id = p_keep;
  if k.id is null or k.status <> 'active' then raise exception 'INVALID_INPUT: the kept fee row is not active' using errcode = '22023'; end if;
  -- a manually locked course keeps every row as it is (the lock holds; nothing is replaced)
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = k.course_id and l.field in ('tuition', 'fees', 'all')) then
    return null;
  end if;
  with s as (
    update catalogue.course_fees x set status = 'superseded', updated_at = now(),
           notes = coalesce(x.notes, '') || ' | superseded by ' || k.id::text || ' (one value per slot, s2093)'
     where x.course_id = k.course_id and x.id <> k.id and x.status = 'active' and x.audience is not distinct from k.audience
       and x.fee_type = k.fee_type and x.fee_year is not distinct from k.fee_year and x.campus_id is not distinct from k.campus_id
       and x.basis is not distinct from k.basis
    returning x.id, x.amount, x.currency_code, x.basis, x.source_id, x.source_fee_key, x.evidence_id)
  select jsonb_agg(jsonb_build_object('fee_id', s.id, 'amount', s.amount, 'currency_code', s.currency_code, 'basis', s.basis, 'source_id', s.source_id,
                                      'source_fee_key', s.source_fee_key, 'evidence_id', s.evidence_id) order by s.id) into v_sup from s;
  if exists (select 1 from catalogue.course_fees x
              where x.course_id = k.course_id and x.id <> k.id and x.status = 'active' and x.audience is not distinct from k.audience
                and x.fee_type = k.fee_type and x.fee_year is not distinct from k.fee_year and x.campus_id is not distinct from k.campus_id
                and x.basis is not distinct from k.basis) then
    raise exception 'SLOT_NOT_CLEARED: another active row of the slot is kept (locked or fenced)' using errcode = 'P0001';
  end if;
  v_before := coalesce(v_sup, '[]'::jsonb) || case when p_prev is not null then jsonb_build_array(p_prev || jsonb_build_object('same_row', true)) else '[]'::jsonb end;
  if jsonb_array_length(v_before) = 0 then return null; end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_slot_replace', k.id::text,
          jsonb_build_object('contract', 'pilot_write_v1', 'by', coalesce(p_owner, 'native_fee_admit_v1'), 'method', 'slot_supersede', 'table', 'catalogue.course_fees',
                             'row_id', k.id, 'field', 'tuition', 'write', 'replace', 'course_id', k.course_id,
                             'slot', jsonb_build_object('audience', k.audience, 'fee_type', k.fee_type, 'fee_year', k.fee_year, 'campus_id', k.campus_id, 'basis', k.basis),
                             'before', v_before,
                             'after', jsonb_build_object('fee_id', k.id, 'amount', k.amount, 'currency_code', k.currency_code, 'basis', k.basis, 'source_id', k.source_id,
                                                         'source_fee_key', k.source_fee_key, 'evidence_id', k.evidence_id),
                             'superseded_row_ids', coalesce((select jsonb_agg(z->'fee_id') from jsonb_array_elements(coalesce(v_sup, '[]'::jsonb)) z), '[]'::jsonb),
                             'evidence', jsonb_build_object('id', k.evidence_id, 'quote', left(p_quote, 500)),
                             'reversible', true, 'reverse', jsonb_build_object('reactivate', coalesce(v_sup, '[]'::jsonb), 'restore', p_prev),
                             'decision', 'COORD-S1 release 87 item 1; MANDATE-ONDEMAND-V743 §3.5 (Platform Admin overwrite rule, 20 Dec 2026 13:19 and 14:56): a fee proved from the course''s own stored page replaces every other active value of its slot, the old value kept'),
          null)
  returning id into v_event;
  return jsonb_build_object('replaced', true, 'superseded', coalesce(v_sup, '[]'::jsonb), 'receipt_event', v_event);
end $f$;
comment on function security.fee_slot_supersede_v1(uuid, text, jsonb, text) is
  'CF-247 s2093: one fee value per slot (course, audience, fee type, year, campus, basis): supersedes the other active rows whatever their key, with a reversible receipt keeping the old values; raises when the slot is not cleared.';
revoke all on function security.fee_slot_supersede_v1(uuid, text, jsonb, text) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2093 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2093 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the native writer: a written active row clears its slot; an unchanged live value whose slot holds another active row clears it too
select pg_temp.cf_edit_def('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure, 'dc30d4bcf47ece76554e525b34409ea6',
  array[$oa$declare r jsonb; a jsonb; v_id uuid; v_status text;$oa$,
        $ob$        elsif v_same is not null then
          -- nothing is written: a write, even of last_verified_at, would mark the key dirty again (course_fees_mdg_capture)
          v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same);$ob$,
        $oc$        begin  -- C31: a write the database refused fails this row's step, not the batch
          insert into catalogue.course_fees as f$oc$,
        $od$            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id);$od$],
  array[$na$declare r jsonb; a jsonb; v_id uuid; v_status text; v_slot jsonb; v_prev jsonb;$na$,
        $nb$        elsif v_same is not null then
          -- nothing is written: a write, even of last_verified_at, would mark the key dirty again (course_fees_mdg_capture)
          -- CF-247 s2093: unless the slot still holds another active row; then that row is superseded (receipt) and the live value re-confirmed
          begin
            v_slot := security.fee_slot_supersede_v1(v_same, p_owner, null, r->>'row_text');
            if v_slot is null then
              v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same);
            else
              update catalogue.course_fees x set last_verified_at = now() where x.id = v_same;
              v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_same) || v_slot; v_courses := v_courses || (r->>'course_id')::uuid;
            end if;
          exception when others then
            v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);
          end;$nb$,
        $nc$        begin  -- C31: a write the database refused fails this row's step, not the batch
          -- CF-247 s2093: the value this key already holds, kept in the receipt when an active value changes in place
          select jsonb_build_object('fee_id', x.id, 'amount', x.amount, 'currency_code', x.currency_code, 'basis', x.basis, 'source_id', x.source_id,
                                    'source_fee_key', x.source_fee_key, 'evidence_id', x.evidence_id) into v_prev
            from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.source_id = (r->>'source_id')::uuid and x.source_fee_key = r->>'source_fee_key' and x.status = 'active'
             and (x.amount is distinct from (a->>'amount')::numeric or x.basis is distinct from a->>'basis');
          insert into catalogue.course_fees as f$nc$,
        $nd$            -- CF-247 s2093 (release 87 item 1): one value per slot; the other active rows of the slot are superseded whatever their key, old values receipted
            v_slot := security.fee_slot_supersede_v1(v_id, p_owner, v_prev, r->>'row_text');
            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id) || coalesce(v_slot, '{}'::jsonb);$nd$]);

-- Admit now: a fee counts as replaced only when its row carries a fee_slot_replace receipt; every other written row is a fill
select pg_temp.cf_edit_def('security.admit_now_read_v1(uuid)'::regprocedure, '797bd7e90a0fe3c6e284be07c37805be',
  array[$oa$v_receipts int := 0; v_refused text;$oa$,
        $ob$    x := jsonb_build_object('read', v_read, 'filled', case when f = 'fees' then coalesce((o->>'first_fill')::int, 0) else 0 end,
                            'replaced', case when f = 'fees' then coalesce((o->>'refreshed')::int, 0) else 0 end,$ob$],
  array[$na$v_receipts int := 0; v_refused text; v_rep int := 0;$na$,
        $nb$    -- CF-247 s2093: replaced = the written courses whose row superseded another value of its slot (fee_slot_replace receipt)
    v_rep := case when f = 'fees' then (select count(distinct r3->>'course_id') from jsonb_array_elements(coalesce(o->'receipts', '[]'::jsonb)) r3
                                         where exists (select 1 from pipeline.admin_control_events e
                                                        where e.detail->>'contract' = 'pilot_write_v1' and e.detail->>'row_id' = split_part(r3->>'receipt_id', ':', 2)
                                                          and e.action = 'fee_slot_replace' and e.created_at >= coalesce(q.requested_at, '-infinity'::timestamptz)))
                  else 0 end;
    x := jsonb_build_object('read', v_read, 'filled', case when f = 'fees' then greatest(coalesce((o->>'admitted')::int, 0) - v_rep, 0) else 0 end,
                            'replaced', v_rep,$nb$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure);
begin
  if strpos(d, 'v_slot := security.fee_slot_supersede_v1(v_id, p_owner, v_prev, r->>''row_text'');') = 0
     or strpos(d, 'v_slot := security.fee_slot_supersede_v1(v_same, p_owner, null, r->>''row_text'');') = 0 then
    raise exception 's2093 read-back: the native writer does not clear the slot'; end if;
  if strpos(pg_get_functiondef('security.admit_now_read_v1(uuid)'::regprocedure), 'e.action = ''fee_slot_replace''') = 0 then
    raise exception 's2093 read-back: Admit now does not count replacements from the receipt'; end if;
  if has_function_privilege('authenticated', 'security.fee_slot_supersede_v1(uuid,text,jsonb,text)', 'execute') then
    raise exception 's2093 read-back: the slot function is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2093 read-back: build drift is not empty'; end if;
end $rb$;
