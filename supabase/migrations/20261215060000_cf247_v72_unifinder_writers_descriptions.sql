-- CF-247 v7.2 "UniFinder writers: links, entry, descriptions", part 3: the description writer; with the fee-list route and the "not published for
-- the year" outcome.
-- APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 07:15 AEDT (RULE 0.1): "One PR: links, entry, descriptions". RESTART APPROVED: Platform Admin,
-- 11 Dec 2026 10:46 AEDT, in the main chat: "Make sure its aligned with v7.2 flow no old jobs, need converted if required".
-- ADDITION APPROVED: Platform Admin, 11 Dec 2026 11:20 AEDT, relayed by COORD-S1 11:22: "Keep 2026 labelled; add the route to the writers PR".
-- Design: admin docs/platform/globaled-pim/v7.2/V72-UNIFINDER-WRITERS-AMENDMENT.md. Generic engine work: no university, course, address, pattern,
-- word list, amount or date is written here (RULE 0.5, 0.7).
--
-- 1. The description writer (flow: stored own-site copy, GOLD2-proven link, read, D74 proof, one writer, validator).
--    Today the stored description_summary_v1 readings never reach admission. security.d74_description_proofs_v1 takes, for each active course with
--    no description, the latest own-site copy of its proven official link address that has a description_summary_v1 reading on its bytes, and
--    proves it with the checks converted from the retiring course-description-machine (its helpers, not the job): every span the reading cites is printed (with every sentence's on-page result and claims citing only those spans)
--    on the same copy's page_text_v1 reading; the wording policy (security.cdesc_machine_text_check_v1); the length and sentence limits
--    (security.description_text_check_v1); no manual lock, no pending Layer 4 item, no other course of the university with the same text.
--    security.d74_description_batch_v1 is the one writer: a proved reading (ROW_VERIFIED) is admitted under the standing machine-admission policy
--    for first course descriptions (Platform Admin decision 10 Nov 2026, setting enrich.course_description_machine_on): a Layer 4 item decided by
--    the machine account, the description written only when empty, a pilot_write_v1 receipt naming the item, a D74 disposition (field
--    description) read back by the write validator. A reading the proof cannot settle (quote not on the page, wording, shape, duplicate) goes to
--    Layer 4 for a person (course_description_first_read), capped by d74.description_layer4_max_pending. A copy with no page text is sent to the
--    page text reader (E8). Rollup target d74-descriptions (catalogued; no cron job).
-- 2. The fee-list route (addition a): security.fee_schedule_register_v1 registers a university's own fee list in
--    pipeline.fee_schedule_registrations (until now only security.small_provider_fee_apply_v1 created rows): the Platform Admin or the service,
--    with a reason; the list on the university's own host; one CRICOS provider code; a year in the rolling window; a known basis and period;
--    one row for each (provider, address, year); logged. Public entry: public.svc_fee_schedule_register_v1.
-- 3. Not published for the year (addition b): D74 fees (security.d74_fee_proofs_v2, md5-guarded edit) records FEE_YEAR_NOT_PUBLISHED when the
--    university's own international page, bound to the course, prints only an earlier year's fee (the quote prints that year and is on the page).
--    The gap controller maps it to the absence class not_published_for_year for the reporting year (pipeline.gap_reason_actions); the earlier
--    year's value stays live with its year label. Nothing is withdrawn.
--
-- Guards: security.d74_fee_proofs_v2 is md5-checked (b94d8e80529a3d4a4c9749e362daead4) and edited once in place; the write validator's code,
-- targets and routes are unchanged (catalogue.courses description already validates on a decided Layer 4 item), so its qualification stands.
-- Replaces: security.d74_fee_proofs_v2 (one exact edit); the description admission of course-description-machine (cron off; its checks converted)
-- Retires: course-description-machine, course-description-stale-retire, cdesc-e16-reoffer's role as the only path for stored readings (marked with
--   replaced_by; nothing called or revived)
-- G1: rollup target d74-descriptions, catalogued. G2: d74.description_* settings. G3: no consumer object. Locks read, never changed. Cron untouched.
-- Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the new functions and the edit

