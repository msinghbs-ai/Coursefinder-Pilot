-- CF-247 PR I "UniFinder runner in the reader container". APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:27 AEDT (RULE 0), relayed in
-- COORD-20261210-1530-APPROVED-UFR; start confirmed by COORD-S1 (COORD-20261210-1655-PR-I); design answers S2-20261210-1705-BUILD; sample rules
-- Platform Admin 15:29 (COORD-20261210-1535-SAMPLES). Generic engine work: no university, course, address, pattern, amount, date or prompt wording is
-- written here (RULE 0.5, 0.7). Design: admin docs/platform/globaled-pim/v7.2/UNIFINDER-RUNNER.md.
--
-- 1. pipeline.unifinder_prompts: the governed UniFinder prompt (versions; one active), set by COORD with security.unifinder_prompt_set_v1 and read by
--    its SHA-256 (Q1: the shadow registry stays as it is, s553). Until a prompt is set the runner does nothing (no spend).
-- 2. The runner (rollup target unifinder-runner, catalogued; no cron job): security.unifinder_run_v1 picks universities with open gaps per field,
--    largest first (security.unifinder_candidates_v1), skipping a field whose active mapping stands and whose open gaps all carry a recorded decision, and
--    a university run within unifinder.retry_hours unless its cause changed (security.gap_cause_changed_at_v1). For each it chooses stored own-site page
--    texts by the sample rules (security.field_sample_pick_v1: recorded exceptions and pages that failed before left out, stratified by study level,
--    make-up recorded), and submits one reader job of route unifinder_v1 whose signed settings carry the lane (governed route model, prompt and SHA-256,
--    sizes and caps) and each university's bundle (security.unifinder_settings_v1). The reader-burst Worker calls the gateway lane /v1/unifinder-author.
-- 3. Each answer is checked here (security.unifinder_record_v1, by trigger): a block for the run's field only; rule proposals only for registered keys
--    of that field (or all), values of the key's kind (patterns that compile), each with a quote printed on one of the run's stored page texts; calendar
--    proposals are logged only (never calendar_decision_record_v1). A valid proposal is saved ONLY as a draft mapping through
--    security.uni_adapter_mapping_save_v1, with the rules inside the draft's own rules block (Q2: live only once it qualifies and autoswitch switches it
--    on; no reader_rule_set_v1 write). The existing requalify workflow qualifies the draft; autoswitch (D72) decides switch-on. Nothing writes catalogue
--    values, admits rows or calls D74. Every run is logged (pipeline.unifinder_runs and admin_control_events, area unifinder) with its spend.
-- 4. Q3: security.uni_adapter_mapping_qualify_v2's sample_only sample follows the same sample rules (guarded edit), and records its make-up.
-- 5. pipeline.reader_jobs.reader_jobs_route_check gains unifinder_v1 by the Platform Admin's paste file (admin docs/paste/PASTE-20261210-unifinder-route.sql);
--    until then the runner reports ROUTE_NOT_ENABLED and submits nothing.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 17:15 AEDT); each edit point is found exactly once. G1: one catalogued rollup target
-- (cron count unchanged). G2: unifinder.* settings. G3: no consumer object. Spend: per call, per university and per day caps (settings) plus the gateway
-- daily cap. Nothing dropped.
-- live md5 before: public.svc_ondemand_submit_v1 c34765c3efd810be75c9ee2a9d933a75; security.reader_job_open_v2 926ef86239246e4b6d7d8ba1e7acb2c0;
--   pipeline.reader_route_domains_v1 15215a0f0c645858b90698f912f32770; security.uni_adapter_mapping_qualify_v2 9788ed5d68c915c7c7a98160181d5207.
-- Replaces: public.svc_ondemand_submit_v1, security.reader_job_open_v2, pipeline.reader_route_domains_v1 (accept route unifinder_v1),
--   security.uni_adapter_mapping_qualify_v2 (sample rules on its sample_only sample); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- G2
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'unifinder.universities_per_run', 'UniFinder: universities per run', 'Each run of the UniFinder runner authors for at most this many universities.',
  'number', to_jsonb(3), 1, 50, 'universities', 'UniFinder', 'security.unifinder_run_v1', 3720, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.calls_per_university', 'UniFinder: model calls per university per run', 'Each university gets at most this many authoring calls (one field each) in a run.',
  'number', to_jsonb(1), 1, 5, 'calls', 'UniFinder', 'security.unifinder_run_v1', 3721, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.daily_cap_usd', 'UniFinder: daily spend cap', 'The runner starts no new call once the day''s recorded UniFinder spend (Melbourne day) reaches this; the gateway''s own daily cap applies as well.',
  'number', to_jsonb(2), 0, 50, 'USD', 'UniFinder', 'security.unifinder_run_v1', 3722, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.cap_usd_per_call', 'UniFinder: ceiling per call', 'A call whose priced ceiling is above this is refused by the gateway before it runs.',
  'number', to_jsonb(0.05), 0.001, 1, 'USD', 'UniFinder', 'security.unifinder_lane_v1', 3723, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.retry_hours', 'UniFinder: hours before a university is authored again', 'A university and field run within this many hours is skipped unless what it depends on changed since.',
  'number', to_jsonb(24), 1, 720, 'hours', 'UniFinder', 'security.unifinder_candidates_v1', 3724, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.page_chars', 'UniFinder: characters of each stored page text sent', 'Each stored page text sent to the model is cut to this many characters.',
  'number', to_jsonb(12000), 1000, 60000, 'characters', 'UniFinder', 'security.unifinder_settings_v1', 3725, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.sample_pages', 'UniFinder: stored pages per call', 'Each authoring call reads at most this many stored pages, chosen by the sample rules.',
  'number', to_jsonb(12), 1, 40, 'pages', 'UniFinder', 'security.unifinder_run_v1', 3726, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)'),
 ('pipeline', 'unifinder.max_tokens', 'UniFinder: answer limit', 'The longest answer the model may give for one authoring call.',
  'number', to_jsonb(4000), 500, 8000, 'tokens', 'UniFinder', 'security.unifinder_lane_v1', 3727, 'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27)')
