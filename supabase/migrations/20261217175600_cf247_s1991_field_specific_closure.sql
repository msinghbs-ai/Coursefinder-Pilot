-- CF-247 s1991 Field-specific closure correction: a fee schedule never closes an intake gap (Platform Admin approval, SS-Programme-Control #3452 item 1,
--   17 Dec 2026 18:45 AEDT; defect #3450; Platform Admin P0 19:14 item 1).
-- The fault: security.gap_decide_v1 closed any field marked year_list as not_published_for_year when the course was missing from the university's year
--   list. That list is the university's registered fee schedule (security.field_closure_year_lists_v1), so a course missing from the international fee
--   list was closed for intakes too: 823 intake gaps on the platform (115 at Melbourne) were recorded as not published on fee evidence alone.
-- Change:
--   1. security.gap_decide_v1, one guarded edit: the year list closes only the field it is evidence for, the fee field. Every other field goes on to its
--      own sources (page, calendar, capture), as for a course the list does name. Genuine absence, holds, locks and admitted values are unchanged.
--   2. Only the intake decisions that rested on the fee list are re-decided: their fingerprint becomes 'retry' (the gap controller's own re-check
--      signal, at its usual run limits), and the earlier decision is kept in inputs.s1991_prior. No other field, gap or value is touched.
-- No catalogue value; no job; no setting.
-- Replaces: security.gap_decide_v1(uuid, text, integer, jsonb) (live md5 99c39c40bfb9915abb05b94a16546300; one guarded text edit)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$  elsif f.year_list and v_in_list is false then$o$;
        a_new constant text := $n$  elsif f.year_list and f.field = 'fees' and v_in_list is false then  -- s1991: the year list is the fee list; it closes the fee field only$n$;
begin
  if md5(pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure)) <> '99c39c40bfb9915abb05b94a16546300' then
    raise exception 's1991: security.gap_decide_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1991: anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

-- 2. the intake decisions that rested on the fee list: re-decided by the controller; the earlier decision kept
update pipeline.gap_controller_state s
   set inputs = coalesce(s.inputs, '{}'::jsonb) || jsonb_build_object('s1991_prior', jsonb_build_object('action', s.action, 'class', s.outcome_class, 'reason', s.reason,
                                                                                                     'decided_at', s.decided_at, 'fingerprint', s.fingerprint)),
       fingerprint = 'retry'
 where s.attribute in (select f.attribute from pipeline.closure_fields f where f.field <> 'fees' and f.year_list)
   and s.resolved_at is null and s.outcome_class = 'not_published_for_year' and s.reason like 'Not in the university''s own %';

do $rb$
begin
  if pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure) !~ 'f\.year_list and f\.field = ''fees'' and v_in_list is false' then
    raise exception 's1991 read-back';
  end if;
end $rb$;
