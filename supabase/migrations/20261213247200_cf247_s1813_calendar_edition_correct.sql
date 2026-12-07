-- CF-247 s1813 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 11; Platform Admin "Yes to all", 8 Dec 2026 09:24): USC's approved 2027
--   calendar (decision f5681c7c, https://www.unisc.edu.au/study/calendars-timetables-and-key-dates/2027-academic-calendar) is filed as
--   edition 2028: eight of its nine dated starts are in 2027 and one is 4 January 2028. Rule B reads a calendar only for its edition year,
--   so USC's 2027 starts are not used (live: RULE_B_APPROVED_CALENDAR_REQUIRED for USC Session 1 2027).
--   security.calendar_edition_correct_v1(p_proposal, p_edition, p_reason, p_actor) corrects a decision's edition year, logged:
--   - service role or the database owner only;
--   - the decision is live (not withdrawn);
--   - the new edition is the year of a strict majority of the decision's dated starts, or it puts back the edition an earlier correction of
--     the same decision recorded as its before value (the reverse);
--   - it logs calendar_edition_correct in pipeline.admin_control_events with the before and after editions, the start years and the reverse.
--   This migration applies it to the USC decision. The cause (the machine route files a calendar under the latest year it prints) is
--   reported to COORD; it is not changed here.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: no value. G3: no consumer object. Nothing dropped or deleted. No spend.

create or replace function security.calendar_edition_correct_v1(p_proposal uuid, p_edition integer, p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  d pipeline.calendar_qualify_decisions%rowtype;
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_n integer; v_in integer; v_years jsonb; v_reverse boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the correction' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who corrects' using errcode = '22023'; end if;
  select * into d from pipeline.calendar_qualify_decisions where proposal_id = p_proposal for update;
  if d.proposal_id is null then raise exception 'INVALID_INPUT: no such calendar decision' using errcode = '22023'; end if;
  if d.withdrawn_at is not null or d.verdict = 'withdrawn' then raise exception 'INVALID_INPUT: the decision is withdrawn' using errcode = '22023'; end if;
  if p_edition is null or p_edition is not distinct from d.edition_year then raise exception 'INVALID_INPUT: the decision is already edition %', d.edition_year using errcode = '22023'; end if;
  select count(*), count(*) filter (where extract(year from (x->>'date')::date)::int = p_edition) into v_n, v_in
    from jsonb_array_elements(case when jsonb_typeof(d.quotes) = 'array' then d.quotes else '[]'::jsonb end) x
   where pg_input_is_valid(x->>'date', 'date');
  select coalesce(jsonb_object_agg(t.y, t.n), '{}'::jsonb) into v_years
    from (select extract(year from (x->>'date')::date)::int::text y, count(*) n
            from jsonb_array_elements(case when jsonb_typeof(d.quotes) = 'array' then d.quotes else '[]'::jsonb end) x
           where pg_input_is_valid(x->>'date', 'date') group by 1) t;
  v_reverse := exists (select 1 from pipeline.admin_control_events e
                        where e.action = 'calendar_edition_correct' and e.detail->>'proposal_id' = p_proposal::text
                          and e.detail->>'before' = p_edition::text and e.detail->>'after' = d.edition_year::text);
  if not v_reverse and (v_n = 0 or v_in * 2 <= v_n) then
    raise exception 'INVALID_INPUT: % of the decision''s % dated starts are in %; an edition must hold most of them (%)', v_in, v_n, p_edition, v_years using errcode = '22023';
  end if;
  update pipeline.calendar_qualify_decisions set edition_year = p_edition where proposal_id = p_proposal;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('policies', 'calendar_edition_correct', 'intake_calendar: ' || coalesce(d.source_url, p_proposal::text),
          jsonb_build_object('decision', 'COORD-20261208-427 item 11: calendar edition year corrected', 'proposal_id', p_proposal, 'provider_id', d.provider_id,
                             'before', d.edition_year, 'after', p_edition, 'start_years', v_years, 'reverse_of_earlier_correction', v_reverse,
                             'reason', v_reason, 'actor', v_actor,
                             'reverse', format('select security.calendar_edition_correct_v1(%L::uuid, %s, <reason>, <actor>)', p_proposal, d.edition_year)), null);
  return jsonb_build_object('ok', true, 'proposal_id', p_proposal, 'before', d.edition_year, 'after', p_edition, 'start_years', v_years, 'reverse', v_reverse);
end $function$;
comment on function security.calendar_edition_correct_v1(uuid, integer, text, text) is
  'CF-247 s1813 (COORD-20261208-427 item 11): corrects a calendar decision''s edition year to the year most of its dated starts are in (or back to an earlier correction''s before value), logged with the reverse.';
revoke all on function security.calendar_edition_correct_v1(uuid, integer, text, text) from public, anon, authenticated;
grant execute on function security.calendar_edition_correct_v1(uuid, integer, text, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.calendar_edition_correct_v1', 'Layer 2', 'Intake dates', 'Service data fix: a calendar decision''s edition year, proved by its dated starts and logged with the reverse', 'active', 's1813', 'COORD-20261208-427 item 11')
on conflict do nothing;

-- the USC data fix (item 11), then a read back through Rule B
do $fix$
declare r jsonb; b jsonb;
begin
  if exists (select 1 from pipeline.calendar_qualify_decisions where proposal_id = 'f5681c7c-a41b-4033-b0f1-23d692c2e49e' and edition_year = 2028 and withdrawn_at is null) then
    r := security.calendar_edition_correct_v1('f5681c7c-a41b-4033-b0f1-23d692c2e49e', 2027,
           'USC approved 2027 academic calendar filed as edition 2028: 8 of its 9 dated starts are in 2027 (COORD-20261208-427 item 11)', 'S2-Dev-B s1813');
    b := security.d74_rule_b_v1('42ea5eb7-d243-4e4d-a780-22858a090377', 2027, 'period', 'session 1', 'Session 1 2027', '2027-03-08');
    if b->>'reason' is not null then raise exception 'post-check: USC Session 1 2027 is not read by Rule B after the correction: %', b; end if;
  end if;
end $fix$;