on conflict (toolset_key, key) do nothing;

-- 1. the governed UniFinder prompt
create table if not exists pipeline.unifinder_prompts (
  version integer primary key,
  text text not null check (length(btrim(text)) > 0),
  sha256 text not null,
  active boolean not null default false,
  reason text not null,
  created_by text not null default current_user,
  created_at timestamptz not null default now()
);
comment on table pipeline.unifinder_prompts is 'CF-247 PR I: the governed UniFinder authoring prompt (one active version), set with security.unifinder_prompt_set_v1 and sent to the gateway with its SHA-256; a new wording is a new version.';
create unique index if not exists unifinder_prompts_one_active on pipeline.unifinder_prompts (active) where active;
revoke all on pipeline.unifinder_prompts from public, anon, authenticated;

create or replace function security.unifinder_prompt_set_v1(p_text text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v int; s text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_text, ''))) = 0 or length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: the prompt text and a reason are required' using errcode = '22023'; end if;
  s := encode(sha256(convert_to(p_text, 'UTF8')), 'hex');
  perform pg_advisory_xact_lock(hashtext('unifinder_prompt'));
  update pipeline.unifinder_prompts set active = false where active;
  select coalesce(max(version), 0) + 1 into v from pipeline.unifinder_prompts;
  insert into pipeline.unifinder_prompts(version, text, sha256, active, reason, created_by)
  values (v, p_text, s, true, btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user));
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'prompt_set', 'unifinder_prompts:' || v, jsonb_build_object('version', v, 'sha256', s, 'reason', btrim(p_reason), 'reverse', 'set the earlier version again'));
  return jsonb_build_object('version', v, 'sha256', s);
end $fn$;
comment on function security.unifinder_prompt_set_v1(text, text) is 'CF-247 PR I: sets a new active version of the governed UniFinder prompt, with a reason, logged.';
revoke all on function security.unifinder_prompt_set_v1(text, text) from public, anon, authenticated;

