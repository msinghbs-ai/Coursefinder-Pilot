-- CF-247 s1950 release 5: UI-AdmissionDiagnosticsCohort (shows the first effects of s1952 and s1953 on a signed screen read).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 12:11 AEDT (PC-V73-20261214-05); PC-V73-20261214-17 item 3 and -18 ask S1-Build to check
--   the first new intake assignment (six resolved keys arrived at 15:30) and the first keep_last_approved event separately. Neither is on
--   any signed screen: the keep events are only in pipeline.admin_control_events.
-- What changes (operator read only; same rank 6 check; no writer, rule, D74 function, job, consumer or spend change): the cohort read
--   accepts kind entry_keeps and returns, for its frozen window, the number of keep_last_approved events and the latest twenty (time, row,
--   university, country, status it was taken to). No row value is returned. The intake check uses the existing cohort read with a window.
-- Replaces: security.admission_cohort_v1 (prosrc md5 da2f168229e427c9ceebc7812a5db934, s1950 release 4; body kept, one kind added).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.admission_cohort_v1(jsonb)'::regprocedure;
  if v is distinct from 'da2f168229e427c9ceebc7812a5db934' then raise exception 's1950 r5: security.admission_cohort_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1950r5.build_key', security.d74_build_key_v1(), true);
end $guard$;

