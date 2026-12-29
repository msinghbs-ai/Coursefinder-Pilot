-- CF-247 s2286 IntakeGate-ClosedCourseHold (approved by COORD-S1, releases 467 §4 (b), 471 §1 and 473 §4; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, course, phrase or date.
--   The start writer's gate read the words that exclude international students but not the words with which a university closes a course (rule key all.audience_patterns, entries not_offered),
--   so a start could be written on a page that says the course is not offered. The gate now asks the same question the entry rank asks, security.page_audience_outcome_v1, of the row's own copy:
--   not offered, or a copy that cannot be checked, holds the row. The course's bound page is asked too and holds the row when it says the course is not offered.
--   The gate also asks for the newest page reading (fields_v1) of the row's copy. Until now it took the newest reading of any kind, so a later description or text reading, which never says
--   whether the page is the international view, hid the page reading that proves it. No check is lowered: a row still needs a page reading that proves the view.
--   A university with no such phrase is not affected by the first part. No start already written is changed.
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule value. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.intake_fill_gate_v2 as s2284 leaves it (three places edited in place; every other line is that definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2286-intake-gate-closed-course-contract.spec.mjs; rolled-back database test supabase/tests/s2286_intake_gate_closed_course.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) is distinct from '7423d5ead09f99c58678203387da2d12' then
    raise exception 's2286 pre-flight: security.intake_fill_gate_v2 is not the definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure); a text; b text;
begin
  a := $a$        v_card jsonb;  -- CF-247 s2284
$a$;
  b := $b$        v_card jsonb;  -- CF-247 s2284
        v_aud jsonb;  -- CF-247 s2286
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2286: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
$a$;
  b := $b$   where r.evidence_id = i.evidence_id and r.route = 'fields_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;  -- CF-247 s2286 (release 473 §4): the newest page reading; a later description or text reading never stands in for it
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2286: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  -- 3c. target year (s2100): the year being dated is one the page prints;$a$;
  b := $b$  -- CF-247 s2286 (release 467 §4 (b), 471 §1): a course its university says is closed takes no start. The row's own copy is asked as the entry rank asks it (security.page_audience_outcome_v1:
  -- the university's own not_offered phrases, rule key all.audience_patterns; no phrase: nothing changes); a copy that cannot be checked holds too. The course's bound page holds when it says so
  v_aud := security.page_audience_outcome_v1(i.provider_id, i.evidence_id);
  if v_aud is null then
    select security.page_audience_outcome_v1(i.provider_id, g.evidence_id) into v_aud from pipeline.coverage_course_pages g where g.course_id = i.course_id and g.evidence_id is not null and g.evidence_id <> i.evidence_id;
    if v_aud->>'outcome' is distinct from 'not_offered' then v_aud := null; end if;
  end if;
  if v_aud is not null then return jsonb_build_object('hold', 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread'))); end if;
  -- 3c. target year (s2100): the year being dated is one the page prints;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2286: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) is distinct from '18f8d8c158848a951d7bb4f387171153' then
    raise exception 's2286 read-back: security.intake_fill_gate_v2 is not the definition of this change'; end if;
end $post$;
