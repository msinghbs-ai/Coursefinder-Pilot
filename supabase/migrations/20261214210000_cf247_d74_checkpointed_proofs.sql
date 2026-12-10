-- CF-247 PR L "D74 checkpointed proofs". APPROVED BY NAME: Platform Admin, 10 Dec 2026 19:24 AEDT ("implement it straight away"; it lifts the
-- freeze for this PR only), relayed by COORD-S1 (relay 2466). Design note: S2BUILD-20261210-1935 (relay 2474); admin
-- docs/platform/globaled-pim/v7.2/D74-CHECKPOINTED-PROOFS.md. Generic engine work: no university, course, address, pattern, amount, date or period
-- wording is written here (RULE 0.5, 0.7).
--
-- Problem: each D74 batch computed its field's proof over the WHOLE reader job (security.d74_<field>_proofs_pick_v1 -> security.d74_course_pages_v1,
-- every page) before taking its rows. On a large job that one query passes the statement limit, rolls back with nothing recorded, and the same job
-- is picked first again at the next tick, blocking every job behind it.
--
-- 1. Page scope (the one seam): security.d74_course_pages_v1 keeps only the pages a proof chunk names when the transaction setting
--    cf.d74_proof_pages is set; unset, it is unchanged. Every page proof (fees, English, English tests, intakes) reads its pages only through it and
--    has no cross-page window, so a page's proof rows are the same alone or in the whole job (checked: security.d74_proof_equivalence_v1).
-- 2. Checkpoints: pipeline.d74_proof_checkpoints holds each page's proof rows (or none), keyed by job, kind, year, evidence, its SHA-256 and the
--    existing inputs key (security.d74_job_inputs_key_v1: rules, mapping state, calendar decisions, d74 settings and the D74 build), so any of those
--    changing proves the page again; a row older than d74.proof_checkpoint_max_age_minutes is proved again as well.
-- 3. Claim, then prove, in separately committed steps. When a batch finds the job's proofs not ready it claims the next chunks of unproved pages
--    (security.d74_proof_claim_v1; d74.proof_chunk_pages pages, at most d74.proof_claims_per_job open) and returns busy PROOF_CHECKPOINT_PENDING
--    (judged busy, so the job is picked again; never "no rows", so a job is never marked complete early). The rollup target d74-proof-chunks
--    (security.d74_proof_prove_v1, priority after both D74 ticks) proves claimed chunks within d74.proof_call_seconds, storing each page. A run cut
--    off by the statement limit loses only its own work: the claims, committed before it, stay open, and the next claim step counts the attempt (the
--    prover started after the claim and did not end normally). A claim already attempted is proved alone. After d74.proof_park_after_timeouts
--    attempts the job is parked: pipeline.d74_proof_parks, reason PROOF_TIMEOUT_PARKED (judged held, so the pickers skip it until its inputs key
--    changes), one platform alert, and the queue moves on.
-- 4. Batches: with the job's checkpoint complete, the fee, English, English test and intake picks read the proof rows from it; the pick, duplicate,
--    supersede and disposition logic after it is unchanged. The candidates path (PR J) and the promoter do not run the page proof and are unchanged.
-- 5. English block rules read once per call: security.ielts_named_block_v2(text, rules) takes the four English block rule values that
--    security.ielts_block_rules_v1 reads; security.ielts_named_block_v1 becomes a wrapper with the same answers (its other caller is unchanged), and
--    the English proof reads the rules once per call.
-- 6. Telemetry: pipeline.d74_proof_runs (prove runs: claims, pages proved, resumed from, ms and ms per 100 pages; timeouts; parks).
-- No proof rule, reason or outcome changes. Guards: each live body is md5-checked first (read 10 Dec 2026 19:40 AEDT); each edit point is found
-- exactly once. G1: one catalogued rollup target (cron count unchanged). G2: d74.proof_* settings; the only fixed values are the field names and
-- the 1.5 x last chunk time safety margin (marked fixed). G3: no consumer object. Nothing dropped or deleted.
-- live md5 before: security.d74_course_pages_v1 2291c74cc253b27ad48b1d25d0c9b63a; security.d74_english_proofs_pick_v1 d94f7f901fb0329ff4409d9ef159b0dd;
--   security.d74_fee_proofs_pick_v1 1fd9897f681d722e00d4284c2285a6c2; security.d74_intake_proofs_pick_v1 c529b65dc14fb11e5f3bd0fea3ef45f3;
--   security.d74_english_batch_v1 5b7ede12d7c51deaa8aa33acb5eb66bf; security.d74_fee_batch_v1 fe6711117170fddd6ad555473958bb38;
--   security.d74_intake_batch_v1 9d0077f3185135a589233adb9a08cce8; security.d74_english_test_batch_v1 89f27656ab3da205a53888eae01f5e66;
--   security.d74_english_proofs_v2 1a505b517ac629befc36fdef1b9f7c7c; security.ielts_named_block_v1 6cc7009ab73af8877bed094229c67c06.
-- Replaces: security.d74_course_pages_v1 (page scope), security.d74_english_proofs_pick_v1, security.d74_fee_proofs_pick_v1,
--   security.d74_intake_proofs_pick_v1, security.d74_english_batch_v1, security.d74_fee_batch_v1, security.d74_intake_batch_v1,
--   security.d74_english_test_batch_v1, security.d74_english_proofs_v2, security.ielts_named_block_v1 (wrapper of v2); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- G2
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'd74.proof_chunk_pages', 'D74: pages per proof chunk', 'A D74 page proof is made and stored this many pages at a time (one claim); a cut-off run loses at most its own chunks.',
  'number', to_jsonb(25), 1, 500, 'pages', 'D74 admission', 'security.d74_proof_claim_v1', 3810, 'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24)'),
 ('pipeline', 'd74.proof_claims_per_job', 'D74: open proof chunks per job', 'At most this many chunks of one job are claimed and waiting to be proved at a time.',
  'number', to_jsonb(8), 1, 100, 'chunks', 'D74 admission', 'security.d74_proof_claim_v1', 3811, 'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24)'),
 ('pipeline', 'd74.proof_call_seconds', 'D74: proof time per run', 'Each run of the d74-proof-chunks target starts another chunk only while its time used plus one and a half times its last chunk stays under this.',
  'number', to_jsonb(30), 5, 90, 'seconds', 'D74 admission', 'security.d74_proof_prove_v1', 3812, 'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24)'),
 ('pipeline', 'd74.proof_park_after_timeouts', 'D74: park a proof after this many cut-off runs', 'A chunk whose prove run is cut off this many times parks its job (PROOF_TIMEOUT_PARKED, one alert) until the job''s inputs change.',
  'number', to_jsonb(3), 1, 20, 'runs', 'D74 admission', 'security.d74_proof_account_v1', 3813, 'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24)'),
 ('pipeline', 'd74.proof_checkpoint_max_age_minutes', 'D74: stored page proof lifetime', 'A stored page proof older than this is proved again before a batch uses it.',
  'number', to_jsonb(120), 10, 1440, 'minutes', 'D74 admission', 'security.d74_proof_ready_v1', 3814, 'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24)')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.d74_proof_checkpoints (
  job_id uuid not null,
  field text not null check (field in ('fees', 'english', 'intakes')),
  kind text not null check (kind in ('fees', 'english', 'english_tests', 'intakes')),
  reporting_year integer not null,
  evidence_id uuid not null,
  evidence_sha256 text not null,
  inputs_key text not null,
  proof_rows jsonb not null default '[]'::jsonb,
  proved_at timestamptz not null default now(),
  primary key (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key)
);
comment on table pipeline.d74_proof_checkpoints is 'CF-247 PR L: each page''s D74 proof rows (or none) for one job, kind, year, page copy and inputs key, made in chunks by security.d74_proof_prove_v1 and read by the D74 batches once the job is complete.';

