CREATE OR REPLACE FUNCTION security.coverage_page_refused_host_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_new_evidence boolean := false; v_chk jsonb;
begin
  -- 31 Oct 2026 (StudySearch SS-007): a course under a binding remediation hold keeps its binding until a person lifts the hold
  if tg_op = 'UPDATE' and new.status in ('bound', 'ambiguous') and security.course_held_v1(new.course_id)
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = new.course_id and k.field = 'official_url') then
    return old;
  end if;
  if new.status in ('bound', 'ambiguous') and security.refused_host(new.url)
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = new.course_id and k.field = 'official_url') then
    new.status := 'mismatch'; new.read_status := 'refused_host'; new.identity_basis := null; new.next_read_at := null;
  -- 21 Oct 2026 (Platform Admin "Go on with task 3"): never a course page (setting pages.not_course_patterns)
  elsif new.status in ('bound', 'ambiguous') and security.not_course_page_v1(new.url)
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = new.course_id and k.field = 'official_url') then
    new.status := 'mismatch'; new.read_status := 'not_course_page'; new.identity_basis := null; new.next_read_at := null;
  end if;
  -- 2 Nov 2026 (E16-1, Platform Admin 07:21): the page must not contradict this course (security.course_page_check_v1), whichever lane binds
  -- it. Checked when a page is bound or re-bound, when it is first read, or when its identity proof changes; a page set by hand is not.
  if new.status in ('bound', 'ambiguous') and coalesce(new.basis, '') <> 'manual' and security.pipeline_num_v1('binding.identity_check', 1) >= 1
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = new.course_id and k.field in ('official_url', 'course_url')) then
    if tg_op = 'INSERT' then
      v_new_evidence := true;
    else
      v_new_evidence := new.url is distinct from old.url or old.status not in ('bound', 'ambiguous') or new.identity_basis is distinct from old.identity_basis
                        or (new.read_status = 'read' and old.read_status is distinct from 'read');
    end if;
    -- a page already rejected or blocked for this course (pipeline.page_rejections, pipeline.course_page_blocks) is refused by every lane
    if v_new_evidence and security.page_refused_v1(new.course_id, new.url) then
      new.status := 'mismatch'; new.read_status := 'page_refused'; new.identity_basis := null; new.next_read_at := null;
      v_new_evidence := false;
    end if;
    if v_new_evidence then
      v_chk := security.course_page_check_v1(new.course_id, coalesce(nullif(new.candidates->>'final_url', ''), new.url),
                                             coalesce(nullif(new.candidates->>'page_title', ''), new.candidates->>'h1'), new.identity_basis);
      if v_chk->>'verdict' = 'refuse' then
        perform security.binding_refusal_route_v1(new.course_id, new.url, v_chk, coalesce(new.basis, 'unknown'), new.evidence_id);
        new.status := 'mismatch'; new.read_status := 'identity_refused'; new.identity_basis := null; new.next_read_at := null;
      end if;
    end if;
  end if;
  return new;
end $function$
