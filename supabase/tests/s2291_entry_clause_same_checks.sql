-- Guards: CF-247 s2291 EntryClause-SameChecksAsRank (COORD-S1 release 467 section 4 (a)). Run after its own migration, then rolled back.
-- No university, course, address or phrase is written here: they are picked at run time. The rule rows are the universities' own newest values, saved or
-- drafted, set for this rolled-back test only. The container is not called: the signed answers are stand-ins made by the retired
-- security.entry_clause_locate_v1, which the container's operation follows line for line.
--   (A) a course with its bound copy only, open to international students and not a domestic view, answers as the definition before does, field by field, the new list of copies and the named text job aside;
--   (B) a course whose own page closes it, or whose bound address is the domestic view, is refused by name although the definition before proves it or could;
--       the writer refuses it by itself too, called directly with the clause of that very page;
--   (C) a course whose bound page has no such heading is proved from its own other copy; one is written by the governed route, read back and taken back;
--   (D) another clause on another proven copy, a manual lock and a refusal of the address hold by name; nothing is written; no page is bound or rebound.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
-- the definition before, unchanged, under another name for (A) and (B)
create function security.s2291_before_proofs_v1(p_courses uuid[])
 RETURNS TABLE(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, clause_length integer, clause text, reason text, detail jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare r record; v_ident jsonb; v_job uuid; v_out jsonb; v_loc jsonb; v_reason text;
        v_fee jsonb;  -- CF-247 s2237
        v_keys jsonb; v_ref jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';  -- CF-247 s2256
        v_aud constant text := 'international';  -- CF-247 s2254: the audience security.course_entry_clause_submit_v1 writes
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status, g.evidence_id ev, e.source_url, e.content_hash, e.storage_path
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x
      left join catalogue.courses c on c.id = x.id
      left join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = x.id and gg.status = 'bound'
                          order by gg.bound_at desc nulls last limit 1) g on true
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_job := null; v_out := null; v_ident := null;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when exists (select 1 from catalogue.course_entry_requirements q where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud) and q.provenance->>'contract' is distinct from 's2255') then 'ENTRY_ALREADY_LIVE'  -- CF-247 s2254
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.id and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.id and i.field_code = 'course_entry_clause' and i.status = 'pending') then 'LAYER4_PENDING'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' then 'RETAINED_HASH_MISMATCH'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, r.ev) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      select t.job_id, t.output into v_job, v_out from pipeline.reader_job_results t
       where t.evidence_id = r.ev and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from r.content_hash
       order by t.recorded_at desc, t.job_id limit 1;
      if v_job is null or coalesce(v_out->>'text', '') = '' or not coalesce(security.page_text_complete_v1(r.ev, r.content_hash), false) then
        v_reason := 'PAGE_TEXT_NOT_READ';
      end if;
    end if;
    if v_reason is null then
      -- CF-247 s2237 (release 409 §1, EntryClause-OwnFeeLineKey): the entry writer's own fee-line patterns (rule key aer.clause_fee_line_patterns),
      -- used only to refuse a clause that holds a fee line. The fee reader's fees.currency_patterns is no longer read here, so a broad value for
      -- this key never touches a fee reading. No value: FEE_LINE_RULE_NOT_SET, a gap as before.
      v_fee := security.reader_rule_v1(r.pid, 'aer', 'clause_fee_line_patterns', null);
      if jsonb_typeof(v_fee) is distinct from 'array' or not exists (select 1 from jsonb_array_elements_text(v_fee) x where btrim(x) <> '') then
        v_reason := 'FEE_LINE_RULE_NOT_SET';
      end if;
    end if;
    if v_reason is null then
      -- CF-247 s2256 (release 447 §1): the container's signed reading of exactly this text, course and rule rows, on the confirmed reader build; the
      -- database reads no page and has no other reading. Its clause must stand at its place in the stored text
      v_keys := security.untether_entry_clause_keys_v1(r.pid);
      v_ref := security.untether_entry_clause_ref_v1(v_keys, v_out->>'text', security.untether_entry_clause_input_v1(r.rid, v_out));
      select security.untether_entry_clause_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'entry_clause' and a.copy_digest = v_ref->>'copy' and a.registration = v_ref->>'registration' and a.rule_set_version = v_ref->>'rules' and a.reader_build = v_build;
      v_reason := case
        when jsonb_typeof(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)) is distinct from 'array' then 'NO_ENTRY_SECTION_RULE'
        when v_keys is null then 'FOOTNOTE_RULE_NOT_SET'
        when v_loc is null then 'NO_SIGNED_READING'
        when v_loc->>'reason' is distinct from 'CLAUSE_FOUND' then v_loc->>'reason'
        when substr(v_out->>'text', (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'clause' then 'SIGNED_READING_NOT_ON_COPY'
        else 'ROW_VERIFIED' end;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; job_id := v_job; url := r.source_url;
    start_at := (v_loc->>'start')::int; clause_length := (v_loc->>'length')::int; clause := v_loc->>'clause'; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_loc is not null then v_loc - 'clause' end;
    return next;
  end loop;
end $function$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_unis uuid[]; r jsonb; u record; x record; k record; v_build text := security.reader_build_intended_v1() ->> 'build'; v_loc jsonb; v_out jsonb; v_pool uuid[]; v_one uuid[]; v_own uuid[]; v_shut uuid[]; v_dom uuid[];
  v_n int; v_same int; v_id uuid; v_pid uuid; v_row uuid; v_g text; v_pages text; v_counts text; v_opened text; v_closed int := 0; v_direct int := 0; v_answers int := 0;
begin
  -- the universities whose three keys have a value, saved or drafted
  with v as (select distinct on (z.provider_id, z.rule_key) z.provider_id, z.rule_key, z.value from (
         select d.provider_id, d.rule_key, d.value, d.created_at from pipeline.reader_rule_drafts d where d.field = 'aer' and d.state = 'draft' and d.provider_id is not null
         union all select a.provider_id, a.rule_key, a.value, a.created_at from pipeline.reader_rules a where a.field = 'aer' and a.state = 'active' and a.provider_id is not null) z
        where z.rule_key = 'heading_sections' or z.rule_key like 'clause\_%' order by z.provider_id, z.rule_key, z.created_at desc),
  n as (select v.provider_id from v group by 1 having count(*) = 3),
  s as (select security.reader_rule_set_v1('provider', v.provider_id, 'aer', v.rule_key, v.value, 'rolled-back test s2291: its own newest value') from v join n using (provider_id))
  select (select array_agg(n.provider_id) from n), (select count(*) from s) into v_unis, v_n;
  if v_unis is null then raise exception 's2291 setup: no university has a value for the three keys'; end if;

  -- a sample: closed or domestic bound pages, courses with other copies, courses with one copy
  with o as materialized (select c.id, c.provider_id, e.id ev, e.source_url from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id
        where c.provider_id = any (v_unis) and c.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active' and security.entry_audience_meets_v1(q.audience, 'international'))),
  m as materialized (select o.*, security.page_audience_outcome_v1(o.provider_id, o.ev) aud, security.d74_domestic_course_url_v2(o.provider_id, o.source_url) dom,
        exists (select 1 from security.course_rank_copies_v1(o.provider_id, o.id, null) z where not z.is_bound and z.printed is not null) more,
        row_number() over (partition by o.provider_id order by o.id) rn from o)
  select array_agg(id) filter (where aud ->> 'outcome' = 'not_offered'), array_agg(id) filter (where dom), array_agg(id) filter (where aud is null and not dom and more and n2 <= 40), array_agg(id) filter (where aud is null and not dom and not more and n2 <= 12)
    into v_shut, v_dom, v_own, v_one from (select m.*, row_number() over (partition by provider_id, more, aud is null, dom order by id) n2 from m) y;
  v_shut := v_shut[1:20]; v_pool := v_own || v_one || coalesce(v_shut, '{}') || coalesce(v_dom[1:10], '{}');
  select md5(string_agg(g::text, '|' order by g.course_id)) into v_pages from pipeline.coverage_course_pages g where g.course_id = any (v_pool);

  -- the stand-in answers, one for each copy the list of readings can name
  for u in select c.id cid, c.provider_id pid, z.* from catalogue.courses c cross join lateral security.entry_clause_copies_v1(c.provider_id, c.id, security.untether_entry_clause_keys_v1(c.provider_id)) z where c.id = any (v_pool) and z.printed is not null loop
    select j.output into v_out from pipeline.reader_job_results j where j.job_id = u.job_id and j.evidence_id = u.evidence_id and j.route = 'page_text_v1' limit 1;
    v_loc := security.entry_clause_locate_v1(u.printed, v_out->'headings', v_out->'links', security.aer_heading_section_mapping_v1(security.reader_rule_v1(u.pid, 'aer', 'heading_sections', null)),
               (select jsonb_agg('fee_line=' || w) from jsonb_array_elements_text(security.reader_rule_v1(u.pid, 'aer', 'clause_fee_line_patterns', null)) w where btrim(w) <> ''), security.reader_rule_v1(u.pid, 'aer', 'clause_footnote_mark_patterns', null));
    r := public.svc_untether_op_answer_store_v1('entry_clause', u.evidence_id, u.ref, jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_build, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy',
           'request', jsonb_build_object('evidence_id', u.evidence_id)) || case when v_loc->>'reason' = 'CLAUSE_FOUND' then jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', (v_loc->>'start')::int - 1,
             'end', (v_loc->>'start')::int - 1 + (v_loc->>'length')::int, 'text', v_loc->>'clause')), 'result', jsonb_build_object('hold', null, 'span', 'clause', 'lines', v_loc->'lines', 'closed_by', v_loc->'closed_by', 'start_line', v_loc->'start_line', 'starts', v_loc->'starts'))
           else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v_loc->>'reason')) end, 'rolled-back test s2291');
    if not (r ->> 'stored')::boolean and r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2291 setup: a stand-in answer is not stored: %', r; end if;
    v_answers := v_answers + 1;
  end loop;

  -- (A)
  -- two things are new in the answer and are set aside: the list of the copies looked at (a stored copy that is not read counts), and the text's job named also where the page is refused before its text is used
  select count(*), count(*) filter (where to_jsonb(p) - 'job_id' - 'detail' = to_jsonb(o) - 'job_id' - 'detail' and nullif(p.detail - 'copies', '{}'::jsonb) is not distinct from nullif(o.detail, '{}'::jsonb) and (o.job_id is null or p.job_id = o.job_id)) into v_n, v_same from security.admit_now_entry_clause_proofs_v1(v_one) p join security.s2291_before_proofs_v1(v_one) o on o.course_id = p.course_id;
  if v_n = 0 or v_same <> v_n then raise exception 's2291 (A): % of % courses with one copy answer as before: %', v_same, v_n, (select jsonb_agg(jsonb_build_array(to_jsonb(p) - 'clause', to_jsonb(o) - 'clause')) from security.admit_now_entry_clause_proofs_v1(v_one) p
    join security.s2291_before_proofs_v1(v_one) o on o.course_id = p.course_id where not (to_jsonb(p) - 'job_id' - 'detail' = to_jsonb(o) - 'job_id' - 'detail' and nullif(p.detail - 'copies', '{}'::jsonb) is not distinct from nullif(o.detail, '{}'::jsonb) and (o.job_id is null or p.job_id = o.job_id))); end if;
  -- (B)
  if v_shut is null then raise exception 's2291 setup: no closed page to test with'; end if;
  if exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_shut || coalesce(v_dom[1:10], '{}')) p where p.reason = 'ROW_VERIFIED') then raise exception 's2291 (B): a closed course or a domestic view is proved'; end if;
  select count(*) into v_closed from security.admit_now_entry_clause_proofs_v1(v_shut) p where p.reason = 'AUDIENCE_NOT_OFFERED';
  if v_closed = 0 then raise exception 's2291 (B): no closed course is refused by that name'; end if;
  for k in select o.* from security.s2291_before_proofs_v1(v_shut || coalesce(v_dom[1:10], '{}')) o where o.reason = 'ROW_VERIFIED' loop
    r := security.course_entry_clause_submit_v1(k.course_id, k.evidence_id, k.start_at, k.clause_length, k.clause, 'rolled-back test s2291', false);
    if r->>'held' is null or r->>'held' not in ('AUDIENCE_NOT_OFFERED', 'DOMESTIC_VIEW_SELECTED') then raise exception 's2291 (B): the writer called directly takes it: %', r; end if;
    v_direct := v_direct + 1;
  end loop;
  -- (C)
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_counts from (select p.reason, count(*) n from security.admit_now_entry_clause_proofs_v1(v_own) p group by 1) s;
  select p.* into x from security.admit_now_entry_clause_proofs_v1(v_own) p join security.s2291_before_proofs_v1(v_own) o on o.course_id = p.course_id
   cross join lateral (select security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2291', true) v) w  -- its preview: the writer's own further checks
   where p.reason = 'ROW_VERIFIED' and o.reason is distinct from 'ROW_VERIFIED' order by (w.v->>'outcome' = 'write') desc nulls last, p.course_id limit 1;
  if x.course_id is null then raise exception 's2291 setup: no course is opened by its own other copy: %', v_counts; end if;
  select string_agg(s.o || ' ' || s.n, ', ' order by s.n desc, s.o) into v_opened from (select coalesce(w.v->>'held', w.v->>'why', w.v->>'outcome') o, count(*) n from security.admit_now_entry_clause_proofs_v1(v_own) p join security.s2291_before_proofs_v1(v_own) o on o.course_id = p.course_id
     cross join lateral (select security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2291', true) v) w where p.reason = 'ROW_VERIFIED' and o.reason is distinct from 'ROW_VERIFIED' group by 1) s;
  v_id := x.course_id; v_pid := x.provider_id;
  if exists (select 1 from pipeline.coverage_course_pages g where g.course_id = v_id and g.evidence_id = x.evidence_id) then raise exception 's2291 (C): the evidence is the bound copy'; end if;
  r := security.admit_now_entry_clause_v1(array[v_id], 'rolled-back test s2291');
  if r->>'admitted' is distinct from '1' then raise exception 's2291 (C): what the writer says of the opened courses: %; %', v_opened, r; end if;
  v_row := (r #>> '{rows,0,row_id}')::uuid;
  if not exists (select 1 from catalogue.course_entry_requirements q where q.id = v_row and q.status = 'active' and q.evidence_id = x.evidence_id and q.description = x.clause) then raise exception 's2291 (C): the row is not that clause from that copy'; end if;
  r := security.course_entry_row_withdraw_v1(array[v_row], 'rolled-back test s2291', 's2291 test', x.evidence_id, null);
  if r->>'withdrawn' is distinct from '1' then raise exception 's2291 (C): the reverse failed: %', r; end if;
  -- (D)
  begin
    insert into pipeline.course_page_blocks (course_id, url, reason) select v_id, split_part(z.source_url, '#', 1), 'rolled-back test s2291' from security.course_rank_copies_v1(v_pid, v_id, null) z where not z.is_bound;
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[v_id]) p;
    raise exception 's2291 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is null or v_g = 'ROW_VERIFIED' then raise exception 's2291 (D): a refused address still gives its clause'; end if;
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_id, 'entry_requirements', coalesce((select l.mode from pipeline.manual_locks l limit 1), 'locked');
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[v_id]) p;
    raise exception 's2291 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'MANUAL_LOCK' then raise exception 's2291 (D): a manual lock does not hold: %', v_g; end if;
  begin
    -- the bound page's first words stand in for another clause
    select z.* into u from security.entry_clause_copies_v1(v_pid, v_id, security.untether_entry_clause_keys_v1(v_pid)) z where z.is_bound;
    update pipeline.untether_op_answers a set answer = a.answer || jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', 0, 'end', 20, 'text', left(u.printed, 20))),
           'result', jsonb_build_object('hold', null, 'span', 'clause', 'lines', 1, 'closed_by', 'test', 'start_line', 1, 'starts', 1))
     where a.operation = 'entry_clause' and a.copy_digest = u.ref ->> 'copy' and a.registration = u.ref ->> 'registration' and a.rule_set_version = u.ref ->> 'rules' and a.reader_build = v_build;
    select p.reason into v_g from security.admit_now_entry_clause_proofs_v1(array[v_id]) p;
    raise exception 's2291 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if v_g is distinct from 'CLAUSE_DIFFERS_BETWEEN_COPIES' then raise exception 's2291 (D): two clauses on two copies do not hold the course: %', v_g; end if;
  if v_pages is distinct from (select md5(string_agg(g::text, '|' order by g.course_id)) from pipeline.coverage_course_pages g where g.course_id = any (v_pool)) then raise exception 's2291: a page was bound or rebound'; end if;
  raise exception 'CF-DBTEST-PASSED s2291: % universities, % answers; % courses with one copy as before; % closed courses refused, the writer called directly refused %; with other copies: %; opened by an own copy, in the writer''s own words: %; one written, read back, reversed; holds by name; % s',
    cardinality(v_unis), v_answers, v_n, v_closed, v_direct, v_counts, v_opened, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
