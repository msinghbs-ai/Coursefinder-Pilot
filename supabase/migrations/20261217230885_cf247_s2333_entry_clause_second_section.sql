-- CF-247 s2333 Entry-ClauseSecondSection (COORD-S1 releases 554 section 4 and 555 section 4; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address,
-- course, heading or phrase is written here; which sections a page has beside its entry text is the university's own rule aer.clause_second_sections.
--   Some course pages print a second condition under a heading of its own: school subjects, a selection task, a portfolio. The entry text alone would tell a student that he may apply when he may not, so
--   such courses are held by hand today. Now the second condition goes in as its own row, in the same step as the text, or neither goes in.
--   (1) rule key aer.clause_second_sections, "kind:role=phrase": where the section starts and stops, the words that make it a condition, the words that say nothing is asked. No row: everything as before.
--       Two kinds, subject_prerequisite and portfolio_interview: both feeds already carry them in places of their own (prerequisites, selection_tasks), apart from the entry text.
--   (2) security.entry_second_questions_v1 cuts the stored page text from the section's heading to the heading that ends it, behind the last heading of the entry text, and puts it as one more question of
--       the container's entry_clause operation: the same operation, build and signature, with the section's own rule rows. The database judges no wording: the container finds the condition, or says why not.
--   (3) security.entry_second_outcome_v1, for one copy whose entry text is proved: the second rows; or none, when the page has no such section or its one line says that nothing is asked, and nothing else; or the reason that
--       holds the course: not read yet, not closed, printed elsewhere only or twice behind the text, one line that says both, inside the entry text, a hold of the container. The proofs and the writer both ask it, so a caller of either gets the same answer.
--   (4) security.course_entry_clause_submit_v1 writes the second rows with the text, each with a receipt of its own; if one is not written, nothing is. With a second condition the Layer 4 way is closed: a
--       person would accept the text alone. security.admit_now_entry_clause_v1 reads both feeds back for the second rows as well.
--   (5) security.admit_now_entry_replace_v1 (s2321) compares the second rows too: the same is UNCHANGED, and a live text whose page has a second condition that is not live is replaced by both.
-- Consumer API: untouched (G3), no new field. Nothing dropped or deleted. No job. No rule row, only the key. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.untether_entry_clause_requests_v1, security.admit_now_entry_clause_proofs_v1, security.course_entry_clause_submit_v1, security.admit_now_entry_clause_v1 and
--   security.admit_now_entry_replace_v1, by exact replacements, each found once in the live definition (s2321 and s2331 change some of them first, so each is checked at the place and not as a whole)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2333-entry-clause-second-section-contract.spec.mjs; rolled-back database test supabase/tests/s2333_entry_clause_second_section.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])') is null then raise exception 's2333 pre-flight: s2321 is not live'; end if;
  if to_regprocedure('security.entry_companion_basis_v1(uuid,uuid,uuid)') is null then raise exception 's2333 pre-flight: s2331 is not live'; end if;
  if exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'clause_second_sections') then raise exception 's2333 pre-flight: the rule key already exists'; end if;
  perform set_config('s2333.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'clause_second_sections', 'Second conditions beside the entry requirement',
   'Per university, one line for each entry, "kind:role=phrase". Kinds: subject_prerequisite, portfolio_interview. Roles: start (the section''s heading), start_prefix (how its first line opens, when that line is itself a heading), stop (the heading that ends it), words (what makes it a condition), none (what says that nothing is asked), skip, or, and, max_lines, audience, domestic_marker. The section is looked for behind the entry requirement. Its condition goes in with the entry requirement, or neither goes in. No row: only the entry requirement is read.',
   'text_list', null, 3, 'entries', 'security.entry_second_sections_v1 (entry clause, s2333)', true, 95, 'CF-247 s2333 (COORD-S1 release 554)');