create table if not exists pipeline.d74_proof_claims (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  job_id uuid not null,
  field text not null check (field in ('fees', 'english', 'intakes')),
  reporting_year integer not null,
  inputs_key text not null,
  evidence_ids uuid[] not null,
  attempts integer not null default 0,
  state text not null default 'claimed' check (state in ('claimed', 'done', 'parked', 'superseded')),
  claimed_at timestamptz not null default now(),
  seen_at timestamptz,
  last_attempt_at timestamptz,
  finished_at timestamptz,
  ms integer,
  rows_proved integer
);
comment on table pipeline.d74_proof_claims is 'CF-247 PR L: chunks of a job''s pages claimed for proving (committed before the prover runs, so a cut-off run is counted as an attempt and a poison chunk parks its job).';
create index if not exists d74_proof_claims_open_idx on pipeline.d74_proof_claims (job_id, field, reporting_year) where state = 'claimed';

create table if not exists pipeline.d74_proof_parks (
  job_id uuid not null,
  field text not null check (field in ('fees', 'english', 'intakes')),
  reporting_year integer not null,
  inputs_key text not null,
  provider_id uuid not null,
  claim_id bigint,
  attempts integer,
  parked_at timestamptz not null default now(),
  primary key (job_id, field, reporting_year, inputs_key)
);
comment on table pipeline.d74_proof_parks is 'CF-247 PR L: jobs whose proof chunk was cut off too often (PROOF_TIMEOUT_PARKED); skipped until the job''s inputs key changes.';

