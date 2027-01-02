-- CF-247 s2410 CycleDaily-SignedStarter (approved by name by the Platform Admin, PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 3; author lane S2-Build). Database only.
--   The daily start of the update cycle (s2366) began its run without a signed user. The reading of fees and start dates asks for one (Pipeline Operator or higher), so on 2 January 2027 both were refused for every course.
--   (1) cycle.daily_actor: the account the daily start signs as. Ships empty.
--   (2) security.cycle_daily_tick_v1 starts a run as that account. Empty, unknown, or below the rank the reading asks for: nothing is started and the fault is recorded once a day by its own words, so no due line is used up unread.
--   The rank rule of the reading itself is untouched.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Spend: none.
-- Replaces: security.cycle_daily_tick_v1, by exact replacements found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2410-cycle-daily-signed-starter-contract.spec.mjs; rolled-back database test supabase/tests/s2410_cycle_daily_signed_starter.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.cycle_daily_tick_v1()'::regprocedure)) <> 'baea74a2d15e456e8db0e4652c4cc10f' then raise exception 's2410 pre-flight: security.cycle_daily_tick_v1 is not the version this file stands on'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', 'cycle.daily_actor', 'Update cycle: the daily start signs as',
       'The id of the user account the daily start signs as. It needs the role Pipeline Operator or higher, because fees and start dates are read only for a signed user. Empty: the daily start begins nothing and says so.',
       'text', '""'::jsonb, null, null, 'account id', s.sort, 'CF-247 s2410 CycleDaily-SignedStarter: ships empty', s.section, 'security.cycle_daily_tick_v1', now()
  from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.daily_universities'
on conflict (toolset_key, key) do nothing;

do $edit$
declare r record; d text := pg_get_functiondef('security.cycle_daily_tick_v1()'::regprocedure);
begin
  for r in select * from (values
    (1, $a$v_out jsonb := '[]'::jsonb; v_why text;$a$, $b$v_out jsonb := '[]'::jsonb; v_why text; v_actor uuid; v_set text := btrim(coalesce(security.toolset_setting('pipeline', 'cycle.daily_actor') #>> '{}', ''));  -- CF-247 s2410$b$),
    (2, $a$then a := security.cycle_look_start_v1(x.id, null, null, null, c_reason);$a$, $b$then
        -- CF-247 s2410: the run is the signed account's own: the reading of fees and starts applies its rank rule to it; without one no line is used up
        v_actor := case when pg_input_is_valid(v_set, 'uuid') then v_set::uuid end;
        if not exists (select 1 from security.user_roles ur join security.roles q on q.code = ur.role_code where ur.user_id = v_actor and (ur.expires_at is null or ur.expires_at > now()) and q.status = 'active'
                        and coalesce(q.access_rank, q.rank) >= 4) then  -- fixed: role rule (Pipeline Operator and above), as public.admin_ondemand_run_v1 asks
          raise exception 'NO_SIGNED_STARTER: cycle.daily_actor names no account with the role Pipeline Operator or higher; nothing was started'; end if;
        a := security.cycle_look_start_v1(x.id, null, null, v_actor, c_reason);$b$)) v(n, a, b) order by n
  loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2410: place % is not found exactly once', r.n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $edit$;

do $post$
begin
  if has_function_privilege('anon', 'security.cycle_daily_tick_v1()', 'execute') or has_function_privilege('authenticated', 'security.cycle_daily_tick_v1()', 'execute') then raise exception 's2410 read-back: open to a signed-in caller'; end if;
  if (select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.daily_actor') is distinct from '""'::jsonb then raise exception 's2410 read-back: the setting'; end if;
end $post$;
