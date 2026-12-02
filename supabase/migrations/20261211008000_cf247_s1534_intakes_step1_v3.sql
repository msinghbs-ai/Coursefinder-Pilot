-- CF-247 s1534 (S1-Build; Platform Admin 2 Dec 2026 13:32 and 14:00 AEDT; brief admin docs/platform/intakes-absence-ladder/2026-12-02-step1-v3-vertical-slice-brief.md).
-- Missing intakes, Step 1 v3: where each provider publishes its course start pattern, a governed evidence-location queue, the absence classifier,
-- the Admin summary, and the 15-provider vertical slice (probe, provider-wide offering proposal, Platform Admin decision, admission).
--   1. pipeline.provider_intake_evidence_queue (one row per provider; claim index with no now(); lease index), pipeline.intake_evidence_events,
--      pipeline.intake_evidence_runs (one row per probe attempt with its reason code, spend and time: the success, stall and failure record),
--      pipeline.intake_evidence_pilot (the 15 pilot providers), pipeline.intake_offering_decisions (one row per course an approved rule wrote).
--   2. security.absence_class_v1 (brief §5.3 exactly), the invoker view pipeline.intakes_absence_classes, security.intakes_absence_summary_v1 and
--      public.admin_intakes_absence_summary_v1 (Curator rank 3 and above, the role check of admin_intake_rule_b_read_v1).
--   3. Claim with live tier (SKIP LOCKED, fencing generation, attempts), reaper (attempts cap -> blocked), heartbeat and fenced completion.
--   4. Seed (idempotent): 785 queued / 189 blocked on 2 Dec (gate G6), policy blocks at seed time (brief §6.2).
--   5. Tick (advisory transaction lock): live priority (pilot first, then tier and eligible courses), done when nothing is left, reap, release events.
--      It runs from the existing coverage-lane dispatcher (field_execution_registry worker_lane rows; no cron job), as does the probe fire.
--   6. Proposals in pipeline.intake_offering_proposals (their own table: widening the provider_policy_proposals kind check would need a constraint
--      drop, which an applied migration never does) and security.intake_offering_apply_v1:
--      the provider's in-scope active courses with no active intake and no lock (entity mutex, s1533) get one intake per named period through
--      security.coverage_apply_course_v1 (the writer the calendar planner uses), labelled as quoted, so the calendar named-period rule dates them;
--      research degrees and intake_dates.nearest_start_hold_levels are left out; a decision row per course; a 5% audit sample to Layer 4.
--   7. public.admin_intake_offering_decide_v1 (Platform Admin, audited like admin_provider_policy_decide) approves or rejects a rule; approval applies it
--      at once and releases its blanket_rule event; Provider policies › Course start rules reads public.admin_intake_offering_rules_read_v1.
-- Order: deployed after s1533 (20261211007000), whose security.mdg_field_locked_v1 the apply step calls at run time (each is rehearsed alone).
-- Spend: Firecrawl only for Firecrawl tier 0 and 1 providers and at most intake_evidence.fc_credits_day credits a day (60, the pilot budget);
-- no AI (no qualified Models & Services service is named for the classification step: the probe is deterministic only).
-- G3 75/48 checked; locks and cron checked; nothing dropped or deleted. The decision log pipeline.course_intake_dates is not written.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the additive DDL

create temp table s1534_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from cron.job where active) cron_active,
       (select count(*) from catalogue.course_intakes) intakes, (select count(*) from pipeline.course_intake_dates) decision_log;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.fc_provider_tier_v1(uuid)'::regprocedure)) <> '2d71dcbd8aab00516c8222f68b6cc51b' then
    raise exception 'pre-check: fc_provider_tier_v1 is not the definition the brief read';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'intake_evidence.lease_seconds', 'Missing intakes: probe lease', 'How long one provider probe holds its queue row (a probe may include a Firecrawl search and two scrapes).', 'number', to_jsonb(600), 60, 3600, 'seconds', 2601, 'Missing intakes', 'security.intake_evidence_claim_v1', 'CF-247 s1534 (brief §5.6)'),
  ('pipeline', 'intake_evidence.max_attempts', 'Missing intakes: probe attempts before a provider is blocked', 'A provider whose probe lease expires this many times is blocked as attempts_exhausted.', 'number', to_jsonb(3), 1, 10, 'attempts', 2602, 'Missing intakes', 'security.intake_evidence_reap_v1', 'CF-247 s1534 (brief §5.7)'),
  ('pipeline', 'intake_evidence.probe_per_call', 'Missing intakes: providers probed in one worker call', 'How many providers one coverage-sweep intake_evidence_probe call takes.', 'number', to_jsonb(4), 1, 20, 'providers', 2603, 'Missing intakes', 'public.svc_intake_evidence_next_v1', 'CF-247 s1534'),
  ('pipeline', 'intake_evidence.stage_a_docs', 'Missing intakes: stored documents read per provider', 'How many stored provider documents (calendars, international and policy pages) stage A reads for one provider ($0).', 'number', to_jsonb(6), 1, 20, 'documents', 2604, 'Missing intakes', 'public.svc_intake_evidence_next_v1', 'CF-247 s1534 (brief §7.2 A)'),
  ('pipeline', 'intake_evidence.fc_credits_day', 'Missing intakes: Firecrawl credits a day', 'Stage B (own-site search and at most two scrapes) stops for the day at this many credits. Tier 0 and 1 providers only.', 'number', to_jsonb(60), 0, 1000, 'credits', 2605, 'Missing intakes', 'public.svc_intake_evidence_next_v1', 'CF-247 s1534 (brief §2: pilot budget 60 Firecrawl credits)'),
  ('pipeline', 'intake_evidence.revisit_days', 'Missing intakes: revisit a provider where nothing was found after', 'A provider ends location_not_found with a revisit this many days later; one search never marks it absent.', 'number', to_jsonb(30), 1, 365, 'days', 2606, 'Missing intakes', 'public.svc_intake_evidence_record_v1', 'CF-247 s1534 (brief §7.2)'),
  ('pipeline', 'intake_evidence.audit_sample_pct', 'Missing intakes: share of rule admissions sent to Layer 4 for audit', 'Each course an approved offering rule writes is sent to Layer 4 as an audit sample with this chance.', 'number', to_jsonb(5), 0, 100, 'percent', 2607, 'Missing intakes', 'security.intake_offering_apply_v1', 'CF-247 s1534 (brief §7.4: as AER machine admission)')
on conflict do nothing;