create table if not exists pipeline.d74_proof_runs (
  id bigint generated always as identity primary key,
  run_at timestamptz not null default now(),
  kind text not null check (kind in ('prove', 'timeout', 'park')),
  claims integer not null default 0,
  pages_proved integer not null default 0,
  resumed_from integer not null default 0,
  timeouts integer not null default 0,
  parked integer not null default 0,
  ms integer,
  ms_per_100_pages numeric,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.d74_proof_runs is 'CF-247 PR L: D74 proof telemetry: prove runs (claims, pages proved, pages already proved for the jobs touched, time and time per 100 pages), counted cut-off runs and parks.';

-- 5. English block rules once per call: v2 is made from the live v1 text with its four rule reads taken from a parameter
create or replace function security.ielts_block_rules_v1()
returns jsonb language sql stable set search_path = '' as $fn$
  select jsonb_build_object(
    'groups', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
                   then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end,
    'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),
    'skip_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation'),
    'end_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words'))
$fn$;
comment on function security.ielts_block_rules_v1() is 'CF-247 PR L: the four English block reader rule values security.ielts_named_block_v2 uses, read once by its caller.';

do $do$
declare
  v_def text; v_n int; pr jsonb;
  pairs jsonb := jsonb_build_array(
    jsonb_build_array('security.ielts_named_block_v1(p_text text)', 'security.ielts_named_block_v2(p_text text, p_rules jsonb)'),
    jsonb_build_array($a$  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
    then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end) with ordinality t(x, o);$a$,
      $b$  -- CF-247 PR L: the four rule values come from p_rules (security.ielts_block_rules_v1, read once by the caller)
  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(p_rules->'groups') = 'array' then p_rules->'groups' else '[]'::jsonb end) with ordinality t(x, o);$b$),
    jsonb_build_array($a$  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');$a$, $b$  conn := p_rules->>'conn';$b$),
    jsonb_build_array($a$  skip_rx := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation');$a$, $b$  skip_rx := p_rules->>'skip_rx';$b$),
    jsonb_build_array($a$  end_rx := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words');$a$, $b$  end_rx := p_rules->>'end_rx';$b$));
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.ielts_named_block_v1(text)'::regprocedure) <> '6cc7009ab73af8877bed094229c67c06' then
    raise exception 'PR L: security.ielts_named_block_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.ielts_named_block_v1(text)'::regprocedure);
  for pr in select * from jsonb_array_elements(pairs) loop
    v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
    if v_n <> 1 then raise exception 'PR L: an edit of security.ielts_named_block_v1 is found % times, not once', v_n; end if;
    v_def := replace(v_def, pr->>0, pr->>1);
  end loop;
  execute v_def;
  if position('reader_rule_v1' in (select prosrc from pg_proc where oid = 'security.ielts_named_block_v2(text,jsonb)'::regprocedure)) > 0 then
    raise exception 'PR L: security.ielts_named_block_v2 still reads reader rules';
  end if;
end
$do$;
comment on function security.ielts_named_block_v2(text, jsonb) is 'CF-247 PR L: security.ielts_named_block_v1 with its four English block rule values passed in (security.ielts_block_rules_v1), so a proof reads them once per call.';

create or replace function security.ielts_named_block_v1(p_text text)
returns jsonb language sql stable set search_path = '' as $fn$
  -- CF-247 PR L: the same answers, through v2 with the rule values read here
  select security.ielts_named_block_v2(p_text, security.ielts_block_rules_v1())
$fn$;

-- the page set of a job, the kinds of a field and the stored proofs
create or replace function security.d74_proof_pages_v1(p_job uuid)
returns table(evidence_id uuid, sha text) language sql stable security definer set search_path = '' as $fn$
  select distinct r.evidence_id, coalesce(e.content_hash, '')
    from pipeline.reader_job_item_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
   where r.job_id = p_job and r.status = 'ok'
$fn$;
comment on function security.d74_proof_pages_v1(uuid) is 'CF-247 PR L: the pages (and copy SHA-256) a D74 reader job''s proofs are made over: its read items, as security.d74_course_pages_v1 reads them.';

create or replace function security.d74_proof_kinds_v1(p_field text)
returns text[] language sql immutable set search_path = '' as $fn$
  select case p_field when 'english' then array['english', 'english_tests'] when 'fees' then array['fees'] when 'intakes' then array['intakes'] end  -- fixed: the D74 proof kinds of each field
$fn$;

create or replace function security.d74_proof_ready_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns boolean language sql stable security definer set search_path = '' as $fn$
  with k as materialized (
    select security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null) inputs_key,
           now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::integer) fresh)
  select not exists (
    select from security.d74_proof_pages_v1(p_job) pg cross join unnest(security.d74_proof_kinds_v1(p_field)) kd(kind) cross join k
     where not exists (select from pipeline.d74_proof_checkpoints c
                        where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, k.inputs_key)
                          and c.proved_at >= k.fresh))
