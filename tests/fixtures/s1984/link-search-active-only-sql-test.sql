-- Guards: CF-247 s1984 R8 (COORD-S1 17 Dec 2026 17:30, admin #3438; #2264 authority): the course link search picker never sends a retired,
-- inactive or suspended course; an active course of the same provider is still sent; the inactive row stays queued and untouched.
-- One rolled-back transaction after the migration, as the postgres role. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; ca uuid; ci uuid; cs uuid; r jsonb; d text := pg_get_functiondef('public.svc_course_link_search_next(integer)'::regprocedure);
begin
  select x.id into p from catalogue.providers x where not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = x.id)
     and (select count(*) from catalogue.courses c0 where c0.provider_id = x.id) >= 3 order by x.id limit 1;
  select x.id into ca from catalogue.courses x where x.provider_id = p order by x.id limit 1;
  select x.id into ci from catalogue.courses x where x.provider_id = p and x.id <> ca order by x.id limit 1;
  select x.id into cs from catalogue.courses x where x.provider_id = p and x.id not in (ca, ci) order by x.id limit 1;
  update catalogue.courses set lifecycle_status = 'active' where id = ca;
  update catalogue.courses set lifecycle_status = 'inactive' where id = ci;
  update catalogue.courses set lifecycle_status = 'suspended' where id = cs;
  update pipeline.course_link_search set state = 'done' where state = 'queued';
  insert into pipeline.course_link_search_settings (id, enabled, monthly_credit_cap) values (1, true, 1e9)
  on conflict (id) do update set enabled = true, monthly_credit_cap = 1e9;
  insert into pipeline.course_link_recipes (provider_id, search_domain, patterns, active) values (p, 'uni.invalid', '[]', true)
  on conflict (provider_id) do update set search_domain = excluded.search_domain, active = true;
  insert into pipeline.on_demand_requests (requested_via, reason, provider_ids, toolsets, expires_at, state)
  values ('claude_session', 's1984 fixture', array[p], '{firecrawl}', now() + interval '1 hour', 'open');
  insert into pipeline.course_link_search (course_id, provider_id, stage, state, attempts, queued_at, requested_at)
  select c, p, 'cricos', 'queued', 0, now(), now() from unnest(array[ca, ci, cs]) c
  on conflict (course_id) do update set state = 'queued', stage = 'cricos', attempts = 0, requested_at = now(), provider_id = excluded.provider_id;
  r := public.svc_course_link_search_next(10);
  if r @> jsonb_build_array(jsonb_build_object('course_id', ca)) then raise notice 'PASS 1 the active course is sent'; else raise notice 'FAIL 1 %', r; end if;
  if not (r @> jsonb_build_array(jsonb_build_object('course_id', ci))) then raise notice 'PASS 2 the inactive (retired) course is not sent'; else raise notice 'FAIL 2'; end if;
  if not (r @> jsonb_build_array(jsonb_build_object('course_id', cs))) then raise notice 'PASS 3 the suspended course is not sent'; else raise notice 'FAIL 3'; end if;
  if (select count(*) from pipeline.course_link_search where course_id in (ci, cs) and state = 'queued' and attempts = 0 and sent_at is null) = 2 then raise notice 'PASS 4 their rows stay queued, untouched'; else raise notice 'FAIL 4'; end if;
  update catalogue.courses set lifecycle_status = 'active' where id = ci;
  r := public.svc_course_link_search_next(10);
  if r @> jsonb_build_array(jsonb_build_object('course_id', ci)) then raise notice 'PASS 5 a reactivated course is picked again'; else raise notice 'FAIL 5 %', r; end if;
  if d ~ 'and c\.lifecycle_status = ''active''  -- s1984 R8: never' and d ~ 's\.course_id = any \(v_ids\) and c\.lifecycle_status = ''active''\s+-- s1984 R8: checked again at the claim\s+for update of s skip locked' then raise notice 'PASS 6 both the pick and the claim check the lifecycle'; else raise notice 'FAIL 6'; end if;
end $t$;
rollback;
