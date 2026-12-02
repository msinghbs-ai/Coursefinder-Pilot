-- CF-247 s1548 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Track W, F4). The university adapter's fee year comes from the page row.
-- Replaces: security.adapter_overwrite_v1 (in-place edit of the fee branch, live md5 c75041207df4f84f5f4eef9adcfa00a0).
-- Retires: the adapter fee year fallback to adapter configuration (security.adapter_fee_year_setting) and to the run date, in this writer.
--
-- Found (UTS and Swinburne pilot, 2 Dec 2026 23:58; rolled-back probe 3 Dec 02:52): the adapter fee branch took the year from the page row, else the
-- adapter configuration, else the run date, and replaced a held value of the same year with a different amount. It wrote older amounts labelled
-- 2027 for Swinburne 092703G, 098002K and 111769E over correct AI values. It wrote 314 fee changes in the last 7 days.
-- Fix:
--   1. The year is the page row's own year only. A row with no year is not written.
--   2. A held value for the same year with a different amount is never replaced: a person re-check item is raised instead
--      (security.fee_admitted_recheck_v2, s1547), at most fees.adapter_recheck_per_run (20) a run. A new year with no held value is written as before.
-- Every other gate (identity, admit fields, exclusions, manual locks) is unchanged. Locks, G3 75/48 and the cron row count are checked.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1548_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from catalogue.course_fees) fee_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1548 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.adapter_overwrite_v1(integer)'::regprocedure)) <> 'c75041207df4f84f5f4eef9adcfa00a0' then
    raise exception 's1548 pre-check: adapter_overwrite_v1 is not the expected live definition';
  end if;
  if to_regprocedure('security.fee_admitted_recheck_v2(uuid,text,text)') is null then raise exception 's1548 pre-check: fee_admitted_recheck_v2 (s1547) is not live'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'fees.adapter_recheck_per_run', 'Adapter fees: re-check items raised a run',
   'When the university adapter reads a different amount for a year that already holds a value, a person re-check item is raised instead of replacing it, up to this many a run.',
   'number', to_jsonb(20), 0, 200, 'items', 3440, 'Job sizes', 'security.adapter_overwrite_v1 (s1548)', 'CF-247 s1548 (overnight Track W F4)')
on conflict do nothing;

create function pg_temp.s1548_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1548: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

do $ed$
declare d text := pg_get_functiondef('security.adapter_overwrite_v1(integer)'::regprocedure);
begin
  execute pg_temp.s1548_edit(d, array[
$o1$v_mode_n int := 0;$o1$,
$o2$v_fy := coalesce(nullif(r.c->'fee'->>'fee_year', '')::int, security.adapter_fee_year_setting(r.rd), extract(year from now() at time zone 'Australia/Melbourne')::int);$o2$,
$o3$if r.c->>'fee_by' = 'adapter' and v_fee is not null and v_cur is not null and$o3$,
$o4$'fees')) then
      v_payload := v_payload || jsonb_build_object('fee_amount', v_fee$o4$,
$o5$':annual');
    end if;
    -- 5 Oct (Platform Admin 11:48)$o5$],
  array[
$n1$v_mode_n int := 0; v_rk int := 0;$n1$,
$n2$v_fy := nullif(r.c->'fee'->>'fee_year', '')::int;  -- s1548 (F4): the page row's own year only, never adapter configuration or the run date$n2$,
$n3$if r.c->>'fee_by' = 'adapter' and v_fee is not null and v_cur is not null and v_fy is not null and$n3$,
$n4$'fees')) then
      -- s1548 (F4): a held value for the same year with a different amount is never replaced; a person re-checks it (capped a run)
      if exists (select 1 from catalogue.course_fees f where f.course_id = r.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                    and f.audience = 'international' and f.fee_year = v_fy) then
        if v_rk < security.pipeline_num_v1('fees.adapter_recheck_per_run', 20)::int then
          perform security.fee_admitted_recheck_v2(f.id,
                    'The university adapter read ' || v_fee::text || ' for ' || v_fy::text || ' on the course page, but the held value for that year differs (s1548, F4). Confirm the amount on the course page.',
                    'adapter-overwrite (s1548)')
             from catalogue.course_fees f
            where f.course_id = r.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = v_fy
            order by f.updated_at desc nulls last limit 1;
          v_rk := v_rk + 1;
        end if;
      else
      v_payload := v_payload || jsonb_build_object('fee_amount', v_fee$n4$,
$n5$':annual');
      end if;
    end if;
    -- 5 Oct (Platform Admin 11:48)$n5$]);
end $ed$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); d text := pg_get_functiondef('security.adapter_overwrite_v1(integer)'::regprocedure);
begin
  select * into b from s1548_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1548 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1548 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1548 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_fees) <> b.fee_rows then raise exception 's1548 post-check: a canonical fee row changed'; end if;
  if position('security.adapter_fee_year_setting(r.rd)' in d) > 0 or position('s1548 (F4)' in d) = 0 or position('uni_adapter_excluded(r.course_id, ''fee'')' in d) = 0 then
    raise exception 's1548 post-check: the adapter fee branch was not edited as intended';
  end if;
end $post$;