$fn$;
comment on function security.d74_proof_ready_v1(uuid, uuid, text, integer) is 'CF-247 PR L: true when every page of the job has a stored proof of each kind of the field for the current inputs key, within the lifetime setting.';

create or replace function security.d74_proof_checkpoint_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer)
returns table(evidence_id uuid, proof_rows jsonb) language sql stable security definer set search_path = '' as $fn$
  with k as materialized (select security.d74_job_inputs_key_v1(p_provider, case when p_kind = 'english_tests' then 'english' else p_kind end, p_year, null) inputs_key)
  select c.evidence_id, c.proof_rows from pipeline.d74_proof_checkpoints c cross join k
    join pipeline.evidence_artifacts e on e.id = c.evidence_id and coalesce(e.content_hash, '') = c.evidence_sha256
   where c.job_id = p_job and c.kind = p_kind and c.reporting_year = p_year and c.inputs_key = k.inputs_key
$fn$;

create or replace function security.d74_proof_rows_english_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
language sql stable security definer set search_path = '' as $fn$
  select x.* from security.d74_proof_checkpoint_v1(p_provider, p_job, 'english', p_year) c
   cross join lateral jsonb_to_recordset(c.proof_rows) x(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
$fn$;
create or replace function security.d74_proof_rows_english_tests_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
language sql stable security definer set search_path = '' as $fn$
  select x.* from security.d74_proof_checkpoint_v1(p_provider, p_job, 'english_tests', p_year) c
   cross join lateral jsonb_to_recordset(c.proof_rows) x(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
$fn$;
create or replace function security.d74_proof_rows_fees_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
language sql stable security definer set search_path = '' as $fn$
  select x.* from security.d74_proof_checkpoint_v1(p_provider, p_job, 'fees', p_year) c
   cross join lateral jsonb_to_recordset(c.proof_rows) x(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
$fn$;
create or replace function security.d74_proof_rows_intakes_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql stable security definer set search_path = '' as $fn$
  select x.* from security.d74_proof_checkpoint_v1(p_provider, p_job, 'intakes', p_year) c
   cross join lateral jsonb_to_recordset(c.proof_rows) x(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
$fn$;
create or replace function security.d74_english_test_proofs_ck_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select * from security.d74_proof_rows_english_tests_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_english_test_proofs_v1(p_provider, p_job, p_year);
  end if;
end $fn$;
comment on function security.d74_english_test_proofs_ck_v1(uuid, uuid, integer) is 'CF-247 PR L: the English test page proofs of a job, from its stored proofs when complete, else made as before.';
comment on function security.d74_proof_rows_english_v1(uuid, uuid, integer) is 'CF-247 PR L: the job''s stored English (IELTS) page proofs, in the shape of security.d74_english_proofs_v2.';
comment on function security.d74_proof_rows_english_tests_v1(uuid, uuid, integer) is 'CF-247 PR L: the job''s stored English test page proofs, in the shape of security.d74_english_test_proofs_v1.';
comment on function security.d74_proof_rows_fees_v1(uuid, uuid, integer) is 'CF-247 PR L: the job''s stored fee page proofs, in the shape of security.d74_fee_proofs_v2.';
comment on function security.d74_proof_rows_intakes_v1(uuid, uuid, integer) is 'CF-247 PR L: the job''s stored intake page proofs, in the shape of security.d74_intake_proofs_v1.';

-- the proof of one kind over the named pages (null: the whole job), grouped by page
create or replace function security.d74_proof_scoped_rows_v1(p_provider uuid, p_job uuid, p_year integer, p_kind text, p_pages uuid[])
returns table(evidence_id uuid, proof_rows jsonb) language plpgsql security definer set search_path = '' as $fn$
begin
  if p_pages is not null and cardinality(p_pages) = 0 then raise exception 'INVALID_INPUT: no pages' using errcode = '22023'; end if;
  perform set_config('cf.d74_proof_pages', coalesce(array_to_string(p_pages, ','), ''), true);
  if p_kind = 'fees' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'english' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_english_proofs_v2(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'english_tests' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'intakes' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_intake_proofs_v1(p_provider, p_job, p_year) v group by v.evidence_id;
  else
    raise exception 'INVALID_INPUT: proof kind %', p_kind using errcode = '22023';
  end if;
  perform set_config('cf.d74_proof_pages', '', true);
end $fn$;
comment on function security.d74_proof_scoped_rows_v1(uuid, uuid, integer, text, uuid[]) is 'CF-247 PR L: one D74 proof kind over the named pages of a job (cf.d74_proof_pages; null = every page), grouped by page; the proof itself is unchanged.';

-- 3. claim step: counts cut-off prove runs, parks a poison chunk's job, claims the next chunks
create or replace function security.d74_proof_account_v1()
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_due timestamptz; v_iso bigint; v_n int := 0; v_parked int := 0; c record;
  v_after int := greatest(1, security.pipeline_num_v1('d74.proof_park_after_timeouts', 3)::int);
begin
  -- the due minute of the latest prove run the scheduler started (committed before the run): a claim offered before it and not marked seen by
  -- that run's normal end was cut off with it; a claim already attempted is proved alone, so only it is counted then
  select t.last_due_at into v_due from pipeline.rollup_targets t where t.target_code = 'd74-proof-chunks' and t.enabled and t.mode = 'live';
  if v_due is null then return jsonb_build_object('timeouts', 0, 'parked', 0); end if;
  select k.id into v_iso from pipeline.d74_proof_claims k where k.state = 'claimed' and k.attempts > 0 order by k.attempts desc, k.id limit 1;
  update pipeline.d74_proof_claims k set attempts = k.attempts + 1, last_attempt_at = v_due
   where k.state = 'claimed' and k.claimed_at < v_due and coalesce(k.seen_at, '-infinity'::timestamptz) < v_due
     and coalesce(k.last_attempt_at, '-infinity'::timestamptz) < v_due and (v_iso is null or k.id = v_iso);
  get diagnostics v_n = row_count;
  if v_n > 0 then
    insert into pipeline.d74_proof_runs(kind, timeouts, detail) values ('timeout', v_n, jsonb_build_object('prove_run_due', v_due, 'isolated_claim', v_iso));
  end if;
  for c in select distinct on (k.job_id, k.field, k.reporting_year, k.inputs_key) k.* from pipeline.d74_proof_claims k
            where k.state = 'claimed' and k.attempts >= v_after order by k.job_id, k.field, k.reporting_year, k.inputs_key, k.attempts desc loop
    insert into pipeline.d74_proof_parks(job_id, field, reporting_year, inputs_key, provider_id, claim_id, attempts)
    values (c.job_id, c.field, c.reporting_year, c.inputs_key, c.provider_id, c.id, c.attempts) on conflict do nothing;
    update pipeline.d74_proof_claims set state = 'parked', finished_at = now()
     where (job_id, field, reporting_year, inputs_key) = (c.job_id, c.field, c.reporting_year, c.inputs_key) and state = 'claimed';
    insert into pipeline.d74_proof_runs(kind, parked, detail)
    values ('park', 1, jsonb_build_object('job_id', c.job_id, 'field', c.field, 'provider_id', c.provider_id, 'claim_id', c.id, 'attempts', c.attempts, 'reason', 'PROOF_TIMEOUT_PARKED'));
    perform security.platform_alerts_add_v1(null, 'd74_proof_parked:' || c.field, 'raised', 'warning',
      '[StudySearch] D74 proof parked (PROOF_TIMEOUT_PARKED)',
      'A ' || c.field || ' proof chunk of reader job ' || c.job_id || ' was cut off ' || c.attempts || ' times; the job is parked until its inputs change and the queue has moved on. See pipeline.d74_proof_parks and pipeline.d74_proof_runs.',
      'd74-proof-parked:' || c.job_id || ':' || c.field || ':' || c.reporting_year);
    v_parked := v_parked + 1;
  end loop;
  return jsonb_build_object('timeouts', v_n, 'parked', v_parked);
end $fn$;
comment on function security.d74_proof_account_v1() is 'CF-247 PR L: counts each cut-off prove run once against the claims it would have taken, and parks a job whose chunk reached d74.proof_park_after_timeouts (one alert).';

create or replace function security.d74_proof_claim_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_key text := security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null);
  v_chunk int := greatest(1, security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int);
  v_per_job int := greatest(1, security.pipeline_num_v1('d74.proof_claims_per_job', 8)::int);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_acct jsonb; v_open int; v_new int := 0; v_total int; v_todo int; v_todo_ids uuid[];
begin
  if p_field is null or security.d74_proof_kinds_v1(p_field) is null then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  v_acct := security.d74_proof_account_v1();
  if exists (select from pipeline.d74_proof_parks k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)) then
    return jsonb_build_object('state', 'held', 'reason', 'PROOF_TIMEOUT_PARKED', 'job_id', p_job, 'field', p_field, 'accounting', v_acct);
  end if;
  update pipeline.d74_proof_claims set state = 'superseded', finished_at = now()
   where (job_id, field, reporting_year) = (p_job, p_field, p_year) and state = 'claimed' and inputs_key <> v_key;
  select count(*) into v_open from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key) and k.state = 'claimed';
  select coalesce(array_agg(pg.evidence_id order by pg.evidence_id), '{}') into v_todo_ids from security.d74_proof_pages_v1(p_job) pg
   where exists (select from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind)
                  where not exists (select from pipeline.d74_proof_checkpoints c
                                     where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, v_key)
                                       and c.proved_at >= v_fresh))
     and not exists (select from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)
                       and k.state = 'claimed' and pg.evidence_id = any (k.evidence_ids));
  v_todo := cardinality(v_todo_ids);
  select count(*) into v_total from security.d74_proof_pages_v1(p_job);
  if v_open < v_per_job and v_todo > 0 then
    insert into pipeline.d74_proof_claims(provider_id, job_id, field, reporting_year, inputs_key, evidence_ids)
    select p_provider, p_job, p_field, p_year, v_key, array_agg(t.evidence_id order by t.evidence_id)
      from (select u.evidence_id, (u.n - 1) / v_chunk grp from unnest(v_todo_ids) with ordinality u(evidence_id, n)) t
     group by t.grp order by t.grp limit v_per_job - v_open;
    get diagnostics v_new = row_count;
  end if;
  return jsonb_build_object('state', 'busy', 'reason', 'PROOF_CHECKPOINT_PENDING', 'job_id', p_job, 'field', p_field, 'pages', v_total,
                            'unclaimed', v_todo, 'open_claims', v_open + v_new, 'new_claims', v_new, 'accounting', v_acct);