create function security.entry_second_sections_v1(p_provider uuid)
returns table(kind text, valid boolean, sections jsonb, no_ask text[], asks text[])
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2333: the university's second sections, each in the form the container's entry clause operation takes (aer.heading_sections); an entry that cannot be read makes the whole value invalid, never a pass
  with x as (
    select o, lower(btrim(split_part(split_part(e, '=', 1), ':', 1))) k, lower(btrim(split_part(split_part(e, '=', 1), ':', 2))) r, btrim(substr(e, strpos(e, '=') + 1)) v, strpos(e, '=') > 0 shaped
      from jsonb_array_elements_text((select case when jsonb_typeof(z.v) = 'array' then z.v else '[]'::jsonb end from (select security.reader_rule_v1(p_provider, 'aer', 'clause_second_sections', null) v) z)) with ordinality t(e, o)
     where btrim(e) <> ''),
  g as (select bool_and(shaped and v <> '' and k = any (string_to_array('subject_prerequisite portfolio_interview', ' '))  -- fixed: the two kinds that both feeds carry apart from the entry text
                        and r = any (string_to_array('start start_prefix stop words none skip or and max_lines audience domestic_marker', ' '))) ok from x)
  select x.k, g.ok and bool_or(x.r like 'start%') and bool_or(x.r = 'stop') and bool_or(x.r = 'words'),
         coalesce(jsonb_agg(case when x.r = 'words' or x.r = 'none' then 'kind:prior_qualification=' else x.r || '=' end || x.v order by x.o), '[]'::jsonb)  -- fixed: the operation's own name for the words that make a line a condition
           || case when bool_or(x.r = 'audience') then '[]'::jsonb else '["audience=all"]'::jsonb end,
         coalesce(array_agg(lower(x.v) order by x.o) filter (where x.r = 'none'), '{}'), coalesce(array_agg(lower(x.v) order by x.o) filter (where x.r = 'words'), '{}')
    from x cross join g group by x.k, g.ok
$function$;
comment on function security.entry_second_sections_v1(uuid) is 'CF-247 s2333: a university''s second conditions beside the entry requirement (rule aer.clause_second_sections), each as the rule rows of the container''s entry clause operation.';

create function security.entry_second_block_v1(p_text text, p_first jsonb, p_second jsonb)
returns jsonb
language sql immutable set search_path to ''
as $function$
  -- CF-247 s2333: the second section as the page prints it: behind the last heading of the entry text, from the line that starts it to the line that ends it. absent: no such line on the page; elsewhere: only
  -- before the entry text; repeated: more than one such line behind the entry text, and nobody can say which one counts; open: nothing ends it; cut: its place (counted from 1) and its text
  with v as materialized (
    select array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_first #> '{section,start}', '[]'::jsonb)) x where btrim(x) <> '') f, array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_first #> '{section,start_prefix}', '[]'::jsonb)) x where btrim(x) <> '') fp,
           array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,start}', '[]'::jsonb)) x where btrim(x) <> '') b, array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,start_prefix}', '[]'::jsonb)) x where btrim(x) <> '') bp,
           array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,stop}', '[]'::jsonb)) x where btrim(x) <> '') e),
  l as materialized (select t.o, t.y, lower(btrim(t.y)) z from string_to_table(p_text, E'\n') with ordinality t(y, o)),
  m as materialized (select l.o, l.z = any (v.f) or exists (select 1 from unnest(v.fp) x where left(l.z, length(x)) = x) is_text, l.z = any (v.b) or exists (select 1 from unnest(v.bp) x where left(l.z, length(x)) = x) is_second, l.z = any (v.e) is_stop from l, v),
  s as materialized (select min(m.o) o, count(*) behind, (select count(*) from m x where x.is_second) n from m where m.is_second and m.o > (select max(x.o) from m x where x.is_text)),
  e as materialized (select min(m.o) o from m, s where m.is_stop and m.o > s.o)
  select case when s.n = 0 then '{"state": "absent"}'::jsonb when s.o is null then '{"state": "elsewhere"}'::jsonb when s.behind > 1 then '{"state": "repeated"}'::jsonb when e.o is null then '{"state": "open"}'::jsonb
              else jsonb_build_object('state', 'cut', 'at', (select coalesce(sum(length(l.y) + 1), 0) + 1 from l where l.o < s.o), 'text', (select string_agg(l.y, E'\n' order by l.o) from l where l.o between s.o and e.o)) end
    from s, e
$function$;
comment on function security.entry_second_block_v1(text, jsonb, jsonb) is 'CF-247 s2333: the second section of a stored page text, cut at the university''s own headings behind the entry requirement.';

