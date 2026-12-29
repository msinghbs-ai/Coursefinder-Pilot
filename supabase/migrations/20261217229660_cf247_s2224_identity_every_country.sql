-- CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 338 §2, 339 §4, 340 §3, 341 §1; engine name approved by COORD-S1 under item 2 of the
-- Platform Admin's 26 Dec list, recorded in V743-DECISION-AUTHORITY.md 28 Dec 2026 08:52; architecture README "Course identity in every country",
-- Platform Admin 28 Dec 2026 06:09 and 06:48). DRAFT: does not merge before step 1 of the cutover is live (#2579).
-- Stage 1 of the pull request: one identity function for every country, and every caller of stored_copy_identity_v1 moved to it.
--   * security.course_identity_v2(provider, evidence) -> (course_id, basis, step, scheme): identity steps 1 to 3 on a stored copy. It differs
--     from stored_copy_identity_v1 in exactly five ways (S1-Build 08:31 scoping, release 341 §1):
--     (1) step 1 reads the provider country's active course_registration schemes from ref.registration_schemes (CRICOS join gone);
--     (2) a register code shared by several active courses goes on to steps 2 and 3, among those courses only;
--     (3) a page that states the course has no register code (new rule key all.register_code_absent_patterns, no value) stops step 3 (A14);
--     (4) step 2 takes only identifiers of a printed, non-register scheme of ref.course_code_schemes, printed on the page or in its address
--         (catalogue.courses.course_code of no named scheme is no longer read);
--     (5) titles compare by security.course_identity_title_key_v1 ("&" and "and" ignored) and the breadcrumb's last item is read.
--     Basis names are the scheme's own code ("<scheme>_code", so Australia's stays cricos_code), own_code and exact_title; step says which.
--   * Callers (12 live functions name stored_copy_identity_v1, read 28 Dec 2026 09:2x AEDT; 13 with security.admit_now_description_proofs_v1,
--     s2228, read 29 Dec 2026 00:3x AEDT): 12 move to v2 here, unchanged otherwise except
--     security.d74_deadline_companion_bound_v1, whose printed-code-only test reads step = 1 instead of basis = 'cricos_code'.
--     security.course_page_rebind_v2 names v1 only in its comments and calls security.course_page_bind_copy_v1, which moves: not redefined.
--   * Stage 2 (COORD-S1 release 343 §5): the remaining CRICOS and 'AU' joins inside callers (d74_candidate_pages_v1,
--     d74_candidate_rows_pages_v1, d74_container_rows_pages_v1, intake_fill_gate_v2, course_page_bind_copy_v1, course_page_rebind_v1) and
--     security.reader_job_admit_fees_v1, so no route of these keeps a CRICOS-only join (RULE 0 §7). Five small readers of configuration take
--     their place: security.course_register_schemes_v1 (the provider country's active course_registration schemes), read_register_code_v1 (a
--     reading's printed code under the key "<scheme>"), read_register_code_list_v1 ("<scheme>_codes"), read_prints_register_code_v1, and
--     course_register_scheme_v1 (the scheme of the course's own registration equal to its code; replaces the CRICOS-form test
--     security.cricos_code_ok_v1 in the two binding writers). With one scheme each reads exactly what the CRICOS literal read, so Australia is
--     unchanged (shown in the rolled-back test, not assumed). The D74 page proofs' provider gate becomes "the provider country has an active
--     course register scheme" (configuration) instead of the literal country; d74_intake_proofs_v1 passes the printed code the same way.
--   * Stage 3 (COORD-S1 releases 337 §2 and 344 §2): security.reader_job_admit_fees_v1 takes identity from course_identity_v2. A printed code
--     of the provider country's scheme must still be the course's own; with no code printed, the course's bound page itself must prove the
--     course (step 2 or 3), so a page bound by its exact unique name can give a fee; a copy whose identity names another course refuses first.
--     Every other check of the writer is unchanged. The fee key falls back to the course's code when no register code is printed.
--     course_identity_v2 step 1 returns one course only when every printed register code is that course's registration.
--   * Stage 4 (COORD-S1 release 346 §1 and §2; it only makes the writers and the proof gate stricter or configurable, no new name):
--     - audience before a write: security.page_audience_not_offered_v1(provider, evidence) reads the stored copy's own fenced page text against the
--       entries labelled "not_offered" of the existing rule key all.audience_patterns (configuration; no phrase here). In
--       security.reader_job_admit_fees_v1 and security.reader_job_admit_intakes_v1 a reading whose course's bound page matches is held with a named
--       reason (NOT_OFFERED_TO_INTERNATIONAL, not_offered_to_international) and never written. With no such entry for a university nothing changes.
--     - provider types: the fixed list of provider types in the four D74 page proofs (d74_course_pages_v1, d74_candidate_pages_v1 and the two
--       typed row selectors) becomes the pipeline setting d74.proof_provider_types (G2), registered
--       with today's two values, so nothing changes at release; COORD-S1 adds a type on Settings with a reason.
--   * stored_copy_identity_v1 is marked retiring (replaced_by v2); it is not dropped (paste file after hygiene.retire_after_days).
--   * Stage 5 (COORD-S1 releases 347 §2 and 348 §1, §2; SS-Programme-Control 12:16): identity fails closed.
--     - security.course_identity_outcome_v2(provider, evidence) gives exactly one row: matched, hold (a contradiction or an ambiguity: another
--       active, inactive or unmatched register code beside the own one, codes naming different courses, a shared code steps 2 and 3 do not
--       resolve, an own code or name on several courses, a page that states it has no register code) or refuse (no proof), each with a named
--       reason. security.course_identity_v2 becomes its matched rows only, so its 11 callers read exactly what they read before.
--     - security.reader_job_admit_fees_v1 and security.reader_job_admit_intakes_v1 act on that outcome before anything else: only "matched" for
--       this very course goes on; a hold or refusal is listed with its reason and never written; an empty identity is never matched; the fee
--       writer's single printed code comparison (read_register_code_v1 against the course's code) is removed. A fee reading read with an
--       inactive fees settings version is now listed by name (MAPPING_VERSION_NOT_ACTIVE) instead of left out unlisted. In the start writer
--       security.intake_read_names_course_v1 still decides after identity and a reading it refuses is listed (read_does_not_name_course).
--     - Step 3 with name parts set aside (release 348 §2): new rule key all.identity_title_ignore_patterns (registered with no value, set per
--       university or country). Only when no name is equal as it stands: the parts it names are set aside on both sides and the names compared
--       again; it counts only when exactly one active course is left; with several left the page decides only by printing the part set aside
--       from exactly one; basis exact_title_parts_ignored (so the intake title routes that accept only exact_title do not take it).
--     - The provider type list in six more D74 functions (d74_field_candidates_v1, d74_intake_candidates_v1, admit_field_candidates_v1,
--       admit_intake_candidates_v1, admit_ready_tick_v1, d74_course_monitor_recheck_v1) reads d74.proof_provider_types (release 348 §1).
--   * Stage 6 (COORD-S1 release 349 §1; SS-Programme-Control 13:16): no audience or typed check ends in a quiet no-match.
--     - security.page_audience_outcome_v1(provider, evidence) gives the audience check of the course's signed bound page as one outcome: null (the
--       university has no not_offered entry, or the page matches none), hold (an entry that is not a valid regular expression, every entry checked
--       before any page is read), unread (no signed copy, a copy of another university, no fenced page text) or not_offered (the words matched).
--       security.page_audience_not_offered_v1 now reads it (words when not_offered), for reports only.
--     - Both writers hold every outcome but null with its own reason: AUDIENCE_PATTERN_INVALID, AUDIENCE_UNREAD, INTERNATIONAL_VIEW_CONTRADICTED (a
--       declared international view, a copy other than the bound page, whose signed course page says the course is not offered) and
--       NOT_OFFERED_TO_INTERNATIONAL (the start writer's are the same names in lower case). Where no university has a not_offered entry nothing changes.
--     - The typed check (security.typed_allows_v1) no longer leaves a reading out of either writer unlisted: a reading it does not admit is
--       listed TYPED_HELD (typed_held), after identity and audience, so a start on a course whose page says it is not offered gets that name.
--     No new key and no catalogue value in code (RULE 0 §5).
-- Live definitions replaced or read (the migration stops if any differs):
--   security.stored_copy_identity_v1(uuid,uuid)  definition md5 a233d9175f70873026846bd378ab384c
--   security.case_evidence_in_scope_v1(uuid,text,uuid)  definition md5 52fbc657ec9125c4caefbbe09646a3ad
--   security.course_page_bind_copy_v1(uuid,uuid,text,text)  definition md5 e2627100b093d81fff7e64a6054e9dc3
--   security.course_page_rebind_v1(uuid,text,text,text)  definition md5 d6a411435394069449d21bba9c4f079e
--   security.course_page_rebind_v2(uuid,text,text,text)  definition md5 4302b280d2827c7ce7c6b85b0f0250ec
--   security.d74_candidate_pages_v1(uuid,uuid,text,integer)  definition md5 5a1a7c371ab8c660073f98353b257d51
--   security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)  definition md5 69536d9e59ae147b5af7cd178fd8eebb
--   security.d74_container_rows_pages_v1(uuid,uuid,text,integer)  definition md5 5e0ebbb649fb8bdccbf3d7dd82418512
--   security.d74_deadline_companion_bound_v1(uuid,uuid,text,uuid)  definition md5 0c0af36bf1d805f0594c91fbcab93b27
--   security.d74_fee_companion_bound_v1(uuid,uuid,text,uuid)  definition md5 f70faf704786e00e8a00c07540477885
--   security.d74_intake_proofs_v1(uuid,uuid,integer)  definition md5 9025bf9d6c6f5c940f4936081c1a34fb
--   security.d74_intake_title_identity_v1(uuid,uuid,text,text)  definition md5 e9cd01e46ff39610abc0a68d0a0cf760
--   security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)  definition md5 603b0e66b6fd9c9c74a4201a96a4c90e
--   security.reader_job_admit_fees_v1(uuid,jsonb)  definition md5 1974d2bda2efb8c0f9a1c1591937805b  (stage 2)
--   security.reader_job_admit_intakes_v1(uuid,jsonb)  definition md5 9dda1210caa1402c28c74c3aa022e940  (stage 4)
--   security.d74_course_pages_v1(uuid,uuid)  definition md5 8bd5b78a577b5da2aa3cea0e811bbd1e  (stage 4; only its provider type line changes)
--   security.d74_field_candidates_v1(integer,integer) df70f574dd705c5ba97750f5e19d50e4, security.d74_intake_candidates_v1(integer,integer)
--   c8d5d8a9bfb18ca3234f255222d51221, security.admit_field_candidates_v1(integer,integer) 86aa98e482adb9946763da1a2f398da4,
--   security.admit_intake_candidates_v1(integer,integer) 61b2d186fa6ad8579a03f4f9e867fe4b, security.admit_ready_tick_v1() 90a858e183d570f2a8c0825591dd4663,
--   security.d74_course_monitor_recheck_v1() 795b1b65799957a5d76df83fc8243fbc  (stage 5; only their provider type list changes)
--   T20.3 (release 385 §2; one key rule, the printed code under its own scheme's key): security.d74_inactive_course_reason_v1(uuid,uuid,text)
--   cc7159ab5649301c685e7c6e4e9da17c, security.d74_fee_proofs_v2(uuid,uuid,integer) ea3b209506564346e2d5aa5664d97a4e,
--   security.d74_deadline_proofs_v1(uuid,uuid,integer) 1c496833d9c723f2a7b8ff2d9968486e, security.d74_english_proofs_v2(uuid,uuid,integer)
--   093f373790438c3c80bd27cb72599717, security.d74_english_test_proofs_v1(uuid,uuid,integer) cd54b272ae50e5f868afb4261fc627fa,
--   security.d74_extra_candidates_v1(integer,integer) f3af70a43a8412e3897e71d79e0b70bb, security.admit_cricos_courses_v1(uuid,text)
--   f9c39691850235eec610b17ca0b6e839, security.intake_read_names_course_v1(uuid,text,jsonb,text) c73775094ea618cd0cfb67966c69368b,
--   and admit_ready_tick_v1 as stage 5 writes it; d74_course_pages_v1 (its printed-code join) and
--   d74_intake_proofs_v1 (its reason argument) in their definitions above. Australia's scheme is cricos, so its reads are unchanged.
-- No catalogue value: no country, register, university, code, word or title is written here. The rule key is registered with no value.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No row of catalogue data written. No job, schedule or table; one setting
-- (stage 4, d74.proof_provider_types, today's values); two rule keys registered with no value (register_code_absent_patterns, stage 5
-- identity_title_ignore_patterns).
-- No temporary objects. Spend: none.
-- Replaces: security.stored_copy_identity_v1(uuid,uuid) in its 12 callers (in place); the basis test of security.d74_deadline_companion_bound_v1;
--   stage 2: the CRICOS scheme and 'AU' literals and security.cricos_code_ok_v1 calls in the seven functions named above (in place);
--   stage 3: the printed-code-only identity condition of security.reader_job_admit_fees_v1 (in place);
--   stage 4: the fixed provider type list of the four D74 page proofs (now a setting); the fee and start writers gain the audience hold (in place);
--   stage 5: the identity gates of the fee and start writers (in place: the identity outcome first, the fee writer's single printed code comparison
--   removed); the fixed provider type list of six more D74 functions (now the same setting)
--   T20.3: the fixed CRICOS output key and scheme in D74's printed-code join, reason and candidate reads and in the ready tick's course match
-- Retires: security.stored_copy_identity_v1(uuid,uuid) (marked retiring; drop by paste file after the retention window)
-- Guards: tests/uat/cf-247-s2224-identity-every-country-contract.spec.mjs; rolled-back database test supabase/tests/s2224_identity_every_country.sql
set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.stored_copy_identity_v1(uuid,uuid)'::regprocedure)) <> 'a233d9175f70873026846bd378ab384c' then
    raise exception 's2224 pre-flight: security.stored_copy_identity_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_now_description_proofs_v1(uuid[])'::regprocedure)) <> '01e245c44663147d0f0821763e2d092b' then
    raise exception 's2224 pre-flight: security.admit_now_description_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure)) <> '52fbc657ec9125c4caefbbe09646a3ad' then raise exception 's2224 pre-flight: security.case_evidence_in_scope_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure)) <> 'e2627100b093d81fff7e64a6054e9dc3' then raise exception 's2224 pre-flight: security.course_page_bind_copy_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) <> 'd6a411435394069449d21bba9c4f079e' then raise exception 's2224 pre-flight: security.course_page_rebind_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure)) <> '4302b280d2827c7ce7c6b85b0f0250ec' then raise exception 's2224 pre-flight: security.course_page_rebind_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '5a1a7c371ab8c660073f98353b257d51' then raise exception 's2224 pre-flight: security.d74_candidate_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '69536d9e59ae147b5af7cd178fd8eebb' then raise exception 's2224 pre-flight: security.d74_candidate_rows_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_container_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '5e0ebbb649fb8bdccbf3d7dd82418512' then raise exception 's2224 pre-flight: security.d74_container_rows_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_deadline_companion_bound_v1(uuid,uuid,text,uuid)'::regprocedure)) <> '0c0af36bf1d805f0594c91fbcab93b27' then raise exception 's2224 pre-flight: security.d74_deadline_companion_bound_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_companion_bound_v1(uuid,uuid,text,uuid)'::regprocedure)) <> 'f70faf704786e00e8a00c07540477885' then raise exception 's2224 pre-flight: security.d74_fee_companion_bound_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '9025bf9d6c6f5c940f4936081c1a34fb' then raise exception 's2224 pre-flight: security.d74_intake_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_title_identity_v1(uuid,uuid,text,text)'::regprocedure)) <> 'e9cd01e46ff39610abc0a68d0a0cf760' then raise exception 's2224 pre-flight: security.d74_intake_title_identity_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure)) <> '603b0e66b6fd9c9c74a4201a96a4c90e' then raise exception 's2224 pre-flight: security.intake_fill_gate_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> '1974d2bda2efb8c0f9a1c1591937805b' then raise exception 's2224 pre-flight: security.reader_job_admit_fees_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '9dda1210caa1402c28c74c3aa022e940' then raise exception 's2224 pre-flight: security.reader_job_admit_intakes_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) <> '8bd5b78a577b5da2aa3cea0e811bbd1e' then raise exception 's2224 pre-flight: security.d74_course_pages_v1 differs from the definition read'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'audience_patterns') then raise exception 's2224 pre-flight: rule key all.audience_patterns missing'; end if;
  -- T20.3 (release 385 §2): the two written in full below
  if md5(pg_get_functiondef('security.d74_inactive_course_reason_v1(uuid,uuid,text)'::regprocedure)) <> 'cc7159ab5649301c685e7c6e4e9da17c' then raise exception 's2224 pre-flight: security.d74_inactive_course_reason_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'ea3b209506564346e2d5aa5664d97a4e' then raise exception 's2224 pre-flight: security.d74_fee_proofs_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.intake_read_names_course_v1(uuid,text,jsonb,text)'::regprocedure)) <> 'c73775094ea618cd0cfb67966c69368b' then raise exception 's2224 pre-flight: security.intake_read_names_course_v1 differs from the definition read'; end if;
  -- stage 5 (release 348 §1): the six D74 functions whose provider type list moves to the setting
  if md5(pg_get_functiondef('security.d74_field_candidates_v1(integer,integer)'::regprocedure)) <> 'df70f574dd705c5ba97750f5e19d50e4' then raise exception 's2224 pre-flight: security.d74_field_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure)) <> 'c8d5d8a9bfb18ca3234f255222d51221' then raise exception 's2224 pre-flight: security.d74_intake_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_field_candidates_v1(integer,integer)'::regprocedure)) <> '86aa98e482adb9946763da1a2f398da4' then raise exception 's2224 pre-flight: security.admit_field_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_intake_candidates_v1(integer,integer)'::regprocedure)) <> '61b2d186fa6ad8579a03f4f9e867fe4b' then raise exception 's2224 pre-flight: security.admit_intake_candidates_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.admit_ready_tick_v1()'::regprocedure)) <> '90a858e183d570f2a8c0825591dd4663' then raise exception 's2224 pre-flight: security.admit_ready_tick_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_course_monitor_recheck_v1()'::regprocedure)) <> '795b1b65799957a5d76df83fc8243fbc' then raise exception 's2224 pre-flight: security.d74_course_monitor_recheck_v1 differs from the definition read'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'register_code_absent_patterns', 'Course identity: page states the course has no register code',
        'Regular expressions (case ignored) over the stored page text for wording that states the course has no code on its country''s register (for example a code column that says the course has none). A page that matches is a contradiction for course identity: the exact-name step does not match it (A14). A code that is simply not printed is not a contradiction. Set per university or per country; no value means no page is read this way.',
        'regex_list', null, 0, 'patterns', 'security.course_identity_v2 (s2224)', true, 53, 'CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 339, 341)')
