-- CF-247 s1984 R8: the course link search picker skips retired and inactive courses.
-- Authority: COORD-S1 decision 17 Dec 2026 17:30 AEDT (admin #3438, link P0) under the Engine-V74-LinkStateReconciliation (#2264) approval; P0 register R8
--   ("No further acquisition spend on retired courses"; S2-L1 #2604: svc_course_link_search_next does not filter retired courses).
-- The fault: public.svc_course_link_search_next picked queued search rows whatever the course's lifecycle, so a retired (inactive) or suspended course
--   could be sent to a paid search. The link-search drivers were switched off until this was fixed.
-- Change (public.svc_course_link_search_next only, two guarded text edits, nothing else in the body):
--   a. the pick order query takes only courses whose catalogue lifecycle is active;
--   b. the final claim (for update skip locked) checks the same again, so a course retired between the pick and the claim stays queued and is not sent.
--   A queued row of an inactive course stays queued, untouched: if the course is reactivated it is picked again. No queue row is changed or deleted.
-- No catalogue value; no change to the gate, spend cap, priorities, recipe, worker, recorder or consumer API.
-- Replaces: public.svc_course_link_search_next(integer) (live md5 b4edde8aedba16fff9e01d5b4ce53fd8; two guarded text edits)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('public.svc_course_link_search_next(integer)'::regprocedure), chr(13), '');
        a1_old constant text := $o$     where s.state = 'queued'
       and (case when v_pass = 1 then s.provider_id = any (v_od) else not (s.provider_id = any (v_od)) end)
     -- v2.15.265$o$;
        a1_new constant text := $n$     where s.state = 'queued'
       and (case when v_pass = 1 then s.provider_id = any (v_od) else not (s.provider_id = any (v_od)) end)
       and c.lifecycle_status = 'active'  -- s1984 R8: never a retired, inactive or suspended course
     -- v2.15.265$n$;
        a2_old constant text := $o$     where s.state = 'queued' and s.course_id = any (v_ids)
       for update of s skip locked),$o$;
        a2_new constant text := $n$     where s.state = 'queued' and s.course_id = any (v_ids) and c.lifecycle_status = 'active'  -- s1984 R8: checked again at the claim
       for update of s skip locked),$n$;
begin
  if md5(pg_get_functiondef('public.svc_course_link_search_next(integer)'::regprocedure)) <> 'b4edde8aedba16fff9e01d5b4ce53fd8' then
    raise exception 's1984: public.svc_course_link_search_next is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a1_old, ''))) / length(a1_old) <> 1 then raise exception 's1984: pick anchor not found once'; end if;
  if (length(d) - length(replace(d, a2_old, ''))) / length(a2_old) <> 1 then raise exception 's1984: claim anchor not found once'; end if;
  execute replace(replace(d, a1_old, a1_new), a2_old, a2_new);
end $e$;
do $rb$
declare d text := pg_get_functiondef('public.svc_course_link_search_next(integer)'::regprocedure);
begin
  if (length(d) - length(replace(d, 'c.lifecycle_status = ''active''', ''))) / length('c.lifecycle_status = ''active''') <> 2 then raise exception 's1984 read-back'; end if;
end $rb$;
