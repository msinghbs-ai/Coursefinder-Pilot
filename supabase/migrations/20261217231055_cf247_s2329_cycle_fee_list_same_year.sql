-- CF-247 s2329 Cycle-UpdateAllFields, step 5, fee lists (UPDATE-CYCLE-V743.md section 7 test 2: "a changed amount in the same year replaces the old one, two receipts"; COORD-S1 releases 520 section 1
-- and 522 section 3; author lane S1-Build-3; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, country, list, course or amount is written here.
--   Today a newer copy of a registered fee list fills the courses that have no fee of its year, and moves an equal fee to the new copy. An amount that changed is skipped, so the old one stays live.
--   With the update cycle on, the verified apply also replaces a changed amount, course by course:
--   (1) only rows that already passed every check of the apply (year, audience, printed amount, course code, rules digest, qualification, locks) come this far, and only with one amount for the course;
--   (2) the live fee must be the course's one live international fee of that year, of the same basis, and must rest on an older copy of the same address; a fee from another page is never touched;
--   (3) a change larger than cycle.fee_change_max_percent is held by name, for a person: a list whose columns moved must not rewrite a university's fees;
--   (4) the old row goes off and keeps its amount, the list writer writes the new one with its own checks, and the receipt names both; if the new one is not written, that course is left as it was.
--   Two receipts for each replaced fee: the slot's replace receipt (the old value out) and the apply's own write receipt (the new value in).
--   Ships off: nothing changes while cycle.update_on is 0 or absent. A list under a restricted key scope is not taken.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job or schedule, no rule row, no temporary objects. No fee is written by this file. Spend: none.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 (md5 1e9cc950), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2329-cycle-fee-list-same-year-contract.spec.mjs; rolled-back database test supabase/tests/s2329_cycle_fee_list_same_year.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) is distinct from '1e9cc9502f4ff55d31af1f55106133c2' then
    raise exception 's2329 pre-flight: public.svc_fee_schedule_apply_verified_v1 is not the live definition this change reads'; end if;
  perform set_config('s2329.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'cycle.fee_change_max_percent', 'Update cycle: largest fee change', 'A fee list''s changed amount replaces the live one only when it differs by no more than this share of the live amount. A larger change is held for a person.', 'number', '25'::jsonb, 1, 100, '%', 4001,
        'CF-247 s2329 Cycle-UpdateAllFields, fee lists (COORD-S1 release 522 section 3)', 'Governance', 'security.fee_list_replace_changed_v1 (s2329)', now())
on conflict (toolset_key, key) do nothing;