-- the runs
create table if not exists pipeline.unifinder_runs (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  field text not null check (field in ('fees', 'intakes', 'english', 'entry', 'scholarships')),
  anchor_evidence_id uuid not null,
  pages jsonb not null default '[]'::jsonb,
  sample jsonb not null default '{}'::jsonb,
  base_version integer,
  job_id uuid,
  state text not null default 'submitting' check (state in ('submitting', 'submitted', 'failed', 'no_proposal', 'draft_saved', 'save_refused', 'refused')),
  draft_version integer,
  result jsonb,
  cost_usd numeric not null default 0,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
comment on table pipeline.unifinder_runs is 'CF-247 PR I: one UniFinder authoring call per row (university, field, the stored pages it read and their sample make-up, the job, the outcome, the draft version saved and the spend).';
create index if not exists unifinder_runs_anchor_idx on pipeline.unifinder_runs (anchor_evidence_id, state);
create index if not exists unifinder_runs_provider_field_idx on pipeline.unifinder_runs (provider_id, field, created_at desc);
revoke all on pipeline.unifinder_runs from public, anon, authenticated;

-- the sample rules for any field (Platform Admin 10 Dec 2026 15:29): recorded exceptions and pages that failed before left out, stratified by study level
-- (mapping.sample_provider_level_share for provider-level pages, the rest by the university's active courses per level), the make-up returned
create or replace function security.field_sample_pick_v1(p_provider uuid, p_fields text[], p_candidates uuid[], p_failed uuid[], p_size integer)
returns jsonb language sql stable security definer set search_path = '' as $fn$
  with f as (select array_cat(p_fields, case when 'entry' = any (p_fields) then array['entry_requirements'] else '{}'::text[] end) names),
  n as (select greatest(coalesce(p_size, 1), 1) size, least(greatest(security.pipeline_num_v1('mapping.sample_provider_level_share', 0.5), 0), 1) share),
  src as (
    select e.id evidence_id,
           coalesce((select c.id from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider),
                    (select min(cp.course_id::text)::uuid from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound'
                      having count(distinct cp.course_id) = 1)) course_id
      from pipeline.evidence_artifacts e where e.id = any (coalesce(p_candidates, '{}'::uuid[]))),
  tagged as (
    select src.*, l.code level_code,
           case
             when src.course_id is not null and (not exists (select from catalogue.courses c where c.id = src.course_id and c.lifecycle_status = 'active')
                  or exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = src.course_id::text and x.state = 'raised'
                               and x.reason_code = 'not_offered')) then 'not_offered'
             -- a course is left out only when it is an exception for every field the sample is for
             when src.course_id is not null and not exists (select from unnest(p_fields) pf
                  where not exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = src.course_id::text and x.state = 'raised'
                                      and (x.field = pf or (pf = 'entry' and x.field = 'entry_requirements')))) then 'layer4_item'
             when src.course_id is not null and not exists (select from unnest(p_fields) pf
                  where not exists (select from pipeline.course_field_absence a where a.course_id = src.course_id and a.resolved_at is null
                                      and (a.field = pf or (pf = 'entry' and a.field = 'entry_requirements'))
                                      and a.absence_class in ('not_on_this_page', 'explicitly_not_stated', 'not_published_for_year'))) then 'absent_on_page'
             when src.evidence_id = any (coalesce(p_failed, '{}'::uuid[])) then 'failed_before'
           end excluded
      from src left join catalogue.courses c on c.id = src.course_id left join ref.study_levels l on l.id = c.study_level_id),
  ok as (select t.*, coalesce(t.level_code, case when t.course_id is null then 'provider_level' else 'level_unknown' end) stratum from tagged t where t.excluded is null),
  weights as (
    select ok.stratum, case when ok.stratum = 'provider_level' then null
                            else (select count(*) from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id
                                   where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.code = ok.stratum) end w
      from ok group by ok.stratum),
  quota as (
    select w.stratum,
           case when w.stratum = 'provider_level' then ceil((select size from n) * (select share from n))::int
                else greatest(1, floor(((select size from n) - case when exists (select from weights where stratum = 'provider_level')
                                                                  then ceil((select size from n) * (select share from n))::int else 0 end)
                                       * coalesce(w.w, 0)::numeric / nullif((select sum(coalesce(w2.w, 0)) from weights w2 where w2.stratum <> 'provider_level'), 0)))::int end q
      from weights w),
  ranked as (select ok.*, row_number() over (partition by ok.stratum order by md5(ok.evidence_id::text)) rn,
                    row_number() over (order by md5(ok.evidence_id::text)) gn from ok),
  first_pick as (select r.* from ranked r join quota q on q.stratum = r.stratum where r.rn <= coalesce(q.q, 0)),
  pick as (
    select x.* from (
      select fp.evidence_id, fp.stratum, 0 tier, fp.gn from first_pick fp
      union all
      select r.evidence_id, r.stratum, 1, r.gn from ranked r where r.evidence_id not in (select evidence_id from first_pick)) x
     order by x.tier, x.gn limit (select size from n))
  select jsonb_build_object(
           'fields', to_jsonb(p_fields), 'available', (select count(*) from ok), 'size', (select size from n),
           'pages', coalesce((select jsonb_agg(pick.evidence_id order by pick.evidence_id) from pick), '[]'::jsonb),
           'level_mix', coalesce((select jsonb_object_agg(z.stratum, z.k) from (select stratum, count(*) k from pick group by stratum) z), '{}'::jsonb),
           'excluded', coalesce((select jsonb_object_agg(z.excluded, z.k) from (select excluded, count(*) k from tagged where excluded is not null group by excluded) z), '{}'::jsonb),
           'provider_level_share', (select share from n))
$fn$;
comment on function security.field_sample_pick_v1(uuid, text[], uuid[], uuid[], integer) is
  'CF-247 PR I (sample rules 10 Dec 15:29): picks a sample of stored pages for fields: recorded exceptions (not offered, Layer 4 item, absent on page) and pages that failed before left out, stratified by study level; returns the pages and the make-up.';
revoke all on function security.field_sample_pick_v1(uuid, text[], uuid[], uuid[], integer) from public;

-- the pages that failed an earlier sample_only qualification of the same version (no proven row) on bytes not captured again since
create or replace function security.qualify_failed_pages_v1(p_provider uuid, p_version integer)
returns uuid[] language sql stable security definer set search_path = '' as $fn$
  select coalesce(array_agg(distinct pid::uuid), '{}'::uuid[])
    from pipeline.mapping_module_qualifications q
    cross join lateral jsonb_array_elements_text(case when jsonb_typeof(q.result->'sample_page_ids') = 'array' then q.result->'sample_page_ids' else '[]'::jsonb end) pid
   where q.provider_id = p_provider and q.version = p_version and q.baseline = 'sample_only' and pg_input_is_valid(pid, 'uuid')
     and not exists (select from jsonb_array_elements(case when jsonb_typeof(q.result->'sample') = 'array' then q.result->'sample' else '[]'::jsonb end) s
                      where s->>'evidence_id' = pid and s->>'verdict' in ('ok', 'ok_calendar'))
     and exists (select from pipeline.evidence_artifacts e where e.id = pid::uuid and e.captured_at <= q.saved_at)
