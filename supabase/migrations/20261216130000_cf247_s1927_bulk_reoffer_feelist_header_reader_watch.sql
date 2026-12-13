-- CF-247 s1927: design change of 12 Dec 2026 (claude/design-change-2026-12-12-screenshots-watch-readers.md), parts D, F and G.
-- Approval by name, Platform Admin, 12 Dec 2026 07:38 AEDT, in the S1-Build-Admission chat: "the seven-part pull request in COORD-S1's 07:35 line (A
-- screenshots as evidence, B change watch, C Layer 3 reader improvement, D make the s1906 bulk route admit, E proof backlog fix, F reader deploy retry and
-- build-mismatch alarm, G fee list header line route)". E is s1926; A, B and C follow in their own release. Generic engine work; no catalogue value.
--
-- D (make the s1906 bulk route admit, no second route). Measured 07:33: 21,063 container-proven rows, 0 receipts: the tick offers a row only when
--   security.d74_proof_source_v1 says 'candidates', its cursor never offers a skipped row again, and the confirmed build had too few compared jobs.
--   (1) pipeline.bulk_admit_skipped records each row the tick passes over, with the gate's reason; every tick offers again the skipped rows whose gate now
--       says 'candidates' (bulk_admit.reoffer_per_tick), so a row is admitted once its build and rules are proven equal, not lost behind the cursor.
--   (2) security.proof_compare_confirmed_tick_v1 (rollup target proof-compare-confirmed): the jobs read on the CONFIRMED reader build
--       (pipeline.reader_build_confirmations) that were not compared on their build and rules are compared first, through the existing
--       security.d74_proof_compare_v1 / d74_proof_compare_rows_v1 (unchanged), so the equivalence gate can reach its count on the build in use.
--   Rows whose gate stays shut still go to D74's own proof (unchanged). Intakes through the bulk route need an intake writer with Rule B dating: it is
--   not in this release.
-- F (reader deploy that finishes itself): the deploy workflow runs the deploy again when Cloudflare says the container settings were not fully applied
--   (.github/workflows/cloudflare-reader-deploy.yml); security.reader_build_watch_v1 (rollup target reader-build-watch) raises a critical platform alert
--   when, for reader.build_mismatch_alarm_minutes, reader jobs ran and none ran on the confirmed build. Build confirmation stays the Platform Admin's step.
-- G (fee list header line): security.fee_schedule_header_set_v1(schedule key, header line, reason) sets or changes a registered fee list's header line
--   (a regular expression of the list's own printed header, configuration on the registration row), logs it, and puts the fee-list step's open
--   exception gaps of that list back in the queue.
-- None of these is named security.d74_..., so the D74 build key (security.d74_build_key_v1) does not move and no job is judged again because of it.
-- Replaces: skipped container rows lost behind the bulk cursor; reader deploys that stop on a partial container apply; fee list header lines set only at
-- registration
-- Retires: nothing
-- G1: rollup targets proof-compare-confirmed and reader-build-watch, catalogued. G2: settings below. G3: no consumer object. Nothing dropped or deleted.

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'bulk_admit_tick_v1' and pronamespace = 'security'::regnamespace) <> '97d59bcbc60a122089a993d665016a3a' then
    raise exception 's1927: security.bulk_admit_tick_v1 is not the expected live body (CF-247 s1906)';
  end if;
end $$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'bulk_admit.reoffer_per_tick', 'Bulk admission: skipped rows offered again a tick',
        'How many container-proven rows the bulk admission tick passed over (their proof gate was shut) are offered again in one tick once the gate is open.',
        'number', to_jsonb(400), 0, 5000, 'rows', 'Bulk admission', 'security.bulk_admit_tick_v1', 3970, 'CF-247 s1927 (Platform Admin approval 12 Dec 2026 07:38, part D)'),
       ('pipeline', 'd74.compare_confirmed_jobs_per_tick', 'Proof comparison: jobs on the confirmed build a tick',
        'How many jobs read on the confirmed reader build, not yet compared on their build and rules, the comparison takes in one tick.',
        'number', to_jsonb(4), 0, 50, 'jobs', 'D74', 'security.proof_compare_confirmed_tick_v1', 3971, 'CF-247 s1927 (Platform Admin approval 12 Dec 2026 07:38, part D)'),
       ('pipeline', 'reader.build_mismatch_alarm_minutes', 'Reader build alarm: minutes off the confirmed build',
        'A critical alert is raised when, for this many minutes, reader jobs ran and none of them ran on the confirmed reader build.',
        'number', to_jsonb(30), 5, 720, 'minutes', 'Reader', 'security.reader_build_watch_v1', 3972, 'CF-247 s1927 (Platform Admin approval 12 Dec 2026 07:38, part F)')
