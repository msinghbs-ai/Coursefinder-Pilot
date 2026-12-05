-- CF-247 s1656 (S2-Build, 6 Dec 2026; COORD-20261206-189, -192; item 1 of COORD-170; C44, C77): each module qualifies on its own; fees compare by
--   basis; Coordination adds a university's own extra domain; a refused daily start retries.
--   (a) security.uni_adapter_mapping_qualify_v2 judges fees and intakes separately (modules_passed): fees pass on the existing bars with at least
--       one baseline fee read; intakes pass on the existing rule (or C75's subset rule) with at least one intake compared. A draft is saved
--       qualified when either passes, so a module that passed can be activated while the other failed (Adelaide v7 intakes 339 of 351 was held
--       because its fee periods failed).
--   (b) Basis-aware fee compare (C44, C77): with the course's full-time years from its registered duration (weeks ÷ 52, months ÷ 12, semesters ÷ 2,
--       years), a whole-course total and an annual rate agree when total = annual × years (within a dollar a year): fee_basis_agree; and for a
--       course shorter than one full-time year, the same amount labelled annual on one side and total on the other is not a period disagreement
--       (C77: the "annual" amount is the whole-course fee).
--   (c) security.mapping_module_activate_service_v1 refuses MODULE_NOT_PASSED for a module the qualification did not pass.
--   (d) New security.provider_extra_domain_service_v1(provider, domain, reason): Coordination's logged path for a university's own extra domain
--       (COORD-189), as public.admin_provider_extra_domain does for a signed-in Platform Admin: refused for a directory or third-party host
--       (security.third_party_host_v1), the domain approved, discovery set to run again, an admin_control_events row with actor 'coordination'.
--   (e) security.mdg_daily_cycle_due_v1: a daily start the platform refused (an ended row whose stop says START_REFUSED) does not count as the
--       day's run, so the next tick tries again (COORD-192).
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 87062d59…), security.mapping_module_activate_service_v1 (md5 220c2576…),
--   security.mdg_daily_cycle_due_v1 (md5 789bed67…), in place: exact replacements, each found once.
-- Retires: the all-modules-or-nothing qualification save; the basis-blind fee compare.
-- New function (d). No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like '87062d59%' then raise exception 's1656 pre-check: qualify_v2'; end if;
  if md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)) not like '220c2576%' then raise exception 's1656 pre-check: activate_service'; end if;
  if md5(pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure)) not like '789bed67%' then raise exception 's1656 pre-check: daily due'; end if;
end $pre$;

do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$v_tp text[]; v_tpn text[];$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: declare not found once'; end if;
  d := replace(d, o, $n$v_tp text[]; v_tpn text[]; v_fee_pass boolean; v_int_pass boolean;$n$);
  -- (b) the course's full-time years beside each page
  o := $o$ cp from x),  -- s1586: the fee period$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: f tail not found once'; end if;
  d := replace(d, o, $n$ cp,
                (select case lower(co.duration_unit) when 'weeks' then co.duration_value / 52 when 'months' then co.duration_value / 12
                          when 'semesters' then co.duration_value / 2 when 'years' then co.duration_value end
                   from pipeline.evidence_artifacts ea join catalogue.courses co on co.id = ea.entity_id where ea.id = x.evidence_id and co.duration_value > 0) fy  -- s1656 (C44, C77)
           from x),  -- s1586: the fee period$n$);
  o := $o$    'fee_agree', (select count(*) from f where pa is not null and ca is not null and pa = ca),
    'fee_disagree', (select count(*) from f where pa is not null and ca is not null and pa <> ca and coalesce(py, v_year) = v_year),
    'fee_period_disagree', (select count(*) from f where pa is not null and ca is not null and pa = ca and pb is not null and cp is not null and pb <> cp and coalesce(py, v_year) = v_year),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: fee counts not found once'; end if;
  d := replace(d, o, $n$    -- s1656 (C44): a whole-course total and an annual rate agree when total = annual x full-time years (within a dollar a year)
    'fee_agree', (select count(*) from f where pa is not null and ca is not null and (pa = ca
                    or (pb = 'total' and cp = 'year' and fy is not null and abs(pa - ca * fy) <= greatest(fy, 1))
                    or (pb = 'year' and cp = 'total' and fy is not null and abs(ca - pa * fy) <= greatest(fy, 1)))),
    'fee_basis_agree', (select count(*) from f where pa is not null and ca is not null and pa <> ca
                    and ((pb = 'total' and cp = 'year' and fy is not null and abs(pa - ca * fy) <= greatest(fy, 1))
                         or (pb = 'year' and cp = 'total' and fy is not null and abs(ca - pa * fy) <= greatest(fy, 1)))),
    'fee_disagree', (select count(*) from f where pa is not null and ca is not null and pa <> ca and coalesce(py, v_year) = v_year
                    and not ((pb = 'total' and cp = 'year' and fy is not null and abs(pa - ca * fy) <= greatest(fy, 1))
                             or (pb = 'year' and cp = 'total' and fy is not null and abs(ca - pa * fy) <= greatest(fy, 1)))),
    -- s1656 (C77): below one full-time year, the same amount labelled annual and total is the whole-course fee on both sides
    'fee_period_disagree', (select count(*) from f where pa is not null and ca is not null and pa = ca and pb is not null and cp is not null and pb <> cp and coalesce(py, v_year) = v_year
                    and not (fy is not null and fy < 1 and pb in ('year', 'total') and cp in ('year', 'total'))),$n$);
  -- (a) each module on its own
  o := $o$        and ((r->>'fee_mapping_read')::int > 0 or (r->>'intake_agree')::int > 0 or coalesce((r->'subset'->>'matched_rows')::int, 0) > 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: pass tail not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1656 (COORD-189): each module passes on its own; a draft is saved qualified when either passes, and the service activates only a module that passed
  v_fee_pass := (r->>'fee_disagree')::int + (r->>'fee_period_disagree')::int <= security.pipeline_num_v1('mapping.qualify_fee_disagree_max', 0)
        and (r->>'fee_pilot_read')::int > 0
        and (r->>'fee_agree')::numeric / greatest((r->>'fee_pilot_read')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_fee_coverage_min', 0.9);
  v_int_pass := case when p_baseline = 'admitted_subset' then
              coalesce((r->'subset'->>'admitted_rows')::int, 0) > 0
              and (r->'subset'->>'matched_rows')::numeric / greatest((r->'subset'->>'admitted_rows')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9)
              and not exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' not in ('ok', 'ok_calendar'))
            else (r->>'intake_compared')::int > 0
              and (r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1) >= security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9) end;
  v_pass := coalesce(v_fee_pass, false) or coalesce(v_int_pass, false);$n$);
  o := $o$'version_tested', p_version, 'passed', v_pass,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: result passed not found once'; end if;
  d := replace(d, o, $n$'version_tested', p_version, 'passed', v_pass,
         'modules_passed', to_jsonb(array_remove(array[case when v_fee_pass then 'fees' end, case when v_int_pass then 'intakes' end], null)),$n$);
  execute d;
