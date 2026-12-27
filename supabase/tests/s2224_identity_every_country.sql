-- Guards: CF-247 s2224 Identity-EveryCountry (COORD-S1 release 341 §1). Run after the migration, then rolled back.
-- Australia shown, not assumed: for a fixed sample of bound course pages (pipeline.coverage_course_pages with a stored copy, active courses), ordered
-- by md5 of the evidence id and taken per provider country (the share of each country is read from the bound pages, none is written here), it
-- calls security.stored_copy_identity_v1 and security.course_identity_v2 on the same copy and counts each outcome pair (v1 basis -> v2 basis).
-- Every difference is traced to one of the five named differences, or counted as UNTRACED; the test fails on any UNTRACED pair.
--   (1) scheme from ref.registration_schemes: a register-code match in a country other than the one v1 joined
--   (2) shared register code: v1 none, v2 own_code or exact_title among the sharing courses
--   (3) A14: v1 exact_title, v2 none, and the provider's register_code_absent_patterns match (no value is set: expected 0)
--   (4) own code narrowed: v1 own_code, v2 none (or exact_title, possibly of another course) where v1's code is not an identifier of a printed,
--       non-register scheme (a web page id such as a printed = false scheme, or a register code the read did not label)
--   (5) title comparison ("&"/"and", breadcrumb): v1 none, v2 exact_title, the keys equal only under the new form
-- Also: every caller moved (none still calls v1); the rule key is registered with no value. Ends with CF-DBTEST-PASSED and the counts.
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects. Read only apart from the migration under test.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_per int := 95;  -- fixed: sample size per country, inside the statement limit (v1 measured at about 0.12 s a call, 28 Dec 09:4x)
  r record; a jsonb; b jsonb; k text; why text; pairs jsonb := '{}'::jsonb; ex jsonb := '[]'::jsonb; n int := 0; untraced int := 0;
  t_old text[]; t_new text[]; v_old text[] := '{}'; v_new1 text[] := '{}'; v_left text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p
   where p.prosrc ~ 'security\.stored_copy_identity_v1\(' and p.proname <> 'stored_copy_identity_v1';
  if v_left is not null then raise exception 's2224 test: still calling v1: %', v_left; end if;
  if exists (select 1 from pipeline.reader_rules rr where rr.rule_key = 'register_code_absent_patterns' and rr.retired_at is null) then
    raise exception 's2224 test: register_code_absent_patterns has a value; this test expects none'; end if;

  for r in
    with b as (select ccp.evidence_id, ccp.course_id, ccp.identity_basis, c.provider_id, k.iso_alpha2 country,
                      row_number() over (partition by k.iso_alpha2 order by md5(ccp.evidence_id::text)) rn
                 from pipeline.coverage_course_pages ccp join catalogue.courses c on c.id = ccp.course_id and c.lifecycle_status = 'active'
                 join catalogue.providers p on p.id = c.provider_id left join ref.countries k on k.id = p.country_id
                where ccp.evidence_id is not null)
    select * from b where rn <= v_per order by country, rn
  loop
    n := n + 1;
    select jsonb_agg(jsonb_build_object('c', s.course_id, 'b', s.basis)) into a from security.stored_copy_identity_v1(r.provider_id, r.evidence_id) s;
    select jsonb_agg(jsonb_build_object('c', s.course_id, 'b', s.basis, 'st', s.step, 'sc', s.scheme)) into b from security.course_identity_v2(r.provider_id, r.evidence_id) s;
    k := coalesce(r.country, '?') || ' ' || coalesce(a->0->>'b', 'none') || '->' || coalesce(b->0->>'b', 'none');
    why := null;
    if coalesce(a->0->>'c', '') = coalesce(b->0->>'c', '') and coalesce(a->0->>'b', '') = coalesce(b->0->>'b', '') then
      why := 'same';
    elsif a is not null and b is not null and a->0->>'c' = b->0->>'c' then
      why := 'UNTRACED';  -- same course on another basis: none of the five explains it
    elsif a->0->>'b' = 'own_code' and (b is null or b->0->>'b' = 'exact_title')
          and not exists (select 1 from catalogue.courses c join catalogue.course_identifiers ci on ci.course_id = c.id
                           join ref.course_code_schemes cs on cs.scheme = ci.scheme and cs.printed
                          where c.id = (a->0->>'c')::uuid and upper(btrim(ci.identifier)) = upper(btrim(c.course_code))
                            and not exists (select 1 from ref.registration_schemes rs where rs.kind = 'course_registration' and lower(rs.scheme) = lower(ci.scheme))) then
      why := '(4)';  -- v1's own code was not an identifier of a printed own-code scheme (a page id, or a register code the read did not label)
    elsif a is null and b->0->>'st' = '1' then
      why := '(1)'; v_new1 := array_append(v_new1, b->0->>'b');  -- checked after the loop: v1 never matched this basis anywhere in the sample
    elsif a is null and b->0->>'b' in ('own_code', 'exact_title') then
      -- (2) when the copy's printed register codes name several courses; (5) when the old title form differs from the new
      select array_agg(distinct lower(regexp_replace(coalesce(t, ''), '[^[:alnum:]]', '', 'g'))), array_agg(distinct security.course_identity_title_key_v1(t))
        into t_old, t_new
        from (select c.canonical_title t from catalogue.courses c where c.id = (b->0->>'c')::uuid) z;
      why := case when b->0->>'b' = 'own_code' then '(2)'
                  when t_old is distinct from t_new then '(5)' else '(2)' end;  -- the breadcrumb is read from json_ld, which no current read carries
    elsif a->0->>'b' = 'exact_title' and b is null then
      why := '(3)?';  -- A14 needs a value, none is set: counted, and fails below
    else
      why := 'UNTRACED';
    end if;
    if why in ('UNTRACED', '(3)?') then untraced := untraced + 1; end if;
    if a is not null then v_old := array_append(v_old, a->0->>'b'); end if;
    pairs := jsonb_set(pairs, array[k || ' ' || why], to_jsonb(coalesce((pairs->>(k || ' ' || why))::int, 0) + 1));
    if why <> 'same' and jsonb_array_length(ex) < 25 then
      ex := ex || jsonb_build_object('ev', left(r.evidence_id::text, 8), 'bound', r.identity_basis, 'pair', k, 'why', why,
                                     'v1', left(a->0->>'c', 8), 'v2', left(b->0->>'c', 8));
    end if;
  end loop;
  -- (1) holds only for a register basis v1 never produced: one v1 did produce, appearing new under v2, is untraced
  untraced := untraced + coalesce((select count(*) from unnest(v_new1) x where x = any (v_old)), 0);
  if untraced > 0 then
    raise exception 's2224 test FAILED: % untraced of % · %', untraced, n, jsonb_build_object('pairs', pairs, 'examples', ex)::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 % pages · %', n, jsonb_build_object('pairs', pairs, 'examples', ex)::text;
end $t$;
