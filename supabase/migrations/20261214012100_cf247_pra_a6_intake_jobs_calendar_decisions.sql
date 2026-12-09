-- CF-247 v7.2 PR-A item A6 (9 Dec 2026, COORD build agent; PR-A approved by name by the Platform Admin 9 Dec 2026 17:45 AEDT; closes P5, P6).
-- 1. D74 intake candidates per job (P6). security.d74_intake_candidates_v1 took, for each provider, only its newest eligible reader job, so a
--    newer re-read kept an earlier job's rows from ever being judged (CDU). One job per provider is still started each tick (the batch holds
--    while a batch of the provider awaits read-back), but every eligible job now takes its turn: a pending official-link re-check first, then a
--    job never judged, then the job judged longest ago (newest first among equals). Eligibility (qualified mapping, look-back, completion)
--    is unchanged.
-- 2. An approved calendar proposal without a decision row no longer blocks (P5; RULE_B_APPROVED_CALENDAR_REQUIRED, 1,646 courses in 72 hours).
--    security.d74_rule_b_v1 reads, beside the decision rows, the dated starts of an approved intake-calendar proposal that has no decision row
--    (security.calendar_approved_proposal_starts_v1), when the provider's reader rule intakes.calendar_sources names approved_decision. Only
--    starts that carry a full date in the reporting year and their quote are read: a day is never inferred from a month (Rule B kept exactly;
--    a month-only proposal still matches no start). Ambiguity and conflicts are judged as before (RULE_B_AMBIGUOUS_START, RULE_B_DATE_CONFLICT).
-- 3. Week-grid calendars are recordable (P5). security.calendar_decision_record_v1 accepts, for a quote that prints the dates but not the
--    period (a week grid under a heading), the heading line as period_quote: it must be printed on the same stored page and print the period;
--    the date is then read from the quote as before and the period_quote is recorded with it. Every other check is unchanged.
-- Guards: every live body is md5-checked first; each in-place edit point must be found exactly once. G1: no job. G2: no new number. G3: no
-- consumer object. No catalogue value. Nothing dropped or deleted.
-- Replaces: security.d74_intake_candidates_v1(integer,integer) (prosrc md5 e6e01727b760a746e2d20312e5ad73dc): one turn per eligible job;
--   security.d74_rule_b_v1(uuid,integer,text,text,text,date) (prosrc md5 881a9df51fcde5e6932012c1fcab5c25): approved proposals without a decision row;
--   security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text) (prosrc md5 5afd567d8d1e7619586f477ef49e066a): period_quote for week grids
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_candidates_v1(integer,integer)'::regprocedure) <> 'e6e01727b760a746e2d20312e5ad73dc' then
    raise exception 'A6: security.d74_intake_candidates_v1 is not the expected live body';
  end if;
end
$do$;

