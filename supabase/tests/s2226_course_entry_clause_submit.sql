-- CF-247 s2226 AdmitNow-Field-AcademicEntry run 1: the course entry clause writer (COORD-S1 release 354 §1, 356 §1, 358 §1), rolled back.
-- No university, course, address, code or clause is written here: the courses and copies used are live ones, taken by query (an active course with
-- a bound own-host copy, a complete page text reading and a fields reading with the international view on the same bytes, no live entry row, no
-- course entry lock, no write-fence claim); the clauses are spans of those readings. Every change is rolled back.
--   (A) refused: a reason of a few characters, a start below 1;
--   (B) preview: says write, writes nothing;
--   (C) a clause that does not re-slice from the copy: CLAUSE_NOT_ON_COPY, nothing written;
--   (D) written: one active prior_qualification row, audience international, no country, every score empty, description and quote the clause,
--       evidence and address the copy, provenance basis bound_copy with the reading, start and length; one receipt (area entry) with the row after;
--   (E) the same clause again: already, nothing written;
--   (F) another clause for the same course (a live row exists): one Layer 4 item course_entry_clause (OTHER_LIVE_ENTRY_ROWS), no row; again: the same item;
--   (G) a clause longer than the quote column's check: written, description the whole clause, quote its opening span within the width, cut at a space
--       (release 361 §1), provenance the clause's start and length;
--   (H) a copy of the same university that does not prove the course (another course's bound copy): Layer 4 GOLD2_NOT_PROVEN_ON_COPY, no row;
--   (I) a course under a course entry lock (when one exists): LOCKED;
--   (J) nothing deleted in the table; the function is closed to anon and authenticated.
--   (K) run 2: all.section_plain_headings is registered (h2 to h6, bold) and no university has a value for it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare a record; b record; k record; v_res jsonb; v_err text; v_n0 bigint; v_n1 bigint; v_width int; v_row catalogue.course_entry_requirements; v_ev jsonb;
        v_clause text; v_long text; v_l4 text; v_lock uuid;
begin
  select (regexp_match(pg_get_constraintdef(x.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int into v_width
    from pg_constraint x where x.conrelid = 'catalogue.course_entry_requirements'::regclass and x.conname = 'course_entry_requirements_quote_check';
  -- two eligible courses of one university, each with its bound copy and its readings on the copy's own bytes
  with el as (
    select co.id course_id, co.provider_id, ea.id ev, ea.source_url, t.job_id, t.output->>'text' tx
      from catalogue.courses co
      join pipeline.coverage_course_pages g on g.course_id = co.id and g.status = 'bound'
      join pipeline.evidence_artifacts ea on ea.id = g.evidence_id
      join lateral (select r.job_id, r.output from pipeline.reader_job_results r where r.evidence_id = ea.id and r.route = 'page_text_v1' and r.status = 'ok'
                      and r.evidence_sha256 = ea.content_hash and length(r.output->>'text') > 4000 order by r.recorded_at desc limit 1) t on true  -- fixed: room for the spans
     where co.lifecycle_status = 'active' and ea.storage_path is not null and ea.content_hash ~ '^[0-9a-f]{64}$' and (ea.valid_to is null or ea.valid_to > now())
       and security.provider_page_host_v1(co.provider_id, ea.source_url) = 'own' and security.page_text_complete_v1(ea.id, ea.content_hash)
       and exists (select 1 from pipeline.reader_job_results f where f.evidence_id = ea.id and f.route = 'fields_v1' and f.status = 'ok' and f.evidence_sha256 = ea.content_hash
                    and jsonb_path_exists(f.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)')
                    and jsonb_path_exists(f.output, '$.delivery[*] ? (@ != "online")'))
       and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = co.id and q.status = 'active')
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       and not exists (select 1 from pipeline.work_resource_claims c where c.resource_key = security.mdg_fence_key_v2('course', co.id, 'aer') and c.state = 'active')
       and not exists (select 1 from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = co.id and x.field_code = 'course_entry_clause' and x.status = 'pending')
       and (select count(*) from pipeline.coverage_course_pages g2 where g2.course_id = co.id and g2.status = 'bound') = 1
     limit 200)  -- fixed: a sample to choose from
  select e1.course_id a_course, e1.ev a_ev, e1.tx a_tx, e2.course_id b_course, e2.ev b_ev, e2.tx b_tx into k
    from el e1 join el e2 on e2.provider_id = e1.provider_id and e2.course_id <> e1.course_id and e2.ev <> e1.ev
   order by e1.course_id, e2.course_id limit 1;
  if k.a_course is null then raise exception 's2226 test: no two eligible courses of one university found'; end if;
  select count(*) into v_n0 from catalogue.course_entry_requirements;

  -- (A) refused
  begin perform security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 1, 10, 'x', 'short', false); v_err := null;
  exception when sqlstate '22023' then v_err := sqlerrm; end;
  if v_err is null or v_err not like 'INVALID_INPUT:%' then raise exception 's2226 (A): a short reason was not refused (%)', v_err; end if;
  begin perform security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 0, 10, 'x', 'rolled-back test s2226', false); v_err := null;
  exception when sqlstate '22023' then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2226 (A): a start below 1 was not refused'; end if;

  v_clause := substr(k.a_tx, 2000, 120);  -- fixed: a span inside the reading
  -- (B) preview
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 2000, 120, v_clause, 'rolled-back test s2226', true);
  if v_res->>'outcome' <> 'write' or (v_res->>'preview')::boolean is not true or v_res->>'basis' <> 'bound_copy' then raise exception 's2226 (B): preview %', v_res; end if;
  select count(*) into v_n1 from catalogue.course_entry_requirements;
  if v_n1 <> v_n0 then raise exception 's2226 (B): preview wrote a row'; end if;
  -- (C) not on the copy
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 2000, 121, v_clause || '#', 'rolled-back test s2226', false);
  if v_res->>'held' <> 'CLAUSE_NOT_ON_COPY' then raise exception 's2226 (C): %', v_res; end if;
  -- (D) written
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 2000, 120, v_clause, 'rolled-back test s2226', false);
  if v_res->>'outcome' <> 'written' then raise exception 's2226 (D): %', v_res; end if;
  select * into v_row from catalogue.course_entry_requirements where id = (v_res->>'row_id')::uuid;
  if v_row.status <> 'active' or v_row.kind <> 'prior_qualification' or v_row.audience <> 'international' or v_row.country_id is not null
     or v_row.min_entry_score is not null or v_row.min_value is not null or v_row.min_grade is not null or v_row.benchmark_band is not null
     or v_row.description <> v_clause or v_row.quote <> v_clause or v_row.evidence_id <> k.a_ev
     or v_row.provenance->>'basis' <> 'bound_copy' or (v_row.provenance->>'start')::int <> 2000 or (v_row.provenance->>'length')::int <> 120 or v_row.provenance->>'reading' is null then
    raise exception 's2226 (D): the row is not as written: %', to_jsonb(v_row); end if;
  select detail into v_ev from pipeline.admin_control_events where id = (v_res->>'receipt_id')::bigint and area = 'entry' and action = 'course_entry_clause_submit';
  if v_ev is null or v_ev->'after'->>'id' <> v_row.id::text then raise exception 's2226 (D): the receipt does not hold the row after'; end if;
  -- (E) already
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 2000, 120, v_clause, 'rolled-back test s2226', false);
  if v_res->>'outcome' <> 'already' then raise exception 's2226 (E): %', v_res; end if;
  -- (F) another clause, a live row exists: Layer 4, once
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 3000, 80, substr(k.a_tx, 3000, 80), 'rolled-back test s2226', false);
  if v_res->>'outcome' <> 'layer4' or v_res->>'why' <> 'OTHER_LIVE_ENTRY_ROWS' or v_res->>'review_item_id' is null then raise exception 's2226 (F): %', v_res; end if;
  v_l4 := v_res->>'review_item_id';
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.a_ev, 3000, 80, substr(k.a_tx, 3000, 80), 'rolled-back test s2226', false);
  if v_res->>'review_item_id' is distinct from v_l4 then raise exception 's2226 (F): a second Layer 4 item was opened'; end if;
  if (select count(*) from catalogue.course_entry_requirements q where q.course_id = k.a_course and q.status = 'active') <> 1 then raise exception 's2226 (F): a row was written'; end if;
  -- (G) a clause longer than the quote width
  v_long := substr(k.b_tx, 1000, v_width + 150);  -- fixed: longer than the width
  v_res := security.course_entry_clause_submit_v1(k.b_course, k.b_ev, 1000, v_width + 150, v_long, 'rolled-back test s2226', false);
  if v_res->>'outcome' <> 'written' then raise exception 's2226 (G): %', v_res; end if;
  select * into v_row from catalogue.course_entry_requirements where id = (v_res->>'row_id')::uuid;
  if v_row.description <> v_long or length(v_row.quote) > v_width or length(v_row.quote) < 1 or position(v_row.quote in v_long) <> 1 then
    raise exception 's2226 (G): quote % chars, description % chars', length(v_row.quote), length(v_row.description); end if;
  -- (G) release 361 §1: the quote is cut at a space (the next character of the clause is a space), and the row keeps the clause's start and length
  if left(v_long, v_width + 1) ~ '[[:space:]]' and substr(v_long, length(v_row.quote) + 1, 1) !~ '[[:space:]]' then
    raise exception 's2226 (G): the quote is not cut at a space (% chars)', length(v_row.quote); end if;
  if (v_row.provenance->>'start')::int <> 1000 or (v_row.provenance->>'length')::int <> v_width + 150 then
    raise exception 's2226 (G): the provenance does not keep the clause''s start and length: %', v_row.provenance; end if;
  -- (H) course b's copy, offered for course a: no bound copy or address of a, so only a code printed on it could prove a (preview)
  v_res := security.course_entry_clause_submit_v1(k.a_course, k.b_ev, 1000, 60, substr(k.b_tx, 1000, 60), 'rolled-back test s2226', true);
  if v_res->>'outcome' <> 'layer4' or v_res->>'why' not in ('GOLD2_NOT_PROVEN_ON_COPY', 'OTHER_LIVE_ENTRY_ROWS') then raise exception 's2226 (H): %', v_res; end if;
  if v_res->>'basis' is not null and v_res->>'basis' not in ('printed_code', 'printed_own_code') then raise exception 's2226 (H): basis % from another course''s copy', v_res->>'basis'; end if;
  -- (I) a locked course
  select l.entity_id into v_lock from pipeline.manual_locks l join catalogue.courses co on co.id = l.entity_id and co.lifecycle_status = 'active'
   where l.entity = 'course' and l.field in ('entry_requirements', 'all') order by l.entity_id limit 1;
  if v_lock is not null then
    v_res := security.course_entry_clause_submit_v1(v_lock, k.a_ev, 2000, 120, v_clause, 'rolled-back test s2226', false);
    if v_res->>'held' <> 'LOCKED' then raise exception 's2226 (I): %', v_res; end if;
  end if;
  -- (J) nothing deleted; closed to anon and authenticated
  select count(*) into v_n1 from catalogue.course_entry_requirements;
  if v_n1 <> v_n0 + 2 then raise exception 's2226 (J): % rows before, % after (two written)', v_n0, v_n1; end if;
  if has_function_privilege('anon', 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'execute')
     or has_function_privilege('authenticated', 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'execute') then
    raise exception 's2226 (J): the writer is open'; end if;
  -- (K) run 2: the plain heading key is registered with its allowed kinds, and no university has a value for it
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'section_plain_headings' and value_kind = 'enum_list'
                    and allowed = '["h2", "h3", "h4", "h5", "h6", "bold"]'::jsonb and min_items = 0) then raise exception 's2226 (K): key not registered'; end if;
  if exists (select 1 from pipeline.reader_rules where field = 'all' and rule_key = 'section_plain_headings') then raise exception 's2226 (K): a value is set'; end if;
  raise exception 'CF-DBTEST-PASSED s2226 course entry clause writer: A to K (width %)', v_width;
end $t$;
