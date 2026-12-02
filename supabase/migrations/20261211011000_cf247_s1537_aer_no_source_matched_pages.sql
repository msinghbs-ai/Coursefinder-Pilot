-- CF-247 s1537 (S1-Build, 2 Dec 2026 17:25 AEDT; follow-up found in the s1536 live check, AER gridlock v3 priority 4c).
-- After s1536 counted AER title identity as a match, the 17:12 AEDT reconcile moved 115 providers out of course_pages_unconfirmed: their
-- title-matched course pages pass AER title identity and have already been read, so nothing waits. security.aer_no_source_route_v1 had no
-- route for "course pages stored, matched and read, but no provider-wide entry-requirements page", so they fell to nothing_stored, whose
-- wording ("no matched course page") is untrue for them. The same was already true of providers whose pages are matched by a register or
-- adapter code. New route course_pages_read, between weak_page_only and nothing_stored; nothing_stored now means nothing matched is stored.
-- This matters for the separate spend decision on new page searches (priority 7): course_pages_read providers are not "nothing stored".
-- The open no_source findings still carrying the root cause's old "(needs D-A1)" wording get the current root-cause wording (no decision on
-- title matching is pending: AER title identity is live). Wording and classification only: nothing is read, admitted or withdrawn.
-- Also from the s1536 live check: security.aer_gridlock_report_v1 takes about 11 s (the AER title identity set alone takes about 4 s), over
-- the 8 s limit of a signed-in read, so public.admin_aer_gridlock_report_v1 would time out. The report is now built by lane aer-gridlock-report
-- (hourly, the existing coverage-lane dispatcher; no cron job) into pipeline.aer_gridlock_reports, and the admin read returns the latest one
-- with its AEDT snapshot time and age (the v3 rule: a snapshot time beside every figure).
-- Replaces: security.aer_no_source_route_v1 (route course_pages_read), public.admin_aer_gridlock_report_v1 (reads the stored snapshot).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the additive DDL

do $$
begin
  if md5(pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure)) <> '0f23fcba67f0b111b605e18965387b6d' then
    raise exception 's1537: security.aer_no_source_route_v1 differs from the definition this change edits (md5 %)', md5(pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure));
  end if;
end $$;

create or replace function pg_temp.s1537_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1537: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

do $$
declare d text := pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure);
begin
  execute pg_temp.s1537_edit(d, array[
$o1$coalesce(sum(b.n) filter (where not b.title_ok and not security.coverage_identity_allowed(b.provider_id, b.identity_basis, 'entry_requirements')), 0)::int n_unconfirmed$o1$,
$o2$coalesce(bid.n_unconfirmed, 0) unconfirmed, coalesce(sh.shared, false) shared,$o2$,
$o3$                    when b.score is not null then 'weak_page_only'
                    else 'nothing_stored' end route$o3$,
$o4$           when 'weak_page_only' then 'Only a general entry-requirements page is stored (score '$o4$,
$o5$           when 'weak_page_only' then 'Lower Find central pages: minimum score (not under 3), or a person confirms the page.'$o5$,
$o6$x.route in ('nothing_stored', 'course_pages_unconfirmed', 'source_page_host_shared', 'weak_page_only'),$o6$
  ], array[
$n1$coalesce(sum(b.n) filter (where not b.title_ok and not security.coverage_identity_allowed(b.provider_id, b.identity_basis, 'entry_requirements')), 0)::int n_unconfirmed,
                 coalesce(sum(b.n) filter (where b.title_ok or security.coverage_identity_allowed(b.provider_id, b.identity_basis, 'entry_requirements')), 0)::int n_matched  -- s1537$n1$,
$n2$coalesce(bid.n_unconfirmed, 0) unconfirmed, coalesce(bid.n_matched, 0) matched, coalesce(sh.shared, false) shared,$n2$,
$n3$                    when b.score is not null then 'weak_page_only'
                    when coalesce(bid.n_matched, 0) > 0 then 'course_pages_read'  -- s1537: matched course pages, nothing waiting, no provider page
                    else 'nothing_stored' end route$n3$,
$n4$           when 'course_pages_read' then x.matched || ' course pages are stored and matched to their course (by a code or AER title identity); their reads are done or wait in Layer 4, and no provider-wide entry-requirements page is stored.'
           when 'weak_page_only' then 'Only a general entry-requirements page is stored (score '$n4$,
$n5$           when 'course_pages_read' then 'Parked. Each course read is decided in Layer 4. A provider-wide entry-requirements page needs a new page search of the provider''s website (it uses Firecrawl credits, when the budget allows) or a person adds it.'
           when 'weak_page_only' then 'Lower Find central pages: minimum score (not under 3), or a person confirms the page.'$n5$,
$n6$x.route in ('nothing_stored', 'course_pages_unconfirmed', 'source_page_host_shared', 'weak_page_only', 'course_pages_read'),$n6$
  ]);