on conflict do nothing;

-- CF-247 s2224 stage 5 (COORD-S1 release 348 §2): parts of a course name set aside before identity step 3 compares names; registered with no value
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'identity_title_ignore_patterns', 'Course identity: name parts set aside for the exact-name step',
        'Regular expressions (case ignored) for parts of a course name that are set aside on both sides (our record and the page) before the exact-name step compares names again, for example a level suffix on our record or a short form after a dash on the page. Used only when no name is equal as it stands; it counts only when exactly one active course of the university is left, and when several are left the page decides only by printing the part set aside from exactly one of them. Set per university or per country; no value means today''s exact match.',
        'regex_list', null, 0, 'patterns', 'security.course_identity_outcome_v2 (s2224 stage 5)', true, 54, 'CF-247 s2224 Identity-EveryCountry stage 5 (COORD-S1 release 348 §2)')
on conflict do nothing;

-- CF-247 s2224 stage 4 (COORD-S1 release 346 §2): the provider types whose pages the D74 page proofs read, a setting (G2) with today's two values
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'd74.proof_provider_types', 'D74 page proofs: provider types read',
        'Codes of ref.provider_types whose course pages the D74 start and fee page proofs read. A provider of another type has no page proof, so no start or fee is proved from its pages. Empty: no provider is read.',
        'list', '["university", "university_college"]'::jsonb, null, null, 'provider types', 4082,
        'CF-247 s2224 Identity-EveryCountry stage 4 (COORD-S1 release 346 §2): the fixed list in the three page proofs, moved to a setting with today''s values; COORD-S1 adds a type after S1-Acceptance passes it',
        'D74 checks', 'security.d74_course_pages_v1, security.d74_candidate_pages_v1, security.d74_candidate_rows_pages_v1, security.d74_container_rows_pages_v1 (s2224 stage 4); security.d74_field_candidates_v1, security.d74_intake_candidates_v1, security.admit_field_candidates_v1, security.admit_intake_candidates_v1, security.admit_ready_tick_v1, security.d74_course_monitor_recheck_v1 (s2224 stage 5)')
on conflict (toolset_key, key) do nothing;

create or replace function security.course_identity_title_key_v1(p_title text)
returns text language sql immutable set search_path to ''
as $function$
  -- CF-247 s2224 (Identity-EveryCountry, step 3): the comparison form of a title. Capitals, punctuation, "&" and the word "and" are ignored
  -- (Platform Admin 28 Dec 2026 06:09). Letters and digits of every script are kept.
  select lower(regexp_replace(regexp_replace(lower(coalesce(p_title, '')), '&|\mand\M', ' ', 'g'), '[^[:alnum:]]', '', 'g'))
$function$;

comment on function security.course_identity_title_key_v1(text) is
  'CF-247 s2224 Identity-EveryCountry: the comparison form of a course title or page title for identity step 3 (capitals, punctuation, "&" and "and" ignored).';

-- stage 2 (release 343 §5): readers of the provider country's course register configuration. Nothing about a country or register is named here.
create or replace function security.course_register_schemes_v1(p_provider uuid)
returns text[] language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 stage 2: the provider country's active course register schemes (ref.registration_schemes kind course_registration), lower case
  select coalesce(array_agg(distinct lower(s.scheme) order by lower(s.scheme)), '{}'::text[])
    from catalogue.providers p join ref.countries c on c.id = p.country_id
    join ref.registration_schemes s on s.country_code = c.iso_alpha2 and s.kind = 'course_registration' and s.status = 'active'
   where p.id = p_provider
$function$;

create or replace function security.read_register_code_v1(p_provider uuid, p_output jsonb)
returns text language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 stage 2: the printed register code a container reading carries under the key of one of the provider country's schemes
  -- ("<scheme>"), the first by scheme name; null when it carries none. With one scheme this is exactly p_output->>'<scheme>'.
  select p_output->>x from unnest(security.course_register_schemes_v1(p_provider)) x where p_output->>x is not null order by x limit 1
$function$;

create or replace function security.read_register_code_list_v1(p_provider uuid, p_output jsonb)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 stage 2: the printed register code list ("<scheme>_codes") of a reading for the provider country's schemes; null when it carries
  -- none. With one scheme this is exactly p_output->'<scheme>_codes'; with several, the lists' elements joined in scheme order.
  with v as (select x, p_output->(x || '_codes') l from unnest(security.course_register_schemes_v1(p_provider)) x where p_output->(x || '_codes') is not null)
  select case when (select count(*) from v) <= 1 then (select v.l from v)
              else (select coalesce(jsonb_agg(el order by v.x, el_n), '[]'::jsonb) from v
                      cross join lateral jsonb_array_elements(case when jsonb_typeof(v.l) = 'array' then v.l else '[]'::jsonb end) with ordinality q(el, el_n)) end
$function$;

create or replace function security.read_prints_register_code_v1(p_provider uuid, p_output jsonb, p_code text)
returns boolean language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 stage 2: the reading prints p_code as a register code of the provider country's schemes (in the "<scheme>_codes" list or as
  -- "<scheme>"); false when it does not. With one scheme this is the expression the CRICOS literal wrote.
  select coalesce(bool_or((jsonb_typeof(p_output->(x || '_codes')) = 'array' and (p_output->(x || '_codes')) ? p_code)
                          or upper(coalesce(p_output->>x, '')) = p_code), false)
    from unnest(security.course_register_schemes_v1(p_provider)) x
$function$;

