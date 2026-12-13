-- CF-247 s1924: the field check ledger records what every fields_v1 reading found for fees, intakes and English, also when D74 has nothing to judge.
-- Under the Platform Admin's approval of the field check ledger (11 Dec 2026 20:18, in the S1-Build-Admission chat), as COORD-S1 asked on 12 Dec 06:30
-- ("the ledger records only what D74 judges, so a page that was READ but gave nothing for a field leaves no row and no last checked").
-- Generic engine work: no catalogue value, no university setting, no consumer object. Admits nothing.
--
-- Measured 06:45 AEDT 12 Dec: of 14,383 fields_v1 readings in 24 h, the s1902 reader trigger matched only 5,736 to a course (fetch plan or bound page by
-- evidence id); the course page cycle and on-demand captures store NEW evidence for the same link: 4,576 more match through the cycle's own state and
-- 2,935 through the bound page's exact address (the way D74 binds a page).
-- Change:
--   (1) security.field_check_reader_record_v1(readings): a reading's courses are its fetch plan, its bound page by evidence, the course page cycle state by
--       evidence (new index) and the bound page by exact address; only readings D74 would judge count (the job's mapping version qualified or active for
--       that university, security.d74_job_mapping_qualified_v1), so qualification runs on drafts are not "checked";
--       per course: fees and intakes take the reader's own status when it is not 'read' (held READER_<STATUS>), absent_on_page where year_presence says
--       so (as s1902); English is held READER_NO_ENGLISH when the reader read no IELTS block; a field the reader did read is left for D74;
--       latest reading per course and field; a reader row never replaces a value outcome (new, changed, same) or a newer check: there it only moves
--       last checked (security.field_check_touch_v1).
--   (2) security.field_check_reader_tg_v1 (md5-checked) calls it for each recorded reading (trigger and its condition unchanged).
--   (3) gap asks for the READER_* reasons, as configuration rows in pipeline.field_gap_asks.
--   (4) the readings of the last field_check.report_window_hours (setting, 24) are recorded once at release, oldest first.
-- Replaces: the s1902 reader trigger body (absent on page only, courses by evidence id only)
-- Retires: nothing
-- G1: no job. G2: no new value (the backfill window is the existing setting). G3: no consumer object. Nothing dropped or deleted.

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'field_check_reader_tg_v1' and pronamespace = 'security'::regnamespace) <> '28e294c048065a1f7ab40b1398ff13e7' then
    raise exception 's1924: security.field_check_reader_tg_v1 is not the expected live body (CF-247 s1902)';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'field_check_apply_v1' and pronamespace = 'security'::regnamespace) <> '97090f379ae2834efd83822c0f2bed39' then
    raise exception 's1924: security.field_check_apply_v1 is not the expected live body (CF-247 s1902)';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'field_check_touch_v1' and pronamespace = 'security'::regnamespace) <> 'c47ffacca52ce26fcb8afe1a623c431b' then
    raise exception 's1924: security.field_check_touch_v1 is not the expected live body (CF-247 s1902)';
  end if;
end $$;

create index if not exists course_page_cycle_state_evidence_idx on pipeline.course_page_cycle_state (evidence_id) where evidence_id is not null;

