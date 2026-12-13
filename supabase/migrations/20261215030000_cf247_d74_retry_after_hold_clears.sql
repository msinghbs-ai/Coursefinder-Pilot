-- CF-247 "D74 retry after a hold clears" (D74 check machinery: generic engine work, RULE 0.1).
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 09:16 AEDT, in the main chat, about D74 not
--   re-trying rows it had proved but refused: "Why, engine needs to admit the data of missing fees, find out exactly the reason of it not
--   accepting. We are running circles around engine rejecting the data admittance proved over and over again. Its should be for any field.
--   Find and fix it right now".
--
-- The cause (verified live by COORD-S1 and S1-Build-D74-Retry, 11 Dec 2026):
--   * security.d74_job_settled_v1 settles a job when its judgement's inputs key is unchanged and its outcome is complete or held. The key covers
--     the mapping, qualified versions, calendar decisions, reader rules, d74.* settings and the build. It does not cover anything that refuses a
--     proved row at the write and later clears: a held golden page (security.mdg_write_fence_trg_v1), another owner's write fence, a manual
--     lock (security.manual_fact_guard), the identity gate (security.course_fee_identity_gate_tg), the course's bound page. When such a hold
--     cleared, the job stayed settled and its proved-but-refused rows were never judged again.
--   * Inside a job, a row with any earlier disposition in that job is never judged again (the "not exists ... d74_row_dispositions" filter of
--     each batch writer), and the row's judgement key (security.d74_judgement_key_v1) left the write-side state out too.
--   * Live 11 Dec: 132 fee rows (5 universities, 11 jobs) last judged NATIVE_FEE_ROW_REFUSED with writer reason GOLDEN_PAGE_HOLD; every
--     golden page was clear by 09:10 AEDT and nothing re-judged them.
--
-- The fix, for every field D74 writes (fees, intakes, English), with no university value:
--   1. security.d74_write_block_fp_v1(provider, field, course): a fingerprint of the write-side state that can refuse a proved row and later
--      clear: the golden pages of the field's module (id:held), the identity policy (admission identities of the university's country, its
--      adapter admission) and the gate switches; for a course, a manual lock on the field, another owner's live write fence on it (D74's own
--      batch claims are not a block), and the course's bound page.
--   2. security.d74_judgement_key_v1 includes that fingerprint, so a row's skip (security.d74_row_unchanged_v1) ends when the state changes.
--   3. security.d74_row_retry_due_v1: a row whose last judgement was a write-side refusal (security.d74_write_refusal_reasons_v1) and whose
--      judgement key has changed since is judged again, in the same job too. Each batch writer (fees, intakes, IELTS, other English tests)
--      takes it beside the official-link re-check.
--   4. security.d74_write_refusals_fp_v1(provider, job, field, year): null when the job has no row last refused at the write; otherwise the
--      fingerprint of those rows' write-side state. security.d74_job_judged_v1 records it (new column d74_job_judgements.write_block_fp) and
--      security.d74_job_settled_v1 settles a job only while it is unchanged. A job with no write-side refusals settles exactly as before.
--   The fingerprint is kept beside the inputs key, not inside security.d74_job_inputs_key_v1: that key also keys the stored page proofs
--   (d74_proof_checkpoints, d74_proof_claims, d74_proof_parks), and a hold that changes is no reason to prove a page again.
--   The work is taken by the existing ticks and their settings (d74.field_jobs_per_tick, d74.intake_jobs_per_tick, d74.fields_tick_seconds,
--   d74.intakes_tick_seconds, d74.field_rows_per_batch, d74.intake_rows_per_batch); no budget is changed.
--
-- Consolidated in the same pull request (COORD-S1, 11 Dec 2026 09:30, at the Platform Admin's request), because proof capacity spent on
-- held values and on thrown-away proofs is what kept the proved rows waiting:
--   5. No re-proof of held values (Platform Admin approval by name, 11 Dec 2026 08:04 AEDT, "Fixes under way" in the v7.2 flow):
--      security.d74_page_value_held_v1 leaves a stored page out of a job's proof pages (security.d74_proof_kind_pages_v1) when every row D74
--      last judged on that page was ADMITTED or FIELD_ALREADY_FILLED, each of those courses' active value for the field was admitted from a
--      copy with the same sha256, and nothing that could change the reading has changed since: the copy (sha256), the reader build and the
--      mapping version and sha of the job, the reader rules of the field (university, country and global), and the judgement settings.
--      A page with a pending official-link re-check, or any other last reason, is proved as before.
--   6. Inputs-key churn: security.d74_job_inputs_key_v1 keyed max(updated_at) of every d74.* setting, so changing a tick size or a time budget
--      superseded every in-flight proof of every university. It now keys the values of the settings a judgement reads
--      (security.d74_judgement_settings_fp_v1: every d74.* setting except sizes and times by unit, security.d74_operational_units_v1; fee
--      levels for fees only). The reader rules part is unchanged: a global rule of the field is read for every university.
--
-- Replaces: security.d74_job_settled_v1 (md5 d60fe3d8468e350d5dc31c6ec68051ef, whole body), security.d74_judgement_key_v1
--   (e85d4b63017c281ecc1bfce9f550098c), security.d74_job_judged_v1 (9dd5f1a072d8a45324a27f67258e707e), security.d74_fee_batch_v1
--   (89917e1f111021d4eec5c883500bf938), security.d74_intake_batch_v1 (b4485bd6f9c5ceeeb0ed34366cad9432), security.d74_english_batch_v1
--   (f250a49556374b59f2bad64c66940b5a), security.d74_english_test_batch_v1 (26cc29aafa9dfadc067e9675aa21d730): exact md5-guarded edits in
--   place, each found the stated number of times; security.d74_job_inputs_key_v1 (c668014f359b55ad42d968b1003df8a4) and
--   security.d74_proof_kind_pages_v1 (29cc358ba147c1635adc03f09ea8812e): exact md5-guarded edits (items 5 and 6).
--   security.d74_row_unchanged_v1 (c27be83ec39c4423b59a5dec45e9dfef) is checked and left as it is.
-- Retires: the settlement that ignored write-side holds; the one-judgement-per-job rule for rows refused at the write; the re-proof of values
--   held from the same copy; the inputs key's max(updated_at) over every d74.* setting.
-- One new column (pipeline.d74_job_judgements.write_block_fp). G1: no job. G2: no operational value (sizes and times stay the existing
-- settings). G3: no consumer object. No catalogue value (no university, URL, course, word list, pattern, amount or date). Manual locks and
-- write fences are read, never changed. Cron untouched. Nothing dropped or deleted. The pilot write validator md5 covers none of these functions.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.d74_job_inputs_key_v1(uuid,text,integer,text)', 'c668014f359b55ad42d968b1003df8a4'),
    ('security.d74_job_settled_v1(uuid,uuid,text,integer,text)', 'd60fe3d8468e350d5dc31c6ec68051ef'),
    ('security.d74_row_unchanged_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)', 'c27be83ec39c4423b59a5dec45e9dfef'),
    ('security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)', 'e85d4b63017c281ecc1bfce9f550098c'),
    ('security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)', '9dd5f1a072d8a45324a27f67258e707e'),
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '89917e1f111021d4eec5c883500bf938'),
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'b4485bd6f9c5ceeeb0ed34366cad9432'),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'f250a49556374b59f2bad64c66940b5a'),
    ('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', '26cc29aafa9dfadc067e9675aa21d730'),
    ('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)', '29cc358ba147c1635adc03f09ea8812e')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'D74 retry pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

