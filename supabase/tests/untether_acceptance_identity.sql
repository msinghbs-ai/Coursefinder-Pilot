-- UNTETHER-01 §6 Untether-Equivalence (release 148 item 2, release 154 D5): v7.4.3 acceptance case GATE-02 (identity) on the existing D74 identity
-- routes (security.stored_copy_identity_v1, the stored-copy match; security.d74_intake_title_identity_v1, the intake title binding; CF-247 s1994, s2056),
-- rolled back. Every provider, stored copy and course is picked at run time from live stored copies with fenced reader results; no university, course,
-- URL, code or catalogue value is written here. The fixture changes (a second course given the same title, a second registration of the printed code,
-- the printed code's registrations made inactive) live only inside the transaction the runner rolls back.
--   GATE-02 (1): a unique title without a code identifies one course, and binds it, where the provider's active mapping allows title identity.
--   GATE-02 (2): the same kind of copy does not bind where the active mapping does not allow title identity.
--   GATE-02 (3): a shared title fails: once a second active course carries the same title, neither route identifies a course.
--   GATE-02 (4): a conflicting registration fails: once the printed code is registered to a second active course, no course is identified, and the route
--                does not fall back to the title.
--   GATE-02 (5): an unmatched printed code fails: a printed code that is no active course's registration here identifies nothing (no own-code or title
--                fallback), and the intake title binding refuses any page that prints a code.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  pa uuid; ea uuid; ua text; ca uuid; ta text;   -- (1) title-allowed provider, copy, address, course, title
  pb uuid; eb uuid; ub text;                     -- (2) provider whose mapping does not allow title identity
  px uuid; ex uuid; ux text; cx uuid;            -- (4, 5) a copy identified by its printed code
  co uuid; v_code text; n int; v_rows int; s record;
  out text[] := '{}';
