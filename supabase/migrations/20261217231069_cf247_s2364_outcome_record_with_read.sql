-- CF-247 s2364 Outcome-RecordWithRead: the run records one outcome for every course and field it read (COORD-S1 release 650; S2-BUILD-FINISH-V743
-- §4b item 4; Platform Admin 31 Dec 2026 18:20: "we need to move on if data value is not present at sources and display and mark it like that").
--   * Gap: pipeline.course_field_absence and its ten classes exist, but they are written only from the old field queue (field_enrich_items) and the
--     old gap controller, both off since 20 December. The container runs write a value where there is one and record nothing where there is none.
--   * Fix: security.reader_job_outcomes_record_v1(job) records, for a finished fields_v1 job, one outcome per bound course of each copy it read and
--     per field the job read (fees, intakes, English among the manifest's domains), through the existing table:
--       - a value read (fee_status read, intake_status read, an IELTS answer): the course's open row for the field is resolved;
--       - not_on_this_page (a verified negative for that copy only, due again when the page changes) only when ALL hold (S1-Acceptance 19:13 (a) to (c)):
--           the copy is the course's own bound copy, proved (identity_basis), read on its current bytes, the international view;
--           a working pattern looked: the reader's status is no_match (never no_fee_pattern or no_intake_pattern, which mean "no setting");
--           the job read with the module's switched-on version (the manifest's mapping version for the university equals the module's active one);
--           the reading was made for the reporting year the setting names (security.d74_reporting_year_v1(), never "this year + 1");
--           and the copy prints nothing of the field: starts are never a negative until a start-word reader rule exists (S2-Acceptance 22:26 §4:
--           a page may print "February and July" or "Semester 1" with no year), so they are evidence_pending, setting_needed:start_markers;
--           for fees, the reader's year record says the target year is printed nowhere in the fee text AND a signed page-text
--           reading of the same bytes, not cut, matches none of the active amount markers (reader rule fees.schedule_amount_marker_patterns, the
--           university's own rows over the global ones);
--       - English is never a negative (the reader reads the IELTS line only);
--       - anything else is evidence_pending with its reason ("setting_needed" for no pattern; a failed read; a domestic view; another version; a year
--         or an amount printed; no whole page text), or identity_unresolved for a copy not proved.
--     It replaces only an open row of its own kind (evidence_pending, identity_unresolved, not_on_this_page) or one it wrote itself; every other class (a
--     person's or a list's decision, another stored page, discovery) stands, and a value read does not resolve it either.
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
-- CF-247 s2364 (release 650; S1-Acceptance 19:13): one outcome per bound course and field a finished fields_v1 job read
declare j pipeline.reader_jobs; m pipeline.reader_job_manifests; r record; f text; v_status text; v_value boolean; v_class text; v_why text;
        k pipeline.field_absence_classes; v_mod int; v_job_ver int; v_text text; v_cut boolean; v_markers text[];
        n_value int := 0; n_neg int := 0; n_pending int := 0; n_identity int := 0; n_kept int := 0;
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
    -- the version this job read the university with (the manifest's own record)
    v_job_ver := null;
    select (e ->> 'mapping_version')::int into v_job_ver from jsonb_array_elements(coalesce(m.mappings, '[]'::jsonb)) e
     where e ->> 'provider_id' = r.provider_id::text limit 1;
    v_text := null; v_cut := null; v_markers := null;
    foreach f in array coalesce(m.domains, '{}') loop
      continue when f not in ('fees', 'intakes', 'english');
      v_value := false; v_why := null; v_class := null; v_mod := null;
      if r.output is null or r.item_status is distinct from 'ok' then
        v_class := 'evidence_pending'; v_why := 'read_failed:' || coalesce(r.receipt, r.item_status, 'no_result');
      else
        v_status := case f when 'fees' then r.output ->> 'fee_status' when 'intakes' then r.output ->> 'intake_status'
                           else case when jsonb_typeof(r.output -> 'ielts') = 'object' then 'read' else coalesce(r.output -> 'null_reasons' ->> 'ielts', 'no_answer') end end;
        v_value := coalesce(v_status = 'read', false);
        if not v_value then
          select s.active_version into v_mod from pipeline.mapping_module_state s where s.provider_id = r.provider_id and s.module = f and s.active_version is not null;
          if r.identity_basis is null then v_class := 'identity_unresolved'; v_why := 'copy_not_proved';
          elsif f = 'english' then v_class := 'evidence_pending'; v_why := 'reader:' || v_status || '; English is never a negative';
          -- (a) the reader's "no pattern" statuses mean the university's setting has none: a setting is needed, the page was not looked at
          elsif coalesce(v_status, '') like 'no\_%\_pattern' then v_class := 'evidence_pending'; v_why := 'setting_needed:' || v_status;
          elsif v_status is distinct from 'no_match' then v_class := 'evidence_pending'; v_why := 'reader:' || coalesce(v_status, 'no_status');
          elsif r.evidence_sha256 is distinct from r.content_hash then v_class := 'evidence_pending'; v_why := 'read_not_on_current_bytes';
          elsif r.output -> 'international_view' is distinct from 'true'::jsonb then v_class := 'evidence_pending'; v_why := 'not_international_view';
          elsif v_mod is null then v_class := 'evidence_pending'; v_why := 'module_not_switched_on';
          -- (b) a job that read with another version (a draft under test) says nothing about the page
          elsif v_job_ver is distinct from v_mod then v_class := 'evidence_pending'; v_why := 'read_with_version_' || coalesce(v_job_ver::text, 'none') || '_not_active_' || v_mod;
          -- the reading must be for the reporting year the platform's setting names (never this calendar year + 1 by default)
          elsif m.fee_year is distinct from security.d74_reporting_year_v1() then
            v_class := 'evidence_pending'; v_why := 'read_for_year_' || coalesce(m.fee_year::text, 'none') || '_not_reporting_' || security.d74_reporting_year_v1();
          -- (c) the copy prints nothing of the field. Starts: no start-word rule exists yet (as amount markers do for fees), so a start is never a
          -- negative; it waits for that setting (S2-Acceptance 22:26 §4)
          elsif f = 'intakes' then
            v_class := 'evidence_pending'; v_why := 'setting_needed:start_markers';
          elsif f = 'fees' and (r.output -> 'year_presence' ->> 'fees_absent') is distinct from 'true' then
            v_class := 'evidence_pending'; v_why := 'target_year_printed';
          else
            if f = 'fees' and v_cut is null then
              select t.output ->> 'text', coalesce((t.output ->> 'text_truncated')::boolean, true) into v_text, v_cut
                from pipeline.reader_job_results t
               where t.evidence_id = r.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from r.content_hash
               order by t.recorded_at desc limit 1;
              v_cut := coalesce(v_cut, true);
              -- the active amount markers: the university's own rows, else the global ones
              select coalesce(array_agg(p.x), '{}') into v_markers from (
                select jsonb_array_elements_text(rr.value) x from pipeline.reader_rules rr
                 where rr.field = 'fees' and rr.rule_key = 'schedule_amount_marker_patterns' and rr.state = 'active' and rr.retired_at is null
                   and rr.provider_id is not distinct from (case when exists (select 1 from pipeline.reader_rules q where q.field = 'fees' and q.rule_key = 'schedule_amount_marker_patterns'
                                                                                and q.state = 'active' and q.retired_at is null and q.provider_id = r.provider_id)
                                                                  then r.provider_id end)) p;
            end if;
            if f = 'fees' and (v_text is null or v_cut) then v_class := 'evidence_pending'; v_why := 'page_text_not_read_whole';
            elsif f = 'fees' and cardinality(v_markers) = 0 then v_class := 'evidence_pending'; v_why := 'setting_needed:amount_markers';
            elsif f = 'fees' and exists (select 1 from unnest(v_markers) mk where v_text ~ mk) then v_class := 'evidence_pending'; v_why := 'amount_printed';
            else v_class := 'not_on_this_page'; v_why := 'reader:no_match; module v' || v_mod || '; nothing of the field printed';
            end if;
          end if;
        end if;
      end if;
      -- a row of another kind stands (a person's or a list's decision, another stored page, discovery), whatever the reading says
      if exists (select 1 from pipeline.course_field_absence a where a.course_id = r.course_id and a.field = f and a.resolved_at is null
                    and not (a.absence_class = 'evidence_pending' or a.absence_class = 'identity_unresolved' or a.absence_class = 'not_on_this_page'
                             or a.reason like 'reader job %')) then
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
  'CF-247 s2364 (release 650, Outcome-RecordWithRead; S1-Acceptance 19:13): one outcome per bound course and field (fees, intakes, English) a finished fields_v1 job read, in pipeline.course_field_absence. not_on_this_page only for fees, on the proved, international, current own copy read for the reporting year with the switched-on version, status no_match, no target year and no amount marker on the whole page text; starts wait for a start-word rule. No pattern is setting_needed, never a negative; English is never a negative; rows of other kinds stand.';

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