-- 1. queue, events, runs, pilot, decisions
create table if not exists pipeline.provider_intake_evidence_queue (
  provider_id        uuid primary key references catalogue.providers(id),
  evidence_location  text not null default 'unknown'
    check (evidence_location in ('unknown','provider_calendar','apply_tab','admissions_page','handbook','admission_centre','provider_direct','true_terminal')),
  priority           int  not null default 0,
  state              text not null default 'queued' check (state in ('queued','leased','done','blocked','terminal')),
  attempts           int  not null default 0,
  leased_until       timestamptz,
  fencing_generation int  not null default 0,
  next_eligible_at   timestamptz,
  outcome            text,
  artefact_ref       text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now());
comment on table pipeline.provider_intake_evidence_queue is 'CF-247 s1534 missing intakes Step 1 v3: where each provider publishes its course start pattern; one row per provider, claimed with SKIP LOCKED and a fencing generation.';
create index if not exists pieq_claim_idx on pipeline.provider_intake_evidence_queue (priority desc, next_eligible_at, provider_id) where state = 'queued';
create index if not exists pieq_lease_idx on pipeline.provider_intake_evidence_queue (leased_until) where state = 'leased';

create table if not exists pipeline.intake_evidence_events (
  event_id      bigint generated always as identity primary key,
  provider_id   uuid not null references catalogue.providers(id),
  evidence_kind text not null check (evidence_kind in ('calendar_extraction','blanket_rule','admission_centre_record','apply_tab_parse')),
  artefact_ref  text,
  proposal_id   uuid,
  created_at    timestamptz not null default now(),
  processed_at  timestamptz,
  result        jsonb);
comment on table pipeline.intake_evidence_events is 'CF-247 s1534 missing intakes Step 1 v3: new evidence for a provider; each event is released once by the tick (processed_at).';
create index if not exists iee_provider_idx on pipeline.intake_evidence_events (provider_id, created_at desc);
create index if not exists iee_unprocessed_idx on pipeline.intake_evidence_events (created_at) where processed_at is null;

create table if not exists pipeline.intake_evidence_runs (
  id bigint generated always as identity primary key, provider_id uuid not null references catalogue.providers(id), fencing int not null,
  worker text, outcome text not null, reason_code text not null, evidence_location text, docs_read int not null default 0, statements int not null default 0,
  proposals int not null default 0, fc_credits numeric not null default 0, ai_usd numeric not null default 0, ms int, detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now());
comment on table pipeline.intake_evidence_runs is 'CF-247 s1534 missing intakes Step 1 v3: one row per probe result (success, stall or failure) with its reason code, spend and time; also fencing_rejected and lease_expired.';
create index if not exists intake_evidence_runs_day_idx on pipeline.intake_evidence_runs (created_at desc);
create index if not exists intake_evidence_runs_provider_idx on pipeline.intake_evidence_runs (provider_id, created_at desc);

create table if not exists pipeline.intake_evidence_pilot (provider_id uuid primary key references catalogue.providers(id), position int not null, added_at timestamptz not null default now());
comment on table pipeline.intake_evidence_pilot is 'CF-247 s1534 missing intakes Step 1 v3: the 15-provider vertical slice (brief §7.1); probed first.';
insert into pipeline.intake_evidence_pilot (provider_id, position) values
  ('e47a940d-186f-4a17-bb22-2b794b73248c', 1), ('68022bdf-43e8-44b3-ac14-e9eed9f71e83', 2), ('188103a5-1aba-4f99-bd3e-0416659086d3', 3),
  ('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2', 4), ('0a42da16-8df1-4439-a929-4dfdd04b6d83', 5), ('9d22a19e-c3f7-4012-b738-17bc0b481e7f', 6),
  ('430a7fd4-6c32-41d8-b756-0ebbd16b2c0c', 7), ('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113', 8), ('bac82321-ded7-4e10-a71d-b18f3ae4d1c7', 9),
  ('1719c3ba-1ddf-483e-935e-c750124ba99c', 10), ('543b87b8-f0dd-4bc7-80d6-76252cfaabec', 11), ('1822b40a-8b13-44dc-8c37-106ae31bb447', 12),
  ('982fb12f-41ed-4358-9d1b-d7422b3089dd', 13), ('22657140-1cb0-4fa7-91df-90518ea8b35b', 14), ('9cc8ef21-52ec-4c18-849a-598ba1072459', 15)
on conflict do nothing;

create table if not exists pipeline.intake_offering_proposals (
  id uuid primary key default gen_random_uuid(), provider_id uuid not null references catalogue.providers(id), url text not null,
  evidence_id uuid not null references pipeline.evidence_artifacts(id), content_hash text not null, parser text not null default 'intake-offering-v1',
  proposal jsonb not null, status text not null default 'proposed' check (status in ('proposed', 'approved', 'rejected', 'superseded')),
  decided_by uuid, decided_at timestamptz, decision_note text, apply_summary jsonb, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (provider_id, content_hash));
comment on table pipeline.intake_offering_proposals is 'CF-247 s1534 missing intakes Step 1 v3: university-wide course start rules with their quote, periods and explicit scope; a Platform Admin approves each one.';

create table if not exists pipeline.intake_offering_decisions (
  id bigint generated always as identity primary key, proposal_id uuid not null references pipeline.intake_offering_proposals(id),
  course_id uuid not null references catalogue.courses(id), provider_id uuid not null references catalogue.providers(id),
  rule text not null default 'provider-offering-v1', outcome text not null check (outcome in ('admitted', 'locked', 'has_intake', 'out_of_scope', 'held_level', 'course_level_exception', 'refused')),
  labels text[] not null default '{}', evidence_id uuid, reason text, audit_review_id uuid, created_at timestamptz not null default now(),
  unique (proposal_id, course_id));
comment on table pipeline.intake_offering_decisions is 'CF-247 s1534 missing intakes Step 1 v3: one row per course an approved provider-wide offering rule considered (decision log; the rule''s intakes are withdrawn together through it).';