end $fn$;
comment on function security.d74_proof_claim_v1(uuid, uuid, text, integer) is 'CF-247 PR L: called by a D74 batch whose job proofs are not ready: counts cut-off prove runs, answers held PROOF_TIMEOUT_PARKED for a parked job, else claims the next chunks of unproved pages and answers busy PROOF_CHECKPOINT_PENDING.';

-- the prover (rollup target d74-proof-chunks)
create or replace function security.d74_proof_prove_v1()
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_t0 timestamptz := clock_timestamp();
  v_budget_ms numeric := 1000 * security.pipeline_num_v1('d74.proof_call_seconds', 30);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_iso boolean; c record; v_kind text; v_c0 timestamptz; v_ms int; v_last int := 0; v_done int := 0; v_pages int := 0; v_rows int; v_claim_rows int;
  v_resumed int := 0; v_before int; v_detail jsonb := '[]'::jsonb; v_seen uuid[] := '{}'; v_total_ms int;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-proof-prove')) then return jsonb_build_object('state', 'busy'); end if;
  v_iso := exists (select from pipeline.d74_proof_claims where state = 'claimed' and attempts > 0);
  for c in select * from pipeline.d74_proof_claims k where k.state = 'claimed' and (not v_iso or k.attempts > 0)
            order by k.attempts desc, k.id limit case when v_iso then 1 end loop
    -- fixed: 1.5 x the last chunk's time is the safety margin before the run's time setting
    exit when v_done > 0 and extract(epoch from clock_timestamp() - v_t0) * 1000 + 1.5 * v_last > v_budget_ms;
    if security.d74_job_inputs_key_v1(c.provider_id, c.field, c.reporting_year, null) is distinct from c.inputs_key then
      update pipeline.d74_proof_claims set state = 'superseded', finished_at = now() where id = c.id;
      continue;
    end if;
    if not (c.job_id = any (v_seen)) then
      select count(distinct p.evidence_id) into v_before from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year, c.inputs_key) and p.proved_at >= v_fresh;
      v_resumed := v_resumed + v_before; v_seen := v_seen || c.job_id;
    end if;
    v_c0 := clock_timestamp(); v_claim_rows := 0;
    foreach v_kind in array security.d74_proof_kinds_v1(c.field) loop
      insert into pipeline.d74_proof_checkpoints(job_id, field, kind, reporting_year, evidence_id, evidence_sha256, inputs_key, proof_rows, proved_at)
      select c.job_id, c.field, v_kind, c.reporting_year, pg.evidence_id, pg.sha, c.inputs_key, coalesce(s.proof_rows, '[]'::jsonb), now()
        from security.d74_proof_pages_v1(c.job_id) pg
        left join security.d74_proof_scoped_rows_v1(c.provider_id, c.job_id, c.reporting_year, v_kind, c.evidence_ids) s on s.evidence_id = pg.evidence_id
       where pg.evidence_id = any (c.evidence_ids)
      on conflict (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key) do update set proof_rows = excluded.proof_rows, proved_at = excluded.proved_at;
      select coalesce(sum(jsonb_array_length(p.proof_rows)), 0) into v_rows from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, v_kind, c.reporting_year, c.inputs_key) and p.evidence_id = any (c.evidence_ids);
      v_claim_rows := v_claim_rows + v_rows;
    end loop;
    v_ms := round(extract(epoch from clock_timestamp() - v_c0) * 1000)::int;
    update pipeline.d74_proof_claims set state = 'done', finished_at = now(), ms = v_ms, rows_proved = v_claim_rows where id = c.id;
    v_done := v_done + 1; v_pages := v_pages + cardinality(c.evidence_ids); v_last := v_ms;
    v_detail := v_detail || jsonb_build_array(jsonb_build_object('claim', c.id, 'job_id', c.job_id, 'field', c.field, 'pages', cardinality(c.evidence_ids),
                                                                 'rows', v_claim_rows, 'ms', v_ms, 'attempts', c.attempts));
  end loop;
  -- a run that ends normally marks every claim it left open as seen, so the claim step does not count it as cut off
  update pipeline.d74_proof_claims set seen_at = now() where state = 'claimed';
  v_total_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int;
  if v_done > 0 then
    insert into pipeline.d74_proof_runs(kind, claims, pages_proved, resumed_from, ms, ms_per_100_pages, detail)
    values ('prove', v_done, v_pages, v_resumed, v_total_ms, round(v_total_ms * 100.0 / greatest(v_pages, 1), 1), jsonb_build_object('claims', v_detail, 'isolated', v_iso));
  end if;
  return jsonb_build_object('claims', v_done, 'pages_proved', v_pages, 'resumed_from', v_resumed, 'ms', v_total_ms, 'isolated', v_iso);
