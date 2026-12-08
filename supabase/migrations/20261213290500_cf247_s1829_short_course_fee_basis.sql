-- CF-247 s1829 (S2-Dev-B, 8 Dec 2026; COORD-20261208-460, P0 correctness, found by SPRINT-D): wrong live fees on courses shorter than a year.
--   1. security.fee_annualise_v1 turned an ANNUAL (or first-year) fee on a course shorter than one year into a whole-course fee: the printed annual
--      amount was stored with basis 'total' (UQ 037400A, 26 weeks: $28,400 'total' where the course total is $14,200). Now the printed annual amount
--      keeps its annual basis whatever the course length. Nothing is multiplied or divided. Guarded edit.
--   2. security.d74_fee_proofs_v1 superseded on amount alone. Under fees.on_filled = supersede_if_differs a live tuition row of another basis (a course
--      total against an annual reading) is now FEE_BASIS_CONFLICT, held for a person, never a supersede. Guarded edit.
--   3. security.fee_short_course_basis_correct_v1(fee_ids, reason, apply): preview, then apply, for D74 rows written with basis 'total' from an
--      annual reading. A row that superseded an earlier live row: the earlier row is put back (active) and the wrong row retired (inactive). A new
--      wrong row is set unverified. Each row is logged with its reverse. At most fees.basis_correct_max rows a call (new setting). Nothing deleted.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: one setting (fees.*, not validator.*). G3: no consumer object (rows change, not shapes). Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','fees.basis_correct_max','Short-course fee correction: rows a call',
  'The most fee rows one call of the short-course basis correction may preview or change.',
  'number','50',1,500,'rows',3695,'Fees','security.fee_short_course_basis_correct_v1','s1829 COORD-20261208-460')
on conflict do nothing;

do $edit$
declare
  v_sig regprocedure := 'security.fee_annualise_v1(numeric,text,numeric,numeric)'::regprocedure;
  v_def text := pg_get_functiondef('security.fee_annualise_v1(numeric,text,numeric,numeric)'::regprocedure);
  v_anchor text := $a$      if p_course_years is not null and p_course_years < 1 then return jsonb_build_object('amount', p_amount, 'basis', 'total', 'rule', 'short_course_whole_fee'); end if;
$a$;
  v_new text := $a$      -- s1829 (COORD-20261208-460, P0): an annual or first-year amount keeps its annual basis on a course shorter than a year (never 'total')
$a$;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> 'a90fbd03d478f915600f299e26580ffb' then
    raise exception 's1829: security.fee_annualise_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1829: annualise anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('short_course_whole_fee' in pg_get_functiondef(v_sig)) > 0 then raise exception 's1829: annualise edit not applied'; end if;
end $edit$;

do $edit$
declare
  v_sig regprocedure := 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure;
  v_def text := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  v_anchor text := $a$      when band.reason<>'OK' then band.reason
$a$;
  v_new text := $a$      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0): a live tuition row of another basis (a course total) is a conflict for a person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and lower(coalesce(row.basis,'')) not in ('annual','year','per_year','indicative_annual','first_year')) then 'FEE_BASIS_CONFLICT'
$a$;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '50e19f51751667ca3c78dbbb274600a2' then
    raise exception 's1829: security.d74_fee_proofs_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1829: proofs anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('FEE_BASIS_CONFLICT' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1829: proofs edit not applied'; end if;
end $edit$;

