-- PROPOSED, not a migration (S2-Build-Tests to S1-Build, release 176; Untether-Equivalence, GATE-03). S1-Build numbers and writes the migration.
-- Why: GATE-03 asks that a suspended course fails with a specific reason. Today the page of a course that is not active is resolved to no course, so
-- its start row says OFFICIAL_COURSE_BINDING_MISSING, which sends someone to look for a link that is not missing.
-- What: when the page resolves to no course and its printed registration belongs to exactly one course of this university that is not active, the
-- reason is COURSE_ and that course's lifecycle state (COURSE_SUSPENDED, COURSE_INACTIVE, COURSE_ARCHIVED). Nothing that passes or fails changes.
-- For S1-Build to settle: security.d74_* text is part of the D74 build key; the sibling proof functions (fees, English, deadlines, duration and the
-- candidate path) give the same reason today and would take the same change; the new reasons need rows in the admission reason catalogue (s1947).
create or replace function security.d74_inactive_course_reason_v1(p_provider uuid, p_printed_code text)
returns text language sql stable security definer set search_path = '' as $function$
  select 'COURSE_' || upper(min(c.lifecycle_status))
    from catalogue.course_registrations cr
    join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
   where nullif(btrim(p_printed_code), '') is not null and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(p_printed_code))
  having count(distinct c.id) = 1 and bool_and(c.lifecycle_status <> 'active')
$function$;
revoke all on function security.d74_inactive_course_reason_v1(uuid, text) from public;

do $patch$
declare
  v_def text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid, uuid, integer)'::regprocedure);
  v_old text := 'when r.bound is distinct from true then ''OFFICIAL_COURSE_BINDING_MISSING''';
  v_new text := 'when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider,r.output->>''cricos'') end,''OFFICIAL_COURSE_BINDING_MISSING'')';
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 'd74_intake_proofs_v1 is not the expected text'; end if;
  execute replace(v_def, v_old, v_new);
end $patch$;
