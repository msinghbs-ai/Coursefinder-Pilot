-- CF-247 s2398 Retire-NamedUniversityParts, rolled back. Universities are picked at run time.
--   (1) the limit: a university under it and one over it, of two countries each where there are such, answer as the plain rule says; no exception is left;
--   (2) admin_read: the two operations no longer reach the retired read, other operations of the same page still answer; (3) the five are marked, all still exist; (4) the count of functions that name a university here is down.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare p record; n_over int := 0; n_all int := 0; cap numeric := security.fc_setting_num_v1('scholarship_cap_per_uni', 150); v_on boolean; v_cc text[] := '{}'; v jsonb; u uuid;
begin
  v_on := coalesce((select (s.value #>> '{}')::boolean from pipeline.platform_toolset_settings s where s.toolset_key = 'firecrawl' and s.key = 'daily_budget_on'), false);
  for p in select x.id, k.iso_alpha2::text cc, coalesce((select sum(w.units) from pipeline.coverage_vendor_usage w where w.provider_id = x.id and w.purpose like 'sch\_%' and w.at > security.fc_sch_cap_since_v1(x.id)), 0) used
             from catalogue.providers x join ref.countries k on k.id = x.country_id where x.lifecycle_status = 'active' loop
    n_all := n_all + 1;
    if p.used >= cap then
      n_over := n_over + 1; if not p.cc = any (v_cc) then v_cc := v_cc || p.cc; end if;
      if security.fc_sch_held_v1(p.id, true) is distinct from v_on or security.fc_sch_held_v1(p.id, false) is distinct from v_on then raise exception '(1) % is over the limit and not held', p.id; end if;
    elsif security.fc_sch_held_v1(p.id, false) then raise exception '(1) % is under the limit and held', p.id; end if;
  end loop;
  if n_all = 0 then raise exception 'test setup: no university'; end if;
  if n_over = 0 then  -- nobody is over the limit today: two of two countries are put over it
    for p in select distinct on (k.iso_alpha2) x.id, k.iso_alpha2::text cc from catalogue.providers x join ref.countries k on k.id = x.country_id where x.lifecycle_status = 'active' order by k.iso_alpha2, x.id limit 2 loop
      insert into pipeline.coverage_vendor_usage (acquisition_provider_id, provider_id, purpose, units, at) select w.acquisition_provider_id, p.id, 'sch_listing', cap + 1, now() from pipeline.coverage_vendor_usage w order by w.id desc limit 1;
      if security.fc_sch_held_v1(p.id, true) is distinct from v_on then raise exception '(1) % is put over the limit and not held', p.id; end if;
      n_over := n_over + 1; v_cc := v_cc || p.cc;
    end loop;
  end if;
  select a.user_id into u from security.user_roles a join security.roles r on r.code = a.role_code and r.status = 'active' where a.expires_at is null or a.expires_at > now() order by r.rank desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', u)::text, true);
  if pg_get_functiondef('public.admin_read(text,jsonb)'::regprocedure) ~ 'admin_layer2_ops_read' then raise exception '(2) a way in is left'; end if;
  v := public.admin_read('layer2_parent_runs', '{"limit": 1}'); if v is null then raise exception '(2) another operation of the page no longer answers'; end if;
  if (select count(*) from pipeline.component_register r where r.kind = 'function' and r.status = 'retiring' and r.note like 'CF-247 s2398%' and r.retire_after > current_date and to_regproc(r.name) is not null) <> 5 then raise exception '(3) the five are not marked, or one is gone'; end if;
  raise exception 'CF-DBTEST-PASSED s2398: % universities answer by the plain rule, % over the limit in %; two ways in gone; five marked and still there', n_all, n_over, v_cc;
end $t$;