create or replace function security.fee_short_course_basis_correct_v1(p_fee_ids uuid[], p_reason text, p_apply boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  f record; s record; v_old uuid[]; v_restored integer; v_kind text; v_why text;
  v_ok jsonb := '[]'::jsonb; v_refused jsonb := '[]'::jsonb; v_n integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;
  if cardinality(coalesce(p_fee_ids, '{}')) > security.pipeline_num_v1('fees.basis_correct_max', 50) then raise exception 'INVALID_INPUT: too many rows a call (fees.basis_correct_max)' using errcode = '22023'; end if;
  if p_apply then perform set_config('cf.manual_edit', 'on', true); end if;  -- the put-back restores a row that was live before the wrong supersede
  for f in select x.* from catalogue.course_fees x where x.id = any (p_fee_ids) order by x.id for update loop
    v_why := case when f.status <> 'active' then 'NOT_ACTIVE'
                  when f.basis is distinct from 'total' then 'BASIS_NOT_TOTAL'
                  when coalesce(f.source_fee_key, '') !~ ':d74:' then 'NOT_A_D74_ROW' end;
    if v_why is not null then v_refused := v_refused || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'reason', v_why)); continue; end if;
    select z.* into s from pipeline.field_supersessions z where z.new_row_id = f.id order by z.id desc limit 1;
    v_old := s.superseded_row_ids;
    v_kind := case when v_old is not null and cardinality(v_old) > 0 then 'put_back_previous' else 'set_unverified' end;
    v_n := v_n + 1;
    v_ok := v_ok || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'key', f.source_fee_key, 'amount', f.amount, 'action', v_kind,
                     'previous', (select jsonb_agg(jsonb_build_object('fee_id', o.id, 'amount', o.amount, 'basis', o.basis, 'status', o.status))
                                    from catalogue.course_fees o where o.id = any (coalesce(v_old, '{}')))));
    if p_apply then
      if v_kind = 'put_back_previous' then
        update catalogue.course_fees set status = 'inactive', updated_at = now(),
               notes = left(coalesce(notes, '') || ' | retired s1829: annual amount stored as total; previous row put back ' || to_char(now(), 'YYYY-MM-DD'), 1000)
         where id = f.id;
        update catalogue.course_fees set status = 'active', updated_at = now(),
               notes = left(coalesce(notes, '') || ' | put back s1829 (COORD-20261208-460) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
         where id = any (v_old) and status = 'superseded';
        get diagnostics v_restored = row_count;
        if v_restored = 0 then raise exception 's1829: the previous row of % could not be put back', f.id; end if;
      else
        update catalogue.course_fees set status = 'unverified', updated_at = now(),
               notes = left(coalesce(notes, '') || ' | held s1829: annual amount stored as total ' || to_char(now(), 'YYYY-MM-DD'), 1000)
         where id = f.id;
      end if;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('fees', 'fee_short_course_basis_correct', f.id::text,
              jsonb_build_object('table', 'catalogue.course_fees', 'row_id', f.id, 'course_id', f.course_id, 'action', v_kind,
                                 'before', jsonb_build_object('status', 'active', 'amount', f.amount, 'basis', f.basis), 'previous_rows', v_old,
                                 'reason', p_reason, 'decision', 'COORD-20261208-460 (P0)',
                                 'reverse', case when v_kind = 'put_back_previous'
                                                 then jsonb_build_object('wrong_row', jsonb_build_object('id', f.id, 'status', 'active'), 'previous_rows_status', 'superseded')
                                                 else jsonb_build_object('status', 'active') end,
                                 'by', 'S2-Dev-B s1829'), null);
    end if;
  end loop;
  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'eligible', v_n, 'refused', v_refused, 'rows', v_ok);
end $function$;
comment on function security.fee_short_course_basis_correct_v1(uuid[], text, boolean) is
  'CF-247 s1829 (COORD-20261208-460): preview or correct D74 fee rows that stored an annual amount as total: put back the superseded row, or hold a new one; logged with the reverse.';
revoke all on function security.fee_short_course_basis_correct_v1(uuid[], text, boolean) from public, anon, authenticated;
grant execute on function security.fee_short_course_basis_correct_v1(uuid[], text, boolean) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_short_course_basis_correct_v1', 'L4 admit', 'Admission', 'Corrects D74 rows that stored an annual fee as a course total', 'active', '{}'::text[], 's1829', 'COORD-20261208-460'),
  ('setting', 'fees.basis_correct_max', 'L4 admit', 'Admission', 'Rows a short-course correction call', 'active', '{}'::text[], 's1829', 'COORD-20261208-460')
on conflict do nothing;
