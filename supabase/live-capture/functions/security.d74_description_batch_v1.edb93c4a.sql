CREATE OR REPLACE FUNCTION security.d74_description_batch_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record; v_batches jsonb := '{}'::jsonb; v_batch uuid; v_disp text; v_receipt bigint; v_item uuid; v_dec uuid; v_ev record; n integer;
  v_counts jsonb := '{}'::jsonb; v_admitted uuid[] := '{}'; v_l4 integer := 0; v_no_text uuid[] := '{}'; v_text jsonb; v_msg text;
  v_machine boolean := security.pipeline_num_v1('enrich.course_description_machine_on', 0) >= 1;
  v_room integer := greatest(0, security.pipeline_num_v1('d74.description_layer4_max_pending', 400)::integer
                                - (select count(*)::integer from pipeline.layer4_review_items i where i.field_code = 'course_description_first_read' and i.status = 'pending'));
  v_sys uuid := 'c0ffee00-0000-4000-8000-000000000150';  -- fixed: the system automation account that records machine-rule Layer 4 decisions (as course-description-machine)
  v_ref text := 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46); machine admission of first course descriptions: Platform Admin decision 10 Nov 2026';
  v_deadline timestamptz := coalesce(nullif(current_setting('cf.d74_description_deadline', true), '')::timestamptz,
                                     clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.description_tick_seconds', 25)));
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-description:' || p_provider)) then return jsonb_build_object('state', 'busy'); end if;
  if security.d74_write_stop_v1(p_provider, 'description', p_year) is not null then
    return jsonb_build_object('state', 'busy', 'reason', security.d74_write_stop_v1(p_provider, 'description', p_year));
  end if;
  for item in select * from security.d74_description_proofs_v1(p_provider, p_limit) loop
    exit when clock_timestamp() >= v_deadline;
    v_disp := item.reason; v_receipt := null; v_item := null;
    if v_disp = 'PAGE_TEXT_NOT_READ' then v_no_text := array_append(v_no_text, item.evidence_id); end if;
    v_batch := (v_batches->>item.job_id::text)::uuid;
    if v_batch is null then
      insert into pipeline.d74_field_batches(provider_id, job_id, field, reporting_year, state)
      values (p_provider, item.job_id, 'description', p_year, 'running') returning id into v_batch;
      v_batches := v_batches || jsonb_build_object(item.job_id::text, v_batch);
    end if;
    select e.id, e.source_url, e.storage_path, e.captured_at into v_ev from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256;
    if v_disp = 'ROW_VERIFIED' and v_ev.id is null then v_disp := 'RETAINED_HASH_MISMATCH'; end if;
    if v_disp = 'ROW_VERIFIED' and not v_machine then v_disp := 'MACHINE_ADMISSION_OFF'; end if;
    if v_disp = 'ROW_VERIFIED' then
      begin
        -- the machine-rule Layer 4 decision under the standing policy (Platform Admin decision 10 Nov 2026), then the one write
        insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
        values ('course', item.course_id, 'course_description_first_read', item.evidence_id, jsonb_build_object('description', null),
                jsonb_build_object('description', item.description, 'reader', 'description_summary_v1', 'reader_job_id', item.job_id, 'sentences', item.sentences, 'url', item.url),
                jsonb_build_object('source', 'd74_description_batch', 'batch', v_batch), '{}'::jsonb, 'pending',
                'D74 proved the stored description reading on the course''s own page (every quote on the same copy, wording and shape checked)', v_ref)
        returning id into v_item;
        update catalogue.courses c set description = item.description, updated_at = now()
         where c.id = item.course_id and nullif(btrim(coalesce(c.description, '')), '') is null
           and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field in ('description', 'all'));
        get diagnostics n = row_count;
        if n <> 1 or (select c.description from catalogue.courses c where c.id = item.course_id) is distinct from item.description then
          raise exception 'd74desc:FIELD_ALREADY_FILLED';
        end if;
        update pipeline.layer4_review_items set status = 'approved', decided_at = now() where id = v_item;
        insert into pipeline.layer4_decisions(review_item_id, action, actor_id, reason, before_value, proposed_value, final_value, evidence_id, layer2_state, layer3_state, change_control_ref)
        values (v_item, 'approve', v_sys,
                'Auto (D74 description writer): the stored description reading of the course''s own page, proven on the same copy (every sentence''s quote printed, wording policy, length and sentences, no duplicate). Not a person''s decision.',
                jsonb_build_object('description', null), jsonb_build_object('description', item.description), jsonb_build_object('description', item.description), item.evidence_id,
                jsonb_build_object('machine_rule', 'd74-description-v1', 'actor_kind', 'machine', 'batch', v_batch), '{}'::jsonb, v_ref)
        returning id into v_dec;
        insert into pipeline.admin_control_events(area, action, target, detail)
        values ('courses', 'pilot_write_v1', item.course_id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.courses', 'field', 'description',
                  'write', 'update', 'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', p_provider, 'batch', v_batch, 'reader_job_id', item.job_id,
                  'review_item_id', v_item, 'decision_id', v_dec, 'before', jsonb_build_object('description', null), 'after', jsonb_build_object('description', item.description),
                  'quotes', (select jsonb_agg(x->'exact_text') from jsonb_array_elements(item.spans) x),
                  'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                  'decision', v_ref, 'reversible', true, 'reverse', jsonb_build_object('description', null)))
        returning id into strict v_receipt;
        v_disp := 'ADMITTED';
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'd74desc:%' then split_part(v_msg, ':', 2) else 'NATIVE_ROW_REFUSED' end; v_receipt := null;
      end;
    elsif v_disp in ('QUOTE_NOT_ON_PAGE', 'DESCRIPTION_POLICY', 'DESCRIPTION_SHAPE', 'DUPLICATE_TEXT', 'MACHINE_ADMISSION_OFF') and v_room > 0 then
      -- what the proof cannot settle goes to a person, with the proof
      insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
      values ('course', item.course_id, 'course_description_first_read', item.evidence_id, jsonb_build_object('description', null),
              jsonb_build_object('description', item.description, 'reader', 'description_summary_v1', 'reader_job_id', item.job_id, 'sentences', item.sentences, 'url', item.url),
              jsonb_build_object('source', 'd74_description_batch', 'batch', v_batch, 'reason', v_disp, 'detail', item.detail), '{}'::jsonb, 'pending',
              'D74 could not settle the stored description reading: ' || v_disp || coalesce(' (' || left(item.detail, 300) || ')', '') || '. A person decides.', v_ref);
      v_l4 := v_l4 + 1; v_room := v_room - 1; v_disp := 'LAYER4_' || v_disp;
    end if;
    if v_disp = 'ADMITTED' then v_admitted := array_append(v_admitted, item.course_id); end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    insert into pipeline.d74_row_dispositions(batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (v_batch, item.evidence_id, 1, item.course_id, left(item.description, 1000), item.sha256, v_disp, v_receipt, item.reason = 'ROW_VERIFIED',
            jsonb_build_object('description', item.description, 'detail', item.detail, 'layer4_item', v_item))
    on conflict do nothing;
  end loop;
  update pipeline.d74_field_batches b set state = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null)
                                                       then 'awaiting_readback' else 'done' end,
         completed_at = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null) then null else now() end
   where b.id in (select (x.value #>> '{}')::uuid from jsonb_each(v_batches) x);
  if cardinality(v_admitted) > 0 then
    perform security.gdam_publish_v1(array(select distinct c from unnest(v_admitted) c), 'courses', 'descriptions');
  end if;
  if cardinality(v_no_text) > 0 and security.pipeline_num_v1('d74.description_page_text_per_run', 60) > 0 then
    v_text := security.page_text_ensure_v1(p_provider, v_no_text, 'v7.2 description writer (E8): stored copies with no page text',
                                           security.pipeline_num_v1('d74.description_page_text_per_run', 60)::integer);
  end if;
  return jsonb_build_object('state', 'done', 'provider_id', p_provider, 'reasons', v_counts, 'layer4', v_l4, 'admitted', coalesce((v_counts->>'ADMITTED')::int, 0),
                            'page_text', v_text, 'batch_ids', coalesce((select jsonb_agg(x.value) from jsonb_each(v_batches) x), '[]'::jsonb));
end $function$