create function security.entry_second_questions_v1(p_provider uuid, p_keys jsonb, p_text text, p_input jsonb)
returns table(kind text, state text, no_ask text[], asks text[], at integer, printed text, keys jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2333: one copy's second sections as questions of the entry clause operation: the cut text, the section's rule rows beside the university's fee line and footnote rows, and what the answer is proved on
  select q.kind, case when q.valid then b.b ->> 'state' else 'invalid' end, q.no_ask, q.asks, (b.b ->> 'at')::integer, b.b ->> 'text', k.k, security.untether_entry_clause_ref_v1(k.k, b.b ->> 'text', p_input)
    from security.entry_second_sections_v1(p_provider) q
    cross join lateral (select case when q.valid then security.entry_second_block_v1(p_text, security.aer_heading_section_mapping_v1(p_keys -> 'aer.heading_sections'), security.aer_heading_section_mapping_v1(q.sections)) end b offset 0) b  -- worked out once
    cross join lateral (select p_keys || jsonb_build_object('aer.heading_sections', q.sections) k offset 0) k
   where p_keys is not null and coalesce(p_text, '') <> ''
$function$;
comment on function security.entry_second_questions_v1(uuid, jsonb, text, jsonb) is 'CF-247 s2333: the second sections of one stored page text, as questions of the container''s entry clause operation.';

create function security.entry_second_outcome_v1(p_provider uuid, p_course uuid, p_evidence uuid, p_start integer, p_length integer)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2333: the second conditions that go in with the entry text proved at p_start on this copy: {"rows": [...]}, empty when the page asks nothing more; or {"reason": ...}, and then the text does not go in
declare v_keys jsonb; v_build text; k record; q record; v_loc jsonb; v_rows jsonb := '[]'::jsonb; v_why text;
begin
  if jsonb_typeof(security.reader_rule_v1(p_provider, 'aer', 'clause_second_sections', null)) is distinct from 'array' then return '{"rows": []}'::jsonb; end if;
  v_keys := security.untether_entry_clause_keys_v1(p_provider); v_build := security.reader_build_intended_v1() ->> 'build';
  select z.printed, z.input into k from security.entry_clause_copies_v1(p_provider, p_course, v_keys) z where z.evidence_id = p_evidence;
  if k.printed is null or v_keys is null then return '{"reason": "SECOND_SECTION_NOT_READ"}'::jsonb; end if;
  for q in select * from security.entry_second_questions_v1(p_provider, v_keys, k.printed, k.input) z order by z.kind loop
    if q.state = 'absent' then continue; end if;
    v_why := case q.state when 'invalid' then 'SECOND_SECTION_RULE_INVALID' when 'elsewhere' then 'SECOND_SECTION_ELSEWHERE' when 'open' then 'SECOND_SECTION_NOT_CLOSED' when 'repeated' then 'SECOND_SECTION_REPEATED'
                          else case when q.at <= p_start then 'SECOND_SECTION_ELSEWHERE' when q.at < p_start + p_length then 'SECOND_SECTION_INSIDE_TEXT' end end;
    if v_why is null then
      select security.untether_entry_clause_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'entry_clause' and a.copy_digest = q.ref ->> 'copy' and a.registration = q.ref ->> 'registration' and a.rule_set_version = q.ref ->> 'rules' and a.reader_build = v_build;
      v_why := case when v_loc is null then 'NO_SIGNED_READING'
                    when v_loc ->> 'reason' is distinct from 'CLAUSE_FOUND' then 'SECOND_' || coalesce(v_loc ->> 'reason', 'NOT_READ')
                    when substr(q.printed, (v_loc ->> 'start')::integer, (v_loc ->> 'length')::integer) is distinct from v_loc ->> 'clause'
                      or substr(k.printed, q.at + (v_loc ->> 'start')::integer - 1, (v_loc ->> 'length')::integer) is distinct from v_loc ->> 'clause' then 'SIGNED_READING_NOT_ON_COPY' end;
    end if;
    if v_why is null and exists (select 1 from unnest(q.no_ask) w where strpos(lower(v_loc ->> 'clause'), w) > 0) then
      -- the page's own words that nothing is asked: they are the whole line, or the one line holds none of the words that make a condition; a line that says both holds the course
      if strpos(v_loc ->> 'clause', E'\n') = 0
         and (rtrim(lower(btrim(v_loc ->> 'clause')), ' .') = any (select rtrim(btrim(w), ' .') from unnest(q.no_ask) w) or not exists (select 1 from unnest(q.asks) w where strpos(lower(v_loc ->> 'clause'), w) > 0)) then continue; end if;
      v_why := 'SECOND_SECTION_SAYS_BOTH';
    end if;
    if v_why is not null then return jsonb_build_object('reason', v_why, 'section', q.kind); end if;
    v_rows := v_rows || jsonb_build_object('kind', q.kind, 'start', q.at + (v_loc ->> 'start')::integer - 1, 'length', (v_loc ->> 'length')::integer, 'clause', v_loc ->> 'clause', 'ref', q.ref);
  end loop;
  return jsonb_build_object('rows', v_rows);
end $function$;
comment on function security.entry_second_outcome_v1(uuid, uuid, uuid, integer, integer) is 'CF-247 s2333: the second conditions that go in with a proved entry requirement, or the reason that holds both.';

create function security.course_entry_second_write_v1(p_course uuid, p_evidence uuid, p_text_row uuid, p_rows jsonb, p_basis text, p_reason text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2333: writes the second conditions beside the entry text just written (security.course_entry_clause_submit_v1 alone calls it); one that is not written undoes the text as well
declare x jsonb; v_width integer; v_quote text; v_row jsonb; v_event bigint; v_out jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;  -- fixed: role rule
  if not exists (select 1 from catalogue.course_entry_requirements t where t.id = p_text_row and t.course_id = p_course and t.status = 'active' and t.evidence_id = p_evidence) then raise exception 'aentry:SECOND_ROW_WITHOUT_TEXT'; end if;
  select coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::integer, 0) into v_width
    from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check';
  if coalesce(v_width, 0) < 1 then raise exception 'aentry:QUOTE_WIDTH_UNKNOWN'; end if;
  for x in select z.value from jsonb_array_elements(p_rows) z loop
    v_quote := case when length(x ->> 'clause') <= v_width then x ->> 'clause' else left(rtrim(coalesce(substring(left(x ->> 'clause', v_width + 1) from '^(.*)[[:space:]]'), left(x ->> 'clause', v_width))), v_width) end;
    insert into catalogue.course_entry_requirements as r (course_id, kind, audience, country_id, description, quote, source_url, evidence_id, as_at, status, provenance)
    select p_course, x ->> 'kind', 'international', null, x ->> 'clause', v_quote, e.source_url, e.id, coalesce(e.captured_at::date, current_date), 'active',  -- the audience the entry clause writer writes
           jsonb_build_object('route', 'security.course_entry_second_write_v1', 'contract', 's2333', 'field', 'entry_requirements', 'basis', p_basis, 'start', x -> 'start', 'length', x -> 'length',
                              'text_row_id', p_text_row, 'answer', x -> 'ref', 'reason', p_reason)
      from pipeline.evidence_artifacts e where e.id = p_evidence
    returning to_jsonb(r) into v_row;
    if v_row is null then raise exception 'aentry:SECOND_ROW_NOT_WRITTEN: %', x ->> 'kind'; end if;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('entry', 'course_entry_second_write', v_row ->> 'id',
            jsonb_build_object('contract', 'pilot_write_v1', 'by', 'course_entry_second_write_v1', 'write', 'insert', 'table', 'catalogue.course_entry_requirements', 'row_id', v_row ->> 'id', 'course_id', p_course,
                               'text_row_id', p_text_row, 'after', v_row, 'reason', p_reason, 'evidence_id', p_evidence, 'basis', p_basis,
                               'reverse', 'security.course_entry_row_withdraw_v1(array[<this row id>, <the text''s row id>], <reason>, <actor>, <evidence id>, <approved ref>): both, or a student reads half of it',
                               'decision', 'COORD-S1 release 554 section 4 Entry-ClauseSecondSection'),
            auth.uid())
    returning id into v_event;
    v_out := v_out || jsonb_build_object('row_id', v_row ->> 'id', 'kind', x ->> 'kind', 'receipt_id', v_event);
    v_row := null;
  end loop;
  return v_out;
end $function$;
comment on function security.course_entry_second_write_v1(uuid, uuid, uuid, jsonb, text, text) is 'CF-247 s2333: writes the second conditions of a course in the same step as its entry requirement; service only.';

create function security.entry_second_in_feed_v1(p_course uuid, p_entry jsonb)
returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2333: whether a feed's entry block shows every live second condition of the course, word for word, in the place of its kind
  select not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = p_course and q.status = 'active' and q.provenance ->> 'contract' = 's2333'
                        and not exists (select 1 from jsonb_array_elements(coalesce(p_entry -> case q.kind when 'subject_prerequisite' then 'prerequisites' else 'selection_tasks' end, '[]'::jsonb)) f
                                         where f.value ->> 'text' = q.description))