do $pre$
begin
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'b94d8e80529a3d4a4c9749e362daead4' then
    raise exception 'v7.2 writers part 3 pre-check: security.d74_fee_proofs_v2 is not the expected live body';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'd74.description_enabled', 'Description writer: on', '1 runs the D74 description writer (stored description readings of proven own pages); 0 stops it.',
  'number', to_jsonb(1), 0, 1, 'on/off', 'Descriptions', 'security.d74_descriptions_tick_v1', 620, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_rows_per_batch', 'Description writer: courses a university a run', 'Each run judges at most this many courses of one university.',
  'number', to_jsonb(60), 5, 1000, 'rows', 'Descriptions', 'security.d74_description_batch_v1', 621, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_providers_per_tick', 'Description writer: universities a run', 'Each run works for at most this many universities, the longest waiting first.',
  'number', to_jsonb(4), 1, 100, 'universities', 'Descriptions', 'security.d74_descriptions_tick_v1', 622, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_tick_seconds', 'Description writer: time a run', 'A run starts no new university, and a batch writes no new row, after this many seconds.',
  'number', to_jsonb(25), 5, 120, 'seconds', 'Descriptions', 'security.d74_descriptions_tick_v1', 623, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_retry_hours', 'Description writer: hours before a refused reading is judged again', 'A course and stored copy refused within this many hours is not judged again unless the copy changed.',
  'number', to_jsonb(24), 1, 720, 'hours', 'Descriptions', 'security.d74_description_proofs_v1', 624, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_readback_batches', 'Description writer: batches read back a run', 'Each run reads back at most this many written batches first.',
  'number', to_jsonb(4), 0, 50, 'batches', 'Descriptions', 'security.d74_descriptions_tick_v1', 625, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_layer4_max_pending', 'Description writer: Layer 4 items waiting at most', 'A reading the proof cannot settle goes to Layer 4 only while fewer than this many description items wait for a person.',
  'number', to_jsonb(400), 0, 10000, 'items', 'Descriptions', 'security.d74_description_batch_v1', 626, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)'),
 ('pipeline', 'd74.description_page_text_per_run', 'Description writer: stored copies sent for page text a university a run', 'E8: a copy with a description reading and no page_text_v1 reading is sent to the page text reader ($0); at most this many a university a run.',
  'number', to_jsonb(60), 0, 2000, 'copies', 'Descriptions', 'security.d74_description_batch_v1', 627, 'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46)')
on conflict (toolset_key, key) do nothing;

insert into pipeline.module_registry(module, label, state, fields, reason, qualify, admit_target, canary_field, compare_kind, reader_route)
values ('description', 'Course descriptions', 'draft', '["description"]'::jsonb,
        'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15): a D74 batch field (pipeline.d74_field_batches); no mapping module, so draft',
        '{}'::jsonb, jsonb_build_object('tables', jsonb_build_array('catalogue.courses'), 'columns', jsonb_build_array('description'), 'receipt', 'pilot_write_v1'),
        null, 'text_supported', 'description-summary-v1')
on conflict (module) do nothing;