on conflict do nothing;

-- D (1): the rows the tick passed over, offered again when their gate opens
create table if not exists pipeline.bulk_admit_skipped (
  candidate_id bigint primary key,
  provider_id uuid,
  job_id uuid,
  field text not null,
  reason text not null,
  skipped_at timestamptz not null default now(),
  offered_at timestamptz,
  checks integer not null default 1
);
comment on table pipeline.bulk_admit_skipped is 'CF-247 s1927: container-proven rows the bulk admission tick passed over because their proof gate (security.d74_proof_source_v1) was shut, offered again once it opens.';
create index if not exists bulk_admit_skipped_open_idx on pipeline.bulk_admit_skipped (skipped_at) where offered_at is null;
revoke all on pipeline.bulk_admit_skipped from anon, authenticated;

create or replace function security.bulk_admit_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_from bigint; v_to bigint; v_n integer := greatest(1, security.pipeline_num_v1('bulk_admit.rows_per_tick', 400)::integer);
        v_year integer := security.d74_reporting_year_v1(); v_rows jsonb; v_res jsonb; v_skipped integer := 0;
        v_re_rows jsonb; v_re_res jsonb; v_reoffered integer := 0;
begin
  if security.pipeline_num_v1('bulk_admit.enabled', 1) < 1 then return jsonb_build_object('off', true); end if;
  if not pg_try_advisory_xact_lock(hashtext('bulk-admit-tick')) then return jsonb_build_object('busy', true); end if;
  -- CF-247 s1927 (part D): rows passed over earlier whose gate is now open are offered again first
  with sk as (
    select s.candidate_id from pipeline.bulk_admit_skipped s
     where s.offered_at is null
     order by s.skipped_at, s.candidate_id
     limit greatest(0, security.pipeline_num_v1('bulk_admit.reoffer_per_tick', 400)::integer)
  ), cand as (
    select c.* from pipeline.d74_proved_candidates c join sk on sk.candidate_id = c.id
     where c.reporting_year = v_year
  ), src as (
    select x.provider_id, x.stored_by_job, x.field, security.d74_proof_source_v1(x.provider_id, x.stored_by_job, x.field, v_year) s
      from (select distinct provider_id, stored_by_job, field from cand) x
  ), upd as (
    update pipeline.bulk_admit_skipped k set checks = k.checks + 1, reason = coalesce(s.s, k.reason),
           offered_at = case when s.s = 'candidates' then now() end
      from cand c left join src s on (s.provider_id, s.stored_by_job, s.field) = (c.provider_id, c.stored_by_job, c.field)
     where k.candidate_id = c.id
    returning k.candidate_id, k.offered_at
  )
  select jsonb_agg(jsonb_build_object('candidate_id', c.id, 'course_id', c.identity->'course_ids'->>0, 'field', c.field, 'year', c.reporting_year,
           'value', c.value, 'evidence_id', c.evidence_id, 'quote', c.quote, 'checks', c.checks, 'identity', c.identity) order by c.id)
    into v_re_rows
    from cand c join upd u on u.candidate_id = c.id and u.offered_at is not null;
  if v_re_rows is not null then
    v_re_res := security.bulk_admit_v1(v_re_rows, 'bulk-admit tick (offered again)');
    v_reoffered := jsonb_array_length(v_re_rows);
  end if;
  select s.last_candidate_id into v_from from pipeline.bulk_admit_state s where s.key = 'candidates' for update;
  select max(c.id) into v_to from (select c.id from pipeline.d74_proved_candidates c where c.id > coalesce(v_from, 0) order by c.id limit v_n) c;
  if v_to is null then return jsonb_build_object('rows', 0, 'from', v_from, 'reoffered', v_reoffered, 'reoffer_result', v_re_res); end if;
  with cand as (
    select c.* from pipeline.d74_proved_candidates c
     where c.id > coalesce(v_from, 0) and c.id <= v_to and c.field in ('fees', 'english') and c.reporting_year = v_year
       and c.why is null and c.identity is not null and jsonb_array_length(coalesce(c.identity->'course_ids', '[]'::jsonb)) = 1
  ), src as (
    select x.provider_id, x.stored_by_job, x.field, security.d74_proof_source_v1(x.provider_id, x.stored_by_job, x.field, v_year) s
      from (select distinct provider_id, stored_by_job, field from cand) x
  ), skipped as (  -- CF-247 s1927 (part D): a row whose gate is shut is recorded, to be offered again once it opens
    insert into pipeline.bulk_admit_skipped (candidate_id, provider_id, job_id, field, reason)
    select c.id, c.provider_id, c.stored_by_job, c.field, s.s
      from cand c join src s on (s.provider_id, s.stored_by_job, s.field) = (c.provider_id, c.stored_by_job, c.field) and s.s <> 'candidates'
    on conflict (candidate_id) do nothing
    returning 1
  )
  select jsonb_agg(jsonb_build_object('candidate_id', c.id, 'course_id', c.identity->'course_ids'->>0, 'field', c.field, 'year', c.reporting_year,
           'value', c.value, 'evidence_id', c.evidence_id, 'quote', c.quote, 'checks', c.checks, 'identity', c.identity) order by c.id),
         (select count(*) from skipped)
    into v_rows, v_skipped
    from cand c join src s on (s.provider_id, s.stored_by_job, s.field) = (c.provider_id, c.stored_by_job, c.field) and s.s = 'candidates';
  v_res := case when v_rows is null then jsonb_build_object('rows', 0) else security.bulk_admit_v1(v_rows, 'bulk-admit tick') end;
  update pipeline.bulk_admit_state set last_candidate_id = v_to, updated_at = now() where key = 'candidates';
  return v_res || jsonb_build_object('from', v_from, 'to', v_to, 'skipped', v_skipped, 'reoffered', v_reoffered, 'reoffer_result', v_re_res);
