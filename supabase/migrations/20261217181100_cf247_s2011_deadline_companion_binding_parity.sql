-- CF-247 s2011 Engine-DeadlineCompanionBindingParity (Platform Admin approval by name, 18 Dec 2026 08:09).
-- Fault (measured live, Melbourne 065396D, job 40e67153 row 2001): the intake is admitted through the candidate route, which binds a configured application
--   companion page by its stored copy (s1988, s1994), but the proof-source gate is not clean, so D74's own deadline proof decides, and it knows only the
--   official course page: OFFICIAL_COURSE_BINDING_MISSING. The same page can never carry the intake's closing date.
-- Change:
--   1. security.d74_deadline_companion_bound_v1(provider, evidence, source_url, course): exactly the candidate route's companion binding, narrowed to a
--      printed code: the course keeps its active official link, the address matches one of the university's configured intakes.companion_pages, and the
--      stored copy's identity names this one course by its printed CRICOS code (basis cricos_code). No title fallback and no wider pattern.
--   2. security.d74_deadline_proofs_v1 (guarded edit): such a page is bound. Every other check (hash, domestic view, international view, date, scope,
--      start month, quote, filled) is unchanged, and an official-page row is judged exactly as before.
-- Measured before release: two keys are newly unblocked (065396D and 020385A, both job 40e67153); the batch skips rows already judged on a job, so
--   nothing is re-written without a fresh read.
-- No catalogue value, job, schedule or spend.
-- Replaces: security.d74_deadline_proofs_v1(uuid, uuid, integer) (986ed5c4cae14cf18e0005fb645933ce, guarded edit)
-- Retires: nothing
create or replace function security.d74_deadline_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2011: the candidate route's companion binding (s1994) for D74's own deadline proof, printed code only
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.stored_copy_identity_v1(p_provider, p_evidence) s where s.course_id = p_course and s.basis = 'cricos_code')
$f$;
revoke all on function security.d74_deadline_companion_bound_v1(uuid, uuid, text, uuid) from public, anon, authenticated;
comment on function security.d74_deadline_companion_bound_v1(uuid, uuid, text, uuid) is 'CF-247 s2011: the candidate route''s configured application companion binding (printed CRICOS code, active official link) for D74''s own deadline proof.';

do $e$
declare d text; a text := $a$      when t.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'$a$;
  b text := $b$      when t.bound is distinct from true and not security.d74_deadline_companion_bound_v1(p_provider, t.evidence_id, t.source_url, t.course_id) then 'OFFICIAL_COURSE_BINDING_MISSING'  -- CF-247 s2011$b$;
begin
  if md5(pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '986ed5c4cae14cf18e0005fb645933ce' then
    raise exception 's2011: security.d74_deadline_proofs_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure), chr(13), '');
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2011: anchor not found once'; end if;
  execute replace(d, a, b);
end $e$;

do $r$
begin
  if position('d74_deadline_companion_bound_v1(p_provider, t.evidence_id, t.source_url, t.course_id)' in pg_get_functiondef('security.d74_deadline_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's2011 read-back: the companion binding is not in D74''s deadline proof'; end if;
end $r$;
