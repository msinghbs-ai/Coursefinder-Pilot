-- CF-247 s1540 (S1-Build, 2 Dec 2026): capture-once retrofit R1 + R2. Platform Admin prompt "Capture-once retrofit: containment proof,
-- stored-evidence resume list, R1-R6" (run at 22:35 AEDT), decision 1A: store the DETECTED audience signal of each stored course capture,
-- separately from VERIFIED audience proof. Design: SS-Pilot claude/capture-once-retrofit-review-2026-12-02.md section 3.2 (R1, R2) and
-- claude/s1-capture-once-prompt-review-2026-12-02.md; admin docs/platform/2026-11-27-international-course-source-integrity-design.md (#1271).
-- Replaces: nothing (the s1298 audience_inspect diagnostic stays as the 20-course read-only view).
-- Retires: nothing.
--
-- R1. Each stored capture gets its DETECTED audience signal (audience_signal: international, domestic, toggle, mixed or none), its markers
--     (audience_signals), the detector version and the time it was stamped, in pipeline.evidence_audience_signals: one row per evidence row,
--     keyed by its id. audience_proof is a separate column that stays 'unknown': a guard trigger refuses any other value unless the writer is
--     a qualified recipe (R3, a separate Platform Admin activation step). A signal is for prioritising only. Nothing here reads it to admit,
--     approve, withdraw or publish anything.
--     Why beside the evidence row and not as columns on it: adding a column needs an exclusive lock on pipeline.evidence_artifacts, and the
--     rollup-scheduler reads that table back to back (runs of 10 to 153 s every minute, sampled 2 Dec 2026 22:39 to 22:48 AEDT). Three
--     rolled-back rehearsals of the column version timed out on that lock; a longer lock wait would queue every evidence write behind it.
--     The keyed table takes no lock on pipeline.evidence_artifacts. It has no foreign key for the same reason (a foreign key locks the
--     referenced table); its rows are written only with ids read from pipeline.evidence_artifacts.
-- R2. Lane audience-stamp on the existing lane dispatcher (no new cron): coverage-sweep mode audience_stamp (worker v1.0.87) reads a
--     bounded batch of stored course-page copies (setting batch.audience_stamp) and records the signal. It stamps the stored captures
--     (31,406 at 2 Dec 2026 22:50 AEDT) and then each new capture. No fetch, no model, US$0.
-- security.audience_stamp_report_v1() counts captures by country and signal; not yet stamped and failed reads are counted as unknown.
-- No frozen consumer API object is touched (G3: 75 functions / 48 relations unchanged); pipeline.evidence_artifacts is not changed.

set local lock_timeout = '5s';  -- fixed: lock wait for the guard reads

-- 0. setting (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.audience_stamp', 'Audience stamp: stored copies a run',
   'How many stored course-page copies one run of the audience-stamp lane reads to record the detected audience signal beside its evidence row (no Firecrawl, no AI). A signal is never audience proof.',
   'number', to_jsonb(300), 1, 1000, 'pages', 1241, 'Batch sizes', 'lane audience-stamp (coverage-sweep mode audience_stamp)',
   'CF-247 s1540 (capture-once retrofit R2, Platform Admin decision 1A, 2 Dec 2026)')
on conflict do nothing;

-- 1. R1: the signal and the proof, keyed by evidence row
create table if not exists pipeline.evidence_audience_signals (
  evidence_id uuid primary key,
  audience_signal text check (audience_signal is null or audience_signal in ('international', 'domestic', 'toggle', 'mixed', 'none')),
  audience_signals jsonb,
  detector_version text not null,
  signal_at timestamptz not null default now(),
  audience_proof text not null default 'unknown' check (audience_proof in ('unknown', 'international', 'shared', 'domestic'))
);
alter table pipeline.evidence_audience_signals enable row level security;
revoke all on table pipeline.evidence_audience_signals from public, anon, authenticated;

comment on table pipeline.evidence_audience_signals is 'CF-247 s1540 (capture-once R1, Platform Admin decision 1A, 2 Dec 2026): one row per stored capture (pipeline.evidence_artifacts.id). audience_signal is the audience view DETECTED on the stored copy by the deterministic detector in detector_version: for prioritising only, never proof and never a reason to admit. audience_proof is the VERIFIED audience: unknown unless a qualified recipe''s positive marker and domestic negative control pass on the capture (R3); trigger evidence_audience_proof_guard refuses any other writer. Written by lane audience-stamp (coverage-sweep mode audience_stamp).';
comment on column pipeline.evidence_audience_signals.audience_signals is 'CF-247 s1540: the markers behind audience_signal (word counts, toggle labels, parameters, data attributes, paths, international links, course code on page), or {"error": ...} when the stored copy could not be read (audience_signal null).';

create or replace function security.evidence_audience_proof_guard_v1()
returns trigger
language plpgsql
set search_path to ''
as $function$
begin
  -- s1540 (decision 1A): a detected signal never becomes proof. Only a qualified recipe (R3) sets audience.proof_writer for its own transaction.
  if new.audience_proof is distinct from (case when tg_op = 'INSERT' then 'unknown' else old.audience_proof end)
     and coalesce(current_setting('audience.proof_writer', true), '') <> 'qualified_recipe' then
    raise exception 'AUDIENCE_PROOF_REFUSED: audience proof is set only by a qualified recipe (s1540)' using errcode = '42501';
  end if;
  return new;
end $function$;

create trigger evidence_audience_proof_guard before insert or update of audience_proof on pipeline.evidence_audience_signals
  for each row execute function security.evidence_audience_proof_guard_v1();

-- 2. R2: the lane's two service-role functions
create or replace function public.svc_audience_stamp_next_v1(p_limit integer, p_detector_version text)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
declare v_lim int := least(greatest(coalesce(p_limit, 1), 1), 1000);  -- fixed: the setting's own range
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if coalesce(p_detector_version, '') = '' then raise exception 'INVALID_INPUT: detector version required'; end if;
  return jsonb_build_object('detector_version', p_detector_version, 'items', coalesce((
    select jsonb_agg(jsonb_build_object('evidence_id', z.evidence_id, 'course_code', z.course_code, 'storage_path', z.storage_path))
      from (select e.id evidence_id, c.course_code, e.storage_path
              from pipeline.coverage_course_pages g
              join pipeline.evidence_artifacts e on e.id = g.evidence_id
              join catalogue.courses c on c.id = g.course_id
              left join pipeline.evidence_audience_signals a on a.evidence_id = e.id
             where e.storage_path is not null
               and a.detector_version is distinct from p_detector_version
             order by a.signal_at nulls first, e.id
             limit v_lim) z), '[]'::jsonb));
end $function$;

create or replace function public.svc_audience_stamp_record_v1(p_evidence_id uuid, p_detector_version text, p_view text, p_signals jsonb, p_error text)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if coalesce(p_detector_version, '') = '' then raise exception 'INVALID_INPUT: detector version required'; end if;
  if p_error is null and (p_view is null or p_view not in ('international', 'domestic', 'toggle', 'mixed', 'none')) then
    raise exception 'INVALID_INPUT: audience signal must be international, domestic, toggle, mixed or none';
  end if;
  if not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence_id) then return false; end if;
  -- the signal columns only; audience_proof is never written here
  insert into pipeline.evidence_audience_signals as a (evidence_id, audience_signal, audience_signals, detector_version, signal_at)
  values (p_evidence_id, case when p_error is null then p_view end,
          case when p_error is null then p_signals else jsonb_build_object('error', left(p_error, 300)) end, p_detector_version, now())
  on conflict (evidence_id) do update
     set audience_signal = excluded.audience_signal, audience_signals = excluded.audience_signals,
         detector_version = excluded.detector_version, signal_at = excluded.signal_at;
  return true;
