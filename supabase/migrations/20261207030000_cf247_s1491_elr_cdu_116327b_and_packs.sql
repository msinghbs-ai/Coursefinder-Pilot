-- CF-247 s1491 (S1-Build, 30 Nov 2026; Platform Admin 23:05 AEDT: "apply the S1-ELR CDU 116327B guarded correction (comment 7277899134) with the
-- earlier packs (7266465592, 7251107888, 7248233799)"). English language requirements only. Every value is S1-ELR's qualified official value;
-- S1-Build adds nothing and infers nothing.
--
-- Found live (read 30 Nov 2026 23:30 AEDT): every row below is exactly as the packs state; no course has a manual lock or a pending English
-- Layer 4 item; no target insert row exists.
--
-- Changes (guarded on the current value):
--   CDU 116327B (6d424fea; FB-5.3-44; official 2027 international postgraduate table, international on campus Sydney/Danala; DOT original sha256 6a9fd2b8…):
--     PTE 4844c67e 50 {} -> 58, 50 each; TOEFL iBT 5cf8ea0c 60 {} -> 79 (writing 21 held: v2 band semantics); insert IELTS 6.5, 6.0 each; insert CAE 176, 169 each.
--   CDU 003847F (3403d211; WINT01 2027 international undergraduate table): PTE f2180e41 add 50 each (overall 50 unchanged); insert IELTS 6.0, 6.0 each;
--     insert CAE 169, 169 each. TOEFL writing 21 held.
--   ACAP 103525C (b1f7f9ff): insert PTE 66, no section minima (the page states none). The English bands gate holds a PTE row without bands beside an
--     IELTS row with bands; it is not bypassed here, so this row lands as the gate decides and a person reviews it.
--   Chisholm 112257K (aa192d22): IELTS f869f45c writing 7 -> 6.5; insert PTE 66, L66 R66 S66 W62 (one sitting).
--   TAFE SA 111783G (4920657c): IELTS 130aa402 writing 7 -> 6.5.  TAFE SA 107254M (28da1478): IELTS fa1dc12f writing 7 -> 6.5.
--   Melbourne Polytechnic 083132A (bdb50444): PTE 208d1a1f add 50 each (overall 58 unchanged).
--   VU 115486F (272a8517; comment 7231690178, both campus pages): insert TOEFL iBT 79 (L19 R18 S19 W22), PTE 58 (50 each; page prints 58-64), CAE 176 (169 each).
--   UTS 084268K, 116841F, 084256C (comment 7236884526): insert CAE 176 overall only.
-- Held, not applied: every item the packs hold (writing-only minima, date-conditioned profiles, two-sitting routes, TOEFL 1-6, OET, CDU 118219A,
-- ACAP 071878B, Eynesbury 088633F, 070938C components).
-- Each inserted row takes the source and stored copy of the course's own existing row; the note names the official page and the pack.
-- G1: no job. G2: no operational value. G3: no consumer object changed (checked). Manual locks and active cron checked unchanged. Spend: none.
-- Replaces: the named English rows' values above.
-- Retires: nothing. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the guard reads

do $g$
declare v jsonb := security.consumer_api_check_v1(); v_n int;
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
  select count(*) into v_n from catalogue.course_english_requirements x
   where x.status = 'active' and (
         (x.id = '4844c67e-10a2-420b-b054-69011dcfaf25' and x.overall_score = 50 and x.component_scores = '{}'::jsonb)
      or (x.id = '5cf8ea0c-00e1-4a7c-acce-93cfe8b0ea43' and x.overall_score = 60 and x.component_scores = '{}'::jsonb)
      or (x.id = 'f2180e41-a4b3-416e-b3ce-3d88487db627' and x.overall_score = 50 and x.component_scores = '{}'::jsonb)
      or (x.id = '208d1a1f-6bbf-47de-a0fe-ef9a8ead5c61' and x.overall_score = 58 and x.component_scores = '{}'::jsonb)
      or (x.id in ('f869f45c-69a5-4837-92ac-8725296db45d', '130aa402-2689-4708-972a-54beb838e298', 'fa1dc12f-cffa-49af-a4de-f064826d52a9')
          and x.overall_score = 7 and x.component_scores = '{"reading": 7, "writing": 7, "speaking": 7, "listening": 7}'::jsonb)
      or (x.id = '5d1f8621-5320-4d8a-8afb-59c0c4da4d51' and x.overall_score = 7)
      or (x.id = '245cc917-07f0-4f6e-9587-754a0bf1614e' and x.overall_score = 6.5)
      or (x.id in ('2e727a80-cbe4-4ad6-9d4c-61f254c4fbab', '23fcbe0f-4df6-4b42-8372-436cca2cdf48', 'f5e779f8-1cb1-423b-820c-33938e4760c2') and x.overall_score = 6.5));
  if v_n <> 12 then raise exception 'guard: the rows are not as read (found % of 12); nothing changed', v_n; end if;
  if exists (select 1 from catalogue.course_english_requirements x join ref.english_tests t on t.id = x.english_test_id
              where (x.course_id = '6d424fea-0409-4fe0-8e07-1fc0e7b9119e' and t.code in ('IELTS', 'CAE'))
                 or (x.course_id = '3403d211-65b8-4c2f-adf7-c34721898031' and t.code in ('IELTS', 'CAE'))
                 or (x.course_id = 'b1f7f9ff-ac80-45c4-b1e6-fc64f36bdd6d' and t.code = 'PTE')
                 or (x.course_id = 'aa192d22-97a6-4cd8-93a3-fc6f51ee289f' and t.code = 'PTE')
                 or (x.course_id = '272a8517-482d-40e2-a8ff-feaf7fe29608' and t.code in ('PTE', 'TOEFL_IBT', 'CAE'))
                 or (x.course_id in ('68202a3b-43ec-4a8a-8691-cb2d6f2403c8', 'af656aeb-1ab4-4ff6-a631-d4721b5b046b', '61fe4af1-1f3a-41bd-a66b-566098e0dc3f') and t.code = 'CAE')) then
    raise exception 'guard: a row to be inserted already exists; nothing changed';
  end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity_id in (select s1491_courses.id from (values
               ('6d424fea-0409-4fe0-8e07-1fc0e7b9119e'::uuid), ('3403d211-65b8-4c2f-adf7-c34721898031'), ('b1f7f9ff-ac80-45c4-b1e6-fc64f36bdd6d'),
               ('aa192d22-97a6-4cd8-93a3-fc6f51ee289f'), ('4920657c-e8ee-47bb-8828-7557a5676027'), ('28da1478-b979-41ee-92df-99a73bbca59d'),
               ('bdb50444-4f70-4d78-beb5-013be59c1efc'), ('272a8517-482d-40e2-a8ff-feaf7fe29608'), ('68202a3b-43ec-4a8a-8691-cb2d6f2403c8'),
               ('af656aeb-1ab4-4ff6-a631-d4721b5b046b'), ('61fe4af1-1f3a-41bd-a66b-566098e0dc3f')) s1491_courses(id))
              and l.field in ('english', 'english_requirements', 'course_english'))
     or exists (select 1 from pipeline.layer4_review_items i where i.entity_id in (select s1491_courses.id from (values
               ('6d424fea-0409-4fe0-8e07-1fc0e7b9119e'::uuid), ('3403d211-65b8-4c2f-adf7-c34721898031'), ('b1f7f9ff-ac80-45c4-b1e6-fc64f36bdd6d'),
               ('aa192d22-97a6-4cd8-93a3-fc6f51ee289f'), ('4920657c-e8ee-47bb-8828-7557a5676027'), ('28da1478-b979-41ee-92df-99a73bbca59d'),
               ('bdb50444-4f70-4d78-beb5-013be59c1efc'), ('272a8517-482d-40e2-a8ff-feaf7fe29608'), ('68202a3b-43ec-4a8a-8691-cb2d6f2403c8'),
               ('af656aeb-1ab4-4ff6-a631-d4721b5b046b'), ('61fe4af1-1f3a-41bd-a66b-566098e0dc3f')) s1491_courses(id))
              and i.field_code = 'course_english' and i.status = 'pending') then
    raise exception 'guard: an English lock or pending Layer 4 item exists; nothing changed';
  end if;