create function security.fee_list_replace_changed_v1(p_schedule text, p_cricos text, p_year integer, p_url text, p_evidence uuid, p_basis text, p_bound jsonb)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2329: the changed amounts of a newer copy of a registered fee list, from the proved rows of the verified apply; one course at a time, all or nothing for the course
declare
  v_max numeric := security.pipeline_num_v1('cycle.fee_change_max_percent', 25); a pipeline.evidence_artifacts; r record; f catalogue.course_fees; k catalogue.course_fees; v_n integer; v_out jsonb; v_native jsonb; v_event bigint;
  v_rows jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb; v_receipts jsonb := '[]'::jsonb; v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into a from pipeline.evidence_artifacts e where e.id = p_evidence;
  if a.id is null or a.source_url is distinct from p_url then raise exception 'INVALID_INPUT: the copy is not one of this list''s address' using errcode = '22023'; end if;
  for r in
    -- every proved row of the course is counted first; only then is the course compared with its live fee. A row equal to the live amount must not hide a second amount of the same course
    select g.* from (select (b.x->>'course_id')::uuid course_id, (array_agg(b.x order by b.x::text))[1] x, min((b.x->>'printed_amount')::numeric) amount, count(distinct (b.x->>'printed_amount')::numeric) amounts
                       from jsonb_array_elements(coalesce(p_bound, '[]'::jsonb)) b(x) group by 1) g
     where exists (select 1 from catalogue.course_fees z join pipeline.evidence_artifacts o on o.id = z.evidence_id
                    where z.course_id = g.course_id and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.audience = 'international' and z.fee_year = p_year
                      and (g.amounts > 1 or z.amount is distinct from g.amount) and o.source_url = p_url and o.id <> a.id and o.captured_at < a.captured_at)
     order by 1
  loop
    if r.amounts > 1 then v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'LISTED_WITH_TWO_AMOUNTS'); continue; end if;
    select count(*) into v_n from catalogue.course_fees z where z.course_id = r.course_id and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.audience = 'international' and z.fee_year = p_year;
    if v_n > 1 then v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'MORE_THAN_ONE_LIVE_FEE'); continue; end if;
    select z.* into f from catalogue.course_fees z where z.course_id = r.course_id and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.audience = 'international' and z.fee_year = p_year for update;
    if f.currency_code <> 'AUD' or security.fee_basis_family_v1(f.basis) is distinct from security.fee_basis_family_v1(p_basis) then v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'ANOTHER_BASIS_OR_CURRENCY'); continue; end if;
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = r.course_id and l.field = 'all') then v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'MANUAL_LOCK'); continue; end if;
    if v_governed and not coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb ? security.mdg_fence_key_v1(r.course_id, 'fees'), false) then v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'HELD:FENCED'); continue; end if;
    if abs(r.amount - f.amount) * 100 > v_max * f.amount then
      v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', 'CHANGE_TOO_LARGE', 'live', f.amount, 'listed', r.amount); continue; end if;
    begin
      -- the old row keeps its amount and copy; its key is freed, so the list writer makes a row of its own
      update catalogue.course_fees z set status = 'superseded', source_fee_key = z.source_fee_key || ':was:' || z.id::text, updated_at = now(),
             notes = coalesce(z.notes, '') || ' | replaced by a newer copy of the same list (s2329)' where z.id = f.id;
      v_out := public.svc_fee_schedule_apply(p_cricos, p_year, a.storage_path, p_url, a.content_hash, p_schedule, jsonb_build_array(r.x));
      select z.* into k from catalogue.course_fees z where z.course_id = r.course_id and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.audience = 'international' and z.fee_year = p_year and z.amount = r.amount
         and z.evidence_id = (v_out->>'evidence_id')::uuid;
      if k.id is null or (select z.status from catalogue.course_fees z where z.id = f.id) <> 'superseded' then
        raise exception '%', coalesce(v_out #>> '{skipped_detail,0,reason}', 'NEW_FEE_NOT_WRITTEN') using errcode = 'P0001'; end if;
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('fees', 'fee_slot_replace', k.id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'update cycle (s2329)', 'method', 'slot_supersede', 'table', 'catalogue.course_fees', 'row_id', k.id, 'field', 'tuition',
                'write', 'replace', 'course_id', k.course_id, 'schedule', p_schedule,
                'slot', jsonb_build_object('audience', k.audience, 'fee_type', k.fee_type, 'fee_year', k.fee_year, 'campus_id', k.campus_id, 'basis', k.basis),
                'before', jsonb_build_array(jsonb_build_object('fee_id', f.id, 'amount', f.amount, 'currency_code', f.currency_code, 'basis', f.basis, 'source_id', f.source_id, 'source_fee_key', f.source_fee_key, 'evidence_id', f.evidence_id)),
                'after', jsonb_build_object('fee_id', k.id, 'amount', k.amount, 'currency_code', k.currency_code, 'basis', k.basis, 'source_id', k.source_id, 'source_fee_key', k.source_fee_key, 'evidence_id', k.evidence_id),
                'superseded_row_ids', jsonb_build_array(f.id), 'evidence', jsonb_build_object('id', k.evidence_id, 'quote', left(r.x->>'quote', 500)),  -- fixed: display width
                'reversible', true, 'reverse', jsonb_build_object('reactivate', jsonb_build_array(jsonb_build_object('fee_id', f.id, 'amount', f.amount, 'source_fee_key', f.source_fee_key, 'evidence_id', f.evidence_id)), 'restore', null),
                'decision', 'UPDATE-CYCLE-V743.md section 7 test 2: a changed amount in the same year replaces the old one, two receipts'))
      returning id into v_event;
      v_rows := v_rows || jsonb_build_array(r.x); v_receipts := v_receipts || to_jsonb(v_event); v_native := v_out;
    exception when others then
      v_held := v_held || jsonb_build_object('course_id', r.course_id, 'why', left(sqlerrm, 200));  -- fixed: display width; this course is as it was
    end;
  end loop;
  return jsonb_build_object('rows', v_rows, 'native', v_native, 'replaced', jsonb_array_length(v_rows), 'old_out', v_receipts, 'held', v_held);