alter table pipeline.d74_job_judgements add column if not exists write_block_fp text;
comment on column pipeline.d74_job_judgements.write_block_fp is
  'CF-247 D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): security.d74_write_refusals_fp_v1 when the job was judged; null when no row of the job was last refused at the write. The job is settled only while it is unchanged';

-- 1. the reasons that mean "proved, but refused at the write": the writer, a hold, a lock, a fence or a binding refused it, not the proof
create or replace function security.d74_write_refusal_reasons_v1()
 returns text[]
 language sql
 immutable
 set search_path to ''
as $f$
  select array[
    -- fees (security.d74_fee_batch_v1 from security.native_fee_admit_v1)
    'NATIVE_FEE_ROW_REFUSED', 'NATIVE_FEE_IDENTITY_HELD', 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING', 'NATIVE_FEE_LOCK_OR_FENCE', 'SUPERSEDE_RECEIPT_MISSING',
    -- intakes (security.d74_intake_batch_v1)
    'NATIVE_ROW_REFUSED', 'NATIVE_FENCE_OR_DUPLICATE',
    -- English (security.d74_english_batch_v1, security.d74_english_test_batch_v1)
    'ELR_NATIVE_ROW_REFUSED', 'ELR_NATIVE_ADMISSION_HELD', 'ELR_NATIVE_EVIDENCE_UNBOUND', 'MANUAL_LOCK', 'TEST_WRITE_ROLLED_BACK', 'ENGLISH_BANDS_GATE_HELD',
    -- every field
    'SUPERSEDE_ROLLED_BACK']::text[]