create or replace function security.field_check_reader_record_v1(p_readings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1924: record what fields_v1 readings found for fees, intakes and English in the field check ledger.
-- p_readings: [{evidence_id, job_id, recorded_at, reader_build, fee_status, intake_status, english_read, year_presence}]
declare v_apply jsonb; v_touch jsonb; v_applied integer := 0; v_touched integer := 0;
begin
  if p_readings is null or jsonb_typeof(p_readings) <> 'array' or jsonb_array_length(p_readings) = 0 then
    return jsonb_build_object('applied', 0, 'touched', 0);
  end if;
  with rd as materialized (
    select x.evidence_id, x.job_id, x.recorded_at, x.reader_build, x.fee_status, x.intake_status, coalesce(x.english_read, false) english_read,
           case when jsonb_typeof(x.year_presence) = 'object' then x.year_presence end yp, e.source_url
      from jsonb_to_recordset(p_readings) x(evidence_id uuid, job_id uuid, recorded_at timestamptz, reader_build text, fee_status text,
                                            intake_status text, english_read boolean, year_presence jsonb)
      left join pipeline.evidence_artifacts e on e.id = x.evidence_id
     where x.evidence_id is not null and x.recorded_at is not null
  ), crs as (
    select rd.evidence_id, p.course_id from rd join pipeline.university_fetch_plans p
        on p.evidence_id = rd.evidence_id and p.kind = 'course' and p.course_id is not null
    union
    select rd.evidence_id, b.course_id from rd join pipeline.coverage_course_pages b on b.evidence_id = rd.evidence_id and b.status = 'bound'
    union
    select rd.evidence_id, s.course_id from rd join pipeline.course_page_cycle_state s on s.evidence_id = rd.evidence_id
    union
    select rd.evidence_id, b.course_id from rd join pipeline.coverage_course_pages b on b.url = rd.source_url and b.status = 'bound'
  ), k as materialized (
    select rd.*, crs.course_id, c.provider_id
      from rd join crs on crs.evidence_id = rd.evidence_id join catalogue.courses c on c.id = crs.course_id
  ), qk as materialized (
    select q.provider_id, q.job_id, security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id) ok
      from (select distinct k.provider_id, k.job_id from k where k.job_id is not null) q
  ), f as (
    select k.course_id, k.provider_id, k.evidence_id, k.job_id, k.recorded_at, k.reader_build,
           coalesce(case when pg_input_is_valid(k.yp->>'target_year', 'integer') then (k.yp->>'target_year')::integer end,
                    security.d74_reporting_year_v1()) reporting_year,
           v.field, v.status, v.absent, v.years
      from k join qk on qk.provider_id = k.provider_id and qk.job_id = k.job_id and qk.ok
     cross join lateral (values
        ('fees', k.fee_status, coalesce((k.yp->>'fees_absent')::boolean, false), coalesce(k.yp->'fee_years', '[]'::jsonb)),
        ('intakes', k.intake_status, coalesce((k.yp->>'intakes_absent')::boolean, false), coalesce(k.yp->'intake_years', '[]'::jsonb)),
        ('english', case when k.english_read then 'read' else 'no_english' end, false, '[]'::jsonb)) v(field, status, absent, years)
     where v.absent or (v.status is not null and v.status <> 'read')
  ), latest as (
    select distinct on (f.course_id, f.field, f.reporting_year) f.*
      from f order by f.course_id, f.field, f.reporting_year, f.recorded_at desc, f.evidence_id
  ), ex as (
    select latest.*, l.outcome old_outcome, l.last_checked_at old_checked_at,
           (l.course_id is null
            or (l.last_checked_at <= latest.recorded_at
                and (latest.absent or l.outcome not in ('new', 'changed', 'same')))) do_apply
      from latest left join pipeline.field_check_ledger l
        on l.course_id = latest.course_id and l.field = latest.field and l.reporting_year = latest.reporting_year
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'course_id', ex.course_id, 'field', ex.field, 'reporting_year', ex.reporting_year, 'provider_id', ex.provider_id,
           'evidence_id', ex.evidence_id,
           'outcome', case when ex.absent then 'absent_on_page' else 'held' end,
           'held_reason', case when not ex.absent then 'READER_' || upper(regexp_replace(ex.status, '[^A-Za-z0-9]+', '_', 'g')) end,
           'changed_by', 'engine', 'source_kind', 'reader_result', 'source_id', ex.job_id::text, 'checked_at', ex.recorded_at,
           'detail', jsonb_build_object('reader_status', ex.status, 'reader_build', ex.reader_build, 'reader_job', ex.job_id)
                     || case when ex.absent then jsonb_build_object('years_printed', ex.years,
                          'prints', case when jsonb_array_length(ex.years) = 0 then 'no year printed'
                                         else 'prints ' || (select string_agg(y, ', ') from jsonb_array_elements_text(ex.years) y) || ' only' end)
                        else '{}'::jsonb end)) filter (where ex.do_apply), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', ex.course_id, 'field', ex.field, 'reporting_year', ex.reporting_year,
                                               'checked_at', ex.recorded_at)) filter (where not ex.do_apply), '[]'::jsonb)
    into v_apply, v_touch
    from ex;
  v_applied := security.field_check_apply_v1(v_apply);
  v_touched := security.field_check_touch_v1(v_touch);
  return jsonb_build_object('applied', v_applied, 'touched', v_touched);