-- 2. classifier, view, summary
create index if not exists calendar_reread_state_provider_idx on pipeline.calendar_reread_state (provider_id, state);
CREATE OR REPLACE FUNCTION security.absence_class_v1(p_provider_id uuid, p_field text, p_reason text)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_cal text;
BEGIN
  IF p_field IS DISTINCT FROM 'intakes' OR p_reason IS NULL THEN RETURN 'unclassified'; END IF;
  IF p_reason ILIKE '%names no start month%' THEN RETURN 'extraction_refinement'; END IF;
  IF p_reason ILIKE '%no allowed source%'     THEN RETURN 'source_policy_narrow';  END IF;
  IF p_reason NOT ILIKE '%does not state it%' THEN RETURN 'unclassified';          END IF;
  IF EXISTS (SELECT 1 FROM catalogue.courses c
             JOIN catalogue.course_intakes ci ON ci.course_id = c.id AND ci.status = 'active'
             WHERE c.provider_id = p_provider_id) THEN
    RETURN 'provider_data_elsewhere';
  END IF;
  SELECT CASE WHEN bool_or(r.state IN ('dated_by_parser','read_by_ai')) THEN 'read'
              WHEN bool_or(r.state IN ('sent_to_ai','waiting'))         THEN 'in_flight'
              WHEN bool_and(r.state = 'no_dates')                       THEN 'no_dates' END
    INTO v_cal
  FROM pipeline.calendar_reread_state r
  WHERE r.provider_id = p_provider_id;
  IF v_cal IS NULL OR v_cal = 'in_flight' THEN RETURN 'provider_source_unread'; END IF;
  RETURN 'true_absence';
END $function$;

CREATE OR REPLACE VIEW pipeline.intakes_absence_classes WITH (security_invoker = true) AS
SELECT DISTINCT ON (e.course_id)
       e.course_id, e.provider_id, e.reason, e.updated_at,
       security.absence_class_v1(e.provider_id, 'intakes', e.reason) AS absence_class
FROM pipeline.field_enrich_items e
WHERE e.field = 'intakes' AND e.state = 'skipped' AND e.course_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM catalogue.course_intakes ci WHERE ci.course_id = e.course_id AND ci.status = 'active')
  AND NOT EXISTS (SELECT 1 FROM pipeline.field_enrich_items x WHERE x.course_id = e.course_id AND x.field = 'intakes' AND x.state = 'filled')
ORDER BY e.course_id, e.updated_at DESC;
comment on view pipeline.intakes_absence_classes is 'CF-247 s1534: each intakes-skipped course without an active intake or filled row, classed by its latest skip (brief §5.4).';