CREATE OR REPLACE FUNCTION security.d74_intake_candidates_v1(p_year integer, p_limit integer)
 RETURNS TABLE(provider_id uuid, job_id uuid, priority_rank integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with eligible as (
    select distinct p.id provider_id,j.id job_id,priority.priority_rank,coalesce(j.finished_at,j.created_at) finished_at
    from pipeline.reader_jobs j join pipeline.reader_job_manifests manifest on manifest.job_id=j.id
    cross join lateral jsonb_array_elements(manifest.mappings) m
    join catalogue.providers p on p.id=case when pg_input_is_valid(m->>'provider_id','uuid') then (m->>'provider_id')::uuid end
      and p.lifecycle_status='active'
    join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
    join ref.provider_types t on t.id=p.provider_type_id and t.code in ('university','university_college')
    left join pipeline.d74_intake_priority priority on priority.provider_id=p.id
    where j.state='done' and j.route='fields_v1' and manifest.fee_year=p_year
      and security.d74_job_mapping_qualified_v1(p.id,j.id)  -- s1811 (item 9): only jobs on a qualified or active mapping version
      and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from pipeline.reader_job_item_results r where r.job_id=j.id and r.status='ok'
        and (case when jsonb_typeof(r.output->'intakes')='array' then jsonb_array_length(r.output->'intakes')>0 else false end
          or coalesce(security.d74_active_mapping_v1(p.id,'intakes')->'calendar'->>'default_intakes','')='true'))  -- s1767 (D80)
      and (security.d74_official_link_recheck_ready_v1(p.id,j.id,p_year,'intakes')
        or not exists(select from pipeline.d74_intake_job_completion completed
          where (completed.provider_id,completed.job_id,completed.reporting_year)=(p.id,j.id,p_year)))
      and not exists(select from pipeline.d74_field_batches b where b.provider_id=p.id and b.field='intakes'
        and b.reporting_year=p_year and b.state='awaiting_readback')
  ), next_per_provider as (
    -- PR-A A6: one job per provider each tick (the batch holds while one awaits read-back), but every eligible job takes its turn:
    -- a pending official-link re-check first, then a job never judged, then the job judged longest ago; newest first among equals
    select distinct on(e.provider_id) e.* from eligible e
    left join lateral (select max(b.created_at) last_job_batch_at from pipeline.d74_field_batches b
      where (b.reporting_year,b.field,b.provider_id,b.job_id)=(p_year,'intakes',e.provider_id,e.job_id)) judged on true
    order by e.provider_id,security.d74_official_link_recheck_ready_v1(e.provider_id,e.job_id,p_year,'intakes') desc,
      judged.last_job_batch_at nulls first,e.finished_at desc,e.job_id
  )
  select e.provider_id,e.job_id,e.priority_rank from next_per_provider e
  left join lateral (
    select b.created_at last_batch_at from pipeline.d74_field_batches b
      where (b.reporting_year,b.field,b.provider_id)=(p_year,'intakes',e.provider_id)
      order by b.created_at desc limit 1
  ) activity on true
  order by (activity.last_batch_at is null and e.priority_rank is not null) desc,
    activity.last_batch_at nulls first,e.priority_rank nulls last,e.finished_at desc,e.job_id
  limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer))
$function$;

-- the dated starts of approved intake-calendar proposals that have no decision row (read by Rule B beside the decision rows)
create or replace function security.calendar_approved_proposal_starts_v1(p_provider uuid, p_year integer)
returns table(proposal_id uuid, source_url text, decided_at timestamptz, dt date, quote text, period text)
language sql stable security definer set search_path to ''
as $function$
  select p.id, p.url, p.decided_at, (s->>'date')::date, btrim(s->>'quote'),
         lower(regexp_replace(btrim(coalesce(nullif(s->>'period', ''), per->>'period', '')), '\s+', ' ', 'g'))
    from pipeline.provider_policy_proposals p
    cross join jsonb_array_elements(case when jsonb_typeof(p.proposal->'periods') = 'array' then p.proposal->'periods' else '[]'::jsonb end) per
    cross join jsonb_array_elements(case when jsonb_typeof(per->'starts') = 'array' then per->'starts' else '[]'::jsonb end) s
   where p.provider_id = p_provider and p.kind = 'intake_calendar' and p.status = 'approved' and p.decided_at is not null
     and p.evidence_id is not null
     and not exists (select from pipeline.calendar_qualify_decisions d where d.proposal_id = p.id)
     and pg_input_is_valid(s->>'date', 'date') and (s->>'date') ~ '^\d{4}-\d{2}-\d{2}$'
     and extract(year from (s->>'date')::date) = p_year
     and coalesce(btrim(s->>'quote'), '') <> ''
$function$;
revoke all on function security.calendar_approved_proposal_starts_v1(uuid,integer) from public, anon, authenticated, service_role;
comment on function security.calendar_approved_proposal_starts_v1(uuid,integer) is
  'CF-247 PR-A A6: the full-date starts (with their quotes) of approved intake-calendar proposals that have no calendar decision row; read by security.d74_rule_b_v1 when intakes.calendar_sources names approved_decision. A month-only start is never read (Rule B).';

-- in-place edits: each live body md5-checked, each edit point found exactly once
do $do$
declare
  e record; v_def text; v_new text; v_old text; v_rep text; i integer;
