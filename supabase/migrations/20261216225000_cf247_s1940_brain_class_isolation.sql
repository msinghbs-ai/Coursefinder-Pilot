-- CF-247 s1940: P0 scheduler recovery, lane A (brain classes isolated; moved-page proof from a stored CRICOS index).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026 11:43 AEDT, by name, in the S1-Build (Engine lane) chat: "I approve by name the P0
--   scheduler-recovery pull request built from that design, once COORD-S1 confirms it covers the six points." Design: claude/mailbox/
--   s1-build-admission.md, 13 Dec 11:49 and 11:56.
-- Cause (measured live, read-only, 13 Dec 11:49): rollup target university-evidence-steps runs security.brain_governed_classes_v1 over
--   calendar_missing, mapping_incomplete and page_moved together, up to brain.batch_size items with no time budget. For page_moved,
--   security.page_moved_proof_v1 reads every stored page text of the university's mapped addresses for ONE course (99 s for one Swinburne
--   course, 13 s for one Canberra course), and security.page_moved_step_v1 calls it twice. The statement limit then rolls back the whole run,
--   so none of the three classes has recorded a step since 10 Dec 21:26.
-- What changes (generic engine; no university, course, URL, code, word list or amount in this file):
--   1. Each class runs as its own rollup target (brain-calendar-missing, brain-mapping-incomplete, brain-page-moved), with its own batch size
--      and time budget as settings. The three batch sizes start at 0 (the target runs and takes nothing): the Platform Admin turns each on,
--      step by step, on Settings › Pipeline settings. brain.batch_size is not changed; university-evidence-steps is not changed (it stays as
--      the Platform Admin paused it) and is marked retiring in the component register.
--   2. security.brain_governed_classes_v2(limit, classes, budget_seconds): the v1 steps, plus a time budget checked before each next item, a
--      slow item (brain.item_slow_ms) put back with brain.stall_retry_minutes instead of taken again at once, and page_moved not taken while
--      the CRICOS index is behind (page_index.max_lag_minutes). v1 calls v2 with no budget.
--   3. pipeline.page_cricos_index: one row per page_text_v1 reading (evidence id, reader version), with the distinct CRICOS codes the page
--      prints by the proof's own expression, read once by rollup target page-cricos-index (page_index.batch_readings, page_index.budget_seconds).
--      security.page_moved_proof_v2 starts from the readings whose page prints exactly the course's own code, then applies every rule of v1 to
--      those few pages. page_moved_step_v1 calls the proof once and keeps its rows.
--   4. Each record runs in its own subtransaction (COORD-S1 review C1, 13 Dec 12:28). PostgreSQL cannot cap one part of a running statement
--      below the statement limit (measured 13 Dec: set_config('statement_timeout') inside a running statement does not cancel it), so the cap
--      a record meets is the statement limit: a record cut off there (query_canceled) rolls back alone, is recorded as waiting
--      (ITEM_TIME_CAP) and the run takes nothing more; the records before it keep their work. The time budget and the index keep runs far below it.
--   5. Nothing in pipeline.brain_gap_progress or pipeline.recovery_actions is written by this migration; every queued record keeps its state,
--      next_at and attempts (attempts are counted from recovery_actions, as before).
-- Replaces: security.brain_governed_classes_v1 (prosrc md5 b5a998da13b393f66aba6a83c5f45534; now a call of v2 with no budget),
--   security.page_moved_step_v1 (prosrc md5 316f30b2ff7c14929800d9d6f0da3de0; two proof_v1 calls become one proof_v2 call).
-- Retires: rollup target university-evidence-steps (replaced by the three class targets; switched off by the Platform Admin after the
--   acceptance runs); security.page_moved_proof_v1 (its only caller is page_moved_step_v1; security.page_moved_sweep_v1, target page-moved-daily, does not call it: COORD-S1 C3) (prosrc md5 82d520b415a252415891a530124afbb6, unchanged here and no longer called; dropped
--   by a paste file after hygiene.retire_after_days).
-- Not a d74_ function: the D74 build key does not move. No consumer API object. Active cron jobs unchanged (rollup targets only).

