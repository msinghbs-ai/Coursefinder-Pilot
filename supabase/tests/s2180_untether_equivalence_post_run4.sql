-- CF-247 s2180 Untether-Equivalence (COORD-S1 releases 179 §2, 180 §1, 181 §1, 182 §2 and §3, 183 §1, 184 §1): the post-run-4 migration measured on
-- live rows, rolled back. Read-only apart from (f), whose run record is rolled back with everything else. No university, address, course code, amount
-- or year is written here; the samples are picked at run time.
--   (p) proof outcomes: for the five newest D74 batches of each of intakes, fees and deadline in the last six days (provider, job, year), the
--       reasons the proof selection gives now, grouped; the reasons that mean "no page of this course" (security.d74_binding_absent_reasons_v1)
--       are counted together, so the count can be set beside the same selection read before the migration (S1-Build, 25 Dec 2026).
--   (a) GATE-03 on recorded rows: D74 row dispositions of the last 45 days with OFFICIAL_COURSE_BINDING_MISSING, per field; how many the new
--       producers would name COURSE_* (no course resolved and the code printed on the copy, read from its reader results, names one course that is not active); the reader
--       outcome (no_page or held, as field_check_d74_tg_v1 maps it) is the same under both reasons.
--   (b) T04 on recorded rows: start rows of the last 45 days, written or verified, grouped by batch, course, named period and campus, with more
--       than one day from more than one address: the count the new writer would have held (release 183 says none). Live D74 starts: courses
--       with two days in one month, how many of them are differently named periods (they keep both), and any period already live with two days
--       (reported, not changed: the writer holds new disagreements only).
--   (c) T06: the universities whose start date switch is live (the D74 writer now asks it; the writer has not run since 20 Dec).
--   (d) GATE-05: v2 refuses a caller who is not the Platform Admin (42501); the fields live today with no active version (release 181: listed as
--       NEEDS-PA, not repaired).
--   (e) MAINT-06: no d74_*_batch_v1 other than the start date, fee and deadline writers opens a governed envelope.
--   (f) GATE-04: one controller tick (one pair, ten seconds) runs on the new definition and records pair_errors.
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  p jsonb; a jsonb; b jsonb; b2 jsonb; c jsonb; d jsonb; e jsonb; f jsonb; v jsonb; ok boolean;
begin
  -- (p)
  with s as (
    select x.field, x.provider_id, x.job_id, x.reporting_year from (
      select distinct on (field, provider_id, job_id) field, provider_id, job_id, reporting_year, created_at
        from pipeline.d74_field_batches where field in ('intakes', 'fees', 'deadline') and created_at > now() - interval '6 days'  -- fixed: the sample window read before the migration
       order by field, provider_id, job_id, created_at desc) x
     where (select count(*) from (select distinct on (field, provider_id, job_id) created_at from pipeline.d74_field_batches b2
              where b2.field = x.field and b2.created_at > now() - interval '6 days' order by field, provider_id, job_id, created_at desc) y  -- fixed: as above
             where y.created_at > x.created_at) < 5),
  r as (
    select s.field, q.reason from s cross join lateral (
      select reason from security.d74_intake_proofs_pick_v1(s.provider_id, s.job_id, s.reporting_year) where s.field = 'intakes'
      union all select reason from security.d74_fee_proofs_pick_v1(s.provider_id, s.job_id, s.reporting_year) where s.field = 'fees'
      union all select reason from security.d74_deadline_proofs_pick_v1(s.provider_id, s.job_id, s.reporting_year) where s.field = 'deadline') q)
  select jsonb_object_agg(field, reasons) into p from (
    select field, jsonb_build_object('by_reason', jsonb_object_agg(reason, n), 'no_page_reasons', sum(n) filter (where reason = any (security.d74_binding_absent_reasons_v1()))) reasons
      from (select field, reason, count(*) n from r group by 1, 2) g group by field) z;

  -- (a)
  with o as (
    select b.field, b.provider_id, d.evidence_id, d.course_id, d.reason,
           exists (select from pipeline.evidence_artifacts e0 where e0.id = d.evidence_id and e0.storage_path is not null) stored
      from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
     where d.reason = 'OFFICIAL_COURSE_BINDING_MISSING' and b.created_at > now() - interval '45 days'),  -- fixed: the release 183 measuring window
  pr as (select distinct o.provider_id, o.evidence_id from o where o.course_id is null),
  nm as (select pr.provider_id, pr.evidence_id, security.d74_inactive_course_reason_v1(pr.provider_id, pr.evidence_id, null) new_reason from pr),
  n as (select o.*, case when o.course_id is null then nm.new_reason end new_reason
          from o left join nm on nm.provider_id = o.provider_id and nm.evidence_id = o.evidence_id)
  select jsonb_object_agg(field, x) into a from (
    select field, jsonb_build_object('rows', count(*), 'would_be_named', count(new_reason),
             'named', coalesce(jsonb_object_agg(new_reason, 1) filter (where new_reason is not null), '{}'::jsonb),
             'outcome_differs', count(*) filter (where
               (case when reason = 'OFFICIAL_COURSE_BINDING_MISSING' and not stored then 'no_page' else 'held' end) is distinct from
               (case when coalesce(new_reason, reason) = any (security.d74_binding_absent_reasons_v1()) and not stored then 'no_page' else 'held' end))) x
      from n group by field) z;
  if exists (select from jsonb_each(coalesce(a, '{}'::jsonb)) j where (j.value->>'outcome_differs')::int > 0) then
    raise exception 's2180 (a): a reader outcome would move: %', a; end if;

  -- (b)
  with w as (
    select d.batch_id, d.course_id, lower(btrim(coalesce(d.proposed_value->>'intake_label', ''))) lbl, d.proposed_value->>'campus_id' campus,
           d.proposed_value->>'start_date' sd, e.source_url
      from pipeline.d74_row_dispositions d join pipeline.d74_field_batches bb on bb.id = d.batch_id and bb.field = 'intakes'
      join pipeline.evidence_artifacts e on e.id = d.evidence_id
     where bb.created_at > now() - interval '45 days' and d.reason in ('ADMITTED', 'ROW_VERIFIED', 'ROW_SUPERSEDES') and d.course_id is not null)  -- fixed: as (a)
  select jsonb_build_object('disagreeing_groups', count(*)) into b from (
    select 1 from w group by batch_id, course_id, lbl, campus having count(distinct sd) > 1 and count(distinct source_url) > 1) g;
  with d as (
    select i.course_id, i.intake_year, date_trunc('month', i.start_date) mon, lower(btrim(i.intake_label)) lbl, coalesce(i.campus_id::text, 'all') campus, i.start_date
      from catalogue.course_intakes i where i.status = 'active' and i.start_date is not null and i.source_intake_key like 'd74:%'),
  m as (select course_id, intake_year, mon, count(distinct start_date) days, count(distinct lbl) labels from d group by 1, 2, 3 having count(distinct start_date) > 1),
  v as (select 1 from d group by course_id, intake_year, lbl, campus having count(distinct start_date) > 1)
  select jsonb_build_object('two_days_one_month', (select count(*) from m), 'two_days_one_month_differently_named', (select count(*) from m where labels >= days),
                            'live_same_period_two_days', (select count(*) from v)) into b2;

  -- (c)
  select jsonb_build_object('live_intakes_switches', count(*)) into c from pipeline.typed_admission_switches s
   where s.field = 'intakes' and s.switched_on and s.mode = 'live';

  -- (d)
  begin
    perform security.mapping_module_rollback_v2((select provider_id from pipeline.mapping_module_state limit 1), 'intakes', 1, 'probe');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 's2180 (d): mapping_module_rollback_v2 ran for a caller who is not the Platform Admin'; end if;
  select jsonb_build_object('refuses_non_admin', ok, 'modules', count(*), 'no_active_version', count(*) filter (where active_version is null),
           'no_active_version_rows', coalesce(jsonb_agg(jsonb_build_object('provider_id', provider_id, 'module', module)) filter (where active_version is null), '[]'::jsonb))
    into d from pipeline.mapping_module_state;

  -- (e)
  select jsonb_build_object('governed_writers', coalesce(jsonb_agg(p2.proname order by p2.proname), '[]'::jsonb)) into e
    from pg_proc p2 where p2.pronamespace = 'security'::regnamespace and p2.proname ~ '^d74_[a-z_]*batch_v1$' and pg_get_functiondef(p2.oid) like '%mdg_governed_begin_v1(%';
  if exists (select from jsonb_array_elements_text(e->'governed_writers') g where g not in ('d74_intake_batch_v1', 'd74_fee_batch_v1', 'd74_deadline_batch_v1')) then
    raise exception 's2180 (e): another governed writer: %', e; end if;

  -- (f)
  v := security.gap_controller_tick_v2(1, 10, 1);  -- fixed: one pair, ten seconds, one per university: a probe of the new definition only
  select jsonb_build_object('ran', true, 'pair_errors', coalesce(r.progress->'pair_errors', 'null'::jsonb), 'ms', r.ms) into f
    from pipeline.gap_controller_runs r order by r.id desc limit 1;
  if f->'pair_errors' = 'null'::jsonb then raise exception 's2180 (f): the run record carries no pair_errors'; end if;

  raise exception 'CF-DBTEST-PASSED s2180 %', jsonb_build_object('p', p, 'a', a, 'b', b || b2, 'c', c, 'd', d, 'e', e, 'f', f);
end $t$;
