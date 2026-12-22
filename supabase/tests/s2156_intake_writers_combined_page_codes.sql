-- CF-247 s2156 The intake writers read the signed cricos_codes of a combined page under the page identity check (COORD-S1 release 137, Flinders),
-- rolled back.
--   (1) the nine Flinders courses whose own code is a non-primary element of their newest signed fields read, and whose page check passes, are
--       named by security.intake_read_names_course_v1;
--   (2) negative controls: a shared_page course (045234K) whose code is in cricos_codes, and a course whose code is absent from cricos_codes
--       (004716J), are not named; a [null] array names nothing; a primary-code read still names its course;
--   (3) the governed cycle writer on the nine's signed job, scoped to the nine and the shared_page control, admits the 17 dated 2027 rows of the
--       nine and writes nothing for the control.
-- A missing prerequisite fails the test (s2156-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_codes text[] := array['020926K','038636F','051989E','060015G','103246K','105119A','105121G','106256F','111472M'];
        v_prov uuid; v_nine uuid[]; v_shared uuid; v_absent uuid; v_job uuid; k record; r jsonb; n int; n_ctl int; v_prim record;
begin
  select c.provider_id into v_prov from catalogue.courses c where c.course_code = '020926K' and c.lifecycle_status = 'active' limit 1;
  v_nine := array(select c.id from catalogue.courses c where c.provider_id = v_prov and c.lifecycle_status = 'active' and c.course_code = any (v_codes));
  select c.id into v_shared from catalogue.courses c where c.provider_id = v_prov and c.lifecycle_status = 'active' and c.course_code = '045234K';
  select c.id into v_absent from catalogue.courses c where c.provider_id = v_prov and c.lifecycle_status = 'active' and c.course_code = '004716J';
  if coalesce(cardinality(v_nine), 0) <> 9 or v_shared is null or v_absent is null then raise exception 's2156-setup: the nine or the controls are not active Flinders courses'; end if;
  -- (1) and (2): each course's newest signed fields read of its bound page
  for k in
    select distinct on (g.course_id) g.course_id, c.course_code, g.url, r.job_id, r.output
      from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
      join pipeline.evidence_artifacts e on e.id = g.evidence_id
      join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     where g.course_id = any (v_nine || v_shared || v_absent) and g.status = 'bound'
     order by g.course_id, r.recorded_at desc
  loop
    if k.course_id = any (v_nine) then
      if upper(coalesce(k.output->>'cricos', '')) = upper(k.course_code) then raise exception 's2156-setup: % is now the primary code of its read', k.course_code; end if;
      if not security.intake_read_names_course_v1(k.course_id, k.course_code, k.output, k.url) then
        raise exception '(1) % is not named by its combined page read (page check %)', k.course_code, security.course_page_check_v1(k.course_id, k.url)->>'verdict'; end if;
      v_job := coalesce(v_job, k.job_id);
      if v_job is distinct from k.job_id then raise exception 's2156-setup: the nine are not on one signed job (% and %)', v_job, k.job_id; end if;
      if security.intake_read_names_course_v1(k.course_id, k.course_code, jsonb_build_object('cricos', k.output->>'cricos', 'cricos_codes', jsonb_build_array(null)), k.url) then
        raise exception '(2) a [null] cricos_codes named %', k.course_code; end if;
    elsif k.course_id = v_shared then
      if not (k.output->'cricos_codes') ? '045234K' then raise exception 's2156-setup: 045234K is not in its read''s cricos_codes'; end if;
      if security.intake_read_names_course_v1(k.course_id, k.course_code, k.output, k.url) then raise exception '(2) the shared_page control 045234K was named'; end if;
    else
      if security.intake_read_names_course_v1(k.course_id, k.course_code, k.output, k.url) then raise exception '(2) 004716J, absent from cricos_codes, was named'; end if;
    end if;
  end loop;
  if v_job is null then raise exception 's2156-setup: no signed read for the nine'; end if;
  select g.course_id, c.course_code, g.url, r.output into v_prim
    from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
    join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
   where c.provider_id = v_prov and g.status = 'bound' and upper(r.output->>'cricos') = upper(c.course_code) limit 1;
  if v_prim.course_id is null or not security.intake_read_names_course_v1(v_prim.course_id, v_prim.course_code, v_prim.output, v_prim.url) then
    raise exception '(2) a primary-code read no longer names its course'; end if;
  -- (3)
  if exists (select 1 from catalogue.course_intakes i where i.course_id = any (v_nine) and i.status = 'active' and i.intake_year = 2027 and i.start_date is not null) then
    raise exception 's2156-setup: one of the nine already has a dated 2027 row'; end if;
  select count(*) into n_ctl from catalogue.course_intakes i where i.course_id = v_shared and i.status = 'active';
  r := security.reader_job_admit_intakes_governed_v2(v_job, 's2156-test', v_nine || v_shared);
  select count(*) into n from catalogue.course_intakes i where i.course_id = any (v_nine) and i.status = 'active' and i.intake_year = 2027 and i.start_date is not null;
  if n <> 17 then raise exception '(3) % dated 2027 rows for the nine, expected 17: %', n, left(r::text, 1500); end if;
  if (select count(*) from catalogue.course_intakes i where i.course_id = v_shared and i.status = 'active') <> n_ctl then
    raise exception '(3) the shared_page control 045234K was written'; end if;
  raise exception 'CF-DBTEST-PASSED s2156: nine named, controls refused, 17 rows (job %): %', v_job, left(r::text, 600);
end $t$;