$f$;
comment on function security.d74_write_refusal_reasons_v1() is
  'CF-247 D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): the D74 row reasons that mean a proved row was refused at the write (writer, hold, lock, fence, binding or gate), for fees, intakes and English. Engine reason codes only.';

-- 2. the write-side state that can refuse a proved row and later clear
create or replace function security.d74_write_block_fp_v1(p_provider uuid, p_field text, p_course uuid default null)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $f$
  select md5(concat_ws('|', p_field,
    -- golden pages of the field's module: while one is held every write of the module is refused (security.mdg_write_fence_trg_v1)
    (select coalesce(string_agg(g.id::text || ':' || g.held::text, ',' order by g.id), '-')
       from pipeline.module_golden_pages g where g.provider_id = p_provider and g.module = p_field),
    -- the identity policy the identity gate reads (security.course_fee_identity_gate_tg, security.coverage_identity_allowed)
    (select coalesce(md5(string_agg(a.active::text || ':' || coalesce(a.identities::text, ''), ',' order by a.country_id)), '-')
       from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id where p.id = p_provider),
    (select coalesce(md5(string_agg(coalesce(u.enabled::text, '') || ':' || coalesce(u.admit::text, '') || ':' || coalesce(u.admit_fields::text, ''), ',' order by u.provider_id)), '-')
       from pipeline.uni_adapters u where u.provider_id = p_provider),
    -- the write gates' switches and the identity settings
    (select coalesce(md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)), '-') from pipeline.platform_toolset_settings s
      where s.toolset_key = 'pipeline' and (s.key like 'gates.%' or s.key like 'fees.identity%' or s.key like 'identity.%')),
    case when p_course is null then '-' else concat_ws(':',
      -- a manual lock on the course's field (security.manual_fact_guard); read only
      (select coalesce(string_agg(l.field, ',' order by l.field), '-') from pipeline.manual_locks l
        where l.entity = 'course' and l.entity_id = p_course
          and l.field in ('all', case p_field when 'fees' then 'tuition' else p_field end, case p_field when 'fees' then 'fees' end)),
      -- another owner's live write fence on the course's field (security.mdg_write_fence_trg_v1); D74's own batch claims are not a block
      exists (select from pipeline.work_resource_claims c
               where c.resource_key = security.mdg_fence_key_v1(p_course, p_field) and c.state = 'active' and c.lease_until > now()
                 and c.owner not like 'd74:%')::text,
      -- the course's bound page (the identity gate and the English evidence binding read it)
      (select coalesce(p.status, '') || ':' || coalesce(p.read_status, '') || ':' || coalesce(p.evidence_id::text, '') || ':' || coalesce(p.identity_basis, '') || ':' || coalesce(p.basis, '')
         from pipeline.coverage_course_pages p where p.course_id = p_course)) end))
$f$;
comment on function security.d74_write_block_fp_v1(uuid, text, uuid) is
  'CF-247 D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): fingerprint of the write-side state that can refuse a proved D74 row and later clear (golden-page holds of the module, identity policy and gate switches; for a course: manual lock, another owner''s live write fence, bound page). Reads only.';

