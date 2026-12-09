-- CF-247 v7.2 PR-D item D6 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT; PR-A item A10; Rule 0 item 8). Admin read only.
-- Course detail in the Admin shows, for every field of a course with no value, the outcome recorded for it (pipeline.course_field_absence):
-- the outcome's own label and meaning (pipeline.field_absence_classes), whether it is settled (a verified negative or a closure outcome of
-- A10) or still being worked on, the reason recorded, when it is due to be looked at again, and the source document it was read from
-- (pipeline.evidence_artifacts). Read only; signed Curator or higher, as the Admin's other course reads. New rows A10 adds (new outcome
-- classes, the reporting_year column) are shown as soon as they exist: the row is read as a whole. The two closure items A10 raises in Layer 4
-- (not offered; online only on its own page) are listed as under review while a person decides them (pipeline.enrichment_flags).
-- Guards: a new function only. G1: no job. G2: no operational value. G3: no consumer object (an Admin read, not in schema api or a website or
-- zoho read). No spend. Nothing is dropped or deleted.
-- Replaces: nothing (a new read)
-- Retires: nothing
create or replace function public.admin_course_field_outcomes_v1(p_course_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
-- PR-D D6: the recorded outcome of every field of one course that has no value
declare v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: Melbourne calendar day
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then  -- fixed: signed Curator or higher (read only)
    raise exception 'Signed Curator or higher required' using errcode = '42501';
  end if;
  if p_course_id is null then raise exception 'INVALID_INPUT: course id required' using errcode = '22023'; end if;
  return jsonb_build_object(
    'course_id', p_course_id,
    'outcomes', (select coalesce(jsonb_agg(o.v order by (o.v->>'settled')::boolean desc, o.v->>'field'), '[]'::jsonb) from (
                   select jsonb_build_object(
                     'field', a.field, 'outcome', a.absence_class, 'label', k.label, 'meaning', k.meaning,
                     'settled', (k.verified_negative or a.absence_class in ('not_published_for_year', 'not_offered', 'not_for_international')),  -- fixed: the closure outcome codes of PR-A A10
                     'year', coalesce(nullif(to_jsonb(a)->>'reporting_year', '')::int, nullif(to_jsonb(a)->>'year', '')::int,
                                      case when a.absence_class = 'not_published_for_year'
                                           then extract(year from v_today)::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int end),
                     'reason', a.reason, 'confidence', a.confidence, 'recorded_at', a.classified_at, 'next_eligible_at', a.next_eligible_at,
                     'evidence_id', a.evidence_id, 'source_url', e.source_url, 'captured_at', e.captured_at) v
                     from pipeline.course_field_absence a join pipeline.field_absence_classes k on k.code = a.absence_class
                     left join pipeline.evidence_artifacts e on e.id = a.evidence_id
                    where a.course_id = p_course_id and a.resolved_at is null
                   union all
                   -- the closure items PR-A A10 raises in Layer 4 for a person (not offered; online only on its own page), while they wait
                   select jsonb_build_object('field', x.field, 'outcome', x.reason_code, 'label', null, 'meaning', null, 'settled', false, 'under_review', true,
                     'reason', x.reason, 'recorded_at', x.flagged_at, 'flag_id', x.id, 'source_url', coalesce(x.evidence->>'source_url', x.evidence->>'url')) v
                     from pipeline.enrichment_flags x
                    where x.entity = 'course' and x.entity_key = p_course_id::text and x.state = 'raised'
                      and x.reason_code in ('not_offered', 'online_only_own_page')) o));  -- fixed: the closure item codes of PR-A A10
end
$function$;

comment on function public.admin_course_field_outcomes_v1(uuid) is 'PR-D D6 (9 Dec 2026): the recorded outcome of every field of one course with no value, with its label, reason and source document. Admin Course detail. Curator or higher; read only.';
revoke all on function public.admin_course_field_outcomes_v1(uuid) from public, anon;
grant execute on function public.admin_course_field_outcomes_v1(uuid) to authenticated;

-- G2: the setting's used_by line names its new reader (no value changes)
update pipeline.platform_toolset_settings
   set used_by = used_by || ', public.admin_course_field_outcomes_v1 (PR-D D6)'
 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead' and used_by not like '%admin_course_field_outcomes_v1%';
