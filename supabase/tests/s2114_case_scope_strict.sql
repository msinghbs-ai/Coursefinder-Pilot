-- CF-247 s2114 strict qualification case scope (COORD-S1 release 96 §2, release 97 §3(a) and §6; QA-10 and QA-11 fixtures), rolled back.
-- Nothing is named: the planted copy is a live case page bound to exactly one active course whose stored identity names that course; the "other"
-- course is another active course of the same university that has a page row. Every change is planted inside a sub-block that is rolled back.
--   (1) control: the copy is in scope; a live case the strict rule now refuses is only ever the release 97 §6 refusal (listed in the result);
--   (2) an inactive sole binding refuses (no fall-through to the identity or the official link);
--   (3) two active bindings refuse, though the identity names one of them;
--   (4) a single active binding that the identity disagrees with refuses;
--   (5) no binding, the identity naming one active course and no other binding of the address: in scope (the GOLD2 path);
--   (6) no binding, but the same address bound to another course through another stored copy: refused;
--   (7) entry: a registered entry source with no binding is in scope; bound to two courses it is refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare pv uuid; md text; ev uuid; cid uuid; oth uuid; oth2 uuid; p_url text; b text; ca timestamptz; q record; n int := 0; ev2 uuid; es uuid; esp uuid;
        w jsonb; cs record; v_out text[] := '{}'; n_live int;