$fn$;
comment on function security.qualify_failed_pages_v1(uuid, integer) is 'CF-247 PR I (sample rules 10 Dec 15:29): pages that failed an earlier sample_only qualification of the same mapping version with no proven row, whose stored copy has not been captured again since.';
revoke all on function security.qualify_failed_pages_v1(uuid, integer) from public;

-- 2. the lane: the governed route's model (the same pinned model as the gateway; Q4) and the active governed prompt with its SHA-256
create or replace function security.unifinder_lane_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare v_route jsonb := security.ai_route_v1('engine_pilot'); v_model text := v_route->'models'->0->>'model_identifier'; p record;
begin
  select u.version, u.text, u.sha256 into p from pipeline.unifinder_prompts u where u.active limit 1;
  if v_model is null then return jsonb_build_object('refused', 'UNIFINDER_MODEL_NOT_ROUTED'); end if;
  if p.version is null then return jsonb_build_object('refused', 'UNIFINDER_PROMPT_NOT_SET'); end if;
  if encode(sha256(convert_to(p.text, 'UTF8')), 'hex') <> p.sha256 then return jsonb_build_object('refused', 'UNIFINDER_PROMPT_HASH_MISMATCH'); end if;
  return jsonb_build_object('model', v_model, 'prompt', p.text, 'prompt_sha256', p.sha256, 'prompt_version', 'unifinder_prompts:' || p.version,
    'max_tokens', security.pipeline_num_v1('unifinder.max_tokens', 4000)::int, 'cap_usd', security.pipeline_num_v1('unifinder.cap_usd_per_call', 0.05));
end $fn$;
comment on function security.unifinder_lane_v1() is 'CF-247 PR I: the UniFinder lane of a reader job: the governed route''s first model (the gateway''s pinned model) and the active governed prompt with its SHA-256, with the G2 sizes, or the reason it is refused.';
revoke all on function security.unifinder_lane_v1() from public;

-- the universities and fields to author for, largest gap first
create or replace function security.unifinder_candidates_v1(p_limit integer)
returns table (provider_id uuid, field text, open_gaps bigint)
language sql stable security definer set search_path = '' as $fn$
  with g as (
    select r.provider_id, case when r.module in ('entry', 'entry_requirements') then 'entry' else r.module end field, r.id gap_id
      from pipeline.gap_register r
     where r.state = 'open' and r.scope_kind = 'university' and r.provider_id is not null
       and r.module in ('fees', 'intakes', 'english', 'entry', 'entry_requirements', 'scholarships')),
  per as (
    select g.provider_id, g.field, count(*) open_gaps,
           bool_and(exists (select from pipeline.brain_exception_decisions d where d.gap_id = g.gap_id)) all_decided
      from g group by g.provider_id, g.field)
  select per.provider_id, per.field, per.open_gaps from per
   where not (per.all_decided and exists (select from pipeline.mapping_module_state s where s.provider_id = per.provider_id and s.module = per.field and s.active_version is not null))
     and not exists (select from pipeline.unifinder_runs u where u.provider_id = per.provider_id and u.field = per.field
                       and u.created_at > now() - make_interval(hours => security.pipeline_num_v1('unifinder.retry_hours', 24)::int)
                       and coalesce(security.gap_cause_changed_at_v1(per.provider_id, per.field), '-infinity'::timestamptz) <= u.created_at)
   order by per.open_gaps desc, per.provider_id, per.field
   limit greatest(coalesce(p_limit, 1), 1)
$fn$;
comment on function security.unifinder_candidates_v1(integer) is 'CF-247 PR I: universities and fields with open gaps, largest first; a field whose active mapping stands and whose open gaps all carry a recorded decision is skipped, and so is one run within unifinder.retry_hours unless its cause changed.';
revoke all on function security.unifinder_candidates_v1(integer) from public;

-- the bundle of one run, sent in the job's signed settings for its anchor page
create or replace function security.unifinder_settings_v1(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object('unifinder_by_evidence', coalesce(jsonb_object_agg(r.anchor_evidence_id::text, jsonb_build_object(
           'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'country', c.iso_alpha2, 'field', r.field,
           'current', jsonb_build_object('block', v.mapping->r.field, 'rules', v.mapping->'rules'->r.field, 'version', v.version),
           'rule_keys', (select coalesce(jsonb_agg(jsonb_build_object('field', k.field, 'rule_key', k.rule_key, 'value_kind', k.value_kind, 'help', k.help) order by k.field, k.rule_key), '[]'::jsonb)
                           from pipeline.reader_rule_keys k where k.field = r.field or k.field = 'all' or (r.field = 'entry' and k.field = 'aer')),
           'parts', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', e.id, 'url', e.source_url, 'title', t.output->>'title',
                              'text', left(t.output->>'text', security.pipeline_num_v1('unifinder.page_chars', 12000)::int)) order by e.id), '[]'::jsonb)
                       from jsonb_array_elements_text(r.pages) pid join pipeline.evidence_artifacts e on e.id = pid::uuid
                       join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                                      and x.evidence_sha256 is not distinct from e.content_hash and nullif(x.output->>'text', '') is not null
                                     order by x.recorded_at desc limit 1) t on true))), '{}'::jsonb))
    from pipeline.unifinder_runs r
    join catalogue.providers p on p.id = r.provider_id left join ref.countries c on c.id = p.country_id
    left join lateral (select x.version, x.mapping from pipeline.uni_adapter_mapping_versions x where x.provider_id = r.provider_id and x.state <> 'retired'
                        order by x.version desc limit 1) v on true
   where r.anchor_evidence_id = any (p_ids) and r.state in ('submitting', 'submitted')
