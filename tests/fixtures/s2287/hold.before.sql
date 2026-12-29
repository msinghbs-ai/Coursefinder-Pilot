CREATE OR REPLACE FUNCTION security.course_link_hold_basis_v1(p_course uuid, p_link_type text, p_url text, p_source uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_norm text := security.course_link_norm_v1(p_url); v_status text; v_r jsonb;
begin
  if p_course is null or coalesce(btrim(p_url), '') = '' then return null; end if;
  select l.status into v_status from catalogue.course_links l where l.course_id = p_course and l.link_type = p_link_type and l.url = p_url;
  -- an active link is never held: a re-read of the shown page goes on as before
  if v_status = 'active' then return null; end if;
  -- superseded or retired: the address itself was set aside (a person, the link tranche, a Layer 4 decision or rule, an award clean-up)
  if v_status in ('inactive', 'deprecated') then
    return jsonb_build_object('route', case v_status when 'deprecated' then 'retired' else 'superseded' end, 'status', v_status);
  end if;
  -- a new spelling of a page set aside (La Trobe '#/overview?studentType=int': the same page under security.course_link_norm_v1)
  if v_status is null then
    select jsonb_build_object('route', case l.status when 'deprecated' then 'retired' else 'superseded' end, 'same_page_as', l.url, 'status', l.status) into v_r
      from catalogue.course_links l
     where l.course_id = p_course and l.link_type = p_link_type and l.status in ('inactive', 'deprecated') and security.course_link_norm_v1(l.url) = v_norm
     limit 1;
    if v_r is not null then return v_r; end if;
  end if;
  -- retired: written from a retired source
  if p_source is not null and exists (select 1 from pipeline.sources s where s.id = p_source and s.status = 'retired') then
    return jsonb_build_object('route', 'retired', 'source_id', p_source);
  end if;
  if p_link_type is distinct from 'official_course' then return null; end if;
  -- held: an open binding remediation hold (SS-007, E16 containment)
  if security.course_held_v1(p_course) then return jsonb_build_object('route', 'held', 'hold', 'course_remediation_holds'); end if;
  -- held: a link that is not active waits while a Layer 4 course-link review is pending on the course
  if v_status is not null then
    select jsonb_build_object('route', 'held', 'layer4_item', i.id, 'status', v_status) into v_r
      from pipeline.layer4_review_items i
     where i.entity_id = p_course and i.field_code = 'official_course_url' and i.status = 'pending' and i.entity_type = 'course'
     limit 1;
    if v_r is not null then return v_r; end if;
  end if;
  -- rejected: a page rejection or block for the course at the same page
  select jsonb_build_object('route', 'rejected', 'page_rejection', r.source, 'rejected_at', r.rejected_at) into v_r
    from pipeline.page_rejections r where r.course_id = p_course and security.course_link_norm_v1(r.url) = v_norm limit 1;
  if v_r is not null then return v_r; end if;
  select jsonb_build_object('route', 'rejected', 'page_block', b.reason, 'blocked_at', b.created_at) into v_r
    from pipeline.course_page_blocks b where b.course_id = p_course and security.course_link_norm_v1(b.url) = v_norm limit 1;
  if v_r is not null then return v_r; end if;
  -- rejected: a Layer 4 decision kept the page we hold instead of this one, and no later decision approved it
  select jsonb_build_object('route', 'rejected', 'layer4_item', i.id, 'decided_at', i.decided_at) into v_r
    from pipeline.layer4_review_items i
   where i.entity_id = p_course and i.field_code = 'official_course_url' and i.status = 'rejected' and i.entity_type = 'course'
     and security.course_link_norm_v1(coalesce(i.proposed_value->>'course_url', i.proposed_value->>'url')) = v_norm
     and not exists (select 1 from pipeline.layer4_review_items a
                      where a.entity_id = p_course and a.field_code = 'official_course_url' and a.status in ('approved', 'edited_approved') and a.entity_type = 'course'
                        and security.course_link_norm_v1(coalesce(a.proposed_value->>'course_url', a.proposed_value->>'url')) = v_norm
                        and coalesce(a.decided_at, a.created_at) > coalesce(i.decided_at, i.created_at))
   order by i.decided_at desc nulls last limit 1;
  if v_r is not null then return v_r; end if;
  -- superseded: a later approved Layer 4 decision replaced this page with another one
  select jsonb_build_object('route', 'superseded', 'layer4_item', i.id, 'decided_at', i.decided_at) into v_r
    from pipeline.layer4_review_items i
   where i.entity_id = p_course and i.field_code = 'official_course_url' and i.status = 'approved' and i.entity_type = 'course'
     and jsonb_typeof(i.before_value) = 'array'
     and exists (select 1 from jsonb_array_elements_text(i.before_value) b where security.course_link_norm_v1(b) = v_norm)
     and security.course_link_norm_v1(coalesce(i.proposed_value->>'course_url', i.proposed_value->>'url')) <> v_norm
     and not exists (select 1 from pipeline.layer4_review_items a
                      where a.entity_id = p_course and a.field_code = 'official_course_url' and a.status in ('approved', 'edited_approved') and a.entity_type = 'course'
                        and security.course_link_norm_v1(coalesce(a.proposed_value->>'course_url', a.proposed_value->>'url')) = v_norm
                        and coalesce(a.decided_at, a.created_at) > coalesce(i.decided_at, i.created_at))
   order by i.decided_at desc nulls last limit 1;
  return v_r;
end $function$