begin
  -- (1) pick: a provider whose active intakes mapping is cricos_or_title with no address code pattern, and one of its fenced stored course copies
  -- that the stored-copy route identifies by exact title alone
  <<pick_a>>
  for s in select p.id from catalogue.providers p
            where security.d74_active_mapping_v1(p.id, 'intakes') #>> '{identity,rule}' = 'cricos_or_title' and security.mapping_course_code_pattern_v1(p.id) is null
            order by p.id loop
    for ea, ua in select e.id, e.source_url from catalogue.courses c join pipeline.evidence_artifacts e on e.entity_id = c.id and e.storage_path is not null and e.content_hash is not null
                   where c.provider_id = s.id and c.lifecycle_status = 'active'
                     and exists (select from pipeline.reader_job_results r join pipeline.reader_job_items i on i.evidence_id = r.evidence_id and i.route = r.route
                                   and i.result_reader_version = r.reader_version and i.fenced
                                  where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash)
                   order by e.captured_at desc, e.id limit 60 loop
      select count(*), (array_agg(x.course_id))[1] into n, ca from security.stored_copy_identity_v1(s.id, ea) x where x.basis = 'exact_title';
      if n = 1 and (select count(*) from security.stored_copy_identity_v1(s.id, ea)) = 1 then pa := s.id; exit pick_a; end if;
    end loop;
  end loop;
  if pa is null then raise exception 'test setup: no title-allowed provider with a copy identified by exact title'; end if;
  select c.canonical_title into ta from catalogue.courses c where c.id = ca;

  -- GATE-02 (1) unique title, no code, title identity allowed: both routes give the same one course
  if security.d74_intake_title_identity_v1(pa, ea, null, ua) is distinct from ca then
    raise exception 'GATE-02 (1) a unique title without a code did not bind where the mapping allows it';
  end if;
  out := array_append(out, 'GATE-02.1 unique title without a code binds where allowed');

  -- GATE-02 (5, first half, run here while the title is still unique) the intake title binding refuses the same unique-title page once any code is
  -- printed (a code no course holds, made at run time)
  select candidate into v_code from (select lpad((900000 + g)::text, 6, '0') || chr(90) candidate from generate_series(0, 999) g) z
   where not exists (select from catalogue.course_registrations cr where upper(btrim(cr.registration_code)) = z.candidate) order by candidate limit 1;
  if v_code is null then raise exception 'test setup: no unused code shape'; end if;
  if security.d74_intake_title_identity_v1(pa, ea, v_code, ua) is not null then
    raise exception 'GATE-02 (5) an unmatched printed code fell back to the title';
  end if;

  -- (2) pick: a provider whose active intakes mapping names another identity rule, and a copy the stored-copy route identifies by exact title
  <<pick_b>>
  for s in select p.id from catalogue.providers p
            where coalesce(security.d74_active_mapping_v1(p.id, 'intakes') #>> '{identity,rule}', 'cricos_or_title') <> 'cricos_or_title'
            order by p.id loop
    for eb, ub in select e.id, e.source_url from catalogue.courses c join pipeline.evidence_artifacts e on e.entity_id = c.id and e.storage_path is not null and e.content_hash is not null
                   where c.provider_id = s.id and c.lifecycle_status = 'active'
                     and exists (select from pipeline.reader_job_results r join pipeline.reader_job_items i on i.evidence_id = r.evidence_id and i.route = r.route
                                   and i.result_reader_version = r.reader_version and i.fenced
                                  where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash)
                   order by e.captured_at desc, e.id limit 12 loop
      if (select count(*) filter (where x.basis = 'exact_title') = 1 and count(*) = 1 from security.stored_copy_identity_v1(s.id, eb) x) then pb := s.id; exit pick_b; end if;
    end loop;
  end loop;
  if pb is null then raise exception 'test setup: no provider without title identity that has a copy identified by exact title'; end if;

  -- GATE-02 (2) the same kind of copy does not bind when the mapping does not allow title identity
  if security.d74_intake_title_identity_v1(pb, eb, null, ub) is not null then
    raise exception 'GATE-02 (2) a title bound where the active mapping does not allow title identity';
  end if;
  out := array_append(out, 'GATE-02.2 no title binding where the mapping does not allow it');

  -- GATE-02 (3) shared title: another active course of the same provider (no manual lock) is given the same title inside the transaction
  select c.id into co from catalogue.courses c
   where c.provider_id = pa and c.lifecycle_status = 'active' and c.id <> ca
     and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id)
   order by c.id limit 1;
  if co is null then raise exception 'test setup: no second unlocked active course at the title-allowed provider'; end if;
  update catalogue.courses set canonical_title = ta where id = co;
  if (select canonical_title from catalogue.courses where id = co) is distinct from ta then raise exception 'test setup: the shared title was not set'; end if;
  if exists (select from security.stored_copy_identity_v1(pa, ea)) or security.d74_intake_title_identity_v1(pa, ea, null, ua) is not null then
    raise exception 'GATE-02 (3) a title shared by two active courses identified a course';
  end if;
  out := array_append(out, 'GATE-02.3 shared title fails on both routes');

  -- (4, 5) pick: a fenced stored course copy the stored-copy route identifies by its printed code, at a provider with a second unlocked active course
  <<pick_x>>
  for s in select p.id from catalogue.providers p
            where security.d74_active_mapping_v1(p.id, 'intakes') #>> '{identity,rule}' is not null
            order by p.id loop
    for ex, ux in select e.id, e.source_url from catalogue.courses c join pipeline.evidence_artifacts e on e.entity_id = c.id and e.storage_path is not null and e.content_hash is not null
                   where c.provider_id = s.id and c.lifecycle_status = 'active'
                     and exists (select from pipeline.reader_job_results r join pipeline.reader_job_items i on i.evidence_id = r.evidence_id and i.route = r.route
                                   and i.result_reader_version = r.reader_version and i.fenced
                                  where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash)
                   order by e.captured_at desc, e.id limit 12 loop
      select x.course_id into cx from security.stored_copy_identity_v1(s.id, ex) x where x.basis = 'cricos_code';
      if cx is not null then
        select c.id into co from catalogue.courses c
         where c.provider_id = s.id and c.lifecycle_status = 'active' and c.id <> cx
           and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id)
         order by c.id limit 1;
        if co is not null then px := s.id; exit pick_x; end if;
      end if;
    end loop;
  end loop;
  if px is null then raise exception 'test setup: no copy identified by its printed code at a provider with a second unlocked course'; end if;

  -- GATE-02 (4) conflicting registration: each of the identified course's active codes is registered to the second course too
  insert into catalogue.course_registrations (course_id, scheme, registration_code, status)
  select co, cr.scheme, cr.registration_code, 'active' from catalogue.course_registrations cr
   where cr.course_id = cx and lower(cr.scheme) = 'cricos' and cr.status = 'active'
     and not exists (select from catalogue.course_registrations y where y.course_id = co and y.scheme = cr.scheme and y.registration_code = cr.registration_code);
  get diagnostics v_rows = row_count;
  if v_rows = 0 then raise exception 'test setup: no active code of the identified course to register twice'; end if;
  if exists (select from security.stored_copy_identity_v1(px, ex)) then
    raise exception 'GATE-02 (4) a printed code registered to two active courses identified a course (or fell back to the title)';
  end if;
  out := array_append(out, 'GATE-02.4 conflicting registration fails, no title fallback');

  -- GATE-02 (5, second half) unmatched printed code: the printed codes are no active course's registration here, so nothing is identified by code, own code or title
  update catalogue.course_registrations cr set status = 'inactive'
   where lower(cr.scheme) = 'cricos' and cr.status = 'active' and cr.course_id in (select c.id from catalogue.courses c where c.provider_id = px)
     and upper(btrim(cr.registration_code)) in (select upper(btrim(y.registration_code)) from catalogue.course_registrations y where y.course_id = cx and lower(y.scheme) = 'cricos');
  if exists (select from security.stored_copy_identity_v1(px, ex)) then
    raise exception 'GATE-02 (5) a printed code that is no active course here still identified a course';
  end if;
  out := array_append(out, 'GATE-02.5 unmatched printed code fails, no own-code or title fallback');

  raise exception 'CF-DBTEST-PASSED untether_acceptance_identity: % checks: %', array_length(out, 1), array_to_string(out, '; ');
end $t$;
