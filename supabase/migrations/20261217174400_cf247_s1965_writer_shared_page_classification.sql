-- CF-247 s1965: Engine-WriterSharedPageIdentityAndClassification, part 1 (Platform Admin by name, 16 Dec 2026 06:16, relayed by SS-Programme-Control:
-- "Approve implementation and review-only PR"; COORD-S1 06:21 reservation, single editor S1-Build, provisional number 20261217171500).
-- The fault (S1-Build #2958): when a key gets no writer decision, security.admit_no_decision_settle_v1 records what the writer's current row
-- says about it. A row whose proof names no course (OFFICIAL_COURSE_BINDING_MISSING, DOMESTIC_VIEW_SELECTED, or no reason) was labelled
-- other_course, because the test "the row's course is not the key's course" also matched a missing course. 155 of the 511 keys held on
-- 15-16 Dec had no course at all, not another course. Now a row with no course is labelled binding_missing, or domestic_view when the proof
-- chose the domestic view; other_course means a row proved for a different, named course.
-- This changes the label only. The state and reason a key settles to are unchanged (held, NO_WRITER_DECISION): no key is offered, admitted
-- or written by this change. Binding and view work stays with S2-Link and S2-Calendar.
-- No catalogue value in this migration.
-- Replaces: security.admit_no_decision_settle_v1 (guarded text edit)
-- Retires: nothing

do $guard$
begin
  if md5(pg_get_functiondef('security.admit_no_decision_settle_v1(bigint,uuid,uuid,text,integer,jsonb,timestamp with time zone)'::regprocedure))
     <> 'ec80adda52deef8ec3d8f4d1fd85b925' then
    raise exception 's1965: security.admit_no_decision_settle_v1 is not the reviewed body';
  end if;
end $guard$;

create function pg_temp.edit(p_sig text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_sig::regprocedure); n int;
begin
  n := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
  if n <> 1 then raise exception '% : anchor found % times: %', p_sig, n, left(p_old, 90); end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.edit('security.admit_no_decision_settle_v1(bigint,uuid,uuid,text,integer,jsonb,timestamp with time zone)',
$a$                when i.course_id is not null and cur.c is distinct from i.course_id then 'other_course'$a$,
$b$                -- s1965: a row whose proof names no course is not another course's row
                when cur.c is null then case when cur.r = 'DOMESTIC_VIEW_SELECTED' then 'domestic_view' else 'binding_missing' end
                when i.course_id is not null and cur.c is distinct from i.course_id then 'other_course'$b$);

-- read-back
do $readback$
declare d text := pg_get_functiondef('security.admit_no_decision_settle_v1(bigint,uuid,uuid,text,integer,jsonb,timestamp with time zone)'::regprocedure);
begin
  if strpos(d, $x$when cur.c is null then case when cur.r = 'DOMESTIC_VIEW_SELECTED' then 'domestic_view' else 'binding_missing' end$x$) = 0
     or strpos(d, $x$when cur.c is null then$x$) > strpos(d, $x$then 'other_course'$x$) then
    raise exception 's1965 read-back: the no-course label is missing or comes after other_course';
  end if;
end $readback$;
