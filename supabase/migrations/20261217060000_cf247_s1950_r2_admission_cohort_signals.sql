-- CF-247 s1950 release 2: UI-AdmissionDiagnosticsCohort (the two open questions of release 1's live read).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 12:11 AEDT (PC-V73-20261214-05); priority PA-P0-ADMISSION-RECOVERY-01.
-- Release 1 on live (Deployed UAT run 49197773788): 197 of 200 intakes with no row offered stop at identity, because the page row was
--   decided for another course; and 51 of 66 READY keys were never offered. It gave one example per reason, not the split behind them.
-- What changes (operator read only; same rank 6 check; no writer, rule, D74 function, job, consumer or spend change):
--   1. A row decided for another course now says how it was decided for that course (already filled, admitted or held), so the share of
--      those rows that still lack a value is counted, not assumed.
--   2. A queued key never offered says what it waits on: an open page-proof claim on its job, a next time not yet due, or due and not yet
--      reached; each key's wait and the oldest unoffered wait are returned.
-- Replaces: security.admission_cohort_v1 (prosrc md5 fb8b2a1229bb20d22e4101a8de7ea9d8, s1950 release 1; body kept, two signals added).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.admission_cohort_v1(jsonb)'::regprocedure;
  if v is distinct from 'fb8b2a1229bb20d22e4101a8de7ea9d8' then raise exception 's1950 r2: security.admission_cohort_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1950r2.build_key', security.d74_build_key_v1(), true);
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
  v_out jsonb;
begin
  -- rank 6 is checked by the caller (security.admission_diagnostics_v1) and again here
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to admission diagnostics is not permitted';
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
           exists (select 1 from pipeline.d74_proof_claims pc where pc.job_id = s.job_id and pc.field = s.field and pc.reporting_year = s.reporting_year and pc.state = 'claimed') as job_claim_open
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
        when k.state in ('ready', 'claimed') and k.offers = 0 then 'queued, never offered: due, not yet reached'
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
                        'waiting_s', case when offers = 0 then extract(epoch from now() - queued)::bigint end, 'first_failed', first_failed, 'why', why) order by id) from f), '[]'::jsonb),
    'oldest_unoffered_s', (select extract(epoch from now() - min(queued))::bigint from f where state in ('ready', 'claimed') and offers = 0)
  ) into v_out;
  return v_out;
end
$c$;

do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1950r2.build_key', true) then
    raise exception 's1950 r2: the D74 build key moved'; end if;
end $bk$;