CREATE OR REPLACE FUNCTION security.intakes_absence_summary_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $function$
  SELECT jsonb_build_object(
    -- the view's classes, computed with the provider part classified once per provider (the view calls the classifier per course: about 18 s)
    'classes', (WITH v AS (SELECT DISTINCT ON (e.course_id) e.course_id, e.provider_id, e.reason FROM pipeline.field_enrich_items e
                           WHERE e.field = 'intakes' AND e.state = 'skipped' AND e.course_id IS NOT NULL
                             AND NOT EXISTS (SELECT 1 FROM catalogue.course_intakes ci WHERE ci.course_id = e.course_id AND ci.status = 'active')
                             AND NOT EXISTS (SELECT 1 FROM pipeline.field_enrich_items x WHERE x.course_id = e.course_id AND x.field = 'intakes' AND x.state = 'filled')
                           ORDER BY e.course_id, e.updated_at DESC),
                     pc AS (SELECT d.provider_id, security.absence_class_v1(d.provider_id, 'intakes', 'does not state it') AS k
                              FROM (SELECT DISTINCT v.provider_id FROM v WHERE v.reason ILIKE '%does not state it%') d),
                     c AS (SELECT v.provider_id, CASE WHEN v.reason IS NULL THEN 'unclassified'
                                                      WHEN v.reason ILIKE '%names no start month%' THEN 'extraction_refinement'
                                                      WHEN v.reason ILIKE '%no allowed source%' THEN 'source_policy_narrow'
                                                      WHEN v.reason NOT ILIKE '%does not state it%' THEN 'unclassified'
                                                      ELSE pc.k END AS absence_class
                             FROM v LEFT JOIN pc ON pc.provider_id = v.provider_id)
                SELECT coalesce(jsonb_object_agg(x.absence_class, jsonb_build_object('courses', x.courses, 'providers', x.providers)), '{}'::jsonb)
                FROM (SELECT c.absence_class, count(*) AS courses, count(DISTINCT c.provider_id) AS providers FROM c GROUP BY 1) x),
    'queue',   (SELECT coalesce(jsonb_agg(jsonb_build_object('state', q.state, 'evidence_location', q.evidence_location, 'outcome', q.outcome, 'providers', q.n)
                         ORDER BY q.state, q.evidence_location, q.outcome), '[]'::jsonb)
                FROM (SELECT state, evidence_location, outcome, count(*) AS n FROM pipeline.provider_intake_evidence_queue GROUP BY 1, 2, 3) q),
    'events_24h', (SELECT count(*) FROM pipeline.intake_evidence_events WHERE created_at > now() - interval '24 hours'),  -- fixed: the summary's own 24-hour window (brief §5.5)
    'unprocessed_events', (SELECT count(*) FROM pipeline.intake_evidence_events WHERE processed_at IS NULL),
    'runs_24h', (SELECT coalesce(jsonb_object_agg(r.reason_code, r.n), '{}'::jsonb) FROM (SELECT reason_code, count(*) n FROM pipeline.intake_evidence_runs
                  WHERE created_at > now() - interval '24 hours' GROUP BY 1) r),  -- fixed: the summary's own 24-hour window
    'fc_credits_today', (SELECT coalesce(sum(fc_credits), 0) FROM pipeline.intake_evidence_runs WHERE created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne'),
    'pilot', (SELECT coalesce(jsonb_agg(jsonb_build_object('provider_id', p.provider_id, 'name', coalesce(pr.display_name, pr.canonical_name), 'state', q.state,
                       'evidence_location', q.evidence_location, 'outcome', q.outcome, 'attempts', q.attempts,
                       'proposals', (SELECT count(*) FROM pipeline.intake_offering_proposals pp WHERE pp.provider_id = p.provider_id),
                       'admitted', (SELECT count(*) FROM pipeline.intake_offering_decisions d WHERE d.provider_id = p.provider_id AND d.outcome = 'admitted'))
                     ORDER BY p.position), '[]'::jsonb)
              FROM pipeline.intake_evidence_pilot p JOIN catalogue.providers pr ON pr.id = p.provider_id
              LEFT JOIN pipeline.provider_intake_evidence_queue q ON q.provider_id = p.provider_id),
    'computed_at', now());
$function$;

create or replace function public.admin_intakes_absence_summary_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_rank int := security.current_role_rank();
begin
  if auth.uid() is null or coalesce(v_rank, 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  return security.intakes_absence_summary_v1() || jsonb_build_object('can_decide', v_rank >= 6);
end $function$;

-- 3. claim, reap, heartbeat, fenced completion
CREATE OR REPLACE FUNCTION security.intake_evidence_reap_v1()
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_cap int := security.pipeline_num_v1('intake_evidence.max_attempts', 3)::int; v_n int;
BEGIN
  WITH r AS (
    UPDATE pipeline.provider_intake_evidence_queue q
       SET state = CASE WHEN q.attempts >= v_cap THEN 'blocked' ELSE 'queued' END,
           outcome = CASE WHEN q.attempts >= v_cap THEN 'attempts_exhausted' ELSE q.outcome END,
           next_eligible_at = CASE WHEN q.attempts >= v_cap THEN NULL ELSE now() + make_interval(mins => 15 * q.attempts) END,  -- fixed: brief §5.7 back-off
           leased_until = NULL, fencing_generation = q.fencing_generation + 1, updated_at = now()
     WHERE q.state = 'leased' AND q.leased_until < now()
    RETURNING q.provider_id, q.fencing_generation, q.state)
  INSERT INTO pipeline.intake_evidence_runs (provider_id, fencing, worker, outcome, reason_code, detail)
  SELECT r.provider_id, r.fencing_generation, 'reaper', CASE WHEN r.state = 'blocked' THEN 'blocked' ELSE 'stalled' END, 'lease_expired',
         jsonb_build_object('state_after', r.state) FROM r;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $function$;

CREATE OR REPLACE FUNCTION security.intake_evidence_claim_v1(p_lease_seconds int DEFAULT NULL)
RETURNS TABLE (o_provider_id uuid, o_fencing int, o_tier int, o_paid_allowed boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_lease int := coalesce(p_lease_seconds, security.pipeline_num_v1('intake_evidence.lease_seconds', 600)::int);
BEGIN
  PERFORM security.intake_evidence_reap_v1();
  RETURN QUERY
  WITH pick AS (
    SELECT x.provider_id FROM pipeline.provider_intake_evidence_queue x
     WHERE x.state = 'queued' AND (x.next_eligible_at IS NULL OR x.next_eligible_at <= now())
     ORDER BY x.priority DESC, x.next_eligible_at, x.provider_id
     FOR UPDATE SKIP LOCKED LIMIT 1
  ), u AS (
    UPDATE pipeline.provider_intake_evidence_queue q
       SET state = 'leased', leased_until = now() + make_interval(secs => v_lease), fencing_generation = q.fencing_generation + 1,
           attempts = q.attempts + 1, updated_at = now()
      FROM pick WHERE q.provider_id = pick.provider_id
    RETURNING q.provider_id, q.fencing_generation)
  SELECT u.provider_id, u.fencing_generation, t.tier, t.tier IN (0, 1)
    FROM u CROSS JOIN LATERAL (SELECT security.fc_provider_tier_v1(u.provider_id) AS tier) t;
END $function$;

create or replace function security.intake_evidence_heartbeat_v1(p_provider_id uuid, p_fencing int)
returns boolean language plpgsql security definer set search_path = '' as $function$
declare v_n int;
begin
  update pipeline.provider_intake_evidence_queue q
     set leased_until = now() + make_interval(secs => security.pipeline_num_v1('intake_evidence.lease_seconds', 600)::int), updated_at = now()
   where q.provider_id = p_provider_id and q.fencing_generation = p_fencing and q.state = 'leased' and q.leased_until > now();
  get diagnostics v_n = row_count;
  return v_n = 1;
end $function$;

-- 4. seed (brief §6.1, §6.2): reason-filtered set, exclusions, data elsewhere or source unread, one row per provider
with t as (
  select distinct e.course_id, e.provider_id from pipeline.field_enrich_items e
   where e.field = 'intakes' and e.state = 'skipped' and e.course_id is not null and e.reason ilike '%does not state it%'
     and not exists (select 1 from catalogue.course_intakes ci where ci.course_id = e.course_id and ci.status = 'active')
     and not exists (select 1 from pipeline.field_enrich_items x where x.course_id = e.course_id and x.field = 'intakes' and x.state = 'filled')),
pv as (select t.provider_id, count(*) n from t group by 1),
cl as (select pv.*, security.absence_class_v1(pv.provider_id, 'intakes', 'the page does not state it') k,
              (select k2.iso_alpha2 from catalogue.providers p join ref.countries k2 on k2.id = p.country_id where p.id = pv.provider_id) cc,
              (select count(*) from catalogue.courses c where c.provider_id = pv.provider_id and c.lifecycle_status = 'active') active_courses,
              (select p.publication_status from catalogue.providers p where p.id = pv.provider_id) pub,
              exists (select 1 from pipeline.calendar_reread_state r where r.provider_id = pv.provider_id and r.state in ('dated_by_parser', 'read_by_ai')) cal_read
         from pv)
insert into pipeline.provider_intake_evidence_queue (provider_id, evidence_location, state, outcome)
select cl.provider_id,
       case when cl.cal_read then 'provider_calendar' else 'unknown' end,
       case when cl.cc = 'AU' and cl.active_courses between 1 and 4 then 'blocked'  -- fixed: Platform Admin 19 Oct (CRICOS-only small AU providers)
            when cl.pub in ('unpublished', 'archived') then 'blocked' else 'queued' end,
       case when cl.cc = 'AU' and cl.active_courses between 1 and 4 then 'source_policy_narrow'
            when cl.pub in ('unpublished', 'archived') then 'provider_unpublished' end
  from cl where cl.k in ('provider_data_elsewhere', 'provider_source_unread')
on conflict (provider_id) do nothing;

-- 5. tick and fire
create or replace function security.intake_evidence_tick_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_prio int := 0; v_done int := 0; v_reaped int := 0; v_released int := 0; ev record; v_res jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('intake_evidence_tick')) then return jsonb_build_object('skipped', 'overlap'); end if;  -- fixed: one tick at a time
  with elig as (  -- one grouped pass (a per-provider count took about 29 ms a provider)
    select e.provider_id, count(distinct e.course_id) n from pipeline.field_enrich_items e
     where e.field = 'intakes' and e.state = 'skipped' and e.reason ilike '%does not state it%'
       and not exists (select 1 from catalogue.course_intakes ci where ci.course_id = e.course_id and ci.status = 'active')
     group by 1),
  live as (
    select q.provider_id, coalesce(el.n, 0) eligible, security.fc_provider_tier_v1(q.provider_id) tier,
           exists (select 1 from pipeline.intake_evidence_pilot p where p.provider_id = q.provider_id) pilot
      from pipeline.provider_intake_evidence_queue q left join elig el on el.provider_id = q.provider_id where q.state = 'queued')
  update pipeline.provider_intake_evidence_queue q
     set priority = case when l.pilot then 1000000 else 0 end + (3 - least(l.tier, 3)) * 100000 + least(l.eligible, 99999)::int,  -- fixed: brief §5.6 hint, pilot first
         state = case when l.eligible = 0 then 'done' else q.state end,
         outcome = case when l.eligible = 0 then 'no_eligible_courses' else q.outcome end, updated_at = now()
    from live l where q.provider_id = l.provider_id
     and (q.priority is distinct from case when l.pilot then 1000000 else 0 end + (3 - least(l.tier, 3)) * 100000 + least(l.eligible, 99999)::int or l.eligible = 0);
  get diagnostics v_prio = row_count;
  v_reaped := security.intake_evidence_reap_v1();
  for ev in select * from pipeline.intake_evidence_events where processed_at is null order by created_at limit 50 for update skip locked loop  -- fixed: one tick's share
    v_res := null;
    if ev.evidence_kind = 'blanket_rule' and ev.proposal_id is not null
       and exists (select 1 from pipeline.intake_offering_proposals p where p.id = ev.proposal_id and p.status = 'approved') then
      v_res := security.intake_offering_apply_v1(ev.proposal_id);
      update pipeline.provider_intake_evidence_queue set state = 'done', outcome = 'rule_applied', updated_at = now() where provider_id = ev.provider_id;
    elsif ev.evidence_kind = 'blanket_rule' and ev.proposal_id is not null
       and exists (select 1 from pipeline.intake_offering_proposals p where p.id = ev.proposal_id and p.status = 'proposed') then
      continue;  -- waits for the Platform Admin's decision
    elsif ev.evidence_kind = 'calendar_extraction' then
      v_res := jsonb_build_object('handed_to', 'calendar planner (security.semester_intake_plan_v1)');
    else
      v_res := jsonb_build_object('recorded', 'location only; course-level extractor out of scope (brief §10)');
    end if;
    update pipeline.intake_evidence_events set processed_at = now(), result = v_res where event_id = ev.event_id;
    v_released := v_released + 1;
  end loop;
  return jsonb_build_object('priority_refreshed', v_prio, 'reaped', v_reaped, 'released', v_released);
end $function$;

create or replace function security.intake_evidence_fire_v1()
returns bigint language plpgsql security definer set search_path = '' as $function$
begin
  if not exists (select 1 from pipeline.provider_intake_evidence_queue q where q.state = 'queued' and (q.next_eligible_at is null or q.next_eligible_at <= now())) then
    return null;
  end if;
  return pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'intake_evidence_probe'));