begin
  b := security.reader_build_intended_v1() ->> 'build';
  ca := (security.reader_build_intended_v1() ->> 'confirmed_at')::timestamptz;
  -- the planted copy
  select c.provider_id, c.module, c.evidence_id, g.course_id, e.source_url into pv, md, ev, cid, p_url
    from pipeline.mapping_qualify_cases_all_v1 c
    join pipeline.coverage_course_pages g on g.evidence_id = c.evidence_id and g.status = 'bound'
    join catalogue.courses co on co.id = g.course_id and co.provider_id = c.provider_id and co.lifecycle_status = 'active'
    join pipeline.evidence_artifacts e on e.id = c.evidence_id
   where c.module in ('fees', 'intakes')
     and (select count(*) from pipeline.coverage_course_pages g2 where g2.evidence_id = c.evidence_id and g2.status = 'bound') = 1
     and array(select distinct s.course_id from security.stored_copy_identity_v1(c.provider_id, c.evidence_id) s) = array[g.course_id]
     and security.case_evidence_in_scope_v1(c.provider_id, c.module, c.evidence_id)
   order by c.evidence_id limit 1;
  if ev is null then raise exception 'test setup: no live case page bound to one active course with an agreeing identity'; end if;
  select g.course_id into oth from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
   where co.provider_id = pv and co.lifecycle_status = 'active' and g.course_id <> cid
     and not exists (select 1 from security.stored_copy_identity_v1(pv, ev) s where s.course_id = g.course_id)
   order by g.course_id limit 1;
  select g.course_id into oth2 from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
   where co.provider_id = pv and co.lifecycle_status = 'active' and g.course_id not in (cid, oth) order by g.course_id limit 1;
  if oth is null or oth2 is null then raise exception 'test setup: the university has no two other active courses with a page row'; end if;

  -- (1) control
  if not security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(1) the control copy is not in scope'; end if;
  -- every case behind a live cases qualification: a case the strict rule now refuses must be exactly the release 97 §6 refusal (no raw binding,
  -- the identity naming one active course, the same address bound to another course); any other reason fails the test
  for q in select distinct on (x.provider_id, x.version, x.module) x.provider_id, x.version, x.module
             from pipeline.mapping_module_qualifications x where x.baseline = 'cases' order by x.provider_id, x.version, x.module, x.saved_at desc, x.id desc loop
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is null then n := n + 1; end if;
    for cs in select c.evidence_id from pipeline.mapping_qualify_cases_all_v1 c
               where c.provider_id = q.provider_id and c.module = q.module and c.version = (w #>> '{figures,version_tested}')::int
                 and not security.case_evidence_in_scope_v1(c.provider_id, c.module, c.evidence_id) loop
      if exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = cs.evidence_id and g.status = 'bound')
         or (select count(distinct s.course_id) from security.stored_copy_identity_v1(q.provider_id, cs.evidence_id) s
              join catalogue.courses co on co.id = s.course_id and co.lifecycle_status = 'active') <> 1
         or not exists (select 1 from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                         join pipeline.evidence_artifacts e on e.id = cs.evidence_id
                        where g.status = 'bound' and split_part(e2.source_url, '#', 1) = split_part(e.source_url, '#', 1)
                          and g.course_id not in (select s.course_id from security.stored_copy_identity_v1(q.provider_id, cs.evidence_id) s)) then
        raise exception '(1) a live case left scope for a reason other than release 97 §6: % v% %', q.module, q.version, cs.evidence_id;
      end if;
      v_out := v_out || (q.module || ' v' || q.version || ' ' || left(cs.evidence_id::text, 8));
    end loop;
  end loop;
  if n = 0 then raise exception 'test setup: no live cases qualification passes its switch-on check'; end if;

  n_live := n;

  -- (2) an inactive sole binding
  begin
    update catalogue.courses set lifecycle_status = 'inactive' where id = cid;
    if security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(2) an inactive sole binding was in scope'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  -- (3) two active bindings, the identity naming one of them
  begin
    update pipeline.coverage_course_pages set evidence_id = ev, status = 'bound' where course_id = oth;
    if security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(3) a copy bound to two active courses was in scope'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  -- (4) one active binding that the identity disagrees with
  begin
    update pipeline.coverage_course_pages set status = 'unbound_s2114_test' where course_id = cid;
    update pipeline.coverage_course_pages set evidence_id = ev, status = 'bound' where course_id = oth;
    if security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(4) a binding the identity disagrees with was in scope'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  -- (5) no binding: the identity names one active course and no other binding of the address exists
  begin
    update pipeline.coverage_course_pages set status = 'unbound_s2114_test' where course_id = cid;
    update pipeline.coverage_course_pages g set status = 'unbound_s2114_test'
     where g.status = 'bound' and g.course_id <> cid
       and g.evidence_id in (select e.id from pipeline.evidence_artifacts e where split_part(e.source_url, '#', 1) = split_part(p_url, '#', 1));
    if not security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(5) the GOLD2 identity path was refused'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  -- (6) no binding, but the same address bound to another course through another stored copy
  begin
    update pipeline.coverage_course_pages set status = 'unbound_s2114_test' where course_id = cid;
    insert into pipeline.evidence_artifacts (evidence_type, source_url, content_hash, captured_at)
    select e.evidence_type, e.source_url, e.content_hash, now() from pipeline.evidence_artifacts e where e.id = ev returning id into ev2;
    update pipeline.coverage_course_pages set evidence_id = ev2, status = 'bound' where course_id = oth;
    if security.case_evidence_in_scope_v1(pv, md, ev) then raise exception '(6) an address bound to another course was in scope'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  -- (7) entry: a registered entry source with no binding, then bound to two courses
  select s.evidence_id, s.provider_id into es, esp from pipeline.entry_matrix_sources s
   where s.status = 'read' and not exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = s.evidence_id and g.status = 'bound')
     and security.provider_page_host_v1(s.provider_id, (select e.source_url from pipeline.evidence_artifacts e where e.id = s.evidence_id)) = 'own'
     and (select count(*) from pipeline.coverage_course_pages g2 join catalogue.courses co on co.id = g2.course_id
           where co.provider_id = s.provider_id and co.lifecycle_status = 'active') >= 2
   order by s.evidence_id limit 1;
  if es is null then raise exception 'test setup: no unbound registered entry source on a university''s own site'; end if;
  if not security.case_evidence_in_scope_v1(esp, 'entry', es) then raise exception '(7) an unbound registered entry source was not in scope'; end if;
  begin
    update pipeline.coverage_course_pages g set evidence_id = es, status = 'bound'
     where g.course_id in (select g2.course_id from pipeline.coverage_course_pages g2 join catalogue.courses co on co.id = g2.course_id
                            where co.provider_id = esp and co.lifecycle_status = 'active' order by g2.course_id limit 2);
    get diagnostics n = row_count;
    if n <> 2 then raise exception 'test setup: (7) did not bind two courses (% rows)', n; end if;
    if security.case_evidence_in_scope_v1(esp, 'entry', es) then raise exception '(7) an entry source bound to two courses was in scope'; end if;
    raise exception 's2114-undo';
  exception when raise_exception then if sqlerrm <> 's2114-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2114: raw bindings first (inactive sole, two, disagreeing identity refuse); the GOLD2 identity path with no other binding of the address; entry source unbound only; % live passing qualification(s); live cases now out of scope by release 97 §6 only: %', n_live, coalesce(nullif(array_to_string(v_out, ', '), ''), 'none');
end $t$;