create or replace function security.admission_cohort_v1(p_args jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $c$
declare
  v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_max integer := least(greatest(coalesce(nullif(v_args->>'limit', '')::int, security.pipeline_num_v1('diagnostics.cohort_max', 200)::int), 1),
                         security.pipeline_num_v1('diagnostics.cohort_max', 200)::int);
  v_field text := nullif(v_args->>'field', '');
  v_reason text := nullif(v_args->>'reason', '');
  v_state text := nullif(v_args->>'state', '');
  v_unresolved boolean := nullif(v_args->>'unresolved', '')::boolean;
  v_from timestamptz := coalesce(nullif(v_args->>'from', '')::timestamptz, now() - interval '7 days');
  v_until timestamptz := coalesce(nullif(v_args->>'until', '')::timestamptz, now());
  v_after bigint := coalesce(nullif(v_args->>'after_id', '')::bigint, 0);
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- s1950 r3: the fast path's own country list
  v_out jsonb;
begin
  -- rank 6 is checked by the caller (security.admission_diagnostics_v1) and again here
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to admission diagnostics is not permitted';
  end if;
  -- s1950 r5: the entry rows s1953 (Engine-EntryRowPersistence) kept, from its own events; a count and the latest few, no values
  if v_args->>'kind' = 'entry_keeps' then
    return jsonb_build_object('view', 'cohort', 'kind', 'entry_keeps', 'as_of', now(), 'from', v_from, 'until', v_until,
      'keeps', (select count(*) from pipeline.admin_control_events e where e.area = 'entry_matrix' and e.action = 'keep_last_approved' and e.created_at between v_from and v_until),
      'latest', coalesce((select jsonb_agg(jsonb_build_object('at', e.created_at, 'row', e.detail->>'row', 'provider', e.detail->>'provider', 'country', e.detail->>'country', 'from_status', e.detail->>'from_status') order by e.created_at desc)
                            from (select * from pipeline.admin_control_events e where e.area = 'entry_matrix' and e.action = 'keep_last_approved' and e.created_at between v_from and v_until
                                   order by e.created_at desc limit 20) e), '[]'::jsonb));  -- fixed: a short list of the latest keeps
  end if;
  with s as (
    select i.* from pipeline.admit_ready_items i
     where i.updated_at between v_from and v_until and i.id > v_after
       and (v_field is null or i.field = v_field) and (v_reason is null or i.reason = v_reason) and (v_state is null or i.state = v_state)
       and (v_unresolved is null or (i.course_id is null) = v_unresolved)
     order by i.id limit v_max
  ), jb as (  -- each job's recent batches, read once per job rather than once per key
    select x.provider_id, x.job_id, x.field, x.reporting_year, b.id as batch_id
      from (select distinct s.provider_id, s.job_id, s.field, s.reporting_year from s) x
      cross join lateral (select b.id from pipeline.d74_field_batches b
                           where b.reporting_year = x.reporting_year and b.field = x.field and b.provider_id = x.provider_id and b.job_id = x.job_id
                           order by b.created_at desc limit 20) b  -- fixed: the same recent-batch window as the trace view
  ), k as (
    select s.id, s.field, s.reporting_year, s.state, s.reason, s.settled_by, coalesce(s.offers, 0) as offers, s.ordinal, s.course_id,
           s.course_checked, s.proof_at, s.queued_at, s.updated_at,
           coalesce(s.receipt_ids, case when s.receipt_id is not null then array[s.receipt_id] end, '{}') as receipts,
           coalesce(rc.class, 'unclassified') as class, coalesce(rc.stage, 'decision') as reason_stage,
           (s.source = 'proved_row' and exists (select 1 from pipeline.d74_proved_rows pr where pr.id = s.source_row_id))
             or (s.source <> 'proved_row' and exists (select 1 from pipeline.d74_proved_candidates pc where pc.id = s.source_row_id)) as has_proof,
           (select coalesce(jsonb_agg(x.key order by x.key), '[]'::jsonb) from pipeline.d74_proved_candidates pc, jsonb_object_keys(case when jsonb_typeof(pc.identity) = 'object' then pc.identity else '{}'::jsonb end) x(key)
             where s.source <> 'proved_row' and pc.id = s.source_row_id) as identity_keys,
           d.page_decisions, d.own_decisions, d.own_same_course, d.own_other_course, d.writer_reason,
           o.state as validation, o.reason as validation_reason, d.other_reason,
           s.next_at, s.queued_at as queued,
           exists (select 1 from pipeline.d74_proof_claims pc where pc.job_id = s.job_id and pc.field = s.field and pc.reporting_year = s.reporting_year and pc.state = 'claimed') as job_claim_open,
           -- s1950 r3: an unoffered key whose university the fast path never picks (the tick's own selection conditions, in its order)
           case when s.state in ('ready', 'claimed') and coalesce(s.offers, 0) = 0 then (
             select case when s.reporting_year is distinct from security.d74_reporting_year_v1()
                           then 'reporting year ' || s.reporting_year || ' is not the fast path''s year ' || security.d74_reporting_year_v1()  -- s1950 r4
                         when p.id is null or p.lifecycle_status is distinct from 'active' then 'university not active'
                         when not coalesce(cn.iso_alpha2 = any (v_countries), false) then 'country not in the engine''s country list'
                         when coalesce(pt.code, '') not in ('university', 'university_college') then 'provider type outside the fast path'
                         when not security.engine_pick_ok_v1(s.provider_id) then 'university paused on Engine control'
                         else security.d74_write_stop_v1(s.provider_id, s.field, s.reporting_year) end
               from (select s.provider_id) x left join catalogue.providers p on p.id = x.provider_id
               left join ref.countries cn on cn.id = p.country_id left join ref.provider_types pt on pt.id = p.provider_type_id) end as not_picked,
           -- s1950 r4: the job's estimated cost, as the tick reads it before offering the job (the tick defers a job that does not fit)
           case when s.state in ('ready', 'claimed') and coalesce(s.offers, 0) = 0 then
             coalesce((select t.max_ms / 1000.0 from pipeline.admit_ready_job_timings t where (t.job_id, t.field, t.reporting_year) = (s.job_id, s.field, s.reporting_year)),
                      security.admit_job_expected_seconds_v1(s.job_id, s.field, s.reporting_year)) end as est_s
      from s
      left join pipeline.admission_reason_catalogue rc on rc.reason = s.reason
      left join lateral (
        select count(*) as page_decisions,
               count(*) filter (where (s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal)
                                   or (not (s.field = 'intakes' and s.ordinal is not null) and (s.course_id is null or dd.course_id = s.course_id))) as own_decisions,
               count(*) filter (where ((s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal) or not (s.field = 'intakes' and s.ordinal is not null))
                                  and dd.course_id = s.course_id) as own_same_course,
               count(*) filter (where s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal and dd.course_id is distinct from s.course_id) as own_other_course,
               max(nullif(coalesce(dd.writer_reason, dd.reason), '')) filter (where dd.course_id = s.course_id) as writer_reason,
               min(dd.reason) filter (where s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal and dd.course_id is distinct from s.course_id) as other_reason  -- s1950 r2
          from jb join pipeline.d74_row_dispositions dd on dd.batch_id = jb.batch_id and dd.evidence_id = s.evidence_id
         where jb.provider_id = s.provider_id and jb.job_id = s.job_id and jb.field = s.field and jb.reporting_year = s.reporting_year
      ) d on true
      left join lateral (
        select w.state, w.reason from pipeline.pilot_write_outcomes w
         where w.receipt_event_id = any(coalesce(s.receipt_ids, case when s.receipt_id is not null then array[s.receipt_id] end, '{}'))
         order by w.id desc limit 1
      ) o on true
  ), f as (
    select k.*,
      case
        when cardinality(k.receipts) > 0 and k.validation is null then 'validation'
        when cardinality(k.receipts) > 0 and k.validation not in ('valid', 'recovered') then 'validation'
        when cardinality(k.receipts) > 0 then 'retained'
        when not k.has_proof then 'proof'
        when k.state = 'waiting_proof' then 'proof'
        when k.class in ('unchanged') then 'unchanged'
        when k.class in ('policy_hold', 'evidence') then 'hold'
        when k.course_id is null then 'identity'
        when k.state in ('ready', 'claimed') and k.offers = 0 then 'offer_waiting'
        when k.page_decisions = 0 then 'offer'
        when k.own_decisions = 0 then 'offer'
        when k.own_other_course > 0 and k.own_same_course = 0 then 'identity'
        else 'decision'
      end as first_failed,
      case
        when cardinality(k.receipts) > 0 and k.validation is null then 'receipt not yet validated'
        when cardinality(k.receipts) > 0 and k.validation not in ('valid', 'recovered') then 'validation ' || k.validation || coalesce(': ' || k.validation_reason, '')
        when cardinality(k.receipts) > 0 then 'admitted and validated (consumer read not checked here)'
        when not k.has_proof then 'proof row not found'
        when k.state = 'waiting_proof' then 'waiting for its page proof'
        when k.class in ('unchanged') then 'already held: ' || coalesce(k.reason, '')
        when k.class in ('policy_hold', 'evidence') then 'held by its own reason: ' || coalesce(k.reason, '')
        when k.course_id is null and coalesce(k.course_checked, false) then 'proof has no course: the page row matched no unique course'
        when k.course_id is null then 'proof has no course: identity not yet checked'
        when k.state in ('ready', 'claimed') and k.offers = 0 and k.job_claim_open then 'queued, never offered: its job has an open page-proof claim'
        when k.state in ('ready', 'claimed') and k.offers = 0 and k.next_at > now() then 'queued, never offered: not due until its next time'
        when k.state in ('ready', 'claimed') and k.offers = 0 and k.not_picked is not null then 'queued, never offered: never picked: ' || k.not_picked
        when k.state in ('ready', 'claimed') and k.offers = 0
          then 'queued, never offered: passes every recorded selection condition; rank, slots or a time deferral (job estimate ' || round(k.est_s) || ' s) cannot be told apart from stored records'
        when k.page_decisions = 0 then 'writer made no decision for this page in the job''s recent batches'
        when k.own_decisions = 0 then 'writer decided other rows of this page, not this row'
        when k.own_other_course > 0 and k.own_same_course = 0 then 'this row was decided for another course: ' || coalesce(k.other_reason, 'no reason')
        else 'decided for this course without a receipt: ' || coalesce(k.writer_reason, k.reason, 'no reason')
      end as why
      from k
  )
  select jsonb_build_object(
    'view', 'cohort', 'as_of', now(), 'from', v_from, 'until', v_until, 'after_id', v_after, 'limit', v_max,
    'filters', jsonb_strip_nulls(jsonb_build_object('field', v_field, 'reason', v_reason, 'state', v_state, 'unresolved', v_unresolved)),
    'size', (select count(*) from f),
    'next_after_id', (select max(id) from f),
    'by_first_failed', coalesce((select jsonb_object_agg(g.first_failed, g.n) from (select first_failed, count(*) as n from f group by 1) g), '{}'::jsonb),
    'by_why', coalesce((select jsonb_agg(jsonb_build_object('first_failed', g.first_failed, 'why', g.why, 'count', g.n, 'repeated', g.rep, 'example', 'ar:' || g.ex) order by g.n desc)
                          from (select first_failed, why, count(*) as n, count(*) filter (where offers > 1) as rep, min(id) as ex from f group by 1, 2) g), '[]'::jsonb),
    'repeated', (select count(*) from f where offers > 1),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('trace', 'ar:' || id, 'field', field, 'year', reporting_year, 'state', state, 'reason', reason,
                        'settled_by', settled_by, 'offers', offers, 'unresolved', course_id is null, 'identity_keys', identity_keys,
                        'page_decisions', page_decisions, 'own_decisions', own_decisions, 'own_other_course', own_other_course,
                        'receipts', cardinality(receipts), 'validation', validation, 'other_reason', other_reason,
                        'waiting_s', case when offers = 0 then extract(epoch from now() - queued)::bigint end, 'est_s', round(est_s, 1), 'first_failed', first_failed, 'why', why) order by id) from f), '[]'::jsonb),
    'oldest_unoffered_s', (select extract(epoch from now() - min(queued))::bigint from f where state in ('ready', 'claimed') and offers = 0)
  ) into v_out;
  return v_out;
end
$c$;

do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1950r5.build_key', true) then
    raise exception 's1950 r5: the D74 build key moved'; end if;
end $bk$;
