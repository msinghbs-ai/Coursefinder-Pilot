-- CF-247 s2211 Binding-SharedPageOwnCode (COORD-S1 release 263 §2 as corrected by release 264 §1, with release 240 §3 and release 285 §1), rolled back.
-- The cases are release 264 §1's and release 285 §1's: Victoria University's 47 pages (VU-IDENTITY-EXCEPTIONS-47.md), 121412G and 121414E, 115012G,
-- UQ's two pages of two codes each, the seven older passes S1-UniAdmit named, and release 249 §2's Adelaide twelve. Course ids, stored copies and
-- headings are read live. Each case carries two code lists read on 27 Dec 2026 09:4x AEDT, $0 and with no capture, from the CRICOS label windows of the
-- page_text_v1 text of the very copy the check reads: `before` with the reader before this release (first code of each label; it equals the stored
-- fields_v1 cricos_codes for every case, so the text stands for the copy), and `after` with this release's reader (release 288 §1: every token of the
-- course-code shape in each label's window, with the codes before; re-read 27 Dec 2026 11:5x AEDT with the one-code reader, $0, equal for every case).
--   (0) today (no reading lists every code yet): no case passes as shared_address_own_code; the 41 stay refused as before;
--   then each case's newest reading is given its `after` list as cricos_label_list (cricos_codes unchanged), as the fixed reader will record it (inside
--   this transaction only):
--   (A) the 41 Victoria pages that print only their own code, under a heading equal to the title: pass (shared_address_own_code);
--   (B) the six Victoria pages that print a second code, 121412G (its page prints 121415D too) and 121414E (no read copy): refused;
--   (C) 115012G, the seven older passes, UQ's four and Adelaide's twelve: reported on their side (release 264 §1);
--   (E) binding.identity_exceptions unchanged.
--   Release 292 §2 (migration 20261217228090), on every A41 page that passes in (A):
--   (H) its signed copy's newest page_text_v1 read is given a level-1 heading naming another title: refused (a coverage row never outvotes it);
--   (I) the same read with no level-1 heading: the page row decides (pass exactly where a page row of that copy prints a heading equal to the title).
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r record; v_chk jsonb; v_course uuid; v_ctid tid; v_cur jsonb; v_ex_before text;
        v_today int := 0; v_pass int := 0; v_fail text := ''; v_neg int := 0; v_rep text := ''; v_proxy text := '';
        v_ev uuid; v_pt tid; v_h int := 0; v_i int := 0; v_nopt int := 0; v_row boolean; v_tk text;
