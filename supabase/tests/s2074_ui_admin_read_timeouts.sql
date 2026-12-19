-- CF-247 s2074 UI-AdminReadTimeouts, rolled back on the live (production-sized) Pilot: after the migration, each named admin read answers inside the
-- existing budget (the authenticated role's statement timeout, read live) as a signed-in Platform Admin, and returns the same page and total as the
-- definition of the read (newest first, captured_at desc nulls last, id). Fixtures are chosen from the live data (the country, university and source
-- with the most stored copies; a recent page address); no catalogue value is written here. Ends with CF-DBTEST-PASSED and the measured times.
do $t$
declare
  v_user uuid; v_budget_ms numeric; v_country text; v_provider uuid; v_source uuid; v_url text; v_url_n text;
  v_exp_ids uuid[]; v_exp_total bigint; v_got jsonb; v_ids uuid[]; t0 timestamptz; ms numeric; v_out text := ''; v_case text; v_args jsonb;
  v_courses_pid uuid; rr record;
begin
  -- (0) the change is in place
  if not exists (select 1 from pg_proc where oid = 'security.admin_evidence_page(jsonb)'::regprocedure and 'plan_cache_mode=force_custom_plan' = any (proconfig)) then
    raise exception '(0) admin_evidence_page is not planned per call'; end if;
  if pg_get_functiondef('public.admin_layer23(text,jsonb)'::regprocedure) !~ 'layer4_inbox_items_v2\(null, null, null, false\)' then
    raise exception '(0) the Universities page still builds the Layer 4 detail'; end if;
  -- the budget: the signed-in role's statement timeout, as set live
  select coalesce((select (regexp_match(c, '^statement_timeout=(\d+)(ms|s|min)?$'))[1]::numeric
                          * case (regexp_match(c, '^statement_timeout=(\d+)(ms|s|min)?$'))[2] when 'ms' then 1 when 'min' then 60000 else 1000 end
                     from pg_roles, unnest(rolconfig) c where rolname = 'authenticated' and c like 'statement_timeout=%'), 8000) into v_budget_ms;
  select ur.user_id into v_user from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) >= 6 and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  if v_user is null then raise exception 'fixture: no Platform Admin user'; end if;
  select co.iso_alpha2 into v_country from pipeline.evidence_artifacts e join pipeline.sources s on s.id = e.source_id
    join ref.countries co on co.id = s.country_id group by 1 order by count(*) desc limit 1;
  select el.provider_id into v_provider from pipeline.evidence_entity_links el where el.provider_id is not null group by 1 order by count(*) desc limit 1;
  select e.source_id into v_source from pipeline.evidence_artifacts e where e.source_id is not null group by 1 order by count(*) desc limit 1;
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.source_url ~* '^https?://\S+$' order by e.captured_at desc nulls last limit 1;
  v_url_n := lower(regexp_replace(regexp_replace(v_url, '#.*$', ''), '/+$', ''));

  for v_case in select unnest(array['country', 'country_page2', 'university', 'university_country', 'source', 'address']) loop
    v_args := jsonb_build_object('limit', 50, 'offset', case when v_case = 'country_page2' then 50 else 0 end, 'sort', 'captured', 'direction', 'desc')
      || case v_case when 'country' then jsonb_build_object('country', v_country) when 'country_page2' then jsonb_build_object('country', v_country)
                     when 'university' then jsonb_build_object('provider_id', v_provider)
                     when 'university_country' then jsonb_build_object('provider_id', v_provider, 'country', v_country)
                     when 'source' then jsonb_build_object('source_id', v_source)
                     else jsonb_build_object('query', v_url) end;
    -- expected, from the definition of the read
    with m as (
      select e.id, e.captured_at from pipeline.evidence_artifacts e left join pipeline.sources s on s.id = e.source_id left join ref.countries co on co.id = s.country_id
       where (not (v_args ? 'country') or co.iso_alpha2 = v_args->>'country')
         and (not (v_args ? 'source_id') or e.source_id = (v_args->>'source_id')::uuid)
         and (not (v_args ? 'provider_id') or exists (select 1 from pipeline.evidence_entity_links el where el.evidence_id = e.id and el.provider_id = (v_args->>'provider_id')::uuid))
         and (not (v_args ? 'query') or e.id in (select z.id from pipeline.evidence_artifacts z where lower(z.source_url) ~>=~ v_url_n and lower(z.source_url) ~<~ (v_url_n || chr(1114111))
                                                  order by z.captured_at desc nulls last, z.id limit 5000)))
    select count(*), (select array_agg(p.id order by p.captured_at desc nulls last, p.id) from (select * from m order by captured_at desc nulls last, id
                                                                                                limit 50 offset (v_args->>'offset')::int) p)
      into v_exp_total, v_exp_ids from m;
    -- the read, signed in
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    t0 := clock_timestamp();
    v_got := public.admin_read('evidence_page', v_args);
    ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
    execute 'reset role';
    select array_agg((i->>'id')::uuid order by o) into v_ids from jsonb_array_elements(v_got->'items') with ordinality x(i, o);
    if (v_got->>'total')::bigint is distinct from v_exp_total then raise exception '(1 %) total % expected %', v_case, v_got->>'total', v_exp_total; end if;
    if coalesce(v_ids, '{}') is distinct from coalesce(v_exp_ids, '{}') then raise exception '(1 %) the page differs from the definition', v_case; end if;
    if ms >= v_budget_ms then raise exception '(1 %) % ms is not inside the % ms budget', v_case, ms, v_budget_ms; end if;
    v_out := v_out || format('evidence %s %s ms (total %s); ', v_case, ms, v_exp_total);
  end loop;

  -- (2) the Universities page, first page and one university, with each row's Layer 4 count as before
  for v_case in select unnest(array['universities', 'one_university']) loop
    v_args := jsonb_build_object('kind', case when v_case = 'universities' then 'university' else 'any' end, 'offset', 0)
              || case when v_case = 'one_university' then jsonb_build_object('provider_id', v_provider) else '{}'::jsonb end;
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    t0 := clock_timestamp();
    v_got := public.admin_layer23('universities_page', v_args);
    ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
    execute 'reset role';
    if ms >= v_budget_ms then raise exception '(2 %) % ms is not inside the % ms budget', v_case, ms, v_budget_ms; end if;
    if jsonb_array_length(coalesce(v_got->'adapters', '[]')) = 0 then raise exception '(2 %) no rows', v_case; end if;
    v_out := v_out || format('%s %s ms (%s rows); ', v_case, ms, jsonb_array_length(v_got->'adapters'));
  end loop;
  -- the per-university Layer 4 counts equal the full items' counts (security.layer4_inbox_items_v1, the detail build used before)
  for rr in select l.provider_id, count(*) n from security.layer4_inbox_items_v1() l where l.provider_id is not null group by 1
           except select l.provider_id, count(*) from security.layer4_inbox_items_v2(null, null, null, false) l where l.provider_id is not null group by 1 loop
    raise exception '(2) Layer 4 count for a university differs (% items before)', rr.n;
  end loop;

  -- (3) the governed university console (Reader workbench basics) for the university with the most active courses: timed, unchanged
  select c.provider_id into v_courses_pid from catalogue.courses c where c.lifecycle_status = 'active' group by 1 order by count(*) desc limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  t0 := clock_timestamp();
  v_got := public.admin_adapter_builder_basics('basics', jsonb_build_object('provider_id', v_courses_pid));
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  execute 'reset role';
  if ms >= v_budget_ms then raise exception '(3) console % ms is not inside the % ms budget', ms, v_budget_ms; end if;
  v_out := v_out || format('console %s ms; ', ms);

  raise exception 'S2074-TIMINGS budget % ms: %', v_budget_ms, v_out;
  -- raise exception 'CF-DBTEST-PASSED'
end $t$;
