-- CF-247 s2235 Intake-PastPrintedCalendarStart (approved by name by COORD-S1 under item 2 of the Platform Admin's delegation list, release 396 §1;
-- sized in S1-Build's 393 §5 SIZE line). General engine change: two functions, no setting, no screen, no frozen API (G3 untouched), no deletion, no
-- cron change. Exactly the two changes approved, each an in-place patch of the live body (each anchor found exactly once, else nothing changes):
--   (1) security.intake_page_date_v1: when the page's printed date D for the intake's month is past, it no longer returns at once: D goes on to the
--       section label and the existing calendar corroboration (P1: an approved main calendar start on that day, year proved, not a pathway or
--       foundation period, not an excluded calendar). When D is exactly the start of one period P and is printed with a section label, it returns
--       admit false with next_of_period P, the printed date, the quote and the calendar row. Otherwise it returns the same skip as before ("which is
--       past"); a past D never reaches the rejected-value or withdrawn-value checks, which concern the date that would be written.
--   (2) security.intake_dates_plan_v3, page-date branch: one elsif sends that answer through the existing named-period route with P (P's next start in
--       this month on or after today, the horizon, Rule B, the course-specific gate, the page's own-date check and the deadline, all unchanged). Rule
--       'page-date-past-calendar-start'; the plan reason (and so each receipt in pipeline.course_intake_dates and its events) names D, P, the calendar
--       row and P's next start (396 §1 (a)).
-- Rows already skipped "which is past" are planned again when their revisit time comes, as every skipped row is; nothing is reset here.
-- Live definitions replaced (read 29 Dec 2026 10:1x AEDT, live head 20261217229660; the migration stops if either differs):
--     security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)   prosrc md5 de956842ab53e842c7b4baaf578ff0f0 -> 8f688eb3ecc8270ebdabd834ce42c9f0
--     security.intake_dates_plan_v3(uuid[],integer)                                                  prosrc md5 ebfbf7bf8e7c6a91aba91f04eab09559 -> d9b04ee820c1c05d579db93325e388aa
-- Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Replaces: security.intake_page_date_v1 and security.intake_dates_plan_v3 bodies, in place (the past printed date that is a calendar start; same signatures)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2235-intake-past-printed-calendar-start-contract.spec.mjs; rolled-back database test supabase/tests/s2235_intake_past_printed_calendar_start.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)'::regprocedure) <> 'de956842ab53e842c7b4baaf578ff0f0' then
    raise exception 's2235 pre-flight: security.intake_page_date_v1 differs from the definition read'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) <> 'ebfbf7bf8e7c6a91aba91f04eab09559' then
    raise exception 's2235 pre-flight: security.intake_dates_plan_v3 differs from the definition read'; end if;
  perform set_config('s2235.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2235.cron', (select count(*)::text from cron.job where active), true);
  perform set_config('s2235.acl', (select string_agg(coalesce(p.proacl::text, ''), '|' order by p.oid) from pg_proc p
                                    where p.oid in ('security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)'::regprocedure, 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure)), true);
end $pre$;

-- (1) the page date reader
do $p1$
declare
  v text := pg_get_functiondef('security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)'::regprocedure);
  pa1 text := $a1$  v_p record; v_route text;$a1$;
  pr1 text := $r1$  v_past boolean := false; v_p record; v_route text;  -- CF-247 s2235: v_past$r1$;
  pa2 text := $a2$    if d < p_today then return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', which is past (page date not admitted)'); end if;
    return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', more than ' || p_ahead || ' months away (page date not admitted)');
$a2$;
  pr2 text := $r2$    -- CF-247 s2235 Intake-PastPrintedCalendarStart (release 396 §1): a past printed date goes on to the section label and the calendar corroboration below
    if d < p_today then v_past := true;
    else return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', more than ' || p_ahead || ' months away (page date not admitted)'); end if;
$r2$;
  pa3 text := $a3$  d := v_fut[1]; v_y := extract(year from d)::int;$a3$;
  pr3 text := $r3$  if not v_past then d := v_fut[1]; end if; v_y := extract(year from d)::int;$r3$;
  pa4 text := $a4$  if exists (select 1 from pipeline.intake_date_rejections j where j.provider_id = p_provider and j.start_date = d) then$a4$;
  pr4 text := $r4$  if not v_past and exists (select 1 from pipeline.intake_date_rejections j where j.provider_id = p_provider and j.start_date = d) then$r4$;
  pa5 text := $a5$  if exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = p_intake and w.outcome = 'withdrawn'$a5$;
  pr5 text := $r5$  if not v_past and exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = p_intake and w.outcome = 'withdrawn'$r5$;
  pa6 text := $a6$  -- 3 the quote carries its section label before the date
$a6$;
  pr6 text := $r6$  -- 3 the quote carries its section label before the date
  if v_past and v_quote is null then
    return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', which is past (page date not admitted)');
  end if;