$fn$;
comment on function security.unifinder_settings_v1(uuid[]) is 'CF-247 PR I: the per-item bundles of one dispatched chunk of route unifinder_v1 (only that chunk''s universities travel with it): the field, its current mapping block and rules, the registered rule keys and the stored page texts.';
revoke all on function security.unifinder_settings_v1(uuid[]) from public;

-- the run: pick, sample and submit (one reader job); nothing when the prompt is not set, the route is not enabled or the day's cap is reached
create or replace function security.unifinder_run_v1()
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_lane jsonb := security.unifinder_lane_v1();
  v_spent numeric; v_cap numeric := security.pipeline_num_v1('unifinder.daily_cap_usd', 2);
  v_per int := security.pipeline_num_v1('unifinder.calls_per_university', 1)::int;
  v_size int := security.pipeline_num_v1('unifinder.sample_pages', 12)::int;
  c record; v_cands uuid[]; v_failed uuid[]; v_pick jsonb; v_anchor uuid; v_base int; v_anchors uuid[] := '{}'; v_n int := 0; v_done jsonb := '{}'::jsonb;
  v_sub jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('unifinder_run_v1')) then return jsonb_build_object('busy', true); end if;
  if v_lane ? 'refused' then return jsonb_build_object('refused', v_lane->>'refused'); end if;
  if position('unifinder_v1' in coalesce(pg_get_constraintdef((select oid from pg_constraint where conrelid = 'pipeline.reader_jobs'::regclass and conname = 'reader_jobs_route_check')), '')) = 0 then
    return jsonb_build_object('refused', 'ROUTE_NOT_ENABLED');
  end if;
  select coalesce(sum(u.cost_usd), 0) into v_spent from pipeline.unifinder_runs u
   where u.created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';  -- fixed: the day is the Melbourne day
  if v_spent >= v_cap then return jsonb_build_object('refused', 'UNIFINDER_DAILY_CAP', 'spent', v_spent, 'cap', v_cap); end if;
  for c in select * from security.unifinder_candidates_v1(security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * 5) loop
    exit when v_n >= security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * v_per;
    continue when coalesce((v_done->>c.provider_id::text)::int, 0) >= v_per;
    -- the university's own stored copies with a page_text reading on the same bytes
    select array_agg(e.id) into v_cands from pipeline.evidence_artifacts e
     where e.storage_path is not null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id
       and security.provider_page_host_v1(c.provider_id, e.source_url) = 'own'
       and exists (select from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                    and x.evidence_sha256 is not distinct from e.content_hash and nullif(x.output->>'text', '') is not null);
    continue when coalesce(cardinality(v_cands), 0) = 0;
    -- pages that failed before for this field on the same base version, on unchanged bytes
    select max(x.version) into v_base from pipeline.uni_adapter_mapping_versions x where x.provider_id = c.provider_id and x.state <> 'retired';
    select array_agg(distinct (pid)::uuid) into v_failed from pipeline.unifinder_runs u cross join lateral jsonb_array_elements_text(u.pages) pid
     where u.provider_id = c.provider_id and u.field = c.field and u.base_version is not distinct from v_base and u.state in ('no_proposal', 'save_refused', 'failed')
       and exists (select from pipeline.evidence_artifacts e where e.id = pid::uuid and e.captured_at <= u.created_at);
    v_pick := security.field_sample_pick_v1(c.provider_id, array[c.field], v_cands, v_failed, v_size);
    continue when jsonb_array_length(v_pick->'pages') = 0;
    v_anchor := (select (x #>> '{}')::uuid from jsonb_array_elements(v_pick->'pages') x
                  where (x #>> '{}')::uuid <> all (v_anchors) order by x #>> '{}' limit 1);
    continue when v_anchor is null;
    insert into pipeline.unifinder_runs(provider_id, field, anchor_evidence_id, pages, sample, base_version)
    values (c.provider_id, c.field, v_anchor, v_pick->'pages', v_pick - 'pages', v_base);
    v_anchors := v_anchors || v_anchor;
    v_done := v_done || jsonb_build_object(c.provider_id::text, coalesce((v_done->>c.provider_id::text)::int, 0) + 1);
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then return jsonb_build_object('submitted', 0, 'reason', 'no candidate with stored own-site page text'); end if;
  -- a reader version of its own per run, so an earlier read of the same anchor page is never reused for a new authoring call
  v_sub := public.svc_ondemand_submit_v1(null, 'unifinder_v1', v_anchors, null, null, null, 'CF-247 PR I UniFinder runner',
                                         'unifinder-v1-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISS'), null);
  update pipeline.unifinder_runs set state = 'submitted', job_id = nullif(v_sub->'jobs'->>0, '')::uuid where anchor_evidence_id = any (v_anchors) and state = 'submitting';
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'run_submitted', coalesce(v_sub->'jobs'->>0, 'none'), jsonb_build_object('runs', v_n, 'anchors', to_jsonb(v_anchors), 'submit', v_sub - 'mappings', 'spent_today', v_spent));
  return jsonb_build_object('submitted', v_n, 'job', v_sub->'jobs'->0);
end $fn$;
comment on function security.unifinder_run_v1() is 'CF-247 PR I: the UniFinder runner: picks universities and fields with open gaps, samples their stored own-site page texts by the sample rules and submits one reader job of route unifinder_v1; refuses with no spend when the prompt is not set, the route is not enabled or the day''s cap is reached.';
revoke all on function security.unifinder_run_v1() from public;

-- 3. the check of one answer and the draft it may save (never anything live)
create or replace function security.unifinder_record_v1(p_evidence uuid, p_status text, p_output jsonb, p_error text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  r pipeline.unifinder_runs; a jsonb := p_output->'answer'; v_cost numeric := coalesce((p_output->>'cost')::numeric, 0);
  v_patch jsonb; v_rules jsonb := '{}'::jsonb; v_ok int := 0; v_bad jsonb := '[]'::jsonb; p jsonb; k record; v_text text;
  v_base jsonb; v_new jsonb; v_save jsonb; v_cal int := 0;
begin
  select * into r from pipeline.unifinder_runs u where u.anchor_evidence_id = p_evidence and u.state = 'submitted' order by u.id desc limit 1 for update;
  if r.id is null then return jsonb_build_object('ok', false, 'reason', 'NO_SUBMITTED_RUN'); end if;
  if p_status <> 'ok' or jsonb_typeof(a) <> 'object' then
    update pipeline.unifinder_runs set state = 'failed', cost_usd = v_cost, finished_at = now(), result = jsonb_build_object('error', left(coalesce(p_error, 'no answer'), 300)) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_failed', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'error', left(coalesce(p_error, 'no answer'), 300), 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'failed');
  end if;
  -- the block: for the run's field only, an object
  v_patch := case when jsonb_typeof(a->'mapping_patch') = 'object' and jsonb_typeof(a->'mapping_patch'->r.field) = 'object' then a->'mapping_patch'->r.field end;
  if jsonb_typeof(a->'mapping_patch') = 'object' and exists (select from jsonb_object_keys(a->'mapping_patch') kk where kk <> r.field) then
    v_bad := v_bad || jsonb_build_array(jsonb_build_object('mapping_patch', 'only the run''s field may be changed'));
  end if;
  -- the rule proposals: registered keys of the field (or all), values of the key's kind, quotes printed on the run's stored page texts
  for p in select value from jsonb_array_elements(case when jsonb_typeof(a->'rule_proposals') = 'array' then a->'rule_proposals' else '[]'::jsonb end) loop
    select rk.field, rk.rule_key, rk.value_kind into k from pipeline.reader_rule_keys rk
     where rk.rule_key = p->>'rule_key' and rk.field = coalesce(p->>'field', r.field)
       and (rk.field = r.field or rk.field = 'all' or (r.field = 'entry' and rk.field = 'aer')) limit 1;
    if k.rule_key is null then v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', p->>'rule_key', 'why', 'not a registered key of this field')); continue; end if;
    if jsonb_typeof(p->'value') <> 'array' or jsonb_array_length(p->'value') = 0
       or exists (select from jsonb_array_elements(p->'value') x where jsonb_typeof(x) <> 'string' or btrim(x #>> '{}') = '') then
      v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'value is not a list of words')); continue;
    end if;
    if k.value_kind in ('regex_list', 'pattern_list') then
      begin
        perform '' ~* (x #>> '{}') from jsonb_array_elements(p->'value') x;
      exception when invalid_regular_expression then
        v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'a pattern does not compile')); continue;
      end;
    end if;
    select t.output->>'text' into v_text from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id
     where t.evidence_id = (case when pg_input_is_valid(p->>'evidence_id', 'uuid') then (p->>'evidence_id')::uuid end)
       and r.pages ? (p->>'evidence_id') and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from e.content_hash
     order by t.recorded_at desc limit 1;
    if v_text is null or not security.gdam_printed_v1(v_text, p->>'quote') then
      v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'its quote is not printed on one of the run''s stored pages')); continue;
    end if;
    v_rules := v_rules || jsonb_build_object(k.field, coalesce(v_rules->k.field, '{}'::jsonb) || jsonb_build_object(k.rule_key, p->'value'));
    v_ok := v_ok + 1;
  end loop;
  -- calendar proposals: logged for COORD and Layer 4 only
  for p in select value from jsonb_array_elements(case when jsonb_typeof(a->'calendar_proposals') = 'array' then a->'calendar_proposals' else '[]'::jsonb end) loop
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'calendar_proposal', 'provider:' || r.provider_id, jsonb_build_object('run', r.id, 'proposal', p, 'note', 'a proposal only; a person decides'));
    v_cal := v_cal + 1;
  end loop;
  if v_patch is null and v_ok = 0 then
    update pipeline.unifinder_runs set state = 'no_proposal', cost_usd = v_cost, finished_at = now(),
           result = jsonb_build_object('refused_parts', v_bad, 'calendar_proposals', v_cal) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_no_proposal', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'refused_parts', v_bad, 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'no_proposal');
  end if;
  -- the draft: the latest version, with the field's block replaced and the accepted rules inside its own rules block
  select x.mapping into v_base from pipeline.uni_adapter_mapping_versions x where x.provider_id = r.provider_id and x.state <> 'retired' order by x.version desc limit 1;
  v_new := coalesce(v_base, '{}'::jsonb);
  if v_patch is not null then v_new := v_new || jsonb_build_object(r.field, v_patch); end if;
  for k in select key field, value v from jsonb_each(v_rules) loop
    v_new := jsonb_set(v_new, '{rules}', coalesce(v_new->'rules', '{}'::jsonb), true);
    v_new := jsonb_set(v_new, array['rules', k.field], coalesce(v_new->'rules'->k.field, '{}'::jsonb) || k.v, true);
  end loop;
  begin
    v_save := security.uni_adapter_mapping_save_v1(r.provider_id, v_new, 'draft',
      jsonb_build_object('unifinder', jsonb_build_object('run', r.id, 'job', r.job_id, 'field', r.field, 'prompt_version', p_output->>'prompt_version',
                         'prompt_sha256', p_output->>'prompt_sha256', 'rules_accepted', v_ok, 'refused_parts', v_bad, 'sample', r.sample)),
      'CF-247 PR I UniFinder draft for ' || r.field || ' (run ' || r.id || ')', 'unifinder:' || r.id);
  exception when others then
    update pipeline.unifinder_runs set state = 'save_refused', cost_usd = v_cost, finished_at = now(), result = jsonb_build_object('error', left(sqlerrm, 300), 'refused_parts', v_bad) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_save_refused', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'error', left(sqlerrm, 300), 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'save_refused');
  end;
  update pipeline.unifinder_runs set state = 'draft_saved', draft_version = (v_save->>'version')::int, cost_usd = v_cost, finished_at = now(),
         result = jsonb_build_object('rules_accepted', v_ok, 'block_changed', v_patch is not null, 'refused_parts', v_bad, 'calendar_proposals', v_cal, 'check', v_save->'check') where id = r.id;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'draft_saved', 'provider:' || r.provider_id, jsonb_build_object('run', r.id, 'provider_id', r.provider_id, 'field', r.field,
          'draft_version', (v_save->>'version')::int, 'rules_accepted', v_ok, 'block_changed', v_patch is not null, 'cost_usd', v_cost,
          'note', 'a draft only: the requalify workflow qualifies it and autoswitch decides switch-on', 'reverse', 'retire the draft version'));
  return jsonb_build_object('ok', true, 'state', 'draft_saved', 'version', (v_save->>'version')::int);
