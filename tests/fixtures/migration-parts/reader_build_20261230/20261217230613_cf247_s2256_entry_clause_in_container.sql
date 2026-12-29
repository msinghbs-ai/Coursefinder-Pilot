-- CF-247 s2256 EntryClause-ReadInContainer (COORD-S1 release 447 §1 of 29 Dec 2026, under MANDATE-V743 section 2 rule 3; author lane S1-Build-2; the
-- database and one reader container operation; no screen, no frozen API, no job, no setting).
--   The entry clause route (s2226, live; no value was written by it) found the clause of a course page inside the database, by
--   security.entry_clause_locate_v1. Pages are read in the reader container. The change:
--   1. the container operation entry_clause reads the page text, headings and links the shared reader stored, by the same three rule keys, on the route of
--      s2264 (ondemand-reader-callback, action ops_read; the signed answer is stored once). It is that function line for line: the same holds, place and words.
--   2. security.admit_now_entry_clause_proofs_v1 takes the stored signed answer of the confirmed reader build for exactly this text, course and rule rows and
--      checks that its clause stands at its place. No signed answer: NO_SIGNED_READING. There is no database reading to fall back on, and no pointer.
--      Every other check, its order, the writer, the receipt and the reverse are unchanged.
--   3. one line in each list of operations of s2267, and the rule field of s2253.
-- No catalogue value. Nothing dropped or deleted, no table, no temporary object. Consumer API: untouched (G3). Spend: none.
-- Replaces: security.admit_now_entry_clause_proofs_v1 (md5 6322ea6e), by exact replacements, each found once; security.untether_op_version_v1, _field_v1, _cases_v1,
--   _shape_v1, _reads_rows_v1 (one line each)
-- Retires: security.entry_clause_locate_v1 (no caller is left; it stays in place, and the rolled-back test compares with it)
-- Guards: tests/uat/cf-247-s2256-entry-clause-in-container-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '6322ea6e8bccbe4676c7f97516b2e8b1' then
    raise exception 's2256 pre-flight: security.admit_now_entry_clause_proofs_v1 is not the definition this change edits (s2255)'; end if;
  if security.untether_op_version_v1('course_entry_rank') is distinct from 1 then raise exception 's2256 pre-flight: the lists of s2255 are not in place'; end if;
end $pre$;

create or replace function security.untether_entry_clause_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule keys (op-entry-clause.ts KEYS) as the university holds them; null while one has no value (a gap, never a pass)
  select jsonb_build_object('aer.heading_sections', k.s, 'aer.clause_fee_line_patterns', k.f, 'aer.clause_footnote_mark_patterns', k.m)
    from (select security.reader_rule_v1(p_provider, 'aer', 'heading_sections', null) s, security.reader_rule_v1(p_provider, 'aer', 'clause_fee_line_patterns', null) f,
                 security.reader_rule_v1(p_provider, 'aer', 'clause_footnote_mark_patterns', null) m) k
   where jsonb_typeof(k.s) = 'array' and jsonb_typeof(k.f) = 'array' and jsonb_typeof(k.m) = 'array'
     and exists (select 1 from jsonb_array_elements_text(k.f) x where btrim(x) <> '') and exists (select 1 from jsonb_array_elements_text(k.m) x where btrim(x) <> '')
$function$;
comment on function security.untether_entry_clause_keys_v1(uuid) is 'CF-247 s2256: the rule keys the operation entry_clause is asked with; null while one has no value.';

