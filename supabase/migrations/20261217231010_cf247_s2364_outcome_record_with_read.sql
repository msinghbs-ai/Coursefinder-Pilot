-- CF-247 s2364 Outcome-RecordWithRead: the run records one outcome for every course and field it read (COORD-S1 release 650; S2-BUILD-FINISH-V743
-- §4b item 4; Platform Admin 31 Dec 2026 18:20: "we need to move on if data value is not present at sources and display and mark it like that").
--   * Gap: pipeline.course_field_absence and its ten classes exist, but they are written only from the old field queue (field_enrich_items) and the
--     old gap controller, both off since 20 December. The container runs write a value where there is one and record nothing where there is none.
--   * Fix: security.reader_job_outcomes_record_v1(job) records, for a finished fields_v1 job, one outcome per bound course of each copy it read and
--     per field the job read (fees, intakes, English: the manifest's domains), through the existing table:
--       - a value read (fee_status read, intake_status read, an IELTS answer): the course's open absence row for the field is resolved;
--       - the copy says nothing of the field, and the copy is the course's own bound copy, proved (identity_basis), read on its own bytes, the
--         international view, and the university's module for the field is switched on: not_on_this_page (a verified negative for that copy only,
--         as the class says; due again when the page changes), with the reporting year, the copy, its hash and the reader version;
--       - anything else is never a negative: a failed or missing item, a domestic view, a heading or label the reader could not place (no_match,
--         ielts_label_no_score), a year it could not tie, a module not switched on, English with no IELTS label (the reader reads IELTS only), starts
--         seen as a month only: evidence_pending with the reason; a copy whose identity is not proved: identity_unresolved.
--     A person's or a list's decision (not_offered_year, not_offered_pending, not_published_for_year, explicitly_not_stated, not_applicable) is never
--     overwritten by a reading. "Not published" for the course, across its central pages, is not claimed here: the class is per copy.
--   * public.svc_reader_job_finish_v1 calls it for fields_v1 jobs after the receipt is complete; a fault in the record never fails the finish (it is
--     returned under outcomes.error). The function can also be called for a job already finished (service role or Platform Admin).
-- No new table, no image, no schedule, no setting (the re-check hours are the existing absence.pending_recheck_hours). G3 untouched. Nothing dropped
-- or deleted. No catalogue value in code: the reader's own status words are the reader's output vocabulary.
-- Replaces: nothing (the old queue's classify stays for its own items)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2364-outcome-record-with-read-contract.spec.mjs; rolled-back database test supabase/tests/s2364_outcome_record_with_read.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.reader_job_outcomes_record_v1(p_job uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2364 (release 650): one outcome per course and field a finished fields_v1 job read
declare j pipeline.reader_jobs; m pipeline.reader_job_manifests; r record; f text; v_status text; v_value boolean; v_neg boolean; v_class text; v_why text;
        k pipeline.field_absence_classes; v_mod int; n_value int := 0; n_neg int := 0; n_pending int := 0; n_identity int := 0; n_kept int := 0;
        v_keep text[] := array['not_offered_year', 'not_offered_pending', 'not_published_for_year', 'explicitly_not_stated', 'not_applicable'];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into j from pipeline.reader_jobs where id = p_job;
  if j.id is null then return jsonb_build_object('job', p_job, 'recorded', false, 'why', 'no_job'); end if;
  if j.route is distinct from 'fields_v1' then return jsonb_build_object('job', p_job, 'recorded', false, 'why', 'not_a_fields_read'); end if;
  if j.state not in ('done', 'failed', 'stopped') then return jsonb_build_object('job', p_job, 'recorded', false, 'why', 'job_not_finished'); end if;
  select * into m from pipeline.reader_job_manifests where job_id = p_job;
  for r in
    select g.course_id, g.provider_id, g.identity_basis, g.evidence_id, e.content_hash, i.status item_status, i.receipt, x.output, x.reader_version,
           x.evidence_sha256
      from pipeline.reader_job_items i
      join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
      join pipeline.evidence_artifacts e on e.id = i.evidence_id
      left join pipeline.reader_job_item_results x on x.job_id = i.job_id and x.evidence_id = i.evidence_id and x.status = 'ok'
     where i.job_id = p_job
  loop
    foreach f in array array['fees', 'intakes', 'english'] loop
      continue when m.domains is not null and not (f = any (m.domains));
      v_value := false; v_neg := false; v_why := null; v_class := null;
      if r.output is null or r.item_status is distinct from 'ok' then
        v_class := 'evidence_pending'; v_why := 'read_failed:' || coalesce(r.receipt, r.item_status, 'no_result');
      else
        v_status := case f when 'fees' then r.output ->> 'fee_status' when 'intakes' then r.output ->> 'intake_status'
                           else case when jsonb_typeof(r.output -> 'ielts') = 'object' then 'read' else coalesce(r.output -> 'null_reasons' ->> 'ielts', 'no_answer') end end;
        v_value := coalesce(v_status = 'read', false);
        -- the copy says nothing of the field (the reader's own words for "not printed")
        -- English: the reader reads the IELTS line only, so no IELTS label is not proof the copy prints no English; it stays pending.
        -- Starts: a month seen without a day is printed starts, not an absence (Rule B), so it stays pending.
        v_neg := coalesce(v_status in ('no_fee_pattern', 'no_intake_pattern'), false)
                 and not (f = 'intakes' and coalesce(r.output -> 'intake_month_only_seen', 'null'::jsonb) not in ('null'::jsonb, 'false'::jsonb, '[]'::jsonb, '{}'::jsonb));
        if not v_value then
          select s.active_version into v_mod from pipeline.mapping_module_state s where s.provider_id = r.provider_id and s.module = f and s.active_version is not null;
          if r.identity_basis is null then v_class := 'identity_unresolved'; v_why := 'copy_not_proved';
          elsif not v_neg then v_class := 'evidence_pending'; v_why := 'reader:' || coalesce(v_status, 'no_status');
          elsif r.evidence_sha256 is distinct from r.content_hash then v_class := 'evidence_pending'; v_why := 'read_not_on_current_bytes';
          elsif r.output -> 'international_view' is distinct from 'true'::jsonb then v_class := 'evidence_pending'; v_why := 'not_international_view';
          elsif v_mod is null then v_class := 'evidence_pending'; v_why := 'module_not_switched_on';
          else v_class := 'not_on_this_page'; v_why := 'reader:' || v_status || '; module v' || v_mod;
          end if;
        end if;
      end if;
      -- a person's or a list's decision stands whatever the reading says (a value read goes through admission and Layer 4, not through this record)
      if exists (select 1 from pipeline.course_field_absence a where a.course_id = r.course_id and a.field = f and a.resolved_at is null and a.absence_class = any (v_keep)) then
        n_kept := n_kept + 1; continue;
      end if;
      if v_value then
        update pipeline.course_field_absence set resolved_at = now() where course_id = r.course_id and field = f and resolved_at is null;
        n_value := n_value + 1;
        continue;
      end if;
      select * into k from pipeline.field_absence_classes where code = v_class;
      insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason, next_eligible_at,
                                                      reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
      values (r.course_id, f, v_class, r.evidence_id, r.content_hash, left(coalesce(r.reader_version, 'none'), 200),
              case when v_class = 'not_on_this_page' then 0.9 else 0.3 end, left('reader job ' || p_job || ': ' || v_why, 300),
              case k.reeval_trigger when 'date' then now() + make_interval(hours => security.pipeline_num_v1('absence.pending_recheck_hours', 24)::int)
                                    when 'none' then now() end,
              k.reeval_trigger, null, now(), null, m.fee_year)
      on conflict (course_id, field) do update set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
             reader_version = excluded.reader_version, confidence = excluded.confidence, reason = excluded.reason, next_eligible_at = excluded.next_eligible_at,
             reeval_trigger = excluded.reeval_trigger, item_id = null, classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year;
      if v_class = 'not_on_this_page' then n_neg := n_neg + 1; elsif v_class = 'identity_unresolved' then n_identity := n_identity + 1; else n_pending := n_pending + 1; end if;
    end loop;
  end loop;
  return jsonb_build_object('job', p_job, 'recorded', true, 'values', n_value, 'not_on_this_page', n_neg, 'evidence_pending', n_pending,
                            'identity_unresolved', n_identity, 'kept', n_kept);
end $function$;
revoke all on function security.reader_job_outcomes_record_v1(uuid) from public, anon, authenticated;
comment on function security.reader_job_outcomes_record_v1(uuid) is
  'CF-247 s2364 (release 650, Outcome-RecordWithRead): one outcome per bound course and field (fees, intakes, English) a finished fields_v1 job read, in pipeline.course_field_absence: a value resolves the open row; not_on_this_page (fees, starts) only for the proved, international, current own copy with the module switched on; anything else evidence_pending or identity_unresolved; a person''s or list''s decision is kept.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2364 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2364 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure, '4018dde0abdbc560a46a0cbb48d3c7c4',
  array[
$olda$declare j pipeline.reader_jobs%rowtype; r jsonb; v_rows int; v_failed int; v_missing int;$olda$,
$oldb$  return jsonb_build_object('ok', true, 'settle', r, 'items', j.items_total, 'results', v_rows - v_missing, 'failed', v_failed, 'missing', v_missing,
                            'unaccounted', greatest(j.items_total - v_rows, 0), 'complete', v_rows = j.items_total);$oldb$],
  array[
$newa$declare j pipeline.reader_jobs%rowtype; r jsonb; v_rows int; v_failed int; v_missing int; v_outcomes jsonb;$newa$,
$newb$  -- CF-247 s2364 (release 650): a fields_v1 job records one outcome per course and field it read; a fault here never fails the finish
  if j.route = 'fields_v1' then
    begin
      v_outcomes := security.reader_job_outcomes_record_v1(p_job);
    exception when others then
      v_outcomes := jsonb_build_object('error', left(sqlerrm, 300));
    end;
  end if;
  return jsonb_build_object('ok', true, 'settle', r, 'items', j.items_total, 'results', v_rows - v_missing, 'failed', v_failed, 'missing', v_missing,
                            'unaccounted', greatest(j.items_total - v_rows, 0), 'complete', v_rows = j.items_total, 'outcomes', v_outcomes);$newb$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure);
begin
  if strpos(d, 'security.reader_job_outcomes_record_v1(p_job)') = 0 then raise exception 's2364 read-back: the finish step does not record outcomes'; end if;
  if has_function_privilege('authenticated', 'security.reader_job_outcomes_record_v1(uuid)', 'execute') then
    raise exception 's2364 read-back: the outcome record is open to signed-in users'; end if;
end $rb$;
