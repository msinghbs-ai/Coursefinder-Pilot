-- CF-247 s1760 (COORD-20261207-332 go, -346 order; Standing Charter 4: Rule B is permanent, and international courses inherit the official
--   International Academic Calendar): the D74 intake proof uses approved university calendars for named periods and months.
--   The proof held every row that is not "dated" (kind session, month or named) as RULE_B_APPROVED_CALENDAR_REQUIRED, without looking at a
--   calendar. Live on 7 Dec: 719 rows at 112 courses (Wollongong 315, QUT 209, Flinders 208, CDU 206, UNSW 152, Deakin 144, UTAS 128, Monash
--   106, ...), although approved 2027 calendar decisions exist for Wollongong, QUT, Deakin, Griffith and others.
--   security.d74_rule_b_v1(provider, year, kind, period, quote, read date) proves such a row against the university's approved,
--   not-withdrawn calendar decisions of the reporting year (pipeline.calendar_qualify_decisions, verdict approved, quotes [{date, quote,
--   period}]). All of the following must hold:
--     - a named period (kind session or named): the period is printed whole in the row's quote, and exactly one approved main start of that
--       period exists;
--     - a month (kind month): the month of the read date is printed whole in the quote (full or three-letter), and exactly one approved start
--       falls in that month (of the row's period too, when it names one);
--     - that start's date, taken from the calendar decision's own quote, equals the row's date. No day is inferred.
--   Otherwise the row stays held with a typed reason: RULE_B_APPROVED_CALENDAR_REQUIRED (no approved decision), RULE_B_PERIOD_NOT_IN_QUOTE,
--   RULE_B_NO_MATCHING_START, RULE_B_AMBIGUOUS_START or RULE_B_DATE_CONFLICT.
--   A proven row goes on to the same already-filled check as a dated row (FIELD_ALREADY_FILLED or ROW_VERIFIED). The DATE_NOT_IN_QUOTE check
--   for dated rows is not changed.
--   Each admitted intake's receipt (admin_control_events, pilot_write_v1) carries the calendar proof (decision, calendar quote, calendar page)
--   when the calendar supports the row.
--   Rows whose latest disposition is RULE_B_APPROVED_CALENDAR_REQUIRED are queued once on the existing retained-row recheck path. It needs an
--   active official link at the exact retained URL, and it re-proves only those rows in their job's next intake batch. Nothing is admitted by
--   this migration.
-- Replaces: the Rule B line of security.d74_intake_proofs_v1 and the receipt of security.d74_intake_batch_v1 (one exact replacement each, found once).
-- Retires: RULE_B_APPROVED_CALENDAR_REQUIRED holds at universities with an approved calendar of the reporting year.
-- One new function. No table, column, setting, job or schedule. Nothing dropped or deleted. Consumer APIs untouched (G3).

create function security.d74_rule_b_v1(p_provider uuid, p_year integer, p_kind text, p_period text, p_quote text, p_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  v_quote text := lower(regexp_replace(replace(coalesce(p_quote, ''), ',', ' '), '\s+', ' ', 'g'));
  v_period text := lower(regexp_replace(btrim(coalesce(p_period, '')), '\s+', ' ', 'g'));
  v_month boolean := lower(coalesce(p_kind, '')) = 'month';
  v_printed boolean;
  v_n integer;
  m record;
begin
  if p_date is null then return jsonb_build_object('reason', 'RULE_B_NO_MATCHING_START'); end if;
  if not exists (select from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.verdict = 'approved'
                   and d.withdrawn_at is null and d.edition_year = p_year) then
    return jsonb_build_object('reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED');
  end if;
  if v_month then
    v_printed := v_quote ~ ('(^|[^0-9a-z])(' || lower(to_char(p_date, 'FMMonth')) || '|' || lower(to_char(p_date, 'Mon')) || ')([^0-9a-z]|$)');
  else
    v_printed := v_period <> '' and v_quote ~ ('(^|[^0-9a-z])' || regexp_replace(v_period, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)');
  end if;
  if not v_printed then return jsonb_build_object('reason', 'RULE_B_PERIOD_NOT_IN_QUOTE'); end if;
  with cal as (
    select d.proposal_id, d.source_url, d.decided_at, (q->>'date')::date dt, q->>'quote' cq,
           lower(regexp_replace(btrim(coalesce(q->>'period', '')), '\s+', ' ', 'g')) per
      from pipeline.calendar_qualify_decisions d
      cross join jsonb_array_elements(case when jsonb_typeof(d.quotes) = 'array' then d.quotes else '[]'::jsonb end) q
     where d.provider_id = p_provider and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year = p_year
       and pg_input_is_valid(q->>'date', 'date') and extract(year from (q->>'date')::date) = p_year),
  hit as (
    select * from cal
     where case when v_month then extract(month from cal.dt) = extract(month from p_date) and (v_period = '' or cal.per = v_period)
                else cal.per = v_period end)
  select (select count(distinct h.dt) from hit h) n,
         (select h.dt from hit h order by h.decided_at desc, h.proposal_id limit 1) dt,
         (select h.proposal_id from hit h order by h.decided_at desc, h.proposal_id limit 1) proposal_id,
         (select h.cq from hit h order by h.decided_at desc, h.proposal_id limit 1) cq,
         (select h.source_url from hit h order by h.decided_at desc, h.proposal_id limit 1) url
    into m;
  if coalesce(m.n, 0) = 0 then return jsonb_build_object('reason', 'RULE_B_NO_MATCHING_START'); end if;
  if m.n > 1 then return jsonb_build_object('reason', 'RULE_B_AMBIGUOUS_START'); end if;
  if m.dt is distinct from p_date then return jsonb_build_object('reason', 'RULE_B_DATE_CONFLICT', 'calendar_date', m.dt); end if;
  return jsonb_build_object('reason', null, 'basis', case when v_month then 'month' else 'period' end, 'proposal_id', m.proposal_id,
                            'calendar_date', m.dt, 'calendar_quote', m.cq, 'calendar_url', m.url, 'period', nullif(v_period, ''));
end $fn$;
comment on function security.d74_rule_b_v1(uuid, integer, text, text, text, date) is
  'CF-247 s1760 (Charter 4, COORD-332): proves a named-period or month intake row against the university''s approved, not-withdrawn calendar decisions of the year: printed period or month, exactly one matching approved start, the same date; else a typed RULE_B_* reason. No day is inferred.';
revoke all on function security.d74_rule_b_v1(uuid, integer, text, text, text, date) from public, anon, authenticated, service_role;

do $proof$
declare
  d text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text := $o$      when r.fact->>'kind' is distinct from 'dated' then 'RULE_B_APPROVED_CALENDAR_REQUIRED'$o$;
  n text := $n$      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        case when exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
          and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end)$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1760: the D74 Rule B line is not the expected one'; end if;
  execute replace(d, o, n);
end $proof$;

do $receipt$
declare
  d text := pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  o text := $o$              'write','insert','quote',item.quote,'after',intended,$o$;
  n text := $n$              'write','insert','quote',item.quote,'after',intended,
              'rule_b',(select x from (select security.d74_rule_b_v1(p_provider,p_year,k,item.intake_label,item.quote,item.start_date) x
                                        from unnest(array['session','month']) k) y where y.x ? 'reason' and y.x->>'reason' is null limit 1),  -- s1760$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1760: the D74 intake receipt is not the expected one'; end if;
  execute replace(d, o, n);
end $receipt$;

-- Re-evaluate, once, the rows whose latest disposition is RULE_B_APPROVED_CALENDAR_REQUIRED.
insert into pipeline.d74_official_link_rechecks
  (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
select distinct on (x.job_id,x.evidence_id,x.row_number)
  x.batch_id,x.provider_id,x.course_id,'intakes',x.reporting_year,x.job_id,x.evidence_id,e.source_url,x.row_number,l.id,
  security.d74_official_link_revision_v1(l.id,l.evidence_id)
from (
  select distinct on (b.job_id,d.evidence_id,d.row_number) d.batch_id,d.evidence_id,d.row_number,d.course_id,d.reason,
    b.provider_id,b.job_id,b.reporting_year
  from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id and b.field='intakes'
  order by b.job_id,d.evidence_id,d.row_number,b.created_at desc,b.id
) x
join pipeline.evidence_artifacts e on e.id=x.evidence_id
join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'
  and l.link_type in ('official_course','official')
where x.reason='RULE_B_APPROVED_CALENDAR_REQUIRED'
  and exists (select from pipeline.calendar_qualify_decisions c where c.provider_id=x.provider_id and c.verdict='approved'
                and c.withdrawn_at is null and c.edition_year=x.reporting_year)
order by x.job_id,x.evidence_id,x.row_number,l.updated_at desc nulls last,l.id
on conflict do nothing;