-- 1a. the proofs: each course with no description, its proven link's latest own-site copy with a stored description reading, and the reason
CREATE OR REPLACE FUNCTION security.d74_description_proofs_v1(p_provider uuid, p_limit integer)
 RETURNS TABLE(course_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, description text, sentences jsonb, reason text, detail text, spans jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with courses as materialized (
    select c.id from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is null),
  cand as materialized (
    -- the latest own-site copy of each active official link address that has a description_summary_v1 reading on its bytes
    select distinct on (co.id) co.id course_id, l.url, x.evidence_id, x.content_hash, x.job_id, x.output, x.storage_path
      from courses co
      join catalogue.course_links l on l.course_id = co.id and l.link_type = 'official_course' and l.status = 'active'
      cross join lateral (
        select e.id evidence_id, e.content_hash, e.storage_path, e.captured_at, r.job_id, r.output
          from pipeline.evidence_artifacts e
          join lateral (select r.job_id, r.output from pipeline.reader_job_results r
                         where r.evidence_id = e.id and r.route = 'description_summary_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                         order by r.recorded_at desc limit 1) r on true
         where lower(e.source_url) = lower(l.url) and e.source_url = l.url and e.storage_path is not null
         order by e.captured_at desc nulls last, e.id limit 1) x
     order by co.id, l.is_primary desc, x.captured_at desc nulls last),
  work as (
    select c.* from cand c
     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.course_id = c.course_id and d.evidence_id = c.evidence_id and b.provider_id = p_provider and b.field = 'description'
                          and d.sha256 is not distinct from c.content_hash and d.reason not in ('ADMITTED', 'ROW_VERIFIED')
                          and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.description_retry_hours', 24)::integer))
     order by c.course_id limit greatest(0, coalesce(p_limit, 0))),
  judged as (
    select w.*, nullif(btrim(w.output->>'text'), '') txt,
           case when jsonb_typeof(w.output->'sentences') = 'array' then w.output->'sentences' else '[]'::jsonb end sents,
           (select t.output from pipeline.reader_job_results t where t.evidence_id = w.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                                                                and t.evidence_sha256 is not distinct from w.content_hash order by t.recorded_at desc limit 1) pt
      from work w),
  checked as (
    select j.*,
           case when j.txt is null then null else security.cdesc_machine_text_check_v1(p_provider, j.txt, j.sents) end policy,
           case when j.txt is null then null else security.description_text_check_v1('course', j.txt) end shape
      from judged j)
  select k.course_id, k.evidence_id, k.job_id, k.url, k.content_hash, k.txt, k.sents,
         case
           when k.storage_path is null or k.content_hash is null then 'RETAINED_HASH_MISMATCH'
           when security.provider_page_host_v1(p_provider, k.url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
           when k.txt is null or jsonb_array_length(k.sents) = 0 then 'DESCRIPTION_NO_SENTENCES'
           when k.pt is null or coalesce(k.pt->>'text', '') = '' then 'PAGE_TEXT_NOT_READ'
           when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = k.course_id and m.field in ('description', 'all')) then 'MANUAL_LOCK'
           when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k.course_id
                          and i.field_code = 'course_description_first_read' and i.status = 'pending') then 'LAYER4_PENDING'
           -- every sentence carries the reader's on-page result; every span the reading cites is printed on the same stored copy's page text; every
           -- claim cites only those spans (a sentence's quote is a window joined from its spans, so the spans are what is checked)
           when jsonb_typeof(k.output->'cited_spans') is distinct from 'array' or jsonb_array_length(k.output->'cited_spans') = 0
             or exists (select 1 from jsonb_array_elements(k.sents) s where (s->>'on_page')::boolean is distinct from true)
             or exists (select 1 from jsonb_array_elements(k.output->'cited_spans') x
                         where not coalesce(security.gdam_printed_v1(k.pt->>'text', x->>'exact_text'), false))
             or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(k.output->'claims') = 'array' then k.output->'claims' else '[]'::jsonb end) c
                          cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c->'evidence_ids') = 'array' then c->'evidence_ids' else '[]'::jsonb end) eid
                         where not exists (select 1 from jsonb_array_elements(k.output->'cited_spans') x where x->>'id' = eid)) then
             case when coalesce((k.pt->>'text_truncated')::boolean, false) then 'PAGE_TEXT_TRUNCATED' else 'QUOTE_NOT_ON_PAGE' end
           when k.policy is not null then 'DESCRIPTION_POLICY'
           when not coalesce((k.shape->>'ok')::boolean, false) then 'DESCRIPTION_SHAPE'
           when exists (select 1 from catalogue.courses o where o.provider_id = p_provider and o.id <> k.course_id and o.lifecycle_status = 'active'
                          and lower(btrim(o.description)) = lower(k.txt)) then 'DUPLICATE_TEXT'
           else 'ROW_VERIFIED' end,
         coalesce(k.policy, case when not coalesce((k.shape->>'ok')::boolean, true) then k.shape->>'problems' end),
         case when jsonb_typeof(k.output->'cited_spans') = 'array' then k.output->'cited_spans' else '[]'::jsonb end
    from checked k
