-- CF-247 s2211 Binding-SharedPageOwnCode (approved by the Platform Admin by name, 26 Dec 2026 about 08:00; COORD-S1 release 263 §2 as corrected by
-- release 264 §1, with release 240 §3 and release 285 §1; order release 285 §2). Generic engine; no university, address, course code, title or pattern in this file.
-- A course page whose address matches binding.shared_page_patterns was refused as a shared page even when the page is plainly the course's own: its
-- newest signed read (fields_v1) prints exactly one course code, this course's own, under a heading (h1) equal to its title. Such a page is not a
-- shared page, whatever the address pattern says. Kept as before:
--   * a page shared because other courses are bound to it (binding.shared_page_min_other_courses or more) stays shared;
--   * a page printing two codes stays shared (release 240 §3), even two codes of the same title or two of this course's own registrations;
--   * a page with no readable heading, or a heading not equal to the course title (security.course_title_key), stays shared;
--   * every check before the shared-page step (another provider, search or listing address, older handbook year, audience view) still refuses first.
-- The 45 identity-exception lines already live are not changed (binding.identity_exceptions untouched).
-- Release 285 §1 with release 288 §1 (27 Dec 2026): only a reading that lists every code-shaped token in each CRICOS label's window counts (fields_v1
-- output cricos_label_list, an array, written by the reader from this release's ondemand.ts once the reader container carries it), and only when it
-- holds exactly one code: any second token of the course-code shape in a label's window means "not one code", whatever stands between. The shape is
-- the mapping's identity key identity.cricos_code_forms; no join word is in code. cricos_codes and cricos (the first code) read as before. An older
-- reading has no such list, so it never passes here, and the page stays shared as before. The heading comes from the same signed
-- copy as the codes (that copy's own page_text_v1 level-1 headings, or the page row recorded for that copy), never from another read of the address.
-- security.course_page_check_v1 is patched in place on its live body (read live 27 Dec 2026 09:2x, md5 ce873879): the printed-codes read also returns its
-- copy and whether it lists every code of a label, one new evidence column (shared_own_code), one decision line before the shared-page refusal (pass,
-- rule shared_address_own_code), and the column in the answer's checks. Same signature.
-- Service only, as before. G3 untouched (the check is not a consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects.
-- Spend: none.
-- Replaces: security.course_page_check_v1 body (s2153 form, md5 ce873879; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2211-binding-shared-page-own-code-contract.spec.mjs; rolled-back database test supabase/tests/s2211_binding_shared_page_own_code.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure)) <> 'ce873879647961a5005026f9ca369c85' then
    raise exception 's2211 pre-check: the live course page check is not the body this replaces'; end if;
end $pre$;

-- The check is patched in place on its live definition (as s2153 did), so the body is not restated here; the md5 pre-check above pins it.
do $m$
declare
  v_def text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
  v_new text;
  a1 text := '      (exists (select 1 from s, jsonb_array_elements_text(s.sp) e where t.path ~* e) or sh.n_other >= s.min_other) shared,
';
  n1 text := '      -- CF-247 s2211 Binding-SharedPageOwnCode (Platform Admin approval by name, 26 Dec 2026; COORD-S1 release 263 §2 as corrected by release 264 §1):
      -- a page shared only by its address (binding.shared_page_patterns; fewer other courses bound to it than binding.shared_page_min_other_courses)
      -- whose newest signed read prints exactly one course code, this course''s own, under a heading (h1) equal to its title (security.course_title_key)
      -- is not a shared page. A page printing two codes stays shared (release 240 §3), whoever''s they are.
      (sh.n_other < s.min_other
       and jsonb_typeof(pp.printed_label_codes) = ''array''
       and (select count(distinct lower(btrim(x #>> ''{}''))) from jsonb_array_elements(pp.printed_label_codes) x
             where jsonb_typeof(x) = ''string'' and btrim(x #>> ''{}'') <> '''') = 1
       and not exists (select 1 from jsonb_array_elements(pp.printed_label_codes) x
                        where jsonb_typeof(x) is distinct from ''string'' or btrim(x #>> ''{}'') = ''''
                           or not coalesce(lower(btrim(x #>> ''{}'')) = any (k.own || k.cricos), false))
       -- release 285 §1: the heading is the same signed copy''s own: its newest page_text_v1 read of the same bytes, whose level-1 headings are all
       -- equal to the title (at least one), or else the page row recorded for that copy
       and (coalesce((select bool_and(security.course_title_key(hd->>''text'') = t.tk) and count(*) > 0
                        from (select ptx.output -> ''headings'' hs from pipeline.reader_job_results ptx join pipeline.evidence_artifacts pe on pe.id = ptx.evidence_id
                               where ptx.evidence_id = pp.printed_evidence and ptx.route = ''page_text_v1'' and ptx.status = ''ok''
                                 and ptx.evidence_sha256 = pe.content_hash and jsonb_typeof(ptx.output -> ''headings'') = ''array''
                               order by ptx.recorded_at desc limit 1) ph, jsonb_array_elements(ph.hs) hd
                       where hd->>''level'' = ''1'' and nullif(btrim(hd->>''text''), '''') is not null), false)
            or exists (select 1 from pipeline.coverage_course_pages g
                        where g.provider_id = t.provider_id and g.read_status = ''read'' and g.evidence_id = pp.printed_evidence
                          and nullif(btrim(g.candidates->>''h1''), '''') is not null and security.course_title_key(g.candidates->>''h1'') = t.tk))) shared_own_code,
';
  a2 text := '        when ev.shared then array[''refuse'', ''shared_page'',';
  n2 text := '        -- CF-247 s2211 Binding-SharedPageOwnCode: shared only by its address, yet it prints exactly this course''s own code under a heading equal to its title
        when ev.shared and ev.shared_own_code then array[''pass'', ''shared_address_own_code'', ''the address looks like a shared page, but the newest signed read prints exactly one course code, this course''''s own, under a heading equal to its title'']
';
  a3 text := '''printed_own'', v.printed_own, ''printed_codes''';
  a4 text := '    select z.codes printed_codes
';
  r4 text := '    select z.codes printed_codes, z.ev_id printed_evidence, z.label_codes printed_label_codes
';
  a5 text := '        select r.output -> ''cricos_codes'' codes
';
  r5 text := '        select r.output -> ''cricos_codes'' codes, e.id ev_id, case when jsonb_typeof(r.output -> ''cricos_label_list'') = ''array'' then r.output -> ''cricos_label_list'' end label_codes
';
  r3 text := '''printed_own'', v.printed_own, ''shared_own_code'', v.shared_own_code, ''printed_codes''';
begin
  if (length(v_def) - length(replace(v_def, a1, ''))) / length(a1) <> 1 or (length(v_def) - length(replace(v_def, a2, ''))) / length(a2) <> 1
     or (length(v_def) - length(replace(v_def, a3, ''))) / length(a3) <> 1 or (length(v_def) - length(replace(v_def, a4, ''))) / length(a4) <> 1
     or (length(v_def) - length(replace(v_def, a5, ''))) / length(a5) <> 1 then
    raise exception 's2211: an anchor is not found exactly once in the live check'; end if;
  v_new := replace(replace(replace(replace(replace(v_def, a1, a1 || n1), a2, n2 || a2), a3, r3), a4, r4), a5, r5);
  execute v_new;
end $m$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
begin
  if position('when ev.shared and ev.shared_own_code then array[''pass'', ''shared_address_own_code''' in d) = 0 then
    raise exception 's2211 read-back: the shared-address own-code pass is missing'; end if;
  if position('(sh.n_other < s.min_other' in d) = 0 or position('security.course_title_key(g.candidates->>''h1'') = t.tk' in d) = 0 then
    raise exception 's2211 read-back: the pass is not limited to an address-only shared page with a heading equal to the title'; end if;
  if position('when ev.shared then array[''refuse'', ''shared_page''' in d) < position('when ev.shared and ev.shared_own_code then' in d) then
    raise exception 's2211 read-back: the pass does not come before the shared-page refusal'; end if;
  if position('and jsonb_typeof(pp.printed_label_codes) = ''array''' in d) = 0 or position('g.evidence_id = pp.printed_evidence' in d) = 0
     or position('where ptx.evidence_id = pp.printed_evidence and ptx.route = ''page_text_v1''' in d) = 0
     or position('z.ev_id printed_evidence, z.label_codes printed_label_codes' in d) = 0 then
    raise exception 's2211 read-back: the pass does not require a label-list reading and a heading from the same copy'; end if;
  if position('printed_own_code' in d) = 0 or position('exception_shared_page' in d) = 0 then raise exception 's2211 read-back: an earlier rule was lost'; end if;
end $rb$;