begin
  for e in select * from (values
    ('security.d74_rule_b_v1(uuid,integer,text,text,text,date)', '881a9df51fcde5e6932012c1fcab5c25'),
    ('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)', '5afd567d8d1e7619586f477ef49e066a')) x(sig, md)
  loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) <> e.md then
      raise exception 'A6: % is not the expected live body', e.sig;
    end if;
  end loop;

  -- Rule B: an approved proposal without a decision row counts as an approved calendar under approved_decision; its full-date starts are read
  v_def := pg_get_functiondef('security.d74_rule_b_v1(uuid,integer,text,text,text,date)'::regprocedure);
  for i in 1 .. 2 loop
    if i = 1 then
      v_old := $o$                        or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value')) then
    return jsonb_build_object('reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED');$o$;
      v_rep := $n$                        or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value'))
     and not (v_sources ? 'approved_decision' and exists (select from security.calendar_approved_proposal_starts_v1(p_provider, p_year))) then  -- PR-A A6
    return jsonb_build_object('reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED');$n$;
    else
      v_old := $o$       and pg_input_is_valid(q->>'date', 'date') and extract(year from (q->>'date')::date) = p_year),
  hit as ($o$;
      v_rep := $n$       and pg_input_is_valid(q->>'date', 'date') and extract(year from (q->>'date')::date) = p_year
    union all  -- PR-A A6: the full-date starts of an approved proposal without a decision row (a day is never inferred from a month)
    select a.proposal_id, a.source_url, a.decided_at, a.dt, a.quote, a.period
      from security.calendar_approved_proposal_starts_v1(p_provider, p_year) a where v_sources ? 'approved_decision'),
  hit as ($n$;
    end if;
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'A6: Rule B edit point % is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old, v_rep);
  end loop;
  execute v_def;

  -- calendar decision record: a week grid's heading line as period_quote
  v_def := pg_get_functiondef('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure);
  for i in 1 .. 3 loop
    if i = 1 then
      v_old := $o$  v_year_basis text; v_heading text;$o$;
      v_rep := $n$  v_year_basis text; v_heading text;
  v_pq text;  -- PR-A A6: the heading line that prints the period of a week-grid quote$n$;
    elsif i = 2 then
      v_old := $o$    if v_ppos = 0 then raise exception 'INVALID_INPUT: % is not printed in its quote', v_period using errcode = '22023'; end if;$o$;
      v_rep := $n$    -- PR-A A6: a week-grid calendar prints the period in a heading above its dated rows; that heading line is given as period_quote,
    -- printed on the same stored page and printing the period; the date is then read from the quote alone
    v_pq := null;
    if v_ppos = 0 and btrim(coalesce(q ->> 'period_quote', '')) <> '' then
      v_pq := btrim(q ->> 'period_quote');
      if not security.gdam_printed_v1(v_text, v_pq) then
        raise exception 'INVALID_INPUT: the period_quote for % is not printed on the stored page (evidence %)', v_period, ev.id using errcode = '22023';
      end if;
      if coalesce(regexp_instr(lower(regexp_replace(replace(v_pq, ',', ' '), '\s+', ' ', 'g')),
                               '(^|[^0-9a-z])' || regexp_replace(v_period, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)'), 0) = 0 then
        raise exception 'INVALID_INPUT: % is not printed in its period_quote', v_period using errcode = '22023';
      end if;
      v_nq := ' ' || v_nq;
      v_ppos := 1;
    end if;
    if v_ppos = 0 then raise exception 'INVALID_INPUT: % is not printed in its quote (for a week grid, give period_quote: the heading line that prints it)', v_period using errcode = '22023'; end if;$n$;
    else
      v_old := $o$    v_quotes := v_quotes || jsonb_build_array(jsonb_build_object('period', v_period, 'date', v_date, 'quote', v_quote, 'year_basis', v_year_basis)$o$;
      v_rep := $n$    v_quotes := v_quotes || jsonb_build_array(jsonb_build_object('period', v_period, 'date', v_date, 'quote', v_quote, 'year_basis', v_year_basis)
                         || case when v_pq is null then '{}'::jsonb else jsonb_build_object('period_quote', left(v_pq, 300)) end$n$;
    end if;
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'A6: calendar record edit point % is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old, v_rep);
  end loop;
  execute v_def;

  if position('calendar_approved_proposal_starts_v1' in (select prosrc from pg_proc where oid = 'security.d74_rule_b_v1(uuid,integer,text,text,text,date)'::regprocedure)) = 0
     or position('period_quote' in (select prosrc from pg_proc where oid = 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure)) = 0 then
    raise exception 'A6: an edit was not applied';
  end if;
end
$do$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.calendar_approved_proposal_starts_v1', 'L4 admit', 'Intakes', 'Full-date starts of approved calendar proposals without a decision row (Rule B)', 'active', '{}'::text[], 'PR-A A6', 'v7.2')
on conflict do nothing;