end $function$;
comment on function security.fee_list_replace_changed_v1(text, text, integer, text, uuid, text, jsonb) is 'CF-247 s2329: replaces the amounts that a newer copy of a registered fee list changed within the same year, course by course, the old value kept; called by the verified apply while cycle.update_on is 1; service only.';
revoke all on function security.fee_list_replace_changed_v1(text, text, integer, text, uuid, text, jsonb) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
values ('function', 'security.fee_list_replace_changed_v1', 'L4 admit', 'Update cycle', 'Replaces the amounts a newer copy of a fee list changed within the same year; off by cycle.update_on', 'active', '{}'::text[], 's2329', 'COORD-S1 release 522 section 3')
on conflict do nothing;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ($a$  v_basis text; v_refresh jsonb; v_refresh_problem text;$a$, $b$  v_changed jsonb;  -- CF-247 s2329
  v_basis text; v_refresh jsonb; v_refresh_problem text;$b$),
    ($a$  if eligible is null then return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','evidence_refresh',v_refresh); end if;$a$,
     $b$  -- CF-247 s2329 Cycle-UpdateAllFields: with the update cycle on, an amount this newer copy changed within the same year replaces the live one, course by course
  if security.pipeline_num_v1('cycle.update_on', 0) >= 1 and v_refresh_problem is null and v_scope is null then
    v_changed := security.fee_list_replace_changed_v1(p_schedule, p_provider_cricos, p_fee_year, reg.url, retained.id, v_basis, v_bound);
  end if;
  if eligible is null and coalesce((v_changed->>'replaced')::integer, 0) = 0 then
    return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','evidence_refresh',v_refresh)
      || case when v_changed is not null then jsonb_build_object('changed_amounts', v_changed - 'rows' - 'native') else '{}'::jsonb end;
  end if;$b$),
    ($a$  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);$a$,
     $b$  if eligible is not null then native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible); end if;
  if coalesce((v_changed->>'replaced')::integer, 0) > 0 then  -- CF-247 s2329: the replaced fees take the same write receipt as every other
    native_result := coalesce(native_result, v_changed->'native'); eligible := coalesce(eligible, '[]'::jsonb) || (v_changed->'rows');
  end if;$b$),
    ($a$    'evidence_refresh',v_refresh)  -- CF-247 s2169$a$, $b$    'evidence_refresh',v_refresh)  -- CF-247 s2169
    || case when v_changed is not null then jsonb_build_object('changed_amounts', v_changed - 'rows' - 'native') else '{}'::jsonb end  -- CF-247 s2329$b$)) v(a, b) loop
    d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2329: a place in the verified apply is not found exactly once: %', left(r.a, 80); end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

do $post$
begin
  if has_function_privilege('anon', 'security.fee_list_replace_changed_v1(text,text,integer,text,uuid,text,jsonb)', 'execute') or has_function_privilege('authenticated', 'security.fee_list_replace_changed_v1(text,text,integer,text,uuid,text,jsonb)', 'execute') then
    raise exception 's2329 read-back: the function is open to a caller without the service role'; end if;
  if security.pipeline_num_v1('cycle.update_on', 0) <> 0 then raise exception 's2329 read-back: the update cycle is not off'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2329.cron') then raise exception 's2329 read-back: the active jobs changed'; end if;
end $post$;
