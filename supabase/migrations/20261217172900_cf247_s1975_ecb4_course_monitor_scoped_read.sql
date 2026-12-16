-- CF-247 s1975 Engine-ContainerExecutionBoundary ECB-4 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 item 5): the course-page monitor's
-- receipt reads one link's scope, not every link's.
-- public.svc_d74_course_monitor_record_v1 (the receipt the monitor writes for each page it checked) found its link by reading every monitored link through
-- security.d74_course_monitor_scopes_v1() and keeping one (a SECURITY DEFINER function is never folded into its caller, so the filter cannot reach the tables).
-- Measured live before this change: about 590 ms and 91,000 buffers for each receipt; about 3,400 receipts a day.
-- 1. security.d74_course_monitor_scope_v1(p_link): the same scope for one link. It is made from the live text of security.d74_course_monitor_scopes_v1()
--    (guarded on its md5), with the link as its only argument and condition, so the two can never say different things about a link and no catalogue value
--    is written here.
-- 2. The receipt reads that function. Nothing else in it changes: the lease, the held and changed outcomes, the stored capture, the evidence row.
-- security.d74_course_monitor_scopes_v1() itself is unchanged; the tick and the recheck still read the whole set.
-- G1: no job. G2: no operational value. G3: no consumer object (the receipt is a service route of the monitor).
-- Replaces: the whole-set read in public.svc_d74_course_monitor_record_v1
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the replaced function

do $m$
declare
  v_def text := pg_get_functiondef('security.d74_course_monitor_scopes_v1()'::regprocedure);
  v_rec text := pg_get_functiondef('public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text)'::regprocedure);
  v_new text;
begin
  if md5(v_def) <> 'f1d5e8df1960d635a3e94fc098bcbb14' then raise exception 's1975: security.d74_course_monitor_scopes_v1 is not the reviewed body (md5 %)', md5(v_def); end if;
  if md5(v_rec) <> 'ce8892ad849dcd82d967ead75f4e047c' then raise exception 's1975: public.svc_d74_course_monitor_record_v1 is not the reviewed body (md5 %)', md5(v_rec); end if;
  -- 1. the one-link scope: the same text, named for one link, with the link as its last condition
  v_new := replace(v_def, 'security.d74_course_monitor_scopes_v1()', 'security.d74_course_monitor_scope_v1(p_link uuid)');
  if v_new !~ E'\\$function\\$\\n$' or position('where l.status=' in v_new) = 0 then raise exception 's1975: the scope body has an unexpected shape'; end if;
  v_new := regexp_replace(v_new, E'\\n\\$function\\$\\n$', E'\n  and l.id = p_link  -- s1975: one link\n$function$\n');
  execute v_new;
  -- 2. the receipt reads one link's scope
  if (length(v_rec) - length(replace(v_rec, 'from security.d74_course_monitor_scopes_v1() s', ''))) / length('from security.d74_course_monitor_scopes_v1() s') <> 1 then
    raise exception 's1975: the receipt does not read the scope exactly once';
  end if;
  execute replace(v_rec, 'from security.d74_course_monitor_scopes_v1() s', 'from security.d74_course_monitor_scope_v1(p_link) s  /* s1975: one link */');
end $m$;
revoke all on function security.d74_course_monitor_scope_v1(uuid) from public, anon, authenticated;
comment on function security.d74_course_monitor_scope_v1(uuid) is 'CF-247 s1975 ECB-4: the course-page monitor scope of one link (the row security.d74_course_monitor_scopes_v1() gives for it, or none). Made from that function''s text, so the two agree.';

do $rb$
declare l uuid; n_all int; n_one int;
begin
  if pg_get_functiondef('public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text)'::regprocedure) !~ 'security\.d74_course_monitor_scope_v1\(p_link\)' then raise exception 's1975 read-back: the receipt does not read the one-link scope'; end if;
  if pg_get_functiondef('public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text)'::regprocedure) ~ 'd74_course_monitor_scopes_v1' then raise exception 's1975 read-back: the receipt still reads the whole set'; end if;
  -- the two agree, for a sample of monitored links in and out of scope
  for l in select w.link_id from pipeline.d74_course_monitors w order by w.checked_at desc nulls last limit 50 loop
    select count(*) into n_all from (select * from security.d74_course_monitor_scopes_v1() s where s.link_id = l except select * from security.d74_course_monitor_scope_v1(l)) x;
    select count(*) into n_one from (select * from security.d74_course_monitor_scope_v1(l) except select * from security.d74_course_monitor_scopes_v1() s where s.link_id = l) x;
    if n_all + n_one > 0 then raise exception 's1975 read-back: the one-link scope differs for link %', l; end if;
  end loop;
end $rb$;