end $g$;
create temp table s1491_locks on commit drop as select count(*) n from pipeline.manual_locks;
create temp table s1491_cron on commit drop as select count(*) n from cron.job where active;

-- 1. Inserts, before the updates so each course's IELTS row is in place when its PTE or TOEFL row is checked by the bands gate.
insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, notes, source_id, evidence_id, confidence,
                                                   source_requirement_key, status, last_verified_at)
select b.course_id, t.id, v.o, v.comp, v.note, b.source_id, b.evidence_id, b.confidence,
       'official-page:' || lower(split_part(c.stable_key, ':', 4)) || ':' || lower(v.code), 'active', now()
  from (values
    ('4844c67e-10a2-420b-b054-69011dcfaf25'::uuid, 'IELTS', 6.5::numeric, '{"listening": 6.0, "reading": 6.0, "writing": 6.0, "speaking": 6.0}'::jsonb,
     'Official CDU 2027 international postgraduate English table (international, on campus Sydney/Danala; FB-5.3-44; DOT original sha256 6a9fd2b8; S1-ELR comment 7277899134): IELTS Academic 6.5 with no band below 6.0.'),
    ('4844c67e-10a2-420b-b054-69011dcfaf25', 'CAE', 176, '{"listening": 169, "reading": 169, "writing": 169, "speaking": 169}',
     'Official CDU 2027 international postgraduate English table (international, on campus Sydney/Danala; FB-5.3-44; DOT original sha256 6a9fd2b8; S1-ELR comment 7277899134): Cambridge C1 Advanced 176 with no skill below 169.'),
    ('f2180e41-a4b3-416e-b3ce-3d88487db627', 'IELTS', 6.0, '{"listening": 6.0, "reading": 6.0, "writing": 6.0, "speaking": 6.0}',
     'Official CDU course page cdu.edu.au/study/course/bachelor-information-technology-wint01 (WINT01 2027), table "International undergraduate requirement" (S1-ELR comment 7266465592): IELTS 6.0 with no band below 6.0. The page also asks for an approved English test within two years of commencement (a note only).'),
    ('f2180e41-a4b3-416e-b3ce-3d88487db627', 'CAE', 169, '{"listening": 169, "reading": 169, "writing": 169, "speaking": 169}',
     'Official CDU course page (WINT01 2027), table "International undergraduate requirement" (S1-ELR comment 7266465592): CAE 169 with no skill below 169.'),
    ('5d1f8621-5320-4d8a-8afb-59c0c4da4d51', 'PTE', 66, '{}',
     'Official ACAP course page acap.edu.au/courses/master-of-professional-psychology/ (international entry requirements; S1-ELR comment 7251107888): "Academic PTE score of 66 (completed in the past two years)". The page states no PTE section minima; the two-year test age is a note only.'),
    ('f869f45c-69a5-4837-92ac-8725296db45d', 'PTE', 66, '{"listening": 66, "reading": 66, "writing": 62, "speaking": 66}',
     'Official Chisholm international course page (DOT-AU23 original; S1-ELR comments 7242988753 and 7248233799): PTE Academic 66 with Listening 66, Reading 66, Speaking 66 and Writing 62, one sitting. The two-sitting route is not stored.'),
    ('245cc917-07f0-4f6e-9587-754a0bf1614e', 'TOEFL_IBT', 79, '{"listening": 19, "reading": 18, "writing": 22, "speaking": 19}',
     'Official VU Sydney and VU Brisbane course pages for CRICOS 115486F (S1-ELR comment 7231690178): "TOEFL Internet: Overall score 79 (section scores no less than: Listening 19, Speaking 19, Reading 18, Writing 22)".'),
    ('245cc917-07f0-4f6e-9587-754a0bf1614e', 'PTE', 58, '{"listening": 50, "reading": 50, "writing": 50, "speaking": 50}',
     'Official VU Sydney and VU Brisbane course pages for CRICOS 115486F (S1-ELR comment 7231690178): "Pearson Test of English (PTE): Overall score 58-64 (no section score less than 50)". 58, the lower end of the printed range, is the minimum.'),
    ('245cc917-07f0-4f6e-9587-754a0bf1614e', 'CAE', 176, '{"listening": 169, "reading": 169, "writing": 169, "speaking": 169}',
     'Official VU Sydney and VU Brisbane course pages for CRICOS 115486F (S1-ELR comment 7231690178): "University of Cambridge - Advanced (CAE): Total score of 176 (no individual band less than 169)".'),
    ('2e727a80-cbe4-4ad6-9d4c-61f254c4fbab', 'CAE', 176, '{}',
     'Official UTS course page (S1-ELR comment 7236884526; DOT raw HTML confirmed): Cambridge C1A / C2P overall 176. The writing-only minimum 169 is held (v2 band semantics).'),
    ('23fcbe0f-4df6-4b42-8372-436cca2cdf48', 'CAE', 176, '{}',
     'Official UTS course page (S1-ELR comment 7236884526; DOT raw HTML confirmed): Cambridge C1A / C2P overall 176. The writing-only minimum 169 is held (v2 band semantics).'),
    ('f5e779f8-1cb1-423b-820c-33938e4760c2', 'CAE', 176, '{}',
     'Official UTS course page (S1-ELR comment 7236884526; DOT raw HTML confirmed): Cambridge C1A / C2P overall 176. The writing-only minimum 169 is held (v2 band semantics).')
  ) v(base_row, code, o, comp, note)
  join catalogue.course_english_requirements b on b.id = v.base_row
  join catalogue.courses c on c.id = b.course_id
  join ref.english_tests t on t.code = v.code