end $fn$;
comment on function security.unifinder_record_v1(uuid, text, jsonb, text) is 'CF-247 PR I: checks one UniFinder answer (the run''s field only; registered rule keys with values of their kind and quotes printed on the run''s stored pages; calendar proposals logged only) and saves at most a draft mapping with the rules in its own rules block.';
revoke all on function security.unifinder_record_v1(uuid, text, jsonb, text) from public;

create or replace function security.unifinder_result_tg()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  if new.route = 'unifinder_v1' then
    begin
      perform security.unifinder_record_v1(new.evidence_id, new.status, new.output, new.error);
    exception when others then
      insert into pipeline.admin_control_events(area, action, target, detail)
      values ('unifinder', 'record_failed', 'evidence:' || new.evidence_id, jsonb_build_object('job_id', new.job_id, 'error', left(sqlerrm, 300), 'reverse', 'none needed: nothing was saved'));
    end;
  end if;
  return new;
end $fn$;
comment on function security.unifinder_result_tg() is 'CF-247 PR I: records each unifinder_v1 result as it arrives (no polling job); a failure is logged and never fails the result.';
create or replace trigger unifinder_result_tg after insert on pipeline.reader_job_results for each row when (new.route = 'unifinder_v1') execute function security.unifinder_result_tg();

