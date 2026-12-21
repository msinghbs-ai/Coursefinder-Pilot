-- CF-247 s2142 a fields_v1 submission builds each university's proof snapshot once (COORD-S1 release 122 §7, P0), rolled back. The shape is taken
-- from the live store, none named: the university with the most bound course pages and a switched-on fees or intakes module.
--   (1) a submission of 400 of its pages (fields_v1, its switched-on mapping) answers within 30 seconds (before the fix the proof block alone
--       took about 0.12 s a page: about 50 s for 400; after it, about 0.1 s in all);
--   (2) the proof block the job carries for the university equals security.d74_proof_snapshot_v1 for it (the same snapshot as before);
--   (3) the submission read or reused every page asked (nothing lost by the fence).
-- A missing prerequisite fails the test (s2142-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back; nothing is dispatched.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare p uuid; ev uuid[]; v jsonb; t0 timestamptz; ms int; body jsonb; snap jsonb; yc jsonb; y int;
begin
  select g.provider_id into p from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
   where g.status = 'bound' and g.evidence_id is not null
     and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = g.provider_id and s.module in ('fees', 'intakes') and s.active_version is not null)
   group by g.provider_id having count(distinct g.evidence_id) >= 400 order by count(distinct g.evidence_id) desc limit 1;
  if p is null then raise exception 's2142-setup: no university with 400 bound pages and a switched-on fees or intakes module'; end if;
  select array_agg(z.evidence_id) into ev from (select distinct g.evidence_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
     where g.provider_id = p and c.lifecycle_status = 'active' and g.status = 'bound' and g.evidence_id is not null order by g.evidence_id limit 400) z;
  -- (1)
  t0 := clock_timestamp();
  v := public.svc_ondemand_submit_v1(p, 'fields_v1', ev, null, null, null, 's2142 rolled-back test', 'fields-v1', null);
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000)::int;
  if ms > 30000 then raise exception '(1) a 400-page submission took % ms (the proof snapshot is built per page)', ms; end if;
  -- (3)
  if coalesce((v ->> 'read')::int, 0) + coalesce((v ->> 'reused')::int, 0) + coalesce((v ->> 'already_queued')::int, 0) + coalesce((v ->> 'already_filled_skip')::int, 0)
     <> cardinality(ev) then raise exception '(3) pages lost: %', left(v::text, 400); end if;
  -- (2) the job's proof block is the university's snapshot
  select q.body into body from pipeline.reader_dispatch_queue q where q.job_id = any (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v -> 'jobs', '[]'::jsonb)) x)
   order by q.job_id limit 1;
  if body is null then
    if coalesce((v ->> 'read')::int, 0) > 0 then raise exception 's2142-setup: no dispatch body for a job that reads'; end if;
  else
    y := (body -> 'settings' ->> 'fee_year')::int;
    yc := body -> 'settings' -> 'mappings' -> (p::text) -> 'year_context';
    snap := security.d74_proof_snapshot_v1(p, y, yc);
    if body -> 'settings' -> 'proof' -> (p::text) is distinct from snap then raise exception '(2) the job''s proof block is not the university''s snapshot'; end if;
  end if;
  raise exception 'CF-DBTEST-PASSED s2142 (university %, 400 pages in % ms, read %, reused %)', p, ms, v ->> 'read', v ->> 'reused';
end $t$;