create or replace function security.course_register_scheme_v1(p_course uuid, p_code text)
returns text language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 stage 2: the scheme (of the course's provider country) under which the course holds a registration whose code is p_code;
  -- null when none. Replaces the CRICOS-form test (security.cricos_code_ok_v1) where a writer asks "is the course's own code a register code".
  -- The registration's own state is not read, as the form test did not read it (an inactive course keeps its inactive registration).
  select lower(cr.scheme) from catalogue.courses c join catalogue.course_registrations cr on cr.course_id = c.id
   where c.id = p_course and coalesce(btrim(p_code), '') <> ''
     and lower(cr.scheme) = any (security.course_register_schemes_v1(c.provider_id))
     and upper(btrim(cr.registration_code)) = upper(btrim(p_code))
   order by 1 limit 1
$function$;

comment on function security.course_register_schemes_v1(uuid) is 'CF-247 s2224 Identity-EveryCountry stage 2: the provider country''s active course register schemes, from ref.registration_schemes.';
comment on function security.read_register_code_v1(uuid, jsonb) is 'CF-247 s2224 Identity-EveryCountry stage 2: a reading''s printed register code under the key of the provider country''s scheme.';
comment on function security.read_register_code_list_v1(uuid, jsonb) is 'CF-247 s2224 Identity-EveryCountry stage 2: a reading''s printed register code list ("<scheme>_codes") for the provider country''s schemes.';
comment on function security.read_prints_register_code_v1(uuid, jsonb, text) is 'CF-247 s2224 Identity-EveryCountry stage 2: whether a reading prints a code as a register code of the provider country''s schemes.';
comment on function security.course_register_scheme_v1(uuid, text) is 'CF-247 s2224 Identity-EveryCountry stage 2: the scheme of the course''s own registration equal to a code (replaces the CRICOS-form test in the binding writers).';

create or replace function security.page_audience_outcome_v1(p_provider uuid, p_evidence uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
-- CF-247 s2224 stage 4 (COORD-S1 release 346 §1), stage 6 (release 349 §1: separate outcomes, never a quiet no-match): the audience check of a
-- course's signed bound page against the entries labelled "not_offered" of the university's rule key all.audience_patterns
-- ("not_offered=<regular expression>", case ignored, from a word edge, as typed-candidates.ts reads the list). Configuration only; no phrase here.
--   null                                   the university has no not_offered entry (nothing changes), or its page text matches none (offered);
--   {"outcome":"hold","reason":"audience_pattern_invalid","detail":<pattern>}  an entry is not a valid regular expression (all checked first);
--   {"outcome":"unread","reason":"no_signed_copy"|"copy_of_another_university"|"no_page_text"}  the page cannot be checked: held, never read
--                                          as "nothing matched";
--   {"outcome":"not_offered","words":<the words matched>}.
declare e record; v_t jsonb; v_list jsonb; v_e text; v_re text; v_m text[];
begin
  if p_provider is null then return null; end if;
  v_list := security.reader_rule_v1(p_provider, 'all', 'audience_patterns', '[]'::jsonb);
  if jsonb_typeof(v_list) is distinct from 'array'
     or not exists (select 1 from jsonb_array_elements_text(v_list) x where lower(btrim(split_part(x, '=', 1))) = 'not_offered') then return null; end if;
  for v_e in select x from jsonb_array_elements_text(v_list) x where lower(btrim(split_part(x, '=', 1))) = 'not_offered' loop
    v_re := btrim(substr(v_e, strpos(v_e, '=') + 1));
    if v_re = '' then continue; end if;
    begin
      perform regexp_match('', '(\y(?:' || v_re || '))', 'i');
    exception when others then
      return jsonb_build_object('outcome', 'hold', 'reason', 'audience_pattern_invalid', 'detail', left(v_re, 120));
    end;
  end loop;
  if p_evidence is null then return jsonb_build_object('outcome', 'unread', 'reason', 'no_signed_copy'); end if;
  select x.id, x.content_hash, x.entity_id, x.metadata into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null then return jsonb_build_object('outcome', 'unread', 'reason', 'no_signed_copy'); end if;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then
    return jsonb_build_object('outcome', 'unread', 'reason', 'copy_of_another_university'); end if;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc, r.reader_version desc limit 1;
  if coalesce(v_t->>'text', '') = '' then return jsonb_build_object('outcome', 'unread', 'reason', 'no_page_text'); end if;
  for v_e in select x from jsonb_array_elements_text(v_list) x where lower(btrim(split_part(x, '=', 1))) = 'not_offered' loop
    v_re := btrim(substr(v_e, strpos(v_e, '=') + 1));
    if v_re = '' then continue; end if;
    v_m := regexp_match(v_t->>'text', '(\y(?:' || v_re || '))', 'i');
    if v_m is not null then return jsonb_build_object('outcome', 'not_offered', 'words', left(v_m[1], 200)); end if;
  end loop;
  return null;
end $function$;
comment on function security.page_audience_outcome_v1(uuid, uuid) is 'CF-247 s2224 Identity-EveryCountry stages 4 and 6 (COORD-S1 releases 346 §1, 349 §1): the audience check of a signed bound page against the university''s all.audience_patterns entries labelled not_offered: null (no entry, or offered), hold (invalid pattern), unread (no signed copy, another university''s copy, no page text) or not_offered with the words matched. The fee and start writers hold every outcome but null, each by name.';

create or replace function security.page_audience_not_offered_v1(p_provider uuid, p_evidence uuid)
returns text language sql stable security definer set search_path to '' as $function$
  -- CF-247 s2224 stage 4, stage 6: the words matched when security.page_audience_outcome_v1 says not_offered, otherwise null (reports only;
  -- the writers read the outcome itself)
  select o->>'words' from (select security.page_audience_outcome_v1(p_provider, p_evidence) o) z where o->>'outcome' = 'not_offered'
$function$;
comment on function security.page_audience_not_offered_v1(uuid, uuid) is 'CF-247 s2224 Identity-EveryCountry stage 4 (COORD-S1 release 346 §1): the words of a stored copy''s own page text that match the university''s all.audience_patterns entries labelled not_offered, or null; reads security.page_audience_outcome_v1 (stage 6), which the fee and start writers read.';

create or replace function security.identity_title_strip_v1(p_title text, p_patterns jsonb)
returns text language sql immutable set search_path to ''
as $function$
  -- CF-247 s2224 stage 5 (COORD-S1 release 348 §2): a title with the parts matched by the regular expressions of the reader rule
  -- all.identity_title_ignore_patterns (case ignored) set aside, for identity step 3 only. No pattern: the title unchanged. A pattern that is
  -- not a valid regular expression raises, and the caller holds the copy (a gap is better than a wrong value).
  select case when z.re is null then coalesce(p_title, '') else regexp_replace(coalesce(p_title, ''), z.re, ' ', 'gi') end
    from (select '(' || string_agg('(?:' || btrim(pat) || ')', '|') || ')' re
            from jsonb_array_elements_text(case when jsonb_typeof(p_patterns) = 'array' then p_patterns else '[]'::jsonb end) pat
           where nullif(btrim(pat), '') is not null) z
$function$;

comment on function security.identity_title_strip_v1(text, jsonb) is
  'CF-247 s2224 Identity-EveryCountry stage 5 (COORD-S1 release 348 §2): a title with the parts named by all.identity_title_ignore_patterns set aside, for identity step 3.';

create or replace function security.course_identity_outcome_v2(p_provider uuid, p_evidence uuid)
returns table(outcome text, reason text, course_id uuid, basis text, step integer, scheme text)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 338 §2, 339 §4, 340 §3, 341 §1; architecture "Course identity in every country").
-- One stored copy (signed, fenced fields_v1 and page_text_v1 reads of the copy's own bytes, as stored_copy_identity_v1) and one university: exactly
-- one row, the outcome of identity steps 1 to 3 (stage 5, COORD-S1 release 347 §2: identity fails closed):
--   matched  the copy proves one active course (course_id, basis, step, scheme);
--   hold     a contradiction or an ambiguity: another active, inactive or unmatched register code beside the course's own (codes naming
--            different active courses are "another active"), a register code shared by several courses that steps 2 and 3 do not resolve, an own code or a name on several
--            courses, or a page that states the course has no register code (A14); reason names which;
--   refuse   nothing printed that binds (no signed read, no code and no name that names a course); reason names which.
-- An empty result is never "matched". Nothing about a country, a register, a university or a course is written here: the register schemes are
-- the provider country's active course_registration rows of ref.registration_schemes, the own-code schemes the printed rows of
-- ref.course_code_schemes, the "no register code" wording the reader rule all.register_code_absent_patterns, and the title parts set aside the
-- reader rule all.identity_title_ignore_patterns (release 348 §2).
--   1 register code: a printed code of the country's scheme names one active course here (basis <scheme>_code) only when every printed code is
--     that course's registration. A code shared by several courses proves nothing alone: steps 2 and 3 are tried among those courses only.
--   2 own code: the university's own code (a printed, non-register scheme) on the page or in its address names one course (basis own_code).
--   3 exact name: the title, the title before " | ", a level-1 heading or the breadcrumb's last item equals one course's name, compared by
--     security.course_identity_title_key_v1, unique at the university (basis exact_title). Only when no name is equal (stage 5, release 348 §2):
--     with all.identity_title_ignore_patterns set for the university or its country, the parts those patterns match are set aside on both sides
--     and the names compared again; it counts only when exactly one active course is left (basis exact_title_parts_ignored). When several of
--     the university's courses are left (the same name at two levels), the page decides only by printing the part set aside from exactly one of
--     them; when it prints none, there is no match.
--   4 (several attributes) is never decided here: it is a COORD-S1 decision.
declare
  e record; v_f jsonb; v_t jsonb; v_country text; v_schemes text[]; v_codes text[]; v_text text; v_ids uuid[]; v_pool uuid[];
  v_tokens text[]; v_titles text[]; v_absent boolean := false; v_scheme text; v_ign jsonb; v_raw text[]; v_tkeys text[]; v_ncand int := 0;
begin
  select x.id, x.content_hash, x.entity_id, x.metadata, x.source_url into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null then return query select 'refuse'::text, 'no_stored_copy'::text, null::uuid, null::text, null::integer, null::text; return; end if;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider
     or (e.entity_id is not null and e.entity_id <> p_provider
         and not exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider)) then
    return query select 'refuse'::text, 'copy_of_another_university'::text, null::uuid, null::text, null::integer, null::text; return;
  end if;
  select r.output into v_f from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_f is null and v_t is null then return query select 'refuse'::text, 'no_signed_read'::text, null::uuid, null::text, null::integer, null::text; return; end if;
  v_text := coalesce(v_t->>'text', '');

  -- step 1: the provider country's register schemes, from configuration
  select c.iso_alpha2 into v_country from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider;
  v_schemes := array(select distinct lower(s.scheme) from ref.registration_schemes s
                      where s.kind = 'course_registration' and s.status = 'active' and s.country_code = v_country);
  -- printed register codes: the read's codes of those schemes (fields_v1 keys "<scheme>_codes" and "<scheme>", page_text_v1 codes of that kind)
  v_codes := array(select distinct upper(btrim(k)) from (
      select jsonb_array_elements_text(case when jsonb_typeof(v_f->(s || '_codes')) = 'array' then v_f->(s || '_codes') else '[]'::jsonb end) k from unnest(v_schemes) s
      union all select v_f->>s from unnest(v_schemes) s
      union all select x->>'code' from jsonb_array_elements(case when jsonb_typeof(v_t->'codes') = 'array' then v_t->'codes' else '[]'::jsonb end) x
       where lower(x->>'kind') = any (v_schemes)) z where nullif(btrim(k), '') is not null);
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
  if cardinality(v_ids) = 1 then
    -- stage 3 (release 344 §2), stage 5 (release 347 §2): one match only when every printed code is accounted for; a code that is not this
    -- course's registration is a contradiction (held with its kind), never a fall back to a single code
    if exists (select 1 from unnest(v_codes) k
                where not exists (select 1 from catalogue.course_registrations cr
                                   where cr.course_id = v_ids[1] and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                                     and upper(btrim(cr.registration_code)) = k)) then
      return query select 'hold'::text,
        case when exists (select 1 from unnest(v_codes) k join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = k and lower(cr.scheme) = any (v_schemes)
                            join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
                           where cr.course_id <> v_ids[1] and cr.status = 'active' and c.lifecycle_status = 'active') then 'contradiction_other_active_code'
             when exists (select 1 from unnest(v_codes) k join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = k and lower(cr.scheme) = any (v_schemes)
                            join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
                           where not exists (select 1 from catalogue.course_registrations c2 where c2.course_id = v_ids[1] and lower(c2.scheme) = any (v_schemes)
                                               and c2.status = 'active' and upper(btrim(c2.registration_code)) = k)) then 'contradiction_inactive_code'
             else 'contradiction_unmatched_code' end, null::uuid, null::text, null::integer, null::text;
      return;
    end if;
    select lower(cr.scheme) into v_scheme from catalogue.course_registrations cr
     where cr.course_id = v_ids[1] and lower(cr.scheme) = any (v_schemes) and cr.status = 'active' and upper(btrim(cr.registration_code)) = any (v_codes)
     order by 1 limit 1;
    return query select 'matched'::text, null::text, v_ids[1], v_scheme || '_code', 1, v_scheme; return;
  end if;
  if cardinality(v_ids) > 1 then
    -- shared only when every printed code is registered to every one of these courses; otherwise the codes name different courses
    if exists (select 1 from unnest(v_codes) k
                where (select count(distinct cr.course_id) from catalogue.course_registrations cr
                        where cr.course_id = any (v_ids) and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                          and upper(btrim(cr.registration_code)) = k) <> cardinality(v_ids)) then
      -- the printed codes are registrations of different active courses here: another active course's code beside the own one
      return query select 'hold'::text, 'contradiction_other_active_code'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
    v_pool := v_ids;
  elsif cardinality(v_codes) > 0 then
    -- s1994: codes printed, none an active course here
    return query select 'hold'::text, 'contradiction_code_not_active_here'::text, null::uuid, null::text, null::integer, null::text; return;
  end if;

  -- step 2: the university's own code, printed on the page or in its address (4 or more letters, digits or hyphens: a fixed token floor)
  v_tokens := array(select distinct t from (
      select regexp_split_to_table(upper(v_text), '[^A-Z0-9-]+') t
      union all select regexp_split_to_table(upper(coalesce(e.source_url, '')), '[^A-Z0-9-]+')
      union all select regexp_split_to_table(upper(coalesce(e.source_url, '')), '[^A-Z0-9]+')) z where length(t) >= 4);
  if cardinality(v_tokens) > 0 then
    v_ids := array(select distinct c.id from catalogue.course_identifiers ci join catalogue.courses c on c.id = ci.course_id
                    where ci.provider_id = p_provider and c.provider_id = p_provider and c.lifecycle_status = 'active'
                      and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed)
                      and not exists (select 1 from ref.registration_schemes rs where rs.kind = 'course_registration' and lower(rs.scheme) = lower(ci.scheme))
                      and length(btrim(ci.identifier)) >= 4 and btrim(ci.identifier) ~ '^[A-Za-z0-9-]+$'
                      and upper(btrim(ci.identifier)) = any (v_tokens)
                      and (v_pool is null or c.id = any (v_pool)));
    if cardinality(v_ids) = 1 then
      select ci.scheme into v_scheme from catalogue.course_identifiers ci
       where ci.course_id = v_ids[1] and ci.provider_id = p_provider and upper(btrim(ci.identifier)) = any (v_tokens)
         and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed) order by 1 limit 1;
      return query select 'matched'::text, null::text, v_ids[1], 'own_code'::text, 2, v_scheme; return;
    end if;
    if cardinality(v_ids) > 1 then
      return query select 'hold'::text, case when v_pool is null then 'ambiguous_own_code' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
  end if;

  -- A14: a page that states the course has no register code stops step 3
  select exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb) else '[]'::jsonb end) pat
                  where nullif(btrim(pat), '') is not null and v_text ~* pat) into v_absent;
  if v_absent then
    return query select 'hold'::text, 'register_code_absent_stated'::text, null::uuid, null::text, null::integer, null::text; return;
  end if;

  -- step 3: exact name, unique at the university
  v_raw := array(select distinct t from (
      select v_t->>'title' t union all select split_part(v_t->>'title', ' | ', 1)
      union all select x->>'text' from jsonb_array_elements(case when jsonb_typeof(v_t->'headings') = 'array' then v_t->'headings' else '[]'::jsonb end) x
       where coalesce((x->>'level')::int, 1) = 1
      union all select jsonb_path_query_first(b, 'lax $.itemListElement[last].name') #>> '{}'
        from jsonb_path_query(coalesce(v_t->'json_ld', 'null'::jsonb), 'lax $.** ? (@."@type" == "BreadcrumbList")') b) z
    where nullif(btrim(t), '') is not null);
  v_titles := array(select distinct security.course_identity_title_key_v1(t) from unnest(v_raw) t
                     where length(security.course_identity_title_key_v1(t)) >= 6);
  if cardinality(v_titles) = 0 then
    return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                        case when v_pool is null then 'no_identity_printed' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
    return;
  end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                    and security.course_identity_title_key_v1(c.canonical_title) = any (v_titles)
                    and (v_pool is null or c.id = any (v_pool)));
  if cardinality(v_ids) = 1 then return query select 'matched'::text, null::text, v_ids[1], 'exact_title'::text, 3, null::text; return; end if;
  if cardinality(v_ids) > 1 then
    return query select 'hold'::text, case when v_pool is null then 'ambiguous_exact_title' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
    return;
  end if;

  -- step 3, parts set aside (stage 5, release 348 §2): only with all.identity_title_ignore_patterns set for the university or its country
  v_ign := security.reader_rule_v1(p_provider, 'all', 'identity_title_ignore_patterns', '[]'::jsonb);
  if jsonb_typeof(v_ign) = 'array' and exists (select 1 from jsonb_array_elements_text(v_ign) pat where nullif(btrim(pat), '') is not null) then
    begin
      v_tkeys := array(select distinct security.course_identity_title_key_v1(security.identity_title_strip_v1(t, v_ign)) from unnest(v_raw) t
                        where length(security.course_identity_title_key_v1(security.identity_title_strip_v1(t, v_ign))) >= 6);
      -- the courses whose name, its parts set aside, equals a page name with its parts set aside
      with cand as (
        select c.id, (select array_agg(security.course_identity_title_key_v1(m[1])) from regexp_matches(c.canonical_title,
                        '(' || (select string_agg('(?:' || btrim(pat) || ')', '|') from jsonb_array_elements_text(v_ign) pat where nullif(btrim(pat), '') is not null) || ')', 'gi') m
                       where length(security.course_identity_title_key_v1(m[1])) > 0) parts
          from catalogue.courses c
         where c.provider_id = p_provider and c.lifecycle_status = 'active'
           and security.course_identity_title_key_v1(security.identity_title_strip_v1(c.canonical_title, v_ign)) = any (v_tkeys)
           and (v_pool is null or c.id = any (v_pool)))
      select (select count(*) from cand)::int,
             array(select cand.id from cand
                    where (select count(*) from cand) = 1
                       or (cand.parts is not null
                           and exists (select 1 from unnest(cand.parts) pt, unnest(v_raw) t where strpos(security.course_identity_title_key_v1(t), pt) > 0)))
        into v_ncand, v_ids;
    exception when invalid_regular_expression then
      return query select 'hold'::text, 'invalid_title_ignore_pattern'::text, null::uuid, null::text, null::integer, null::text; return;
    end;
    if cardinality(v_ids) = 1 then return query select 'matched'::text, null::text, v_ids[1], 'exact_title_parts_ignored'::text, 3, null::text; return; end if;
    -- several courses left and the page prints the part of none, or of more than one: no match, held as an ambiguity
    if v_ncand > 1 then
      return query select 'hold'::text, case when v_pool is null then 'ambiguous_title_parts_ignored' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
      return;
    end if;
  end if;
  return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                      case when v_pool is null then 'no_identity_proof' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
end $function$;

comment on function security.course_identity_outcome_v2(uuid, uuid) is
  'CF-247 s2224 Identity-EveryCountry (stage 5, COORD-S1 releases 347 §2 and 348 §2): the outcome of identity steps 1 to 3 of a stored copy in every country, one row: matched (course, basis, step, scheme), hold (contradiction or ambiguity, named) or refuse (no proof, named). An empty result is never matched.';

create or replace function security.course_identity_v2(p_provider uuid, p_evidence uuid)
returns table(course_id uuid, basis text, step integer, scheme text)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2224 Identity-EveryCountry: the course a stored copy proves (identity steps 1 to 3), only when security.course_identity_outcome_v2 says
  -- matched; a hold or a refusal gives no row (stage 5, release 347 §2: no caller may read an empty identity as matched). Replaces
  -- security.stored_copy_identity_v1 in its callers.
  select o.course_id, o.basis, o.step, o.scheme from security.course_identity_outcome_v2(p_provider, p_evidence) o where o.outcome = 'matched'
$function$;

