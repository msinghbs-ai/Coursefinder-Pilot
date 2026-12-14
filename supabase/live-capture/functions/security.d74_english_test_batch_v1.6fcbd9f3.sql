CREATE OR REPLACE FUNCTION security.d74_english_test_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1844 (S1ENG-057 E1 part two): writes the PTE, TOEFL_IBT and OET rows security.d74_english_test_proofs_v1 proved: the course's row for that
-- test is inserted, or its one row (unique course and test) updated in place; each write has a pilot_write_v1 receipt, an update keeps the
-- old values in pipeline.field_supersessions. Called by security.d74_english_batch_v1 when no IELTS row is pending (same lock, same tick).
declare
  batch uuid; item record; selected jsonb; admitted uuid[] := '{}'; row_id uuid; source uuid; test_id uuid; event_id bigint;
  disposition text; before jsonb; v_write text; v_status text;
begin
  with pending as (
    select p.* from security.d74_english_test_proofs_ck_v1(p_provider, p_job, p_year) p  -- CF-247 PR L: the stored page proofs when ready
     where security.d74_official_link_recheck_ready_v1(p_provider, p_job, p_year, 'english', p.evidence_id, p.row_number) or security.d74_row_retry_due_v1(p_provider, p_job, 'english', p_year, p.evidence_id, p.row_number, p.course_id, p.quote) or not security.d74_row_unchanged_v1(p_provider, p_job, 'english', p_year, p.evidence_id, p.row_number, p.course_id, p.quote) and not exists (
       select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
        where (b.provider_id, b.job_id, b.field, b.reporting_year) = (p_provider, p_job, 'english', p_year)
          and (d.evidence_id, d.row_number) = (p.evidence_id, p.row_number))
  ), resolved as (
    select p.course_id, p.test_code, (array_agg(p.evidence_id order by p.evidence_id))[1] chosen,
           count(distinct (p.overall, p.components)) readings
      from pending p where p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') group by p.course_id, p.test_code
  ), picked as (
    select p.evidence_id, p.row_number, p.course_id, p.test_code, p.overall, p.quote, p.sha256, p.components,
      case when r.readings > 1 then 'CONFLICTING_VERIFIED_TEST'
        when p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.chosen <> p.evidence_id then 'DUPLICATE_VERIFIED_TEST'
        else p.reason end reason
      from pending p left join resolved r on (r.course_id, r.test_code) = (p.course_id, p.test_code) and p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     order by p.evidence_id, p.row_number
     limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer))
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id, p.row_number) into selected from picked p;
  if selected is null then return jsonb_build_object('state', 'done', 'written', 0, 'reason', 'NO_STRUCTURED_IELTS_ROWS'); end if;
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state)
    values (p_provider, p_job, 'english', p_year, 'running') returning id into batch;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid, row_number bigint, course_id uuid, test_code text,
      overall numeric, quote text, sha256 text, components jsonb, reason text)
  loop
    disposition := item.reason; event_id := null; row_id := null; before := null; v_write := null;
    if disposition in ('ROW_VERIFIED', 'ROW_SUPERSEDES') then
      begin
        select t.id into strict test_id from ref.english_tests t where t.code = item.test_code;
        select to_jsonb(r) into before from catalogue.course_english_requirements r where r.course_id = item.course_id and r.english_test_id = test_id;
        if not exists (select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e on e.id = item.evidence_id and e.content_hash = item.sha256 and e.source_url = p.url
                        where p.course_id = item.course_id and p.provider_id = p_provider and p.status = 'bound' and p.read_status = 'read') then  -- D74 fixes (11 Dec 2026, item 3)
          disposition := 'ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = item.course_id
                        and l.field in ('english', 'english_requirements', 'course_english', 'all')) then
          disposition := 'MANUAL_LOCK';
        elsif exists (select from pipeline.layer4_review_items i where i.entity_id = item.course_id and i.field_code = 'course_english' and i.status = 'pending') then
          disposition := 'ENGLISH_WAITING_IN_LAYER4';
        elsif security.layer4_entity_or_parent_blocked('course', item.course_id, 'operational') then
          disposition := 'COURSE_HELD_BY_LAYER4';
        elsif before is not null and before->>'status' = 'active'
              and (before->>'overall_score')::numeric is not distinct from item.overall and before->'component_scores' = item.components then
          disposition := 'FIELD_ALREADY_FILLED';
        elsif before is not null and before->>'status' = 'active' and disposition <> 'ROW_SUPERSEDES' then
          disposition := 'FIELD_ALREADY_FILLED';
        else
          source := security.coverage_sweep_source(p_provider);
          if source is null then
            disposition := 'NATIVE_SOURCE_MISSING';
          elsif before is null then
            v_write := 'insert';
            insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id,
                confidence, source_requirement_key, status, last_verified_at, notes)
              values (item.course_id, test_id, item.overall, item.components, source, item.evidence_id,
                security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74:' || item.evidence_id, 'active', now(),
                'D74 ' || item.test_code || ' per band (s1844)')
              returning id, status into row_id, v_status;
          else
            v_write := 'supersede';
            update catalogue.course_english_requirements r set overall_score = item.overall, component_scores = item.components, evidence_id = item.evidence_id,
                source_id = source, source_requirement_key = 'd74:' || item.evidence_id, status = 'active',
                confidence = security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), last_verified_at = now(),
                notes = left(coalesce(r.notes, '') || ' | updated in place by D74 (s1844) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
              where r.id = (before->>'id')::uuid and r.status is not distinct from before->>'status'
                and r.overall_score is not distinct from (before->>'overall_score')::numeric and r.component_scores is not distinct from before->'component_scores'
              returning r.id, r.status into row_id, v_status;
            if row_id is null then raise exception 's1844: the % row was not updated (lock, gate or change)', item.test_code; end if;
            insert into pipeline.field_supersessions (field, provider_id, course_id, batch_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote)
              values ('english', p_provider, item.course_id, batch, array[row_id], row_id, 'in_place', before, item.evidence_id, item.quote);
          end if;
          if v_write is not null and v_status = 'active' then
            insert into pipeline.admin_control_events (area, action, target, detail)
              select 'english', 'pilot_write_v1', row_id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74',
                'method', 'row_verified', 'table', 'catalogue.course_english_requirements', 'row_id', row_id,
                'provider_id', p_provider, 'course_id', item.course_id, 'source_id', source,
                'batch', batch, 'reader_job_id', p_job, 'write', v_write, 'quote', item.quote, 'before', before,
                'after', jsonb_build_object('course_id', item.course_id, 'english_test_id', test_id,
                  'overall_score', item.overall, 'component_scores', item.components, 'status', 'active',
                  'source_id', source, 'evidence_id', item.evidence_id),
                'evidence', jsonb_build_object('id', e.id, 'sha256', item.sha256, 'url', e.source_url, 'storage_path', e.storage_path))
                from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256
              returning id into strict event_id;
            admitted := array_append(admitted, item.course_id);
            disposition := 'ADMITTED';
          elsif v_write is not null then
            disposition := 'ENGLISH_BANDS_GATE_HELD';  -- the bands gate kept the row from going live
          end if;
        end if;
      exception when others then
        event_id := null; row_id := null;
        disposition := 'TEST_WRITE_ROLLED_BACK';
      end;
    end if;
    insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (batch, item.evidence_id, item.row_number, item.course_id, item.quote, item.sha256, disposition, event_id,
      item.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'FIELD_ALREADY_FILLED'),
      jsonb_build_object('test_code', item.test_code, 'overall_score', item.overall, 'component_scores', item.components));
  end loop;
  if cardinality(admitted) > 0 then
    update pipeline.d74_field_batches b set publication = security.gdam_publish_v1(admitted, 'courses', 'english') where b.id = batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$