-- G1: the runner is a catalogued rollup target (no cron job)
insert into pipeline.rollup_targets(target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)
values ('unifinder-runner', 'select security.unifinder_run_v1()', md5('select security.unifinder_run_v1()'), '23 * * * *', 'A', 9, true, 'live', 20000,
        'CF-247 PR I (Platform Admin approval 10 Dec 2026 15:27): UniFinder authoring from stored own-site pages; drafts only; does nothing until a prompt is set and the route is enabled.', '03:00:00')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)
values ('unifinder-runner', 'Platform upkeep', 27, 'UniFinder runner',
        'Authors a mapping draft and reader rule proposals for universities with gaps, from their stored own-site pages, through the pinned model gateway; drafts only (the requalify workflow qualifies them and autoswitch decides switch-on).', 6, true)
on conflict (jobname) do nothing;

-- the guarded in-place edits
do $do$
declare
  v_def text; v_n int;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', 'md5', 'c34765c3efd810be75c9ee2a9d933a75', 'pairs', jsonb_build_array(
      jsonb_build_array('''page_text_v1'', ''scholarship_award_v1'') then raise exception', '''page_text_v1'', ''scholarship_award_v1'', ''unifinder_v1'') then raise exception'),
      jsonb_build_array('  if p_route = ''scholarship_award_v1'' then
    if security.scholarship_award_lane_v1() ? ''refused'' then',
        '  if p_route = ''unifinder_v1'' then  -- CF-247 PR I: the UniFinder lane (governed route model, governed prompt and its SHA-256, caps)
    if security.unifinder_lane_v1() ? ''refused'' then
      raise exception ''INVALID_INPUT: %'', security.unifinder_lane_v1()->>''refused'' using errcode = ''22023'';
    end if;
    v_settings := v_settings || jsonb_build_object(''unifinder'', security.unifinder_lane_v1());
  end if;
  if p_route = ''scholarship_award_v1'' then
    if security.scholarship_award_lane_v1() ? ''refused'' then'),
      jsonb_build_array('''settings'', case when p_route = ''scholarship_award_v1'' then v_settings || security.scholarship_award_settings_v1(v_chunk) else v_settings end,',
        '''settings'', case when p_route = ''scholarship_award_v1'' then v_settings || security.scholarship_award_settings_v1(v_chunk) when p_route = ''unifinder_v1'' then v_settings || security.unifinder_settings_v1(v_chunk) else v_settings end,')
    )),
    jsonb_build_object('fn', 'security.reader_job_open_v2(uuid,text,integer,text,text,text,text)', 'md5', '926ef86239246e4b6d7d8ba1e7acb2c0', 'pairs', jsonb_build_array(
      jsonb_build_array('''page_text_v1'', ''scholarship_award_v1'') then ''HELD:UNKNOWN_ROUTE''', '''page_text_v1'', ''scholarship_award_v1'', ''unifinder_v1'') then ''HELD:UNKNOWN_ROUTE''  -- CF-247 PR I'))),
    jsonb_build_object('fn', 'pipeline.reader_route_domains_v1(text,text)', 'md5', '15215a0f0c645858b90698f912f32770', 'pairs', jsonb_build_array(
      jsonb_build_array('    when ''scholarship_award_v1'' then array[''scholarships'']  -- CF-247 PR B', '    when ''scholarship_award_v1'' then array[''scholarships'']  -- CF-247 PR B
    when ''unifinder_v1'' then array[''mapping'']  -- CF-247 PR I'))),
    jsonb_build_object('fn', 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', 'md5', '9788ed5d68c915c7c7a98160181d5207', 'pairs', jsonb_build_array(
      jsonb_build_array('         sp as (select pg.* from pg order by md5(pg.evidence_id::text) limit security.pipeline_num_v1(''mapping.qualify_sample_pages'', 20)::int),',
        '         -- CF-247 PR I (sample rules 10 Dec 15:29): exceptions and pages that failed before left out, stratified by study level
         sp as (select pg.* from pg where pg.evidence_id in (select (x #>> ''{}'')::uuid from jsonb_array_elements(security.field_sample_pick_v1(p_provider, array[''fees'', ''intakes''],
                  array(select pg2.evidence_id from pg pg2), security.qualify_failed_pages_v1(p_provider, p_version), security.pipeline_num_v1(''mapping.qualify_sample_pages'', 20)::int)->''pages'') x)),'),
      jsonb_build_array('    r := r || jsonb_build_object(''row_rule'', security.mapping_sample_row_rule_v2(p_provider, p_job, v_year, r->''sample'', r->''sample_page_ids'', v.mapping));',
        '    r := r || jsonb_build_object(''row_rule'', security.mapping_sample_row_rule_v2(p_provider, p_job, v_year, r->''sample'', r->''sample_page_ids'', v.mapping));
    -- CF-247 PR I: the sample''s make-up (pages available, level mix, exclusions) is recorded with the result
    r := r || jsonb_build_object(''sample_make_up'', security.field_sample_pick_v1(p_provider, array[''fees'', ''intakes''],
           array(select res.evidence_id from pipeline.reader_job_item_results res where res.job_id = p_job and res.status = ''ok''),
           security.qualify_failed_pages_v1(p_provider, p_version), security.pipeline_num_v1(''mapping.qualify_sample_pages'', 20)::int) - ''pages'');')
    )));
  ed jsonb; pr jsonb;
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR I: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR I: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR I' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR I: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
