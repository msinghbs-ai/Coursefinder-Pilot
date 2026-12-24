CREATE OR REPLACE FUNCTION security.gap_decide_v1(p_course uuid, p_attribute text, p_year integer, p_lists jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  f pipeline.closure_fields; v_provider uuid; v_adm boolean; v_held boolean; v_link record; v_ev record; v_read record; v_ver integer; v_rules text;
  v_d74 record; v_map pipeline.gap_reason_actions; v_open record; v_current boolean; v_in_list boolean; v_in_finder boolean;
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_action text; v_class text; v_reason text; v_evidence uuid; v_status text;
  v_src jsonb := '{}'::jsonb;  -- CF-247 s1938
begin
  select * into f from pipeline.closure_fields x where x.attribute = p_attribute and x.active;
  if f.field is null then return null; end if;
  select co.provider_id into v_provider from catalogue.courses co where co.id = p_course;
  v_adm := security.field_closure_admitted_v1(p_course, f.field, p_year);
  v_held := security.field_closure_held_v1(p_course, f.field);
  select l.id, l.url, l.status, l.evidence_id into v_link from catalogue.course_links l
   where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'
   order by l.is_primary desc nulls last, l.updated_at desc nulls last, l.id limit 1;
  select e.id, e.content_hash into v_ev from pipeline.evidence_artifacts e
   where e.storage_path is not null
     and (e.id = v_link.evidence_id or e.id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound')
          -- CF-247 s1938: the course page cycle's copy of the course's own link is a stored copy too
          or (security.pipeline_num_v1('gap.source_order_on', 1) >= 1
              and e.id = (select cs.evidence_id from pipeline.course_page_cycle_state cs where cs.course_id = p_course and cs.link_url = v_link.url)))
   order by security.page_copy_rank_v1(v_provider, e.id), e.captured_at desc nulls last, e.id limit 1;  -- v7.2 close item 7
  select r.reader_build, r.output, mp.v->>'mapping_version' mv into v_read
    from pipeline.reader_job_results r join pipeline.reader_job_manifests mf on mf.job_id = r.job_id
    left join lateral (select x v from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) x
                        where x->>'provider_id' = v_provider::text limit 1) mp on true
   where v_ev.id is not null and r.evidence_id = v_ev.id and r.route = 'fields_v1' and r.status = 'ok'
     and r.evidence_sha256 is not distinct from v_ev.content_hash and mf.fee_year = p_year
   order by r.recorded_at desc limit 1;
  v_ver := (select max(v.version) from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_provider and v.state in ('qualified', 'active'));
  v_current := v_read.output is not null and (v_build is null or v_read.reader_build is not distinct from v_build)
               and (v_ver is null or v_read.mv is not distinct from v_ver::text);
  v_rules := (select md5(coalesce(string_agg(r.id::text || ':' || coalesce(r.state, '') || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id), ''))
                from pipeline.reader_rules r where r.field in (f.field, coalesce(f.d74_field, f.field), 'all') and (r.provider_id is null or r.provider_id = v_provider))
             || security.reader_rules_country_fp_v1(v_provider, array[f.field, coalesce(f.d74_field, f.field), 'all']);  -- v7.2 close item 5
  -- gold1-fix item 7: a D74 reason counts only when it was judged on the page the active official link names
  select d.reason, b.created_at into v_d74 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
    join pipeline.evidence_artifacts de on de.id = d.evidence_id
   where f.d74_field is not null and v_link.url is not null and d.course_id = p_course and b.field = f.d74_field and b.reporting_year = p_year
     and security.d74_same_course_page_v1(v_provider, v_link.url, de.source_url)
   order by b.created_at desc, d.row_number limit 1;
  select a.absence_class cls, (a.reader_version = 'gap-controller-v1') ours, k.verified_negative neg into v_open
    from pipeline.course_field_absence a left join pipeline.field_absence_classes k on k.code = a.absence_class
   where a.course_id = p_course and a.field = f.field and a.resolved_at is null;
  v_in_list := case when p_lists->>'list_state' = 'checked' then not (coalesce(p_lists->'not_in_list', '[]'::jsonb) ? p_course::text) end;
  v_in_finder := case when p_lists->>'finder_state' = 'checked' then not (coalesce(p_lists->'not_in_finder', '[]'::jsonb) ? p_course::text) end;

  v_src := security.gap_source_pick_v1(p_course, f.field, p_year, v_provider, p_lists, v_ev.id is not null,  -- CF-247 s1938
             case f.d74_field when 'intakes' then v_read.output->>'intake_status' when 'fees' then v_read.output->>'fee_status' end);
  if v_adm then v_action := 'resolve';
  elsif v_held then v_action := 'held';
  elsif v_open.cls is not null and not coalesce(v_open.ours, false) and coalesce(v_open.neg, false) then
    v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict on the stored page kept';
  elsif f.year_list and f.field = 'fees' and v_in_list is false then  -- s1991: the year list is the fee list; it closes the fee field only
    v_action := 'closed'; v_class := 'not_published_for_year'; v_evidence := nullif(p_lists->>'list_evidence', '')::uuid;
    v_reason := 'Not in the university''s own ' || p_year || ' list (' || coalesce(p_lists->>'list_keys', '') || ')';
  elsif v_link.id is null then
    v_action := 'refind_page'; v_class := case when f.field = 'official_url' then 'needs_source_discovery' else 'identity_unresolved' end;
    v_reason := 'No own course page is bound: course-scoped re-find';
  elsif v_d74.reason is not null and v_d74.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'ADMITTED') then
    select * into v_map from pipeline.gap_reason_actions g where g.reason = v_d74.reason;
    v_action := coalesce(v_map.action, 'closed'); v_class := coalesce(v_map.absence_class, case when v_map.action is null then 'evidence_pending' end);
    v_reason := 'D74: ' || v_d74.reason;
    -- v7.2 close item 2: a reason whose row names view_action recapture_declared_view re-captures the course page through the university's declared
    -- international view first, when one can be built and none was captured within gap.recapture_view_retry_hours; otherwise the row's own action
    if v_map.view_action = 'recapture_declared_view' and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
      v_action := 'recapture_declared_view';
    end if;
    if v_action = 'queue_read' and v_current then v_action := 'closed'; end if;  -- read on the intended build already: recorded, not read again
    if v_action = 'resolve' then v_action := 'closed'; v_class := 'evidence_pending'; end if;  -- filled in another row or year: a person looks
  elsif v_src->>'source' = 'fee_list' then
    -- CF-247 s1938: the university's own fee list names the course and its fee-list step is queued: no capture or read until it has run
    v_action := 'fee_list_wait'; v_class := 'evidence_pending';
    v_reason := 'The university''s ' || p_year || ' fee list (' || coalesce(v_src->>'schedule_key', '') || ') names the course; its fee-list step is queued';
  elsif v_src->>'source' = 'approved_calendar' then
    -- CF-247 s1938: a month or session with no printed year: the approved calendar decision is the next source (no value is made here)
    v_action := 'calendar_decision'; v_class := 'evidence_pending'; v_evidence := v_ev.id;
    v_reason := 'Intakes read with no printed year: an approved ' || p_year || ' calendar decision is needed';
  elsif v_src->>'source' = 'fresh_capture' and v_ev.id is not null and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
    -- CF-247 s1938: the order puts a fresh capture before the stored copy
    v_action := 'recapture_declared_view'; v_class := 'evidence_pending'; v_reason := 'Source order: a fresh capture before the stored copy';
  elsif v_ev.id is null then
    v_action := 'capture_needed'; v_class := 'evidence_pending'; v_reason := 'Own page bound but no stored copy';
  elsif v_ver is null then
    v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'No qualified or active mapping for the university';
  elsif not v_current then
    v_action := 'queue_read'; v_class := 'evidence_pending'; v_evidence := v_ev.id; v_reason := 'Own page stored, not read on the intended build and mapping for ' || p_year;
  elsif f.field = 'fees' and jsonb_array_length(coalesce(p_lists->'lists', '[]'::jsonb)) > 0 then
    v_action := 'fee_list'; v_class := 'evidence_pending'; v_reason := 'The university''s ' || p_year || ' fee list applies (' || coalesce(p_lists->>'list_keys', '') || ')';
  else
    v_status := case f.d74_field when 'fees' then v_read.output->>'fee_status' when 'intakes' then v_read.output->>'intake_status'
                  when 'english' then case when jsonb_typeof(v_read.output->'ielts') = 'object' then 'read' else 'no_match' end
                  when 'deadline' then case when jsonb_typeof(v_read.output->'closing_date') = 'object' then 'read' else 'no_match' end end;
    if v_status in ('no_fee_pattern', 'no_intake_pattern', 'bad_pattern') then
      v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'The university''s settings have no working pattern for the field (' || v_status || ')';
    elsif v_status = 'not_international_view' then
      v_action := 'closed'; v_class := 'identity_unresolved'; v_reason := 'The stored page is not the international view';
    elsif v_status = 'no_match' then
      v_action := 'closed'; v_class := 'not_on_this_page'; v_evidence := v_ev.id; v_reason := 'Read on the intended build: the page does not state it';
    elsif v_open.cls is not null and not coalesce(v_open.ours, false) then
      v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict kept';
    else
      v_action := 'closed'; v_class := coalesce((select c.absence_class from pipeline.course_attribute_coverage c where c.course_id = p_course and c.attribute = p_attribute),
                                                'evidence_pending');
      v_reason := 'Read on the intended build; no governed value for the field yet';
    end if;
  end if;

  if v_action = 'fee_list_wait' then  -- CF-247 s1938: decided again at every run until the list's step has run
    return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', null,
      'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder, 'fingerprint', 'retry',
      'inputs', jsonb_build_object('link', v_link.url, 'source', v_src, 'list_state', p_lists->>'list_state'));
  end if;
  return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', v_evidence,
    'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder,
    'fingerprint', md5(concat_ws('|', v_adm::text, v_held::text, coalesce(v_link.id::text, '-'), coalesce(v_link.url, '-'), coalesce(v_ev.content_hash, '-'),
       coalesce(v_read.reader_build, '-'), coalesce(v_read.mv, '-'), (v_read.output is not null)::text, coalesce(v_ver::text, '-'), v_rules,
       coalesce(v_d74.reason, '-'), case when coalesce(v_open.ours, false) then '-' else coalesce(v_open.cls, '-') end,  -- its own row never changes the fingerprint
       coalesce(v_in_list::text, '-'), coalesce(v_in_finder::text, '-'),
       case when f.year_list or v_in_finder is not null then coalesce(p_lists->>'fingerprint', '-') else '-' end)
       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end
       -- CF-247 s1938: an action chosen by the source order carries its source, so it runs once; decisions the order leaves as before keep
       -- their fingerprint (no re-decision wave at release)
       || case when v_src->>'source' in ('fee_list', 'approved_calendar')
                 or (v_src->>'source' = 'fresh_capture' and v_action = 'recapture_declared_view' and v_ev.id is not null) then '|src:' || (v_src->>'source') else '' end),  -- v7.2 close item 2: its own fingerprint, so it runs
    'inputs', jsonb_build_object('link', v_link.url, 'page_sha256', v_ev.content_hash, 'read_build', v_read.reader_build, 'read_mapping', v_read.mv,
       'mapping_version', v_ver, 'intended_build', v_build, 'd74', v_d74.reason, 'list_state', p_lists->>'list_state', 'finder_state', p_lists->>'finder_state'));
end $function$
