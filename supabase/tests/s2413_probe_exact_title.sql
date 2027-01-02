-- Guards: CF-247 s2413 Probe-ExactTitle (PA-2027-01-02-2216; engine test 2). Run after its own migration, then rolled back. Pages are picked at run time: bound course pages of three countries whose text prints no code of their course.
--   (A) a page the identity question gives to its course is proved by that basis, and the vet no longer says VARIANT_MISMATCH; for another course of the same university the same page proves nothing and is still refused;
--   (B) a page the identity question gives to nobody proves nothing;
--   (C) a page that prints the course's code answers as before, and security.capture_vet_v1 answers as before for every page;
--   (D) a stored probe that failed for OWN_CODE_NOT_ON_PAGE is judged again: a page with a proof no longer fails for it; a page without one still does.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No site is asked. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; v_id uuid; v_basis text; v_other uuid; v_cc text[] := '{}'; v_say text[] := '{}'; v_none integer := 0; v_code integer := 0; v_re integer := 0; v_won integer := 0; v_seen integer := 0; v_pages jsonb; r jsonb; v_prof pipeline.university_profiles; v_first jsonb := '{"type": "none"}'; e jsonb; v_proof text;
begin
  for x in select z.* from (select g.course_id, g.provider_id, g.evidence_id, k.iso_alpha2 cc, t.txt, row_number() over (partition by k.iso_alpha2 order by md5(g.course_id::text)) rn
             from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join catalogue.providers p on p.id = g.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id and k.iso_alpha2 in ('AU', 'NZ', 'CA')
             join lateral (select q.output->>'text' txt from pipeline.reader_job_results q where q.evidence_id = g.evidence_id and q.route = 'page_text_v1' and q.status = 'ok' order by q.recorded_at desc limit 1) t on length(t.txt) > 2000
            where g.status = 'bound' and g.evidence_id is not null and md5(g.course_id::text) < '18') z where z.rn <= 40 loop  -- fixed: a fixed share of the pages, for the time limit
    if security.uniscout_own_code_kind_v1(x.course_id, x.txt) is not null then
      v_code := v_code + 1;
      if security.uniscout_probe_proof_v1(x.course_id, x.txt, x.evidence_id) is distinct from security.uniscout_own_code_kind_v1(x.course_id, x.txt) then raise exception '(C) a printed code is answered otherwise'; end if;
    else
      if security.capture_vet_v1(x.course_id, x.txt, '{}')->>'fail' is distinct from 'VARIANT_MISMATCH' then raise exception '(C) the old vet answers otherwise'; end if;
      v_id := null; v_basis := null; select i.course_id, i.basis into v_id, v_basis from security.course_identity_v2(x.provider_id, x.evidence_id) i limit 1;
      if v_id = x.course_id then
        if security.uniscout_probe_proof_v1(x.course_id, x.txt, x.evidence_id) is distinct from v_basis or security.uniscout_probe_vet_v2(x.course_id, x.txt, null, v_first, x.evidence_id) is not distinct from 'VARIANT_MISMATCH' then raise exception '(A) % is not proved', x.course_id; end if;
        select c.id into v_other from catalogue.courses c where c.provider_id = x.provider_id and c.lifecycle_status = 'active' and c.id <> x.course_id and security.uniscout_own_code_kind_v1(c.id, x.txt) is null limit 1;
        if v_other is not null and (security.uniscout_probe_proof_v1(v_other, x.txt, x.evidence_id) is not null or security.uniscout_probe_vet_v2(v_other, x.txt, null, v_first, x.evidence_id) is distinct from 'VARIANT_MISMATCH') then raise exception '(A) the page proves another course'; end if;
        if not x.cc = any (v_cc) then v_cc := v_cc || x.cc::text; v_say := v_say || format('%s by %s', x.cc, v_basis); end if;
      else v_none := v_none + 1;
        if security.uniscout_probe_proof_v1(x.course_id, x.txt, x.evidence_id) is not null then raise exception '(B) an unproved page is taken'; end if;
      end if;
    end if;
  end loop;
  if cardinality(v_cc) < 2 or v_none = 0 or v_code = 0 then raise exception 's2413 setup: proved in %, % without a proof, % with a code', v_cc, v_none, v_code; end if;

  -- (D)
  for x in select u.* from pipeline.university_profiles u join catalogue.providers p on p.id = u.provider_id join ref.countries k on k.id = p.country_id where u.state = 'failed' and u.profile->'exceptions' @> '[{"reason": "OWN_CODE_NOT_ON_PAGE"}]' and u.profile #>> '{international_view,proven_by}' = 'uniscout_probe'
              and not exists (select 1 from jsonb_array_elements(u.profile #> '{probe,pages}') e2 where e2->>'evidence_id' is null)
              and exists (select 1 from jsonb_array_elements(u.profile #> '{probe,pages}') e3 join catalogue.courses c on c.id = (e3->>'course_id')::uuid cross join lateral security.course_identity_v2(c.provider_id, (e3->>'evidence_id')::uuid) i where i.course_id = c.id and e3->>'own_code' is null)
             order by u.created_at desc limit 6 loop  -- fixed: the time limit
    select jsonb_agg(jsonb_build_object('course_id', e2->'course_id', 'view_url', e2->'view_url', 'crawl_id', (select g.crawl_id from pipeline.ondemand_crawl_pages g where g.evidence_id = (e2->>'evidence_id')::uuid order by g.stored_at desc limit 1))) into v_pages from jsonb_array_elements(x.profile #> '{probe,pages}') e2;
    continue when exists (select 1 from jsonb_array_elements(v_pages) e2 where e2->>'crawl_id' is null);
    update pipeline.university_profiles z set state = 'probing', version = (select max(w.version) + 1 from pipeline.university_profiles w where w.provider_id = x.provider_id), profile = (z.profile - 'exceptions') || jsonb_build_object('probe', jsonb_build_object('pages', v_pages, 'candidate', v_first)) where z.id = x.id;
    r := security.uniscout_stage_v1(x.run_id, 'uniscout', '{}');
    select * into v_prof from pipeline.university_profiles where id = x.id;
    continue when v_prof.state = 'probing';
    v_re := v_re + 1;
    for e in select q from jsonb_array_elements(v_prof.profile #> '{probe,pages}') q loop
      continue when (e->>'page_text')::boolean is not true;
      v_proof := e->>'own_code'; v_seen := v_seen + 1;
      if (v_proof is null) is distinct from exists (select 1 from jsonb_array_elements(v_prof.profile->'exceptions') f where f->>'course_id' = e->>'course_id' and f->>'reason' = 'OWN_CODE_NOT_ON_PAGE') and e->>'marker' = 'true' then raise exception '(D) page % : proof %, exceptions %', e->>'view_url', v_proof, v_prof.profile->'exceptions'; end if;
      if v_proof is not null and v_proof not in ('cricos', 'course_code') then v_won := v_won + 1; end if;
    end loop;
    exit when v_won > 0 and v_re >= 2;
  end loop;
  if v_re = 0 or v_won = 0 then raise exception 's2413 setup: % stored probes judged again, % pages won', v_re, v_won; end if;
  raise exception 'CF-DBTEST-PASSED s2413: proved without a code: %; % pages without any proof stay refused, % with a code as before; % stored probes judged again, % of % pages now proved by title', array_to_string(v_say, ', '), v_none, v_code, v_re, v_won, v_seen;
end $t$;
