-- CF-247 s2211 Binding-SharedPageOwnCode (COORD-S1 release 263 §2 as corrected by release 264 §1), rolled back. The cases are release 264 §1's
-- (Victoria University's pages from VU-IDENTITY-EXCEPTIONS-47.md, 115012G, 121412G, 121414E) and release 249 §2's Adelaide University twelve;
-- the course ids, stored copies and headings are read live; nothing is written (the check is a read).
--   (A) the 41 Victoria pages that print only their own code, under a heading equal to the title: pass (shared_address_own_code);
--   (B) the six Victoria pages that print two codes of the same title, and 121412G and 121414E: still refused;
--   (C) 115012G (copy cce904d9): reported;
--   (D) Adelaide's twelve, at their stored 2027 international page: each reported on its side (pass, or refused with the rule);
--   (E) binding.identity_exceptions unchanged; a page refused for its other checks before the shared step is not passed by this rule.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r record; v_chk jsonb; v_pass int := 0; v_fail text := ''; v_neg_ok int := 0; v_c text := ''; v_ad text := ''; v_ad_pass int := 0; v_url text;
        v_ex_before text; v_course uuid;
begin
  v_ex_before := md5(coalesce(security.toolset_setting('pipeline', 'binding.identity_exceptions'), '[]'::jsonb)::text);
  -- (A)
  for r in select x.code, x.slug from (values
    ('040190B', 'bachelor-of-laws-blaw'),
    ('068927B', 'bachelor-of-arts-abab'),
    ('071141K', 'bachelor-of-psychological-studies-abpa'),
    ('071581G', 'bachelor-of-education-p-12-ebed'),
    ('074356D', 'bachelor-of-youth-work-abyw'),
    ('075219E', 'bachelor-of-psychological-studies-bachelor-of-business-abpb'),
    ('077996C', 'bachelor-of-psychology-honours-abpc'),
    ('077997B', 'bachelor-of-social-work-absw'),
    ('080229E', 'bachelor-of-nursing-hbnb'),
    ('084869G', 'bachelor-of-biomedicine-hbbm'),
    ('084873M', 'bachelor-of-engineering-honours-civil-engineering-nhec'),
    ('084874K', 'bachelor-of-engineering-honours-electrical-and-electronic-engineering-nhee'),
    ('084875J', 'bachelor-of-engineering-honours-mechanical-engineering-nhem'),
    ('084877G', 'bachelor-of-sport-science-human-movement-bachelor-of-psychological-studies-sbhp'),
    ('084878F', 'bachelor-of-sport-science-human-movement-bachelor-of-sport-management-sbhs'),
    ('084880A', 'bachelor-of-sport-management-bachelor-of-business-sbsb'),
    ('084881M', 'bachelor-of-sport-management-sbsm'),
    ('088599C', 'bachelor-of-criminal-justice-abcj'),
    ('088601C', 'bachelor-of-physical-education-and-sport-science-sbph'),
    ('088782D', 'bachelor-of-community-development-abcd'),
    ('092156G', 'bachelor-of-health-science-hbhl'),
    ('092157F', 'bachelor-of-screen-media-absn'),
    ('092158E', 'bachelor-of-dermal-sciences-hbds'),
    ('092160M', 'bachelor-of-paramedicine-hbpd'),
    ('092499F', 'bachelor-of-biomedical-science-hbbs'),
    ('093862F', 'bachelor-of-education-studies-ebst'),
    ('095830J', 'bachelor-of-criminal-justice-and-psychological-studies-abcy'),
    ('096481F', 'bachelor-of-biomedical-and-exercise-science-hbes'),
    ('096482E', 'bachelor-of-human-nutrition-hbnt'),
    ('096485B', 'bachelor-of-sport-science-sbsa'),
    ('096487M', 'bachelor-of-construction-management-honours-nhcm'),
    ('096870D', 'bachelor-of-information-technology-professional-nbip'),
    ('099055M', 'bachelor-of-outdoor-leadership-sbol'),
    ('102415F', 'bachelor-of-criminology-lbcr'),
    ('102416E', 'bachelor-of-laws-bachelor-of-criminology-lblc'),
    ('102921K', 'bachelor-of-criminology-bachelor-of-psychological-studies-lbcp'),
    ('105376F', 'bachelor-of-midwifery-bachelor-of-nursing-hbma'),
    ('111080E', 'bachelor-of-accounting-bbaq'),
    ('117293K', 'bachelor-of-architectural-design-nbad'),
    ('117806A', 'bachelor-of-exercise-and-sport-science-sbec'),
    ('119224G', 'bachelor-of-applied-music-abam')) x(code, slug) loop
    select co.id into v_course from catalogue.course_registrations cr join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
     where upper(btrim(cr.registration_code)) = r.code and lower(cr.scheme) = 'cricos' and cr.status = 'active' limit 1;
    v_chk := security.course_page_check_v1(v_course, 'https://www.vu.edu.au/courses/' || r.slug || '/international');
    if v_chk->>'verdict' = 'pass' and v_chk->>'rule' = 'shared_address_own_code' then v_pass := v_pass + 1;
    else v_fail := v_fail || r.code || ':' || coalesce(v_chk->>'rule', 'no course') || ' '; end if;
  end loop;
  if v_pass <> 41 then raise exception 's2211 (A): % of 41 pass; not passing: %', v_pass, v_fail; end if;
  -- (B)
  v_fail := '';
  for r in select x.code, x.slug from (values
    ('071997F', 'bachelor-of-information-technology-nbit'),
    ('092944A', 'bachelor-of-business-bbns'),
    ('096869G', 'bachelor-of-early-childhood-education-ebec'),
    ('103891C', 'bachelor-of-cyber-security-nbcs'),
    ('105139H', 'bachelor-of-early-childhood-education-and-leadership-ebcl'),
    ('108667D', 'bachelor-of-data-science-nbds')) x(code, slug) loop
    select co.id into v_course from catalogue.course_registrations cr join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
     where upper(btrim(cr.registration_code)) = r.code and lower(cr.scheme) = 'cricos' and cr.status = 'active' limit 1;
    v_chk := security.course_page_check_v1(v_course, 'https://www.vu.edu.au/courses/' || r.slug || '/international');
    if v_chk->>'verdict' = 'refuse' then v_neg_ok := v_neg_ok + 1;
    else v_fail := v_fail || r.code || ':' || coalesce(v_chk->>'rule', '?') || '[' || coalesce(v_chk->'checks'->>'printed_codes', '') || '] '; end if;
  end loop;
  for r in select x.code from (values ('121412G'), ('121414E')) x(code) loop
    select co.id, co.course_url into v_course, v_url from catalogue.course_registrations cr join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
     where upper(btrim(cr.registration_code)) = r.code and lower(cr.scheme) = 'cricos' and cr.status = 'active' limit 1;
    v_chk := security.course_page_check_v1(v_course, rtrim(v_url, '/') || '/international');
    if v_chk->>'verdict' = 'refuse' then v_neg_ok := v_neg_ok + 1;
    else v_fail := v_fail || r.code || ':' || coalesce(v_chk->>'rule', '?') || '[' || coalesce(v_chk->'checks'->>'printed_codes', '') || '] '; end if;
  end loop;
  if v_neg_ok <> 8 then raise exception 's2211 (B): % of 8 refused; passed: %', v_neg_ok, btrim(v_fail); end if;
  -- (C)
  select co.id, co.course_url into v_course, v_url from catalogue.course_registrations cr join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
   where upper(btrim(cr.registration_code)) = '115012G' and lower(cr.scheme) = 'cricos' and cr.status = 'active' limit 1;
  v_chk := security.course_page_check_v1(v_course, rtrim(v_url, '/') || '/international');
  v_c := '115012G ' || coalesce(v_chk->>'verdict', '?') || ' ' || coalesce(v_chk->>'rule', '?');
  -- (D) Adelaide's twelve at their newest stored 2027 international copy
  for r in select x.code from (values ('115975M'), ('115977J'), ('115995G'), ('115999C'), ('116001B'), ('116009E'), ('116010A'), ('116011M'),
                                      ('117881A'), ('117978C'), ('118890C'), ('118891B')) x(code) loop
    v_course := null; v_url := null;
    select co.id into v_course from catalogue.course_registrations cr join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
     where upper(btrim(cr.registration_code)) = r.code and lower(cr.scheme) = 'cricos' and cr.status = 'active' limit 1;
    select e.source_url into v_url from pipeline.evidence_artifacts e join catalogue.courses co on co.id = v_course
     where (e.entity_id = co.id or (e.metadata->>'course_id') = co.id::text) and e.source_url ~ '/2027/.*/int/?$' and e.storage_path is not null and e.valid_to is null
     order by e.captured_at desc limit 1;
    if v_url is null then v_ad := v_ad || r.code || ':no_copy '; continue; end if;
    v_chk := security.course_page_check_v1(v_course, v_url);
    if v_chk->>'verdict' = 'pass' then v_ad_pass := v_ad_pass + 1; end if;
    v_ad := v_ad || r.code || ':' || coalesce(v_chk->>'verdict', '?') || '/' || coalesce(v_chk->>'rule', '?') || ' ';
  end loop;
  -- (E)
  if md5(coalesce(security.toolset_setting('pipeline', 'binding.identity_exceptions'), '[]'::jsonb)::text) <> v_ex_before then raise exception 's2211 (E): the exceptions changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2211: (A) 41 of 41 pass; (B) % of 8 refused; (C) %; (D) Adelaide % of 12 pass: %', v_neg_ok, v_c, v_ad_pass, btrim(v_ad);
end $t$;
