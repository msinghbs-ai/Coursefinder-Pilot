-- CF-247 s1450 (30 Nov 2026, S2-Intakes; PC-20261130-1235-ALL-LANES, band s1450-s1459 / 20261202070000; claim admin #1293 comment 7266534510).
-- Defect (verified live, 30 Nov 2026 13:20 AEDT): the intake planner wrote calendar dates that are not application closes into
-- catalogue.course_intakes.application_deadline. security.calendar_dated_periods_v2 passed every "deadline" row the calendar reader gave, and
-- security.intake_dates_plan_v3 filtered them only by applies_to and the date window. 36 active rows (32 courses, 2 providers, none published, none
-- locked) held such a value, each still the value the planner set:
--   * UniSC 42ea5eb7, 26 rows (July, 30 August and November 2027 starts): "On-time course enrolment closes | Sunday 25 April 2027 | For continuing
--     students only" (calendar proposal f5681c7c);
--   * SCU f30cd2cd, 10 rows (8 March 2027 starts): "Enrolment opens | 9 November 2026" (an opening date).
-- The approved calendars hold many more rows of the same kind (census, last day to add units, last day to enrol, fee due dates, graduation).
-- Change (live on deploy):
--   1. security.intake_deadline_is_application_v1(quote): a calendar date is an application deadline only when its own quote names applications and
--      their close (close, deadline, due, last day or date, by), is not limited to continuing or current students, and is not about something other
--      than applying for admission (exam or alternative arrangements, exchange or study abroad, transfer, credit or RPL, graduation, scholarship,
--      accommodation, late enrolment, research degrees, early-bird processing charges, a named single course).
--   2. security.calendar_dated_periods_v2 keeps a deadline row only when (1) holds; start and rolling rows are unchanged. Its six readers
--      (intake_dates_plan_v3, calendar_qualify_check_v1, intake_failure_class_v1, intake_nearest_start_shadow_v1, process_results_intake_dates_v1,
--      svc_calendar_refresh_v1) see no other change.
--   3. security.intake_deadline_withdraw_v1(intake, reason, actor): takes back only a deadline the planner admitted, while the catalogue still holds
--      it. Start date, year and every other field stay; no manual lock is set; the event is rule deadline-withdrawal, outcome deadline_withdrawn (not
--      'withdrawn', so the start-date re-admission guards of the planner and intake_date_withdraw_v1 are unaffected); the course document is refreshed.
--   4. The 36 rows are corrected once with (3) in this migration; it aborts unless exactly 36 are corrected, and records an admin control event.
-- Replaces: security.calendar_dated_periods_v2 (application deadlines only)
-- Retires: nothing
-- Consumer API: no frozen object changes (course documents refresh through the existing writer). G1: no job. G2: no operational value; the
-- word lists are the rule, not a size, time or limit. Manual locks, Rule B settings and D11 (job 378) are not touched.

do $g$ begin
  if md5(pg_get_functiondef('security.calendar_dated_periods_v2(uuid)'::regprocedure)) <> '3a811a4a2e5f710ce6194bee2b3a5fa2' then
    raise exception 'CF-247 s1450: security.calendar_dated_periods_v2 is not the expected live definition';
  end if;
  if to_regprocedure('security.intake_deadline_is_application_v1(text)') is not null
     or to_regprocedure('security.intake_deadline_withdraw_v1(uuid,text,text)') is not null then
    raise exception 'CF-247 s1450: a function to create already exists';
  end if;
end $g$;

create function security.intake_deadline_is_application_v1(p_quote text)
 returns boolean
 language sql
 immutable
 set search_path to ''
as $function$
  select coalesce(p_quote, '') ~* '\mapplica(tion|tions|nt|nts)\M|\mapply(ing)?\M'
     and coalesce(p_quote, '') ~* '\m(clos(e|es|ed|ing)|deadlines?|due|last (day|date)|by)\M'
     -- s1450: a date for continuing or current students is not an admission deadline
     and coalesce(p_quote, '') !~* '\m(continuing|current|returning|existing|re-?enrolling|enrolled) (students?|applicants?)\M'
     -- s1450: applying for something other than admission
     and coalesce(p_quote, '') !~* '\m(alternative|external|special|exams?|examinations?|deferr?al|deferred|leave|credit|rpl|recognition of prior learning|transfers?|exchange|study abroad|scholarships?|accommodation|residence|residential|graduation|graduate attendance|conferral|re-?admission|readmission|course change|withdraw(al)?|refund|extension|consideration|arrangements?|placement|cross-?institutional|non-?award|honours|hdr|research|thesis|phd|doctoral|late enrolment|early bird|processing charge|quota)\M'
     -- s1450: a deadline printed for one named course is not the calendar's deadline for every course
     and coalesce(p_quote, '') !~ '\((Master|Bachelor|Graduate|Diploma|Doctor|Certificate)[^)]*\)'
$function$;
comment on function security.intake_deadline_is_application_v1(text) is
  'CF-247 s1450: true only when a calendar date''s own quote names an application close for admission (not enrolment, census, fees, continuing students, exchange, graduation or other applications); used by security.calendar_dated_periods_v2.';
revoke all on function security.intake_deadline_is_application_v1(text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION security.calendar_dated_periods_v2(p_provider uuid)
 RETURNS TABLE(proposal_id uuid, period text, kind text, year integer, month integer, day integer, on_date date, rolling_text text, quote text, applies_to text, meaning text, url text, evidence_id uuid, year_ok boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select d.proposal_id, security.calendar_period_canonical_v1(d.period), d.kind, d.year, d.month, d.day, d.on_date, d.rolling_text, d.quote, d.applies_to, d.meaning, s.url, s.evidence_id,
         -- the year is printed in the quote, or in the heading the reader quoted for it (year_quote, on the page)
         d.year is not null and (d.quote ~ ('\m' || d.year || '\M') or coalesce(d.year_quote, '') ~ ('\m' || d.year || '\M'))
    from security.calendar_sources_v1(p_provider) s, lateral security.calendar_proposal_dates_v1(s.proposal_id) d
   where s.used
     -- s1450: a deadline row is an application close only when its own quote says so
     and (d.kind is distinct from 'deadline' or security.intake_deadline_is_application_v1(d.quote))
$function$;

create function security.intake_deadline_withdraw_v1(p_intake uuid, p_reason text, p_actor text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare d pipeline.course_intake_dates%rowtype; i catalogue.course_intakes%rowtype; v_adm_before jsonb; v_adm_after jsonb; v_before jsonb; v_after jsonb;
begin
  if coalesce(btrim(p_reason), '') = '' or length(btrim(p_reason)) < 8 then raise exception 'give the reason for the withdrawal' using errcode = '22023'; end if;  -- fixed: a reason of a few words, as the other admin writes
  select * into d from pipeline.course_intake_dates where intake_id = p_intake for update;
  -- the deadline as the planner admitted it (latest filled event that set a deadline; no later deadline withdrawal or full withdrawal undid it)
  select e.before_value, e.after_value into v_adm_before, v_adm_after from pipeline.course_intake_date_events e
   where e.intake_id = p_intake and e.outcome = 'filled' and e.after_value->>'application_deadline' is not null
     and not exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = p_intake and w.outcome in ('withdrawn', 'deadline_withdrawn') and w.id > e.id)
   order by e.id desc limit 1;
  if d.intake_id is null or v_adm_after is null or v_adm_before->>'application_deadline' is not null then
    return jsonb_build_object('intake_id', p_intake, 'withdrawn', false, 'why', 'no application deadline admitted by the intake-dates process for this intake');
  end if;
  if exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = d.course_id and k.field in ('intakes', 'intake')) then
    return jsonb_build_object('intake_id', p_intake, 'withdrawn', false, 'why', 'the intakes are locked by hand');
  end if;
  select * into i from catalogue.course_intakes where id = p_intake for update;
  if i.application_deadline is distinct from (v_adm_after->>'application_deadline')::date then
    return jsonb_build_object('intake_id', p_intake, 'withdrawn', false, 'why', 'the catalogue no longer holds the deadline this process admitted');
  end if;
  v_before := jsonb_build_object('year', i.intake_year, 'start_date', i.start_date, 'application_deadline', i.application_deadline);
  v_after := jsonb_build_object('year', i.intake_year, 'start_date', i.start_date, 'application_deadline', null);
  update catalogue.course_intakes set application_deadline = null where id = p_intake;
  update pipeline.course_intake_dates set deadline_kind = 'not_stated', deadline_text = null, deadline_quote = null, after_value = v_after, applied_at = now(),
         publication_state = null, publication_checked_at = null, publication_attempts = 0
   where intake_id = p_intake;
  insert into pipeline.course_intake_date_events(intake_id, course_id, provider_id, run_at, rule, outcome, reason, next_action, calendar_set, proposal_id, periods, start_precision,
                                                 deadline_kind, before_value, after_value, page_quote, start_quote, deadline_quote, calendar_url, calendar_evidence_id, bounded)
  values (p_intake, d.course_id, d.provider_id, now(), 'deadline-withdrawal', 'deadline_withdrawn',
          left('deadline withdrawn: ' || btrim(p_reason) || ' (by ' || coalesce(p_actor, 'unknown') || ')', 500), d.next_action, d.calendar_set, d.proposal_id, d.periods,
          d.start_precision, 'not_stated', v_before, v_after, d.page_quote, d.start_quote, d.deadline_quote, d.calendar_url, d.calendar_evidence_id, false);
  perform search.refresh_course_enrichment_scoped_v1(array[d.course_id], true);
  return jsonb_build_object('intake_id', p_intake, 'course_id', d.course_id, 'withdrawn', true, 'before', v_before, 'after', v_after);
end $function$;
comment on function security.intake_deadline_withdraw_v1(uuid, text, text) is
  'CF-247 s1450: takes back only an application deadline the intake-dates process admitted, while the catalogue still holds it; start, year and locks are untouched; event rule deadline-withdrawal, outcome deadline_withdrawn.';
revoke all on function security.intake_deadline_withdraw_v1(uuid, text, text) from public, anon, authenticated;

-- s1450: the 36 deadlines admitted from quotes that are not application closes, corrected once
do $c$
declare v_n int := 0; v_ids uuid[]; v_locks bigint := (select count(*) from pipeline.manual_locks); r jsonb; x uuid;
begin
  select array_agg(i.id order by i.id) into v_ids
    from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id
   where i.status = 'active' and i.application_deadline is not null and d.deadline_quote is not null
     and not security.intake_deadline_is_application_v1(d.deadline_quote);
  if coalesce(cardinality(v_ids), 0) <> 36 then
    raise exception 'CF-247 s1450: expected 36 deadlines to correct, found %', coalesce(cardinality(v_ids), 0);
  end if;
  foreach x in array v_ids loop
    r := security.intake_deadline_withdraw_v1(x, 'the calendar date is not an application close (enrolment close for continuing students, or enrolment opening); s1450', 's1450 migration');
    if (r->>'withdrawn')::boolean then v_n := v_n + 1; end if;
  end loop;
  if v_n <> 36 then raise exception 'CF-247 s1450: corrected % of 36 deadlines', v_n; end if;
  if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'CF-247 s1450: manual locks changed'; end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('intakes', 'intake_deadline_withdraw', 'catalogue.course_intakes.application_deadline',
          jsonb_build_object('withdrawn', v_n, 'ids_md5', md5(array_to_string(v_ids, ',')), 'providers', jsonb_build_array('42ea5eb7-d243-4e4d-a780-22858a090377', 'f30cd2cd-01fc-458e-a061-b7aa5faa8a00'),
                             'reason', 'calendar dates that are not application closes', 'change', 's1450', 'claim', 'admin #1293 comment 7266534510'), null);
end $c$;
