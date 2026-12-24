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
       and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount')  -- CF-247 s1966 part 2
  ), chk as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck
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
           'year_from_schedule', case when k.sy then k.ck end)) filter (where not k.sy or coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', k.ck->>'reason', 'detail', k.ck->>'detail'))
                  filter (where k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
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
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));
end $function$