end
$function$;

-- D (2): compare the jobs read on the confirmed build first
create or replace function security.proof_compare_confirmed_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s1927 (part D): jobs read on the confirmed reader build that were not yet compared on their build and current rules are compared, through the
-- existing D74 comparison functions (unchanged); the equivalence gate (security.d74_proof_equivalence_clean_v1) then counts them for the build in use
declare y int := security.d74_reporting_year_v1();
  v_build text := (select c.build from pipeline.reader_build_confirmations c where c.superseded_at is null order by c.confirmed_at desc, c.id desc limit 1);
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.compare_tick_seconds', 30));
  lim int := security.pipeline_num_v1('d74.compare_confirmed_jobs_per_tick', 4)::int; w record; out jsonb := '[]'::jsonb;
  since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int);
begin
  if v_build is null or lim <= 0 then return jsonb_build_object('skipped', true, 'confirmed_build', v_build); end if;
  if not pg_try_advisory_xact_lock(hashtext('proof-compare-confirmed')) then return jsonb_build_object('busy', true); end if;
  for w in
    with z as materialized (select z0.* from (
      select c.provider_id, c.stored_by_job job_id, c.field, c.rules_sha, max(c.created_at) at
        from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done' and j.reader_build = v_build
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build = v_build)
       group by 1, 2, 3, 4
      union all
      select c.provider_id, c.stored_by_job, c.field, c.rules_sha, max(c.created_at)
        from pipeline.d74_proved_rows c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done' and j.reader_build = v_build
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence_rows q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build = v_build)
       group by 1, 2, 3, 4) z0),
    cur as materialized (select p.provider_id, security.d74_rules_sha_v1(p.provider_id, y) sha from (select distinct z.provider_id from z) p)
    select z.* from z join cur on cur.provider_id = z.provider_id and cur.sha = z.rules_sha
     order by z.at desc limit lim
  loop
    exit when clock_timestamp() >= cutoff;
    out := out || jsonb_build_array(jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field)
             || case when w.field in ('fees', 'english') then security.d74_proof_compare_v1(w.provider_id, w.job_id, w.field, y)
                     else security.d74_proof_compare_rows_v1(w.provider_id, w.job_id, w.field, y) end);
  end loop;
  return jsonb_build_object('confirmed_build', v_build, 'compared', out);
end $function$;
revoke all on function security.proof_compare_confirmed_tick_v1() from public, anon, authenticated;

-- F: the reader build watch
create or replace function security.reader_build_watch_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s1927 (part F, lesson L3): a critical alert when, for reader.build_mismatch_alarm_minutes, reader jobs ran and none ran on the confirmed build
declare v_build text := (select c.build from pipeline.reader_build_confirmations c where c.superseded_at is null order by c.confirmed_at desc, c.id desc limit 1);
  v_min integer := security.pipeline_num_v1('reader.build_mismatch_alarm_minutes', 30)::integer;
  v_jobs integer; v_on integer; v_other text[];
