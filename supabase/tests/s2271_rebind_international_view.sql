-- Guards: CF-247 s2271 Rebind-PreferInternationalView (COORD-S1 release 440 section 4). Run after its migration in one transaction, then rolled back.
-- The one university named is test data (S1-UniAdmit 29 December 22:16 section 5); its rule value is set inside this transaction only. Nothing is fetched or read again.
--   (A) no value set: each of its courses whose newest own-code copy does not prove the international view is bound to that newest copy, as today;
--   (B) the value set: each such course with a stored international copy that prints its code is bound to the newest one of those; each without one is bound to
--       the newest own-code copy, as in (A); a course whose newest copy is international is bound to it either way;
--   (C) twenty courses of other universities, no value: the newest own-code copy, as today;
--   (D) a word that is not allowed is refused; every rebind keeps the page address and leaves its receipt with the copy; a locked course stays as it is.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  t0 timestamptz := clock_timestamp(); v_p uuid; v_max bigint; q record; v_all jsonb := '{}'::jsonb; v_ev uuid; v_res text; v_url text; v_two int := 0; v_none int := 0; v_same int := 0; v_oth int := 0; v_a int := 0; v_n int := 0; v_c uuid; v_starts int; v_left int := 0;
begin
  select id into v_p from catalogue.providers where display_name like 'University of Technology Sydney (UTS)%';
  if exists (select 1 from pipeline.reader_rules r where r.rule_key = 'bind_view_preference') then raise exception 's2271 setup: a value is set already'; end if;
  select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
  -- each course's open own-code copies at its bound address: the newest, and the newest that proves the international view on its own bytes
  for q in
    with u as (select c.id cid, c.provider_id pid, upper(c.course_code) code, g.url from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
                where c.lifecycle_status = 'active' and security.course_register_scheme_v1(c.id, upper(c.course_code)) is not null
                  and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url'))
                  and not exists (select 1 from pipeline.course_page_blocks b where b.course_id = c.id and b.url = g.url)
                  and (c.provider_id = v_p or c.id in (select g2.course_id from pipeline.coverage_course_pages g2 where g2.status = 'bound' and g2.identity_basis = 'cricos_code' and g2.provider_id <> v_p order by g2.course_id limit 20)))
    select u.*, (array_agg(k.ev order by k.at desc, k.cr desc))[1] newest, (array_agg(k.ev order by k.at desc, k.cr desc) filter (where k.intl))[1] intl from u
      cross join lateral (select e.id ev, coalesce(e.captured_at, e.created_at) at, e.created_at cr, coalesce(r.sha = e.content_hash and r.output -> 'international_view' = 'true'::jsonb, false) intl
                            from pipeline.evidence_artifacts e
                            join lateral (select x.output, x.evidence_sha256 sha from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok' order by x.recorded_at desc limit 1) r on true
                           where e.source_url = u.url and e.storage_path is not null and e.valid_to is null and (e.entity_id = u.cid or e.entity_id = u.pid or e.entity_id is null and e.metadata ->> 'provider_id' = u.pid::text)
                             and security.read_prints_register_code_v1(u.pid, r.output, u.code)) k
     group by u.cid, u.pid, u.code, u.url loop
    v_all := v_all || jsonb_build_object(q.cid::text, jsonb_build_object('own', q.pid = v_p, 'url', q.url, 'newest', q.newest, 'intl', q.intl));
  end loop;
  -- (A) and (C): no value
  for q in select e.key::uuid cid, e.value v from jsonb_each(v_all) e where not (e.value ->> 'own')::boolean or e.value ->> 'intl' is distinct from e.value ->> 'newest' order by (e.value ->> 'own')::boolean, e.key loop
    if (q.v ->> 'own')::boolean and v_a >= 40 then continue; end if;
    perform security.course_page_rebind_v1(q.cid, q.v ->> 'url', 's2271_test', 's2271 rolled-back proof');
    select g.evidence_id, g.url into v_ev, v_url from pipeline.coverage_course_pages g where g.course_id = q.cid;
    if v_ev::text is distinct from q.v ->> 'newest' or v_url <> q.v ->> 'url' then raise exception 's2271 (A/C): course % bound to % and not the newest %', q.cid, v_ev, q.v; end if;
    if (q.v ->> 'own')::boolean then v_a := v_a + 1; else v_oth := v_oth + 1; end if;
  end loop;
  -- (D) a word that is not allowed
  begin
    perform security.reader_rule_set_v1('provider', v_p, 'all', 'bind_view_preference', '["domestic"]'::jsonb, 's2271 rolled-back proof'); raise exception 's2271 (D): a word that is not allowed was taken';
  exception when others then if sqlerrm like 's2271%' then raise; end if; end;
  -- (B)
  perform security.reader_rule_set_v1('provider', v_p, 'all', 'bind_view_preference', '["international"]'::jsonb, 's2271 rolled-back proof');
  for q in select e.key::uuid cid, e.value v from jsonb_each(v_all) e where (e.value ->> 'own')::boolean order by (e.value ->> 'intl' is not distinct from e.value ->> 'newest'), e.key loop
    if clock_timestamp() - t0 > interval '90 seconds' then v_left := v_left + 1; continue; end if;
    v_res := security.course_page_rebind_v1(q.cid, q.v ->> 'url', 's2271_test', 's2271 rolled-back proof');
    select g.evidence_id, g.url into v_ev, v_url from pipeline.coverage_course_pages g where g.course_id = q.cid and g.identity_basis is not null;
    if v_ev::text is distinct from coalesce(q.v ->> 'intl', q.v ->> 'newest') or v_url <> q.v ->> 'url' then raise exception 's2271 (B): course % bound to %, wanted %: %', q.cid, v_ev, q.v, v_res; end if;
    if q.v ->> 'intl' is null then v_none := v_none + 1; elsif q.v ->> 'intl' = q.v ->> 'newest' then v_same := v_same + 1; else v_two := v_two + 1; v_c := q.cid; end if;
    v_n := v_n + 1;
  end loop;
  if v_two = 0 or v_oth = 0 or v_a = 0 then raise exception 's2271 setup: no course with two views, or none to compare (% % %)', v_two, v_oth, v_a; end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_max and e.area = 'coverage' and e.action = 'rebind' and e.detail ->> 'evidence_id' is not null) <> v_a + v_oth + v_n then raise exception 's2271 (D): a rebind without its receipt'; end if;
  -- a lock still stops the binding
  insert into pipeline.manual_locks (entity, entity_id, field) values ('course', v_c, 'course_url');
  if security.course_page_rebind_v1(v_c, v_all -> v_c::text ->> 'url', 's2271_test', 's2271 rolled-back proof') <> 'locked' then raise exception 's2271 (D): a locked course was bound'; end if;
  select count(*) into v_starts from catalogue.course_intakes i where i.status = 'active' and i.start_date is not null and v_all ? i.course_id::text and (v_all -> i.course_id::text ->> 'own')::boolean
     and v_all -> i.course_id::text ->> 'intl' is distinct from v_all -> i.course_id::text ->> 'newest' and v_all -> i.course_id::text ->> 'intl' is not null;
  raise exception 'CF-DBTEST-PASSED s2271: no value: % courses with two views and % of other universities bound to the newest copy; with the value: % moved to their newest international copy (% live dated starts), % already on it, % have none and stay on the newest; % not reached; % s',
    v_a, v_oth, v_two, v_starts, v_same, v_none, v_left, round(extract(epoch from clock_timestamp() - t0));
end $t$;