$function$;
comment on function security.d74_description_proofs_v1(uuid, integer) is
  'v7.2 UniFinder writers part 3: the description writer''s candidates for one university (active courses with no description; the latest own-site copy of the proven official link with a stored description_summary_v1 reading) with their D74 reason. Checks converted from course-description-machine (every cited span printed on the same copy''s page text, on-page results, claims citing only those spans, wording policy, shape, lock, pending item, duplicate). Reads stored copies and readings only.';

-- 1b. the one writer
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
end $function$;
comment on function security.d74_description_batch_v1(uuid, integer, integer) is
  'v7.2 UniFinder writers part 3: the one writer of first course descriptions from stored description readings proven by D74 (machine-rule Layer 4 decision under the 10 Nov 2026 policy, pilot_write_v1 receipt, D74 disposition field description, validator read-back); what it cannot settle goes to Layer 4. Writes only an empty description.';

-- 1c. the run: read-backs first, then the universities with courses waiting
CREATE OR REPLACE FUNCTION security.d74_descriptions_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.description_tick_seconds', 25));
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_qualified text; w record; v_checked jsonb := '[]'::jsonb; v_runs jsonb := '[]'::jsonb;
begin
  if security.pipeline_num_v1('d74.description_enabled', 1) <> 1 then return jsonb_build_object('skipped', 'd74.description_enabled is 0'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-descriptions-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for w in select b.id from pipeline.d74_field_batches b where b.field = 'description' and b.state = 'awaiting_readback'
            order by b.last_readback_at nulls first, b.created_at limit security.pipeline_num_v1('d74.description_readback_batches', 4)::integer loop
    exit when clock_timestamp() >= v_cutoff;
    v_checked := v_checked || jsonb_build_array(security.d74_validate_pending_v1(w.id, security.pipeline_num_v1('d74.link_readbacks_per_batch', 60)::integer));
  end loop;
  perform set_config('cf.d74_description_deadline', v_cutoff::text, true);
  for w in
    with gaps as (
      select c.provider_id from catalogue.courses c
       where c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is null
         and exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active')
       group by c.provider_id),
    last_run as (select b.provider_id, max(b.created_at) at from pipeline.d74_field_batches b where b.field = 'description' group by b.provider_id)
    select pr.id from catalogue.providers pr join ref.countries k on k.id = pr.country_id and k.iso_alpha2 = any (v_countries)
      join gaps g on g.provider_id = pr.id left join last_run lr on lr.provider_id = pr.id
     where pr.lifecycle_status = 'active' and security.engine_pick_ok_v1(pr.id)
     order by lr.at nulls first, pr.id
     limit security.pipeline_num_v1('d74.description_providers_per_tick', 4)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_runs := v_runs || jsonb_build_array(security.d74_description_batch_v1(w.id, v_year, security.pipeline_num_v1('d74.description_rows_per_batch', 60)::integer));
  end loop;
  perform security.d74_write_run_record_v1('d74-descriptions', v_started, v_runs);
  return jsonb_build_object('runs', v_runs, 'checked', v_checked);
end $function$;
comment on function security.d74_descriptions_tick_v1() is
  'v7.2 UniFinder writers part 3: rollup target d74-descriptions: reads back written description batches, then runs the description writer for the universities with courses waiting (the longest waiting first).';

insert into pipeline.rollup_targets(target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)
values ('d74-descriptions', 'select security.d74_descriptions_tick_v1()', md5('select security.d74_descriptions_tick_v1()'), '2-59/10 * * * *', 'A', 7, true, 'live', 30000,
        'v7.2 UniFinder writers part 3 (Platform Admin approval 11 Dec 2026 07:15 and 10:46): the one description writer (stored description readings of proven own pages, D74, validator read-back); replaces course-description-machine''s admission.', '01:00:00')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)
values ('d74-descriptions', 'Admission', 29, 'Description writer (D74)',
        'Proves each stored description reading on the course''s own page (every quote printed on the same copy, wording, shape, duplicates), writes an empty description under the machine-admission policy with a receipt read back by the write validator, and sends what it cannot settle to Layer 4.', 6, true)