on conflict (course_id, english_test_id) do nothing;

-- 2. Guarded updates of existing rows.
update catalogue.course_english_requirements x
   set overall_score = v.o, component_scores = v.comp, notes = coalesce(x.notes, '') || ' | ' || v.note, last_verified_at = now()
  from (values
    ('4844c67e-10a2-420b-b054-69011dcfaf25'::uuid, 58::numeric, '{"listening": 50, "reading": 50, "writing": 50, "speaking": 50}'::jsonb,
     'Corrected 30 Nov 2026 from 50 (CDU''s undergraduate value) to the official CDU 2027 international postgraduate table (FB-5.3-44; S1-ELR comment 7277899134): PTE Academic 58 with no score below 50.'),
    ('5cf8ea0c-00e1-4a7c-acce-93cfe8b0ea43', 79, '{}',
     'Corrected 30 Nov 2026 from 60 (CDU''s undergraduate value) to the official CDU 2027 international postgraduate table (FB-5.3-44; S1-ELR comment 7277899134): TOEFL iBT 79. Its writing minimum 21 is held (v2 band semantics).'),
    ('f2180e41-a4b3-416e-b3ce-3d88487db627', 50, '{"listening": 50, "reading": 50, "writing": 50, "speaking": 50}',
     'Component minima added 30 Nov 2026 from the official CDU course page (WINT01 2027, international undergraduate; S1-ELR comment 7266465592): PTE Academic 50 with no score below 50.'),
    ('f869f45c-69a5-4837-92ac-8725296db45d', 7, '{"listening": 7, "reading": 7, "writing": 6.5, "speaking": 7}',
     'Writing corrected 30 Nov 2026 from 7 to 6.5 from the official Chisholm international page (DOT-AU23 original; S1-ELR comments 7242988753 and 7248233799).'),
    ('130aa402-2689-4708-972a-54beb838e298', 7, '{"listening": 7, "reading": 7, "writing": 6.5, "speaking": 7}',
     'Writing corrected 30 Nov 2026 from 7 to 6.5 from the official TAFE SA 2027 international course page, Course Admission section (DOT-AU22 original sha256 5d56f270; S1-ELR comment 7248233799).'),
    ('fa1dc12f-cffa-49af-a4de-f064826d52a9', 7, '{"listening": 7, "reading": 7, "writing": 6.5, "speaking": 7}',
     'Writing corrected 30 Nov 2026 from 7 to 6.5 from the official TAFE SA 2027 international page in_2027AC00120 (DOT-AU22-107254M original; S1-ELR comment 7248233799).'),
    ('208d1a1f-6bbf-47de-a0fe-ef9a8ead5c61', 58, '{"listening": 50, "reading": 50, "writing": 50, "speaking": 50}',
     'Component minima added 30 Nov 2026 from the official Melbourne Polytechnic course page (AU24 line 542, DOT archive 033ce17e; S1-ELR comment 7248233799): no score below 50. The profile for tests after 7 Aug 2025 is date-conditioned and not stored.')
  ) v(id, o, comp, note)
 where x.id = v.id;

