-- CF-247 s2159 a fields_v1 submission that reads afresh carries the university's proof snapshot in its job body (S3-Build QA HOLD on #2480,
-- 22 Dec 2026 04:20:52, second item; COORD-S1 release 122 §7), rolled back. Test only: no migration. The shape is s2142's, taken from the live
-- store, none named: the university with the most bound course pages and a switched-on fees or intakes module, 400 of its pages.
--   fresh:      the same 400 pages submitted with the university's switched-on mapping plus one note key (a new input hash, so nothing can be
--               reused): within 30 seconds; at least one page read; every page read or accounted for; a dispatch body exists for a reading job;
--               its proof block for the university is not null and equals security.d74_proof_snapshot_v1 for it.
--   all_reused: the control s2142 already runs (no mapping): the counts add up; when nothing is read there is no body to compare, which the
--               fresh case above no longer allows.
-- Each case is undone before the next. A missing prerequisite fails the test (s2159-setup). Ends with CF-DBTEST-PASSED. Everything is rolled
-- back; nothing is dispatched.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare p uuid; ev uuid[]; v jsonb; t0 timestamptz; ms int; body jsonb; snap jsonb; yc jsonb; y int; m jsonb; k text; n int;
        fr_read int; fr_ms int; ctl_read int; ctl_reused int;
begin
  select g.provider_id into p from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
   where g.status = 'bound' and g.evidence_id is not null
     and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = g.provider_id and s.module in ('fees', 'intakes') and s.active_version is not null)
   group by g.provider_id having count(distinct g.evidence_id) >= 400 order by count(distinct g.evidence_id) desc limit 1;
  if p is null then raise exception 's2159-setup: no university with 400 bound pages and a switched-on fees or intakes module'; end if;
  select array_agg(z.evidence_id) into ev from (select distinct g.evidence_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
     where g.provider_id = p and c.lifecycle_status = 'active' and g.status = 'bound' and g.evidence_id is not null order by g.evidence_id limit 400) z;
  -- the switched-on mapping the university's fees (else intakes) module reads
  select v2.mapping into m from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v2 on v2.provider_id = s.provider_id and v2.version = s.active_version
   where s.provider_id = p and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1;
  if jsonb_typeof(m) is distinct from 'object' then raise exception 's2159-setup: the switched-on mapping is not an object'; end if;

  for k in select unnest(array['fresh', 'all_reused']) loop
    begin
      t0 := clock_timestamp();
      v := public.svc_ondemand_submit_v1(p, 'fields_v1', ev, null,
                                         case when k = 'fresh' then m || jsonb_build_object('s2159_note', 's2159 fresh read ' || clock_timestamp()::text) end,
                                         null, 's2159 rolled-back test', 'fields-v1', null);
      ms := round(extract(epoch from clock_timestamp() - t0) * 1000)::int;
      if ms > 30000 then raise exception '(%) a 400-page submission took % ms', k, ms; end if;
      if coalesce((v ->> 'read')::int, 0) + coalesce((v ->> 'reused')::int, 0) + coalesce((v ->> 'already_queued')::int, 0) + coalesce((v ->> 'already_filled_skip')::int, 0)
         <> cardinality(ev) then raise exception '(%) pages lost: %', k, left(v::text, 400); end if;
      select q.body into body from pipeline.reader_dispatch_queue q
       where q.job_id = any (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v -> 'jobs', '[]'::jsonb)) x)
       order by q.job_id limit 1;
      if k = 'fresh' then
        if coalesce((v ->> 'read')::int, 0) = 0 then raise exception '(fresh) nothing was read under a new input hash: %', left(v::text, 400); end if;
        if coalesce((v ->> 'reused')::int, 0) <> 0 then raise exception '(fresh) % pages were reused under a new input hash', v ->> 'reused'; end if;
        if body is null then raise exception '(fresh) no dispatch body for a job that reads: %', left(v::text, 400); end if;
        y := (body -> 'settings' ->> 'fee_year')::int;
        yc := body -> 'settings' -> 'mappings' -> (p::text) -> 'year_context';
        snap := security.d74_proof_snapshot_v1(p, y, yc);
        if snap is null then raise exception '(fresh) the university has no proof snapshot to compare'; end if;
        if body -> 'settings' -> 'proof' -> (p::text) is null then raise exception '(fresh) the job body carries no proof block for the university'; end if;
        if body -> 'settings' -> 'proof' -> (p::text) is distinct from snap then raise exception '(fresh) the job''s proof block is not the university''s snapshot'; end if;
        fr_read := (v ->> 'read')::int; fr_ms := ms;
      else
        ctl_read := coalesce((v ->> 'read')::int, 0); ctl_reused := coalesce((v ->> 'reused')::int, 0);
        if ctl_read > 0 and body is null then raise exception '(all_reused) no dispatch body for a job that reads'; end if;
      end if;
      n := coalesce(n, 0) + 1;
      raise exception 's2159-undo';
    exception when raise_exception then if sqlerrm <> 's2159-undo' then raise; end if;
    end;
  end loop;
  if n is distinct from 2 then raise exception 's2159: % of 2 cases ran', n; end if;

  raise exception 'CF-DBTEST-PASSED s2159 (university %, fresh: read % in % ms, proof block equal; control: read %, reused %)', p, fr_read, fr_ms, ctl_read, ctl_reused;
end $t$;