end $$;

-- the old root-cause wording on open findings (the root cause itself was updated by s1536)
update pipeline.aer_gap_findings g set next_action = rc.next_action
  from pipeline.aer_gap_root_causes rc
 where rc.code = 'no_source' and g.root_cause = 'no_source' and g.state in ('open', 'reopened')
   and g.next_action = 'Phase E discovery waves from stored copies, ordered by course count (needs D-A1).'
   and rc.next_action <> g.next_action;

do $$
declare d text := pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure);
begin
  if position('course_pages_read' in d) = 0 then raise exception 's1537: route edit missing'; end if;
  if exists (select 1 from pipeline.aer_gap_findings g where g.root_cause = 'no_source' and g.state in ('open', 'reopened') and g.next_action ~ 'needs D-A1') then
    raise exception 's1537: an open no_source finding still says it needs D-A1';
  end if;
  raise notice 's1537 route md5 %', md5(d);
end $$;

-- the AER report as a stored snapshot (built by its lane), read by the admin screen within the signed-in time limit
create table if not exists pipeline.aer_gridlock_reports (
  id bigserial primary key,
  built_at timestamptz not null default now(),
  took_ms int,
  report jsonb not null);
comment on table pipeline.aer_gridlock_reports is 'CF-247 s1537: hourly snapshots of security.aer_gridlock_report_v1 (AER gridlock v3 reporting rules), so the admin read returns at once; each keeps its AEDT snapshot time.';

create or replace function security.aer_gridlock_report_snapshot_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_t0 timestamptz := clock_timestamp(); v_r jsonb; v_id bigint;
begin
  v_r := security.aer_gridlock_report_v1();
  insert into pipeline.aer_gridlock_reports(built_at, took_ms, report) values (now(), round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int, v_r) returning id into v_id;
  return jsonb_build_object('id', v_id, 'took_ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int, 'snapshot_aedt', v_r->>'snapshot_aedt');
end $function$;

create or replace function public.admin_aer_gridlock_report_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
-- s1537: the latest stored snapshot (lane aer-gridlock-report), with its age; building it live takes longer than a signed-in read may
declare v pipeline.aer_gridlock_reports%rowtype;
begin
  if auth.uid() is null or security.current_role_rank() < 4 then raise exception 'Pipeline Operator role required' using errcode = '42501'; end if;
  select * into v from pipeline.aer_gridlock_reports order by built_at desc, id desc limit 1;
  if v.id is null then return jsonb_build_object('state', 'no snapshot yet: lane aer-gridlock-report builds one each hour'); end if;
  return v.report || jsonb_build_object('snapshot_id', v.id, 'snapshot_age_minutes', round(extract(epoch from now() - v.built_at) / 60)::int, 'built_in_ms', v.took_ms);
end $function$;

insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('aer-gridlock-report', 'worker_lane', 'aer-gridlock-report', 'select security.aer_gridlock_report_snapshot_v1()', md5('select security.aer_gridlock_report_snapshot_v1()'),
        '45 * * * *', 60, true, 'live', 30000, 12000, false, 'S1-Build',
        'CF-247 s1537: hourly snapshot of the AER gridlock v3 report for the admin read; no pg_cron job')
on conflict (lane_code) do nothing;

revoke execute on function security.aer_gridlock_report_snapshot_v1() from public, anon, authenticated;
revoke execute on function public.admin_aer_gridlock_report_v1() from public, anon;
grant execute on function public.admin_aer_gridlock_report_v1() to authenticated;

do $$
declare v jsonb;
begin
  v := security.aer_gridlock_report_snapshot_v1();
  raise notice 's1537 first AER report snapshot %', v;
end $$;