$function$;
comment on function security.entry_second_in_feed_v1(uuid, jsonb) is 'CF-247 s2333: whether a feed shows every live second condition of a course.';

revoke all on function security.entry_second_sections_v1(uuid), security.entry_second_block_v1(text, jsonb, jsonb), security.entry_second_questions_v1(uuid, jsonb, text, jsonb),
  security.entry_second_outcome_v1(uuid, uuid, uuid, integer, integer), security.course_entry_second_write_v1(uuid, uuid, uuid, jsonb, text, text), security.entry_second_in_feed_v1(uuid, jsonb) from public, anon, authenticated;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    -- the reader is asked for the second sections of every copy it is asked for the entry text of
    (1, 'security.untether_entry_clause_requests_v1(uuid)', $a$  select z.evidence_id, c.id, z.printed, k.keys, z.input, z.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral security.entry_clause_copies_v1(p_provider, c.id, k.keys) z  -- CF-247 s2291
$a$, $b$  select z.evidence_id, c.id, q.printed, q.keys, z.input, q.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral security.entry_clause_copies_v1(p_provider, c.id, k.keys) z  -- CF-247 s2291
    cross join lateral (select z.printed, k.keys, z.ref union all select s.printed, s.keys, s.ref from security.entry_second_questions_v1(p_provider, k.keys, z.printed, z.input) s where s.state = 'cut') q  -- CF-247 s2333
$b$),
    -- the proofs: a proved text whose second condition is not settled is held
    (3, 'security.admit_now_entry_clause_proofs_v1(uuid[])', $a$    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id;$a$, $b$    if v_reason = 'ROW_VERIFIED' then  -- CF-247 s2333: the text goes in with the page's second condition, or not at all
      v_reason := coalesce(security.entry_second_outcome_v1(r.pid, r.id, pg.evidence_id, (pg.loc->>'start')::int, (pg.loc->>'length')::int) ->> 'reason', v_reason);
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id;$b$),
    -- the writer
    (4, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$  v_aud constant text := 'international'; v_apart int;$a$, $b$  v_second jsonb; v_aud constant text := 'international'; v_apart int;$b$),
    (5, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$  if p_preview then
$a$, $b$  -- CF-247 s2333: the page's second conditions, by the same answer as the proofs; a person is never asked for the text alone
  v_second := security.entry_second_outcome_v1(c.provider_id, c.id, e.id, p_start, p_len);
  if v_second->>'reason' is not null then return jsonb_build_object('ok', false, 'held', v_second->>'reason', 'section', v_second->>'section'); end if;
  if v_l4_why is not null and jsonb_array_length(v_second->'rows') > 0 then return jsonb_build_object('ok', false, 'held', 'SECOND_SECTION_' || v_l4_why); end if;
  if p_preview then
$b$),
    (6, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$'clause_chars', length(v_clause), 'quote_chars', length(v_quote));$a$, $b$'clause_chars', length(v_clause), 'quote_chars', length(v_quote), 'second_rows', v_second->'rows');$b$),
    (7, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$  v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');$a$, $b$  v_second := security.course_entry_second_write_v1(c.id, e.id, (v_row->>'id')::uuid, v_second->'rows', v_basis, v_reason);  -- CF-247 s2333: in the same step, or nothing
  v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');$b$),
    (8, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$'clause_chars', length(v_clause), 'publish', v_pub);$a$, $b$'clause_chars', length(v_clause), 'second_rows', v_second, 'publish', v_pub);$b$),
    -- the call that writes and reads the feeds back
    (9, 'security.admit_now_entry_clause_v1(uuid[],text)', $a$'basis', v_res->>'basis', 'review_item_id'$a$, $b$'basis', v_res->>'basis', 'second_rows', v_res->'second_rows', 'review_item_id'$b$),
    (10, 'security.admit_now_entry_clause_v1(uuid[],text)', $a$    if 'mismatch' in (v_c2, v_c3) then$a$, $b$    if v_c2 = 'matched' and not security.entry_second_in_feed_v1(c.id, v2->'item'->'entry') then v_c2 := 'mismatch'; end if;  -- CF-247 s2333
    if v_c3 = 'matched' and not security.entry_second_in_feed_v1(c.id, v3->'item'->'entry') then v_c3 := 'mismatch'; end if;
    if 'mismatch' in (v_c2, v_c3) then$b$),
    -- the comparison of a live wording with the page (s2321)
    (11, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$  v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_left uuid[] := '{}'; g record; v_due integer;$a$, $b$  v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_left uuid[] := '{}'; g record; v_due integer; v_second jsonb;$b$),
    (12, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$        v_clause := regexp_replace(btrim(v_new->>'clause'), '[[:space:]]+', ' ', 'g');
$a$, $b$        v_clause := regexp_replace(btrim(v_new->>'clause'), '[[:space:]]+', ' ', 'g');
        -- CF-247 s2333: the page's second conditions, compared like the text
        select coalesce(jsonb_agg(jsonb_build_object('kind', s.value->>'kind', 'said', regexp_replace(btrim(s.value->>'clause'), '[[:space:]]+', ' ', 'g'))), '[]'::jsonb) into v_second
          from jsonb_array_elements(security.entry_second_outcome_v1(v_provider, v_course, (v_new->>'evidence_id')::uuid, (v_new->>'start_at')::integer, (v_new->>'clause_length')::integer) -> 'rows') s;
$b$),
    (13, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$(select l.value #>> '{provenance,contract}' is not distinct from 's2226' whole) w$a$, $b$(select coalesce(l.value #>> '{provenance,contract}', '') = any (string_to_array('s2226 s2333', ' ')) whole) w$b$),
    (14, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$(select case when t.said = v_clause then 'SAME'$a$, $b$(select case when exists (select 1 from jsonb_array_elements(v_second) s where case when w.whole then s.value->>'said' = t.said and s.value->>'kind' = l.value->>'kind' else position(t.said in s.value->>'said') > 0 end) then 'SAME'
                                          when t.said = v_clause then 'SAME'$b$),
    (15, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$        if not exists (select 1 from jsonb_array_elements(v_state) z where z.value->>'state' <> 'SAME') then v_why := 'UNCHANGED';$a$, $b$        if not exists (select 1 from jsonb_array_elements(v_state) z where z.value->>'state' <> 'SAME')
           and not exists (select 1 from jsonb_array_elements(v_second) s where not exists (select 1 from jsonb_array_elements(v_live) l where l.value #>> '{provenance,contract}' = 's2333' and l.value->>'kind' = s.value->>'kind'
                             and regexp_replace(btrim(l.value->>'description'), '[[:space:]]+', ' ', 'g') = s.value->>'said')) then v_why := 'UNCHANGED';$b$)) v(n, f, a, b) order by n loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2333: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_second_sections_v1', 'L2 bind', 'Entry requirements', 'A university''s second conditions beside the entry requirement, as rule rows of the container''s operation', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554'),
  ('function', 'security.entry_second_block_v1', 'L2 bind', 'Entry requirements', 'The second section of a stored page text, cut at the university''s own headings', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554'),
  ('function', 'security.entry_second_questions_v1', 'L2 bind', 'Entry requirements', 'The second sections of one stored page text, as questions of the container''s operation', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554'),
  ('function', 'security.entry_second_outcome_v1', 'L2 bind', 'Entry requirements', 'The second conditions that go in with a proved entry requirement, or the reason that holds both', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554'),
  ('function', 'security.course_entry_second_write_v1', 'L2 bind', 'Entry requirements', 'Writes the second conditions in the same step as the entry requirement', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554'),
  ('function', 'security.entry_second_in_feed_v1', 'L2 bind', 'Entry requirements', 'Whether a feed shows every live second condition of a course', 'active', '{}'::text[], 's2333', 'COORD-S1 release 554')
on conflict do nothing;

do $post$
begin
  if has_function_privilege('authenticated', 'security.course_entry_second_write_v1(uuid,uuid,uuid,jsonb,text,text)', 'execute') or has_function_privilege('anon', 'security.entry_second_outcome_v1(uuid,uuid,uuid,integer,integer)', 'execute') then
    raise exception 's2333 read-back: a function is open'; end if;
  if (select count(*) from pg_proc p where p.oid in ('security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure, 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure,
        'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])'::regprocedure) and p.prosrc like '%security.entry_second_outcome_v1(%') <> 3 then raise exception 's2333 read-back: one of the three does not ask for the second condition'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'clause_second_sections') then raise exception 's2333 read-back: a rule row was set'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2333.cron') then raise exception 's2333 read-back: the active jobs changed'; end if;
end $post$;