do $guard$
declare v text;
begin
  select md5(p.prosrc) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname = 'brain_governed_classes_v1' and pg_get_function_identity_arguments(p.oid) = 'p_limit integer, p_classes text[]';
  if v is distinct from 'b5a998da13b393f66aba6a83c5f45534' then raise exception 's1940: security.brain_governed_classes_v1 is not the reviewed body (prosrc md5 %)', v; end if;
  select md5(p.prosrc) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname = 'page_moved_step_v1' and pg_get_function_identity_arguments(p.oid) = 'p_gap bigint, p_action text';
  if v is distinct from '316f30b2ff7c14929800d9d6f0da3de0' then raise exception 's1940: security.page_moved_step_v1 is not the reviewed body (prosrc md5 %)', v; end if;
  select md5(p.prosrc) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname = 'page_moved_proof_v1' and pg_get_function_identity_arguments(p.oid) = 'p_course uuid, p_old_url text, p_year integer';
  if v is distinct from '82d520b415a252415891a530124afbb6' then raise exception 's1940: security.page_moved_proof_v1 is not the reviewed body (prosrc md5 %)', v; end if;
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'brain.page_moved.batch_size', 'Brain, moved pages: items a run',
  'How many moved-page records rollup target brain-page-moved takes in one run. 0 = the target runs and takes nothing (the starting value; turned on step by step after testing).',
  'number', to_jsonb(0), 0, 200, 'items', 'Brain classes', 'rollup target brain-page-moved; security.brain_governed_classes_v2', 3990, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.page_moved.budget_seconds', 'Brain, moved pages: time budget a run',
  'brain-page-moved takes no further record once its run has used this many seconds; records not reached stay queued, unchanged.',
  'number', to_jsonb(20), 5, 90, 'seconds', 'Brain classes', 'rollup target brain-page-moved; security.brain_governed_classes_v2', 3991, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.mapping_incomplete.batch_size', 'Brain, incomplete mappings: items a run',
  'How many incomplete-mapping records rollup target brain-mapping-incomplete takes in one run. 0 = the target runs and takes nothing (the starting value).',
  'number', to_jsonb(0), 0, 200, 'items', 'Brain classes', 'rollup target brain-mapping-incomplete; security.brain_governed_classes_v2', 3992, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.mapping_incomplete.budget_seconds', 'Brain, incomplete mappings: time budget a run',
  'brain-mapping-incomplete takes no further record once its run has used this many seconds; records not reached stay queued, unchanged.',
  'number', to_jsonb(20), 5, 90, 'seconds', 'Brain classes', 'rollup target brain-mapping-incomplete; security.brain_governed_classes_v2', 3993, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.calendar_missing.batch_size', 'Brain, missing calendars: items a run',
  'How many missing-calendar records rollup target brain-calendar-missing takes in one run. 0 = the target runs and takes nothing (the starting value).',
  'number', to_jsonb(0), 0, 200, 'items', 'Brain classes', 'rollup target brain-calendar-missing; security.brain_governed_classes_v2', 3994, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.calendar_missing.budget_seconds', 'Brain, missing calendars: time budget a run',
  'brain-calendar-missing takes no further record once its run has used this many seconds; records not reached stay queued, unchanged.',
  'number', to_jsonb(15), 5, 90, 'seconds', 'Brain classes', 'rollup target brain-calendar-missing; security.brain_governed_classes_v2', 3995, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'brain.item_slow_ms', 'Brain: a slow item',
  'A brain record whose step took longer than this is put back for brain.stall_retry_minutes instead of being taken again at once, so it cannot hold the head of the queue.',
  'number', to_jsonb(5000), 500, 60000, 'ms', 'Brain classes', 'security.brain_governed_classes_v2', 3996, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'page_index.batch_readings', 'CRICOS index: readings a step',
  'How many stored page readings (page_text_v1) rollup target page-cricos-index reads in one step; it repeats steps inside its time budget.',
  'number', to_jsonb(200), 10, 2000, 'readings', 'Brain classes', 'rollup target page-cricos-index; security.page_cricos_index_tick_v1', 3997, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'page_index.budget_seconds', 'CRICOS index: time budget a run',
  'page-cricos-index starts no further step once its run has used this many seconds.',
  'number', to_jsonb(20), 5, 60, 'seconds', 'Brain classes', 'rollup target page-cricos-index; security.page_cricos_index_tick_v1', 3998, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)'),
 ('pipeline', 'page_index.max_lag_minutes', 'CRICOS index: how far behind before moved pages wait',
  'Moved-page records are not taken while the CRICOS index is more than this many minutes behind the newest stored page reading.',
  'number', to_jsonb(30), 5, 1440, 'minutes', 'Brain classes', 'security.page_cricos_index_fresh_v1; security.brain_governed_classes_v2', 3999, 'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0)')
on conflict do nothing;

-- 2. the stored CRICOS index
create table if not exists pipeline.page_cricos_index (
  evidence_id uuid not null,
  reader_version text not null,
  evidence_sha256 text,
  status text,
  recorded_at timestamptz not null,
  codes text[] not null default '{}',
  single_code text,
  not_truncated boolean not null default false,
  index_version integer not null,
  indexed_at timestamptz not null default now(),
  primary key (evidence_id, reader_version)
);
create index if not exists page_cricos_index_single_idx on pipeline.page_cricos_index (single_code) where single_code is not null;
comment on table pipeline.page_cricos_index is 'CF-247 s1940: one row per stored page reading (pipeline.reader_job_results, route page_text_v1): the distinct CRICOS codes the page prints, by the moved-page proof''s own expression (upper case), the single code when there is exactly one, and whether the text was read whole (text_truncated false). Written only by security.page_cricos_index_tick_v1; read by security.page_moved_proof_v2 so a proof reads only the pages that print the course''s own code. Never read by the consumer API.';
alter table pipeline.page_cricos_index enable row level security;
revoke all on table pipeline.page_cricos_index from public, anon, authenticated;

create table if not exists pipeline.page_cricos_index_cursor (
  id boolean primary key default true check (id),
  recorded_at timestamptz,
  evidence_id uuid,
  reader_version text,
  runs bigint not null default 0,
  indexed bigint not null default 0,
  updated_at timestamptz not null default now()
);
comment on table pipeline.page_cricos_index_cursor is 'CF-247 s1940: the one position of security.page_cricos_index_tick_v1 in pipeline.reader_job_results (recorded_at, evidence id, reader version, in that order), with run and reading counts. Never read by the consumer API.';
alter table pipeline.page_cricos_index_cursor enable row level security;
revoke all on table pipeline.page_cricos_index_cursor from public, anon, authenticated;
insert into pipeline.page_cricos_index_cursor(id) values (true) on conflict do nothing;