comment on function security.course_identity_v2(uuid, uuid) is
  'CF-247 s2224 Identity-EveryCountry: identity steps 1 to 3 of a stored copy in every country (register code of the provider country''s scheme, own code, exact name); the matched course of security.course_identity_outcome_v2 only; replaces security.stored_copy_identity_v1.';

-- caller moved to v2: security.case_evidence_in_scope_v1
CREATE OR REPLACE FUNCTION security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
-- CF-247 s2106 (QA-9): a binding counts only for an active course; the stored copy's identity must agree with it, and with no identity the page
-- must be bound to exactly one active course.
-- CF-247 s2110 (release 94 §4(a)): for entry, the university's registered entry source (its exact stored copy, read) is in scope unbound.
-- CF-247 s2114 (releases 96 §2 and 97 §3(a), §6): strict. Raw bindings of this copy are counted first, whatever the course's state, and take
-- precedence: the copy must be bound to exactly one course, that course active and of this university, and any stored identity must name it
-- (an inactive sole binding, two bindings, or an identity that disagrees all refuse, with no fall-through). With no raw binding: the registered
-- entry source (entry only); else a stored identity naming exactly one active course, with no binding of the same address (fragment ignored,
-- so the refusal is the wider one) to another course; else, with no identity, the exact address bound to exactly one course, that course active,
-- or with no such binding one active official link to the same course page.
declare v_url text; v_ident uuid[]; v_tied uuid[]; v_bound uuid[]; v_raw uuid[];  -- CF-247 s2114: v_raw
begin
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = p_evidence;
  if v_url is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false; end if;
  -- another field's configured companion page, and not this field's
  if exists (select 1 from (select distinct s.module from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module <> p_field) f
              cross join lateral jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
              where v_url ~ cp)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                      where v_url ~ cp) then
    return false;
  end if;
  -- GOLD2 order: the stored copy's identity (CRICOS, own code, exact title) must name at most one active course of this university
  v_ident := array(select distinct s.course_id from security.course_identity_v2(p_provider, p_evidence) s
                     join catalogue.courses co on co.id = s.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active');
  if cardinality(v_ident) > 1 then return false; end if;
  -- CF-247 s2114 (96 §2, 97 §6): raw bindings first; any binding takes precedence
  v_raw := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound');
  if cardinality(v_raw) > 0 then
    if cardinality(v_raw) <> 1 then return false; end if;
    if not exists (select 1 from catalogue.courses co where co.id = v_raw[1] and co.provider_id = p_provider and co.lifecycle_status = 'active') then return false; end if;
    return cardinality(v_ident) = 0 or v_ident[1] = v_raw[1];
  end if;
  -- no raw binding: for entry, the university's registered entry source (genuinely unbound evidence only)
  if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.evidence_id = p_evidence and s.status = 'read') then
    return true;
  end if;
  -- GOLD2 path: the identity names exactly one active course, and the same address (fragment ignored) is bound to no other course
  if cardinality(v_ident) = 1 then
    return not exists (select 1 from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                        where g.status = 'bound' and g.course_id <> v_ident[1] and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));
  end if;
  -- no identity: the exact address bound to exactly one course, and that course active; with no such binding, one active official link
  v_tied := array(select distinct g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                   where g.status = 'bound' and e2.source_url = v_url);
  if cardinality(v_tied) > 0 then
    return cardinality(v_tied) = 1
           and exists (select 1 from catalogue.courses co where co.id = v_tied[1] and co.provider_id = p_provider and co.lifecycle_status = 'active');
  end if;
  v_tied := array(select distinct l.course_id from catalogue.course_links l
                    join catalogue.courses co on co.id = l.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                   where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, v_url));
  return cardinality(v_tied) = 1;
end $function$;

-- caller moved to v2: security.course_page_bind_copy_v1
CREATE OR REPLACE FUNCTION security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2122 (release 107 P0-b, Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to.
-- s2124 (release 114 §2, release 113 addendum §3): the view a switched-on module declares, whether a marker, a query or none; an earlier version
-- with the same field block and page view counts.
-- s2128 (release 115 §2, release 116 item 2): none only with a marker; JSON true from the read on every path; none reads under the switched-on
-- version's own digest only.
declare c catalogue.courses; g pipeline.coverage_course_pages; e pipeline.evidence_artifacts; o jsonb; v_job uuid; v_build text; v_at timestamptz;
        v_code text; v_basis text; v_chk jsonb; v_mod text; v_pv jsonb; v_ver int; v_bld text; v_why text; v_detail jsonb := '{}'::jsonb;
        v_event bigint; v_mfst boolean; v_kind text; v_q text; v_qurl text; v_addr text := 'same'; v_mp jsonb;
        v_act_dig text;
        v_scheme text; v_step int;  -- CF-247 s2224 stage 2
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    select * into c from catalogue.courses where id = p_course;
    if c.id is null then v_why := 'unknown_course'; exit; end if;
    select * into g from pipeline.coverage_course_pages where course_id = p_course for update;
    -- CF-247 s2143 (release 116 §5(b)): a mismatch row (an older copy did not prove the course) is recovered by the same checks as a bound one
    if g.course_id is null or g.status not in ('bound', 'mismatch') or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;
    if g.evidence_id is not distinct from p_evidence then v_why := 'already_bound'; exit; end if;
    -- locks, blocks and Layer 4 are respected, never changed
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url', 'all')) then
      v_why := 'locked'; exit; end if;
    if exists (select 1 from pipeline.course_page_blocks b where b.course_id = c.id and b.url = g.url) then v_why := 'blocked'; exit; end if;
    if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id and i.status = 'pending'
                  and i.field_code in ('official_course_link', 'official_course_url', 'course_link')) then
      v_why := 'layer4_pending'; exit; end if;
    select * into e from pipeline.evidence_artifacts where id = p_evidence;
    if e.id is null or e.storage_path is null or e.content_hash is null then v_why := 'no_stored_copy'; exit; end if;
    -- the switched-on module's declared view (s2124: a marker-proved view first, then a declared query, then none; not_found is no view;
    -- s2128: none only with a non-blank marker, release 115 §2)
    select s.module, s.active_version, v.mapping -> 'page_view',
           security.page_view_kind_v1(v.mapping -> 'page_view')  -- CF-247 s2130: by type first; a marker or query only as a non-blank string
      into v_mod, v_ver, v_pv, v_kind
      from pipeline.mapping_module_state s
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = c.provider_id and s.active_version is not null and s.module in ('intakes', 'fees', 'english')
       and jsonb_typeof(v.mapping -> 'page_view') = 'object'
       and security.page_view_kind_v1(v.mapping -> 'page_view') is not null
     order by array_position('{marker,query,none}'::text[], security.page_view_kind_v1(v.mapping -> 'page_view')),
              array_position('{intakes,fees,english}'::text[], s.module)
     limit 1;
    if v_pv is null then v_why := 'no_declared_view'; exit; end if;
    -- the copy: the bound address, or (a declared query) the bound address plus exactly that query; open, owned by the course or its university,
    -- stored (QA HOLD 15:31: ownership by IS TRUE, never a NULL that slips past; an explicit university entity counts, as in s1988)
    if v_kind = 'query' then
      v_q := btrim(v_pv ->> 'query');
      v_qurl := g.url || case when position('?' in g.url) > 0 then '&' else '?' end || v_q;
    end if;
    if e.source_url is not distinct from g.url then v_addr := 'same';
    elsif v_qurl is not null and e.source_url = v_qurl then v_addr := 'declared_query';
    else v_why := 'other_address'; v_detail := jsonb_build_object('copy_url', e.source_url, 'bound_url', g.url, 'declared_query', v_q); exit; end if;
    if e.valid_to is not null and e.valid_to <= now() then v_why := 'closed_copy'; v_detail := jsonb_build_object('valid_to', e.valid_to); exit; end if;
    if (e.entity_id = c.id or e.entity_id = c.provider_id
        or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id)) is not true then
      v_why := 'other_owner'; exit; end if;
    -- the newest signed (fenced) fields_v1 read of these bytes, over every reader version of the bytes (s1574), is selected first; it must then be
    -- on the intended reader build, and its job must have sent a stored version of the university with that version's own digest, which is the
    -- switched-on version or carries the same field block of the module and the same page view (s2121's equivalence; s2124). An older matching
    -- read never stands in for it (QA HOLD 16:22). For none the job must have sent the switched-on version itself (s2128, QA HOLD 3 on #2462)
    v_bld := security.reader_build_intended_v1() ->> 'build';
    select r.output, r.job_id, r.reader_build, r.recorded_at,
           (select a from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
             where a ->> 'provider_id' = c.provider_id::text limit 1)
      into o, v_job, v_build, v_at, v_mp
      from pipeline.reader_job_results r
      left join pipeline.reader_job_manifests m on m.job_id = r.job_id
     where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                     and i.result_reader_version = r.reader_version and i.fenced
                     and i.job_id = r.job_id)  -- QA HOLD 16:50: fenced by the job that stored this result, never by another job's reused item
     order by r.recorded_at desc limit 1;
    v_act_dig := case when security.workflow_requalify_block_v1(
                             (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_ver), v_mod) is not null
                      then security.mapping_module_digest_v1(c.provider_id, v_ver, v_mod) end;
    select exists (select 1 from pipeline.uni_adapter_mapping_versions mv
                    where mv.provider_id = c.provider_id and pg_input_is_valid(v_mp ->> 'mapping_version', 'integer')
                      and mv.version = (v_mp ->> 'mapping_version')::int
                      and nullif(v_mp ->> 'mapping_sha256', '') is not null
                      and v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')
                      and (mv.version = v_ver
                           -- CF-247 s2141 (release 122): or the read's version carries the switched-on version's own full digest (a qualify's saved copy)
                           or v_mp ->> 'mapping_sha256' = (select encode(sha256(convert_to(av.mapping::text, 'UTF8')), 'hex')
                                                             from pipeline.uni_adapter_mapping_versions av
                                                            where av.provider_id = c.provider_id and av.version = v_ver)
                           or (v_kind <> 'none' and v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null
                               and security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig
                               and mv.mapping -> 'page_view' is not distinct from v_pv)))
      into v_mfst;
    if o is null or v_build is distinct from v_bld or not coalesce(v_mfst, false) then
      v_why := 'no_read_under_declared_view';
      v_detail := jsonb_build_object('module', v_mod, 'version', v_ver, 'view', v_kind, 'build', v_bld, 'newest_read',
                                     jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version',
                                                        'declared_view_version', coalesce(v_mfst, false))); exit; end if;
    v_detail := jsonb_build_object('read', jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version'),
                                   'module', v_mod, 'version', v_ver, 'view', v_kind, 'address', v_addr);
    -- identity (GOLD2) on the copy
    v_code := upper(nullif(btrim(c.course_code), ''));
    -- CF-247 s2224 stage 2: the course's own code is a register code when the course holds it as a registration of its country's scheme
    v_scheme := security.course_register_scheme_v1(c.id, v_code);
    if v_code is not null and v_scheme is not null and security.read_prints_register_code_v1(c.provider_id, o, v_code) then
      v_basis := v_scheme || '_code'; v_step := 1;
    else
      select i.basis, i.step into v_basis, v_step from security.course_identity_v2(c.provider_id, e.id) i where i.course_id = c.id limit 1;
    end if;
    if v_step is distinct from 1
       and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.read_register_code_list_v1(c.provider_id, o)) = 'array'
                                                                then security.read_register_code_list_v1(c.provider_id, o) else '[]'::jsonb end) x
                    where upper(x) is distinct from v_code) then
      v_why := 'other_code'; v_detail := v_detail || jsonb_build_object('printed', security.read_register_code_list_v1(c.provider_id, o)); exit; end if;
    -- CF-247 s2130 (QA HOLD #2466 22:21, release 115 §2): for a none view the newest signed read itself prints the course's own code; a
    -- stored-copy fallback (page text title or own code) never stands in for it
    -- CF-247 s2137 (QA HOLD #2474 01:24:33): refused unless the own-code proof on the read is explicitly true (both code keys absent is NULL)
    if v_kind = 'none'
       and (v_code is not null and security.read_prints_register_code_v1(c.provider_id, o, v_code)) is not true then
      v_why := 'identity_not_on_read'; v_detail := v_detail || jsonb_build_object('fallback_basis', v_basis); exit; end if;
    if v_basis is null then v_why := 'identity_unproven'; exit; end if;
    v_chk := security.course_page_check_v1(c.id, g.url, null, v_basis);
    if v_chk ->> 'verdict' is distinct from 'pass' then v_why := 'page_check'; v_detail := v_detail || jsonb_build_object('check', v_chk); exit; end if;
    -- the read found the international view (JSON boolean true), on every path (s2128: no audience-neutral exemption, QA HOLD 2 on #2462)
    if o -> 'international_view' is distinct from 'true'::jsonb then
      v_why := 'not_international_view'; v_detail := v_detail || jsonb_build_object('international_view', o -> 'international_view'); exit; end if;
    exit;
  end loop;

  if v_why is not null then
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('coverage', 'bind_copy_refused', 'course: ' || p_course,
            jsonb_build_object('course_id', p_course, 'evidence_id', p_evidence, 'refused', v_why, 'reason', p_reason, 'lane', p_lane) || v_detail)
    returning id into v_event;
    return jsonb_build_object('bound', false, 'refused', v_why, 'event', v_event, 'course_id', p_course, 'evidence_id', p_evidence) || v_detail;
  end if;

  update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = 'read', read_at = now(), status = 'bound'
   where course_id = c.id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('coverage', 'bind_copy', 'course: ' || c.id,
          jsonb_build_object('course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'identity_basis', v_basis, 'check_rule', v_chk ->> 'rule', 'module', v_mod,
                             'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at,
                                                       'status', g.status),
                             'reason', p_reason, 'lane', p_lane) || v_detail)
  returning id into v_event;
  return jsonb_build_object('bound', true, 'event', v_event, 'course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'old_evidence_id', g.evidence_id,
                            'identity_basis', v_basis, 'module', v_mod) || v_detail;
end $function$;

-- caller moved to v2: security.course_page_rebind_v1
CREATE OR REPLACE FUNCTION security.course_page_rebind_v1(p_course_id uuid, p_url text, p_basis text, p_reason text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text; v_id record;  -- s1988
        v_at timestamptz; v_any uuid;  -- s2164
        v_scheme text;  -- CF-247 s2224 stage 2
begin
  -- CF-247 s2134 (release 120 §2): a NULL or blank address is never bound
  if p_url is null or p_url !~ '\S' then
    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';
  end if;
  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course_id and l.field in ('official_url', 'course_url')) then return 'locked'; end if;
  if exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course_id and b.url = p_url) then return 'blocked'; end if;
  select url into v_old from pipeline.coverage_course_pages where course_id = p_course_id;
  -- s1597 (WP0.6): no page read waits on coverage-read (retired by D22); next_read_at stays empty
  insert into pipeline.coverage_course_pages(course_id, provider_id, url, basis, status, bound_at, next_read_at, read_attempts)
  values (p_course_id, v_pid, p_url, p_basis, 'bound', now(), null, 0)
  on conflict (course_id) do update set url = excluded.url, basis = excluded.basis, status = 'bound', bound_at = now(),
         score = null, runner_up = null, read_status = null, read_at = null, http_status = null, fetched_via = null,
         identity_basis = null, evidence_id = null, candidates = null, leased_until = null, read_attempts = 0, next_read_at = null;
  -- identity from stored evidence: a stored copy of this address with a container reading that prints the course's own CRICOS code (D29).
  -- CF-247 s2164 (release 144 (a)): the university's copies of the address are those filed under the course, under its university (on-demand
  -- captures) or unfiled with the university in their metadata; of those, the newest capture whose latest reading prints the own code is bound
  v_scheme := security.course_register_scheme_v1(p_course_id, v_code);  -- CF-247 s2224 stage 2: the course holds its code on its country's register
  if v_scheme is not null then
    select e.id, r.output, coalesce(e.captured_at, e.created_at) into v_ev, v_out, v_at
      from pipeline.evidence_artifacts e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                     order by x.recorded_at desc limit 1) r on true
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and security.read_prints_register_code_v1(v_pid, r.output, v_code)
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
  end if;
  if v_ev is not null then
    update pipeline.coverage_course_pages set identity_basis = v_scheme || '_code', evidence_id = v_ev, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_res := 'identity ' || v_scheme || '_code from stored evidence (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  elsif (select true from (select x.id from pipeline.evidence_artifacts x where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                     order by x.created_at desc limit 5) z
                    cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id limit 1) then
    -- s1988: the university's stored copy of this address proves this one course (signed reading, same bytes)
    select z.id, z.at, i.basis into v_id from (select x.id, x.created_at, coalesce(x.captured_at, x.created_at) at from pipeline.evidence_artifacts x
                                                where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                                order by x.created_at desc limit 5) z
      cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id order by z.created_at desc limit 1;
    update pipeline.coverage_course_pages set identity_basis = v_id.basis, evidence_id = v_id.id, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_ev := v_id.id; v_at := v_id.at;
    v_res := 'identity ' || v_id.basis || ' from the university''s stored copy (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  else
    -- the newest of the university's copies of the address with a container reading (none of them prints the own code)
    select e.id into v_any
      from pipeline.evidence_artifacts e
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok')
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
    if v_any is not null then
      v_ev := v_any;
      v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';
    else
      v_res := 'identity waits for a container read of a stored copy of this address';
    end if;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('coverage', 'rebind', 'course: ' || p_course_id, jsonb_build_object('course_id', p_course_id, 'old_url', v_old, 'new_url', p_url, 'basis', p_basis,
          'reason', p_reason, 'identity', v_res, 'evidence_id', v_ev, 'captured_at', v_at), null);
  return case when v_old is not distinct from p_url then 'read again: ' else 'relinked: ' end || v_res;
