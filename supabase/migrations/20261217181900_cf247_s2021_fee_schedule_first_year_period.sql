-- CF-247 s2021: Engine-FeeScheduleFirstYearPeriod (Platform Admin approval by name under Rule 0, PC-V743-FEE-PERIOD-01, Admin #3581).
-- A registered fee list may state a first-year fee as printed. Generic capability only; every university wording is configuration.
--   * pipeline.fee_schedule_registrations.printed_period: a printed period the fee_period check cannot hold (first_year). It sits beside fee_period
--     because widening that check needs "alter table ... drop constraint", which the deploy refuses. security.fee_schedule_period_v1 gives the
--     effective period (printed_period, else fee_period) to every caller: the ETL's registration list, source registration, scoped inheritance,
--     the verified apply and the writer.
--   * security.fee_schedule_registration_period_set_v1: the audited setter (Platform Admin or the service). basis first_year and period first_year are
--     set together; one without the other is refused.
--   * Source registration and the verified apply accept basis first_year only with period first_year. An annual registration never authorises a
--     first_year one: scoped inheritance needs the same period family.
--   * The verified apply re-reads the effective fees.period_patterns for first_year and requires one to match the proved table heading (year
--     context); otherwise FIRST_YEAR_PERIOD_UNPROVED and nothing is written.
--   * The writer stores basis first_year with the printed amount (never annualised).
-- Annual, indicative annual, semester, session and trimester lists behave as before. Year, audience, currency header, table scope, identity, locks and
-- the one-fee-per-key rule are unchanged. No catalogue value, job, schedule or spend. The Website and Zoho fee summary contract is not touched.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 (8ec73f7c38eccd28bac025676487589b), public.svc_fee_schedule_apply (604d7b910af7d012edcf16eebd16639d),
--   security.fee_schedule_source_register_v1 (fd89a29b6f1c5ed45c3c0115c85e28d9), security.fee_schedule_scoped_inherit_v1 (c0f8572db28472b43e7abb0544147ec7),
--   public.svc_fee_schedule_registrations_v2 (032b0095947175efe6c4129f7d8e0ae5) (guarded edits)
-- Retires: nothing

alter table pipeline.fee_schedule_registrations add column if not exists printed_period text
  check (printed_period is null or printed_period = 'first_year');
comment on column pipeline.fee_schedule_registrations.printed_period is
  'CF-247 s2021: a printed fee period the fee_period check cannot hold (first_year); null: fee_period. Set with security.fee_schedule_registration_period_set_v1.';

create or replace function security.fee_schedule_period_v1(p_reg pipeline.fee_schedule_registrations)
returns text language sql stable set search_path = '' as $f$
  -- CF-247 s2021: a registration's effective printed period
  select coalesce(p_reg.printed_period, p_reg.fee_period)
$f$;
comment on function security.fee_schedule_period_v1(pipeline.fee_schedule_registrations) is 'CF-247 s2021: a fee list registration''s effective printed period (printed_period, else fee_period).';

create or replace function security.fee_schedule_registration_period_set_v1(p_schedule text, p_basis text, p_printed_period text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2021: set a registration's basis and printed period together (first_year needs both); audited with its reverse
declare v_before jsonb; v_after jsonb; v_p text := nullif(btrim(coalesce(p_printed_period, '')), '');
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if (coalesce(p_basis, '') = 'first_year') is distinct from (v_p is not distinct from 'first_year') then
    raise exception 'INVALID_INPUT: basis first_year and printed period first_year are set together' using errcode = '22023';
  end if;
  if coalesce(p_basis, '') not in ('annual', 'indicative_annual', 'first_year') then
    raise exception 'INVALID_INPUT: basis is annual, indicative_annual or first_year' using errcode = '22023';
  end if;
  select jsonb_build_object('basis', r.basis, 'printed_period', r.printed_period, 'fee_period', r.fee_period) into v_before
    from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule for update;
  if v_before is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations r set basis = p_basis, printed_period = v_p, updated_at = now(), reason = left(btrim(p_reason), 500)
   where r.schedule_key = p_schedule
  returning jsonb_build_object('basis', r.basis, 'printed_period', r.printed_period, 'fee_period', r.fee_period) into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_period', p_schedule,
          jsonb_build_object('before', v_before, 'after', v_after, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2021 Engine-FeeScheduleFirstYearPeriod',
                             'reverse', format('select security.fee_schedule_registration_period_set_v1(%L, %L, %L, <reason>)', p_schedule, v_before->>'basis', v_before->>'printed_period')),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', v_before, 'after', v_after);
end $f$;
revoke all on function security.fee_schedule_registration_period_set_v1(text, text, text, text) from public, anon, authenticated;
comment on function security.fee_schedule_registration_period_set_v1(text, text, text, text) is
  'CF-247 s2021: set a fee list registration''s basis and printed period together (first_year needs both); audited with its reverse.';

do $g$
declare d text; x text[]; r text[];
begin
  -- 1. the verified apply
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if md5(d) <> '8ec73f7c38eccd28bac025676487589b' then raise exception 's2021: svc_fee_schedule_apply_verified_v1 is not the expected body'; end if;
  r := array[
    ['and r.state=''active'' and not r.capture_only and r.basis in (''annual'',''indicative_annual'') for share;',
     'and r.state=''active'' and not r.capture_only' || chr(10) ||
     '    -- CF-247 s2021: an annual list as before; a first-year list only with basis and period both first_year' || chr(10) ||
     '    and ((r.basis in (''annual'',''indicative_annual'') and security.fee_schedule_period_v1(r) is distinct from ''first_year'')' || chr(10) ||
     '         or (r.basis = ''first_year'' and security.fee_schedule_period_v1(r) = ''first_year'')) for share;'],
    ['  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id',
     '  -- CF-247 s2021: a first-year list: the effective fees.period_patterns for first_year (read now) must match the proved table heading' || chr(10) ||
     '  if reg.basis = ''first_year'' and not exists (' || chr(10) ||
     '      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, ''fees'', ''period_patterns'', null)) = ''array''' || chr(10) ||
     '                                                 then security.reader_rule_v1(fee_source.provider_id, ''fees'', ''period_patterns'', null) else ''[]''::jsonb end) e' || chr(10) ||
     '       where btrim(split_part(e, ''='', 1)) = ''first_year'' and btrim(substr(e, strpos(e, ''='') + 1)) <> ''''' || chr(10) ||
     '         and p_year_context ~* btrim(substr(e, strpos(e, ''='') + 1))) then' || chr(10) ||
     '    return jsonb_build_object(''applied'',0,''reason'',''FIRST_YEAR_PERIOD_UNPROVED'');' || chr(10) ||
     '  end if;' || chr(10) ||
     '  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id']];
  foreach x slice 1 in array r loop
    if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then raise exception 's2021: verified apply anchor not found once: %', left(x[1], 60); end if;
    d := replace(d, x[1], x[2]);
  end loop;
  execute d;

  -- 2. the writer: the effective period, and the first-year note (the amount is the printed one)
  d := pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure);
  if md5(d) <> '604d7b910af7d012edcf16eebd16639d' then raise exception 's2021: svc_fee_schedule_apply is not the expected body'; end if;
  r := array[
    ['security.fee_basis_family_v1(coalesce(v_reg.fee_period,''year''))', 'security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(v_reg),''year''))'],
    ['else security.fee_basis_family_v1(v_reg.fee_period) end;', 'else security.fee_basis_family_v1(security.fee_schedule_period_v1(v_reg)) end;  -- CF-247 s2021'],
    ['else ''fee per ''||v_basis||'' as printed (not converted; PR-A A5)'' end,',
     'when v_basis=''first_year'' then ''first-year fee as printed (never annualised; CF-247 s2021)''' || chr(10) ||
     '          else ''fee per ''||v_basis||'' as printed (not converted; PR-A A5)'' end,']];
  foreach x slice 1 in array r loop
    if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then raise exception 's2021: writer anchor not found once: %', left(x[1], 60); end if;
    d := replace(d, x[1], x[2]);
  end loop;
  execute d;

  -- 3. source registration: the effective period everywhere; first_year only with basis first_year
  d := pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure);
  if md5(d) <> 'fd89a29b6f1c5ed45c3c0115c85e28d9' then raise exception 's2021: fee_schedule_source_register_v1 is not the expected body'; end if;
  if strpos(d, 'reg.fee_period') = 0 then raise exception 's2021: register anchor reg.fee_period missing'; end if;
  d := replace(d, 'reg.fee_period', 'security.fee_schedule_period_v1(reg)');
  x := array['or reg.basis not in (''annual'',''indicative_annual'') or',
             'or not ((reg.basis in (''annual'',''indicative_annual'') and security.fee_schedule_period_v1(reg) is distinct from ''first_year'')' || chr(10) ||
             '            or (reg.basis = ''first_year'' and security.fee_schedule_period_v1(reg) = ''first_year'')) /* CF-247 s2021 */ or'];
  if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then raise exception 's2021: register basis anchor not found once'; end if;
  execute replace(d, x[1], x[2]);

  -- 4. scoped inheritance: never across period families (an annual list does not authorise a first-year one)
  d := pg_get_functiondef('security.fee_schedule_scoped_inherit_v1(text,uuid,uuid,text,jsonb,jsonb)'::regprocedure);
  if md5(d) <> 'c0f8572db28472b43e7abb0544147ec7' then raise exception 's2021: fee_schedule_scoped_inherit_v1 is not the expected body'; end if;
  x := array['or parent.fee_year is distinct from reg.fee_year or parent.basis not in (''annual'', ''indicative_annual'') then return null; end if;',
             'or parent.fee_year is distinct from reg.fee_year or parent.basis not in (''annual'', ''indicative_annual'')' || chr(10) ||
             '     or security.fee_basis_family_v1(security.fee_schedule_period_v1(parent)) is distinct from security.fee_basis_family_v1(security.fee_schedule_period_v1(reg))  -- CF-247 s2021' || chr(10) ||
             '     then return null; end if;'];
  if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then raise exception 's2021: inherit anchor not found once'; end if;
  execute replace(d, x[1], x[2]);

  -- 5. the registration list the ETL reads: the effective period
  d := pg_get_functiondef('public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure);
  if md5(d) <> '032b0095947175efe6c4129f7d8e0ae5' then raise exception 's2021: svc_fee_schedule_registrations_v2 is not the expected body'; end if;
  x := array['''fee_period'', r.fee_period,', '''fee_period'', security.fee_schedule_period_v1(r),'];
  if (length(d) - length(replace(d, x[1], ''))) <> length(x[1]) then raise exception 's2021: registrations anchor not found once'; end if;
  execute replace(d, x[1], x[2]);
end $g$;

do $r$
begin
  if strpos(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure), 'FIRST_YEAR_PERIOD_UNPROVED') = 0
     or strpos(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure), 'security.fee_schedule_period_v1(v_reg)') = 0
     or strpos(pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure), 'reg.fee_period') > 0
     or strpos(pg_get_functiondef('public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure), 'security.fee_schedule_period_v1(r)') = 0
     or security.fee_basis_family_v1('first_year') is distinct from 'first_year' then
    raise exception 's2021 read-back failed';
  end if;
end $r$;
