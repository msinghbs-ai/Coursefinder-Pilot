-- CF-247 s1810 (S2-Dev-B, 8 Dec 2026; COORD-20261208-431, Platform Admin approval of the 2027 CQU and CSU calendars, 09:5x this day): a route
--   to record a Platform Admin calendar approval where Rule B reads it.
--   Gap: security.d74_rule_b_v1 reads only pipeline.calendar_qualify_decisions (verdict approved, edition year, dated quotes);
--   public.admin_provider_calendar_set writes a month-level proposal only, and the machine route holds every CQU and CSU reading.
--   security.calendar_decision_record_v1(p_provider, p_edition, p_url, p_quotes jsonb [{period, date, quote}], p_reason, p_approved_by):
--   - service role or the database owner only (a COORD direct session), as security.provider_extra_domain_service_v1;
--   - the address must be one of the provider's own intake-calendar sources (pipeline.provider_fact_sources);
--   - the stored evidence is the latest capture of that address that has a page_text_v1 reading (pipeline.reader_job_item_results);
--   - every quote must be printed on that page text (security.gdam_printed_v1); its period must be printed in the quote; its date must be a
--     full date of the edition year whose day and month are printed in the quote (the first day and month after the period, else the last
--     before it), with the year printed in the quote or in a heading of the page. No day is ever inferred from a month;
--   - a period whose date differs from another live calendar Rule B reads for the same edition is refused, so Rule B is never made ambiguous;
--   - it writes an approved provider_policy_proposals row (parser platform-admin-recorded-v1) and its approved calendar_qualify_decisions
--     row (rule platform_admin_recorded), and logs both in pipeline.admin_control_events with the reverse:
--     security.calendar_qualify_withdraw_v1(proposal_id, reason, actor).
--   The legacy intake writers that read the latest approved calendar (intake-dates-apply, provider-calendar-defaults) are off; D74 reads
--   the decision through Rule B.
-- Replaces: nothing.
-- Retires: nothing.
-- One service function and its component register row. No table, job, setting or screen. Nothing dropped or deleted. Consumer APIs
-- untouched (G3).