-- 3. the job-level fingerprint: null when no row of the job was last refused at the write
create or replace function security.d74_write_refusals_fp_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $f$
  with r as materialized (
    select distinct d.course_id
      from pipeline.d74_row_judgements j
      join pipeline.d74_field_batches b on b.id = j.batch_id and b.job_id = p_job
      left join pipeline.d74_row_dispositions d on (d.batch_id, d.evidence_id, d.row_number) = (j.batch_id, j.evidence_id, j.row_number)
     where (j.provider_id, j.field, j.reporting_year) = (p_provider, p_field, p_year)
       and j.reason = any (security.d74_write_refusal_reasons_v1()))
  select case when exists (select from r)
              then md5(string_agg(security.d74_write_block_fp_v1(p_provider, p_field, r.course_id), ',' order by r.course_id nulls first)) end
    from r
$f$;
comment on function security.d74_write_refusals_fp_v1(uuid, uuid, text, integer) is
  'CF-247 D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): null when no row of the job was last refused at the write; otherwise the write-side fingerprint of those rows (security.d74_write_block_fp_v1). Recorded by security.d74_job_judged_v1 and compared by security.d74_job_settled_v1.';

-- 4. a row refused at the write is judged again once its judgement key (which now holds the write-side state) has changed
create or replace function security.d74_row_retry_due_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
 returns boolean
 language plpgsql
 stable security definer
 set search_path to ''
as $f$
declare held text;
begin
  select j.judgement_key into held from pipeline.d74_row_judgements j
   where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, p_field, p_year, p_evidence, p_row)
     and j.reason = any (security.d74_write_refusal_reasons_v1());
  if held is null then return false; end if;
  return held is distinct from security.d74_judgement_key_v1(p_provider, p_job, p_field, p_year, p_evidence, p_row, p_course, p_quote);
end $f$;
comment on function security.d74_row_retry_due_v1(uuid, uuid, text, integer, uuid, bigint, uuid, text) is
  'CF-247 D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): true when the row was last refused at the write (security.d74_write_refusal_reasons_v1) and its judgement key, which holds the write-side state, has changed since. The batch writers then judge it again, in the same job too.';

-- 5. a job is settled only while the write-side state of its refused rows is unchanged
create or replace function security.d74_job_settled_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select coalesce((select case when j.inputs_key = p_key and j.outcome in ('complete', 'held')
                               -- D74 retry after a hold clears (11 Dec 2026): and the write-side state of its refused rows is as it was judged
                               then j.write_block_fp is not distinct from security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year)
                               else false end
                     from pipeline.d74_job_judgements j where (j.provider_id, j.job_id, j.field, j.reporting_year) = (p_provider, p_job, p_field, p_year)),
                  case when p_field = 'intakes'
                       then exists (select from pipeline.d74_intake_job_completion c where (c.provider_id, c.job_id, c.reporting_year) = (p_provider, p_job, p_year))
                       else exists (select from pipeline.d74_field_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p_provider, p_job, p_field, p_year)) end
                    and security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year) is null)
$function$;

-- one helper for the exact edits: the old text must be found exactly p_times times
create or replace function pg_temp.d74retry_edit(p_sig text, p_old text, p_new text, p_times int) returns void language plpgsql as $f$
declare v_def text := pg_get_functiondef(p_sig::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, p_old, ''))) / length(p_old) <> p_times then
    raise exception 'D74 retry: an edit of % is not found exactly % time(s)', p_sig, p_times;
  end if;
  execute replace(v_def, p_old, p_new);
end $f$;

-- 6. the row's judgement key holds the write-side state
select pg_temp.d74retry_edit('security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)',
  $a$where c.provider_id=p_provider) else '-' end))$a$,
  $a$where c.provider_id=p_provider) else '-' end,
    -- D74 retry after a hold clears (11 Dec 2026): the write-side state that can refuse the row and later clear
    security.d74_write_block_fp_v1(p_provider,p_field,p_course)))$a$, 1);