on conflict (jobname) do nothing;

-- the legacy description admission: off already (cron inactive); its checks are converted here and its parts name this writer
update pipeline.component_register set replaced_by = 'security.d74_description_batch_v1 (rollup target d74-descriptions; v7.2 UniFinder writers part 3)',
       note = coalesce(note || ' | ', '') || 'v7.2 UniFinder writers 11 Dec 2026 (Platform Admin 10:46 "no old jobs, need converted if required"): admission checks converted into the D74 description writer; not called',
       updated_at = now()
 where name in ('course-description-machine', 'course-description-stale-retire') and status = 'retiring';

-- 2. the fee-list route
CREATE OR REPLACE FUNCTION security.fee_schedule_register_v1(p_provider uuid, p_url text, p_fee_year integer, p_basis text, p_fee_period text, p_label text,
                                                             p_reason text, p_state text DEFAULT 'active', p_format text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cricos text; v_url text := btrim(coalesce(p_url, '')); v_key text; v_now int := extract(year from (now() at time zone 'Australia/Melbourne'))::int; r pipeline.fee_schedule_registrations;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if v_url !~ '^https://[^/?#@[:space:]]+' or v_url ~ '[[:space:]]' or length(v_url) > 1000 then raise exception 'INVALID_INPUT: one https address' using errcode = '22023'; end if;
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then raise exception 'INVALID_INPUT: the list must be on the university''s own host' using errcode = '22023'; end if;
  if p_fee_year is null or p_fee_year < v_now - 1 or p_fee_year > v_now + security.pipeline_num_v1('lookups.intake_years_ahead', 2)::int then
    raise exception 'INVALID_INPUT: the year is outside the rolling window' using errcode = '22023';
  end if;
  if coalesce(p_basis, '') not in (select distinct x.basis from pipeline.fee_schedule_registrations x) then raise exception 'INVALID_INPUT: unknown basis %', p_basis using errcode = '22023'; end if;
  if coalesce(p_fee_period, '') not in ('year', 'session', 'semester', 'trimester') then raise exception 'INVALID_INPUT: unknown fee period' using errcode = '22023'; end if;  -- fixed: the table's own check
  if coalesce(p_state, '') not in ('active', 'held') then raise exception 'INVALID_INPUT: the state is active or held' using errcode = '22023'; end if;
  if coalesce(btrim(p_label), '') = '' then raise exception 'INVALID_INPUT: a label is required' using errcode = '22023'; end if;
  select min(upper(btrim(pr.registration_code))) into v_cricos from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = 'cricos' and coalesce(pr.status, 'active') not in ('inactive', 'cancelled', 'archived')
  having count(distinct upper(btrim(pr.registration_code))) = 1;
  if v_cricos is null then raise exception 'INVALID_INPUT: the university has no single CRICOS provider code' using errcode = '22023'; end if;
  select * into r from pipeline.fee_schedule_registrations x where x.provider_cricos = v_cricos and x.url = v_url and x.fee_year = p_fee_year limit 1;
  if r.schedule_key is not null then
    return jsonb_build_object('registered', false, 'reason', 'ALREADY_REGISTERED', 'schedule_key', r.schedule_key, 'state', r.state);
  end if;
  v_key := lower(v_cricos) || '_' || p_fee_year || '_' || left(md5(v_url), 12);  -- fixed: the key's own form (letters, digits and underscores)
  insert into pipeline.fee_schedule_registrations(schedule_key, provider_cricos, url, fee_year, basis, label, format, fee_period, state, reason)
  values (v_key, v_cricos, v_url, p_fee_year, p_basis, btrim(p_label), p_format, p_fee_period, p_state, btrim(p_reason))
  returning * into r;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('fee_schedules', 'fee_schedule_register', v_key,
          jsonb_build_object('provider_id', p_provider, 'provider_cricos', v_cricos, 'url', v_url, 'fee_year', p_fee_year, 'basis', p_basis, 'fee_period', p_fee_period,
                             'state', p_state, 'reason', btrim(p_reason), 'by', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
                             'change_ref', 'v7.2 UniFinder writers (Platform Admin 11 Dec 2026 11:20)'));
  return jsonb_build_object('registered', true, 'schedule_key', r.schedule_key, 'state', r.state, 'fee_year', r.fee_year);
end $function$;
comment on function security.fee_schedule_register_v1(uuid, text, integer, text, text, text, text, text, text) is
  'v7.2 UniFinder writers (Platform Admin 11 Dec 2026 11:20): the governed route to register a university''s own fee list (pipeline.fee_schedule_registrations): Platform Admin or the service, with a reason; own host; one CRICOS provider code; a year in the rolling window; a known basis and period; one row a (provider, address, year); logged. The list is read and checked by the existing fee schedule route before any value is admitted.';

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_register_v1(p_provider uuid, p_url text, p_fee_year integer, p_basis text, p_fee_period text, p_label text,
                                                                p_reason text, p_state text DEFAULT 'active', p_format text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select security.fee_schedule_register_v1(p_provider, p_url, p_fee_year, p_basis, p_fee_period, p_label, p_reason, p_state, p_format)
$function$;
comment on function public.svc_fee_schedule_register_v1(uuid, text, integer, text, text, text, text, text, text) is
  'v7.2 UniFinder writers: public entry of security.fee_schedule_register_v1 (its own role check applies).';
revoke all on function public.svc_fee_schedule_register_v1(uuid, text, integer, text, text, text, text, text, text) from public, anon;
grant execute on function public.svc_fee_schedule_register_v1(uuid, text, integer, text, text, text, text, text, text) to authenticated, service_role;

-- 3. not published for the year: D74 fees records it; the gap controller closes the reporting year as not_published_for_year
create or replace function pg_temp.v72d_edit(p_sig text, p_old text, p_new text, p_times int) returns void language plpgsql as $f$
declare v_def text := pg_get_functiondef(p_sig::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, p_old, ''))) / length(p_old) <> p_times then
    raise exception 'v7.2 writers part 3: an edit of % is not found exactly % time(s)', p_sig, p_times;
  end if;
  execute replace(v_def, p_old, p_new);
