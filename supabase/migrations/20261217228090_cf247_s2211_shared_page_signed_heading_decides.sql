-- CF-247 s2211 Binding-SharedPageOwnCode, fix (approved by the Platform Admin by name, 26 Dec 2026; COORD-S1 release 292 §2, main-green-fix; HOLDs
-- SS-Programme-Control 27 Dec 12:16 and S1-Acceptance 12:34). Generic engine; no university, address, course code, title or pattern in this file.
-- The shared-address own-code pass (migration 20261217228070) accepted the page row's heading (pipeline.coverage_course_pages candidates h1) whenever
-- the signed copy's own page_text_v1 headings did not all equal the title, so a coverage row could outvote a signed heading that names another
-- course. From this release the signed copy decides: when its newest page_text_v1 read of the same bytes has any level-1 heading, those headings
-- alone decide (all equal to the title, or the page stays shared_page). The page row is read only when that signed read has no level-1 heading.
-- Everything else in the check is unchanged (the label list, the one-code test, the address-only condition, the order before the shared refusal).
-- security.course_page_check_v1 is patched in place on its live body (read live 27 Dec 2026 13:3x AEDT, md5 bdc70d39 = 20261217228070's result).
-- Service only, as before. G3 untouched (the check is not a consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects.
-- Spend: none.
-- Replaces: security.course_page_check_v1 body (s2211 form, md5 bdc70d39; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2211-binding-shared-page-own-code-contract.spec.mjs; rolled-back database test supabase/tests/s2211_binding_shared_page_own_code.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure)) <> 'bdc70d398a94207a569c8e47f2b0baab' then
    raise exception 's2211 fix pre-check: the live course page check is not the body this replaces'; end if;
end $pre$;

do $m$
declare
  v_def text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
  a1 text := '            or exists (select 1 from pipeline.coverage_course_pages g
';
  n1 text := '            -- CF-247 s2211 release 292 section 2: the page row is read only when the signed copy has no level-1 heading; a signed heading that
            -- names another title keeps the page shared, and a coverage row never outvotes it
            or (not exists (select 1
                              from (select ptx.output -> ''headings'' hs from pipeline.reader_job_results ptx join pipeline.evidence_artifacts pe on pe.id = ptx.evidence_id
                                     where ptx.evidence_id = pp.printed_evidence and ptx.route = ''page_text_v1'' and ptx.status = ''ok''
                                       and ptx.evidence_sha256 = pe.content_hash and jsonb_typeof(ptx.output -> ''headings'') = ''array''
                                     order by ptx.recorded_at desc limit 1) ph, jsonb_array_elements(ph.hs) hd
                             where hd->>''level'' = ''1'' and nullif(btrim(hd->>''text''), '''') is not null)
                and exists (select 1 from pipeline.coverage_course_pages g
';
  a2 text := 'security.course_title_key(g.candidates->>''h1'') = t.tk))) shared_own_code,
';
  n2 text := 'security.course_title_key(g.candidates->>''h1'') = t.tk)))) shared_own_code,
';
begin
  if (length(v_def) - length(replace(v_def, a1, ''))) / length(a1) <> 1 or (length(v_def) - length(replace(v_def, a2, ''))) / length(a2) <> 1 then
    raise exception 's2211 fix: an anchor is not found exactly once in the live check'; end if;
  execute replace(replace(v_def, a1, n1), a2, n2);
end $m$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
begin
  if position('or (not exists (select 1' in d) = 0 or position('= t.tk)))) shared_own_code,' in d) = 0 then
    raise exception 's2211 fix read-back: the page row is not limited to a signed copy with no level-1 heading'; end if;
  if position('when ev.shared and ev.shared_own_code then array[''pass'', ''shared_address_own_code''' in d) = 0
     or position('and jsonb_typeof(pp.printed_label_codes) = ''array''' in d) = 0 or position('(sh.n_other < s.min_other' in d) = 0 then
    raise exception 's2211 fix read-back: an earlier part of the pass was lost'; end if;
  if position('printed_own_code' in d) = 0 or position('exception_shared_page' in d) = 0 then raise exception 's2211 fix read-back: an earlier rule was lost'; end if;
end $rb$;