end $fn$;
comment on function security.d74_proof_prove_v1() is 'CF-247 PR L: proves claimed D74 page chunks (a claim already attempted alone) within d74.proof_call_seconds, storing each page''s rows; rollup target d74-proof-chunks.';

-- 7. equivalence: the whole-job proof against the same proof made chunk by chunk (read-only; used before release and on demand)
create or replace function security.d74_proof_equivalence_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_chunk integer)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_kind text; v_out jsonb := '{}'::jsonb; v_whole jsonb; v_chunked jsonb; v_pages uuid[]; v_i int; v_diff jsonb; v_size int := greatest(1, coalesce(p_chunk, 1));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select array_agg(evidence_id order by evidence_id) into v_pages from security.d74_proof_pages_v1(p_job);
  foreach v_kind in array security.d74_proof_kinds_v1(p_field) loop
    select coalesce(jsonb_object_agg(s.evidence_id, s.proof_rows), '{}'::jsonb) into v_whole from security.d74_proof_scoped_rows_v1(p_provider, p_job, p_year, v_kind, null) s;
    v_chunked := '{}'::jsonb; v_i := 1;
    while v_i <= coalesce(cardinality(v_pages), 0) loop
      select v_chunked || coalesce(jsonb_object_agg(s.evidence_id, s.proof_rows), '{}'::jsonb) into v_chunked
        from security.d74_proof_scoped_rows_v1(p_provider, p_job, p_year, v_kind, v_pages[v_i:v_i + v_size - 1]) s;
      v_i := v_i + v_size;
    end loop;
    select coalesce(jsonb_agg(k order by k), '[]'::jsonb) into v_diff
      from (select k from jsonb_object_keys(v_whole || v_chunked) k where (v_whole->k) is distinct from (v_chunked->k)) d;
    v_out := v_out || jsonb_build_object(v_kind, jsonb_build_object('pages', coalesce(cardinality(v_pages), 0),
      'whole_rows', (select coalesce(sum(jsonb_array_length(value)), 0) from jsonb_each(v_whole)),
      'chunked_rows', (select coalesce(sum(jsonb_array_length(value)), 0) from jsonb_each(v_chunked)),
      'equal', jsonb_array_length(v_diff) = 0, 'differing_pages', v_diff));
  end loop;
  return v_out;