create or replace function security.calendar_decision_record_v1(p_provider uuid, p_edition integer, p_url text, p_quotes jsonb,
                                                                 p_reason text, p_approved_by text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_rule constant text := 'platform_admin_recorded';        -- fixed: the name of the rule recorded with the decision
  v_parser constant text := 'platform-admin-recorded-v1';   -- fixed: the name of the route recorded with the reading
  v_dm constant text := '\m(\d{1,2})(?:st|nd|rd|th)?\s+(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\M|\m(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?\M';  -- fixed: a printed day and month name
  v_key text := lower(regexp_replace(regexp_replace(regexp_replace(btrim(coalesce(p_url, '')), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', ''));
  v_reason text := btrim(coalesce(p_reason, ''));
  v_by text := btrim(coalesce(p_approved_by, ''));
  fs pipeline.provider_fact_sources%rowtype;
  ev record;
  v_text text;
  q jsonb;
  v_period text; v_quote text; v_nq text; v_date date; v_ppos int; v_n int; v_hit text; v_best text; v_pick text[]; v_mon int; v_day int;
  v_year_basis text; v_heading text;
  v_seen text[] := '{}';
  v_quotes jsonb := '[]'::jsonb;
  v_periods jsonb := '[]'::jsonb;
  v_conflicts jsonb;
  v_prop uuid; v_before jsonb; v_after jsonb; v_old record;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the approval' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_by) < 2 then raise exception 'INVALID_INPUT: name who approved the calendar' using errcode = '22023'; end if;
  if p_edition is null then raise exception 'INVALID_INPUT: the edition year is required' using errcode = '22023'; end if;
  if jsonb_typeof(p_quotes) is distinct from 'array' or jsonb_array_length(p_quotes) = 0 then
    raise exception 'INVALID_INPUT: quotes is a list of {period, date, quote}' using errcode = '22023';
  end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider) then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;

  -- the provider's own intake-calendar source for this address
  select f.* into fs from pipeline.provider_fact_sources f
   where f.provider_id = p_provider and f.kind = 'intake_calendar'
     and lower(regexp_replace(regexp_replace(regexp_replace(btrim(f.url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) = v_key
   order by (f.url = btrim(p_url)) desc, f.updated_at desc, f.id limit 1;
  if fs.id is null then raise exception 'INVALID_INPUT: this address is not an intake calendar source of the provider' using errcode = '22023'; end if;

  -- the latest stored capture of the address that has a page_text_v1 reading, and that reading
  select e.id, e.content_hash, e.captured_at, e.source_url, r.job_id, r.reader_version, r.output ->> 'text' txt into ev
    from pipeline.evidence_artifacts e
    join lateral (select x.job_id, x.reader_version, x.output from pipeline.reader_job_item_results x
                   where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok' and coalesce(x.output ->> 'text', '') <> ''
                   order by x.recorded_at desc limit 1) r on true
   where lower(regexp_replace(regexp_replace(regexp_replace(btrim(e.source_url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', '')) = v_key
   order by e.captured_at desc nulls last, e.id limit 1;
  if ev.id is null then raise exception 'INVALID_INPUT: no stored page text for this address' using errcode = '22023'; end if;
  v_text := ev.txt;

  for q in select * from jsonb_array_elements(p_quotes) loop
    v_period := lower(regexp_replace(btrim(coalesce(q ->> 'period', '')), '\s+', ' ', 'g'));
    v_quote := btrim(coalesce(q ->> 'quote', ''));
    if v_period = '' or v_quote = '' then raise exception 'INVALID_INPUT: each quote needs its period and quote' using errcode = '22023'; end if;
    if v_period = any(v_seen) then raise exception 'INVALID_INPUT: % is given twice', v_period using errcode = '22023'; end if;
    v_seen := v_seen || v_period;
    if not pg_input_is_valid(coalesce(q ->> 'date', ''), 'date') or (q ->> 'date') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'INVALID_INPUT: % needs a full date (YYYY-MM-DD); a day is never inferred from a month', v_period using errcode = '22023';
    end if;
    v_date := (q ->> 'date')::date;
    if extract(year from v_date)::int <> p_edition then raise exception 'INVALID_INPUT: % is not in edition %', v_period, p_edition using errcode = '22023'; end if;
    if not security.gdam_printed_v1(v_text, v_quote) then
      raise exception 'INVALID_INPUT: the quote for % is not printed on the stored page (evidence %)', v_period, ev.id using errcode = '22023';
    end if;
    v_nq := lower(regexp_replace(replace(v_quote, ',', ' '), '\s+', ' ', 'g'));
    v_ppos := coalesce(regexp_instr(v_nq, '(^|[^0-9a-z])' || regexp_replace(v_period, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)'), 0);
    if v_ppos = 0 then raise exception 'INVALID_INPUT: % is not printed in its quote', v_period using errcode = '22023'; end if;
    -- the day and month: the first printed after the period, else the last printed before it
    v_best := null; v_n := 1;
    loop
      exit when regexp_instr(v_nq, v_dm, 1, v_n) = 0;
      v_hit := regexp_substr(v_nq, v_dm, 1, v_n);
      if regexp_instr(v_nq, v_dm, 1, v_n) > v_ppos then v_best := v_hit; exit; end if;
      v_best := v_hit; v_n := v_n + 1;
    end loop;
    if v_best is null then raise exception 'INVALID_INPUT: the quote for % prints no day and month', v_period using errcode = '22023'; end if;
    v_pick := regexp_match(v_best, v_dm);
    v_day := coalesce(v_pick[1], v_pick[4])::int;
    v_mon := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(coalesce(v_pick[2], v_pick[3]), 3));
    if v_day is distinct from extract(day from v_date)::int or v_mon is distinct from extract(month from v_date)::int then
      raise exception 'INVALID_INPUT: % is given as % but its quote prints %', v_period, v_date, v_best using errcode = '22023';
    end if;
    -- the year: printed in the quote, else in a heading of the page
    v_heading := null;
    if v_nq ~ ('\m' || p_edition || '\M') then v_year_basis := 'quote';
    else
      v_heading := (regexp_match(v_text, '(?:^|\n)(#{1,6}[^\n]*\m' || p_edition || '\M[^\n]*)'))[1];
      if v_heading is null then raise exception 'INVALID_INPUT: the year % is printed neither in the quote for % nor in a heading of the page', p_edition, v_period using errcode = '22023'; end if;
      v_year_basis := 'heading';
    end if;
    v_quotes := v_quotes || jsonb_build_array(jsonb_build_object('period', v_period, 'date', v_date, 'quote', v_quote, 'year_basis', v_year_basis)
                         || case when v_heading is null then '{}'::jsonb else jsonb_build_object('year_quote', left(btrim(v_heading), 300)) end);
    v_periods := v_periods || jsonb_build_array(jsonb_build_object('period', v_period, 'years', jsonb_build_array(p_edition), 'months', jsonb_build_array(v_mon),
                   'quotes', jsonb_build_array(v_quote), 'deadlines', '[]'::jsonb,
                   'starts', jsonb_build_array(jsonb_build_object('day', v_day, 'month', v_mon, 'year', p_edition, 'date', v_date, 'quote', v_quote,
                                                                  'meaning', 'teaching_start', 'year_basis', v_year_basis)
                                               || case when v_heading is null then '{}'::jsonb else jsonb_build_object('year_quote', left(btrim(v_heading), 300)) end)));
  end loop;

  -- another live calendar Rule B reads for this edition must not give a period another date
  select jsonb_agg(distinct jsonb_build_object('proposal_id', d.proposal_id, 'period', lower(regexp_replace(btrim(c ->> 'period'), '\s+', ' ', 'g')), 'date', c ->> 'date'))
    into v_conflicts
    from pipeline.calendar_qualify_decisions d
    cross join jsonb_array_elements(case when jsonb_typeof(d.quotes) = 'array' then d.quotes else '[]'::jsonb end) c
    join jsonb_array_elements(v_quotes) n on n ->> 'period' = lower(regexp_replace(btrim(coalesce(c ->> 'period', '')), '\s+', ' ', 'g'))
   where d.provider_id = p_provider and d.edition_year = p_edition and d.withdrawn_at is null
     and (d.verdict = 'approved' or d.verdict = 'held' and d.reason = 'adds_no_new_value')
     and d.proposal_id not in (select x.id from pipeline.provider_policy_proposals x where x.fact_source_id = fs.id and x.parser = v_parser and x.content_hash is not distinct from ev.content_hash)
     and c ->> 'date' is distinct from n ->> 'date';
  if v_conflicts is not null then
    raise exception 'INVALID_INPUT: another live calendar gives these periods other dates; withdraw it first: %', v_conflicts using errcode = '22023';
  end if;

  -- the reading: one per source, route and stored copy
  select x.id, x.status, x.decided_by, x.decided_at, x.decision_note, d.verdict, d.withdrawn_at into v_old
    from pipeline.provider_policy_proposals x left join pipeline.calendar_qualify_decisions d on d.proposal_id = x.id
   where x.fact_source_id = fs.id and x.parser = v_parser and x.content_hash is not distinct from ev.content_hash
   for update of x;
  if v_old.id is not null and v_old.verdict = 'approved' and v_old.withdrawn_at is null then
    raise exception 'INVALID_INPUT: this approval is already recorded (proposal %); withdraw it first to record another', v_old.id using errcode = '22023';
  end if;
  v_before := case when v_old.id is null then jsonb_build_object('status', null)
                   else jsonb_build_object('status', v_old.status, 'decided_by', v_old.decided_by, 'decided_at', v_old.decided_at, 'decision_note', v_old.decision_note) end;
  if v_old.id is null then
    insert into pipeline.provider_policy_proposals(provider_id, fact_source_id, kind, parser, content_hash, evidence_id, url, style, proposal, status, decided_by, decided_at, decision_note)
    values (p_provider, fs.id, 'intake_calendar', v_parser, ev.content_hash, ev.id, fs.url, 'platform_admin', '{}'::jsonb, 'approved', null, now(), null)
    returning id into v_prop;
  else
    v_prop := v_old.id;
  end if;
  update pipeline.provider_policy_proposals
     set status = 'approved', decided_by = null, decided_at = now(), updated_at = now(), evidence_id = ev.id,
         decision_note = left(format('Platform Admin approval recorded (%s, edition %s): %s', v_by, p_edition, v_reason), 500),
         proposal = jsonb_build_object('parser', v_parser, 'reader', v_parser, 'periods', v_periods,
                                       'recorded', jsonb_build_object('approved_by', v_by, 'reason', v_reason, 'edition', p_edition, 'evidence_id', ev.id,
                                                                      'page_text_job', ev.job_id, 'page_text_reader', ev.reader_version))
   where id = v_prop;
  select jsonb_build_object('status', x.status, 'decided_by', x.decided_by, 'decided_at', x.decided_at, 'decision_note', x.decision_note) into v_after
    from pipeline.provider_policy_proposals x where x.id = v_prop;

  insert into pipeline.calendar_qualify_decisions as d(proposal_id, provider_id, fact_source_id, rule, verdict, reason, detail, actor, decided_at, settings_fp, cal_set,
               next_check_at, evidence_id, content_hash, captured_at, edition_year, source_url, quotes, before_state, after_state, approved_at)
  values (v_prop, p_provider, fs.id, v_rule, 'approved', 'platform_admin_approved',
          jsonb_build_object('approved_by', v_by, 'reason', v_reason, 'page_text_job', ev.job_id, 'page_text_reader', ev.reader_version,
                             'evidence_url', ev.source_url, 'reverse', 'security.calendar_qualify_withdraw_v1'),
          'platform_admin:' || v_by, now(), v_rule, security.calendar_set_v1(p_provider), null,
          ev.id, ev.content_hash, ev.captured_at, p_edition, fs.url, v_quotes, v_before, v_after, now())
  on conflict (proposal_id) do update set rule = excluded.rule, verdict = excluded.verdict, reason = excluded.reason, detail = excluded.detail, actor = excluded.actor,
           decided_at = excluded.decided_at, settings_fp = excluded.settings_fp, cal_set = excluded.cal_set, next_check_at = null, evidence_id = excluded.evidence_id,
           content_hash = excluded.content_hash, captured_at = excluded.captured_at, edition_year = excluded.edition_year, source_url = excluded.source_url,
           quotes = excluded.quotes, before_state = excluded.before_state, after_state = excluded.after_state, approved_at = excluded.approved_at,
           withdrawn_at = null, withdrawn_by = null, withdrawn_reason = null;

  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('policies', 'approve_platform_admin_recorded', 'intake_calendar: ' || fs.url,
          jsonb_build_object('decision', 'COORD-20261208-431: Platform Admin calendar approval recorded where Rule B reads it', 'rule', v_rule,
                             'approved_by', v_by, 'reason', v_reason, 'proposal_id', v_prop, 'provider_id', p_provider, 'edition_year', p_edition,
                             'evidence_id', ev.id, 'content_hash', ev.content_hash, 'captured_at', ev.captured_at, 'before', v_before, 'after', v_after,
                             'quotes', v_quotes,
                             'reverse', format('select security.calendar_qualify_withdraw_v1(%L::uuid, <reason>, <actor uuid or null>)', v_prop)), null);

  return jsonb_build_object('ok', true, 'proposal_id', v_prop, 'rule', v_rule, 'edition_year', p_edition, 'source_url', fs.url,
                            'evidence_id', ev.id, 'captured_at', ev.captured_at, 'quotes', v_quotes,
                            'reverse', format('security.calendar_qualify_withdraw_v1(%L::uuid, reason, actor)', v_prop));
end $function$;

comment on function security.calendar_decision_record_v1(uuid, integer, text, jsonb, text, text) is
  'CF-247 s1810 (COORD-20261208-431): records a Platform Admin calendar approval as an approved calendar_qualify_decisions row (rule platform_admin_recorded) that Rule B reads. Every quote is checked against the stored page text of the address; no day is inferred from a month. Reverse: security.calendar_qualify_withdraw_v1.';

revoke all on function security.calendar_decision_record_v1(uuid, integer, text, jsonb, text, text) from public, anon, authenticated;
grant execute on function security.calendar_decision_record_v1(uuid, integer, text, jsonb, text, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.calendar_decision_record_v1', 'Layer 2', 'Intake dates', 'Service write: records a Platform Admin calendar approval where Rule B reads it, each quote checked against the stored page text', 'active', 's1810', 'COORD-20261208-431')
on conflict do nothing;