create or replace function security.page_cricos_index_tick_v1()
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare
  t0 timestamptz := clock_timestamp();
  v_batch integer := security.pipeline_num_v1('page_index.batch_readings', 200)::integer;
  v_budget integer := security.pipeline_num_v1('page_index.budget_seconds', 20)::integer;
  cur pipeline.page_cricos_index_cursor;
  last_key record;
  got integer;
  n integer := 0;
  steps integer := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247:page-cricos-index')) then  -- fixed: one run at a time
    return jsonb_build_object('busy', true);
  end if;
  loop
    exit when steps > 0 and clock_timestamp() - t0 > make_interval(secs => v_budget);
    select * into cur from pipeline.page_cricos_index_cursor where id for update;
    select x.recorded_at, x.evidence_id, x.reader_version into last_key
      from (select r.recorded_at, r.evidence_id, r.reader_version from pipeline.reader_job_results r
             where r.route = 'page_text_v1'
               and (cur.recorded_at is null or (r.recorded_at, r.evidence_id, r.reader_version) > (cur.recorded_at, cur.evidence_id, cur.reader_version))
             order by r.recorded_at, r.evidence_id, r.reader_version limit v_batch) x
     order by x.recorded_at desc, x.evidence_id desc, x.reader_version desc limit 1;
    exit when last_key.recorded_at is null;
    insert into pipeline.page_cricos_index as k (evidence_id, reader_version, evidence_sha256, status, recorded_at, codes, single_code, not_truncated, index_version, indexed_at)
    select r.evidence_id, r.reader_version, r.evidence_sha256, r.status, r.recorded_at, coalesce(c.codes, '{}'),
           case when cardinality(c.codes) = 1 then c.codes[1] end,
           coalesce(r.output -> 'text_truncated' = 'false'::jsonb, false), 1, now()
      from pipeline.reader_job_results r
      left join lateral (
        select array_agg(distinct upper(m[1]) order by upper(m[1])) codes
          from regexp_matches(r.output ->> 'text', '\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}([0-9]{6}[a-z0-9])\M', 'gi') m
         where r.status = 'ok') c on true
     where r.route = 'page_text_v1'
       and (cur.recorded_at is null or (r.recorded_at, r.evidence_id, r.reader_version) > (cur.recorded_at, cur.evidence_id, cur.reader_version))
       and (r.recorded_at, r.evidence_id, r.reader_version) <= (last_key.recorded_at, last_key.evidence_id, last_key.reader_version)
    on conflict (evidence_id, reader_version) do update set
      evidence_sha256 = excluded.evidence_sha256, status = excluded.status, recorded_at = excluded.recorded_at, codes = excluded.codes,
      single_code = excluded.single_code, not_truncated = excluded.not_truncated, index_version = excluded.index_version, indexed_at = now();
    get diagnostics got = row_count;
    update pipeline.page_cricos_index_cursor set recorded_at = last_key.recorded_at, evidence_id = last_key.evidence_id,
           reader_version = last_key.reader_version, indexed = indexed + got, updated_at = now() where id;
    n := n + got;
    steps := steps + 1;
  end loop;
  update pipeline.page_cricos_index_cursor set runs = runs + 1, updated_at = now() where id;
  return jsonb_build_object('indexed', n, 'steps', steps, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000),
    'position', (select to_jsonb(c) - 'id' from pipeline.page_cricos_index_cursor c where c.id));
end $f$;
revoke all on function security.page_cricos_index_tick_v1() from public, anon, authenticated;
comment on function security.page_cricos_index_tick_v1() is 'CF-247 s1940: rollup target page-cricos-index. Reads the next stored page readings (page_text_v1) after its cursor, in recorded order, page_index.batch_readings a step inside page_index.budget_seconds, and records the CRICOS codes each page prints in pipeline.page_cricos_index (a reading recorded again is indexed again).';

create or replace function security.page_cricos_index_fresh_v1()
returns boolean language sql stable security definer set search_path to '' as $f$
  select coalesce((select c.recorded_at from pipeline.page_cricos_index_cursor c where c.id)
           >= (select max(r.recorded_at) from pipeline.reader_job_results r where r.route = 'page_text_v1')
              - make_interval(mins => security.pipeline_num_v1('page_index.max_lag_minutes', 30)::integer), false)
$f$;
revoke all on function security.page_cricos_index_fresh_v1() from public, anon, authenticated;
comment on function security.page_cricos_index_fresh_v1() is 'CF-247 s1940: true when pipeline.page_cricos_index has read every page_text_v1 reading recorded up to page_index.max_lag_minutes before the newest one. Moved-page records wait while it is false.';

-- 3. the moved-page proof from the index: the same rules as v1, on the pages that print exactly the course's own code
create or replace function security.page_moved_proof_v2(p_course uuid, p_old_url text, p_year integer)
returns table(url text, evidence_id uuid, sha256 text, job_id uuid, quote text)
language sql stable security definer set search_path to '' as $function$
 with course as materialized (
  select c.id,c.provider_id,upper(c.course_code) code from catalogue.courses c
  where c.id=p_course and c.lifecycle_status='active' and c.open_to_international and c.course_code~*'^[0-9]{6}[a-z0-9]$'
  and not exists(select from catalogue.courses other where other.provider_id=c.provider_id and other.id<>c.id
    and other.lifecycle_status='active' and upper(other.course_code)=upper(c.course_code))
 ), candidates as materialized (
  select x.evidence_id,x.reader_version from course c join pipeline.page_cricos_index x on x.single_code=c.code and x.not_truncated and x.status='ok'
 ), receipts as (
  select distinct on(e.source_url) e.source_url,e.id,e.content_hash,r.job_id,t.line
  from course c cross join candidates k
  join pipeline.reader_job_item_results r on r.evidence_id=k.evidence_id and r.route='page_text_v1' and r.reader_version=k.reader_version and r.status='ok'
  join pipeline.evidence_artifacts e on e.id=r.evidence_id and r.evidence_sha256=e.content_hash and e.storage_path is not null
   and e.content_hash~'^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to>now())
  join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
  cross join lateral (select line from regexp_split_to_table(r.output->>'text',E'\n') line
    where line~*('\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}'||c.code||'\M') order by length(line),line limit 1) t
  where (exists(select from pipeline.university_fetch_plans f where f.provider_id=c.provider_id and f.kind='course' and f.course_id=c.id
           and f.map_id is not null and f.url=e.source_url)
         or exists(select from pipeline.university_site_maps m join pipeline.site_map_returns b on b.map_id=m.id
           where m.provider_id=c.provider_id and m.state='done' and e.source_url=any(b.urls)))
   and i.fenced and e.source_url~'^https://' and security.course_relink_url_norm_v1(e.source_url) is distinct from security.course_relink_url_norm_v1(p_old_url)
   and security.provider_page_host_v1(c.provider_id,e.source_url)='own'
   and not exists(select from security.page_hosts_retired_v1() h where h.provider_id=c.provider_id and h.host=security.site_host_v1(e.source_url))
   and not security.page_refused_v1(c.id,e.source_url) and r.output->'text_truncated'='false'::jsonb
   and not exists(select from regexp_matches(e.source_url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>p_year::text)
   and (e.source_url~('(^|[^0-9])'||p_year||'([^0-9]|$)') or r.output->>'title'~*('\m('||p_year||' (course|handbook|intake|entry)|course handbook '||p_year||')\M'))
   and not exists(select from regexp_matches(t.line,'\m([0-9]{6}[a-z0-9])\M','gi') other where upper(other[1])<>c.code)
   and not exists(select from regexp_matches(r.output->>'text','\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}([0-9]{6}[a-z0-9])\M','gi') printed where upper(printed[1])<>c.code)
   and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=c.id and l.field in ('all','official_url','course_url'))
   and not exists(select from pipeline.layer4_review_items v where v.entity_type='course' and v.entity_id=c.id and v.field_code='official_course_url' and v.status='pending')
  order by e.source_url,e.captured_at desc,r.recorded_at desc,r.job_id
 ) select source_url,id,content_hash,job_id,line from receipts order by source_url
