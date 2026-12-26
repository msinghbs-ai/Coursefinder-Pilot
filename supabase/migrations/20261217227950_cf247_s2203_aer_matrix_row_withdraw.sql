-- CF-247 s2203 AER-MatrixRowWithdraw (COORD-S1 release 256 §1; approved by the Platform Admin, "Yes to all", 26 Dec 2026 20:32 AEDT). Generic engine;
-- no university, row id, address, code, amount or year in this file.
-- Named live entry rows (catalogue.provider_entry_matrix) could only be withdrawn a whole machine run at a time. This adds one governed pair beside
-- the fee and intake pair (security.value_withdraw_v1 / value_restore_v1, s2181, unchanged):
--   * security.entry_matrix_row_withdraw_v1(row ids, reason, actor, approval reference, evidence): each active row goes to inactive with its reason
--     (status_reason, withdrawal_reason), under its own row lock and status check; one receipt a row (admin_control_events, area entry, action
--     entry_row_withdraw) with the whole old row, the reason, actor, approval reference and evidence. Never a delete.
--   * refused per row: unknown, not live (not active), locked (a provider or course manual lock on the entry writers' own lock fields, as
--     security.gdam_entry_matrix_admit_v1 checks them), and a row the write fence holds for another owner (the update does not land); the whole
--     call above govern.withdraw_max_rows (the existing G2 setting of the withdrawal route) without an approval reference.
--   * security.entry_matrix_row_restore_v1(receipt ids, reason, actor) puts a row back exactly (status back, reason fields cleared) unless another
--     live row has its row hash or the row changed since; one receipt a restore (action entry_row_restore); a receipt is restored once.
--   * both consumers: a course-level row republishes its course through security.gdam_publish_v1 (scope entry), as fees and intakes do; a
--     provider-level row is shown on all the provider's courses, so those with a search document are queued for the minute refresh
--     (search.course_refresh_request_v1, drained by job search-course-refresh in batches of batch.search_course_refresh).
--   * security.entry_row_keep_last_v1 (s1953, the commit-time trigger that puts back the last active row of an identity that a machine path took
--     out) lets a row withdrawn through this route stand: its receipt written in the same transaction marks an approved decision, as a signed-in
--     person's already does. Without this, a service call's withdrawal would be reverted at commit (every active row is the last of its row hash).
-- Service or Platform Admin only. G3 untouched (no consumer object changed). Nothing dropped or deleted. No table, job or setting. No temporary
-- objects. Spend: none. First use is COORD-S1's (release 256 §1), not this migration's.
-- Version 20261217227950 sits below the open #2574 (228000) and #2579 (229000) so neither needs a rename.
-- Replaces: security.entry_row_keep_last_v1 body (s1953; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2203-aer-matrix-row-withdraw-contract.spec.mjs; rolled-back database test supabase/tests/s2203_aer_matrix_row_withdraw.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

-- the live keep-last definition is the s1953 one this replaces
do $pre$
begin
  if md5(pg_get_functiondef('security.entry_row_keep_last_v1()'::regprocedure)) <> '5b3521cd3615d990fb8aa9807e5c4245' then
    raise exception 's2203 pre-check: the live keep-last trigger function is not the one this replaces';
  end if;
end $pre$;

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
  v_ids uuid[]; v_id uuid; er catalogue.provider_entry_matrix; v_why text; v_event bigint; v_before jsonb;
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
    v_why := null; v_event := null; er := null; v_before := null;
    begin
      select * into er from catalogue.provider_entry_matrix where id = v_id for update;
      v_before := to_jsonb(er);
      if er.id is null then v_why := 'unknown_row';
      elsif er.status is distinct from 'active' then v_why := 'not_active';
      elsif exists (select from pipeline.manual_locks l where (l.entity = 'provider' and l.entity_id = er.provider_id or l.entity = 'course' and l.entity_id = er.course_id)
                      and l.field in ('entry_matrix', 'entry_requirements', 'all')) then
        v_why := 'locked';
      else
        update catalogue.provider_entry_matrix set status = 'inactive', updated_at = now(),
               status_reason = left('withdrawn by entry_matrix_row_withdraw_v1 (s2203): ' || v_reason, 500), withdrawal_reason = left(v_reason, 500)  -- fixed: the columns' own width
         where id = v_id and status = 'active';
        if not found then
          v_why := 'held_or_changed_while_withdrawing';  -- the write fence holds the provider for another owner, or the row changed
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'entry_row_withdraw', v_id::text,
                  jsonb_build_object('contract', 'entry_matrix_row_withdraw_v1', 'table', 'catalogue.provider_entry_matrix', 'row_id', v_id,
                                     'provider_id', er.provider_id, 'course_id', er.course_id, 'before', v_before, 'after', jsonb_build_object('status', 'inactive'),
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
comment on function security.entry_matrix_row_withdraw_v1(uuid[], text, text, text, uuid) is 'CF-247 s2203 AER-MatrixRowWithdraw: takes named live entry matrix rows out of service (to inactive) with reason, actor, evidence and, above govern.withdraw_max_rows, an approval reference; one receipt a row with the whole old row; refuses unknown, not-live and locked rows; never deletes; republishes both consumers. Reversed exactly by security.entry_matrix_row_restore_v1.';
revoke all on function security.entry_matrix_row_withdraw_v1(uuid[], text, text, text, uuid) from public, anon, authenticated;
grant execute on function security.entry_matrix_row_withdraw_v1(uuid[], text, text, text, uuid) to service_role;

create or replace function security.entry_matrix_row_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[]; v_id bigint; e pipeline.admin_control_events; v_row uuid; v_course uuid; v_provider uuid; v_status text; v_back text; v_why text; v_event bigint;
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
    v_why := null; v_event := null; v_row := null; v_course := null; v_provider := null; e := null;
    begin
      select * into e from pipeline.admin_control_events where id = v_id and area = 'entry' and action = 'entry_row_withdraw';
      if e.id is null then v_why := 'not_a_withdrawal_receipt';
      elsif exists (select from pipeline.admin_control_events r where r.area = 'entry' and r.action = 'entry_row_restore' and r.detail->>'receipt_id' = v_id::text) then
        v_why := 'already_restored';
      else
        v_row := (e.detail->>'row_id')::uuid; v_course := (e.detail->>'course_id')::uuid; v_provider := (e.detail->>'provider_id')::uuid;
        v_status := e.detail#>>'{after,status}'; v_back := e.detail#>>'{before,status}';
        if exists (select from catalogue.provider_entry_matrix x join catalogue.provider_entry_matrix w on w.id = v_row
                    where x.id <> w.id and x.status = 'active' and x.row_hash = w.row_hash) then
          v_why := 'newer_active_row';
        else
          update catalogue.provider_entry_matrix set status = v_back, status_reason = null, withdrawal_reason = null, updated_at = now()
           where id = v_row and status = v_status;
          if not found then v_why := 'row_changed_since_withdrawal'; end if;
        end if;
        if v_why is null then
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'entry_row_restore', v_row::text,
                  jsonb_build_object('contract', 'entry_matrix_row_withdraw_v1', 'receipt_id', v_id, 'row_id', v_row, 'provider_id', v_provider, 'course_id', v_course,
                                     'before', jsonb_build_object('status', v_status), 'after', jsonb_build_object('status', v_back), 'reason', v_reason, 'actor', v_actor),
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
comment on function security.entry_matrix_row_restore_v1(bigint[], text, text) is 'CF-247 s2203 AER-MatrixRowWithdraw: reverses entry_matrix_row_withdraw_v1 receipts exactly, once, unless another live row has the row hash or the row changed; one receipt a restore; republishes both consumers.';
revoke all on function security.entry_matrix_row_restore_v1(bigint[], text, text) from public, anon, authenticated;
grant execute on function security.entry_matrix_row_restore_v1(bigint[], text, text) to service_role;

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
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('entry_matrix', 'keep_last_approved', 'catalogue.provider_entry_matrix',
            jsonb_build_object('row', new.id, 'provider', new.provider_id, 'country', new.country_code, 'from_status', new.status, 'by', 's1953 Engine-EntryRowPersistence'), 'engine');
  end if;
  return null;
end $function$;

-- read-back
do $rb$
begin
  if to_regprocedure('security.entry_matrix_row_withdraw_v1(uuid[],text,text,text,uuid)') is null
     or to_regprocedure('security.entry_matrix_row_restore_v1(bigint[],text,text)') is null then
    raise exception 's2203 read-back: a route is missing'; end if;
  if has_function_privilege('anon', 'security.entry_matrix_row_withdraw_v1(uuid[],text,text,text,uuid)', 'execute')
     or has_function_privilege('anon', 'security.entry_matrix_row_restore_v1(bigint[],text,text)', 'execute') then
    raise exception 's2203 read-back: a route is open to anon'; end if;
  if pg_get_functiondef('security.entry_row_keep_last_v1()'::regprocedure) not like '%e.action = ''entry_row_withdraw''%' then
    raise exception 's2203 read-back: the keep-last trigger does not let a governed withdrawal stand'; end if;
end $rb$;