end $fn$;
comment on function security.d74_proof_equivalence_v1(uuid, uuid, text, integer, integer) is 'CF-247 PR L: compares a job''s whole-job D74 proof with the same proof made p_chunk pages at a time (per page, every row); read-only.';

revoke all on function security.d74_proof_scoped_rows_v1(uuid, uuid, integer, text, uuid[]) from public;
revoke all on function security.d74_proof_account_v1() from public;
revoke all on function security.d74_proof_claim_v1(uuid, uuid, text, integer) from public;
revoke all on function security.d74_proof_prove_v1() from public;
revoke all on function security.d74_proof_equivalence_v1(uuid, uuid, text, integer, integer) from public;

-- G1: the prover is a catalogued rollup target (no cron job), after both D74 ticks in the tick order
insert into pipeline.rollup_targets(target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)
values ('d74-proof-chunks', 'select security.d74_proof_prove_v1()', md5('select security.d74_proof_prove_v1()'), '* * * * *', 'A', 7, true, 'live', 30000,
        'CF-247 PR L (Platform Admin approval 10 Dec 2026 19:24): proves claimed D74 page chunks and stores them, so a large job never runs one whole-job proof; parks a chunk cut off too often.', '00:15:00')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)
values ('d74-proof-chunks', 'Platform upkeep', 28, 'D74 proof chunks',
        'Proves the D74 page chunks the fee, English and intake batches claimed, a few pages at a time within its time setting, and stores each page''s proof; a chunk cut off too often parks its job (PROOF_TIMEOUT_PARKED) with one alert.', 6, true)
