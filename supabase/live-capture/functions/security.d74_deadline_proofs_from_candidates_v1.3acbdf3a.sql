CREATE OR REPLACE FUNCTION security.d74_deadline_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with pages as (
    select p.*, (p.cand).quote quote, (p.cand).checks ck,
           case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date
      from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'deadline', p_year) p
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
  )
  select t.evidence_id, x.ord, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when (t.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (t.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when not t.printed_exists or (t.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (t.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      when t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(t.intake_ids, array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, x.ord
$function$