end $function$;

revoke all on function public.svc_audience_stamp_next_v1(integer, text) from public, anon, authenticated;
revoke all on function public.svc_audience_stamp_record_v1(uuid, text, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.svc_audience_stamp_next_v1(integer, text) to service_role;
grant execute on function public.svc_audience_stamp_record_v1(uuid, text, text, jsonb, text) to service_role;

-- 3. report: stored course captures by country and signal; unknown (not yet stamped, or the stored copy could not be read) counted apart
create or replace function security.audience_stamp_report_v1()
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  with cap as (
    select coalesce(k.iso_alpha2, '??') country,
           case when a.audience_signal is not null then a.audience_signal
                when a.evidence_id is not null then 'unknown_unreadable'
                else 'unknown_not_stamped' end sig,
           coalesce(a.audience_proof, 'unknown') proof
      from pipeline.coverage_course_pages g
      join pipeline.evidence_artifacts e on e.id = g.evidence_id
      join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
      left join catalogue.providers p on p.id = c.provider_id
      left join ref.countries k on k.id = p.country_id
      left join pipeline.evidence_audience_signals a on a.evidence_id = e.id
     where e.storage_path is not null)
  select jsonb_build_object(
    'at', now(),
    'captures', (select count(*) from cap),
    'stamped', (select count(*) from cap where sig not like 'unknown%'),
    'unknown', (select count(*) from cap where sig like 'unknown%'),
    'by_signal', (select jsonb_object_agg(sig, n) from (select sig, count(*) n from cap group by 1) x),
    'by_country', (select jsonb_object_agg(country, s) from (select country, jsonb_object_agg(sig, n) s from (select country, sig, count(*) n from cap group by 1, 2) y group by 1) x),
    'proof', (select jsonb_object_agg(proof, n) from (select proof, count(*) n from cap group by 1) x));
$function$;

revoke all on function security.audience_stamp_report_v1() from public, anon, authenticated;

-- 4. lane on the existing dispatcher (no new cron job)
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('audience-stamp', 'worker_lane', 'audience-stamp',
        'select pipeline.svc_pilot_submit_nonce(''coverage-sweep'', jsonb_build_object(''mode'', ''audience_stamp'', ''limit'', security.pipeline_num_v1(''batch.audience_stamp'', 300)::int))',
        md5('select pipeline.svc_pilot_submit_nonce(''coverage-sweep'', jsonb_build_object(''mode'', ''audience_stamp'', ''limit'', security.pipeline_num_v1(''batch.audience_stamp'', 300)::int))'),
        '*/2 * * * *', 50, true, 'live', 2000, 300, false, 'S1-Build',
        'CF-247 s1540: capture-once R2, the audience signal of stored course-page copies (coverage-sweep mode audience_stamp); no fetch, no model, never proof; no pg_cron job')
on conflict (lane_code) do nothing;

-- 5. post-check
do $$
declare v jsonb;
begin
  if (select count(*) from pipeline.field_execution_registry where lane_code = 'audience-stamp' and enabled and mode = 'live') <> 1 then
    raise exception 's1540 post-check: lane audience-stamp is not registered live';
  end if;
  -- the guard refuses a proof write without a qualified recipe (rolled back)
  begin
    insert into pipeline.evidence_audience_signals (evidence_id, detector_version, audience_proof) values (gen_random_uuid(), 's1540-post-check', 'international');
    raise exception 's1540 post-check: proof guard did not refuse';
  exception when insufficient_privilege then null;
  end;
  v := security.audience_stamp_report_v1();
  if (v->>'captures')::int < 1 or (v->>'stamped')::int <> 0 then
    raise exception 's1540 post-check: report unexpected %', v;
  end if;
end $$;
