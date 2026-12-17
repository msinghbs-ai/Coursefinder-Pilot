-- CF-247 s1986: the fee both-refuse equality (s1982) needs a course on both sides; two refusals that name no course stay unequal.
-- Authority: the s1982 approval (Platform Admin 17 Dec 2026 12:32 standing approval, COORD-S1 #3410 option 2, "same course") and its acceptance
--   HOLD (SS-Programme-Control, Admin #3413 review of Pilot #2288: "The new both-refuse condition allows NULL / NULL course IDs"); Platform Admin P0 18:01 item 2.
-- The fault: security.d74_proof_compare_v1 (fees) counted two refusals as equal when "a.course_id is not distinct from b.course_id", which is
--   also true when neither proof names a course, so two refusals of unidentified rows passed the gate whatever their reasons.
-- Change (security.d74_proof_compare_v1, fees branch, two guarded text edits): the both-refuse rule and its equal_rule label need
--   a.course_id is not null and a.course_id = b.course_id (fail closed). The same_outcome rule (same reason, course, amount, quote and period) is
--   unchanged. English, intakes and deadlines are unchanged.
-- Exposure (read-only, 17 Dec 18:10): 125 fees rows carry equal_rule both_refuse; every one names the same, non-null course on both sides. No row is
--   re-marked.
-- Replaces: security.d74_proof_compare_v1(uuid, uuid, text, integer) (live md5 8976718bb3df5a7f46ed89206b631e63; two guarded text edits)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$               and a.course_id is not distinct from b.course_id),$o$;
        a_new constant text := $n$               and a.course_id is not null and a.course_id = b.course_id),  -- s1986: a named course on both sides$n$;
        b_old constant text := $o$                     and a.course_id is not distinct from b.course_id then 'both_refuse' end$o$;
        b_new constant text := $n$                     and a.course_id is not null and a.course_id = b.course_id then 'both_refuse' end$n$;
begin
  if md5(pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure)) <> '8976718bb3df5a7f46ed89206b631e63' then
    raise exception 's1986: security.d74_proof_compare_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
    raise exception 's1986: anchor not found once';
  end if;
  execute replace(replace(d, a_old, a_new), b_old, b_new);
end $e$;
do $rb$
declare d text := pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure);
begin
  if (length(d) - length(replace(d, 'a.course_id is not null and a.course_id = b.course_id', ''))) / length('a.course_id is not null and a.course_id = b.course_id') <> 2 then
    raise exception 's1986 read-back';
  end if;
end $rb$;