$r6$;
  pa7 text := $a7$  if v_p.proposal_id is not null then v_route := 'P1';$a7$;
  pr7 text := $r7$  -- CF-247 s2235 (release 396 §1): a past date that is exactly the approved calendar start of one period P names P; the planner takes P's next start
  if v_past then
    if v_p.proposal_id is not null and cardinality(v_p.periods) = 1 then
      return jsonb_build_object('admit', false, 'next_of_period', v_p.periods[1], 'printed', d, 'quote', left(v_quote, 600), 'proposal_id', v_p.proposal_id,
                                'calendar_url', v_p.url, 'calendar_evidence_id', v_p.evidence_id);
    end if;
    return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', which is past (page date not admitted)');
  end if;
  if v_p.proposal_id is not null then v_route := 'P1';$r7$;
begin
  if (length(v) - length(replace(v, pa1, ''))) / length(pa1) <> 1
     or (length(v) - length(replace(v, pa2, ''))) / length(pa2) <> 1
     or (length(v) - length(replace(v, pa3, ''))) / length(pa3) <> 1
     or (length(v) - length(replace(v, pa4, ''))) / length(pa4) <> 1
     or (length(v) - length(replace(v, pa5, ''))) / length(pa5) <> 1
     or (length(v) - length(replace(v, pa6, ''))) / length(pa6) <> 1
     or (length(v) - length(replace(v, pa7, ''))) / length(pa7) <> 1 then
    raise exception 's2235: an anchor is not found exactly once in security.intake_page_date_v1'; end if;
  execute replace(replace(replace(replace(replace(replace(replace(v, pa1, pr1), pa2, pr2), pa3, pr3), pa4, pr4), pa5, pr5), pa6, pr6), pa7, pr7);
end $p1$;

-- (2) the planner
do $p2$
declare
  v text := pg_get_functiondef('security.intake_dates_plan_v3(uuid[],integer)'::regprocedure);
  qa1 text := $a1$  v_pd jsonb;
$a1$;
  qr1 text := $r1$  v_pd jsonb;
  v_pp text;  -- CF-247 s2235: the proof of a past printed calendar start, named on the plan reason
$r1$;
  qa2 text := $a2$    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' then
$a2$;
  qr2 text := $r2$    v_pp := null;
    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' then
$r2$;
  qa3 text := $a3$      elsif v_pd->>'skip' is not null and not v_unique then$a3$;
  qr3 text := $r3$      elsif v_pd->>'next_of_period' is not null then
        -- CF-247 s2235 Intake-PastPrintedCalendarStart (release 396 §1): the page prints a past date that is exactly the approved calendar start of
        -- period P; the row goes on through the named-period route below with P (horizon, Rule B, course gate and deadline unchanged)
        v_named := array[v_pd->>'next_of_period']; rule := 'page-date-past-calendar-start';
        v_pp := 'the course page prints ' || (v_pd->>'printed') || ', the approved calendar start of ' || (v_pd->>'next_of_period')
                || ' (calendar row ' || coalesce(v_pd->>'proposal_id', 'none') || ', ' || coalesce(v_pd->>'calendar_url', 'no address') || ')';
      elsif v_pd->>'skip' is not null and not v_unique then$r3$;
  qa4 text := $a4$    new_year := case when r.intake_year is null then v_year end;
    new_start := case when r.start_date is null then v_start end;
$a4$;
  qr4 text := $r4$    -- CF-247 s2235 (release 396 §1 (a)): the plan reason names the printed date, its period, the calendar row and the period's next start
    if v_pp is not null then reason := concat_ws('; ', v_pp || '; its next start ' || coalesce(v_start::text, v_year::text || ' (year only)'), reason); end if;
    new_year := case when r.intake_year is null then v_year end;
    new_start := case when r.start_date is null then v_start end;
$r4$;
begin
  if (length(v) - length(replace(v, qa1, ''))) / length(qa1) <> 1
     or (length(v) - length(replace(v, qa2, ''))) / length(qa2) <> 1
     or (length(v) - length(replace(v, qa3, ''))) / length(qa3) <> 1
     or (length(v) - length(replace(v, qa4, ''))) / length(qa4) <> 1 then
    raise exception 's2235: an anchor is not found exactly once in security.intake_dates_plan_v3'; end if;
  execute replace(replace(replace(replace(v, qa1, qr1), qa2, qr2), qa3, qr3), qa4, qr4);
end $p2$;

do $rb$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)'::regprocedure) <> '8f688eb3ecc8270ebdabd834ce42c9f0' then
    raise exception 's2235 read-back: security.intake_page_date_v1 is not the patched definition'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) <> 'd9b04ee820c1c05d579db93325e388aa' then
    raise exception 's2235 read-back: security.intake_dates_plan_v3 is not the patched definition'; end if;
  -- the grants are as they were (create or replace keeps them)
  if (select string_agg(coalesce(p.proacl::text, ''), '|' order by p.oid) from pg_proc p where p.oid in ('security.intake_page_date_v1(uuid,uuid,uuid,uuid,text,integer,integer,jsonb,date,integer)'::regprocedure, 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure))
     is distinct from current_setting('s2235.acl', true) then
    raise exception 's2235 read-back: the grants moved'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2235.validator_md5', true) then raise exception 's2235 read-back: the validator moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2235.cron', true) then raise exception 's2235 read-back: the active jobs moved'; end if;
end $rb$;
