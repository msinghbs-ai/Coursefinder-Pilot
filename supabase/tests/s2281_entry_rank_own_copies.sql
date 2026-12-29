-- Guards: CF-247 s2281 EntryRank-OwnCopiesOfCourse (COORD-S1 release 460 section 3). Run after its own migration, then rolled back.
-- No university, course, address or phrase is written here: they are picked at run time. The universities take invented rule values and the signed answers are
-- stand-ins this test makes from an invented wording, as in s2255; the container is not called.
--   (A) a course with its bound copy only answers exactly as the definition of s2255 does, field by field (made again below under another name, in this rolled-back transaction);
--   (B) the list of readings holds one line for each readable copy, the bound one among them; every other copy is filed under that very course, at another
--       address, and is the newest there; an address refused or blocked for the course and a derived text file are never among them;
--   (C) a course whose bound copy prints no such rank and whose own stored copy does is proved from that copy; the writer writes one row with the quote cut
--       from it, names own_copy in the row and the receipt, and both feeds answer from the table; no page is bound or rebound;
--   (D) a refusal of the address leaves the copy that prints the rank out; a second rank on another copy, a copy with no signed reading, a closed page and a manual lock hold the course by name; nothing is written;
--   (E) the reverse takes the rank back, and no copy brings it back (RANK_WITHDRAWN_BEFORE).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
-- the definition of s2255, unchanged, under another name for (A)
create function security.s2281_before_proofs_v1(p_courses uuid[], p_year integer)
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, quote_length integer, quote text, printed_rank text, band text, audience text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; pg record; v_ident jsonb; v_loc jsonb; v_reason text; v_keys jsonb; v_bands text[]; v_live text[]; v_back jsonb; v_aud jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_ident := null; v_bands := null; v_live := null; v_back := null; v_aud := null; pg := null;
    v_keys := security.untether_course_entry_rank_keys_v1(r.pid);
    select z.* into pg from security.course_rank_page_v1(r.pid, r.id, v_keys) z;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_keys is null then 'RANK_RULES_NOT_SET'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid) and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when pg.evidence_id is null then 'NO_BOUND_PAGE'
      when pg.storage_path is null or coalesce(pg.content_hash, '') !~ '^[0-9a-f]{64}$' or (pg.valid_to is not null and pg.valid_to <= now()) then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, pg.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(r.pid, pg.source_url) then 'DOMESTIC_VIEW_SELECTED'
      -- a year in the page's own address, as a whole part of it, is the year the page is for
      when exists (select 1 from regexp_split_to_table(split_part(split_part(pg.source_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int is distinct from p_year) then 'ADDRESS_OF_ANOTHER_YEAR'
      when pg.printed is null then 'PAGE_TEXT_NOT_READ'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, pg.evidence_id) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      -- the rank answers international students, so the page must be theirs: the newest fields reading of this copy's own bytes says so, and the page does
      -- not say that the course is closed to them (the university's own not_offered wording, all.audience_patterns); a page that cannot be checked is held
      if (select x.output->'international_view' from pipeline.reader_job_results x where x.evidence_id = pg.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = pg.content_hash
           order by x.recorded_at desc limit 1) is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED';
      else
        v_aud := security.page_audience_outcome_v1(r.pid, pg.evidence_id);
        if v_aud is not null then v_reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); end if;
      end if;
    end if;
    if v_reason is null then
      -- the container's signed reading of exactly this text, course and rule keys, on the confirmed reader build. There is no other reading
      select security.untether_course_entry_rank_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'course_entry_rank' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration' and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = v_build;
      v_reason := case
        when v_loc is null then 'NO_SIGNED_READING'
        when v_loc->>'hold' is not null then v_loc->>'hold'
        when substr(pg.printed, (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'quote' or length(v_loc->>'quote') > (pg.input->>'width')::int
             or coalesce(v_loc->>'rank', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or v_loc->'audience' is distinct from v_keys #> '{aer.course_rank_audience,0}' then 'SIGNED_READING_NOT_ON_COPY'
        when v_loc->'page_years' <> '[]'::jsonb and v_loc->'page_years' is distinct from jsonb_build_array(p_year) then 'PAGE_OF_ANOTHER_YEAR'
        when exists (select 1 from jsonb_array_elements(v_loc->'near_years') y where y is distinct from to_jsonb(p_year)) then 'RANK_OF_ANOTHER_YEAR' end;
    end if;
    if v_reason is null then
      -- the same university's own table at exactly this rank; the band is kept as the table writes it
      select array_agg(distinct b.band) into v_bands from security.course_rank_table_v1(r.id) b where b.band::numeric = (v_loc->>'rank')::numeric;
      if coalesce(cardinality(v_bands), 0) <> 1 then v_reason := 'RANK_NOT_ON_OWN_TABLE';
      else
        select array_agg(distinct q.benchmark_band) into v_live from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status = 'active' and q.benchmark_band is not null and q.audience in ('international', 'all');
        -- a rank taken back stays out, on this copy and on any other: it comes back only by the restore route, which is a decision with its own receipt.
        -- Another rank printed later is another reading and is judged on its own
        select jsonb_agg(q.id order by q.updated_at desc) into v_back from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status <> 'active' and q.provenance->>'contract' = 's2255' and q.benchmark_band = v_bands[1];
        v_reason := case when v_live = v_bands then 'BAND_ALREADY_LIVE' when v_live is not null then 'ANOTHER_BAND_LIVE' when v_back is not null then 'RANK_WITHDRAWN_BEFORE' else 'ROW_VERIFIED' end;
      end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id; job_id := pg.job_id; url := pg.source_url;
    start_at := (v_loc->>'start')::int; quote_length := (v_loc->>'length')::int; quote := v_loc->>'quote'; printed_rank := v_loc->>'rank'; band := case when cardinality(v_bands) = 1 then v_bands[1] end;
    audience := v_loc->>'audience'; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_aud is not null then v_aud when v_reason = 'ANOTHER_BAND_LIVE' then jsonb_build_object('live', to_jsonb(v_live)) when v_reason = 'RANK_WITHDRAWN_BEFORE' then jsonb_build_object('withdrawn_rows', v_back)
                   when v_loc is not null then (v_loc - 'quote') || jsonb_build_object('answer', pg.ref || jsonb_build_object('operation', 'course_entry_rank', 'reader_build', v_build)) end;
    return next;
  end loop;
end $p$;

do $t$
declare
  c_rank constant text := '\m[A-Z]{4}(?::| of at least)\s+([0-9]{2})\M';  -- fixed: the invented wording of s2255's test
  v_t0 timestamptz := clock_timestamp(); v_year int := extract(year from now() at time zone 'Australia/Melbourne')::int + 1; v_unis uuid[]; v_own uuid[]; v_one uuid[]; v_pool uuid[]; v_def text; r jsonb; u record; x record; y record;
  v_build text := security.reader_build_intended_v1() ->> 'build'; v_m text[]; v_k int; v_g text; v_ans jsonb; v_n int; v_same int; v_list int; v_id uuid; v_pid uuid; v_ev uuid; v_row uuid; v_pages text; v_counts text; v_ids uuid[]; v_left jsonb := '{}';
begin
  -- the courses: the newest own copy at another address prints the wording and the bound copy does not (own), or there is no other copy (one)
  with pv as materialized (select distinct m.provider_id from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band ~ '^[0-9]{2}$'),
  cs as materialized (select co.id, co.provider_id, g.evidence_id, e.source_url, (select count(distinct lower(split_part(a.source_url, '#', 1))) from pipeline.evidence_artifacts a where a.entity_id = co.id and a.storage_path is not null
                        and (a.valid_to is null or a.valid_to > now()) and lower(split_part(a.source_url, '#', 1)) <> lower(split_part(e.source_url, '#', 1))) others
                        from pv join catalogue.courses co on co.provider_id = pv.provider_id and co.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = co.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id),
  o as materialized (select cs.id, cs.provider_id, row_number() over (partition by cs.provider_id order by cs.id) n from cs
                      where cs.others > 0 and not exists (select 1 from pipeline.reader_job_results j where j.evidence_id = cs.evidence_id and j.route = 'page_text_v1' and j.status = 'ok' and j.output->>'text' ~ c_rank)
                        and exists (select 1 from pipeline.evidence_artifacts a join pipeline.reader_job_results j on j.evidence_id = a.id and j.route = 'page_text_v1' and j.status = 'ok' and j.output->>'text' ~ c_rank
                                     where a.entity_id = cs.id and a.storage_path is not null and lower(split_part(a.source_url, '#', 1)) <> lower(split_part(cs.source_url, '#', 1)))),
  best as (select o.provider_id from o group by 1 order by count(*) desc limit 2)  -- fixed: two universities are enough
  select (select array_agg(provider_id) from best), (select array_agg(o.id order by o.n) from o where o.n <= 8 and o.provider_id in (select provider_id from best)),
         (select array_agg(z.id) from (select cs.id from cs where cs.others = 0 and cs.provider_id in (select provider_id from best) order by cs.id limit 8) z) into v_unis, v_own, v_one;  -- fixed: a small sample of each
  if v_own is null then raise exception 's2281 setup: no course whose own stored copy prints a rank its bound copy does not'; end if;
  v_pool := v_own || coalesce(v_one, '{}');
  perform security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_patterns', '["invented wording ([0-9]{2})"]'::jsonb, 'rolled-back test s2281: invented wording'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_refuse_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2281: matches nothing'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_audience', '"all"'::jsonb, 'rolled-back test s2281')
     from unnest(v_unis) p;

  -- (B) the copies, and a stand-in answer for each readable one
  select md5(string_agg(g::text, '|' order by g.course_id)) into v_pages from pipeline.coverage_course_pages g where g.course_id = any (v_pool);
  for u in select c.id cid, c.provider_id pid, k.* from catalogue.courses c cross join lateral security.course_rank_copies_v1(c.provider_id, c.id, security.untether_course_entry_rank_keys_v1(c.provider_id)) k where c.id = any (v_pool) loop
    if u.is_bound is distinct from exists (select 1 from pipeline.coverage_course_pages g where g.course_id = u.cid and g.status = 'bound' and g.evidence_id = u.evidence_id) then raise exception 's2281 (B): the bound copy is not named as such: %', u.cid; end if;
    if not u.is_bound and exists (select 1 from pipeline.evidence_artifacts a where a.id = u.evidence_id and (a.entity_id is distinct from u.cid
         or exists (select 1 from pipeline.evidence_artifacts b where b.entity_id = u.cid and b.storage_path is not null and coalesce(b.content_hash, '') ~ '^[0-9a-f]{64}$' and (b.valid_to is null or b.valid_to > now())
                       and lower(split_part(b.source_url, '#', 1)) = lower(split_part(a.source_url, '#', 1)) and b.captured_at > a.captured_at))) then raise exception 's2281 (B): a copy is not this course''s newest at its address: %', u.evidence_id; end if;
    continue when u.printed is null;
    select array_agg(distinct m[1]) into v_m from regexp_matches(u.printed, c_rank, 'g') m;
    if cardinality(v_m) = 1 then
      v_k := regexp_instr(u.printed, c_rank); v_g := regexp_substr(u.printed, c_rank);
      v_ans := jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'rank', 'start', v_k - 1, 'end', v_k - 1 + length(v_g), 'text', v_g)),
                 'result', jsonb_build_object('hold', null, 'rank', v_m[1], 'audience', 'all', 'places', 1, 'page_years', '[]'::jsonb, 'near_years', '[]'::jsonb, 'span', 'rank'));
    else v_ans := jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', case when v_m is null then 'NO_RANK_PRINTED' else 'TWO_RANKS_PRINTED' end)); end if;
    r := public.svc_untether_op_answer_store_v1('course_entry_rank', u.evidence_id, u.ref, v_ans || jsonb_build_object('ok', true, 'op', 'course_entry_rank', 'build', v_build, 'signature', repeat('0', 64),
           'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', u.evidence_id)), 'rolled-back test s2281');
    if not (r ->> 'stored')::boolean and r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2281 setup: a stand-in answer is not stored: %', r; end if;
  end loop;
  v_pid := (select c.provider_id from catalogue.courses c where c.id = v_own[1]);
  select count(*), count(*) filter (where z.intake_id = v_own[1]) into v_list, v_n from security.untether_op_cases_v1('course_entry_rank', v_pid) z;
  if v_n is distinct from (select count(*) from security.course_rank_copies_v1(v_pid, v_own[1], security.untether_course_entry_rank_keys_v1(v_pid)) k where k.printed is not null and security.provider_page_host_v1(v_pid, k.source_url) = 'own')
     and exists (select 1 from security.course_rank_table_v1(v_own[1])) then raise exception 's2281 (B): the list of readings does not hold each copy of the course: %', v_n; end if;

  -- real refusals and real derived files at these and other universities, a sample of each
  for x in select q.k, count(*) n, count(*) filter (where exists (select 1 from security.course_rank_copies_v1(q.provider_id, q.id, null) z where lower(split_part(z.source_url, '#', 1)) = q.ad and not z.is_bound and (q.k = 'refused' or z.evidence_id = q.ev))) taken
             from (select w.* from (select c.provider_id, c.id, a.id ev, lower(split_part(a.source_url, '#', 1)) ad, y1.k, row_number() over (partition by y1.k order by c.id, a.id) rn
                     from pipeline.evidence_artifacts a join catalogue.courses c on c.id = a.entity_id and c.lifecycle_status = 'active'
                     cross join lateral (select 'derived' k where a.evidence_type = 'provider_course_page_text' union all select 'refused' where security.page_refused_v1(c.id, a.source_url)) y1
                    where a.storage_path is not null and a.entity_id = any (array(select r1.course_id from pipeline.page_rejections r1 join pipeline.evidence_artifacts e1 on e1.entity_id = r1.course_id and e1.source_url = r1.url and e1.storage_path is not null limit 60) || v_pool)) w where w.rn <= 20) q group by 1 loop
    if x.taken <> 0 then raise exception 's2281 (B): % of % % copies are taken', x.taken, x.n, x.k; end if;
    v_left := v_left || jsonb_build_object(x.k, x.n);
  end loop;
  if not (v_left ? 'refused' and v_left ? 'derived') then raise exception 's2281 setup: no refused address or no derived file to test with: %', v_left; end if;

  -- (A) with one copy every field is the same; only a proven answer's detail names its basis as well
  if cardinality(v_one) > 0 then
    select count(*), count(*) filter (where to_jsonb(p) - 'detail' = to_jsonb(o) - 'detail' and (p.detail - 'basis') is not distinct from o.detail) into v_n, v_same
      from security.admit_now_course_rank_proofs_v1(v_one, v_year) p join security.s2281_before_proofs_v1(v_one, v_year) o on o.course_id = p.course_id;
    if v_n <> cardinality(v_one) or v_same <> v_n then raise exception 's2281 (A): % of % courses with one copy answer as before: %', v_same, v_n, (select jsonb_agg(jsonb_build_array(p.reason, o.reason)) from
      security.admit_now_course_rank_proofs_v1(v_one, v_year) p join security.s2281_before_proofs_v1(v_one, v_year) o on o.course_id = p.course_id where p.reason is distinct from o.reason); end if;
  end if;
  if exists (select 1 from security.s2281_before_proofs_v1(v_own, v_year) o where o.reason = 'ROW_VERIFIED') then raise exception 's2281 setup: the bound copy alone proves one of these courses'; end if;

  -- (C)
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_counts from (select p.reason, count(*) n from security.admit_now_course_rank_proofs_v1(v_own, v_year) p group by 1) s;
  select array_agg(p.course_id order by p.course_id) into v_ids from security.admit_now_course_rank_proofs_v1(v_own, v_year) p where p.reason = 'ROW_VERIFIED' and p.detail->>'basis' = 'own_copy';
  if coalesce(cardinality(v_ids), 0) < 2 then raise exception 's2281 setup: fewer than two courses proved from their own stored copy: %', v_counts; end if;
  v_id := v_ids[1];
  select * into x from security.admit_now_course_rank_proofs_v1(array[v_id], v_year);
  if exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = x.evidence_id and g.course_id = v_id) or not exists (select 1 from pipeline.evidence_artifacts a where a.id = x.evidence_id and a.entity_id = v_id) then
    raise exception 's2281 (C): the evidence is not the course''s own other copy'; end if;
  r := security.admit_now_course_rank_v1(array[v_id], v_year, 'rolled-back test s2281');
  if r->>'admitted' <> '1' then raise exception 's2281 (C): %', r; end if;
  v_row := (r #>> '{rows,0,row_id}')::uuid;
  select q.*, substr(j.output->>'text', (q.provenance->>'start')::int, (q.provenance->>'length')::int) cut, e.detail->>'basis' receipt_basis into y from catalogue.course_entry_requirements q
    join pipeline.reader_job_results j on j.job_id = (r #>> '{rows,0,reading}')::uuid and j.evidence_id = q.evidence_id join pipeline.admin_control_events e on e.id = (r #>> '{rows,0,receipt_id}')::bigint where q.id = v_row;
  if y.status is distinct from 'active' or y.evidence_id is distinct from x.evidence_id or y.quote is distinct from y.cut or y.provenance->>'basis' is distinct from 'own_copy' or y.receipt_basis is distinct from 'own_copy' then
    raise exception 's2281 (C): the row, its quote or its receipt is not from that copy: %', to_jsonb(y); end if;
  if not exists (select 1 from jsonb_each_text(r #> '{rows,0,answers}') a where a.value = 'band_ladder') then raise exception 's2281 (C): no country answers from the table: %', r #> '{rows,0,answers}'; end if;
  -- (E)
  r := security.course_entry_row_withdraw_v1(array[v_row], 'rolled-back test s2281', 's2281 test', x.evidence_id, null);
  if r->>'withdrawn' is distinct from '1' or (select p.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p) is distinct from 'RANK_WITHDRAWN_BEFORE' then raise exception 's2281 (E): a withdrawn rank comes back: %', r; end if;

  -- (D) on a second course: each hold in its own undone step
  v_id := v_ids[2]; v_pid := (select c.provider_id from catalogue.courses c where c.id = v_id);
  select k.evidence_id, k.ref, k.printed into u from security.course_rank_copies_v1(v_pid, v_id, security.untether_course_entry_rank_keys_v1(v_pid)) k where k.is_bound;
  select m.rk, regexp_instr(u.printed, '\m' || m.rk || '\M') into v_g, v_k from (select z[1] rk from regexp_matches(u.printed, '\m([1-9][0-9])\M', 'g') z) m
   where m.rk is distinct from (select p.printed_rank from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p) limit 1;
  if v_g is null then raise exception 's2281 setup: the bound copy prints no other number of two digits'; end if;
  begin
    -- a number the bound copy prints stands in for another rank
    update pipeline.untether_op_answers a set answer = a.answer || jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'rank', 'start', v_k - 1, 'end', v_k + 1, 'text', v_g)),
           'result', jsonb_build_object('hold', null, 'rank', v_g, 'audience', 'all', 'places', 1, 'page_years', '[]'::jsonb, 'near_years', '[]'::jsonb, 'span', 'rank'))
     where a.operation = 'course_entry_rank' and a.copy_digest = u.ref ->> 'copy' and a.registration = u.ref ->> 'registration' and a.rule_set_version = u.ref ->> 'rules' and a.reader_build = v_build;
    select p.reason into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p;
    raise exception 's2281 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'RANK_DIFFERS_BETWEEN_COPIES' then raise exception 's2281 (D): two ranks on two copies do not hold the course: %', v_g; end if;
  begin
    delete from pipeline.untether_op_answers a where a.operation = 'course_entry_rank' and a.copy_digest = u.ref ->> 'copy' and a.registration = u.ref ->> 'registration';
    select p.reason into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p;
    raise exception 's2281 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'NO_SIGNED_READING' then raise exception 's2281 (D): a copy with no signed reading does not hold the course: %', v_g; end if;
  begin
    insert into pipeline.course_page_blocks (course_id, url, reason) select v_id, split_part(k.source_url, '#', 1), 'rolled-back test s2281' from security.course_rank_copies_v1(v_pid, v_id, security.untether_course_entry_rank_keys_v1(v_pid)) k where not k.is_bound;
    select p.reason into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p;
    if exists (select 1 from security.course_rank_copies_v1(v_pid, v_id, security.untether_course_entry_rank_keys_v1(v_pid)) k where not k.is_bound) then v_g := 'A BLOCKED COPY IS TAKEN'; end if;
    raise exception 's2281 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'NO_RANK_PRINTED' then raise exception 's2281 (D): a refused address still gives its rank: %', v_g; end if;
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_id, 'entry_requirements', coalesce((select m.mode from pipeline.manual_locks m limit 1), 'locked');
    select p.reason into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p;
    raise exception 's2281 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'MANUAL_LOCK' then raise exception 's2281 (D): a manual lock does not hold: %', v_g; end if;
  begin
    perform security.reader_rule_set_v1('provider', v_pid, 'all', 'audience_patterns', '["not_offered=[a-z]"]'::jsonb, 'rolled-back test s2281: every page');
    select p.reason into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p;
    raise exception 's2281 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'AUDIENCE_NOT_OFFERED' then raise exception 's2281 (D): a closed page does not hold: %', v_g; end if;
  if (select p.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) p) is distinct from 'ROW_VERIFIED' then raise exception 's2281 (D): the course is not open again'; end if;
  if v_pages is distinct from (select md5(string_agg(g::text, '|' order by g.course_id)) from pipeline.coverage_course_pages g where g.course_id = any (v_pool)) then raise exception 's2281: a page was bound or rebound'; end if;
  raise exception 'CF-DBTEST-PASSED s2281: % courses whose own copy prints the rank and the bound one does not: %; % with one copy answer as before; list of one university % readings; written, read back, reversed; holds by name; never taken: %; % s',
    cardinality(v_own), v_counts, coalesce(cardinality(v_one), 0), v_list, v_left, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