end $function$;

-- worker reads: claims up to probe_per_call providers and lists their stored documents ($0 stage A)
create or replace function public.svc_intake_evidence_next_v1(p_worker text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare v_out jsonb := '[]'::jsonb; c record; v_docs jsonb; v_left numeric; v_n int := security.pipeline_num_v1('intake_evidence.probe_per_call', 4)::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  v_left := security.pipeline_num_v1('intake_evidence.fc_credits_day', 60)
            - (select coalesce(sum(r.fc_credits), 0) from pipeline.intake_evidence_runs r
                where r.created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne');
  for i in 1 .. greatest(1, least(v_n, 20)) loop  -- fixed: the setting's maximum
    select * into c from security.intake_evidence_claim_v1(null);
    exit when c.o_provider_id is null;
    select coalesce(jsonb_agg(d order by d->>'rank'), '[]'::jsonb) into v_docs from (
      select jsonb_build_object('url', s.url, 'storage_path', a.storage_path, 'sha256', a.content_hash, 'kind', s.kind, 'evidence_id', a.id, 'rank', s.rank::text) d
        from pipeline.provider_fact_sources s join pipeline.evidence_artifacts a on a.id = s.evidence_id
       where s.provider_id = c.o_provider_id and s.kind in ('intake_calendar', 'english_policy') and a.storage_path is not null
         and s.status in ('read', 'parsed', 'no_values')
       order by case s.kind when 'intake_calendar' then 0 else 1 end, s.rank
       limit security.pipeline_num_v1('intake_evidence.stage_a_docs', 6)::int) z;
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'provider_id', c.o_provider_id, 'fencing', c.o_fencing, 'tier', c.o_tier,
      'paid_allowed', c.o_paid_allowed and v_left >= 3, 'fc_credits_left', greatest(v_left, 0),  -- fixed: one search and two scrapes
      'name', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = c.o_provider_id),
      'website', (select p.website from catalogue.providers p where p.id = c.o_provider_id),
      'country', (select k.iso_alpha2 from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = c.o_provider_id),
      'docs', v_docs));
  end loop;
  return jsonb_build_object('items', v_out, 'worker', p_worker);
end $function$;

create or replace function public.svc_intake_evidence_heartbeat_v1(p_provider_id uuid, p_fencing int)
returns boolean language plpgsql volatile security definer set search_path = '' as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  return security.intake_evidence_heartbeat_v1(p_provider_id, p_fencing);
end $function$;

