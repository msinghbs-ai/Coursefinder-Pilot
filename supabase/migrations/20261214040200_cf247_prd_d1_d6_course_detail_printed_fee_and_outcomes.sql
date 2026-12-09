-- CF-247 v7.2 PR-D items D1 and D6 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT). Portal reads only.
-- D1, fees kept as printed (PR-A item A5; Portal feedback decision 9 Dec 2026: "a semester-only fee is shown as printed ('per semester'),
--   never converted"). Each fee line in Course details also sends printed_amount, printed_period and printed_period_phrase. They are read from
--   the fee row as a whole (to_jsonb), so this read works before PR-A adds those columns (null) and shows them as soon as it does; nothing here
--   depends on their being present. The existing basis column is sent as before, so a row stored with its period in basis shows it too.
-- D6, closure outcomes (PR-A item A10; Rule 0 item 8: one recorded outcome for every course and field). Course details sends field_outcomes:
--   each open outcome recorded for a field of the course (pipeline.course_field_absence), with the outcome's own label
--   (pipeline.field_absence_classes), the year it is about, the source document it was read from (pipeline.evidence_artifacts) and when it was
--   recorded. Only settled outcomes are sent: an outcome class the platform marks as a verified negative, or one of the closure outcomes A10
--   records (not published for the year, not offered, not for international students). Work still in progress (evidence pending, page still
--   to be found, identity not yet proved) is never shown to a counsellor. The year of a "not published for the year" outcome is the row's own
--   reporting year (PR-A A10 adds pipeline.course_field_absence.reporting_year) when it holds one, otherwise the reporting year (this Melbourne
--   year plus the pipeline setting d74.intake_reporting_year_ahead). The two closure items A10 raises in Layer 4 for a person (not offered:
--   missing from both the university's year list and its course finder; online only on its own page) are sent too, marked under review,
--   from the raised flag (pipeline.enrichment_flags), while a person decides them.
-- Guards: the live body is md5-checked first and each edit must be found exactly once. G1: no job. G2: the reporting year comes from the
-- existing setting. G3: no consumer object (Portal reads only; Website v2 and v3 untouched). No spend. Nothing is dropped or deleted.
-- Replaces: portal.course_detail_v1 (prosrc md5 5612c0c2e14fe5ef370775b5db742cbd): fees gain the printed amount and period; field_outcomes added
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_def text;
  v_old1 constant text := $o$               'last_checked', f.last_verified_at)$o$;
  v_rep1 constant text := $n$               'last_checked', f.last_verified_at,
               'printed_amount', to_jsonb(f)->'printed_amount', 'printed_period', to_jsonb(f)->'printed_period',
               'printed_period_phrase', to_jsonb(f)->'printed_period_phrase')  /* PR-D D1: fees as printed (PR-A A5 columns, null until they exist) */$n$;
  v_old2 constant text := $o$    'last_checked', r.last_verified_at,
    'details_built_at', r.generated_at,$o$;
  v_rep2 constant text := $n$    'field_outcomes', (select coalesce(jsonb_agg(o.v order by o.v->>'field', o.v->>'outcome'), '[]'::jsonb) from (
                          select jsonb_build_object('field', a.field, 'outcome', a.absence_class, 'label', k.label,
                            'year', coalesce(nullif(to_jsonb(a)->>'reporting_year', '')::int, nullif(to_jsonb(a)->>'year', '')::int,
                                             case when a.absence_class = 'not_published_for_year'
                                                  then extract(year from v_today)::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int end),
                            'source_url', e.source_url, 'recorded_at', a.classified_at) v
                            from pipeline.course_field_absence a join pipeline.field_absence_classes k on k.code = a.absence_class
                            left join pipeline.evidence_artifacts e on e.id = a.evidence_id
                           where a.course_id = r.id and a.resolved_at is null and k.active
                             and (k.verified_negative or a.absence_class in ('not_published_for_year', 'not_offered', 'not_for_international'))
                          union all
                          select jsonb_build_object('field', x.field, 'outcome', x.reason_code, 'label', null, 'under_review', true,
                            'source_url', coalesce(x.evidence->>'source_url', x.evidence->>'url'), 'recorded_at', x.flagged_at) v
                            from pipeline.enrichment_flags x
                           where x.entity = 'course' and x.entity_key = r.id::text and x.state = 'raised'
                             and x.reason_code in ('not_offered', 'online_only_own_page')) o),  /* PR-D D6: settled outcomes, and the two Layer 4 closure items under review (fixed: the closure outcome codes of PR-A A10) */
    'last_checked', r.last_verified_at,
    'details_built_at', r.generated_at,$n$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure) <> '5612c0c2e14fe5ef370775b5db742cbd' then
    raise exception 'PR-D D1/D6: portal.course_detail_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('portal.course_detail_v1(uuid)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1 then raise exception 'PR-D D1: edit point not found exactly once'; end if;
  if (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 then raise exception 'PR-D D6: edit point not found exactly once'; end if;
  execute replace(replace(v_def, v_old1, v_rep1), v_old2, v_rep2);
  if (select prosrc from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure) not like '%''printed_period_phrase''%'
     or (select prosrc from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure) not like '%''field_outcomes''%' then
    raise exception 'PR-D D1/D6: edit not applied';
  end if;
end
$do$;

-- G2: the setting's used_by line names its new reader (no value changes)
update pipeline.platform_toolset_settings
   set used_by = used_by || ', portal.course_detail_v1 (PR-D D6: the year of a fee not yet published)'
 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead' and used_by not like '%portal.course_detail_v1%';