end $function$;

-- caller moved to v2: security.d74_candidate_pages_v1
CREATE OR REPLACE FUNCTION security.d74_course_pages_v1(p_provider uuid, p_job uuid)
 RETURNS TABLE(evidence_id uuid, output jsonb, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed text, course_id uuid, bound boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
        exists(select from catalogue.course_links l where l.course_id=identity.course_id
          and l.status='active' and l.link_type in ('official_course','official') and security.d74_same_course_page_v1(p_provider,l.url,e.source_url))) bound
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id=job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts, nullif(current_setting('cf.d74_proof_pages', true), '') pages, (select security.provider_country_registers_v1(p_provider)) registers) scope  -- s2185 T20: registers from the country's identities  -- gold1-fix item 3: read once per call (D74 one judgement: a scalar subquery, so the planner runs it once, not once per page)
    join catalogue.providers provider on provider.id=p_provider and provider.lifecycle_status='active'
    join ref.provider_types provider_type on provider_type.id=provider.provider_type_id
      and provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))  -- CF-247 s2224 stage 4 (release 346 §2): setting
    join pipeline.reader_job_item_results result on result.job_id=job.id and result.status='ok'
    join pipeline.evidence_artifacts e on e.id=result.evidence_id
    left join lateral (
      select t.output->>'text' printed from pipeline.reader_job_results t  -- v7.2 close: the reading itself, not once per job item
      where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
        and t.status='ok' and nullif(t.output->>'text','') is not null
      order by t.recorded_at desc limit 1
    ) retained on true
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)=any(scope.registers) and upper(btrim(cr.registration_code))=upper(result.output->>lower(cr.scheme))  -- s2224 T20.3 (release 385 §2): the printed code under its own scheme's key
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider,p_job,e.id,e.content_hash,e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t  -- v7.2 close: the reading itself; a fenced item of it is still required
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and nullif(btrim(t.output->>'text'),'') is not null
            and exists(select from pipeline.reader_job_items i where i.evidence_id=t.evidence_id and i.route=t.route
                         and i.result_reader_version=t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists(select from printed_code)
        union all
        -- s1828 (COORD-20261208-452 item 3): the university's own course code in the page address, when the job's mapping declares identity.rule
        -- course_code: the one active course whose active official link address carries the same code (exact, case ignored)
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id=l.course_id and c2.provider_id=p_provider and c2.lifecycle_status='active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists(select from printed_code) and cc.re is not null
           and l.status='active' and l.link_type in ('official_course','official')
           and exists(select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings)='array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id=p_provider and pg_input_is_valid(mm->>'mapping_version','integer')
                          and mv.version=(mm->>'mapping_version')::integer
                       where mm->>'provider_id'=p_provider::text and mv.mapping #>> '{identity,rule}'='course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re))=upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id)=1
    ) identity on true
    where job.id=p_job and job.route='fields_v1' and job.state='done'
      and (scope.pages is null or e.id = any (string_to_array(scope.pages, ',')::uuid[]))  -- CF-247 PR L: a proof chunk's pages only (unset: every page)
      and coalesce(job.finished_at,job.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id'=p_provider::text)
      -- gold1-fix item 3 (GOLD2): only the university's own pages; on a host another university shares, only pages its mapping names
      and security.provider_page_host_v1(p_provider,e.source_url)='own'
      and (not security.d74_host_in_v1(e.source_url,scope.hosts) or security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url))
$function$;

CREATE OR REPLACE FUNCTION security.d74_candidate_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_candidates)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- CF-247 s1997: the course's own international fee page, configured as a companion, proving the same one course
        or (p_field = 'fees' and identity.course_id is not null
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))
        -- CF-247 s2035: an English companion page of a course in the current authorised English scope, proving the same one course
        or (p_field = 'english' and identity.course_id is not null
            and identity.course_id = any (coalesce((select a.keys from security.d74_authorised_scope_v1(p_provider, 'english') a limit 1), '{}'::uuid[]))
            and exists (select from catalogue.course_links l3 where l3.course_id = identity.course_id and l3.status = 'active' and l3.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join lateral (select security.course_register_schemes_v1(p_provider) schemes) reg on cardinality(reg.schemes) > 0  -- CF-247 s2224 stage 2
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))  -- CF-247 s2224 stage 4: setting
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_proved_candidates cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = any (reg.schemes) and upper(btrim(cr.registration_code)) = upper(result.output->>lower(cr.scheme))
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_candidate_rows_pages_v1
CREATE OR REPLACE FUNCTION security.d74_candidate_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_rows)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      -- D74 proves against the stored page text; here only whether it exists (the container proved on the same text)
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- s1988 (#3452): intakes only, a companion copy the university owns that proves this one course from the same signed bytes
        or (p_field = 'intakes' and identity.course_id is not null
            -- s1994 (#3460): the course keeps its active official link, and the copy is one of the university's configured companion pages
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join lateral (select security.course_register_schemes_v1(p_provider) schemes) reg on cardinality(reg.schemes) > 0  -- CF-247 s2224 stage 2
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))  -- CF-247 s2224 stage 4: setting
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_proved_rows cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year and cand.ordinal > 0
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = any (reg.schemes) and upper(btrim(cr.registration_code)) = upper(result.output->>lower(cr.scheme))
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
        union all
        -- s1989: intakes only, no CRICOS printed: the stored copy's exact unique title or main heading (signed reading of the same bytes, one course)
        -- CF-247 s2056: the same intakes title rule as the protected D74 proof (no printed CRICOS; profile permits title; one exact title; code agrees)
        select tt.course_id from (select security.d74_intake_title_identity_v1(p_provider, e.id, security.read_register_code_v1(p_provider, result.output), e.source_url) course_id) tt
         where p_field = 'intakes' and not exists (select from printed_code) and tt.course_id is not null
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_container_rows_pages_v1
CREATE OR REPLACE FUNCTION security.d74_container_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_container_rows)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      -- D74 proves against the stored page text; here only whether it exists (the container proved on the same text)
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- s1988 (#3452): intakes only, a companion copy the university owns that proves this one course from the same signed bytes
        or (p_field = 'intakes' and identity.course_id is not null
            -- s1994 (#3460): the course keeps its active official link, and the copy is one of the university's configured companion pages
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join lateral (select security.course_register_schemes_v1(p_provider) schemes) reg on cardinality(reg.schemes) > 0  -- CF-247 s2224 stage 2
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))  -- CF-247 s2224 stage 4: setting
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_container_rows cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year and cand.ordinal > 0
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = any (reg.schemes) and upper(btrim(cr.registration_code)) = upper(result.output->>lower(cr.scheme))
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
        union all
        -- s1989: intakes only, no CRICOS printed: the stored copy's exact unique title or main heading (signed reading of the same bytes, one course)
        select t.course_id from security.course_identity_v2(p_provider, e.id) t
         where p_field = 'intakes' and not exists (select from printed_code) and t.basis = 'exact_title'
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_deadline_companion_bound_v1
CREATE OR REPLACE FUNCTION security.d74_deadline_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2011: the candidate route's companion binding (s1994) for D74's own deadline proof, printed code only
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.course_identity_v2(p_provider, p_evidence) s where s.course_id = p_course and s.step = 1)
$function$;

-- caller moved to v2: security.d74_fee_companion_bound_v1
CREATE OR REPLACE FUNCTION security.d74_fee_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2006: s1997's fee companion binding (the candidate proof's rule) for D74's own proof
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.course_identity_v2(p_provider, p_evidence) s where s.course_id = p_course)
$function$;

-- caller moved to v2: security.d74_intake_proofs_v1
CREATE OR REPLACE FUNCTION security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (R5 year sources, R6 domestic addresses, R7 date formats, R8 campus
  -- aliases, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
      security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null) year_sources,
      coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job)), pages as (
    -- CF-247 s2056 Engine-IntakeTitleIdentityParity: where the shared page resolver found no course, the intakes title identity (same rule as the
    -- candidate path); binding as the candidate path binds (own host; active official link of the same page, or a configured companion page)
    select p0.evidence_id, p0.output, p0.content_hash, p0.source_url, p0.storage_path, p0.evidence_sha256, p0.printed,
      coalesce(p0.course_id, tt.course_id) course_id,
      case when p0.course_id is not null or tt.course_id is null then p0.bound
           else security.provider_page_host_v1(p_provider, p0.source_url) = 'own' and (
             exists (select from catalogue.course_links l where l.course_id = tt.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                       and security.d74_same_course_page_v1(p_provider, l.url, p0.source_url))
             or (exists (select from catalogue.course_links l2 where l2.course_id = tt.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
                 and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                                     then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                              where p0.source_url ~ cp)
                 and exists (select from security.course_identity_v2(p_provider, p0.evidence_id) s where s.course_id = tt.course_id))) end bound
      from pages0 p0
      left join lateral (select security.d74_intake_title_identity_v1(p_provider, p0.evidence_id, security.read_register_code_v1(p_provider, p0.output), p0.source_url) course_id
                          where p0.course_id is null) tt on true
  ), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or  -- s1801 (R8): the provider's printed campus names
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and  -- fixed: a register name "<name> - <campus>" keeps the campus words
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when (select security.provider_country_currency_v1(p_provider)) is null then 'COUNTRY_NOT_CONFIGURED'  -- s2185 T20: the country's active row of pipeline.coverage_admission_countries
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,r.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, security.read_register_code_v1(p_provider, r.output)) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      -- s1801 (R7, R5): the start printed in one of the date formats; a start printed without its year passes only when another listed source proves the year
      when not (exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                        where coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,fmt)),false))
             or (not security.d74_quote_other_year_only_v1(r.fact->>'quote',p_year)  -- s1959 F: a quote printing another year never borrows the target year
                 and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null
                 and exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                             where coalesce(security.gdam_printed_v1(r.fact->>'quote',
                               to_char(r.read_date,btrim(regexp_replace(fmt,'[[:space:],]*YYYY','','g')))),false))))
        then 'DATE_NOT_IN_QUOTE'
      -- s1805 (COORD-20261208-426 item 6): a start dated on the course page supersedes the same intake with a different date (supersede_if_differs)
      when security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
        r.campus_id,r.read_date,true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id,r.ordinal
$function$;

-- caller moved to v2: security.d74_intake_title_identity_v1
CREATE OR REPLACE FUNCTION security.d74_intake_title_identity_v1(p_provider uuid, p_evidence uuid, p_printed_cricos text, p_source_url text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2056: the one course a stored page's exact title identifies for intakes, under the approved conditions; null otherwise
  with t as materialized (select s.course_id, s.basis from security.course_identity_v2(p_provider, p_evidence) s),
       one as (select (array_agg(distinct t.course_id))[1] course_id from t where t.basis = 'exact_title'
                having count(distinct t.course_id) = 1 and not exists (select from t where t.basis is distinct from 'exact_title')),
       cc as (select security.mapping_course_code_pattern_v1(p_provider) re)
  select one.course_id from one cross join cc
   where nullif(btrim(coalesce(p_printed_cricos, '')), '') is null
     and coalesce(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,rule}', '') = 'cricos_or_title'
     and (cc.re is null or substring(p_source_url from cc.re) is null
          or ((select count(distinct l.course_id) from catalogue.course_links l
                 join catalogue.courses c on c.id = l.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
                where l.status = 'active' and l.link_type in ('official_course', 'official')
                  and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re))) = 1
              and exists (select from catalogue.course_links l where l.course_id = one.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                            and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re)))))
$function$;