-- 7. the job's judgement records the write-side fingerprint of its refused rows
select pg_temp.d74retry_edit('security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)',
  $a$(provider_id, job_id, field, reporting_year, inputs_key, outcome, reason, batch_id)$a$,
  $a$(provider_id, job_id, field, reporting_year, inputs_key, outcome, reason, batch_id, write_block_fp)$a$, 1);
select pg_temp.d74retry_edit('security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)',
  $a$then coalesce(p_result->>'batch_id', p_result->>'id')::uuid end)$a$,
  $a$then coalesce(p_result->>'batch_id', p_result->>'id')::uuid end,
          security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year))  -- D74 retry after a hold clears (11 Dec 2026)$a$, 1);
select pg_temp.d74retry_edit('security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)',
  $a$set outcome = excluded.outcome, reason = excluded.reason,$a$,
  $a$set outcome = excluded.outcome, reason = excluded.reason, write_block_fp = excluded.write_block_fp,$a$, 1);

-- 8. each batch writer judges again a row refused at the write whose write-side state has changed, in the same job too
select pg_temp.d74retry_edit('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or not security.d74_row_unchanged_v1($a$,
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or not security.d74_row_unchanged_v1($a$, 1);
select pg_temp.d74retry_edit('security.d74_intake_batch_v1(uuid,uuid,integer,integer)',
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or not security.d74_row_unchanged_v1($a$,
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) or not security.d74_row_unchanged_v1($a$, 1);
select pg_temp.d74retry_edit('security.d74_english_batch_v1(uuid,uuid,integer,integer)',
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'english',p.evidence_id,p.row_number) or not security.d74_row_unchanged_v1($a$,
  $a$where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'english',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or not security.d74_row_unchanged_v1($a$, 1);
select pg_temp.d74retry_edit('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)',
  $a$where security.d74_official_link_recheck_ready_v1(p_provider, p_job, p_year, 'english', p.evidence_id, p.row_number) or not security.d74_row_unchanged_v1($a$,
  $a$where security.d74_official_link_recheck_ready_v1(p_provider, p_job, p_year, 'english', p.evidence_id, p.row_number) or security.d74_row_retry_due_v1(p_provider, p_job, 'english', p_year, p.evidence_id, p.row_number, p.course_id, p.quote) or not security.d74_row_unchanged_v1($a$, 1);

-- 9. the settings a judgement reads: every d74.* setting except sizes and times (by unit); the fee levels for fees only
create or replace function security.d74_operational_units_v1()
 returns text[]
 language sql
 immutable
 set search_path to ''
as $f$
  select array['seconds', 'minutes', 'hours', 'batches', 'pages', 'chunks', 'runs', 'rows', 'receipts', 'jobs', 'bytes']::text[]
$f$;
comment on function security.d74_operational_units_v1() is
  'CF-247 D74 retry after a hold clears (11 Dec 2026): the setting units of sizes and times (how much and how often D74 works), which never change what a judgement reads. Engine units only.';

create or replace function security.d74_judgement_settings_fp_v1(p_field text)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $f$
  select coalesce(md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)), '-')
    from pipeline.platform_toolset_settings s
   where s.toolset_key = 'pipeline' and s.key like 'd74.%'
     and not (coalesce(s.unit, '') = any (security.d74_operational_units_v1()))
     and (p_field = 'fees' or s.key not like 'd74.fee\_level.%')
$f$;
comment on function security.d74_judgement_settings_fp_v1(text) is
  'CF-247 D74 retry after a hold clears (11 Dec 2026): fingerprint of the values of the d74.* settings a judgement of the field reads (sizes and times excluded by unit; fee levels for fees only). Part of security.d74_job_inputs_key_v1.';

select pg_temp.d74retry_edit('security.d74_job_inputs_key_v1(uuid,text,integer,text)',
  $a$(select coalesce(max(s.updated_at)::text, '-') from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key like 'd74.%'),$a$,
  $a$security.d74_judgement_settings_fp_v1(p_field),  -- D74 retry (11 Dec 2026): the values of the settings a judgement reads, not every d74.* change$a$, 1);

-- 10. no re-proof of a value held from the same copy (Platform Admin approval by name, 11 Dec 2026 08:04 AEDT)
create or replace function security.d74_job_mapping_fp_v1(p_job uuid, p_provider uuid)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $f$
  select coalesce(md5(string_agg(coalesce(m->>'mapping_version', '') || ':' || coalesce(m->>'mapping_sha256', ''), ',' order by m->>'mapping_version')), '-')
    from pipeline.reader_job_manifests mf
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
   where mf.job_id = p_job and m->>'provider_id' = p_provider::text
$f$;
comment on function security.d74_job_mapping_fp_v1(uuid, uuid) is
  'CF-247 D74 retry after a hold clears (11 Dec 2026): the mapping version and sha a reader job carried for a university.';

create or replace function security.d74_value_from_copy_v1(p_course uuid, p_field text, p_year integer, p_sha text)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $f$
  select coalesce(p_sha, '') <> '' and case p_field
    when 'fees' then exists (select from catalogue.course_fees f join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.content_hash = p_sha
                              where f.course_id = p_course and f.status = 'active' and f.audience = 'international'
                                and f.fee_type = 'provider_current_tuition' and f.fee_year = p_year)
    when 'intakes' then exists (select from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = i.evidence_id and e.content_hash = p_sha
                                 where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year)
    when 'english' then exists (select from catalogue.course_english_requirements r join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash = p_sha
                                 where r.course_id = p_course and r.status = 'active')
    else false end
$f$;
comment on function security.d74_value_from_copy_v1(uuid, text, integer, text) is
  'CF-247 D74 retry after a hold clears (11 Dec 2026): true when the course''s active value for the field (fees and intakes of the year) was admitted from a stored copy with this sha256.';

create or replace function security.d74_page_value_held_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer, p_evidence uuid, p_sha text)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $f$
  with f as materialized (select case when p_kind = 'english_tests' then 'english' else p_kind end fld),
  lj as materialized (
    select j.row_number, j.reason, j.judged_at, b.job_id, d.course_id, d.sha256
      from f join pipeline.d74_row_judgements j on (j.provider_id, j.field, j.reporting_year, j.evidence_id) = (p_provider, f.fld, p_year, p_evidence)
      left join pipeline.d74_field_batches b on b.id = j.batch_id
      left join pipeline.d74_row_dispositions d on (d.batch_id, d.evidence_id, d.row_number) = (j.batch_id, j.evidence_id, j.row_number)),
  t as materialized (select min(lj.judged_at) judged_at from lj),
  cur as materialized (select rj.reader_build, security.d74_job_mapping_fp_v1(rj.id, p_provider) mapping from pipeline.reader_jobs rj where rj.id = p_job)
  select coalesce(p_sha, '') <> ''
     and exists (select from lj)
     -- every row D74 last judged on the page was admitted or already filled, for a course, from this copy
     and not exists (select from lj where lj.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED') or lj.course_id is null or lj.job_id is null
                                       or lj.sha256 is distinct from p_sha)
     -- each course's active value came from a copy with the same sha256
     and not exists (select from (select distinct lj.course_id from lj) c cross join f where not security.d74_value_from_copy_v1(c.course_id, f.fld, p_year, p_sha))
     -- judged on the same reader build and mapping version as this job
     and not exists (select from (select distinct lj.job_id from lj) pj join pipeline.reader_jobs rj on rj.id = pj.job_id cross join cur
                      where rj.reader_build is distinct from cur.reader_build or security.d74_job_mapping_fp_v1(rj.id, p_provider) is distinct from cur.mapping)
     -- no reader rule of the field (university, country or global) and no judgement setting changed since
     and not exists (select from pipeline.reader_rules r cross join f cross join t
                      where r.field in (f.fld, 'all') and (r.provider_id is null or r.provider_id = p_provider)
                        and greatest(r.created_at, coalesce(r.retired_at, r.created_at)) >= t.judged_at)
     and not exists (select from pipeline.reader_rules_country r cross join f cross join t
                      where r.field in (f.fld, 'all') and greatest(r.created_at, coalesce(r.retired_at, r.created_at)) >= t.judged_at
                        and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider))
     and not exists (select from pipeline.platform_toolset_settings s cross join f cross join t
                      where s.toolset_key = 'pipeline' and s.key like 'd74.%' and s.updated_at >= t.judged_at
                        and not (coalesce(s.unit, '') = any (security.d74_operational_units_v1()))
                        and (f.fld = 'fees' or s.key not like 'd74.fee\_level.%'))
     -- no official-link re-check of the page is waiting
     and not exists (select from pipeline.d74_official_link_rechecks o cross join f
                      where o.provider_id = p_provider and o.evidence_id = p_evidence and o.field = f.fld and o.reporting_year = p_year and o.rechecked_batch_id is null)
$f$;
comment on function security.d74_page_value_held_v1(uuid, uuid, text, integer, uuid, text) is
  'CF-247 no re-proof of held values (Platform Admin approval by name, 11 Dec 2026 08:04 AEDT): true when every row D74 last judged on the stored page was admitted or already filled from a copy with the same sha256, each course''s active value came from such a copy, and the reader build, mapping version, reader rules and judgement settings are unchanged since. The page is then left out of the job''s proof pages.';

select pg_temp.d74retry_edit('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)',
  $a$where not (pg.evidence_id = any (c.cp))$a$,
  $a$where not (pg.evidence_id = any (c.cp))
    and not security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)  -- no re-proof of held values (11 Dec 2026 08:04)$a$, 1);

