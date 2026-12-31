CREATE OR REPLACE FUNCTION security.binding_refusal_route_v1(p_course uuid, p_url text, p_check jsonb, p_lane text, p_evidence uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_prov uuid; v_ev uuid;
begin
  select provider_id into v_prov from catalogue.courses where id = p_course;
  if v_prov is null or coalesce(btrim(p_url), '') = '' then return 'nothing'; end if;
  -- no lane binds this page to this course again (security.page_refused_v1); the row is kept as the record of why
  insert into pipeline.page_rejections(course_id, url, provider_id, evidence_id, source, reason, signals)
  values (p_course, p_url, v_prov, p_evidence, 'binding_check', coalesce(p_check->>'reason', 'the page is not proved to be this course''s page'),
          jsonb_build_object('rule', p_check->>'rule', 'lane', p_lane, 'check', p_check, 'decision', 'E16 (Platform Admin 2 Nov 2026 07:21)'))
  on conflict (course_id, url) do nothing;
  -- one course link item at a time per course (the same lock for every lane, so two lanes cannot both add one)
  perform pg_advisory_xact_lock(hashtext('layer4 course link ' || p_course::text));
  if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = p_course and i.field_code = 'official_course_url' and i.status = 'pending') then
    return 'pending_item_kept';
  end if;
  -- Decision 263: a page a person or a rule already decided for this course is not raised again
  if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = p_course and i.field_code = 'official_course_url'
                and security.layer4_url_key_v1(i.proposed_value->>'course_url') = security.layer4_url_key_v1(p_url)) then
    return 'decided_before';
  end if;
  -- Decision 179 (Platform Admin 3 Nov 2026 20:29): a refused page of a course with no held page raises no review item; the course joins the
  -- Course page needed list (the refusal is recorded above). A held page in dispute still comes to Layer 4.
  if security.pipeline_num_v1('layer4.page_needed_on', 1) >= 1
     and not exists (select 1 from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active') then
    return security.course_page_needed_add_v1(p_course, p_url, 'The page found automatically was not linked: ' || coalesce(p_check->>'reason', 'it is not proved to be this course''s page'),
                                              p_lane, (select e.id from pipeline.evidence_artifacts e where e.id = p_evidence), null);
  end if;
  select e.id into v_ev from pipeline.evidence_artifacts e where e.id = p_evidence;
  insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
  values ('course', p_course, 'official_course_url', v_ev,
          (select coalesce(jsonb_agg(l.url order by l.is_primary desc, l.url), '[]'::jsonb) from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'),
          jsonb_build_object('course_url', p_url),
          jsonb_build_object('source', 'binding check', 'page', p_url, 'rule', p_check->>'rule', 'lane', p_lane, 'check', p_check->'checks'),
          '{}'::jsonb, 'pending',
          'The page found automatically was not linked: ' || coalesce(p_check->>'reason', 'it is not proved to be this course''s page') || '. If it is this course''s own page, choose Use the new page; otherwise keep the page we hold.',
          'CF-CHG-20260915-247; E16 (Platform Admin 2 Nov 2026 07:21)');
  return 'item_created';
end $function$