end $q$;

do $a$
declare d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); o text;
begin
  o := $o$    when r is null then 'NO_QUALIFICATION_FIGURES'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: service figures check not found once'; end if;
  d := replace(d, o, o || $n$
    when r ? 'modules_passed' and not (r->'modules_passed' ? p_module) then 'MODULE_NOT_PASSED'  -- s1656: the qualification passed the other module only$n$);
  execute d;
end $a$;

do $u$
declare d text := pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure); o text;
begin
  o := $o$  v_today := exists (select 1 from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1656: due today not found once'; end if;
  d := replace(d, o, $n$  -- s1656 (COORD-192): a start the platform refused is not the day's run; the next tick tries again
  v_today := exists (select 1 from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle' and coalesce(y.report->>'stop', '') not like 'START_REFUSED%'$n$);
  execute d;
end $u$;

create or replace function security.provider_extra_domain_service_v1(p_provider uuid, p_domain text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_d text := lower(regexp_replace(regexp_replace(btrim(coalesce(p_domain, '')), '^https?://', '', 'i'), '/.*$', ''));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if v_d !~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' then raise exception 'INVALID_INPUT: not a host name' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider) then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;
  if security.third_party_host_v1('https://' || v_d) then
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('binding', 'extra_domain_service_refused', 'pipeline.provider_extra_domains',
            jsonb_build_object('actor', 'coordination', 'provider_id', p_provider, 'domain', v_d, 'reason', btrim(p_reason), 'refused', 'THIRD_PARTY_HOST'), null);
    return jsonb_build_object('ok', false, 'refused', 'THIRD_PARTY_HOST', 'domain', v_d, 'note', 'a directory or third-party site stays with the Platform Admin');
  end if;
  insert into pipeline.provider_extra_domains (provider_id, domain, reason, added_by) values (p_provider, v_d, 'coordination: ' || btrim(p_reason), null)
  on conflict (provider_id, domain) do update set state = 'approved', reason = excluded.reason, added_by = null, added_at = now();
  update pipeline.coverage_provider_discovery set status = 'pending', attempts = 0, next_due_at = now(), updated_at = now() where provider_id = p_provider;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('binding', 'extra_domain', 'pipeline.provider_extra_domains', jsonb_build_object('actor', 'coordination', 'provider_id', p_provider, 'domain', v_d, 'reason', btrim(p_reason)), null);
  return jsonb_build_object('ok', true, 'domain', v_d);
end $function$;
comment on function security.provider_extra_domain_service_v1(uuid, text, text) is
  'CF-247 s1656 (COORD-189): Coordination''s logged path to approve a university''s own extra domain; a directory or third-party host is refused';
revoke all on function security.provider_extra_domain_service_v1(uuid, text, text) from public, anon, authenticated;
grant execute on function security.provider_extra_domain_service_v1(uuid, text, text) to service_role;
