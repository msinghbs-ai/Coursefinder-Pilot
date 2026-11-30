-- CF-247 s1395 (30 Nov 2026, S1-Build; Platform Admin 30 Nov 2026 09:16 AEDT "Assess and optimise Supabase resource utilisation ... Move towards
-- incremental, change-driven processing. Reduce unnecessary polling and no-op writes."): the first change-driven release.
--
-- Measured before (24 h to 30 Nov 2026 09:20 AEDT, cron.job_run_details and pg_stat_statements since 10 Aug 2026):
--   1. search.refresh_course_enrichment_core_scoped_v1 rewrote every row it was given, changed or not. The scholarship course attribute sync
--      (every 15 minutes, and its daily full pass) gives it thousands of courses: 14,964 search.course_documents rows rewritten in 24 h for
--      40 real changes (full pass 12,500 courses, 40 changed). Each rewrite recomputes the tsvector, rewrites TOAST and indexes, and its
--      statement trigger enqueues the portal search and embedding work for every row. 5 of 96 sync runs failed (a deadlock with another
--      search-document writer, statement time-outs inserting embedding jobs). The unscoped writer already skips unchanged rows.
--   2. security.coverage_ai_match_prepare_v1 (every 2 minutes): 719 runs, 473 minutes of database time (39.5 s a run, 7.6 % of all scheduled
--      time) to prepare 275 rows; 42 runs prepared anything. Each run re-tests every active course without a page (10,414) through four
--      per-course functions.
--   3. security.fee_reader_tick_v1 (each minute, works every fees.run_every_minutes): 468 minutes; its step 2b (security.fee_course_pages_enqueue_v1
--      part b) re-scans every read course page each run (about 11 s) and queued 10 pages in 24 h.
-- Change:
--   1. The scoped writer writes a row only when its enrichment hash, projection, base search text moves, or the row was written earlier in
--      the same transaction (the unscoped writer's rule). Unchanged rows are not rewritten; nothing a reader sees changes.
--   2 and 3. A shared change gate (pipeline.job_change_gates): a run that found no work records a fingerprint of its inputs; the next runs
--      skip while the fingerprint is unchanged, and run again as soon as it moves, or after the recheck setting (the safety net for inputs the
--      fingerprint does not see: holds, scope rules, identity, settings). A run that found work keeps running at full cadence. Settings:
--      change_gate.on (switch), ai_match.prepare_recheck_minutes, fees.course_pages_recheck_minutes. Part (a) of the fee enqueue (requests from
--      the course page) is not gated.
-- Replaces: search.refresh_course_enrichment_core_scoped_v1 (unchanged rows are not rewritten), security.coverage_ai_match_prepare_v1 and
--   security.fee_course_pages_enqueue_v1 (change gate)
-- Retires: nothing
-- Consumer API: no frozen object changes (search.course_documents rows and columns are written as before, only when they change).

do $g$ begin
  if md5(pg_get_functiondef('search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)'::regprocedure)) <> '5b45bbf1e39d9098d5f23de729418b2d'
     or md5(pg_get_functiondef('security.coverage_ai_match_prepare_v1(integer,integer)'::regprocedure)) <> '23d433d2d730fc8d58ffb555a686ca44'
     or md5(pg_get_functiondef('security.fee_course_pages_enqueue_v1()'::regprocedure)) <> '67b1b7db62dbd3c8e90053296f54a46a' then
    raise exception 'CF-247 s1395: a function to change is not the expected live definition';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'change_gate.on', 'Change gates: skip runs when nothing changed',
   'On (1): a background step that found no work skips its next runs while its inputs are unchanged, and runs again as soon as they change or after its recheck time. Off (0): every step runs at its schedule as before.',
   'number', to_jsonb(1), 0, 1, 'on (1) or off (0)', 3402, 'Job sizes', 'security.change_gate_skip_v1 (jobs coverage-ai-match-prepare, fee-reader)', 'CF-247 s1395 (resource optimisation, 30 Nov 2026)'),
  ('pipeline', 'ai_match.prepare_recheck_minutes', 'Course page AI match: recheck after no work',
   'When a preparation run found no course to prepare and its inputs (match rows, course pages, provider page lists, courses, rejected and blocked pages) have not changed, the next runs skip for at most this long; then a full run checks again.',
   'number', to_jsonb(30), 2, 1440, 'minutes', 3403, 'Course pages', 'security.coverage_ai_match_prepare_v1 (job coverage-ai-match-prepare)', 'CF-247 s1395 (resource optimisation, 30 Nov 2026)'),
  ('pipeline', 'fees.course_pages_recheck_minutes', 'Fee reader: recheck course pages after no work',
   'When the course page scan of the fee reader queued nothing and its inputs (read course pages, the fee queue, pending tuition reviews, the fee countries) have not changed, the scan skips for at most this long; then a full scan checks again. Requests from the course page are never held.',
   'number', to_jsonb(30), 2, 1440, 'minutes', 3404, 'Job sizes', 'security.fee_course_pages_enqueue_v1 (job fee-reader)', 'CF-247 s1395 (resource optimisation, 30 Nov 2026)')
on conflict do nothing;

create table if not exists pipeline.job_change_gates (
  gate_key text primary key,
  fingerprint text,
  quiet_since timestamptz,
  last_run_at timestamptz,
  last_yield integer,
  runs bigint not null default 0,
  skips bigint not null default 0,
  updated_at timestamptz not null default now());
comment on table pipeline.job_change_gates is 'CF-247 s1395: one row per change-gated background step. A run that found no work stores the fingerprint of its inputs and quiet_since; later runs skip (skips) while the fingerprint is unchanged and the recheck time has not passed. Written by security.change_gate_record_v1 and security.change_gate_skip_v1 only.';
revoke all on pipeline.job_change_gates from public, anon, authenticated;

create or replace function security.change_gate_skip_v1(p_key text, p_fingerprint text, p_recheck_minutes integer)
 returns boolean
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s1395: true when the step may skip this run: gates on, its last run found no work, its inputs are unchanged and the recheck time has not passed
declare v boolean;
begin
  if security.pipeline_num_v1('change_gate.on', 1) < 1 or p_fingerprint is null then return false; end if;
  update pipeline.job_change_gates g set skips = g.skips + 1, updated_at = now()
   where g.gate_key = p_key and g.quiet_since is not null and g.fingerprint = p_fingerprint
     and g.quiet_since > now() - make_interval(mins => greatest(coalesce(p_recheck_minutes, 0), 1))
  returning true into v;
  return coalesce(v, false);
end $function$;

create or replace function security.change_gate_record_v1(p_key text, p_fingerprint text, p_yield integer)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s1395: a run of a gated step has finished; no work found (p_yield 0) makes the gate quiet from now with this fingerprint
begin
  insert into pipeline.job_change_gates as g (gate_key, fingerprint, quiet_since, last_run_at, last_yield, runs, updated_at)
  values (p_key, p_fingerprint, case when coalesce(p_yield, 0) = 0 then now() end, now(), coalesce(p_yield, 0), 1, now())
  on conflict (gate_key) do update set fingerprint = excluded.fingerprint, quiet_since = excluded.quiet_since, last_run_at = excluded.last_run_at,
         last_yield = excluded.last_yield, runs = g.runs + 1, updated_at = now();
end $function$;

create or replace function security.coverage_ai_match_inputs_fp_v1()
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- CF-247 s1395: what makes a course newly ready for an AI page match: match rows by state, course pages and mismatches, new or removed provider
  -- page-list URLs and courses (table counters), rejected and blocked pages; anything else is caught by ai_match.prepare_recheck_minutes
  select md5(concat_ws('|',
    (select string_agg(z.state || ':' || z.n, ',' order by z.state) from (select q.state, count(*) n from pipeline.coverage_ai_match q group by q.state) z),
    (select max(q.id)::text from pipeline.coverage_ai_match q),
    (select count(*) || ':' || count(*) filter (where p.status = 'mismatch') from pipeline.coverage_course_pages p),
    (select string_agg(s.relname || ':' || s.n_tup_ins || ':' || s.n_tup_del, ',' order by s.relname) from pg_catalog.pg_stat_user_tables s
      where (s.schemaname, s.relname) in (('pipeline', 'coverage_provider_urls'), ('catalogue', 'courses'), ('pipeline', 'page_rejections'), ('pipeline', 'course_page_blocks')))))
$function$;

create or replace function security.fee_course_pages_inputs_fp_v1()
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- CF-247 s1395: what makes a read course page newly due for the fee reader: read pages, the fee queue, pending tuition reviews, the fee countries;
  -- anything else (holds, hidden providers, identity, a fee withdrawn) is caught by fees.course_pages_recheck_minutes
  select md5(concat_ws('|',
    (select count(*) filter (where g.status = 'bound' and g.read_status = 'read') || ':' || coalesce(max(g.read_at)::text, '') from pipeline.coverage_course_pages g),
    (select count(*) || ':' || coalesce(max(q.created_at)::text, '') from pipeline.fee_reader_queue q),
    (select count(*)::text from pipeline.layer4_review_items r where r.field_code = 'provider_current_tuition_validation' and r.status = 'pending'),
    (select s.value::text from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'fees.countries')))
$function$;

revoke all on function security.change_gate_skip_v1(text, text, integer), security.change_gate_record_v1(text, text, integer),
  security.coverage_ai_match_inputs_fp_v1(), security.fee_course_pages_inputs_fp_v1() from public, anon, authenticated;

create function pg_temp.s1395_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1395: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

-- 1 the scoped search-document writer writes only rows that change
select pg_temp.s1395_patch('search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)',
  $o$    from cf_search_enrichment_stage s where d.course_id=s.course_id;$o$,
  $n$    from cf_search_enrichment_stage s where d.course_id=s.course_id
      -- s1395: only a row whose enrichment, projection or base search text moves (or that this transaction wrote already) is written
      and (d.enrichment_content_hash is distinct from s.enrichment_content_hash or d.projection_version is distinct from 'course-v3' or d.updated_at = now()
           or d.search_text is distinct from concat_ws(' ',d.course_title,d.provider_name,d.course_code,d.study_level_code,d.primary_field_name,array_to_string(d.collection_names,' '),array_to_string(d.academic_option_names,' '),d.description,nullif(trim(s.enrichment_semantic_text),'')));$n$);

-- 2 the AI page-match preparation skips while nothing changed since a run that found no work
select pg_temp.s1395_patch('security.coverage_ai_match_prepare_v1(integer,integer)',
  $o$declare r record; v jsonb := '[]'::jsonb; v_n int;$o$,
  $n$declare r record; v jsonb := '[]'::jsonb; v_n int; v_fp text; v_total int := 0;$n$);
select pg_temp.s1395_patch('security.coverage_ai_match_prepare_v1(integer,integer)',
  $o$begin
  for r in$o$,
  $n$begin
  -- s1395: change gate (pipeline.job_change_gates)
  v_fp := security.coverage_ai_match_inputs_fp_v1();
  if security.change_gate_skip_v1('coverage-ai-match-prepare', v_fp, security.pipeline_num_v1('ai_match.prepare_recheck_minutes', 30)::int) then
    return jsonb_build_array(jsonb_build_object('skipped', 'nothing changed since a run that found no work'));
  end if;
  for r in$n$);
select pg_temp.s1395_patch('security.coverage_ai_match_prepare_v1(integer,integer)',
  $o$    v := v || jsonb_build_object('provider_id', r.provider_id, 'prepared', v_n);
  end loop;$o$,
  $n$    v := v || jsonb_build_object('provider_id', r.provider_id, 'prepared', v_n);
    v_total := v_total + v_n;
  end loop;
  perform security.change_gate_record_v1('coverage-ai-match-prepare', v_fp, v_total);$n$);

-- 3 the fee reader's course page scan (part b) skips while nothing changed since a scan that queued nothing; part a is not gated
select pg_temp.s1395_patch('security.fee_course_pages_enqueue_v1()',
  $o$declare v int := 0; v2 int := 0; rq record; v_hash text;$o$,
  $n$declare v int := 0; v2 int := 0; rq record; v_hash text; v_fp text;$n$);
select pg_temp.s1395_patch('security.fee_course_pages_enqueue_v1()',
  $o$  -- b) course pages that show one international fee$o$,
  $n$  -- s1395: change gate (pipeline.job_change_gates) for the scan below
  v_fp := security.fee_course_pages_inputs_fp_v1();
  if security.change_gate_skip_v1('fee-course-pages', v_fp, security.pipeline_num_v1('fees.course_pages_recheck_minutes', 30)::int) then return v2; end if;
  -- b) course pages that show one international fee$n$);
select pg_temp.s1395_patch('security.fee_course_pages_enqueue_v1()',
  $o$  get diagnostics v = row_count;
  return v + v2;$o$,
  $n$  get diagnostics v = row_count;
  perform security.change_gate_record_v1('fee-course-pages', v_fp, v);
  return v + v2;$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) > 140 then raise exception 'post-check: active cron jobs above 140'; end if;
end $post$;
