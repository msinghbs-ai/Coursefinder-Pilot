-- CF-247 s2183 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): T10, one malformed reading no longer fails a whole Admit
-- now job (COORD-S1 release 192 §3; acceptance case T10, S1-Build-Tests, Pilot #2550). Release 192 §3 proposed it as a fourth change of s2182; s2182
-- (#2551) had already merged with three, so it is its own migration and the two functions change once more. Generic engine rule, as D74 does: the bad
-- reading is held or listed, the others are written. No catalogue value.
--   1. security.reader_job_admit_fees_v1: a reading whose fee year is not four digits, or whose amount is present and not the form D74 accepts, is
--      left out of the rows and listed by evidence id in malformed_readings; it is never corrected. Before, one such value raised inside the query
--      that reads the whole job, and no course of the job was written.
--   2. security.reader_job_admit_intakes_v1: a start whose date is present and not a date, or whose year is present and not a whole number, is held
--      malformed_reading; the other starts of the job go on. Before, one such value raised for the whole job.
--   Nothing already live changes: no row is written, withdrawn or moved by this migration (no malformed reading in the last 21 days, release 192 §3).
--   Live definitions replaced (s2182 text, read 25 Dec 2026 AEDT; the migration stops if either differs):
--       security.reader_job_admit_fees_v1(uuid, jsonb)                                 definition md5 1a5d357aed9ab96ac8375842c7920e51
--       security.reader_job_admit_intakes_v1(uuid, jsonb)                              definition md5 86e7ab05f8942099e81fe705ae0b18a6
--   No table, setting, job or schedule. G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects.
-- Replaces: the 2 functions listed above, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2183-untether-equivalence-t10-contract.spec.mjs; the acceptance case T10 (Pilot #2550);
--   rolled-back database test supabase/tests/s2183_untether_equivalence_t10.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> '1a5d357aed9ab96ac8375842c7920e51' then
    raise exception 's2183 pre-flight: security.reader_job_admit_fees_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '86e7ab05f8942099e81fe705ae0b18a6' then
    raise exception 's2183 pre-flight: security.reader_job_admit_intakes_v1 differs from the definition read'; end if;
end $pre$;

-- ---- change 1 (fees) --------------------------------------------------------------------------------------------------------------------
-- security.reader_job_admit_fees_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose CRICOS code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
-- CF-247 s2151 (release 115b): a reading with year_basis fee_schedule (the page prints no year) is written only when the university's registered fee
-- list proves the year (security.fee_page_schedule_year_v1), marked indicative; both evidence ids are kept in pipeline.fee_page_year_proofs
declare j pipeline.reader_jobs%rowtype; v_rows jsonb; v_held jsonb; v_out jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  with base as (
    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id, g.bound_evidence_id, g.bound_url,
           (r.output->'fee'->>'year_basis') is not distinct from 'fee_schedule' sy
      from pipeline.reader_job_item_results r
      -- CF-247 s2167 (release 147): the course's bound page, or the bound page whose switched-on fees view this signed copy is
      join lateral (select g0.course_id, g0.evidence_id bound_evidence_id, g0.url bound_url
                      from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                    union all
                    (select g1.course_id, g1.evidence_id, g1.url
                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw
                       join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound'
                      order by g1.bound_at desc nulls last limit 1)) g on true
      join catalogue.courses c on c.id = g.course_id
     where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
       and security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees')  -- CF-247 s2182 T09: read with the fees settings version that is active
       and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') ~ '^[0-9]{4}$'
       -- CF-247 s2183 T10: a reading whose year or amount has not the form D74 accepts is left out and listed (malformed_readings), never corrected
       and (r.output->'fee'->>'amount' is null or r.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$')
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount')  -- CF-247 s1966 part 2
  ), chk as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck,
           -- CF-247 s2182 T07 (b): the level band D74 asks (security.d74_fee_level_reason_v2); a fee outside it is held, never written
           coalesce(security.d74_fee_level_reason_v2(b.course_id, case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end,
                                            coalesce(b.output->>'fee_period', 'year')) = 'FEE_OUTSIDE_LEVEL_BAND', false) off_level
      from base b
  )
  select coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'fee_year', (k.output->'fee'->>'year')::int, 'amount', (k.output->'fee'->>'amount')::numeric,
           'period', coalesce(k.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(k.provider_id), 'evidence_id', k.evidence_id,
           'row_text', k.output->'fee'->>'quote', 'source_fee_key', lower(k.output->>'cricos') || ':international:' || coalesce(k.output->'fee'->>'year', '') || ':' || coalesce(k.output->>'fee_period', 'year') || ':page',
           'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,
           'notes', case when k.evidence_id is distinct from k.bound_evidence_id
                         then 'declared fees view of the bound page ' || coalesce(k.bound_url, '') || ' (evidence ' || coalesce(k.bound_evidence_id::text, '')
                              || '), read from the stored copy ' || k.evidence_id::text || ' | ' else '' end
                    || case when k.sy then 'indicative: the course page prints no year; year ' || (k.output->'fee'->>'year') || ' from the university''s fee list '
                                        || (k.ck->>'schedule_key') || ' (evidence ' || (k.ck->>'schedule_evidence_id') || '), which prints the same amount | ' else '' end
                    || 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(k.output->'fee'->>'quote', ''),
           'year_from_schedule', case when k.sy then k.ck end)) filter (where not k.off_level and (not k.sy or coalesce((k.ck->>'ok')::boolean, false))), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', case when k.off_level then 'FEE_OUTSIDE_LEVEL_BAND' else k.ck->>'reason' end, 'detail', k.ck->>'detail'))
                  filter (where k.off_level or k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
    into v_rows, v_held
    from chk k;
  v_out := security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
  insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)
  select distinct on ((x->>'fee_id')::uuid) (x->>'fee_id')::uuid, (w->>'course_id')::uuid, (w->>'fee_year')::int, (w->>'amount')::numeric, (w->>'evidence_id')::uuid,
         w->'year_from_schedule'->>'schedule_key', (w->'year_from_schedule'->>'schedule_evidence_id')::uuid, p_job
    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) x
    join jsonb_array_elements(v_rows) w on w->>'course_id' = x->>'course_id' and w->>'source_fee_key' = x->>'source_fee_key'
   where jsonb_typeof(w->'year_from_schedule') = 'object' and x->>'outcome' in ('admitted', 'unchanged') and x->>'fee_id' is not null
   order by (x->>'fee_id')::uuid, (w->>'evidence_id')
  on conflict (fee_id) do update set amount = excluded.amount, page_evidence_id = excluded.page_evidence_id, schedule_key = excluded.schedule_key,
                                     schedule_evidence_id = excluded.schedule_evidence_id, job_id = excluded.job_id, recorded_at = now();
  -- CF-247 s2167 (release 147): the rows read from a declared view name both the view copy and the bound page
  return v_out || jsonb_build_object('page_fee_year_held', v_held,
    -- CF-247 s2183 T10: the readings left out because their year or amount is malformed; the other readings of the job go on
    'malformed_readings', coalesce((select jsonb_agg(r.evidence_id order by r.evidence_id) from pipeline.reader_job_item_results r
       where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null
         and (r.output->'fee'->>'year' !~ '^[0-9]{4}$' or r.output->'fee'->>'amount' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$')), '[]'::jsonb),
    -- CF-247 s2182 T09: the universities whose readings were not made with their active fees version, so none of their fees was written
    'mapping_version_held', coalesce((select jsonb_agg(distinct m->>'provider_id') from pipeline.reader_job_manifests mf
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
       where mf.job_id = p_job and pg_input_is_valid(m->>'provider_id', 'uuid')
         and not security.d74_job_mapping_active_v1((m->>'provider_id')::uuid, p_job, 'fees')), '[]'::jsonb),
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));
end $function$
;

-- ---- change 2 (start dates) -------------------------------------------------------------------------------------------------------------
-- security.reader_job_admit_intakes_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active  -- CF-247 s2182 T09: read with the start dates version that is active
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)  -- CF-247 s2156 (release 137)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');  -- CF-247 s2183 T10
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

-- read-back inside the transaction: both replaced definitions carry their change
do $post$
begin
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) not like '%malformed_readings%' then
    raise exception 's2183 post-check: reader_job_admit_fees_v1 lacks the malformed list'; end if;
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) not like '%malformed_reading%'
     or pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) like '%(x.v->>''date'')::date d,%' then
    raise exception 's2183 post-check: reader_job_admit_intakes_v1 lacks the malformed hold'; end if;
end $post$;
