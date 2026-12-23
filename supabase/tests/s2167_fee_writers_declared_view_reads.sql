-- CF-247 s2167 The fee writers take signed reads of the switched-on fees module's declared view of the course's bound page (COORD-S1 release 147,
-- P0, 23 Dec 2026 22:06), rolled back, on the signed fields_v1 job release 147 names (by id prefix c61881fa) and its three view copies (by id prefix
-- d10e5d64, b18e64c6, 5bdf3cea).
--   (1) setup: the job exists and ran fields_v1; each copy holds an ok, signed read with a fee object and the international view, and is not a
--       bound page; the bound page of the course each names reads no fee in that job;
--   (2) security.field_view_bound_course_v1('fees', …) names exactly the bound course whose own code the read prints, for each copy; refused (null):
--       a read that is not the international view, a read printing another course's code, a read with no fee object, the copy under a job that did
--       not read it, a bound page's own evidence, an unknown module;
--   (3) security.reader_job_admit_fees_governed_v2 on the job for the three courses is governed (no longer "no fee readings") and writes each
--       course's fee: an active row whose evidence is the view copy, amount and year as read, notes naming the bound page and the view copy;
--       declared_view_rows names both evidence ids; the table's identity gate is unchanged: a course whose bound page was bound under a proof
--       the country's tuition policy does not accept is held (identity_gate), never written active;
--   (4) no active fee row of the three courses written in the test carries an amount its evidence read does not print.
-- A missing prerequisite fails the test (s2167-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; evs uuid[]; v_courses uuid[] := '{}'; x record; c1 uuid; n int; r jsonb; v_res text := ''; v_other text; v_bound_ev uuid; v_before uuid[]; n_held int;
begin
  -- (1)
  select rj.id into j from pipeline.reader_jobs rj where left(rj.id::text, 8) = 'c61881fa' and rj.route = 'fields_v1';
  if j is null then raise exception 's2167-setup: the named job was not found'; end if;
  evs := array(select r.evidence_id from pipeline.reader_job_item_results r
                where r.job_id = j and left(r.evidence_id::text, 8) in ('d10e5d64', 'b18e64c6', '5bdf3cea') and r.status = 'ok'
                  and jsonb_typeof(r.output->'fee') = 'object' and r.output->'international_view' = 'true'::jsonb
                  and not exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = r.evidence_id and b.status = 'bound'));
  if coalesce(cardinality(evs), 0) <> 3 then raise exception 's2167-setup: % of the three view copies hold a signed fee read', coalesce(cardinality(evs), 0); end if;

  -- (2)
  for x in select r.job_id, r.evidence_id, r.output from pipeline.reader_job_item_results r where r.job_id = j and r.evidence_id = any (evs) loop
    c1 := security.field_view_bound_course_v1('fees', x.job_id, x.evidence_id, x.output);
    if c1 is null then raise exception '(2) copy % was named for no course', left(x.evidence_id::text, 8); end if;
    if not exists (select 1 from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
                    where c.id = c1 and upper(c.course_code) = upper(x.output->>'cricos') and g.evidence_id is distinct from x.evidence_id) then
      raise exception '(2) copy % was named for a course whose own code it does not print', left(x.evidence_id::text, 8); end if;
    select g.evidence_id into v_bound_ev from pipeline.coverage_course_pages g where g.course_id = c1 and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
    if exists (select 1 from pipeline.reader_job_item_results b where b.job_id = j and b.evidence_id = v_bound_ev and b.status = 'ok'
                and jsonb_typeof(b.output->'fee') = 'object') then
      raise exception 's2167-setup: the bound page of the course copy % names reads a fee in the job', left(x.evidence_id::text, 8); end if;
    v_courses := v_courses || c1;
    -- negatives
    if security.field_view_bound_course_v1('fees', x.job_id, x.evidence_id, x.output || jsonb_build_object('international_view', false)) is not null then
      raise exception '(2) a read that is not the international view was named'; end if;
    select r2.output->>'cricos' into v_other from pipeline.reader_job_item_results r2
     where r2.job_id = j and r2.evidence_id = any (evs) and upper(r2.output->>'cricos') <> upper(x.output->>'cricos') limit 1;
    if security.field_view_bound_course_v1('fees', x.job_id, x.evidence_id, x.output || jsonb_build_object('cricos', v_other)) is not null then
      raise exception '(2) a read printing another course''s code was named'; end if;
    if security.field_view_bound_course_v1('fees', x.job_id, x.evidence_id, x.output - 'fee') is not null then
      raise exception '(2) a read with no fee object was named for the fee writers'; end if;
    if security.field_view_bound_course_v1('fees', gen_random_uuid(), x.evidence_id, x.output) is not null then
      raise exception '(2) a copy was named under a job that did not read it'; end if;
    if security.field_view_bound_course_v1('fees', x.job_id, v_bound_ev, x.output) is not null then
      raise exception '(2) a bound page was named as a view copy'; end if;
    if security.field_view_bound_course_v1('english', x.job_id, x.evidence_id, x.output) is not null then
      raise exception '(2) an unknown module was named'; end if;
  end loop;
  if (select count(distinct c) from unnest(v_courses) c) <> 3 then raise exception '(2) the three copies did not name three courses'; end if;
  v_res := v_res || '(2) 3 of 3 view copies named for their own course, 6 refusals each; ';
  -- setup (rolled back): a live row of the read year already holding the value would make the writer answer "unchanged" and prove nothing, so
  -- those rows are set aside inside this transaction
  update catalogue.course_fees f set status = 'superseded'
   where f.course_id = any (v_courses) and f.status = 'active' and f.fee_type = 'provider_current_tuition'
     and f.fee_year in (select (r2.output->'fee'->>'year')::int from pipeline.reader_job_item_results r2 where r2.job_id = j and r2.evidence_id = any (evs));
  get diagnostics n = row_count;
  v_res := v_res || format('(3) setup: %s live rows of the read year set aside (rolled back); ', n);
  v_before := array(select f.id from catalogue.course_fees f where f.course_id = any (v_courses) and f.status = 'active');

  -- (3) the governed route on the job, for the three courses
  r := security.reader_job_admit_fees_governed_v2(j, 's2167-test', v_courses);
  if (r->>'governed') is distinct from 'true' then raise exception '(3) not governed: %', left(r::text, 600); end if;
  if coalesce(jsonb_array_length(r->'admit'->'declared_view_rows'), 0) <> 3 then
    raise exception '(3) declared_view_rows does not name the three view copies: %', left((r->'admit')::text, 900); end if;
  select count(*) into n from jsonb_array_elements(r->'admit'->'declared_view_rows') d
   where (d->>'view_evidence_id')::uuid = any (evs) and (d->>'bound_evidence_id')::uuid is distinct from (d->>'view_evidence_id')::uuid
     and exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = (d->>'bound_evidence_id')::uuid and g.status = 'bound'
                  and g.course_id = (d->>'course_id')::uuid);
  if n <> 3 then raise exception '(3) % of the declared_view_rows name the view copy and the course''s bound page', n; end if;
  select count(*) into n from catalogue.course_fees f
    join pipeline.reader_job_item_results r2 on r2.job_id = j and r2.evidence_id = f.evidence_id
   where f.course_id = any (v_courses) and f.status = 'active' and f.evidence_id = any (evs)
     and f.fee_year = (r2.output->'fee'->>'year')::int and f.notes like 'declared fees view of the bound page %'
     and strpos(f.notes, f.evidence_id::text) > 0;
  -- the table's identity gate (unchanged) still quarantines a row whose course's bound page was bound under a proof the country's tuition policy
  -- does not accept: such a course is held (identity_gate), never written active, and counts as taken by the writer
  select count(*) into n_held from jsonb_array_elements(r->'admit'->'rows') w
   where w->>'outcome' = 'held' and w->>'reason' = 'identity_gate' and (w->>'course_id')::uuid = any (v_courses)
     and exists (select 1 from pipeline.coverage_course_pages p join catalogue.courses c on c.id = p.course_id
                  where p.course_id = (w->>'course_id')::uuid and p.status = 'bound' and p.identity_basis is not null
                    and not security.coverage_identity_allowed(c.provider_id, p.identity_basis, 'tuition'))
     and not exists (select 1 from catalogue.course_fees f where f.course_id = (w->>'course_id')::uuid and f.status = 'active' and f.evidence_id = any (evs));
  if n < 1 or n + n_held <> 3 then raise exception '(3) % of 3 courses hold an active fee from their view copy, % held by the identity gate; claimed %, held %, admit %',
                                n, n_held, r->>'claimed', r->>'held', left((r->'admit'->'counts')::text, 300) || ' ' || left((r->'admit'->'rows')::text, 600); end if;
  v_res := v_res || format('(3) governed: claimed %s held %s; counts %s; %s active fees from view copies, %s held by the identity gate; ',
                           r->>'claimed', r->>'held', r->'admit'->'counts', n, n_held);

  -- (4) no written amount off the read
  select count(*) into n from catalogue.course_fees f
   where f.course_id = any (v_courses) and f.status = 'active' and not f.id = any (v_before)
     and not exists (select 1 from pipeline.reader_job_item_results r2 where r2.job_id = j and r2.evidence_id = f.evidence_id
                      and (r2.output->'fee'->>'amount')::numeric = f.amount);
  if n > 0 then raise exception '(4) % written fee rows carry an amount their evidence read does not print', n; end if;
  raise exception 'CF-DBTEST-PASSED s2167: %', v_res;
end $t$;