-- 3. Search documents for the eleven courses.
select search.refresh_course_enrichment_scoped_v1(array['6d424fea-0409-4fe0-8e07-1fc0e7b9119e', '3403d211-65b8-4c2f-adf7-c34721898031', 'b1f7f9ff-ac80-45c4-b1e6-fc64f36bdd6d',
  'aa192d22-97a6-4cd8-93a3-fc6f51ee289f', '4920657c-e8ee-47bb-8828-7557a5676027', '28da1478-b979-41ee-92df-99a73bbca59d', 'bdb50444-4f70-4d78-beb5-013be59c1efc',
  '272a8517-482d-40e2-a8ff-feaf7fe29608', '68202a3b-43ec-4a8a-8691-cb2d6f2403c8', 'af656aeb-1ab4-4ff6-a631-d4721b5b046b', '61fe4af1-1f3a-41bd-a66b-566098e0dc3f']::uuid[], true);

do $c$
declare v jsonb; v_n int;
begin
  select count(*) into v_n from catalogue.course_english_requirements x
   where x.source_requirement_key in ('official-page:116327b:ielts', 'official-page:116327b:cae', 'official-page:003847f:ielts', 'official-page:003847f:cae',
         'official-page:103525c:pte', 'official-page:112257k:pte', 'official-page:115486f:toefl_ibt', 'official-page:115486f:pte', 'official-page:115486f:cae',
         'official-page:084268k:cae', 'official-page:116841f:cae', 'official-page:084256c:cae');
  if v_n <> 12 then raise exception 'post-check: expected 12 inserted rows, found %', v_n; end if;
  select count(*) into v_n from catalogue.course_english_requirements x
   where x.status = 'active' and (
         (x.id = '4844c67e-10a2-420b-b054-69011dcfaf25' and x.overall_score = 58)
      or (x.id = '5cf8ea0c-00e1-4a7c-acce-93cfe8b0ea43' and x.overall_score = 79)
      or (x.id in ('f2180e41-a4b3-416e-b3ce-3d88487db627', '208d1a1f-6bbf-47de-a0fe-ef9a8ead5c61') and (x.component_scores->>'writing')::numeric = 50)
      or (x.id in ('f869f45c-69a5-4837-92ac-8725296db45d', '130aa402-2689-4708-972a-54beb838e298', 'fa1dc12f-cffa-49af-a4de-f064826d52a9')
          and (x.component_scores->>'writing')::numeric = 6.5 and (x.component_scores->>'reading')::numeric = 7));
  if v_n <> 7 then raise exception 'post-check: expected 7 corrected active rows, found %', v_n; end if;
  if (select count(*) from cron.job where active) <> (select n from s1491_cron) then raise exception 'post-check: the number of active cron jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> (select n from s1491_locks) then raise exception 'post-check: the manual locks changed'; end if;
  v := security.consumer_api_check_v1();
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
end $c$;