comment on function security.d74_job_settled_v1(uuid, uuid, text, integer, text) is
  'CF-247 gold1-fix item 2: a job is settled when judged complete or held on the current inputs key; D74 retry after a hold clears (Platform Admin 11 Dec 2026 09:16): and only while the write-side fingerprint of its refused rows (security.d74_write_refusals_fp_v1) is as it was judged.';

-- read-back: every edit is in place and behaves
do $rb$
declare d text; s text;
begin
  if position('security.d74_write_block_fp_v1(p_provider,p_field,p_course)' in pg_get_functiondef('security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)'::regprocedure)) = 0 then
    raise exception 'D74 retry read-back failed: the judgement key does not hold the write-side state';
  end if;
  d := pg_get_functiondef('security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)'::regprocedure);
  if position('batch_id, write_block_fp)' in d) = 0 or position('write_block_fp = excluded.write_block_fp' in d) = 0 then
    raise exception 'D74 retry read-back failed: the job judgement does not record the write-side fingerprint';
  end if;
  if position('security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year)' in pg_get_functiondef('security.d74_job_settled_v1(uuid,uuid,text,integer,text)'::regprocedure)) = 0 then
    raise exception 'D74 retry read-back failed: settlement does not compare the write-side fingerprint';
  end if;
  foreach s in array array['security.d74_fee_batch_v1(uuid,uuid,integer,integer)', 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)',
                           'security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'security.d74_english_test_batch_v1(uuid,uuid,integer,integer)'] loop
    if position('security.d74_row_retry_due_v1(' in pg_get_functiondef(s::regprocedure)) = 0 then
      raise exception 'D74 retry read-back failed: % does not take a row due for retry', s;
    end if;
  end loop;
  d := pg_get_functiondef('security.d74_job_inputs_key_v1(uuid,text,integer,text)'::regprocedure);
  if position('security.d74_judgement_settings_fp_v1(p_field)' in d) = 0 or position('max(s.updated_at)' in d) > 0 then
    raise exception 'D74 retry read-back failed: the inputs key still keys every d74.* setting change';
  end if;
  if position('security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)' in pg_get_functiondef('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure)) = 0 then
    raise exception 'D74 retry read-back failed: the proof pages still include values held from the same copy';
  end if;
  if security.d74_judgement_settings_fp_v1('english') = security.d74_judgement_settings_fp_v1('fees') then
    raise exception 'D74 retry read-back failed: the fee levels are not limited to fees';
  end if;
end $rb$;
