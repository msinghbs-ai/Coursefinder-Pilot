-- Guards: CF-247 s2224 Identity-EveryCountry stage 2 (COORD-S1 release 343 §5). Run after the migration, then rolled back.
-- The seven functions named in release 343 §5 lose their CRICOS scheme and country literals, their CRICOS output keys and the CRICOS-form test
-- (security.cricos_code_ok_v1); five readers of configuration take their place. Each substitution is shown, not assumed, on live rows:
--   (a) read_register_code_v1(provider, reading) equals the reading's 'cricos' key for Australian providers (the old literal);
--   (b) read_register_code_list_v1 equals the reading's 'cricos_codes' value for Australian providers;
--   (c) read_prints_register_code_v1(provider, reading, the course's code) equals the old expression for Australian providers;
--   (d) course_register_scheme_v1(course, its code) is set exactly when security.cricos_code_ok_v1 accepted the code, for Australian courses;
--   (e) the D74 page proofs' provider gate passes every active Australian university and university college (the old literal country).
-- The old literals are named here only to compare against them; the migration names none. Any Australian difference fails the test.
-- Outside Australia it counts, without failing: readings whose 'cricos' key the old code read and the new code does not (another country's
-- provider), courses the CRICOS-form test accepted that hold no registration of their country's scheme, and the providers and D74 candidate
-- pages the configured gate newly admits (for COORD-S1: the old literal kept every other country out of the D74 page proofs); the D74 candidate
-- pages are counted in s2224_identity_every_country_d74_gate.sql (its own statement time).
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects. Read only apart from the migration under test.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_per int := 300;   -- fixed: sample of bound pages per country (latest signed fields_v1 reading of the bound copy)
  r record; n int := 0; au int := 0; au_code int := 0; au_list int := 0; bad jsonb := '[]'::jsonb; outside jsonb := '{}'::jsonb;
  v_old_code text; v_old_list jsonb; v_old_prints boolean; k text; v_left text;
begin
  -- read-back: no literal left in the seven functions
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'security'
     and p.proname in ('d74_candidate_pages_v1', 'd74_candidate_rows_pages_v1', 'd74_container_rows_pages_v1', 'intake_fill_gate_v2',
                       'course_page_bind_copy_v1', 'course_page_rebind_v1', 'reader_job_admit_fees_v1')
     and p.prosrc ~* $$'cricos'|'au'|'cricos_codes'|'cricos_code'|cricos_code_ok_v1$$;
  if v_left is not null then raise exception 's2224 stage 2 test: literal left in %', v_left; end if;

  -- (a) to (d) on bound pages per country
  for r in
    with b as (select ccp.evidence_id, ccp.course_id, c.provider_id, upper(c.course_code) code, coalesce(kc.iso_alpha2, '?') country,
                      row_number() over (partition by kc.iso_alpha2 order by md5(ccp.evidence_id::text)) rn
                 from pipeline.coverage_course_pages ccp join catalogue.courses c on c.id = ccp.course_id
                 join catalogue.providers p on p.id = c.provider_id left join ref.countries kc on kc.id = p.country_id
                where ccp.evidence_id is not null)
    select b.*, (select x.output from pipeline.reader_job_results x where x.evidence_id = b.evidence_id and x.route = 'fields_v1' and x.status = 'ok'
                  order by x.recorded_at desc limit 1) output
      from b where rn <= v_per order by country, rn
  loop
    n := n + 1;
    v_old_code := r.output->>'cricos';
    v_old_list := r.output->'cricos_codes';
    v_old_prints := coalesce((jsonb_typeof(r.output->'cricos_codes') = 'array' and (r.output->'cricos_codes') ? r.code)
                             or upper(coalesce(r.output->>'cricos', '')) = r.code, false);
    if r.country = 'AU' then
      au := au + 1;
      if v_old_code is not null then au_code := au_code + 1; end if;
      if jsonb_typeof(v_old_list) = 'array' and jsonb_array_length(v_old_list) > 0 then au_list := au_list + 1; end if;
      if security.read_register_code_v1(r.provider_id, r.output) is distinct from v_old_code then
        bad := bad || jsonb_build_object('t', 'a', 'ev', left(r.evidence_id::text, 8)); end if;
      if security.read_register_code_list_v1(r.provider_id, r.output) is distinct from v_old_list then
        bad := bad || jsonb_build_object('t', 'b', 'ev', left(r.evidence_id::text, 8)); end if;
      if r.code is not null and security.read_prints_register_code_v1(r.provider_id, r.output, r.code) is distinct from v_old_prints then
        bad := bad || jsonb_build_object('t', 'c', 'ev', left(r.evidence_id::text, 8)); end if;
      if (security.course_register_scheme_v1(r.course_id, r.code) is not null) is distinct from coalesce(security.cricos_code_ok_v1(r.provider_id, r.code), false) then
        bad := bad || jsonb_build_object('t', 'd', 'course', left(r.course_id::text, 8)); end if;
    else
      if v_old_code is not null and security.read_register_code_v1(r.provider_id, r.output) is distinct from v_old_code then
        k := r.country || ' cricos key no longer read';
        outside := jsonb_set(outside, array[k], to_jsonb(coalesce((outside->>k)::int, 0) + 1)); end if;
      if coalesce(security.cricos_code_ok_v1(r.provider_id, r.code), false) and security.course_register_scheme_v1(r.course_id, r.code) is null then
        k := r.country || ' CRICOS form, no registration of the country scheme';
        outside := jsonb_set(outside, array[k], to_jsonb(coalesce((outside->>k)::int, 0) + 1)); end if;
      if security.course_register_scheme_v1(r.course_id, r.code) is not null then
        k := r.country || ' code held on the country register';
        outside := jsonb_set(outside, array[k], to_jsonb(coalesce((outside->>k)::int, 0) + 1)); end if;
    end if;
  end loop;
  if au = 0 or au_code = 0 then raise exception 's2224 stage 2 test: no Australian reading with a printed code in the sample (au %, with code %)', au, au_code; end if;

  -- (e) the gate: every active Australian university and university college passes it
  if exists (select 1 from catalogue.providers p join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 = 'AU'
               join ref.provider_types pt on pt.id = p.provider_type_id and pt.code in ('university', 'university_college')
              where p.lifecycle_status = 'active' and cardinality(security.course_register_schemes_v1(p.id)) = 0) then
    bad := bad || jsonb_build_object('t', 'e'); end if;
  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 2 test FAILED: % Australian differences · %', jsonb_array_length(bad), jsonb_build_object('bad', bad, 'outside_au', outside)::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 2 · %', jsonb_build_object('pages', n, 'au', au, 'au_with_code', au_code, 'au_with_list', au_list,
    'au_differences', 0, 'outside_au', outside)::text;
end $t$;