-- fenced completion (brief §5.8): result, queue transition, evidence, sources, proposals and event in one transaction
create or replace function public.svc_intake_evidence_record_v1(p_payload jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare v_prov uuid := (p_payload->>'provider_id')::uuid; v_fence int := (p_payload->>'fencing')::int; v_n int;
        v_outcome text := coalesce(p_payload->>'outcome', 'location_not_found'); v_reason text := coalesce(p_payload->>'reason_code', v_outcome);
        v_loc text := coalesce(p_payload->>'evidence_location', 'unknown'); v_cc text; s jsonb; pg jsonb; v_ev uuid; v_prop uuid; v_props int := 0;
        v_art text; v_revisit int := security.pipeline_num_v1('intake_evidence.revisit_days', 30)::int; v_hash text; v_ev_map jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if v_loc not in ('unknown','provider_calendar','apply_tab','admissions_page','handbook','admission_centre','provider_direct','true_terminal') then v_loc := 'unknown'; end if;
  update pipeline.provider_intake_evidence_queue q set updated_at = now()
   where q.provider_id = v_prov and q.fencing_generation = v_fence and q.state = 'leased';
  get diagnostics v_n = row_count;
  if v_n = 0 then  -- the lease was lost: the result is discarded, only the refusal is recorded
    insert into pipeline.intake_evidence_runs (provider_id, fencing, worker, outcome, reason_code, fc_credits, ms, detail)
    values (v_prov, coalesce(v_fence, -1), left(p_payload->>'worker', 80), 'discarded', 'fencing_rejected', coalesce((p_payload->>'fc_credits')::numeric, 0),
            (p_payload->>'ms')::int, jsonb_build_object('wanted_outcome', v_outcome));
    return jsonb_build_object('ok', false, 'code', 'STALE_CLAIM');
  end if;
  select k.iso_alpha2 into v_cc from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = v_prov;
  -- pages fetched by the probe become evidence
  for pg in select x from jsonb_array_elements(coalesce(p_payload->'pages', '[]'::jsonb)) x loop
    if nullif(pg->>'storage_path', '') is not null and pg->>'via' = 'firecrawl' then
      insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
      values (v_prov, security.coverage_sweep_source(v_prov), 'intake_evidence_page', pg->>'url', pg->>'storage_path', pg->>'sha256', 'text/markdown', now(),
              jsonb_build_object('s1534', true, 'via', pg->>'via', 'title', left(pg->>'title', 200)))
      returning id into v_ev;
      v_ev_map := v_ev_map || jsonb_build_object(pg->>'url', v_ev);
    elsif nullif(pg->>'evidence_id', '') is not null then
      v_ev_map := v_ev_map || jsonb_build_object(pg->>'url', pg->>'evidence_id');
    end if;
  end loop;
  -- statements with an explicit scope become proposals (brief §7.3)
  for s in select x from jsonb_array_elements(coalesce(p_payload->'statements', '[]'::jsonb)) x loop
    continue when coalesce(jsonb_array_length(s->'periods'), 0) = 0 or coalesce(jsonb_array_length(s->'levels'), 0) = 0
              or coalesce(btrim(s->>'quote'), '') = '' or coalesce(btrim(s->>'url'), '') = '' or (s->>'audience') not in ('international', 'all');
    v_ev := nullif(v_ev_map->>(s->>'url'), '')::uuid;
    continue when v_ev is null;
    v_hash := encode(extensions.digest(convert_to(coalesce(s->>'quote', '') || '|' || coalesce((s->'periods')::text, '') || '|' || coalesce((s->'levels')::text, ''), 'UTF8'), 'sha256'), 'hex');
    insert into pipeline.intake_offering_proposals (provider_id, url, evidence_id, content_hash, proposal)
    values (v_prov, s->>'url', v_ev, v_hash,
            jsonb_build_object('quote', s->>'quote', 'periods', s->'periods', 'levels', s->'levels', 'audience', s->>'audience', 'campus', s->'campus',
                               'evidence_id', v_ev, 'url', s->>'url', 'location', v_loc, 'title', left(s->>'title', 200)))
    on conflict (provider_id, content_hash) do nothing
    returning id into v_prop;
    if v_prop is not null then
      v_props := v_props + 1;
      insert into pipeline.intake_evidence_events (provider_id, evidence_kind, artefact_ref, proposal_id) values (v_prov, 'blanket_rule', s->>'url', v_prop);
      v_art := coalesce(v_art, v_ev::text);
    end if;
  end loop;
  if v_outcome = 'location_found' and v_props = 0 and v_loc in ('apply_tab', 'admission_centre') then
    insert into pipeline.intake_evidence_events (provider_id, evidence_kind, artefact_ref)
    values (v_prov, case when v_loc = 'apply_tab' then 'apply_tab_parse' else 'admission_centre_record' end, p_payload->>'artefact_url');
  end if;
  update pipeline.provider_intake_evidence_queue q
     set state = case when v_outcome = 'HELD:BUDGET_GATE' then 'blocked' when v_reason in ('http_429_or_timeout', 'build_or_ci_error') then 'queued' else 'done' end,
         outcome = case when v_props > 0 then 'proposed' else v_outcome end,
         evidence_location = case when v_loc <> 'unknown' then v_loc else q.evidence_location end,
         artefact_ref = coalesce(v_art, nullif(p_payload->>'artefact_url', ''), q.artefact_ref),
         next_eligible_at = case when v_reason in ('http_429_or_timeout', 'build_or_ci_error') then now() + interval '30 minutes'  -- fixed: transient retry wait
                                 when v_outcome = 'location_not_found' then now() + make_interval(days => v_revisit) else null end,
         leased_until = null, updated_at = now()
   where q.provider_id = v_prov and q.fencing_generation = v_fence;
  insert into pipeline.intake_evidence_runs (provider_id, fencing, worker, outcome, reason_code, evidence_location, docs_read, statements, proposals, fc_credits, ai_usd, ms, detail)
  values (v_prov, v_fence, left(p_payload->>'worker', 80), case when v_props > 0 then 'proposed' else v_outcome end, v_reason, v_loc,
          coalesce((p_payload->>'docs_read')::int, 0), coalesce(jsonb_array_length(p_payload->'statements'), 0), v_props,
          coalesce((p_payload->>'fc_credits')::numeric, 0), 0, (p_payload->>'ms')::int,
          jsonb_strip_nulls(jsonb_build_object('error', left(p_payload->>'error', 500), 'pages', (select jsonb_agg(jsonb_build_object('url', x->>'url', 'via', x->>'via', 'http', x->'http'))
                                                                                         from jsonb_array_elements(coalesce(p_payload->'pages', '[]'::jsonb)) x),
                                               'unscoped', p_payload->'unscoped')));
  return jsonb_build_object('ok', true, 'proposals', v_props);
end $function$;

-- 6. apply step
create or replace function security.intake_offering_apply_v1(p_proposal uuid)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare x pipeline.intake_offering_proposals%rowtype; c record; v_ev pipeline.evidence_artifacts%rowtype; v_levels text[]; v_hold jsonb;
        v_labels text[]; v_out text; v_n jsonb := '{}'::jsonb; v_review uuid; v_courses uuid[] := '{}'; v_pct numeric := security.pipeline_num_v1('intake_evidence.audit_sample_pct', 5);
begin
  select * into x from pipeline.intake_offering_proposals where id = p_proposal;
  if x.id is null or x.status <> 'approved' then return jsonb_build_object('ok', false, 'reason', 'not an approved intake_offering proposal'); end if;
  select * into v_ev from pipeline.evidence_artifacts where id = x.evidence_id;
  v_labels := array(select jsonb_array_elements_text(x.proposal->'periods'));
  v_levels := array(select distinct l from jsonb_array_elements_text(x.proposal->'levels') z(v)
                    cross join lateral unnest(case z.v when 'undergraduate' then array['AS','BA','BH'] when 'postgraduate' then array['GC','GD','MA','MC','ME','PD']
                                                       when 'all' then array['AS','BA','BH','GC','GD','MA','MC','ME','PD'] else array[]::text[] end) l);
  v_hold := coalesce(security.toolset_setting('pipeline', 'intake_dates.nearest_start_hold_levels'), '[]'::jsonb);
  for c in select co.id, l.short_code, l.code from catalogue.courses co left join ref.study_levels l on l.id = co.study_level_id
            where co.provider_id = x.provider_id and co.lifecycle_status = 'active' order by co.id loop
    v_out := case
      when exists (select 1 from pipeline.intake_offering_decisions d where d.proposal_id = p_proposal and d.course_id = c.id) then null
      when c.short_code in ('MR', 'DR') or v_hold ? coalesce(c.code, '') then 'held_level'
      when c.short_code is null or not (c.short_code = any (v_levels)) then 'out_of_scope'
      when exists (select 1 from catalogue.course_intakes ci where ci.course_id = c.id and ci.status = 'active') then 'has_intake'
      when exists (select 1 from pipeline.field_enrich_items e where e.course_id = c.id and e.field = 'intakes' and e.state = 'skipped'
                     and e.reason ilike '%names no start month%') then 'course_level_exception'
      else 'candidate' end;
    continue when v_out is null;
    if v_out = 'candidate' then
      if security.mdg_field_locked_v1('course', c.id, 'intakes') then v_out := 'locked';
      else
        begin
          perform security.coverage_apply_course_v1(c.id, security.coverage_sweep_source(x.provider_id), v_ev.id, v_ev.source_url, coalesce(v_ev.content_hash, x.content_hash),
            jsonb_build_object('intakes', (select jsonb_agg(jsonb_build_object('intake_label', lbl, 'source_intake_key', 'offering:' || p_proposal || ':' || c.id || ':' || lower(replace(lbl, ' ', '_'))))
                                             from unnest(v_labels) lbl)));
          v_out := 'admitted'; v_courses := v_courses || c.id;
        exception when others then v_out := 'refused';
          insert into pipeline.intake_offering_decisions (proposal_id, course_id, provider_id, outcome, labels, evidence_id, reason)
          values (p_proposal, c.id, x.provider_id, 'refused', v_labels, x.evidence_id, left(sqlerrm, 300)) on conflict do nothing;
          v_n := jsonb_set(v_n, array[v_out], to_jsonb(coalesce((v_n->>v_out)::int, 0) + 1));
          continue;
        end;
      end if;
    end if;
    v_review := null;
    if v_out = 'admitted' and v_pct > 0 and (abs(hashtextextended(c.id::text || p_proposal::text, 0)) % 10000) < v_pct * 100 then
      insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
      values ('course', c.id, 'intakes', x.evidence_id, null, to_jsonb(v_labels),
              jsonb_build_object('rule', 'provider-offering-v1', 'proposal_id', p_proposal, 'quote', x.proposal->>'quote', 'url', x.url),
              jsonb_build_object('audit_sample', true, 'admitted', true), 'pending', 'Audit sample of a provider-wide offering rule admission (5%)',
              'CF-247 s1534 (brief §7.4)')
      returning id into v_review;
    end if;
    insert into pipeline.intake_offering_decisions (proposal_id, course_id, provider_id, outcome, labels, evidence_id, reason, audit_review_id)
    values (p_proposal, c.id, x.provider_id, v_out, case when v_out = 'admitted' then v_labels else '{}' end, x.evidence_id, null, v_review)
    on conflict do nothing;
    v_n := jsonb_set(v_n, array[v_out], to_jsonb(coalesce((v_n->>v_out)::int, 0) + 1));
  end loop;
  if cardinality(v_courses) > 0 then
    insert into search.enrichment_source_gates(projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
    select 'courses', 'course_intake', security.coverage_sweep_source(x.provider_id), 'approved', 'CF-247 s1534 (provider-wide offering rule ' || p_proposal || ')', now(), now(), now()
     where not exists (select 1 from search.enrichment_source_gates g where g.projection_code = 'courses' and g.domain_code = 'course_intake'
                         and g.source_id = security.coverage_sweep_source(x.provider_id));
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
  end if;
  update pipeline.intake_offering_proposals set apply_summary = v_n, updated_at = now() where id = p_proposal;
  return jsonb_build_object('ok', true) || v_n;
end $function$;

-- 7. the Platform Admin's decision on a start rule (audited like admin_provider_policy_decide); approval applies the rule at once
create or replace function public.admin_intake_offering_decide_v1(p_id uuid, p_action text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare x pipeline.intake_offering_proposals%rowtype; v jsonb := '{}'::jsonb;
begin
  if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;
  if p_action not in ('approve', 'reject') then raise exception 'action must be approve or reject'; end if;
  select * into x from pipeline.intake_offering_proposals where id = p_id for update;
  if x.id is null then raise exception 'proposal not found'; end if;
  if x.status <> 'proposed' then raise exception 'already decided or not a proposal (%)', x.status; end if;
  update pipeline.intake_offering_proposals set status = case when p_action = 'approve' then 'approved' else 'rejected' end,
         decided_by = auth.uid(), decided_at = now(), decision_note = left(p_note, 500), updated_at = now() where id = p_id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('policies', p_action, 'intake_offering: ' || x.url, jsonb_build_object('decision', 'CF-247 s1534 (course start rule)', 'proposal_id', x.id, 'provider_id', x.provider_id), auth.uid());
  if p_action = 'approve' then
    -- one approved start rule per university: its other waiting rules are closed
    update pipeline.intake_offering_proposals set status = 'superseded', decided_at = now(), updated_at = now(),
           decision_note = 'Closed: another start rule for this university was approved (' || x.url || ')'
     where provider_id = x.provider_id and status = 'proposed' and id <> x.id;
    v := jsonb_build_object('applied', security.intake_offering_apply_v1(p_id));
    update pipeline.intake_evidence_events set processed_at = now(), result = v where proposal_id = p_id and processed_at is null;
    update pipeline.provider_intake_evidence_queue set state = 'done', outcome = 'rule_applied', updated_at = now() where provider_id = x.provider_id;
  else
    update pipeline.intake_evidence_events set processed_at = now(), result = jsonb_build_object('rejected', true) where proposal_id = p_id and processed_at is null;
  end if;
  return jsonb_build_object('status', case when p_action = 'approve' then 'approved' else 'rejected' end) || v;
end $function$;
revoke execute on function public.admin_intake_offering_decide_v1(uuid, text, text) from public, anon;
grant execute on function public.admin_intake_offering_decide_v1(uuid, text, text) to authenticated;

-- Provider policies › Course start rules: the offering proposals with what approval would add (read only)
create or replace function public.admin_intake_offering_rules_read_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_hold jsonb := coalesce(security.toolset_setting('pipeline', 'intake_dates.nearest_start_hold_levels'), '[]'::jsonb);
begin
  if auth.uid() is null or security.current_role_rank() < 4 then raise exception 'Pipeline Operator role required' using errcode = '42501'; end if;
  return jsonb_build_object('can_decide', security.current_role_rank() >= 6, 'rules', (select coalesce(jsonb_agg(jsonb_build_object(
      'id', x.id, 'provider_id', x.provider_id, 'provider', coalesce(p.display_name, p.canonical_name), 'country', k.iso_alpha2, 'url', x.url,
      'quote', x.proposal->>'quote', 'periods', x.proposal->'periods', 'levels', x.proposal->'levels', 'audience', x.proposal->>'audience',
      'campus', x.proposal->'campus', 'location', x.proposal->>'location', 'evidence_id', x.evidence_id, 'status', x.status,
      'created_at', x.created_at, 'decided_at', x.decided_at, 'apply_summary', x.apply_summary,
      'plan', jsonb_build_object('write', (select count(*) from catalogue.courses co left join ref.study_levels l on l.id = co.study_level_id
          where co.provider_id = x.provider_id and co.lifecycle_status = 'active' and l.short_code not in ('MR', 'DR') and not (v_hold ? coalesce(l.code, ''))
            and l.short_code = any (array(select distinct lv from jsonb_array_elements_text(x.proposal->'levels') z(v)
                  cross join lateral unnest(case z.v when 'undergraduate' then array['AS','BA','BH'] when 'postgraduate' then array['GC','GD','MA','MC','ME','PD']
                                                     when 'all' then array['AS','BA','BH','GC','GD','MA','MC','ME','PD'] else array[]::text[] end) lv))
            and not exists (select 1 from catalogue.course_intakes ci where ci.course_id = co.id and ci.status = 'active')
            and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = co.id and m.field in ('intakes', 'all')))))
      order by case x.status when 'proposed' then 0 else 1 end, x.created_at desc), '[]'::jsonb)
    from pipeline.intake_offering_proposals x join catalogue.providers p on p.id = x.provider_id left join ref.countries k on k.id = p.country_id));
end $function$;
revoke execute on function public.admin_intake_offering_rules_read_v1() from public, anon;
grant execute on function public.admin_intake_offering_rules_read_v1() to authenticated;

-- lanes on the existing coverage-lane dispatcher (no cron job)
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('intake-evidence-tick', 'worker_lane', 'intake-evidence-tick', 'select security.intake_evidence_tick_v1()', md5('select security.intake_evidence_tick_v1()'),
        '*/5 * * * *', 60, true, 'live', 8000, 5000, false, 'S1-Build',
        'CF-247 s1534: missing intakes evidence queue tick (priority, reaper, event release); no pg_cron job'),
       ('intake-evidence-probe', 'worker_lane', 'intake-evidence-probe', 'select security.intake_evidence_fire_v1()', md5('select security.intake_evidence_fire_v1()'),
        '*/2 * * * *', 60, true, 'live', 2000, 300, false, 'S1-Build',
        'CF-247 s1534: coverage-sweep intake_evidence_probe (stored documents first; Firecrawl tier 0 and 1 only; no AI); starts only when a provider is due; no pg_cron job')
on conflict (lane_code) do nothing;

revoke execute on function security.absence_class_v1(uuid, text, text), security.intakes_absence_summary_v1(), security.intake_evidence_reap_v1(),
  security.intake_evidence_claim_v1(int), security.intake_evidence_heartbeat_v1(uuid, int), security.intake_evidence_tick_v1(), security.intake_evidence_fire_v1(),
  security.intake_offering_apply_v1(uuid) from public, anon, authenticated;
revoke execute on function public.svc_intake_evidence_next_v1(text), public.svc_intake_evidence_heartbeat_v1(uuid, int), public.svc_intake_evidence_record_v1(jsonb) from public, anon, authenticated;
grant execute on function public.svc_intake_evidence_next_v1(text), public.svc_intake_evidence_heartbeat_v1(uuid, int), public.svc_intake_evidence_record_v1(jsonb) to service_role;
revoke execute on function public.admin_intakes_absence_summary_v1() from public, anon;
grant execute on function public.admin_intakes_absence_summary_v1() to authenticated;
alter table pipeline.provider_intake_evidence_queue enable row level security;
alter table pipeline.intake_evidence_events enable row level security;
alter table pipeline.intake_evidence_runs enable row level security;
alter table pipeline.intake_evidence_pilot enable row level security;
alter table pipeline.intake_offering_decisions enable row level security;
alter table pipeline.intake_offering_proposals enable row level security;
revoke all on pipeline.provider_intake_evidence_queue, pipeline.intake_evidence_events, pipeline.intake_evidence_runs, pipeline.intake_evidence_pilot,
  pipeline.intake_offering_decisions, pipeline.intake_offering_proposals, pipeline.intakes_absence_classes from anon, authenticated;

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record; q record; v_pilot int;
begin
  select * into b from s1534_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then raise exception 'post-check: consumer API changed: %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job) <> b.cron_rows or (select count(*) from cron.job where active) <> b.cron_active then raise exception 'post-check: cron changed'; end if;
  if (select count(*) from catalogue.course_intakes) <> b.intakes then raise exception 'post-check: intakes changed by the migration'; end if;
  if (select count(*) from pipeline.course_intake_dates) <> b.decision_log then raise exception 'post-check: the decision log was written'; end if;
  select count(*) filter (where state = 'queued') queued, count(*) filter (where state = 'blocked') blocked, count(*) n into q from pipeline.provider_intake_evidence_queue;
  if q.n = 0 then raise exception 'post-check: the queue was not seeded'; end if;
  select count(*) into v_pilot from pipeline.intake_evidence_pilot p join pipeline.provider_intake_evidence_queue x on x.provider_id = p.provider_id and x.state = 'queued';
  if v_pilot <> 15 then raise exception 'post-check: % of 15 pilot providers queued', v_pilot; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'security' and p.proname in ('absence_class_v1', 'intakes_absence_summary_v1', 'intake_evidence_claim_v1', 'intake_evidence_reap_v1')
                and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'post-check: a security function is executable by anon or authenticated';
  end if;
  if not (select coalesce('security_invoker=true' = any (c.reloptions), false) from pg_class c where c.oid = 'pipeline.intakes_absence_classes'::regclass) then
    raise exception 'post-check: the view is not security_invoker';
  end if;
  raise notice 's1534: queue % (% queued, % blocked); pilot 15 queued', q.n, q.queued, q.blocked;
end $post$;
