CREATE OR REPLACE FUNCTION security.d74_link_batch_v1(p_provider uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record; v_batches jsonb := '{}'::jsonb; v_batch uuid; v_source uuid; v_link uuid; v_receipt bigint; v_url_receipt bigint;
  v_disp text; v_before text; v_ev record; v_admitted uuid[] := '{}'; v_counts jsonb := '{}'::jsonb; v_l4 integer := 0; n integer;
  v_lrow record; v_no_text uuid[] := '{}'; v_text jsonb; v_rebound integer := 0; v_bound_copies integer := 0;
  v_decision text := 'v7.2 UniFinder writers: official link writer (Platform Admin approval 11 Dec 2026 07:15 and 10:46)';
  v_deadline timestamptz := coalesce(nullif(current_setting('cf.d74_link_deadline', true), '')::timestamptz,  -- the run's own deadline when a run calls it
                                     clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.link_tick_seconds', 25)));
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-official-link:' || p_provider)) then return jsonb_build_object('state', 'busy'); end if;
  if security.d74_write_stop_v1(p_provider, 'official_link', p_year) is not null then
    return jsonb_build_object('state', 'busy', 'reason', security.d74_write_stop_v1(p_provider, 'official_link', p_year));
  end if;
  v_source := security.coverage_sweep_source(p_provider);
  for item in select * from security.d74_link_proofs_v1(p_provider, p_year, p_limit) loop
    exit when clock_timestamp() >= v_deadline;  -- rows not reached are picked by the next run (no disposition)
    -- one batch for each reading job, as every D74 field (job_id is the page_text_v1 job of the stored copy's reading)
    if item.job_id is null then
      v_counts := jsonb_set(v_counts, array[item.reason], to_jsonb(coalesce((v_counts->>item.reason)::int, 0) + 1));
      -- E8: a copy with no page text is sent to the page text reader after the loop; the next run proves it
      if item.reason = 'PAGE_TEXT_NOT_READ' and item.from_evidence is not null then v_no_text := array_append(v_no_text, item.from_evidence); end if;
      continue;
    end if;
    v_batch := (v_batches->>item.job_id::text)::uuid;
    if v_batch is null then
      insert into pipeline.d74_field_batches(provider_id, job_id, field, reporting_year, state)
      values (p_provider, item.job_id, 'official_link', p_year, 'running') returning id into v_batch;
      v_batches := v_batches || jsonb_build_object(item.job_id::text, v_batch);
    end if;
    v_disp := item.reason; v_receipt := null; v_url_receipt := null; v_link := null;
    select e.id, e.source_url, e.storage_path, e.captured_at into v_ev from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256;
    if v_disp = 'ROW_VERIFIED' and v_source is null then v_disp := 'NATIVE_SOURCE_MISSING'; end if;
    if v_disp = 'ROW_VERIFIED' and v_ev.id is null then v_disp := 'RETAINED_HASH_MISMATCH'; end if;
    if v_disp = 'LAYER4_PARTIAL_TITLE' then
      if not exists (select 1 from pipeline.layer4_review_items l where l.entity_type = 'course' and l.entity_id = item.course_id
                       and l.field_code = 'official_course_link' and l.status = 'pending') then
        insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
        values ('course', item.course_id, 'official_course_link', item.evidence_id, null, jsonb_build_object('url', item.url, 'basis', 'partial_title'),
                jsonb_build_object('source', 'd74_link_batch', 'state', 'partial_title'), '{}'::jsonb, 'pending',
                'the page title contains the course title but is not equal to it; a person decides whether this is the course''s official page (GOLD2)',
                'v7.2 UniFinder writers (GOLD2: a partial title goes to Layer 4)');
        v_l4 := v_l4 + 1;
      end if;
    elsif v_disp = 'ROW_VERIFIED' then
      begin
        -- E5: an active link whose copy has no page text is bound to the latest own-site copy of its address that has one, once it proves
        if item.kind = 'rebind' then
          select l.id, l.evidence_id, l.audience, l.is_primary, l.status into v_lrow from catalogue.course_links l
           where l.course_id = item.course_id and l.link_type = 'official_course' and l.status = 'active' and l.url = item.url
           order by l.id limit 1 for update;
          if v_lrow.id is null or v_lrow.evidence_id is not distinct from item.evidence_id then
            v_disp := 'FIELD_ALREADY_FILLED';
          else
            update catalogue.course_links l set evidence_id = item.evidence_id, last_verified_at = now(), updated_at = now() where l.id = v_lrow.id;
            insert into pipeline.admin_control_events(area, action, target, detail)
            values ('course_links', 'official_course_link_rebind', v_lrow.id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.course_links', 'field', 'official_course_url',
                      'write', 'update', 'row_id', v_lrow.id, 'course_id', item.course_id, 'provider_id', p_provider, 'source_id', v_source, 'batch', v_batch,
                      'reader_job_id', item.job_id, 'kind', item.kind, 'basis', item.basis, 'quote', item.quote,
                      'before', jsonb_build_object('evidence_id', v_lrow.evidence_id),
                      'after', jsonb_build_object('id', v_lrow.id, 'course_id', item.course_id, 'link_type', 'official_course', 'url', item.url, 'audience', v_lrow.audience,
                                                  'status', v_lrow.status, 'is_primary', v_lrow.is_primary, 'evidence_id', item.evidence_id),
                      'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                      'decision', v_decision, 'reversible', true, 'reverse', jsonb_build_object('link_id', v_lrow.id, 'evidence_id', v_lrow.evidence_id)))
            returning id into strict v_receipt;
            v_link := v_lrow.id; v_disp := 'ADMITTED'; v_rebound := v_rebound + 1;
          end if;
        end if;
        if item.kind in ('read_page', 'no_link') then
          insert into catalogue.course_links(course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
          values (item.course_id, 'official_course', item.url, 'international', 'Official provider course page', false, 'active', v_source, item.evidence_id, 1, now(), now(), now())
          on conflict (course_id, link_type, url) do nothing
          returning id into v_link;
          if v_link is null then
            v_disp := 'LINK_HELD';  -- the reactivation guard holds a replaced, rejected or held page, or the address is already a link
          else
            insert into pipeline.admin_control_events(area, action, target, detail)
            values ('course_links', 'official_course_link_insert', v_link::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.course_links', 'field', 'official_course_url',
                      'write', 'insert', 'row_id', v_link, 'course_id', item.course_id, 'provider_id', p_provider, 'source_id', v_source, 'batch', v_batch,
                      'reader_job_id', item.job_id, 'kind', item.kind, 'basis', item.basis, 'quote', item.quote, 'before', null,
                      'after', jsonb_build_object('id', v_link, 'course_id', item.course_id, 'link_type', 'official_course', 'url', item.url, 'audience', 'international',
                                                  'status', 'active', 'is_primary', false, 'evidence_id', item.evidence_id, 'source_id', v_source),
                      'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                      'decision', v_decision, 'reversible', true, 'reverse', jsonb_build_object('link_id', v_link, 'status', 'inactive')))
            returning id into strict v_receipt;
            v_disp := 'ADMITTED';
          end if;
        end if;
        -- courses.course_url: filled only when empty and not locked, from the proven link address
        if item.kind = 'course_url' or v_disp = 'ADMITTED' then
          select c.course_url into v_before from catalogue.courses c where c.id = item.course_id;
          update catalogue.courses c set course_url = item.url, updated_at = now()
           where c.id = item.course_id and nullif(btrim(coalesce(c.course_url, '')), '') is null
             and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field = 'course_url');
          get diagnostics n = row_count;
          if n = 1 then
            insert into pipeline.admin_control_events(area, action, target, detail)
            values ('courses', 'pilot_write_v1', item.course_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74', 'method', 'row_verified', 'table', 'catalogue.courses', 'field', 'course_url',
                      'write', 'update', 'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', p_provider, 'source_id', v_source, 'batch', v_batch,
                      'reader_job_id', item.job_id, 'kind', item.kind, 'basis', item.basis, 'quote', item.quote,
                      'before', jsonb_build_object('course_url', v_before), 'after', jsonb_build_object('course_url', item.url),
                      'evidence', jsonb_build_object('id', v_ev.id, 'sha256', item.sha256, 'url', v_ev.source_url, 'storage_path', v_ev.storage_path, 'captured_at', v_ev.captured_at),
                      'decision', v_decision, 'reversible', true, 'reverse', jsonb_build_object('course_url', v_before)))
            returning id into strict v_url_receipt;
            if item.kind = 'course_url' then v_disp := 'ADMITTED'; end if;
          elsif item.kind = 'course_url' then
            v_disp := 'FIELD_ALREADY_FILLED';
          end if;
        end if;
        -- E5 (converts coverage-bind's binding): the course's bound page record follows its proven link to the same copy, so the field readers
        -- take the copy with page text. Its own failure never undoes the link.
        if v_disp = 'ADMITTED' and item.kind <> 'course_url' then
          begin
            with moved as (
              update pipeline.coverage_course_pages g set evidence_id = item.evidence_id
               where g.course_id = item.course_id and g.evidence_id is distinct from item.evidence_id
                 and coalesce(nullif(g.candidates->>'final_url', ''), g.url) = item.url
              returning g.course_id)
            select count(*) into n from moved;
            if n > 0 then
              v_bound_copies := v_bound_copies + n;
              insert into pipeline.admin_control_events(area, action, target, detail)
              values ('coverage', 'bound_copy_follows_link', item.course_id::text,
                      jsonb_build_object('by', 'D74 official link writer (v7.2 E5)', 'course_id', item.course_id, 'provider_id', p_provider, 'url', item.url,
                                         'evidence_id', item.evidence_id, 'link_receipt', v_receipt, 'batch', v_batch));
            end if;
          exception when others then
            v_counts := jsonb_set(v_counts, array['BOUND_COPY_NOT_MOVED'], to_jsonb(coalesce((v_counts->>'BOUND_COPY_NOT_MOVED')::int, 0) + 1));
          end;
        end if;
      exception when others then
        v_disp := 'NATIVE_ROW_REFUSED'; v_receipt := null; v_url_receipt := null;
      end;
    end if;
    if v_disp = 'ADMITTED' then v_admitted := array_append(v_admitted, item.course_id); end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    -- row 1: the link (or the course_url of the course_url kind); row 2: the course_url a new link filled
    insert into pipeline.d74_row_dispositions(batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (v_batch, item.evidence_id, case item.kind when 'course_url' then 3 when 'rebind' then 4 else 1 end, item.course_id, item.quote, item.sha256, v_disp,
            coalesce(v_receipt, case when item.kind = 'course_url' then v_url_receipt end),
            item.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED'),
            jsonb_build_object('kind', item.kind, 'url', item.url, 'basis', item.basis, 'from_evidence', item.from_evidence))
    on conflict do nothing;
    if v_url_receipt is not null and item.kind <> 'course_url' then
      insert into pipeline.d74_row_dispositions(batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
      values (v_batch, item.evidence_id, 2, item.course_id, item.quote, item.sha256, 'ADMITTED', v_url_receipt, true,
              jsonb_build_object('kind', 'course_url', 'url', item.url, 'basis', item.basis))
      on conflict do nothing;
    end if;
  end loop;
  -- each batch with no receipt is done; the rest wait for their read-back
  update pipeline.d74_field_batches b set state = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null)
                                                       then 'awaiting_readback' else 'done' end,
         completed_at = case when exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null) then null else now() end
   where b.id in (select (x.value #>> '{}')::uuid from jsonb_each(v_batches) x);
  if cardinality(v_admitted) > 0 then
    perform security.gdam_publish_v1(array(select distinct c from unnest(v_admitted) c), 'courses', 'links');
  end if;
  -- E8: the copies that could not be read are read now ($0); their courses are proven on the next run
  if cardinality(v_no_text) > 0 and security.pipeline_num_v1('d74.link_page_text_per_run', 100) > 0 then
    v_text := security.page_text_ensure_v1(p_provider, v_no_text, 'v7.2 official link writer (E8): stored copies with no page text',
                                           security.pipeline_num_v1('d74.link_page_text_per_run', 100)::integer);
  end if;
  return jsonb_build_object('state', 'done', 'provider_id', p_provider, 'reasons', v_counts, 'layer4', v_l4, 'rebound', v_rebound,
                            'bound_copies_moved', v_bound_copies, 'page_text', v_text,
                            'admitted', coalesce((v_counts->>'ADMITTED')::int, 0),
                            'batch_ids', coalesce((select jsonb_agg(x.value) from jsonb_each(v_batches) x), '[]'::jsonb));
end $function$