-- caller moved to v2: security.intake_fill_gate_v2
CREATE OR REPLACE FUNCTION security.intake_fill_gate_v2(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text, p_takes_deadline boolean, p_families text[], p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2100: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
-- p_year: the year the fill would write (null: the row's own year, else the container's target year).
declare i record; v_out jsonb; v_code text; v_url text; v_hash text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;
        v_facts jsonb; v_proof jsonb;  -- CF-247 s2111
begin
  select x.course_id, x.evidence_id, x.intake_year, c.course_code, c.provider_id into i
    from catalogue.course_intakes x join catalogue.courses c on c.id = x.course_id where x.id = p_intake;
  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- CF-247 s2127 (release 115 item 1(a)): a calendar date only for a course whose study level the declared calendar scope names
  if security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id)) is not null then
    return jsonb_build_object('hold', upper(security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id))));
  end if;
  -- 1. the row's own evidence was read by the container
  select r.output into v_out from pipeline.reader_job_item_results r
   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
  -- 2. GOLD2: the printed registry code is the course's own
  v_code := nullif(btrim(security.read_register_code_v1(i.provider_id, v_out)), '');  -- CF-247 s2224 stage 2
  if v_code is null or upper(v_code) <> upper(coalesce(i.course_code, '')) then return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED'); end if;
  -- 2a. variant (s2100): the printed code resolves to exactly one active course of the university, and it is this one (the reader's resolver)
  if (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr
        join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = i.provider_id and c2.lifecycle_status = 'active'
       where lower(cr.scheme) = any (security.course_register_schemes_v1(i.provider_id)) and upper(btrim(cr.registration_code)) = upper(v_code)) is distinct from array[i.course_id] then
    return jsonb_build_object('hold', 'VARIANT_MISMATCH');
  end if;
  select e.source_url, e.content_hash into v_url, v_hash from pipeline.evidence_artifacts e where e.id = i.evidence_id;
  -- 2b. binding (s2100): the course's own active official page, or a configured companion page whose stored copy is this course (as the reader path)
  v_cp := security.reader_rule_v1(i.provider_id, 'intakes', 'companion_pages', '[]'::jsonb);
  if v_url is null or not (
       exists (select from catalogue.course_links l where l.course_id = i.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                 and security.d74_same_course_page_v1(i.provider_id, l.url, v_url))
       or (exists (select from catalogue.course_links l2 where l2.course_id = i.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
           and exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_cp) = 'array' then v_cp else '[]'::jsonb end) cp where v_url ~ cp)
           and exists (select from security.course_identity_v2(i.provider_id, i.evidence_id) s where s.course_id = i.course_id))) then
    return jsonb_build_object('hold', 'OFFICIAL_COURSE_BINDING_MISSING');
  end if;
  -- 3. audience: not a domestic view (rule key all.domestic_view_patterns)
  if security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW'); end if;
  -- 3a. audience (s2100): the container proved the international view, as the reader path requires
  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
  -- 3b. audience (s2100): the page does not exclude international students (rule key all.capture_domestic_patterns; no row: no words)
  v_excl := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'all', 'capture_domestic_patterns', '[]'::jsonb));
  v_years := v_out->'year_presence'->'intake_years';
  if v_excl is not null or jsonb_typeof(v_years) is distinct from 'array' then
    -- the retained page reading (on the primary key: evidence and route), only when a check needs the page text
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text from pipeline.reader_job_results t
     where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    v_text := coalesce(v_text, p_page_text);
  end if;
  if v_excl is not null and coalesce(v_text, '') ~* v_excl then return jsonb_build_object('hold', 'AUDIENCE_INTERNATIONAL_EXCLUDED'); end if;
  -- 3c. target year (s2100): the year being dated is one the page prints; a page that prints no year keeps the calendar's year
  v_year := coalesce(p_year, i.intake_year,
                     case when pg_input_is_valid(v_out->'year_presence'->>'target_year', 'integer') then (v_out->'year_presence'->>'target_year')::int end);
  if v_year is null then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
  -- CF-247 s2111 (release 96 item 1(a); QA-10): the commencement year is proved only by the container's signed match for this course's
  -- commencement block and term (the d74_proof intakes rows of the evidence's own latest fields_v1 read on the confirmed intended reader build,
  -- quote on page; the fact's own quote, never its year_quote, so a fee or other heading never proves a dated term). The matched wording can only
  -- refuse: an explicit other year, or more than one year, next to the planned term holds the row. Whole-page year inference is gone (no
  -- search of the retained page text for a dated term). A term no signed match dates keeps the approved calendar rule below (s2100 3c).
  select coalesce(jsonb_agg(rw->'fact'), '[]'::jsonb) into v_facts
    from (select r.output from pipeline.reader_job_item_results r
           where r.evidence_id = i.evidence_id and r.status = 'ok' and r.route = 'fields_v1'
             and r.reader_build = (select b->>'build' from (select security.reader_build_intended_v1() b) z where b->>'state' = 'confirmed')
           order by r.recorded_at desc limit 1) o
    cross join lateral jsonb_array_elements(case when jsonb_typeof(o.output->'d74_proof'->'rows') = 'array' then o.output->'d74_proof'->'rows' else '[]'::jsonb end) x
    cross join lateral jsonb_array_elements(case when x->>'field' = 'intakes' and jsonb_typeof(x->'rows') = 'array' then x->'rows' else '[]'::jsonb end) rw
   where rw->'checks'->'quote_on_page' = 'true'::jsonb and jsonb_typeof(rw->'fact') = 'object';
  v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);
  if v_proof ? 'hold' then return jsonb_build_object('hold', v_proof->>'hold'); end if;
  if v_proof->>'basis' is distinct from 'signed_match' then
    -- the approved calendar rule for a term the page does not date: page-wide years only ever refuse, never prove (s2100 3c)
    if jsonb_typeof(v_years) = 'array' then
      if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
    elsif security.d74_quote_other_year_only_v1(v_text, v_year) then
      return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED');
    end if;
  end if;
  -- 4. term family: when the page names any calendar family, the planned period's family must be one of them
  v_named := array(select f from unnest(coalesce(p_families, '{}'::text[])) f
                    where btrim(f) <> '' and coalesce(p_page_text, '') ~* ('\m' || regexp_replace(f, '[ _-]+', '[ _-]*', 'g') || 's?\M'));
  v_plan := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]*[0-9]+$', '') from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(p) <> '');
  if cardinality(v_named) > 0 and cardinality(v_plan) > 0 and not (v_plan <@ array(select lower(x) from unnest(v_named) x)) then
    return jsonb_build_object('hold', 'TERM_FAMILY_NOT_BOUND');
  end if;
  -- 5. a calendar closing date: never from a hedged sentence (rule key intakes.deadline_hedge_patterns); no rule set holds it
  if coalesce(p_takes_deadline, false) then
    v_hedge := security.reader_rule_v1(i.provider_id, 'intakes', 'deadline_hedge_patterns', null);
    if v_hedge is null or jsonb_typeof(v_hedge) <> 'array' or not exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '') then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_HEDGE_RULE_NOT_SET');
    elsif exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '' and coalesce(p_deadline_quote, '') ~* h) then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_NOT_PROVED_FOR_COURSE');
    end if;
  end if;
  return v_res;
end $function$;

-- caller moved to v2: security.admit_now_description_proofs_v1 (s2228, merged after the caller list was first read; S1-Build 28 Dec 2026
-- 23:43 AEDT): unchanged except the identity call, which reads course_id and basis only
CREATE OR REPLACE FUNCTION security.admit_now_description_proofs_v1(p_courses uuid[])
 RETURNS TABLE(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, storage_path text, captured_at timestamp with time zone, description text, sentences jsonb, reason text, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with req as materialized (
    select distinct x id from unnest(coalesce(p_courses, '{}'::uuid[])) x where x is not null),
  base as materialized (
    select r.id course_id, c.provider_id, c.lifecycle_status, nullif(btrim(coalesce(c.description, '')), '') cur,
           g.status bind_status, g.evidence_id,
           e.source_url, e.content_hash, e.storage_path, e.captured_at
      from req r
      left join catalogue.courses c on c.id = r.id
      left join pipeline.coverage_course_pages g on g.course_id = r.id and g.status = 'bound'
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id),
  judged as materialized (
    select b.*,
           (select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = b.course_id), 'basis', min(i.basis))
              from security.course_identity_v2(b.provider_id, b.evidence_id) i where b.evidence_id is not null) ident,
           (select jsonb_build_object('job_id', q.job_id, 'output', q.output) from pipeline.reader_job_results q
             where q.evidence_id = b.evidence_id and q.route = 'description_v1' and q.status = 'ok' and q.evidence_sha256 is not distinct from b.content_hash
             order by q.recorded_at desc limit 1) rd,
           (select t.output from pipeline.reader_job_results t
             where t.evidence_id = b.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from b.content_hash
             order by t.recorded_at desc limit 1) pt
      from base b),
  lead as materialized (
    select j.*, case when j.rd->'output'->>'status' = 'read' and j.rd->'output'->>'source' = 'section'
                     then security.description_passage_lead_v1(j.rd->'output'->>'passage') end ld
      from judged j),
  checked as materialized (
    select l.*, case when l.ld->>'text' is not null then security.description_text_check_v1('course', l.ld->>'text') end shape
      from lead l),
  decided as materialized (
    select k.*, case
           when k.provider_id is null then 'COURSE_UNKNOWN'
           when k.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
           when k.cur is not null then 'FIELD_ALREADY_FILLED'
           when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = k.course_id and m.field in ('description', 'course_description', 'all')) then 'MANUAL_LOCK'
           when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k.course_id
                          and i.field_code = 'course_description_first_read' and i.status = 'pending') then 'LAYER4_PENDING'
           when k.evidence_id is null then 'NO_BOUND_PAGE'
           when k.storage_path is null or k.content_hash is null then 'RETAINED_HASH_MISMATCH'
           when security.provider_page_host_v1(k.provider_id, k.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
           when coalesce((k.ident->>'n')::int, 0) <> 1 or (k.ident->>'this')::boolean is distinct from true then 'IDENTITY_NOT_THIS_COURSE'
           when k.rd is null then 'DESCRIPTION_NOT_READ'
           when k.rd->'output'->>'status' is distinct from 'read' then 'DESCRIPTION_' || upper(coalesce(k.rd->'output'->>'status', 'no_status'))
           when k.rd->'output'->>'source' is distinct from 'section' then 'DESCRIPTION_SOURCE_' || upper(coalesce(k.rd->'output'->>'source', 'none'))
           when k.ld->>'text' is null then coalesce(k.ld->>'reason', 'DESCRIPTION_NO_SENTENCES')
           when k.pt is null or coalesce(k.pt->>'text', '') = '' or not coalesce(security.page_text_complete_v1(k.evidence_id, k.content_hash), false) then 'PAGE_TEXT_NOT_READ'
           when exists (select 1 from jsonb_array_elements_text(k.ld->'sentences') s where not coalesce(security.gdam_printed_v1(k.pt->>'text', s), false))
             then case when coalesce((k.pt->>'text_truncated')::boolean, false) then 'PAGE_TEXT_TRUNCATED' else 'QUOTE_NOT_ON_PAGE' end
           when coalesce(jsonb_array_length(k.shape->'banned'), 0) > 0 then 'DESCRIPTION_POLICY'
           when not coalesce((k.shape->>'ok')::boolean, false) then 'DESCRIPTION_SHAPE'
           when exists (select 1 from catalogue.courses o where o.provider_id = k.provider_id and o.id <> k.course_id and o.lifecycle_status = 'active'
                          and lower(btrim(o.description)) = lower(k.ld->>'text')) then 'DUPLICATE_TEXT'
           else 'ROW_VERIFIED' end reason
      from checked k)
  select d.course_id, d.provider_id, d.evidence_id, nullif(d.rd->>'job_id', '')::uuid, d.source_url, d.content_hash, d.storage_path, d.captured_at,
         d.ld->>'text', coalesce(d.ld->'sentences', '[]'::jsonb), d.reason,
         case
           when d.reason = 'IDENTITY_NOT_THIS_COURSE' then 'identity rows ' || coalesce(d.ident->>'n', '0') || case when (d.ident->>'this')::boolean is false then ', names another course' else '' end
           when d.reason in ('DESCRIPTION_SHAPE', 'DESCRIPTION_POLICY') then d.shape->>'problems'
           when d.reason in ('ROW_VERIFIED', 'DUPLICATE_TEXT', 'QUOTE_NOT_ON_PAGE', 'PAGE_TEXT_TRUNCATED')
             then 'sentences kept ' || coalesce(d.ld->>'kept', '0') || ' of ' || coalesce(d.ld->>'available', '0')
           when d.reason in ('DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT', 'DESCRIPTION_NO_SENTENCES', 'DESCRIPTION_NOT_OPENING')
             then 'sentences in the opening read ' || coalesce(d.ld->>'available', '0')
         end
    from decided d
$function$;

