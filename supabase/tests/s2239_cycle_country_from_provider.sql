-- Guards: CF-247 s2239 Workflow-CycleCountryFromProvider (COORD-S1 release 417 §1). Run after the migration, then rolled back.
-- Each cycle start below runs inside its own sub-block that ends by raising, so every start is undone before the next one: each call sees the
-- same live state. "Before" is the old behaviour, which took one fixed country when none was named; it is reproduced by naming that country
-- (taken from an Australian university's own row, not written here). "After" is the new behaviour: no country named.
--   (A) three Australian universities (Victoria University 0f5373c8, La Trobe 4f86e09a, Central Queensland f02d9d9b): before and after give the
--       same country, modules, source outcomes, page count and pages by field (md5 of the sorted lists);
--   (B) Auckland University of Technology (39301fa8): after gives the cycle its own country (not the fixed one) and a page list that is not empty;
--       before (the fixed country) is shown for comparison;
--   (C) a call naming an Australian university and Auckland University of Technology with no country is refused CYCLE_MIXED_COUNTRY;
--   (D) the function holds no country code; the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_build text := 'fields-v1@ab625ae58695';  -- the confirmed build the workflow runs read with (cycle 769fab76)
  v_au uuid[] := array['0f5373c8-d724-4303-9267-739530a5ce53', '4f86e09a-557c-4544-a0a3-3eb5dc8468a9', 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6']::uuid[];
  v_nz uuid := '39301fa8-bff2-4389-bbcd-32d8415fae04';
  v_fixed uuid; v_nzc uuid; p uuid; v_b jsonb; v_a jsonb; v_out jsonb := '{}'::jsonb; v_m jsonb;
  v_vmd5 text; v_bkey text; v_cron bigint;
begin
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;
  select country_id into v_fixed from catalogue.providers where id = v_au[1];
  select country_id into v_nzc from catalogue.providers where id = v_nz;
  if v_fixed is null or v_nzc is null or v_fixed = v_nzc then raise exception 's2239: fixture countries unusable'; end if;

  -- (A) and (B)
  foreach p in array v_au || v_nz loop
    for i in 1..2 loop
      begin
        v_a := security.mdg_cycle_start_v1(array[p], 's2239 rolled-back trial', v_build, case when i = 1 then v_fixed end);
        select jsonb_build_object('country', y.country_id, 'pages', v_a->'pages', 'modules', v_a->'modules', 'sources', v_a->'sources',
                                  'by_field', (select jsonb_object_agg(k, jsonb_build_object('n', jsonb_array_length(v),
                                                 'md5', md5((select string_agg(e #>> '{}', ',' order by e #>> '{}') from jsonb_array_elements(v) e)))))
                                                 from jsonb_each(coalesce(y.report->'pages_by_field', '{}'::jsonb)) f(k, v)))
          into v_m from pipeline.mdg_cycles y where y.id = (v_a->>'cycle')::uuid;
        raise exception using errcode = 'P0001', message = 'S2239-UNDO', detail = v_m::text;
      exception when others then
        declare v_msg text; v_det text;
        begin
          get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
          v_m := case when v_msg = 'S2239-UNDO' then v_det::jsonb else jsonb_build_object('refused', left(v_msg, 200)) end;
        end;
      end;
      if i = 1 then v_b := v_m; else v_a := v_m; end if;
    end loop;
    v_out := v_out || jsonb_build_object(left(p::text, 8), jsonb_build_object('before', jsonb_build_object('country', left(v_b->>'country', 8), 'pages', v_b->'pages', 'refused', v_b->'refused'),
                                                                               'after', jsonb_build_object('country', left(v_a->>'country', 8), 'pages', v_a->'pages', 'refused', v_a->'refused')));
    if p = any (v_au) then
      if v_a ? 'refused' or v_b ? 'refused' then raise exception 's2239 (A): % refused: % / %', p, v_b->'refused', v_a->'refused'; end if;
      if (v_a->>'country')::uuid is distinct from v_fixed then raise exception 's2239 (A): % took country %', p, v_a->>'country'; end if;
      if (v_a - 'country') is distinct from (v_b - 'country') then raise exception 's2239 (A): % differs: before % after %', p, left(v_b::text, 600), left(v_a::text, 600); end if;
    else
      if v_a ? 'refused' then raise exception 's2239 (B): refused: %', v_a->'refused'; end if;
      if (v_a->>'country')::uuid is distinct from v_nzc then raise exception 's2239 (B): took country % not its own', v_a->>'country'; end if;
      if coalesce((v_a->>'pages')::int, 0) < 1 then raise exception 's2239 (B): no pages after: % (before %)', v_a, v_b; end if;
    end if;
  end loop;

  -- (C)
  begin
    perform security.mdg_cycle_start_v1(array[v_au[1], v_nz], 's2239 rolled-back trial', v_build, null);
    raise exception 's2239 (C): a mixed call was not refused';
  exception when invalid_parameter_value then
    declare v_msg text;
    begin
      get stacked diagnostics v_msg = message_text;
      if v_msg not like '%CYCLE_MIXED_COUNTRY%' then raise exception 's2239 (C): refused for another reason: %', v_msg; end if;
      v_out := v_out || jsonb_build_object('mixed', 'CYCLE_MIXED_COUNTRY');
    end;
  end;

  -- (D)
  if (select prosrc from pg_proc where oid = 'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure) ~ 'iso_alpha2' then
    raise exception 's2239 (D): a country code is in the function'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2239 (D): the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2239 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2239 (D): the active jobs moved'; end if;

  raise exception 'CF-DBTEST-PASSED s2239 (A) to (D): %', v_out;
end $t$;
