-- Guards: CF-247 s2410 CycleDaily-SignedStarter (DELIVERY-CONTRACT.md section 5, engine test 3). Run after its own migration, then rolled back. Universities and the account are picked at run time. No site is asked: a run is only recorded, and its reading is asked inside the rolled-back transaction.
--   (A) empty, unknown, and a user without the role: nothing starts, no due line is stored, one fault by its own words, once;
--   (B) with an account of the role: two universities of two countries each get their run as that account;
--   (C) a unit of that run is not refused for its signature: its fees and starts are asked; the same unit without an account is refused, as on 2 January 2027.
-- Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_ids uuid[]; v_cc text[]; v_ok uuid; v_low uuid; r jsonb; v_case text; v_n integer; v_unit uuid; v_course uuid;
begin
  select array_agg(z.id), array_agg(z.cc) into v_ids, v_cc from (select distinct on (k.iso_alpha2) p.id, k.iso_alpha2 cc from catalogue.providers p join ref.countries k on k.id = p.country_id and k.iso_alpha2 in ('AU', 'NZ', 'CA')
     where p.lifecycle_status = 'active' and not exists (select 1 from pipeline.cycle_look_runs q where q.provider_id = p.id)
       and exists (select 1 from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = p.id and f.status = 'active' and f.evidence_id is not null) order by k.iso_alpha2, md5(p.id::text) limit 2) z;
  select ur.user_id into v_ok from security.user_roles ur join security.roles q on q.code = ur.role_code where q.status = 'active' and coalesce(q.access_rank, q.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  select u.id into v_low from auth.users u where not exists (select 1 from security.user_roles ur join security.roles q on q.code = ur.role_code where ur.user_id = u.id and coalesce(q.access_rank, q.rank) >= 4) limit 1;
  if cardinality(v_ids) < 2 or v_ok is null then raise exception 'setup: % universities, account %', cardinality(v_ids), v_ok is not null; end if;
  update pipeline.platform_toolset_settings s set value = case s.key when 'cycle.daily_on' then '1' when 'cycle.update_on' then '1' when 'cycle.daily_hour' then '0' else to_jsonb(v_ids) end
   where s.toolset_key = 'pipeline' and s.key in ('cycle.daily_on', 'cycle.update_on', 'cycle.daily_hour', 'cycle.daily_universities');  -- test only: rolled back

  foreach v_case in array array['', 'no-such-id', coalesce(v_low::text, gen_random_uuid()::text)] loop
    update pipeline.platform_toolset_settings set value = to_jsonb(v_case) where toolset_key = 'pipeline' and key = 'cycle.daily_actor';
    r := security.cycle_daily_tick_v1(); r := security.cycle_daily_tick_v1();
    if exists (select 1 from pipeline.cycle_look_runs q where q.provider_id = any (v_ids)) or exists (select 1 from pipeline.cycle_due_lines q where q.provider_id = any (v_ids)) then raise exception '(A) % started: %', v_case, r; end if;
  end loop;
  select count(*) into v_n from pipeline.admin_control_events e where e.action = 'cycle_daily_fault' and e.target = any (v_ids::text[]) and e.detail->>'why' like 'NO_SIGNED_STARTER%';
  if v_n <> 2 then raise exception '(A) % faults of 2', v_n; end if;

  update pipeline.platform_toolset_settings set value = to_jsonb(v_ok::text) where toolset_key = 'pipeline' and key = 'cycle.daily_actor';
  r := security.cycle_daily_tick_v1();
  if (select count(*) from pipeline.cycle_look_runs q where q.provider_id = any (v_ids) and q.actor = v_ok) <> 2 then raise exception '(B) %', r; end if;

  select c.id into v_course from catalogue.courses c join catalogue.course_fees f on f.course_id = c.id and f.status = 'active' where c.provider_id = v_ids[1] and c.lifecycle_status = 'active' limit 1;
  insert into pipeline.admit_now_units (provider_id, fields, course_ids, lane, state, courses, actor) values (v_ids[1], array['fees', 'intakes'], array[v_course], 'cycle', 'running', 1, null) returning id into v_unit;
  r := security.admit_now_read_v1(v_unit);
  if r #>> '{detail,read_refused}' not like 'Signed Pipeline Operator%' then raise exception '(C) without an account: %', r; end if;
  update pipeline.admit_now_units set actor = v_ok where id = v_unit;
  r := security.admit_now_read_v1(v_unit);
  if r->>'state' <> 'waiting' or r #>> '{detail,read_request}' is null then raise exception '(C) with the account: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2410 (%): without an account nothing starts and 2 faults are named; with it 2 runs carry it, and the reading of fees and starts is asked', array_to_string(v_cc, ',');
end $t$;