begin
  v_ex_before := md5(coalesce(security.toolset_setting('pipeline', 'binding.identity_exceptions'), '[]'::jsonb)::text);
  for r in
    select x.grp, x.code, x.url, x.before::jsonb before, x.after::jsonb after, co.id cid, co.provider_id pid from (values
    ('A41', '040190B', 'https://www.vu.edu.au/courses/bachelor-of-laws-blaw/international', '["040190B"]', '["040190B"]'),
    ('A41', '068927B', 'https://www.vu.edu.au/courses/bachelor-of-arts-abab/international', '["068927B"]', '["068927B"]'),
    ('A41', '071141K', 'https://www.vu.edu.au/courses/bachelor-of-psychological-studies-abpa/international', '["071141K"]', '["071141K"]'),
    ('A41', '071581G', 'https://www.vu.edu.au/courses/bachelor-of-education-p-12-ebed/international', '["071581G"]', '["071581G"]'),
    ('A41', '074356D', 'https://www.vu.edu.au/courses/bachelor-of-youth-work-abyw/international', '["074356D"]', '["074356D"]'),
    ('A41', '075219E', 'https://www.vu.edu.au/courses/bachelor-of-psychological-studies-bachelor-of-business-abpb/international', '["075219E"]', '["075219E"]'),
    ('A41', '077996C', 'https://www.vu.edu.au/courses/bachelor-of-psychology-honours-abpc/international', '["077996C"]', '["077996C"]'),
    ('A41', '077997B', 'https://www.vu.edu.au/courses/bachelor-of-social-work-absw/international', '["077997B"]', '["077997B"]'),
    ('A41', '080229E', 'https://www.vu.edu.au/courses/bachelor-of-nursing-hbnb/international', '["080229E"]', '["080229E"]'),
    ('A41', '084869G', 'https://www.vu.edu.au/courses/bachelor-of-biomedicine-hbbm/international', '["084869G"]', '["084869G"]'),
    ('A41', '084873M', 'https://www.vu.edu.au/courses/bachelor-of-engineering-honours-civil-engineering-nhec/international', '["084873M"]', '["084873M"]'),
    ('A41', '084874K', 'https://www.vu.edu.au/courses/bachelor-of-engineering-honours-electrical-and-electronic-engineering-nhee/international', '["084874K"]', '["084874K"]'),
    ('A41', '084875J', 'https://www.vu.edu.au/courses/bachelor-of-engineering-honours-mechanical-engineering-nhem/international', '["084875J"]', '["084875J"]'),
    ('A41', '084877G', 'https://www.vu.edu.au/courses/bachelor-of-sport-science-human-movement-bachelor-of-psychological-studies-sbhp/international', '["084877G"]', '["084877G"]'),
    ('A41', '084878F', 'https://www.vu.edu.au/courses/bachelor-of-sport-science-human-movement-bachelor-of-sport-management-sbhs/international', '["084878F"]', '["084878F"]'),
    ('A41', '084880A', 'https://www.vu.edu.au/courses/bachelor-of-sport-management-bachelor-of-business-sbsb/international', '["084880A"]', '["084880A"]'),
    ('A41', '084881M', 'https://www.vu.edu.au/courses/bachelor-of-sport-management-sbsm/international', '["084881M"]', '["084881M"]'),
    ('A41', '088599C', 'https://www.vu.edu.au/courses/bachelor-of-criminal-justice-abcj/international', '["088599C"]', '["088599C"]'),
    ('A41', '088601C', 'https://www.vu.edu.au/courses/bachelor-of-physical-education-and-sport-science-sbph/international', '["088601C"]', '["088601C"]'),
    ('A41', '088782D', 'https://www.vu.edu.au/courses/bachelor-of-community-development-abcd/international', '["088782D"]', '["088782D"]'),
    ('A41', '092156G', 'https://www.vu.edu.au/courses/bachelor-of-health-science-hbhl/international', '["092156G"]', '["092156G"]'),
    ('A41', '092157F', 'https://www.vu.edu.au/courses/bachelor-of-screen-media-absn/international', '["092157F"]', '["092157F"]'),
    ('A41', '092158E', 'https://www.vu.edu.au/courses/bachelor-of-dermal-sciences-hbds/international', '["092158E"]', '["092158E"]'),
    ('A41', '092160M', 'https://www.vu.edu.au/courses/bachelor-of-paramedicine-hbpd/international', '["092160M"]', '["092160M"]'),
    ('A41', '092499F', 'https://www.vu.edu.au/courses/bachelor-of-biomedical-science-hbbs/international', '["092499F"]', '["092499F"]'),
    ('A41', '093862F', 'https://www.vu.edu.au/courses/bachelor-of-education-studies-ebst/international', '["093862F"]', '["093862F"]'),
    ('A41', '095830J', 'https://www.vu.edu.au/courses/bachelor-of-criminal-justice-and-psychological-studies-abcy/international', '["095830J"]', '["095830J"]'),
    ('A41', '096481F', 'https://www.vu.edu.au/courses/bachelor-of-biomedical-and-exercise-science-hbes/international', '["096481F"]', '["096481F"]'),
    ('A41', '096482E', 'https://www.vu.edu.au/courses/bachelor-of-human-nutrition-hbnt/international', '["096482E"]', '["096482E"]'),
    ('A41', '096485B', 'https://www.vu.edu.au/courses/bachelor-of-sport-science-sbsa/international', '["096485B"]', '["096485B"]'),
    ('A41', '096487M', 'https://www.vu.edu.au/courses/bachelor-of-construction-management-honours-nhcm/international', '["096487M"]', '["096487M"]'),
    ('A41', '096870D', 'https://www.vu.edu.au/courses/bachelor-of-information-technology-professional-nbip/international', '["096870D"]', '["096870D"]'),
    ('A41', '099055M', 'https://www.vu.edu.au/courses/bachelor-of-outdoor-leadership-sbol/international', '["099055M"]', '["099055M"]'),
    ('A41', '102415F', 'https://www.vu.edu.au/courses/bachelor-of-criminology-lbcr/international', '["102415F"]', '["102415F"]'),
    ('A41', '102416E', 'https://www.vu.edu.au/courses/bachelor-of-laws-bachelor-of-criminology-lblc/international', '["102416E"]', '["102416E"]'),
    ('A41', '102921K', 'https://www.vu.edu.au/courses/bachelor-of-criminology-bachelor-of-psychological-studies-lbcp/international', '["102921K"]', '["102921K"]'),
    ('A41', '105376F', 'https://www.vu.edu.au/courses/bachelor-of-midwifery-bachelor-of-nursing-hbma/international', '["105376F"]', '["105376F"]'),
    ('A41', '111080E', 'https://www.vu.edu.au/courses/bachelor-of-accounting-bbaq/international', '["111080E"]', '["111080E"]'),
    ('A41', '117293K', 'https://www.vu.edu.au/courses/bachelor-of-architectural-design-nbad/international', '["117293K"]', '["117293K"]'),
    ('A41', '117806A', 'https://www.vu.edu.au/courses/bachelor-of-exercise-and-sport-science-sbec/international', '["117806A"]', '["117806A"]'),
    ('A41', '119224G', 'https://www.vu.edu.au/courses/bachelor-of-applied-music-abam/international', '["119224G"]', '["119224G"]'),
    ('ADL', '115975M', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '115977J', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '115995G', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '115999C', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '116001B', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '116009E', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '116010A', 'https://adelaide.edu.au/study/degrees/2027/master-of-research/int/', '["116010A","116006H"]', '["116010A","116006H"]'),
    ('ADL', '116011M', 'https://adelaide.edu.au/study/degrees/2027/master-of-philosophy/int/', '["116007G"]', '["116007G"]'),
    ('ADL', '117881A', 'https://adelaide.edu.au/study/degrees/2027/bachelor-of-laws-honours-bachelor-of-commerce/int/', '["117407E"]', '["117407E"]'),
    ('ADL', '117978C', 'https://adelaide.edu.au/study/degrees/2027/master-of-project-management/int/', '["115952G"]', '["115952G"]'),
    ('ADL', '118890C', 'https://adelaide.edu.au/study/degrees/2027/master-of-professional-accounting/int/', '["115941K"]', '["115941K"]'),
    ('ADL', '118891B', 'https://adelaide.edu.au/study/degrees/2027/bachelor-of-science-honours/int/', '["115753C"]', '["115753C"]'),
    ('B2', '121412G', 'https://www.vu.edu.au/courses/master-of-artificial-intelligence-nmai/international', '["121412G"]', '["121412G","121415D"]'),
    ('B2', '121414E', 'https://www.vu.edu.au/courses/master-of-education-early-childhood-teaching-emec/international', null, null),
    ('B6', '071997F', 'https://www.vu.edu.au/courses/bachelor-of-information-technology-nbit/international', '["071997F"]', '["071997F","093390M"]'),
    ('B6', '092944A', 'https://www.vu.edu.au/courses/bachelor-of-business-bbns/international', '["092944A"]', '["092944A","092820B"]'),
    ('B6', '096869G', 'https://www.vu.edu.au/courses/bachelor-of-early-childhood-education-ebec/international', '["096869G"]', '["096869G","115485G"]'),
    ('B6', '103891C', 'https://www.vu.edu.au/courses/bachelor-of-cyber-security-nbcs/international', '["103891C"]', '["103891C","105067H"]'),
    ('B6', '105139H', 'https://www.vu.edu.au/courses/bachelor-of-early-childhood-education-and-leadership-ebcl/international', '["105139H"]', '["105139H","115486F"]'),
    ('B6', '108667D', 'https://www.vu.edu.au/courses/bachelor-of-data-science-nbds/international', '["108667D"]', '["108667D","121026F"]'),
    ('C', '115012G', 'https://www.vu.edu.au/courses/bachelor-of-science-honours-hhsc/international', '["115012G"]', '["115012G"]'),
    ('OLD7', '083307E', 'https://www.vu.edu.au/courses/master-of-applied-information-technology-nmit/international', '["083307E"]', '["083307E","083015F"]'),
    ('OLD7', '083310K', 'https://www.vu.edu.au/courses/master-of-education-emed/international', '["083310K"]', '["083310K","117853E"]'),
    ('OLD7', '103256H', 'https://www.vu.edu.au/courses/master-of-business-analytics-bmbu/international', '["103256H"]', '["103256H","105072M"]'),
    ('OLD7', '103292D', 'https://www.vu.edu.au/courses/graduate-diploma-in-cyber-security-ngcs/international', '["103292D"]', '["103292D","105069F"]'),
    ('OLD7', '103521G', 'https://www.vu.edu.au/courses/master-of-supply-chain-management-bmsu/international', '["103521G"]', '["103521G","105071A"]'),
    ('OLD7', '105066J', 'https://www.vu.edu.au/courses/graduate-certificate-in-cyber-security-ntcs/international', '["105066J"]', '["105066J","105068G"]'),
    ('OLD7', '105141C', 'https://www.vu.edu.au/courses/graduate-certificate-in-artificial-intelligence-ntai/international', '["105141C"]', '["105141C","106416F"]'),
    ('UQ', '0100213', 'https://study.uq.edu.au/study-options/programs/doctor-philosophy-7516?studentType=international', '["0100213"]', '["0100213","0100214"]'),
    ('UQ', '0100214', 'https://study.uq.edu.au/study-options/programs/doctor-philosophy-7516', '["0100213"]', '["0100213","0100214"]'),
    ('UQ', '0100215', 'https://study.uq.edu.au/study-options/programs/master-philosophy-7500?studentType=international', '["0100215"]', '["0100215","0100216"]'),
    ('UQ', '0100216', 'https://study.uq.edu.au/study-options/programs/master-philosophy-7500', '["0100215"]', '["0100215","0100216"]')    ) x(grp, code, url, before, after)
    join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = x.code and lower(cr.scheme) = 'cricos' and cr.status = 'active'
    join catalogue.courses co on co.id = cr.course_id and co.lifecycle_status = 'active'
    order by x.grp, x.code
  loop
    -- (0) today
    v_chk := security.course_page_check_v1(r.cid, r.url);
    if v_chk->>'rule' = 'shared_address_own_code' then v_today := v_today + 1; end if;
    -- the reading the check uses (its printed-codes read): newest ok fields_v1 of an open stored copy at this address, owned by the course or university
    v_ctid := null; v_cur := null;
    select rr.ctid, rr.output -> 'cricos_codes' into v_ctid, v_cur
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'fields_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
     where (e.source_url = r.url or e.source_url = any (security.course_page_url_variants_v1(r.pid, r.url)::text[]))
       and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
       and (e.entity_id = r.cid or e.entity_id = r.pid or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = r.pid))
     order by rr.recorded_at desc limit 1;
    if r.after is not null then
      if v_cur is distinct from r.before then v_proxy := v_proxy || r.code || ' '; continue; end if;  -- a newer reading since 27 Dec: reported, not judged
      update pipeline.reader_job_results set output = output || jsonb_build_object('cricos_label_list', r.after) where ctid = v_ctid;  -- release 288 §1: cricos_codes stays
    end if;
    v_chk := security.course_page_check_v1(r.cid, r.url);
    if r.grp = 'A41' then
      if v_chk->>'verdict' = 'pass' and v_chk->>'rule' = 'shared_address_own_code' then v_pass := v_pass + 1;
        -- (H) and (I), release 292 §2: the signed heading decides; the page row only where the signed read has no level-1 heading
        select rr.evidence_id into v_ev from pipeline.reader_job_results rr where rr.ctid = v_ctid;
        select ptx.ctid into v_pt from pipeline.reader_job_results ptx join pipeline.evidence_artifacts pe on pe.id = ptx.evidence_id
         where ptx.evidence_id = v_ev and ptx.route = 'page_text_v1' and ptx.status = 'ok' and ptx.evidence_sha256 = pe.content_hash
           and jsonb_typeof(ptx.output -> 'headings') = 'array' order by ptx.recorded_at desc limit 1;
        if v_pt is null then v_nopt := v_nopt + 1;
        else
          update pipeline.reader_job_results set output = jsonb_set(output, '{headings}', '[{"level": "1", "text": "Another Course Entirely"}]'::jsonb) where ctid = v_pt;
          v_chk := security.course_page_check_v1(r.cid, r.url);
          if v_chk->>'verdict' = 'refuse' and v_chk->>'rule' = 'shared_page' then v_h := v_h + 1;
          else v_fail := v_fail || r.code || ':H:' || coalesce(v_chk->>'rule', '?') || ' '; end if;
          update pipeline.reader_job_results set output = jsonb_set(output, '{headings}', '[]'::jsonb) where ctid = v_pt;
          select security.course_title_key(co.canonical_title) into v_tk from catalogue.courses co where co.id = r.cid;
          v_row := exists (select 1 from pipeline.coverage_course_pages g where g.provider_id = r.pid and g.read_status = 'read' and g.evidence_id = v_ev
                            and nullif(btrim(g.candidates->>'h1'), '') is not null and security.course_title_key(g.candidates->>'h1') = v_tk);
          v_chk := security.course_page_check_v1(r.cid, r.url);
          if (v_chk->>'rule' = 'shared_address_own_code') = v_row then v_i := v_i + 1;
          else v_fail := v_fail || r.code || ':I:' || coalesce(v_chk->>'rule', '?') || '/row=' || v_row::text || ' '; end if;
        end if;
      else v_fail := v_fail || r.code || ':' || coalesce(v_chk->>'rule', '?') || ' '; end if;
    elsif r.grp in ('B6', 'B2') then
      if v_chk->>'verdict' = 'refuse' then v_neg := v_neg + 1;
      else v_fail := v_fail || r.code || ':' || coalesce(v_chk->>'rule', '?') || '[' || coalesce(v_chk->'checks'->>'printed_codes', '') || '] '; end if;
    else
      if v_chk->>'rule' = 'shared_address_own_code' and jsonb_array_length(coalesce(r.after, '[]'::jsonb)) <> 1 then
        v_fail := v_fail || r.code || ':two-code-pass '; end if;
      v_rep := v_rep || r.grp || ' ' || r.code || ' ' || coalesce(v_chk->>'verdict', '?') || '/' || coalesce(v_chk->>'rule', '?') || '; ';
    end if;
  end loop;
  if v_proxy <> '' then raise exception 's2211: a newer reading than the 27 Dec re-read for: %', btrim(v_proxy); end if;
  if v_today <> 0 then raise exception 's2211 (0): % cases pass before any reading lists every code', v_today; end if;
  if v_pass <> 41 then raise exception 's2211 (A): % of 41 pass; not passing or wrong: %', v_pass, btrim(v_fail); end if;
  if v_neg <> 8 or v_fail <> '' then raise exception 's2211 (B)/(H)/(I): % of 8 refused; wrong: %', v_neg, btrim(v_fail); end if;
  if v_h + v_nopt <> 41 or v_i <> v_h then raise exception 's2211 (H)/(I): H % I % no signed text read %', v_h, v_i, v_nopt; end if;
  -- (E)
  if md5(coalesce(security.toolset_setting('pipeline', 'binding.identity_exceptions'), '[]'::jsonb)::text) <> v_ex_before then raise exception 's2211 (E): the exceptions changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2211: (0) none pass today; (A) 41 of 41 pass; (B) 8 of 8 refused; (H) % of % with a signed text read refused under another signed heading; (I) % follow the page row with no signed heading (% have no signed text read); (C) %', v_h, 41 - v_nopt, v_i, v_nopt, v_rep;
end $t$;