-- stage 2: security.reader_job_admit_fees_v1 (the printed register code of the provider country's scheme, not the CRICOS key)
CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose printed register code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
-- CF-247 s2151 (release 115b): a reading with year_basis fee_schedule (the page prints no year) is written only when the university's registered fee
-- list proves the year (security.fee_page_schedule_year_v1), marked indicative; both evidence ids are kept in pipeline.fee_page_year_proofs
declare j pipeline.reader_jobs%rowtype; v_rows jsonb; v_held jsonb; v_out jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  with base as (
    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id, c.course_code, g.bound_evidence_id, g.bound_url,
           (r.output->'fee'->>'year_basis') is not distinct from 'fee_schedule' sy,
           -- CF-247 s2224 stage 5 (release 347 §2): the identity outcome acts first. Only "matched" for this very course goes on: a contradiction or an
           -- ambiguity is held and no proof is refused, each with its named reason; an empty identity is never matched and no single printed code is
           -- read in its place. A name or own-code match (step 2 or 3) counts only on the course's bound page itself (stage 3, release 337 §2).
           -- T20.4 (release 385 §2): a university whose country has no active admission row goes on to the writer, which holds it
           -- COUNTRY_NOT_CONFIGURED and writes nothing, the same reason and order as D74 (country first); identity is not read for it here
           case when (select security.provider_country_currency_v1(c.provider_id)) is null then null
                when idn.id_outcome is null then 'IDENTITY_REFUSED:no_identity_outcome'
                when idn.id_outcome = 'hold' then 'IDENTITY_HELD:' || coalesce(idn.id_reason, '')
                when idn.id_outcome is distinct from 'matched' then 'IDENTITY_REFUSED:' || coalesce(idn.id_reason, '')
                when idn.id_course is distinct from g.course_id then 'IDENTITY_HELD:identity_names_another_course'
                when idn.id_step > 1 and r.evidence_id is distinct from g.bound_evidence_id then 'IDENTITY_REFUSED:name_proof_not_on_bound_page' end id_block,
           -- CF-247 s2182 T09, stage 5 (release 347 §3): read with the fees settings version that is active; otherwise held by name, never left out unlisted
           coalesce(security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees'), false) map_ok,
           -- CF-247 s1966 part 2; s2224 stage 6 (release 349 §1): a reading the typed check does not admit is listed by name (TYPED_HELD), never
           -- left out unlisted
           coalesce(security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount'), false) typed_ok
      from pipeline.reader_job_item_results r
      -- CF-247 s2167 (release 147): the course's bound page, or the bound page whose switched-on fees view this signed copy is
      join lateral (select g0.course_id, g0.evidence_id bound_evidence_id, g0.url bound_url
                      from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                    union all
                    (select g1.course_id, g1.evidence_id, g1.url
                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw
                       join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound'
                      order by g1.bound_at desc nulls last limit 1)) g on true
      join catalogue.courses c on c.id = g.course_id
      -- CF-247 s2224 stage 3 (release 337 §2, 344 §2), stage 5 (release 347 §2): the identity outcome of the stored copy, steps 1 to 3
      -- (security.course_identity_outcome_v2: one row, matched, hold or refuse)
      left join lateral (select o.outcome id_outcome, o.reason id_reason, o.course_id id_course, o.step id_step
                           from security.course_identity_outcome_v2(c.provider_id, r.evidence_id) o limit 1) idn on true
     where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
       and (r.output->'fee'->>'year') ~ '^[0-9]{4}$'
       -- CF-247 s2183 T10: a reading whose year or amount has not the form D74 accepts is left out and listed (malformed_readings), never corrected
       and (r.output->'fee'->>'amount' is null or r.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$')
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
  ), chk0 as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck,
           -- CF-247 s2182 T07 (b): the level band D74 asks (security.d74_fee_level_reason_v2); a fee outside it is held, never written
           coalesce(security.d74_fee_level_reason_v2(b.course_id, case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end,
                                            coalesce(b.output->>'fee_period', 'year')) = 'FEE_OUTSIDE_LEVEL_BAND', false) off_level,
           -- CF-247 s2224 stage 4 (release 346 §1), stage 6 (release 349 §1): the audience check of the course's signed bound page (rule key
           -- all.audience_patterns, label not_offered; configuration): every outcome but null is held with a named reason, never written
           security.page_audience_outcome_v1(b.provider_id, b.bound_evidence_id) aud
      from base b
  ), chk as (
    select k0.*,
           case when k0.aud is null then null
                when k0.aud->>'outcome' = 'hold' then 'AUDIENCE_PATTERN_INVALID:' || coalesce(k0.aud->>'detail', '')
                when k0.aud->>'outcome' = 'unread' then 'AUDIENCE_UNREAD:' || coalesce(k0.aud->>'reason', '')
                -- a declared international view (a copy other than the bound page, claiming the international view) that the signed course page contradicts
                when k0.evidence_id is distinct from k0.bound_evidence_id
                  then 'INTERNATIONAL_VIEW_CONTRADICTED:bound page ' || coalesce(k0.bound_evidence_id::text, '') || ' prints: ' || coalesce(k0.aud->>'words', '')
                else 'NOT_OFFERED_TO_INTERNATIONAL:bound page ' || coalesce(k0.bound_evidence_id::text, '') || ' prints: ' || coalesce(k0.aud->>'words', '') end no_offer
      from chk0 k0
  )
  select coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'fee_year', (k.output->'fee'->>'year')::int, 'amount', (k.output->'fee'->>'amount')::numeric,
           'period', coalesce(k.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(k.provider_id), 'evidence_id', k.evidence_id,
           'row_text', k.output->'fee'->>'quote', 'source_fee_key', lower(coalesce(nullif(btrim(security.read_register_code_v1(k.provider_id, k.output)), ''), btrim(k.course_code))) || ':international:' || coalesce(k.output->'fee'->>'year', '') || ':' || coalesce(k.output->>'fee_period', 'year') || ':page',
           'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,
           'notes', case when k.evidence_id is distinct from k.bound_evidence_id
                         then 'declared fees view of the bound page ' || coalesce(k.bound_url, '') || ' (evidence ' || coalesce(k.bound_evidence_id::text, '')
                              || '), read from the stored copy ' || k.evidence_id::text || ' | ' else '' end
                    || case when k.sy then 'indicative: the course page prints no year; year ' || (k.output->'fee'->>'year') || ' from the university''s fee list '
                                        || (k.ck->>'schedule_key') || ' (evidence ' || (k.ck->>'schedule_evidence_id') || '), which prints the same amount | ' else '' end
                    || 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(k.output->'fee'->>'quote', ''),
           'year_from_schedule', case when k.sy then k.ck end)) filter (where k.id_block is null and k.map_ok and k.no_offer is null and k.typed_ok and not k.off_level and (not k.sy or coalesce((k.ck->>'ok')::boolean, false))), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', case when k.id_block is not null then split_part(k.id_block, ':', 1) when not k.map_ok then 'MAPPING_VERSION_NOT_ACTIVE'
                                                              when k.no_offer is not null then split_part(k.no_offer, ':', 1) when not k.typed_ok then 'TYPED_HELD'
                                                              when k.off_level then 'FEE_OUTSIDE_LEVEL_BAND' else k.ck->>'reason' end,
                                               'detail', case when k.id_block is not null then substr(k.id_block, strpos(k.id_block, ':') + 1)
                                                              when not k.map_ok then 'the job was not read with the university''s active fees settings version'
                                                              when k.no_offer is not null then substr(k.no_offer, strpos(k.no_offer, ':') + 1)
                                                              when not k.typed_ok then 'the typed check did not admit this reading' else k.ck->>'detail' end))
                  filter (where k.id_block is not null or not k.map_ok or k.no_offer is not null or not k.typed_ok or k.off_level or k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
    into v_rows, v_held
    from chk k;
  v_out := security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
  insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)
  select distinct on ((x->>'fee_id')::uuid) (x->>'fee_id')::uuid, (w->>'course_id')::uuid, (w->>'fee_year')::int, (w->>'amount')::numeric, (w->>'evidence_id')::uuid,
         w->'year_from_schedule'->>'schedule_key', (w->'year_from_schedule'->>'schedule_evidence_id')::uuid, p_job
    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) x
    join jsonb_array_elements(v_rows) w on w->>'course_id' = x->>'course_id' and w->>'source_fee_key' = x->>'source_fee_key'
   where jsonb_typeof(w->'year_from_schedule') = 'object' and x->>'outcome' in ('admitted', 'unchanged') and x->>'fee_id' is not null
   order by (x->>'fee_id')::uuid, (w->>'evidence_id')
  on conflict (fee_id) do update set amount = excluded.amount, page_evidence_id = excluded.page_evidence_id, schedule_key = excluded.schedule_key,
                                     schedule_evidence_id = excluded.schedule_evidence_id, job_id = excluded.job_id, recorded_at = now();
  -- CF-247 s2167 (release 147): the rows read from a declared view name both the view copy and the bound page
  return v_out || jsonb_build_object('page_fee_year_held', v_held,
    -- CF-247 s2183 T10: the readings left out because their year or amount is malformed; the other readings of the job go on
    'malformed_readings', coalesce((select jsonb_agg(r.evidence_id order by r.evidence_id) from pipeline.reader_job_item_results r
       where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null
         and (r.output->'fee'->>'year' !~ '^[0-9]{4}$' or r.output->'fee'->>'amount' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$')), '[]'::jsonb),
    -- CF-247 s2182 T09: the universities whose readings were not made with their active fees version, so none of their fees was written
    'mapping_version_held', coalesce((select jsonb_agg(distinct m->>'provider_id') from pipeline.reader_job_manifests mf
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
       where mf.job_id = p_job and pg_input_is_valid(m->>'provider_id', 'uuid')
         and not security.d74_job_mapping_active_v1((m->>'provider_id')::uuid, p_job, 'fees')), '[]'::jsonb),
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active,  -- CF-247 s2182 T09: read with the start dates version that is active
           -- CF-247 s2224 stage 4 (release 346 §1), stage 6 (release 349 §1): the audience check of the course's signed bound page (rule key
           -- all.audience_patterns, label not_offered; configuration); every outcome but null is held by name
           security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud, res.evidence_id is distinct from g.bound_evidence_id via_view,
           -- CF-247 s1966 part 2; s2224 stage 6 (release 349 §1): a start the typed check does not admit is listed by name, never left out unlisted
           coalesce(security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date'), false) typed_ok,
           -- CF-247 s2224 stage 5 (release 347 §2): the identity outcome of the stored copy acts first (as in the fee writer): only "matched" for this
           -- very course goes on; a contradiction or an ambiguity is held, no proof refused, each by name; an empty identity is never matched
           case when idn.id_outcome is null then 'refused:no_identity_outcome'
                when idn.id_outcome = 'hold' then 'held:identity_' || coalesce(idn.id_reason, '')
                when idn.id_outcome is distinct from 'matched' then 'refused:identity_' || coalesce(idn.id_reason, '')
                when idn.id_course is distinct from g.course_id then 'held:identity_names_another_course' end id_block,
           -- the read names the course by its own register code (unchanged rule, now named when it does not)
           security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url) names_course
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url, g0.evidence_id bound_evidence_id from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url, g1.evidence_id
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      -- CF-247 s2224 stage 5 (release 347 §2): identity steps 1 to 3 of the stored copy (security.course_identity_outcome_v2: one row)
      left join lateral (select o.outcome id_outcome, o.reason id_reason, o.course_id id_course
                           from security.course_identity_outcome_v2(c.provider_id, res.evidence_id) o limit 1) idn on true
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read'
       -- CF-247 s2156 (release 137): security.intake_read_names_course_v1 still decides; stage 5 lists a reading it refuses by name (below)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    -- CF-247 s2224 stage 5 (release 347 §2): identity first, then the read's own register code; each refusal or hold named, nothing written
    if r.id_block is not null then v_res := jsonb_build_object('outcome', split_part(r.id_block, ':', 1), 'reason', substr(r.id_block, strpos(r.id_block, ':') + 1));
    elsif not coalesce(r.names_course, false) then v_res := jsonb_build_object('outcome', 'refused', 'reason', 'read_does_not_name_course');
    elsif not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');
    -- CF-247 s2224 stage 4 (release 346 §1): a start on a course whose bound page says it is not offered to international students is held, never written
    -- stage 6 (release 349 §1): an invalid pattern, a page that cannot be checked and a declared international view the course page contradicts
    -- each hold with their own reason; a start the typed check does not admit is listed (typed_held)
    elsif r.aud->>'outcome' = 'hold' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_pattern_invalid', 'detail', r.aud->>'detail');
    elsif r.aud->>'outcome' = 'unread' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_unread', 'detail', r.aud->>'reason');
    elsif r.aud->>'outcome' = 'not_offered' and r.via_view then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'international_view_contradicted', 'detail', r.aud->>'words');
    elsif r.aud is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'not_offered_to_international', 'detail', r.aud->>'words');
    elsif not r.typed_ok then v_res := jsonb_build_object('outcome', 'held', 'reason', 'typed_held');
    -- s2185 T14: a named campus that cannot be placed is held, never written for the whole course; a date withdrawn from this very copy is held
    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'campus_unproved');
    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id) then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');  -- CF-247 s2183 T10
    -- CF-247 s2189 (Untether-Core, releases 215 §4 (iv) and 213 §2): a dated start stands on the read's international view (JSON true), as the month-only
    -- rule below and D74 (DOMESTIC_VIEW_SELECTED, INTERNATIONAL_VIEW_UNPROVED) already require; a domestic or unproved view is held, never written
    elsif r.d is not null and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'dated_audience_not_proved');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$;

-- CF-247 s2224 stage 5 (COORD-S1 release 348 §1): the same provider type list in six more D74 functions reads the setting d74.proof_provider_types
-- (today's two values, so nothing changes at release). Each live definition is the one read in the pre-flight (md5 above); only its fixed list
-- in ('university', 'university_college') is replaced, the expected number of times, so the rest is byte for byte; the read-back of each equals
-- the definition written. No value is written here.
do $six$
declare
  f record; v_def text; v_new text; v_n int;
  v_set constant text := $$= any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))$$;
begin
  for f in select * from (values
      ('security.d74_field_candidates_v1(integer,integer)', 'df70f574dd705c5ba97750f5e19d50e4', 1),
      ('security.d74_intake_candidates_v1(integer,integer)', 'c8d5d8a9bfb18ca3234f255222d51221', 1),
      ('security.admit_field_candidates_v1(integer,integer)', '86aa98e482adb9946763da1a2f398da4', 1),
      ('security.admit_intake_candidates_v1(integer,integer)', '61b2d186fa6ad8579a03f4f9e867fe4b', 1),
      ('security.admit_ready_tick_v1()', '90a858e183d570f2a8c0825591dd4663', 1),
      ('security.d74_course_monitor_recheck_v1()', '795b1b65799957a5d76df83fc8243fbc', 2)) x(fn, m, n)
  loop
    v_def := pg_get_functiondef(f.fn::regprocedure);
    if md5(v_def) <> f.m then raise exception 's2224 stage 5: % differs from the definition read', f.fn; end if;
    v_n := (select count(*) from regexp_matches(v_def, $$in \('university',\s?'university_college'\)$$, 'g'));
    if v_n <> f.n then raise exception 's2224 stage 5: % has % provider type lists, expected %', f.fn, v_n, f.n; end if;
    v_new := regexp_replace(v_def, $$in \('university',(\s?)'university_college'\)$$, v_set, 'g');
    execute v_new;
    if md5(pg_get_functiondef(f.fn::regprocedure)) <> md5(v_new) then raise exception 's2224 stage 5: % read back differs from the definition written', f.fn; end if;
  end loop;
end $six$;

-- CF-247 s2224 T20.3 (COORD-S1 release 385 §2): the three T20.3 functions that the acceptance cases load are written in full here, so the
-- cases test this text; each is the live definition read in the pre-flight with only the named expressions changed. The reason a course is not
-- active is named from the printed code under its own scheme's key, among the provider country's register schemes (Australia: cricos, as before);
-- the start writer's own-code test (intake_read_names_course_v1) reads the code and code list the same way.
CREATE OR REPLACE FUNCTION security.d74_inactive_course_reason_v1(p_provider uuid, p_evidence uuid, p_printed text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v text;
begin
  if nullif(btrim(p_printed), '') is not null then
    select 'COURSE_' || upper(min(c.lifecycle_status)) into v
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
     where lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and upper(btrim(cr.registration_code)) = upper(btrim(p_printed))
    having count(distinct c.id) = 1 and bool_and(c.lifecycle_status in ('suspended', 'inactive', 'archived'));
  elsif p_evidence is not null then
    select 'COURSE_' || upper(min(c.lifecycle_status)) into v
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
     where lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider))
       and upper(btrim(cr.registration_code)) in (select upper(btrim(security.read_register_code_v1(p_provider, r.output))) from pipeline.reader_job_results r  -- by its key (evidence_id first)
                                                   where r.evidence_id = p_evidence and r.status = 'ok' and nullif(btrim(security.read_register_code_v1(p_provider, r.output)), '') is not null)
    having count(distinct c.id) = 1 and bool_and(c.lifecycle_status in ('suspended', 'inactive', 'archived'));
  end if;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed.
  -- PR-A A5: also returns the period the reader gave; a period outside the annual family is proved by fees.period_patterns and banded by its own
  -- settings; a fee is compared only with live fees of its own period family (never converted). PR-A A4: the year proof has the reader job.
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount,
      coalesce(p.output#>>'{fee,period}',p.output->>'fee_period','') fee_period_read,
      p.output#>>'{fee,period_quote}' fee_period_quote,
      -- CF-247 s2006: the course's own fee page, configured as a companion (s1997), proving the same one course
      (p.bound is distinct from true and security.d74_fee_companion_bound_v1(p_provider, p.evidence_id, p.source_url, p.course_id)) companion
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when (select security.provider_country_currency_v1(p_provider)) is null then 'COUNTRY_NOT_CONFIGURED'  -- s2185 T20: the country's active row of pipeline.coverage_admission_countries
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true and not f.companion then coalesce(case when f.course_id is null then security.d74_inactive_course_reason_v1(p_provider, f.evidence_id, security.read_register_code_v1(p_provider, f.output)) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      -- v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the university's own international page, bound to the course, prints
      -- only an earlier year's fee (the quote prints that year and is on the page): the reporting year is not published; the earlier value stays
      when f.fee->>'year' ~ '^[0-9]{4}$' and (f.fee->>'year')::integer < p_year
        and coalesce(security.gdam_printed_v1(f.quote, f.fee->>'year'), false)
        and f.printed is not null and coalesce(security.gdam_printed_v1(f.printed, f.quote), false) then 'FEE_YEAR_NOT_PUBLISHED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_quote_other_year_only_v1(f.quote,p_year)  -- s1959 F: a quote printing another year never borrows the target year
        or (f.fee->>'year_basis' is distinct from 'fee_schedule'  -- CF-247 s2151: a page fee with no printed year takes its year from the fee list below
            and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null) then 'TARGET_YEAR_UNPROVED'
      -- CF-247 s2151 (release 115b): the year of a page fee printed with no year comes only from the university's registered fee list
      when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)
        then coalesce(security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'reason','TARGET_YEAR_UNPROVED')
      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it
      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb)) dx
        where coalesce(f.printed, '') ~* replace(dx, '{year}', p_year::text)) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider)),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      -- CF-247 s2006: a companion amount is first-year by its own wording (s1997, s2000), or it is held
      when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      -- s1967 Engine-FirstYearFeeBasis step 1: an annual reading whose quote or period quote prints another period's wording is unproved
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording
      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not security.d74_fee_first_year_v1(p_provider, f.quote)  -- CF-247 s2006: first-year wording proves a first-year basis
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote)
          and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,
          case when coalesce(security.gdam_printed_v1(f.printed,f.fee_period_quote),false) and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)
            and not coalesce(f.quote ~* cfg.basis_rx,false) then f.fee_period_quote end) then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount and trim(row.currency_code)=(select security.provider_country_currency_v1(p_provider)) and (security.fee_basis_family_v1(row.basis) is not distinct from security.fee_basis_family_v1(f.fee_period_read) or security.fee_basis_family_v1(row.basis)='total' and security.fee_basis_family_v1(f.fee_period_read)='annual' and security.course_under_a_year_v1(f.course_id)))) then 'FIELD_ALREADY_FILLED'  -- s2185 T18 (2): the same amount is filled only with the same basis and currency (C44: a course under a year keeps its whole-course fee)
      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0); PR-A A5: a live tuition row of another period family (a course total, a semester fee) is a conflict for a
      -- person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and (security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read) or trim(row.currency_code)<>(select security.provider_country_currency_v1(p_provider)))) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    -- CF-247 s2006: a stated first-year fee is first_year, never annual
    case when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and security.d74_fee_first_year_v1(p_provider, f.quote)
         then 'first_year' else f.fee_period_read end
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read) reason) band
  order by f.evidence_id
