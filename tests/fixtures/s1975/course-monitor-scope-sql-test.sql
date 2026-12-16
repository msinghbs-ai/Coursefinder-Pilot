-- s1975 fixture: the receipt gives the same answers with the one-link scope
do $t$
declare l record; t uuid := gen_random_uuid(); r jsonb; o uuid;
begin
  select * into l from security.d74_course_monitor_scopes_v1() limit 1;
  if l.link_id is null then raise exception 'no link in scope'; end if;
  if (select count(*) from security.d74_course_monitor_scope_v1(l.link_id)) <> 1 then raise exception 'scope of an in-scope link is not one row'; end if;
  insert into pipeline.d74_course_monitors(link_id, source_url, ticket, lease_until) values (l.link_id, l.source_url, t, now() + interval '5 minutes');
  r := public.svc_d74_course_monitor_record_v1(l.link_id, t, 'held', 'TEST');
  if r->>'status' is distinct from 'held' then raise exception 'held: %', r; end if;
  update pipeline.d74_course_monitors set ticket = t, lease_until = now() + interval '5 minutes' where link_id = l.link_id;
  r := public.svc_d74_course_monitor_record_v1(l.link_id, t, 'read', null, repeat('a', 64));
  if r->>'status' is distinct from 'baseline' then raise exception 'baseline: %', r; end if;
  -- a link whose recorded address no longer matches its scope
  update pipeline.d74_course_monitors set ticket = t, lease_until = now() + interval '5 minutes', source_url = source_url || '#moved' where link_id = l.link_id;
  r := public.svc_d74_course_monitor_record_v1(l.link_id, t, 'read', null, repeat('b', 64));
  if r->>'reason' is distinct from 'LINK_SCOPE_CHANGED' then raise exception 'scope changed: %', r; end if;
  -- a link not in scope gives no row
  o := gen_random_uuid();
  if exists (select from security.d74_course_monitor_scope_v1(o)) then raise exception 'an unknown link has a scope'; end if;
  raise notice 's1975 fixture: 5/5';
end $t$;