create or replace function security.untether_entry_clause_input_v1(p_course uuid, p_output jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- what the container is asked: the course, and the headings and link texts its own page text reading stored beside the text, as they stand
  select jsonb_build_object('course', p_course,
           'headings', (select coalesce(jsonb_agg(x -> 'text' order by o), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(p_output -> 'headings') = 'array' then p_output -> 'headings' else '[]'::jsonb end) with ordinality t(x, o)
                         where jsonb_typeof(x -> 'text') = 'string'),
           'links', (select coalesce(jsonb_agg(x -> 'text' order by o), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(p_output -> 'links') = 'array' then p_output -> 'links' else '[]'::jsonb end) with ordinality t(x, o)
                      where jsonb_typeof(x -> 'text') = 'string'))
$function$;
comment on function security.untether_entry_clause_input_v1(uuid, jsonb) is 'CF-247 s2256: the question of one entry_clause reading, from a stored page text reading.';

create or replace function security.untether_entry_clause_ref_v1(p_keys jsonb, p_text text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored page text, the course with the page's headings and links, and the rule keys
  select jsonb_build_object('kind', 'entry_clause', 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
           'key', encode(sha256(convert_to(p_input ->> 'course', 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_text is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_entry_clause_ref_v1(jsonb, text, jsonb) is 'CF-247 s2256: the digests one entry_clause reading is proved on.';

create or replace function security.untether_entry_clause_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer in the shape the proofs read before: the reason to hold with its detail, or the clause with its place; an answer without its span gives null
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then
      jsonb_build_object('reason', p_answer #> '{result,hold}') || case when jsonb_typeof(p_answer #> '{result,detail}') = 'object' then p_answer #> '{result,detail}' else '{}'::jsonb end
    else (select jsonb_build_object('reason', 'CLAUSE_FOUND', 'start', (x ->> 'start')::int + 1, 'length', (x ->> 'end')::int - (x ->> 'start')::int, 'clause', x -> 'text',
                                    'lines', p_answer #> '{result,lines}', 'closed_by', p_answer #> '{result,closed_by}', 'start_line', p_answer #> '{result,start_line}', 'starts', p_answer #> '{result,starts}')
            from jsonb_array_elements(p_answer -> 'spans') x
           where x ->> 'id' = p_answer #>> '{result,span}' and btrim(coalesce(x ->> 'text', '')) <> '' and (x ->> 'end')::int > (x ->> 'start')::int) end
$function$;
comment on function security.untether_entry_clause_shape_v1(jsonb) is 'CF-247 s2256: an entry_clause answer in the shape the proofs read; it parses and fills nothing.';

create or replace function security.untether_entry_clause_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university whose entry requirements are still open to the clause writer and whose bound copy has a complete page text;
  -- intake_id holds the course (the lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_entry_clause_keys_v1(p_provider) keys)
  select g.evidence_id, c.id, t.output ->> 'text', k.keys, q.input, security.untether_entry_clause_ref_v1(k.keys, t.output ->> 'text', q.input), null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
    join pipeline.evidence_artifacts e on e.id = g.evidence_id
    cross join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                         order by r.recorded_at desc, r.job_id limit 1) t
    cross join lateral (select security.untether_entry_clause_input_v1(c.id, t.output) input) q
   where coalesce(t.output ->> 'text', '') <> '' and security.page_text_complete_v1(e.id, e.content_hash) and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
     and not exists (select 1 from catalogue.course_entry_requirements q2 where q2.course_id = c.id and q2.status = 'active' and security.entry_audience_meets_v1(q2.audience, 'international')
                        and q2.provenance ->> 'contract' is distinct from 's2255')
$function$;
comment on function security.untether_entry_clause_requests_v1(uuid) is 'CF-247 s2256: every entry_clause reading of one university the clause writer can still use. Reads only.';

-- the proofs, each place found exactly once
do $edit$
declare v_def text := pg_get_functiondef('security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure); r record;
begin
  for r in select * from (values
    (1, $a$        v_fee jsonb;  -- CF-247 s2237
$a$, $b$        v_fee jsonb;  -- CF-247 s2237
        v_keys jsonb; v_ref jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';  -- CF-247 s2256
$b$),
    (2, $a$      else
        -- the locator takes "label=pattern" entries (the fee reader's form); each pattern of this key is passed under one label
        v_fee := (select jsonb_agg('fee_line=' || x) from jsonb_array_elements_text(v_fee) x where btrim(x) <> '');
$a$, $b$$b$),
    (3, $a$      v_loc := security.entry_clause_locate_v1(v_out->>'text', v_out->'headings', v_out->'links',
                                               security.aer_heading_section_mapping_v1(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)),
                                               v_fee,
                                               security.reader_rule_v1(r.pid, 'aer', 'clause_footnote_mark_patterns', null));
      v_reason := case when v_loc->>'reason' = 'CLAUSE_FOUND' then 'ROW_VERIFIED' else v_loc->>'reason' end;
$a$, $b$      -- CF-247 s2256 (release 447 §1): the container's signed reading of exactly this text, course and rule rows, on the confirmed reader build; the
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
$b$)) x(o, a, b) order by o loop
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2256: place % is not found exactly once', r.o; end if;
    v_def := replace(v_def, r.a, r.b);
  end loop;
  execute v_def;
end $edit$;

do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then 'aer' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'entry_clause' then return query select * from security.untether_entry_clause_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then security.untether_entry_clause_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'entry_clause' then p_reading ->> 'clause' is not null
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2256: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

revoke all on function security.untether_entry_clause_keys_v1(uuid) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_input_v1(uuid, jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_ref_v1(jsonb, text, jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_shape_v1(jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_requests_v1(uuid) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from 'dbee42b9c950b533a09e102dc5c45b1b' then
    raise exception 's2256 read-back: security.admit_now_entry_clause_proofs_v1 is not the definition of this change'; end if;
  if security.untether_op_version_v1('entry_clause') is distinct from 1 or security.untether_op_field_v1('entry_clause') is distinct from 'aer' or security.untether_op_version_v1('course_entry_rank') is distinct from 1 then
    raise exception 's2256 read-back: the lists do not name this operation beside the others'; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname <> 'entry_clause_locate_v1' and p.prosrc ~ 'entry_clause_locate_v1\s*\(' and n.nspname in ('security', 'public', 'pipeline')) then
    raise exception 's2256 read-back: a function still reads a page clause in the database'; end if;
end $post$;