$function$;

CREATE OR REPLACE FUNCTION security.intake_read_names_course_v1(p_course uuid, p_code text, p_output jsonb, p_url text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_provider uuid; v_code text; v_list jsonb;
begin
  if p_course is null or nullif(btrim(coalesce(p_code, '')), '') is null or p_output is null then return false; end if;
  -- CF-247 s2224 T20.3 (release 385 §2): the printed code and code list are read under the key of the course's own register scheme
  -- (security.read_register_code_v1 and read_register_code_list_v1; Australia: cricos and cricos_codes, the same keys as before)
  select c.provider_id into v_provider from catalogue.courses c where c.id = p_course;
  v_code := security.read_register_code_v1(v_provider, p_output);
  v_list := security.read_register_code_list_v1(v_provider, p_output);
  -- the read's primary code is the course's own: unchanged rule
  if upper(coalesce(v_code, '')) = upper(p_code) then return true; end if;
  -- a combined page: the course's own code is a non-blank string element of the signed cricos_codes ...
  if jsonb_typeof(v_list) is distinct from 'array' then return false; end if;
  if not exists (select 1 from jsonb_array_elements(v_list) x
                  where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '' and upper(btrim(x #>> '{}')) = upper(btrim(p_code))) then
    return false;
  end if;
  -- ... and the page identity check passes for this course and page (shared_page, unproven, level and the rest stay refusals)
  if nullif(btrim(coalesce(p_url, '')), '') is null then return false; end if;
  return coalesce(security.course_page_check_v1(p_course, p_url) ->> 'verdict', '') = 'pass';
end $function$;

-- CF-247 s2224 T20.3 (COORD-S1 release 385 §2): one key rule for D74 and Admit now. A reading's printed register code is read under the key named by
-- the course's registration scheme in ref.registration_schemes ("<scheme>"), never under a fixed key, so a second country reads the same way on
-- both paths. In Australia the scheme is cricos, so every read is the same key as before. Six more live functions, each the definition read here
-- (md5 below; admit_ready_tick_v1 as written by stage 5 above), change only the expressions named, the expected number of times; the read-back
-- of each equals the definition written. Reason-naming (the argument of three more callers of d74_inactive_course_reason_v1) and candidate choice
-- (d74_extra_candidates_v1, admit_ready_tick_v1 through admit_cricos_courses_v1) only; no write rule changes. No value is written here.
do $t203$
declare
  f record; v_def text; v_new text; v_n int; v_i int;
begin
  for f in select * from (values
      ('security.d74_deadline_proofs_v1(uuid,uuid,integer)', '1c496833d9c723f2a7b8ff2d9968486e',
       array[$$t.evidence_id, t.output->>'cricos')$$], array[$$t.evidence_id, security.read_register_code_v1(p_provider, t.output))$$], array[1]),
      ('security.d74_english_proofs_v2(uuid,uuid,integer)', '093f373790438c3c80bd27cb72599717',
       array[$$e.evidence_id, e.output->>'cricos')$$], array[$$e.evidence_id, security.read_register_code_v1(p_provider, e.output))$$], array[1]),
      ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', 'cd54b272ae50e5f868afb4261fc627fa',
       array[$$e.evidence_id, e.output->>'cricos')$$], array[$$e.evidence_id, security.read_register_code_v1(p_provider, e.output))$$], array[1]),
      ('security.d74_extra_candidates_v1(integer,integer)', 'f3af70a43a8412e3897e71d79e0b70bb',
       array[$$lower(cr.scheme) = 'cricos'$$, $$upper(btrim(r.output->>'cricos'))$$],
       array[$$lower(cr.scheme) = any (security.course_register_schemes_v1(e.provider_id))$$, $$upper(btrim(r.output->>lower(cr.scheme)))$$],
       array[1, 1]),
      ('security.admit_cricos_courses_v1(uuid,text)', 'f9c39691850235eec610b17ca0b6e839',
       array[$$where lower(cr.scheme) = 'cricos' and$$], array[$$where lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and$$], array[1]),
      ('security.admit_ready_tick_v1()', null,
       array[$$security.admit_cricos_courses_v1(n.provider_id, x.output->>'cricos')$$],
       array[$$security.admit_cricos_courses_v1(n.provider_id, security.read_register_code_v1(n.provider_id, x.output))$$], array[1])
    ) x(fn, m, olds, news, counts)
  loop
    v_def := pg_get_functiondef(f.fn::regprocedure);
    if f.m is not null and md5(v_def) <> f.m then raise exception 's2224 T20.3: % differs from the definition read', f.fn; end if;
    v_new := v_def;
    for v_i in 1 .. array_length(f.olds, 1) loop
      v_n := (length(v_new) - length(replace(v_new, f.olds[v_i], ''))) / length(f.olds[v_i]);
      if v_n <> f.counts[v_i] then raise exception 's2224 T20.3: % has % of %, expected %', f.fn, v_n, f.olds[v_i], f.counts[v_i]; end if;
      v_new := replace(v_new, f.olds[v_i], f.news[v_i]);
    end loop;
    execute v_new;
    if md5(pg_get_functiondef(f.fn::regprocedure)) <> md5(v_new) then raise exception 's2224 T20.3: % read back differs from the definition written', f.fn; end if;
  end loop;
end $t203$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.page_audience_not_offered_v1', 'L2 check', 'Audience',
   'Words of a stored copy''s page text matching the university''s all.audience_patterns not_offered entries; the fee and start writers hold such readings (s2224 stage 4)',
   'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 346 §1'),
  ('function', 'security.page_audience_outcome_v1', 'L2 check', 'Audience',
   'Audience check of a signed bound page against all.audience_patterns not_offered entries as one outcome: none, invalid pattern, unread or not offered; the fee and start writers hold each by name (s2224 stage 6)',
   'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 349 §1'),
  ('function', 'security.course_identity_outcome_v2', 'L2 check', 'Identity',
   'Outcome of course identity steps 1 to 3 on a stored copy, one row: matched, hold (contradiction or ambiguity, named) or refuse (no proof, named); the fee and start writers act on it first (s2224 stage 5)',
   'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 releases 347 §2, 348 §2'),
  ('function', 'security.identity_title_strip_v1', 'L2 check', 'Identity',
   'A title with the parts named by all.identity_title_ignore_patterns set aside, for identity step 3 (s2224 stage 5)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 348 §2'),
  ('function', 'security.course_identity_v2', 'L2 check', 'Identity',
   'Course identity steps 1 to 3 on a stored copy in every country: register code of the provider country''s scheme, own code, exact name (s2224)',
   'active', array['security.stored_copy_identity_v1'], 's2224', 'Identity-EveryCountry, COORD-S1 release 341'),
  ('function', 'security.course_identity_title_key_v1', 'L2 check', 'Identity',
   'Comparison form of a title for identity step 3 (s2224)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 341'),
  ('function', 'security.course_register_schemes_v1', 'L2 check', 'Identity',
   'The provider country''s active course register schemes, from ref.registration_schemes (s2224 stage 2)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 343 §5'),
  ('function', 'security.read_register_code_v1', 'L2 check', 'Identity',
   'A reading''s printed register code under the key of the provider country''s scheme (s2224 stage 2)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 343 §5'),
  ('function', 'security.read_register_code_list_v1', 'L2 check', 'Identity',
   'A reading''s printed register code list for the provider country''s schemes (s2224 stage 2)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 343 §5'),
  ('function', 'security.read_prints_register_code_v1', 'L2 check', 'Identity',
   'Whether a reading prints a code as a register code of the provider country''s schemes (s2224 stage 2)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 343 §5'),
  ('function', 'security.course_register_scheme_v1', 'L2 check', 'Identity',
   'The scheme of a course''s own registration equal to a code (s2224 stage 2)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 343 §5')
on conflict do nothing;

update pipeline.component_register
   set status = 'retiring', replaced_by = 'security.course_identity_v2 (s2224 Identity-EveryCountry)',
       retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int, updated_at = now(),
       note = coalesce(nullif(note, ''), 'identity on a stored copy') || ' | retiring (s2224, release 341 §1)'
 where kind = 'function' and name = 'security.stored_copy_identity_v1' and status is distinct from 'retiring';
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, note)
select 'function', 'security.stored_copy_identity_v1', 'L2 check', 'Identity', 'Course identity on a stored copy (CRICOS only)', 'retiring', '{}'::text[],
       'security.course_identity_v2 (s2224 Identity-EveryCountry)', 's1988', current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       'retiring (s2224, release 341 §1)'
 where not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'security.stored_copy_identity_v1');

-- read-back
do $rb$
declare v_left text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p
   where p.prosrc ~ 'security\.stored_copy_identity_v1\(' and p.proname not in ('stored_copy_identity_v1');
  if v_left is not null then raise exception 's2224 read-back: still calling stored_copy_identity_v1: %', v_left; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns') then
    raise exception 's2224 read-back: rule key missing'; end if;
  if not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'security.stored_copy_identity_v1' and status = 'retiring') then
    raise exception 's2224 read-back: v1 not retiring'; end if;
  -- stage 2: none of the seven functions keeps a CRICOS scheme or country literal, a CRICOS output key or the CRICOS-form test
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security'
     and p.proname in ('d74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1', 'intake_fill_gate_v2',
                       'course_page_bind_copy_v1', 'course_page_rebind_v1', 'reader_job_admit_fees_v1')
     and p.prosrc ~* $$'cricos'|'au'|'cricos_codes'|'cricos_code'|cricos_code_ok_v1$$;
  if v_left is not null then raise exception 's2224 read-back: CRICOS or country literal left in %', v_left; end if;
  -- stage 4: no fixed provider type list in the three page proofs; the setting holds today's two values; both writers hold the audience
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname in ('d74_course_pages_v1', 'd74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1')
     and (p.prosrc ~ $$'university'|'university_college'$$ or p.prosrc !~ 'd74\.proof_provider_types');
  if v_left is not null then raise exception 's2224 read-back: provider type list not read from the setting in %', v_left; end if;
  if (select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'd74.proof_provider_types')
     is distinct from '["university", "university_college"]'::jsonb then raise exception 's2224 read-back: d74.proof_provider_types is not today''s two values'; end if;
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname in ('reader_job_admit_fees_v1', 'reader_job_admit_intakes_v1') and p.prosrc !~ 'page_audience_outcome_v1\(';
  if v_left is not null then raise exception 's2224 read-back: audience hold missing in %', v_left; end if;
  -- stage 5 (release 348 §1): the six D74 functions read the setting and keep no fixed list
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname in ('d74_field_candidates_v1', 'd74_intake_candidates_v1', 'admit_field_candidates_v1', 'admit_intake_candidates_v1',
                                                  'admit_ready_tick_v1', 'd74_course_monitor_recheck_v1')
     and (p.prosrc ~ $$'university'|'university_college'$$ or p.prosrc !~ 'd74\.proof_provider_types');
  if v_left is not null or (select count(*) from pg_proc p where p.pronamespace = 'security'::regnamespace
                              and p.proname in ('d74_field_candidates_v1', 'd74_intake_candidates_v1', 'admit_field_candidates_v1', 'admit_intake_candidates_v1',
                                                'admit_ready_tick_v1', 'd74_course_monitor_recheck_v1')) <> 6 then
    raise exception 's2224 read-back: stage 5 provider type list not read from the setting in %', coalesce(v_left, 'a missing function'); end if;
  -- stage 5 (release 347 §2): both writers act on the identity outcome; no single printed code decides identity in the fee writer
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname in ('reader_job_admit_fees_v1', 'reader_job_admit_intakes_v1') and p.prosrc !~ 'course_identity_outcome_v2\(';
  if v_left is not null then raise exception 's2224 read-back: identity outcome not read in %', v_left; end if;
  if (select p.prosrc from pg_proc p where p.oid = 'security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) ~ 'read_register_code_v1\(c\.provider_id, r\.output\)\)\) = upper' then
    raise exception 's2224 read-back: the fee writer still compares a single printed code'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'identity_title_ignore_patterns') then
    raise exception 's2224 read-back: rule key all.identity_title_ignore_patterns missing'; end if;
  -- T20.3 (release 385 §2): no D74 or Admit now identity, reason or candidate read keeps a fixed CRICOS output key or scheme
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security'
     and p.proname in ('d74_course_pages_v1', 'd74_intake_proofs_v1', 'd74_inactive_course_reason_v1', 'd74_fee_proofs_v2', 'd74_deadline_proofs_v1',
                       'd74_english_proofs_v2', 'd74_english_test_proofs_v1', 'd74_extra_candidates_v1', 'admit_cricos_courses_v1', 'admit_ready_tick_v1',
                       'intake_read_names_course_v1')
     and p.prosrc ~* $$->>\s*'cricos'|scheme\)\s*=\s*'cricos'$$;
  if v_left is not null then raise exception 's2224 read-back: fixed CRICOS key or scheme left in %', v_left; end if;
end $rb$;