begin
  select count(*), count(*) filter (where j.reader_build = v_build), array_agg(distinct j.reader_build) filter (where j.reader_build is distinct from v_build)
    into v_jobs, v_on, v_other
    from pipeline.reader_jobs j
   where j.reader_build is not null and coalesce(j.finished_at, j.heartbeat_at, j.created_at) >= now() - make_interval(mins => v_min);
  if v_build is null or v_jobs = 0 or v_on > 0 then
    return jsonb_build_object('confirmed_build', v_build, 'jobs', v_jobs, 'on_confirmed', v_on, 'alert', false);
  end if;
  perform security.platform_alerts_add_v1(null, 'reader-build-mismatch', 'raised', 'critical',
    'Reader jobs are running on a build that is not the confirmed build',
    format('In the last %s minutes %s reader jobs ran on build(s) %s and none on the confirmed build %s. Nothing read on another build can be qualified or switched on until the build is confirmed or the deploy is finished.',
           v_min, v_jobs, array_to_string(v_other, ', '), v_build),
    'reader-build-mismatch:' || array_to_string(v_other, ',') || ':' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24'));
  return jsonb_build_object('confirmed_build', v_build, 'jobs', v_jobs, 'on_confirmed', v_on, 'other_builds', to_jsonb(v_other), 'alert', true);
end $function$;
revoke all on function security.reader_build_watch_v1() from public, anon, authenticated;

-- G: the header line of a registered fee list
create or replace function security.fee_schedule_header_set_v1(p_schedule_key text, p_header text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s1927 (part G): set or change a registered fee list's header line (its own printed header, as a regular expression) after registration;
-- logged; the fee-list step's open exception gaps of that list go back in the queue
declare v_before text; v_state text; v_requeued integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'INVALID_INPUT: give a reason (kept in the log)' using errcode = '22023'; end if;
  if nullif(btrim(coalesce(p_header, '')), '') is null or length(p_header) > 400 then  -- fixed: a header line is one printed line
    raise exception 'INVALID_INPUT: the header line is one printed line (1 to 400 characters)' using errcode = '22023';
  end if;
  begin
    perform 'x' ~ p_header;
  exception when others then
    raise exception 'INVALID_INPUT: the header line is not a valid regular expression: %', sqlerrm using errcode = '22023';
  end;
  select r.header_regex, r.state into v_before, v_state from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule_key for update;
  if v_state is null then raise exception 'INVALID_INPUT: no fee list is registered as %', p_schedule_key using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations r
     set header_regex = p_header, updated_at = now(),
         reason = left(coalesce(r.reason, '') || ' | header line set (CF-247 s1927): ' || btrim(p_reason), 2000)
   where r.schedule_key = p_schedule_key;
  update pipeline.brain_gap_progress p set state = 'queued', next_at = now(), finished_at = null
    from pipeline.gap_register g
   where g.id = p.gap_id and g.state = 'open' and p.state = 'exception' and g.evidence->>'schedule_key' = p_schedule_key;
  get diagnostics v_requeued = row_count;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('fee_schedules', 'header_set', p_schedule_key,
          jsonb_build_object('before', v_before, 'after', p_header, 'reason', btrim(p_reason), 'requeued_gaps', v_requeued, 'change_ref', 'CF-247 s1927',
                             'reverse', jsonb_build_object('schedule_key', p_schedule_key, 'header', v_before)));
  return jsonb_build_object('ok', true, 'schedule_key', p_schedule_key, 'state', v_state, 'before', v_before, 'after', p_header, 'requeued_gaps', v_requeued);
end $function$;
revoke all on function security.fee_schedule_header_set_v1(text, text, text) from public, anon, authenticated;
comment on function security.fee_schedule_header_set_v1(text, text, text) is 'CF-247 s1927 (part G): sets or changes a registered fee list''s header line after registration, logged, and puts its open exception gaps back in the queue.';

-- G1
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('proof-compare-confirmed', null, 'select security.proof_compare_confirmed_tick_v1()', md5('select security.proof_compare_confirmed_tick_v1()'), '2-59/4 * * * *', 'B', 7, true, 'live',
        30000, interval '1 hour', 'CF-247 s1927 part D: jobs read on the confirmed reader build are compared first, so the bulk admission gate can open for the build in use.'),
       ('reader-build-watch', null, 'select security.reader_build_watch_v1()', md5('select security.reader_build_watch_v1()'), '5-59/10 * * * *', 'B', 8, true, 'live',
        5000, interval '1 hour', 'CF-247 s1927 part F: alert when reader jobs run and none runs on the confirmed build.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('proof-compare-confirmed', 'Platform upkeep', 35, 'Proof comparison on the confirmed reader build',
        'Every 4 minutes: compares the container''s proofs with the database''s for jobs read on the confirmed reader build that were not compared yet, so the bulk admission route can admit container-proven rows on the build in use.',
        6, true, null),
       ('reader-build-watch', 'Platform upkeep', 36, 'Reader build watch',
        'Every 10 minutes: raises a critical alert when reader jobs ran in the alarm window and none ran on the confirmed reader build.',
        6, true, null)
on conflict (jobname) do nothing;
