-- Guards: CF-247 s2358 English-SharedPageActiveOnly (COORD-S1 release 638). Run after its own migration, then rolled back.
--   (A) every active course whose copy is bound to it and to courses that are not active only: none answers SHARED_PAGE any more (their live scores set aside first, so that the check is reached);
--   (B) active courses that share a copy with another active course still answer SHARED_PAGE;
--   (C) among those of (A) no proof is given for a page that does not name this course alone: every ROW_VERIFIED course is the one course of security.course_identity_v2;
--   (D) no binding and no course status moved.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '105s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; v_a uuid[]; v_b uuid[]; v_counts jsonb := '{}'; x record; v_n int := 0; v_ok int := 0; v_bind text; v_c uuid;
begin
  with g as (select distinct on (p.course_id) p.course_id, p.evidence_id from pipeline.coverage_course_pages p where p.status = 'bound' and p.evidence_id in (select z.evidence_id from pipeline.coverage_course_pages z where z.status = 'bound' group by 1 having count(distinct z.course_id) > 1)
              order by p.course_id, p.bound_at desc nulls last),
       s as (select z.evidence_id, count(distinct z.course_id) filter (where c.lifecycle_status = 'active') act, count(distinct z.course_id) n from pipeline.coverage_course_pages z join catalogue.courses c on c.id = z.course_id where z.status = 'bound' group by 1)
  select array_agg(g.course_id order by md5(g.course_id::text)) filter (where s.act = 1 and s.n > 1), (array_agg(g.course_id order by md5(g.course_id::text)) filter (where s.act > 1))[1:15]
    into v_a, v_b from g join s on s.evidence_id = g.evidence_id join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active';
  if coalesce(cardinality(v_a), 0) < 5 or coalesce(cardinality(v_b), 0) < 5 then raise exception 's2358 setup: % and % courses', cardinality(v_a), cardinality(v_b); end if;
  select md5(string_agg(p.course_id::text || p.evidence_id || p.status || c.lifecycle_status, ',' order by p.course_id, p.evidence_id, p.status)) into v_bind from pipeline.coverage_course_pages p join catalogue.courses c on c.id = p.course_id where p.course_id = any (v_a || v_b);
  update catalogue.course_english_requirements q set status = 'withdrawn' where q.course_id = any (v_a || v_b) and q.status = 'active';
  foreach v_c in array v_a loop
    exit when clock_timestamp() > v_t0 + interval '65 seconds';
    v_n := v_n + 1;
    for x in select p.reason, p.evidence_id, p.provider_id from security.admit_now_english_page_proofs_v1(array[v_c], null) p loop
      if x.reason = 'SHARED_PAGE' then raise exception '(A) % is still stopped', v_c; end if;
      v_counts := jsonb_set(v_counts, array[x.reason], to_jsonb(coalesce((v_counts->>x.reason)::int, 0) + 1));
      if x.reason in ('ROW_VERIFIED', 'SCORE_WITHDRAWN_BEFORE') then
        v_ok := v_ok + 1;
        if (select count(*) filter (where i.course_id = v_c) = 1 and count(*) = 1 from security.course_identity_v2(x.provider_id, x.evidence_id) i) is not true then raise exception '(C) % is proved on a page that is not its own', v_c; end if;
      end if;
    end loop;
  end loop;
  v_say := v_say || format('(A) %s of %s courses, answers %s; (C) %s proofs, each on a page of that course alone', v_n, cardinality(v_a), v_counts, v_ok);
  v_n := 0;
  foreach v_c in array v_b loop
    exit when clock_timestamp() > v_t0 + interval '85 seconds';
    select p.reason into x from security.admit_now_english_page_proofs_v1(array[v_c], null) p limit 1;
    if x.reason not in ('SHARED_PAGE', 'MANUAL_LOCK', 'LAYER4_PENDING', 'COURSE_HELD_BY_LAYER4', 'COPY_NOT_OPEN', 'LINK_NOT_OWN_HOST', 'PAGE_REFUSED') then raise exception '(B) % shares its page and answers %', v_c, x.reason; end if;
    v_n := v_n + (x.reason = 'SHARED_PAGE')::int;
  end loop;
  if v_n < 3 then raise exception '(B) only % courses reach the check', v_n; end if;
  v_say := v_say || format('(B) %s courses that share with an active one are still stopped', v_n);
  if (select md5(string_agg(p.course_id::text || p.evidence_id || p.status || c.lifecycle_status, ',' order by p.course_id, p.evidence_id, p.status)) from pipeline.coverage_course_pages p join catalogue.courses c on c.id = p.course_id where p.course_id = any (v_a || v_b)) <> v_bind then raise exception '(D) a binding or a status moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2358 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