end
$function$;
revoke all on function security.field_check_reader_record_v1(jsonb) from public, anon, authenticated;
comment on function security.field_check_reader_record_v1(jsonb) is 'CF-247 s1924: records in the field check ledger what fields_v1 readings found for fees, intakes and English (reader status when D74 has nothing to judge; absent on page); never replaces a value outcome.';

create or replace function security.field_check_reader_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1924 (was s1902: absent on page only): every recorded fields_v1 reading is recorded in the field check ledger
begin
  begin
    perform security.field_check_reader_record_v1(jsonb_build_array(jsonb_build_object(
      'evidence_id', new.evidence_id, 'job_id', new.job_id, 'recorded_at', new.recorded_at, 'reader_build', new.reader_build,
      'fee_status', new.output->>'fee_status', 'intake_status', new.output->>'intake_status',
      'english_read', jsonb_typeof(new.output->'ielts') = 'object', 'year_presence', new.output->'year_presence')));
  exception when others then
    perform security.field_check_error_v1('reader_job_results', sqlstate, sqlerrm);
  end;
  return null;
end
$function$;

-- gap asks for the reader's own reasons (configuration rows; global, no university value)
insert into pipeline.field_gap_asks (reason_like, ask, sort)
select v.reason_like, v.ask, v.sort
  from (values
    ('READER\_NOT\_INTERNATIONAL\_VIEW', 'the international view of the page (its audience quote)', 30),
    ('READER\_NO\_PAGE\_YEAR', 'the line on the page that names the year', 30),
    ('READER\_YEAR\_CONFLICT', 'the line on the page that names the year', 30),
    ('READER\_NO\_%PATTERN', 'a reader pattern for this field in the university''s mapping (configuration)', 45),
    ('READER\_NO\_MATCH', 'the value''s wording on the page, for the university''s reader pattern', 45),
    ('READER\_NO\_ENGLISH', 'the English requirement on the course''s own page, or English wording for the university''s reader', 50),
    ('READER\_%', 'look at the reader status (see the reason)', 900)) v(reason_like, ask, sort)
 where not exists (select 1 from pipeline.field_gap_asks a where a.reason_like = v.reason_like);

-- the readings of the report window, once, oldest first, in chunks; a chunk whose ledger rows a live writer holds is tried again,
-- then left (those courses are recorded by their next reading), so the release never waits on a live lock
do $$
declare v_from timestamptz := now() - make_interval(hours => security.pipeline_num_v1('field_check.report_window_hours', 24)::integer);
        v_chunk jsonb; v_last timestamptz := '-infinity'; v_res jsonb; v_applied integer := 0; v_touched integer := 0; v_n integer;
        v_try integer; v_left integer := 0; v_lock text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '3s', true);  -- fixed: a one-off backfill never waits long on a live writer's row lock
  loop
    select jsonb_agg(jsonb_build_object(
             'evidence_id', r.evidence_id, 'job_id', r.job_id, 'recorded_at', r.recorded_at, 'reader_build', r.reader_build,
             'fee_status', r.output->>'fee_status', 'intake_status', r.output->>'intake_status',
             'english_read', jsonb_typeof(r.output->'ielts') = 'object', 'year_presence', r.output->'year_presence') order by r.recorded_at),
           max(r.recorded_at), count(*)
      into v_chunk, v_last, v_n
      from (select r.* from pipeline.reader_job_results r
             where r.route = 'fields_v1' and r.status = 'ok' and r.recorded_at >= v_from and r.recorded_at > v_last
             order by r.recorded_at limit 2000) r;  -- fixed: chunk size of a one-off backfill
    exit when coalesce(v_n, 0) = 0;
    v_res := null;
    for v_try in 1..3 loop  -- fixed: tries of a one-off backfill chunk
      begin
        v_res := security.field_check_reader_record_v1(v_chunk);
        exit;
      exception when lock_not_available then
        perform pg_sleep(1);
      end;
    end loop;
    if v_res is null then
      v_left := v_left + v_n;
    else
      v_applied := v_applied + (v_res->>'applied')::integer;
      v_touched := v_touched + (v_res->>'touched')::integer;
    end if;
  end loop;
  perform set_config('lock_timeout', v_lock, true);
  raise notice 's1924 backfill: applied %, touched %, readings left to their next reading %', v_applied, v_touched, v_left;
end $$;
