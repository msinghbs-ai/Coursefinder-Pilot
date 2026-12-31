-- Guards: CF-247 s2279 Binding-RefusalDisprovedByOwnCode (COORD-S1 release 456 section 2). Run after its migration in one transaction, then rolled back. Cases are taken from live rows by query; no name or code is written here.
--   (A) a refused page whose newest copy proves the course by its own register code can be bound again, stays read, and its refusal stays on file with the proof;
--   (B) the same refusal found again stands again, with the earlier one beside it; (C) never lifted: a person's refusal, a blocked page, a refusal for the page's year, a copy older than the
--   refusal, a copy that proves another course; (D) the count of live refusals that would give way. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare p record; q record; k record; g record; r jsonb; v_all int := 0; v_free int := 0; v_done int := 0; v_ids uuid[] := '{}'; v_urls text[] := '{}'; v_res text; v_uni int := 0; v_other uuid; v_hold text := '';
begin
  -- (D) and the cases
  for p in select x.provider_id from pipeline.page_rejections x where x.source = 'binding_check' group by 1 order by count(*) desc loop
    for q in select * from security.page_refusals_disproved_v1(p.provider_id) loop
      v_all := v_all + 1; v_ids := v_ids || q.course_id; v_urls := v_urls || q.url;
      if q.already then raise exception 's2279: a live refusal is marked before the change'; end if;
      if not exists (select 1 from pipeline.coverage_course_pages z where z.course_id = q.course_id and z.status = 'bound') then v_free := v_free + 1; end if;
    end loop;
    v_uni := v_uni + 1;
    exit when extract(epoch from clock_timestamp() - now()) > 60;
  end loop;
  if v_all < 3 then raise exception 's2279: only % cases found', v_all; end if;
  -- (A) every case found is bound again as a lane does it
  for i in 1 .. v_all loop
    if not security.page_refused_v1(v_ids[i], v_urls[i]) then raise exception 's2279 (A): case % is not refused before', i; end if;
    v_res := security.course_page_rebind_v2(v_ids[i], v_urls[i], 'cricos_code', 's2279 rolled-back proof');
    select z.* into g from pipeline.coverage_course_pages z where z.course_id = v_ids[i];
    if v_res in ('locked', 'blocked') or v_res like 'kept:%' or security.course_held_v1(v_ids[i]) then v_hold := v_hold || ' ' || split_part(v_res, ':', 1); continue; end if;
    if g.status is distinct from 'bound' or g.url is distinct from v_urls[i] or g.read_status is distinct from 'read' or g.identity_basis !~ '_code$' then
      -- the page's year or audience still speaks against it: the check's own other rules keep it out
      select x.signals into r from pipeline.page_rejections x where x.course_id = v_ids[i] and x.url = v_urls[i];
      if g.status = 'mismatch' and not security.page_refusal_identity_rule_v1(r->>'rule') then v_hold := v_hold || ' ' || (r->>'rule'); continue; end if;
      raise exception 's2279 (A): case % answered "%", page now % % % %', i, left(v_res, 200), g.status, g.read_status, g.identity_basis, r->>'rule';
    end if;
    select x.* into k from pipeline.page_rejections x where x.course_id = v_ids[i] and x.url = v_urls[i];
    if k.source is distinct from 'binding_check' or k.signals->'disproved'->>'evidence_id' is null or k.signals->>'rule' is null or security.page_refused_v1(v_ids[i], v_urls[i]) then
      raise exception 's2279 (A): the refusal of case % is not on file with its proof', i; end if;
    v_done := v_done + 1;
  end loop;
  if v_done < 2 then raise exception 's2279 (A): only % of % cases were bound again (%)', v_done, v_all, v_hold; end if;
  -- (B) and (C) on one case that was bound again
  select x.course_id c, x.url u, x.signals s, x.rejected_at at, x.provider_id pid into k from pipeline.page_rejections x where x.source = 'binding_check' and x.signals ? 'disproved' order by x.course_id limit 1;
  perform security.binding_refusal_route_v1(k.c, k.u, '{"rule":"name","reason":"s2279 found again"}', 's2279 test', null);
  if not security.page_refused_v1(k.c, k.u) or not exists (select 1 from pipeline.page_rejections x where x.course_id = k.c and x.url = k.u and x.reason = 's2279 found again'
       and x.signals->'earlier'->'disproved' is not null and not x.signals ? 'disproved') then raise exception 's2279 (B): the refusal found again does not stand'; end if;
  if security.page_refusal_disprove_v1(k.c, k.u) then raise exception 's2279 (C): a copy older than the refusal lifted it'; end if;
  perform security.binding_refusal_route_v1(k.c, k.u, '{"rule":"name","reason":"s2279 a second time"}', 's2279 test', null);
  if not exists (select 1 from pipeline.page_rejections x where x.course_id = k.c and x.url = k.u and x.reason = 's2279 found again') then raise exception 's2279 (B): a standing refusal was overwritten'; end if;
  update pipeline.page_rejections x set signals = k.s - 'disproved', rejected_at = k.at where x.course_id = k.c and x.url = k.u;
  if security.page_refusal_disproof_v1(k.c, k.u) is null then raise exception 's2279 (C): the case does not come back to its start'; end if;
  update pipeline.page_rejections x set signals = jsonb_set(x.signals, '{rule}', '"old_year"') where x.course_id = k.c and x.url = k.u;
  if security.page_refusal_disprove_v1(k.c, k.u) then raise exception 's2279 (C): a refusal for the page''s year was lifted'; end if;
  update pipeline.page_rejections x set signals = k.s - 'disproved', source = 'layer4_refuse' where x.course_id = k.c and x.url = k.u;
  if security.page_refusal_disprove_v1(k.c, k.u) or not security.page_refused_v1(k.c, k.u) then raise exception 's2279 (C): a person''s refusal was lifted'; end if;
  -- even marked, another source stands
  update pipeline.page_rejections x set signals = k.s where x.course_id = k.c and x.url = k.u;
  if not security.page_refused_v1(k.c, k.u) then raise exception 's2279 (C): a marked refusal of another source gave way'; end if;
  select c.id into v_other from catalogue.courses c where c.provider_id = k.pid and c.lifecycle_status = 'active' and c.id <> k.c
     and not exists (select 1 from pipeline.page_rejections x where x.course_id = c.id and x.url = k.u) order by c.id limit 1;
  insert into pipeline.page_rejections(course_id, url, provider_id, source, reason, signals, rejected_at) values (v_other, k.u, k.pid, 'binding_check', 's2279 another course', '{"rule":"name"}', k.at);
  if security.page_refusal_disprove_v1(v_other, k.u) or not security.page_refused_v1(v_other, k.u) then raise exception 's2279 (C): a copy that proves another course lifted a refusal'; end if;
  raise exception 'CF-DBTEST-PASSED s2279: % live refusals at % universities would give way (% courses have no bound page); % bound again and read, kept out by another rule:%', v_all, v_uni, v_free, v_done, coalesce(nullif(v_hold, ''), ' none');
end $t$;