$function$;
revoke all on function security.page_moved_proof_v2(uuid, text, integer) from public, anon, authenticated;
comment on function security.page_moved_proof_v2(uuid, text, integer) is 'CF-247 s1940: the moved-page proof of security.page_moved_proof_v1 with every one of its rules, started from pipeline.page_cricos_index (readings whose page prints exactly the course''s own CRICOS code), so it reads a few pages instead of every stored page of the university. The printed-code and truncation checks are made again on the reading itself.';

-- 4. the brain, with a budget per run
CREATE OR REPLACE FUNCTION security.brain_governed_classes_v2(p_limit integer, p_classes text[], p_budget_seconds integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record;
  started timestamptz;
  observation jsonb;
  outcome text;
  step_attempt integer;
  wait_since timestamptz;
  handled integer:=0;
  tick_started timestamptz:=clock_timestamp();  -- CF-247 s1940: the run's time budget is counted from here
  slow_ms integer:=security.pipeline_num_v1('brain.item_slow_ms',5000)::integer;
  index_fresh boolean:=security.page_cricos_index_fresh_v1();
  capped boolean:=false;
  wait_minutes integer:=security.pipeline_num_v1('brain.action_wait_minutes',120)::integer;
  retry_minutes integer:=security.pipeline_num_v1('brain.stall_retry_minutes',30)::integer;
begin
  if coalesce(p_limit,0)<1 then return 0; end if;
  if p_classes is null or p_classes && array['fee_year_missing','fee_schedule_source_missing','fee_list_missing'] then
    perform security.brain_fee_schedule_cohort_v1();
  end if;
  for item in
    select a.class_key,a.gap_id,a.flag_id,a.opened_at,coalesce(s.position,0) position,
      coalesce(s.action_kind,'playbook_step_disabled') action_kind,coalesce(s.max_attempts,1) max_attempts
    from pipeline.brain_gap_progress a
    left join lateral (
      select step.position,step.action_kind,step.max_attempts
      from pipeline.brain_playbook_steps step
      join pipeline.brain_action_routes r using (action_kind,toolset_key)
      where (step.class_key,step.version)=(a.class_key,a.version) and step.enabled and ((r.execution_mode='observation'
        and (step.action_kind,step.success_test) in (
          ('observe_plan_gate','d63_qualified_adoption_receipt'),('stored_read','owned_course_artifact_read'),
          ('requalify','pinned_draft_passes_module_qualification'),('mapping_activation_handoff','d56_activation_gate_receipt')))
         or (a.class_key='page_moved' and r.execution_mode='registered_service' and
          ((step.action_kind='map' and r.toolset_key='firecrawl' and r.target='security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)
            or (step.action_kind in ('course_code_filter','course_relink') and r.toolset_key='pipeline' and r.target='security.page_moved_step_v1(bigint,text)'::regprocedure)) and (step.action_kind,step.success_test) in
             (('map','official_map_available'),('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified')))
         or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'
          and step.action_kind=any(array['fetch_planned','derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup','save_draft','qualify_by_row'])
          and step.success_test=step.action_kind||'_receipt')
         or (a.class_key='calendar_missing' and r.execution_mode='registered_service'
           and r.target='security.calendar_gap_step_v1(bigint,text)'::regprocedure
           and step.action_kind in ('calendar_official_source_lookup','calendar_stored_read','calendar_read','calendar_qualify')
           and step.success_test=step.action_kind||'_receipt')
          or (a.class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing')
            and r.execution_mode='registered_service'
            and (step.action_kind,step.success_test) in (
              ('year_context_read','fee_year_and_basis_proven'),('schedule_preview','official_cricos_schedule_previewed'),
              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied')))
          or (a.class_key='hold_rate' and r.execution_mode='registered_service'
            and r.target='security.d74_hold_cohort_read_v1(bigint)'::regprocedure
            and (step.action_kind,step.success_test)=('hold_cohort_read','exact_d74_stopped_batch_read')))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance'
          and e.at>security.brain_requeued_at_v1(a.gap_id))  -- CF-247 PR G: a requeued item starts again from its first step
      order by step.position limit 1
    ) s on true
    where a.state='queued' and (p_classes is null or a.class_key=any(p_classes)) and a.next_at<=now()
      and (a.class_key<>'page_moved' or index_fresh)  -- CF-247 s1940: page_moved waits (nothing recorded) until the CRICOS index is current
      and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked','mapping_incomplete','calendar_missing','page_moved')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    -- CF-247 s1940: stop taking items once the run's budget is used; items not reached stay queued, unchanged
    exit when p_budget_seconds is not null and handled>0 and clock_timestamp()-tick_started>make_interval(secs=>p_budget_seconds);
    started:=clock_timestamp();
    begin  -- CF-247 s1940 (COORD-S1 C1): each record in its own subtransaction; a record cut off by the statement limit rolls back alone
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
    elsif item.class_key='page_moved' then
      begin
        observation:=security.page_moved_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','PAGE_MOVED_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.class_key='calendar_missing' then
      begin
        observation:=security.calendar_gap_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','CALENDAR_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.class_key='mapping_incomplete' then
      begin
        observation:=case item.action_kind
          when 'fetch_planned' then security.mapping_build_fetch_v1(item.gap_id)
          when 'save_draft' then security.mapping_build_save_v1(item.gap_id)
          when 'qualify_by_row' then security.mapping_build_qualify_v1(item.gap_id)
          else security.mapping_build_derive_v1(item.gap_id,item.action_kind) end;
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','MAPPING_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
      begin
        observation:=security.brain_fee_schedule_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','FEE_SCHEDULE_EXECUTOR_ERROR',
          'sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind='hold_cohort_read' then
      observation:=security.d74_hold_cohort_read_v1(item.gap_id);
    elsif item.action_kind='observe_plan_gate' then
      observation:=case when security.brain_d63_adopted_v1(item.gap_id) then jsonb_build_object('status','solved')
        else jsonb_build_object('status','wait','reason','D63_ADOPTION_RECEIPT_PENDING') end;
    elsif item.action_kind='stored_read' then
      observation:=security.brain_stored_read_v1(item.gap_id);
      outcome:=case when observation->>'status'='verified' then 'solved' else 'failed' end;
      observation:=jsonb_build_object('status',outcome,'stored_read',observation);
    else
      observation:=security.brain_qualification_receipt_v1(item.gap_id,item.action_kind='mapping_activation_handoff');
    end if;
    exception when query_canceled then
      observation:=jsonb_build_object('status','wait','reason','ITEM_TIME_CAP','detail','the run reached the statement limit inside this record; its work was rolled back and it waits');
      capped:=true;
    end;
    select count(*)+1,min(e.at) filter (where e.at>security.brain_requeued_at_v1(item.gap_id)) into step_attempt,wait_since from pipeline.recovery_actions e  -- CF-247 PR G
    where e.rule_key='brain_stall_observe' and e.scope_key=item.gap_id::text and e.result->>'position'=item.position::text;
    outcome:=case observation->>'status'
      when 'solved' then 'solved'
      when 'advance' then 'advance'
      when 'wait' then case when now()<(case when item.class_key in ('mapping_incomplete','calendar_missing','page_moved') then coalesce(wait_since,now()) else greatest(item.opened_at,security.brain_requeued_at_v1(item.gap_id)) end)+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
      else case when step_attempt-security.brain_attempts_before_requeue_v1(item.gap_id,item.position)<item.max_attempts then 'retry' else 'exception' end end;  -- CF-247 PR G

    insert into pipeline.recovery_actions(rule_key,scope_key,action,result)
    values('brain_stall_observe',item.gap_id::text,item.action_kind,
      jsonb_build_object('gap_id',item.gap_id,'flag_id',item.flag_id,'position',item.position,'attempt',step_attempt,
        'actual_usd',0,'elapsed_ms',round(extract(epoch from clock_timestamp()-started)*1000)::bigint,
        'outcome',outcome,'observation',observation));
    update pipeline.brain_gap_progress set
      state=case when outcome in ('solved','exception') then outcome else 'queued' end,
      next_at=case when outcome='advance' and clock_timestamp()-started<=make_interval(secs=>slow_ms/1000.0) then now()
        else now()+make_interval(mins=>retry_minutes) end,  -- CF-247 s1940: a slow item is put back, not taken again at once
      finished_at=case when outcome in ('solved','exception') then now() end
    where gap_id=item.gap_id;
    handled:=handled+1;
    exit when capped;  -- CF-247 s1940: after a cut-off record nothing more is taken in this run
  end loop;
  return handled;
end $function$;
revoke all on function security.brain_governed_classes_v2(integer, text[], integer) from public, anon, authenticated;
comment on function security.brain_governed_classes_v2(integer, text[], integer) is 'CF-247 s1940: the governed brain steps of security.brain_governed_classes_v1 for the given classes, with a time budget checked before each next item (items not reached stay queued, unchanged), a slow item (brain.item_slow_ms) put back for brain.stall_retry_minutes, and page_moved not taken while the CRICOS index is behind. Called by the class targets brain-calendar-missing, brain-mapping-incomplete and brain-page-moved.';

CREATE OR REPLACE FUNCTION security.brain_governed_classes_v1(p_limit integer, p_classes text[])
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s1940: kept for its callers; the same steps as before, with no time budget
  select security.brain_governed_classes_v2(p_limit, p_classes, null)
$function$;

-- 5. the moved-page step: one proof call
CREATE OR REPLACE FUNCTION security.page_moved_step_v1(p_gap bigint, p_action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j pipeline.page_moved_jobs; g pipeline.gap_register; old_address text; ids uuid[]; found_urls text[]; proof record;
 verified record; proofs jsonb; bound pipeline.coverage_course_pages; retained pipeline.evidence_artifacts; recorded jsonb; fetching_method text; root text; mapped pipeline.university_site_maps; submitted jsonb;
 yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
begin
 select * into strict g from pipeline.gap_register where id=p_gap;
 if g.provider_id is null then return jsonb_build_object('status','failed','reason','GAP_PROVIDER_MISSING'); end if;
 select * into j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 if g.evidence ? 'held_evidence' then
  select * into proof from security.page_moved_held_identity_v1(g.provider_id,(g.evidence->>'held_evidence')::uuid,yr);
  if not found then return jsonb_build_object('status','failed','reason','D74_HELD_EVIDENCE_MISSING'); end if;
  if proof.reason='SIGNED_PAGE_TEXT_MISSING' and p_action='map' then
   -- A deterministic read of existing bytes. Reuse another lane's matching manifest at every state.
   perform pg_advisory_xact_lock(hashtextextended('retained-page-text:'||proof.evidence_id,0));
   select m.job_id,coalesce(r.state,'queued') state into verified from pipeline.reader_job_manifests m
    left join pipeline.reader_jobs r on r.id=m.job_id where m.route='page_text_v1'
    and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',proof.evidence_id,'sha256',proof.sha256))
    order by m.created_at desc,m.job_id limit 1;
   if found then
    return jsonb_build_object('status',case when verified.state in ('done','failed','refused','stopped') then 'failed' else 'wait' end,
     'reason','RETAINED_COURSE_TEXT_'||upper(verified.state),'job_id',verified.job_id,'evidence_id',proof.evidence_id);
   end if;
   submitted:=public.svc_ondemand_submit_v1(g.provider_id,'page_text_v1',array[proof.evidence_id],'brain-page-moved',null,yr,
     'Signed text of retained D74 course evidence for gap '||p_gap);
   if jsonb_typeof(submitted->'jobs') is distinct from 'array' or jsonb_array_length(submitted->'jobs')<>1 then
    raise exception 'Signed held course text submission refused'; end if;
   return jsonb_build_object('status','wait','reason','RETAINED_COURSE_TEXT_REQUESTED','job_id',submitted#>>'{jobs,0}','evidence_id',proof.evidence_id);
  end if;
  if proof.reason<>'EXACT_HELD_COURSE' then return jsonb_build_object('status','failed','reason',proof.reason,'evidence_id',proof.evidence_id); end if;
  if p_action='map' then
   insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition,course_id,candidate_url,evidence_id,sha256,reader_job,detail)
   values(p_gap,g.provider_id,proof.url,yr,proof.course_id,proof.url,proof.evidence_id,proof.sha256,proof.job_id,
    jsonb_build_object('held_evidence',proof.evidence_id,'quote',proof.quote)) on conflict(gap_id) do nothing;
   return jsonb_build_object('status','advance','evidence_id',proof.evidence_id,'url',proof.url);
  end if;
  if j.gap_id is null or (j.course_id,j.candidate_url,j.evidence_id,j.sha256,j.reader_job) is distinct from
     (proof.course_id,proof.url,proof.evidence_id,proof.sha256,proof.job_id) then
   return jsonb_build_object('status','failed','reason','D74_HELD_IDENTITY_CHANGED'); end if;
  if p_action='course_code_filter' then return jsonb_build_object('status','advance','course_id',proof.course_id,'quote',proof.quote); end if;
  if p_action='course_relink' then return security.page_moved_official_v1(p_gap); end if;
  raise exception 'Unknown held-page action %',p_action;
 end if;
 if j.gap_id is null then
  if p_action<>'map' then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_NOT_PINNED'); end if;
  if g.evidence ? 'crawl_id' then
    select c.page_url into old_address from pipeline.ondemand_crawls c where c.id=(g.evidence->>'crawl_id')::uuid and c.provider_id=g.provider_id;
  else
    select cp.url into old_address from pipeline.coverage_course_pages cp where cp.provider_id=g.provider_id and cp.course_id=(g.evidence->>'course_id')::uuid
     and cp.url=g.evidence->>'old_url';
  end if;
  if old_address is null then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_UNVERIFIED'); end if;
  insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition) values(p_gap,g.provider_id,old_address,yr) on conflict do nothing;
  select * into strict j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 end if;
 if p_action='map' then
  select array_agg(course_id order by course_id) into ids from security.page_moved_courses_v1(j.provider_id,j.old_url);
  if cardinality(ids) is distinct from 1 then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_COURSE_UNBOUND_OR_AMBIGUOUS',
    'old_url',j.old_url,'distinct_courses',coalesce(cardinality(ids),0)); end if;
  if not exists(select from pipeline.university_fetch_plans where provider_id=j.provider_id and course_id=ids[1] and map_id is not null)
   and not exists(select from pipeline.university_site_maps m join pipeline.site_map_returns r on r.map_id=m.id where m.provider_id=j.provider_id and m.state='done' and cardinality(r.urls)>0) then
   perform pg_advisory_xact_lock(hashtextextended('page-moved-map:'||j.provider_id,0));
   select * into mapped from pipeline.university_site_maps where provider_id=j.provider_id and
     (id=j.map_id or j.map_id is null) order by (id=j.map_id) desc,started_at desc limit 1;
   if mapped.id is not null then
     return jsonb_build_object('status',case when mapped.state='starting' then 'wait' else 'failed' end,'reason','OFFICIAL_MAP_'||upper(mapped.state),'map',mapped.id); end if;
   select website into root from catalogue.providers where id=j.provider_id;
   if root is null or security.provider_page_host_v1(j.provider_id,root) is distinct from 'own' then
     return jsonb_build_object('status','failed','reason','REGISTERED_OWNED_ROOT_REQUIRED'); end if;
   if not security.small_provider_budget_room_v1(1,0) then return jsonb_build_object('status','wait','reason','MAP_BUDGET_HELD'); end if;
   submitted:=security.ondemand_site_map_v2(j.provider_id,security.site_host_v1(root),null,'D68 moved-page official map '||p_gap,'claude_session',null);
   if submitted->>'map_id' is null then return jsonb_build_object('status','failed','reason','MAP_REFUSED','receipt',submitted); end if;
   update pipeline.page_moved_jobs set map_id=(submitted->>'map_id')::uuid where gap_id=p_gap;
   return jsonb_build_object('status','wait','reason','OFFICIAL_MAP_PENDING','map',submitted->'map_id'); end if;
  update pipeline.page_moved_jobs set course_id=ids[1],updated_at=now() where gap_id=p_gap;
  return jsonb_build_object('status','advance','course_id',ids[1],'old_url',j.old_url);
 end if;
 if j.course_id is null then return jsonb_build_object('status','failed','reason','MISSING_COURSE'); end if;
 -- CF-247 s1940: one proof call from the stored CRICOS index (security.page_moved_proof_v2); its rows are kept for this step
 select coalesce(jsonb_agg(to_jsonb(p) order by p.url),'[]'::jsonb) into proofs from security.page_moved_proof_v2(j.course_id,j.old_url,j.edition) p;
 select array_agg(x->>'url' order by x->>'url') into found_urls from jsonb_array_elements(proofs) x;
 if coalesce(cardinality(found_urls),0)=0 and p_action='course_code_filter' then return security.page_moved_prepare_v1(p_gap); end if;
 if cardinality(found_urls) is distinct from 1 then return jsonb_build_object('status','failed','reason','EXACT_SIGNED_CURRENT_COURSE_URL_NOT_UNIQUE',
   'course_id',j.course_id,'candidate_count',coalesce(cardinality(found_urls),0)); end if;
 select x->>'url' url,(x->>'evidence_id')::uuid evidence_id,x->>'sha256' sha256,(x->>'job_id')::uuid job_id,x->>'quote' quote
   into strict proof from jsonb_array_elements(proofs) x where x->>'url'=found_urls[1];
 if p_action='course_code_filter' then
  update pipeline.page_moved_jobs set candidate_url=proof.url,evidence_id=proof.evidence_id,sha256=proof.sha256,reader_job=proof.job_id,
    detail=jsonb_build_object('quote',proof.quote),updated_at=now() where gap_id=p_gap;
  return jsonb_build_object('status','advance','url',proof.url,'evidence_id',proof.evidence_id,'sha256',proof.sha256,'job_id',proof.job_id);
 end if;
 if p_action<>'course_relink' then raise exception 'Unknown moved-page action %',p_action; end if;
 if (j.candidate_url,j.evidence_id,j.sha256,j.reader_job) is distinct from (proof.url,proof.evidence_id,proof.sha256,proof.job_id) then
   return jsonb_build_object('status','failed','reason','MOVED_PAGE_PROOF_CHANGED'); end if;
 select * into bound from pipeline.coverage_course_pages cp where cp.course_id=j.course_id and cp.provider_id=j.provider_id for update;
 if not found then return jsonb_build_object('status','failed','reason','NO_NATIVE_BINDING'); end if;
 if bound.url is distinct from j.candidate_url then
  if bound.url is distinct from j.old_url or bound.basis='manual' or bound.leased_until>now() then
    return jsonb_build_object('status','failed','reason','ORIGINAL_BINDING_CHANGED_OR_LOCKED'); end if;
  if not security.coverage_identity_allowed(j.provider_id,'cricos_code','official_url') then
    return jsonb_build_object('status','failed','reason','COURSE_IDENTITY_GATE_REFUSED'); end if;
  if exists(select from pipeline.course_link_search s where s.course_id=j.course_id and s.state in ('queued','sent','found')) then
    return jsonb_build_object('status','wait','reason','NATIVE_RELINK_IN_FLIGHT'); end if;
  if exists(select from pipeline.page_refind r where r.course_id=j.course_id and r.state='open'
    and (r.old_url is distinct from j.old_url or r.new_domain is distinct from security.site_host_v1(j.candidate_url))) then
    return jsonb_build_object('status','wait','reason','DIFFERENT_OPEN_REFIND'); end if;
  select * into retained from pipeline.evidence_artifacts e where e.id=j.evidence_id and e.content_hash=j.sha256 and e.source_url=j.candidate_url
   and e.mime_type='text/html' and e.storage_path~'[.]html[.]gz$' and (e.valid_to is null or e.valid_to>now());
  if not found then return jsonb_build_object('status','failed','reason','ORIGINAL_HTML_BYTES_REQUIRED'); end if;
  if retained.source_id=security.coverage_sweep_source(j.provider_id) and retained.metadata->>'kind'='provider_course_page'
    and (retained.entity_id=j.course_id or retained.metadata->>'course_id'=j.course_id::text) and retained.metadata->>'identity_basis'='cricos_code' then
   fetching_method:=nullif(retained.metadata->>'fetched_via','');
  elsif exists(select from pipeline.ondemand_crawl_pages cp join pipeline.ondemand_crawls oc on oc.id=cp.crawl_id
    where oc.provider_id=j.provider_id and oc.requested_via='mapping_build' and oc.page_read='direct_first' and oc.state='done'
      and cp.evidence_id=retained.id and cp.sha256=retained.content_hash and cp.storage_path=retained.storage_path and cp.url=j.candidate_url
      and oc.page_url=j.candidate_url and oc.redirected_to is null and coalesce(oc.credits_used,0)=0) then
   fetching_method:='direct';
  end if;
  if fetching_method is null then return jsonb_build_object('status','failed','reason','CAPTURE_OR_NATIVE_PROVENANCE_MISSING','evidence_id',j.evidence_id); end if;
  -- A finished or different native request is another owner's history. Only reopen via its normal request path.
  if exists(select from pipeline.page_refind where course_id=j.course_id and state<>'open') then
    return jsonb_build_object('status','failed','reason','EXISTING_REFIND_REQUIRES_NEW_NATIVE_REQUEST'); end if;
  insert into pipeline.page_refind(course_id,provider_id,old_url,old_basis,new_domain,reason,state)
   values(j.course_id,j.provider_id,j.old_url,bound.basis,security.site_host_v1(j.candidate_url),'Retained CRICOS-verified current-edition course page','open')
   on conflict(course_id) do nothing;
  perform security.course_link_bind_v1(j.course_id,j.provider_id,j.candidate_url,'cricos_code_on_page');
  if not exists(select from pipeline.coverage_course_pages where course_id=j.course_id and provider_id=j.provider_id and url=j.candidate_url and status='bound') then
    raise exception 'Native course bind declined the pinned candidate'; end if;
  recorded:=public.svc_coverage_read_record(j.course_id,'read',case when retained.metadata->>'page_status'~'^[0-9]{3}$' then (retained.metadata->>'page_status')::int end,
    fetching_method,'cricos_code',retained.storage_path,j.sha256,jsonb_build_object('final_url',j.candidate_url,'reused_reader_job',j.reader_job,'original_evidence_id',j.evidence_id));
  -- The native reader may create its own source registration for the identical stored file.
  if not exists(select from pipeline.evidence_artifacts e where e.id=(recorded->>'evidence_id')::uuid and e.source_url=j.candidate_url
   and e.content_hash=retained.content_hash and e.storage_path=retained.storage_path
   and (e.entity_id=j.course_id or e.metadata->>'course_id'=j.course_id::text) and (e.valid_to is null or e.valid_to>now()))
   then raise exception 'Native reader did not bind the same official stored bytes'; end if;
  update pipeline.page_moved_jobs set bound_evidence_id=(recorded->>'evidence_id')::uuid,updated_at=now() where gap_id=p_gap returning * into j;
  update pipeline.page_refind set state='replaced',decided_at=now(),result_url=j.candidate_url
    where course_id=j.course_id and old_url=j.old_url and state='open' and new_domain=security.site_host_v1(j.candidate_url);
 end if;
 select cp.evidence_id,cp.identity_basis,cp.url into verified from pipeline.coverage_course_pages cp
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.content_hash=j.sha256 and e.source_url=j.candidate_url and e.storage_path is not null
 where cp.course_id=j.course_id and cp.provider_id=j.provider_id and cp.status='bound' and cp.read_status='read'
  and cp.identity_basis='cricos_code' and cp.url=j.candidate_url and cp.evidence_id=coalesce(j.bound_evidence_id,j.evidence_id);
 if found then return security.page_moved_official_v1(p_gap); end if;
 return jsonb_build_object('status','wait','reason','EXACT_NATIVE_RELINK_RECEIPT_PENDING','course_id',j.course_id,'url',j.candidate_url);
end $function$;

-- 6. G1: the class targets (lane A) and the index target
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values
 ('brain-calendar-missing', null,
  'select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.calendar_missing.batch_size'',0)::int,array[''calendar_missing''],security.pipeline_num_v1(''brain.calendar_missing.budget_seconds'',15)::int)',
  md5('select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.calendar_missing.batch_size'',0)::int,array[''calendar_missing''],security.pipeline_num_v1(''brain.calendar_missing.budget_seconds'',15)::int)'),
  '2-59/5 * * * *', 'A', 5, true, 'live', 15000, interval '1 hour',
  'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0): missing calendars, on their own; starts taking records when brain.calendar_missing.batch_size is above 0.'),
 ('brain-mapping-incomplete', null,
  'select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.mapping_incomplete.batch_size'',0)::int,array[''mapping_incomplete''],security.pipeline_num_v1(''brain.mapping_incomplete.budget_seconds'',20)::int)',
  md5('select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.mapping_incomplete.batch_size'',0)::int,array[''mapping_incomplete''],security.pipeline_num_v1(''brain.mapping_incomplete.budget_seconds'',20)::int)'),
  '3-59/5 * * * *', 'A', 5, true, 'live', 20000, interval '1 hour',
  'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0): incomplete mappings, on their own; starts taking records when brain.mapping_incomplete.batch_size is above 0.'),
 ('brain-page-moved', null,
  'select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.page_moved.batch_size'',0)::int,array[''page_moved''],security.pipeline_num_v1(''brain.page_moved.budget_seconds'',20)::int)',
  md5('select security.brain_governed_classes_v2(security.pipeline_num_v1(''brain.page_moved.batch_size'',0)::int,array[''page_moved''],security.pipeline_num_v1(''brain.page_moved.budget_seconds'',20)::int)'),
  '4-59/5 * * * *', 'A', 5, true, 'live', 20000, interval '1 hour',
  'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0): moved pages, on their own, proved from the stored CRICOS index; starts taking records when brain.page_moved.batch_size is above 0.'),
 ('page-cricos-index', null, 'select security.page_cricos_index_tick_v1()', md5('select security.page_cricos_index_tick_v1()'),
  '*/2 * * * *', 'A', 6, true, 'live', 20000, interval '1 hour',
  'CF-247 s1940 (Platform Admin approval 13 Dec 2026 11:43, P0): records once, for every stored page reading, the CRICOS codes the page prints.')
on conflict (target_code) do nothing;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values
 ('brain-calendar-missing', 'Platform upkeep', 24, 'Process university evidence: missing calendars',
  'Every 5 minutes: the brain''s steps for universities missing an approved calendar, up to brain.calendar_missing.batch_size records inside brain.calendar_missing.budget_seconds.', 6, true, null),
 ('brain-mapping-incomplete', 'Platform upkeep', 24, 'Process university evidence: incomplete mappings',
  'Every 5 minutes: the brain''s steps for universities whose mapping is incomplete, up to brain.mapping_incomplete.batch_size records inside brain.mapping_incomplete.budget_seconds.', 6, true, null),
 ('brain-page-moved', 'Platform upkeep', 24, 'Process university evidence: moved course pages',
  'Every 5 minutes: the brain''s steps for course pages that moved, proved from the stored CRICOS index, up to brain.page_moved.batch_size records inside brain.page_moved.budget_seconds.', 6, true, null),
 ('page-cricos-index', 'Platform upkeep', 24, 'Index the CRICOS codes printed on stored pages',
  'Every 2 minutes: reads the next stored page readings once and records the CRICOS codes each page prints, so moved-page proofs read only the pages that name the course.', 6, true, null)
on conflict (jobname) do nothing;

-- 7. housekeeping (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('job', 'university-evidence-steps', 'Platform', 'Platform upkeep', 'Brain steps for calendar_missing, mapping_incomplete and page_moved together', 'retiring', '{}',
  'brain-calendar-missing, brain-mapping-incomplete, brain-page-moved (CF-247 s1940)', null, current_date + 14, '{}'::jsonb,
  'CF-247 s1940 (P0, Platform Admin 13 Dec 2026 11:35 and 11:43): paused by the Platform Admin; switched off by them after the acceptance runs of the class targets', now(), now()),
 ('function', 'security.page_moved_proof_v1', 'Platform', 'Platform upkeep', 'Moved-page proof reading every stored page of the university', 'retiring', '{}',
  'security.page_moved_proof_v2 (CF-247 s1940)', null, current_date + 14, '{}'::jsonb, 'CF-247 s1940: no longer called; dropped by a paste file after hygiene.retire_after_days', now(), now())
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
  note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();