end $f$;

select pg_temp.v72d_edit('security.d74_fee_proofs_v2(uuid,uuid,integer)',
  $a$      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
$a$,
  $a$      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      -- v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the university's own international page, bound to the course, prints
      -- only an earlier year's fee (the quote prints that year and is on the page): the reporting year is not published; the earlier value stays
      when f.fee->>'year' ~ '^[0-9]{4}$' and (f.fee->>'year')::integer < p_year
        and coalesce(security.gdam_printed_v1(f.quote, f.fee->>'year'), false)
        and f.printed is not null and coalesce(security.gdam_printed_v1(f.printed, f.quote), false) then 'FEE_YEAR_NOT_PUBLISHED'
$a$, 1);

insert into pipeline.gap_reason_actions(reason, action, absence_class, note)
values ('FEE_YEAR_NOT_PUBLISHED', 'closed', 'not_published_for_year',
        'v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the own international page prints only an earlier year''s fee; the reporting year is recorded not published, the earlier value stays with its year label; checked again when the page changes')
on conflict (reason) do nothing;

do $chk$
begin
  if position('''FEE_YEAR_NOT_PUBLISHED''' in pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 'v7.2 writers part 3 read-back failed: D74 fees does not record FEE_YEAR_NOT_PUBLISHED';
  end if;
  if (select absence_class from pipeline.gap_reason_actions where reason = 'FEE_YEAR_NOT_PUBLISHED') is distinct from 'not_published_for_year' then
    raise exception 'v7.2 writers part 3 read-back failed: FEE_YEAR_NOT_PUBLISHED is not mapped to not_published_for_year';
  end if;
  if (select enabled from pipeline.rollup_targets where target_code = 'd74-descriptions') is distinct from true then
    raise exception 'v7.2 writers part 3 read-back failed: rollup target d74-descriptions is not live';
  end if;
end $chk$;