on conflict (jobname) do nothing;

-- the guarded in-place edits
do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_course_pages_v1(uuid,uuid)', 'md5', '2291c74cc253b27ad48b1d25d0c9b63a', 'pairs', jsonb_build_array(
      jsonb_build_array($a$cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope$a$,
                        $b$cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts, nullif(current_setting('cf.d74_proof_pages', true), '') pages) scope$b$),
      jsonb_build_array($a$    where job.id=p_job and job.route='fields_v1' and job.state='done'$a$,
                        $b$    where job.id=p_job and job.route='fields_v1' and job.state='done'
      and (scope.pages is null or e.id = any (string_to_array(scope.pages, ',')::uuid[]))  -- CF-247 PR L: a proof chunk's pages only (unset: every page)$b$))),
    jsonb_build_object('fn', 'security.d74_english_proofs_v2(uuid,uuid,integer)', 'md5', '1a505b517ac629befc36fdef1b9f7c7c', 'pairs', jsonb_build_array(
      jsonb_build_array($a$security.ielts_named_block_v1(p.printed) block from security.d74_course_pages_v1(p_provider,p_job) p$a$,
                        $b$security.ielts_named_block_v2(p.printed, (select security.ielts_block_rules_v1())) block from security.d74_course_pages_v1(p_provider,p_job) p  -- CF-247 PR L: the block rules read once per call$b$))),
    jsonb_build_object('fn', 'security.d74_english_proofs_pick_v1(uuid,uuid,integer)', 'md5', 'd94f7f901fb0329ff4409d9ef159b0dd', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    return query select * from security.d74_english_proofs_v2(p_provider, p_job, p_year);$a$,
                        $b$    if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then  -- CF-247 PR L: the job's stored page proofs
      return query select * from security.d74_proof_rows_english_v1(p_provider, p_job, p_year);
    else
      return query select * from security.d74_english_proofs_v2(p_provider, p_job, p_year);
    end if;$b$))),
    jsonb_build_object('fn', 'security.d74_fee_proofs_pick_v1(uuid,uuid,integer)', 'md5', '1fd9897f681d722e00d4284c2285a6c2', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    return query select * from security.d74_fee_proofs_v2(p_provider, p_job, p_year);$a$,
                        $b$    if security.d74_proof_ready_v1(p_provider, p_job, 'fees', p_year) then  -- CF-247 PR L: the job's stored page proofs
      return query select * from security.d74_proof_rows_fees_v1(p_provider, p_job, p_year);
    else
      return query select * from security.d74_fee_proofs_v2(p_provider, p_job, p_year);
    end if;$b$))),
    jsonb_build_object('fn', 'security.d74_intake_proofs_pick_v1(uuid,uuid,integer)', 'md5', 'c529b65dc14fb11e5f3bd0fea3ef45f3', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    return query select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year);$a$,
                        $b$    if security.d74_proof_ready_v1(p_provider, p_job, 'intakes', p_year) then  -- CF-247 PR L: the job's stored page proofs
      return query select * from security.d74_proof_rows_intakes_v1(p_provider, p_job, p_year);
    else
      return query select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year);
    end if;$b$))),
    jsonb_build_object('fn', 'security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', 'md5', '89f27656ab3da205a53888eae01f5e66', 'pairs', jsonb_build_array(
      jsonb_build_array($a$select p.* from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) p$a$,
                        $b$select p.* from security.d74_english_test_proofs_ck_v1(p_provider, p_job, p_year) p  -- CF-247 PR L: the stored page proofs when ready$b$))),
    jsonb_build_object('fn', 'security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'md5', '5b7ede12d7c51deaa8aa33acb5eb66bf', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  end if;
  with pending as ($a$, $b$  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if security.d74_proof_source_v1(p_provider,p_job,'english',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'english',p_year) then
    return security.d74_proof_claim_v1(p_provider,p_job,'english',p_year);
  end if;
  with pending as ($b$))),
    jsonb_build_object('fn', 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)', 'md5', 'fe6711117170fddd6ad555473958bb38', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  end if;
  with proofs as ($a$, $b$  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if security.d74_proof_source_v1(p_provider,p_job,'fees',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'fees',p_year) then
    return security.d74_proof_claim_v1(p_provider,p_job,'fees',p_year);
  end if;
  with proofs as ($b$))),
    jsonb_build_object('fn', 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'md5', '9d0077f3185135a589233adb9a08cce8', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),$a$, $b$  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if security.d74_proof_source_v1(p_provider,p_job,'intakes',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'intakes',p_year) then
    return security.d74_proof_claim_v1(p_provider,p_job,'intakes',p_year);
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR L: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR L: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR L' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR L: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
