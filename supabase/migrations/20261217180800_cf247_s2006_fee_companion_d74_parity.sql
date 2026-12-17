-- CF-247 s2006: completes the approved fee companion package (#3475, scoped Melbourne fee companion; Engine-FeeFirstYearBasisIntegrity, Platform Admin
-- approval by name 17 Dec 2026 23:13) for D74's own proof (PC-V743-AU53-10 E1).
-- Fault (measured live, job 69983e46, read under the active fees module): the reader reads 120886C AUD 50,720 and 121224M AUD 33,376 "Indicative first
--   year fee" from the courses' own international fee pages. The candidate proof binds these companion pages (s1997), but the equivalence gate is not
--   clean on the current build, so D74's own proof (security.d74_fee_proofs_v2) decides, and it knows only the official course page:
--   OFFICIAL_COURSE_BINDING_MISSING. The same pages can never be admitted.
-- Change:
--   1. security.d74_fee_companion_bound_v1(provider, evidence, source_url, course): s1997's companion binding as one helper: the course has an active
--      official page, the address matches one of the university's fees.companion_pages, and the stored copy's identity proves that one course.
--   2. security.d74_fee_proofs_v2 (guarded edit): a page bound only as a companion is bound; its amount is proved first-year only by first-year wording
--      (security.d74_fee_first_year_v1, s2000), otherwise FEE_BASIS_UNPROVED; first-year wording proves the basis in place of the annual basis words and
--      the period returned is first_year, never annual. Every other check (hash, domestic view, international view, year, quote on page, AUD, band,
--      filled, supersede, locks via the writer) is unchanged, and an official-page row is judged exactly as before.
-- No catalogue value, job, schedule or spend.
-- Replaces: security.d74_fee_proofs_v2(uuid, uuid, integer) (36666a31147ec5200dd61abf4cd38d16, guarded edit)
-- Retires: nothing
create or replace function security.d74_fee_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2006: s1997's fee companion binding (the candidate proof's rule) for D74's own proof
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.stored_copy_identity_v1(p_provider, p_evidence) s where s.course_id = p_course)
$f$;
revoke all on function security.d74_fee_companion_bound_v1(uuid, uuid, text, uuid) from public, anon, authenticated;
comment on function security.d74_fee_companion_bound_v1(uuid, uuid, text, uuid) is 'CF-247 s2006: s1997 fee companion binding (configured companion page, the course''s active official page, stored-copy identity) for D74''s own fee proof.';

do $e$
declare d text; edits text[][] := array[
  array[$o$      p.output#>>'{fee,period_quote}' fee_period_quote
    from security.d74_course_pages_v1(p_provider,p_job) p$o$,
        $n$      p.output#>>'{fee,period_quote}' fee_period_quote,
      -- CF-247 s2006: the course's own fee page, configured as a companion (s1997), proving the same one course
      (p.bound is distinct from true and security.d74_fee_companion_bound_v1(p_provider, p.evidence_id, p.source_url, p.course_id)) companion
    from security.d74_course_pages_v1(p_provider,p_job) p$n$],
  array[$o$      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'$o$,
        $n$      when f.bound is distinct from true and not f.companion then 'OFFICIAL_COURSE_BINDING_MISSING'$n$],
  array[$o$      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'$o$,
        $n$      -- CF-247 s2006: a companion amount is first-year by its own wording (s1997, s2000), or it is held
      when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'$n$],
  array[$o$      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)$o$,
        $n$      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not security.d74_fee_first_year_v1(p_provider, f.quote)  -- CF-247 s2006: first-year wording proves a first-year basis$n$],
  array[$o$    f.fee_period_read
  from fees f cross join cfg$o$,
        $n$    -- CF-247 s2006: a stated first-year fee is first_year, never annual
    case when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and security.d74_fee_first_year_v1(p_provider, f.quote)
         then 'first_year' else f.fee_period_read end
  from fees f cross join cfg$n$]];
  i int;
begin
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> '36666a31147ec5200dd61abf4cd38d16' then
    raise exception 's2006: security.d74_fee_proofs_v2 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(edits, 1) loop
    if (length(d) - length(replace(d, edits[i][1], ''))) / length(edits[i][1]) <> 1 then raise exception 's2006: anchor % not found once', i; end if;
    d := replace(d, edits[i][1], edits[i][2]);
  end loop;
  execute d;
end $e$;

do $rb$
begin
  if (length(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure))
      - length(replace(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure), 'CF-247 s2006', ''))) / length('CF-247 s2006') <> 4 then
    raise exception 's2006 read-back'; end if;
end $rb$;
