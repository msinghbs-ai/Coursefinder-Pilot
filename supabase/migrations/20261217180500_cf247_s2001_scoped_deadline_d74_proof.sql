-- CF-247 s2001 Engine-IntakeScopedDeadline, part 2 (Platform Admin approval by name, PC-MEL-DEADLINE-20261217, admin #3471; delivery instruction
-- 17 Dec 2026 23:13 AEDT: "the 66 deadlines" processed now).
-- Fault: s1996 reads each application round as its own candidate, but D74's own proof (security.d74_deadline_proofs_v1) reads only the page's one
--   closing_date. The equivalence gate therefore compares every round with nothing (unequal) and, its scope being the build, withholds deadline
--   candidates; the fallback, D74's own proof, holds every round's page (its one unscoped date is held or too far before a start). No round can be admitted.
-- Change: security.d74_deadline_proofs_v1 (guarded replacement) judges each round the container read (output d74_proof rows, field deadline, ordinal 2 and
--   on) with D74's own checks: the quote printed on the stored page (gdam_printed_v1), the date printed in the quote in one of the university's
--   intakes.date_formats, the binding, the view, the lock, then s1996's intake binding (the one active intake of the round's year and month, before its
--   start, within d74.deadline_max_days_before_start). Where the university sets intakes.deadline_due_phrases its unscoped date is held
--   (DEADLINE_NOT_SCOPED_TO_INTAKE). Row numbers as s1996 (ordinal*1000+n). A university without due phrases is judged exactly as before.
-- Measured live (read-only, job 40e67153): D74's own proof and the candidate proof are equal on all 65 rows.
-- Unchanged: the candidate proof, the equivalence gate and its settings, the writer, the batch, locks, Layer 4. No job, schedule, spend or catalogue value.
-- Replaces: security.d74_deadline_proofs_v1(uuid, uuid, integer) (ea57537db8fe483d3a68ca81e06dc4b8, guarded replacement)
-- Retires: nothing
do $g$
begin
  if md5(pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'ea57537db8fe483d3a68ca81e06dc4b8' then
    raise exception 's2001: security.d74_deadline_proofs_v1 is not the expected body'; end if;
end $g$;

create or replace function security.d74_deadline_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 language sql stable security definer set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
           -- CF-247 s2001: the university reads application rounds (s1996 due phrases), so an unscoped date is held and each round is judged on its own
           coalesce(jsonb_array_length(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)) = 'array'
                                            then security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null) end), 0) > 0 scoped_config
  ), cp as (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p
  ), pages as (
    select p.evidence_id, p.course_id, p.content_hash, p.storage_path, p.evidence_sha256, p.source_url, p.bound, p.output, p.printed,
           p.output#>>'{closing_date,quote}' quote,
           case when pg_input_is_valid(p.output#>>'{closing_date,date}', 'date') then (p.output#>>'{closing_date,date}')::date end read_date,
           null::int ord0, null::int scoped_month, null::int scoped_year
      from cp p
     where jsonb_typeof(p.output->'closing_date') = 'object'
    union all
    -- CF-247 s2001 (Engine-IntakeScopedDeadline, admin #3471): each application round the container read (s1996), judged here by D74's own checks
    select p.evidence_id, p.course_id, p.content_hash, p.storage_path, p.evidence_sha256, p.source_url, p.bound, p.output, p.printed,
           s.r#>>'{fact,quote}',
           case when pg_input_is_valid(s.r#>>'{fact,date}', 'date') then (s.r#>>'{fact,date}')::date end,
           (s.r->>'ordinal')::int,
           case when coalesce(s.r#>>'{fact,intake_month}', '') ~ '^[0-9]{1,2}$' and coalesce(s.r#>>'{fact,intake_year}', '') ~ '^[0-9]{4}$'
                then (s.r#>>'{fact,intake_month}')::int end,
           case when coalesce(s.r#>>'{fact,intake_year}', '') ~ '^[0-9]{4}$' then (s.r#>>'{fact,intake_year}')::int end
      from cp p
      cross join lateral jsonb_array_elements(case when jsonb_typeof(p.output#>'{d74_proof,rows}') = 'array' then p.output#>'{d74_proof,rows}' else '[]'::jsonb end) d
      cross join lateral jsonb_array_elements(case when d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' then d->'rows' else '[]'::jsonb end) s(r)
     where coalesce(s.r->>'ordinal', '') ~ '^[0-9]{1,4}$' and (s.r->>'ordinal')::int >= 2
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start,
           sc.ids scoped_ids, sc.start_date scoped_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
      left join lateral (select array_agg(i.id order by i.id) ids, min(i.start_date) start_date from catalogue.course_intakes i
                          where pg.scoped_month is not null and i.course_id = pg.course_id and i.status = 'active' and i.intake_year = pg.scoped_year
                            and i.start_date is not null and extract(month from i.start_date)::int = pg.scoped_month) sc on true
  )
  select t.evidence_id, case when t.ord0 is null then x.ord else t.ord0::bigint * 1000 + x.ord end, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, t.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when t.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when t.printed is null or not coalesce(security.gdam_printed_v1(t.printed, t.quote), false) then 'QUOTE_NOT_ON_PAGE'
      when not exists (select from jsonb_array_elements_text(case when jsonb_typeof(cfg.date_formats) = 'array' then cfg.date_formats else '[]'::jsonb end) fmt
                        where coalesce(security.gdam_printed_v1(t.quote, to_char(t.read_date, fmt)), false)) then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      -- CF-247 s2001: as s1996's candidate proof
      when t.ord0 is null and cfg.scoped_config then 'DEADLINE_NOT_SCOPED_TO_INTAKE'
      when t.ord0 is not null and t.scoped_month is null then 'DEADLINE_DATE_INVALID'
      when t.ord0 is not null and t.scoped_year is distinct from p_year then 'DEADLINE_INTAKE_YEAR_NOT_TARGET'
      when t.ord0 is not null and coalesce(cardinality(t.scoped_ids), 0) = 0 then 'DEADLINE_INTAKE_NOT_HELD'
      when t.ord0 is not null and cardinality(t.scoped_ids) > 1 then 'DEADLINE_INTAKE_AMBIGUOUS'
      when t.ord0 is not null and t.read_date >= t.scoped_start then 'DEADLINE_NOT_BEFORE_START'
      when t.ord0 is not null and t.scoped_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when t.ord0 is null and t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.ord0 is null and t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.ord0 is null and t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t cross join cfg
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(case when t.ord0 is null then t.intake_ids when cardinality(t.scoped_ids) = 1 then t.scoped_ids end,
                                             array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, 2
$function$;

do $rb$
begin
  if pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure) !~ 'CF-247 s2001' then raise exception 's2001 read-back'; end if;
end $rb$;
