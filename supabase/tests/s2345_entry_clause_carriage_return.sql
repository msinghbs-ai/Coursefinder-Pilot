-- Guards: CF-247 s2345 EntryClause-CarriageReturnIsBlank (COORD-S1 release 587). Run after its own migration, then rolled back. The definition before this change stands beside it, inside this transaction.
--   (A) an invented page whose lines end with a carriage return gives the same answer as the page without them, for a clause and for each hold; the clause ends before the last line's own mark;
--   (B) stored pages with carriage returns, picked at run time, each read between two of its own headings: the same reason as the definition before gives on the page without them, and the same words;
--   (C) stored pages with none: the same answer as before, whole.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
CREATE OR REPLACE FUNCTION security.s2345_before_v1(p_text text, p_headings jsonb, p_links jsonb, p_mapping jsonb, p_currency jsonb, p_footnote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_lines text[]; v_pos int[]; n int; i int; j int; p int := 1; lk text; s text; v_s int; v_open int;
  v_heads text[]; v_links text[]; v_start text[]; v_prefix text[]; v_stop text[]; v_skip text[]; v_kind text[]; v_conn text[]; v_cur text[];
  v_intl text[]; v_dom text[]; v_starts int[] := '{}'; v_max int; v_mlines int; v_per_course boolean;
  v_body int[]; v_clause int[]; v_closed_by text; a int; z int; v_any_kind boolean; v_all_menu boolean; v_any_fee boolean; v_dom_hit boolean; v_intl_hit boolean;
  v_res jsonb; v_found jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb; v_content boolean; v_is_skip boolean; v_after_skip boolean; v_clause_text text;
  v_fn text[]; v_cl text[]; v_cn boolean[]; v_m int; k int; v_rep jsonb; v_expl text[]; v_note jsonb; v_mk text; v_rest text; v_fp text;
begin
  if p_text is null or p_text = '' then return jsonb_build_object('reason', 'PAGE_TEXT_NOT_READ'); end if;
  select coalesce(array_agg(lower(btrim(x->>'text'))) filter (where btrim(coalesce(x->>'text', '')) <> ''), '{}') into v_heads
    from jsonb_array_elements(case when jsonb_typeof(p_headings) = 'array' then p_headings else '[]'::jsonb end) x;
  select coalesce(array_agg(lower(btrim(x->>'text'))) filter (where btrim(coalesce(x->>'text', '')) <> ''), '{}') into v_links
    from jsonb_array_elements(case when jsonb_typeof(p_links) = 'array' then p_links else '[]'::jsonb end) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_start from jsonb_array_elements_text(coalesce(p_mapping->'section'->'start', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_prefix from jsonb_array_elements_text(coalesce(p_mapping->'section'->'start_prefix', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_stop from jsonb_array_elements_text(coalesce(p_mapping->'section'->'stop', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_skip from jsonb_array_elements_text(coalesce(p_mapping->'skip_text_contains', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_intl from jsonb_array_elements_text(coalesce(p_mapping->'international_marker', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_dom from jsonb_array_elements_text(coalesce(p_mapping->'domestic_marker', '[]')) x;
  select coalesce(array_agg(lower(btrim(x))) filter (where btrim(x) <> ''), '{}') into v_conn
    from (select jsonb_array_elements_text(coalesce(p_mapping->'section'->'connectors'->'or', '[]')) x
          union all select jsonb_array_elements_text(coalesce(p_mapping->'section'->'connectors'->'and', '[]'))) c;
  select coalesce(array_agg(lower(btrim(w))) filter (where btrim(w) <> ''), '{}') into v_kind
    from jsonb_array_elements(coalesce(p_mapping->'section'->'kinds', '[]')) k(v), jsonb_array_elements_text(coalesce(k.v->'contains', '[]')) w
   where k.v->>'kind' = 'prior_qualification';
  select coalesce(array_agg(substr(x, strpos(x, '=') + 1)) filter (where strpos(x, '=') > 0 and length(x) > strpos(x, '=')), '{}') into v_cur
    from jsonb_array_elements_text(case when jsonb_typeof(p_currency) = 'array' then p_currency else '[]'::jsonb end) x;
  select coalesce(array_agg(x) filter (where btrim(x) <> ''), '{}') into v_fn
    from jsonb_array_elements_text(case when jsonb_typeof(p_footnote) = 'array' then p_footnote else '[]'::jsonb end) x;
  v_max := case when p_mapping->'section'->>'max_lines' ~ '^[0-9]+$' then (p_mapping->'section'->>'max_lines')::int end;
  v_mlines := case when p_mapping->>'marker_lines' ~ '^[0-9]+$' then (p_mapping->>'marker_lines')::int else 0 end;
  v_per_course := lower(coalesce(p_mapping->>'audience', '')) = 'per_course';
  if cardinality(v_start) + cardinality(v_prefix) = 0 or cardinality(v_kind) = 0 then return jsonb_build_object('reason', 'NO_ENTRY_SECTION_RULE'); end if;
  if lower(coalesce(p_mapping->>'audience', '')) = 'domestic' then return jsonb_build_object('reason', 'AUDIENCE_DOMESTIC'); end if;
  if v_per_course and cardinality(v_intl) = 0 then return jsonb_build_object('reason', 'NO_ENTRY_SECTION_RULE'); end if;
  -- release 385 §5 (d): with no fees.currency_patterns value for the university a fee line cannot be told from an entry line: a gap, never a pass
  if cardinality(v_cur) = 0 then return jsonb_build_object('reason', 'CURRENCY_RULE_NOT_SET'); end if;
  -- release 393 §3 (A'): with no aer.clause_footnote_mark_patterns value a mark cannot be told apart, so a gap, never a pass
  if cardinality(v_fn) = 0 then return jsonb_build_object('reason', 'FOOTNOTE_RULE_NOT_SET'); end if;
  v_lines := string_to_array(p_text, E'\n'); n := coalesce(array_length(v_lines, 1), 0);
  for i in 1 .. n loop v_pos[i] := p; p := p + length(v_lines[i]) + 1; end loop;
  -- every start: a line equal to a start heading (the block follows it), or one opening with a start prefix (kept as the clause's first line)
  for i in 1 .. n loop
    lk := lower(btrim(v_lines[i]));
    if lk <> '' and (lk = any (v_start) or exists (select 1 from unnest(v_prefix) x where left(lk, length(x)) = x)) then v_starts := v_starts || i; end if;
  end loop;
  if cardinality(v_starts) = 0 then return jsonb_build_object('reason', 'NO_START_HEADING'); end if;
  if lower(coalesce(p_mapping->>'boundaries', '')) = 'unique' and cardinality(v_starts) > 1 then
    return jsonb_build_object('reason', 'START_NOT_UNIQUE', 'starts', cardinality(v_starts)); end if;
  begin
    foreach v_s in array v_starts loop
      v_open := case when lower(btrim(v_lines[v_s])) = any (v_start) then v_s + 1 else v_s end;
      v_body := '{}'; v_closed_by := null; v_res := null; v_content := false;
      -- the block: up to a stop heading, or one of the page's own headings when the value names no stop heading. Release 384 §4: where the
      -- value names stop headings, the block closes only on one of them; any other page heading met once the block holds a line that is not
      -- a link text, connector or skip line holds the page (HEADING_INSIDE_BLOCK), so a condition printed under a later heading is never cut
      -- off. A heading met before any such line still closes an empty or menu block (an in-page menu repeating the start: release 381 §3).
      for i in v_open .. n loop
        lk := lower(btrim(v_lines[i]));
        if lk = '' then continue; end if;
        if i > v_s and lk = any (v_stop) then v_closed_by := 'stop'; exit; end if;
        if i > v_s and lk = any (v_heads) then
          if cardinality(v_stop) = 0 or not v_content then v_closed_by := 'heading'; exit; end if;
          v_res := jsonb_build_object('reason', 'HEADING_INSIDE_BLOCK', 'start_line', v_s, 'heading_line', i); exit;
        end if;
        if not (lk = any (v_links) or lk = any (v_conn) or exists (select 1 from unnest(v_skip) x where strpos(lk, x) > 0)) then v_content := true; end if;
        v_body := v_body || i;
        if v_max is not null and cardinality(v_body) > v_max then v_res := jsonb_build_object('reason', 'BLOCK_OVER_MAX_LINES', 'max_lines', v_max); exit; end if;
      end loop;
      if v_res is null and v_closed_by is null then v_res := jsonb_build_object('reason', 'BLOCK_NOT_CLOSED', 'lines', cardinality(v_body)); end if;
      if v_res is null then
        -- the clause: skip and connector lines before it set aside; it ends before the next skip line; connector lines after it set aside
        -- release 385 §5 (a): a skip line after the clause has begun ends it only when nothing but skip or connector lines follows in the
        -- block; a further line after it holds the page (SKIP_LINE_INSIDE_BLOCK), so a clause is never written without its later lines
        v_clause := '{}'; v_after_skip := false;
        foreach i in array v_body loop
          lk := lower(btrim(v_lines[i]));
          v_is_skip := exists (select 1 from unnest(v_skip) x where strpos(lk, x) > 0);
          if v_after_skip then
            if not v_is_skip and not (lk = any (v_conn)) then
              v_res := jsonb_build_object('reason', 'SKIP_LINE_INSIDE_BLOCK', 'closed_by', v_closed_by, 'start_line', v_s, 'line', i); exit; end if;
            continue;
          end if;
          if v_is_skip then
            if exists (select 1 from unnest(v_clause) c where not (lower(btrim(v_lines[c])) = any (v_conn))) then v_after_skip := true; else v_clause := '{}'; end if;
            continue;
          end if;
          v_clause := v_clause || i;
        end loop;
        if v_res is null then
          select min(x), max(x) into a, z from unnest(v_clause) x where not (lower(btrim(v_lines[x])) = any (v_conn));
          if a is null then v_res := jsonb_build_object('reason', 'NO_ENTRY_CLAUSE', 'closed_by', v_closed_by, 'lines', 0); end if;
        end if;
      end if;
      if v_res is null then
        v_any_kind := false; v_all_menu := true; v_any_fee := false; v_dom_hit := false; v_intl_hit := false;
        for i in greatest(1, v_s - v_mlines) .. z loop
          lk := lower(btrim(v_lines[i]));
          if i < v_s or (i >= a) then
            if exists (select 1 from unnest(v_dom) x where strpos(lk, x) > 0) then v_dom_hit := true; end if;
            if exists (select 1 from unnest(v_intl) x where strpos(lk, x) > 0) then v_intl_hit := true; end if;
          end if;
          continue when i < a or lk = '';
          if exists (select 1 from unnest(v_kind) x where strpos(lk, x) > 0) then v_any_kind := true; end if;
          if not (lk = any (v_links) or lk = any (v_conn)) then v_all_menu := false; end if;
          foreach s in array v_cur loop
            if v_lines[i] ~* s then v_any_fee := true; end if;
          end loop;
        end loop;
        -- release 393 §3: a run of the clause's lines printed twice back to back holds it (CLAUSE_REPEATED); a line printed again after
        -- other lines (the same condition under another pathway) is not a repeat. A run of connector lines only is not counted.
        v_rep := null;
        select coalesce(array_agg(lower(btrim(v_lines[x])) order by x), '{}'), coalesce(array_agg(lower(btrim(v_lines[x])) = any (v_conn) order by x), '{}')
          into v_cl, v_cn from generate_series(a, z) x where btrim(v_lines[x]) <> '';
        v_m := cardinality(v_cl);
        <<rep>>
        for k in 1 .. v_m / 2 loop
          for j in 1 .. v_m - 2 * k + 1 loop
            if v_cl[j:j + k - 1] = v_cl[j + k:j + 2 * k - 1] and false = any (v_cn[j:j + k - 1]) then
              v_rep := jsonb_build_object('reason', 'CLAUSE_REPEATED', 'back_to_back', true, 'run_lines', k, 'closed_by', v_closed_by, 'start_line', v_s);
              exit rep;
            end if;
          end loop;
        end loop;
        -- release 385 §5 (c), answered (A') in release 393 §3: a footnote mark the university's patterns find in a clause line must have its
        -- explanation line (a line that opens with the same mark) inside the clause; otherwise the clause is held, never cut from its footnote
        v_note := null; v_expl := '{}';
        for i in a .. z loop
          foreach v_fp in array v_fn loop
            v_mk := (regexp_match(btrim(v_lines[i]), '^(' || v_fp || ')', 'i'))[1];
            if nullif(btrim(v_mk), '') is not null then v_expl := v_expl || lower(btrim(v_mk)); end if;
          end loop;
        end loop;
        <<fn>>
        for i in a .. z loop
          continue when btrim(v_lines[i]) = '';
          foreach v_fp in array v_fn loop
            v_rest := btrim(v_lines[i]);
            v_mk := (regexp_match(v_rest, '^(' || v_fp || ')', 'i'))[1];
            if nullif(btrim(v_mk), '') is not null then v_rest := substr(v_rest, length(v_mk) + 1); end if;
            for v_mk in select m[1] from regexp_matches(v_rest, '(' || v_fp || ')', 'gi') m loop
              if nullif(btrim(v_mk), '') is not null and not (lower(btrim(v_mk)) = any (v_expl)) then
                v_note := jsonb_build_object('reason', 'FOOTNOTE_MARK_UNRESOLVED', 'mark', btrim(v_mk), 'line', i, 'closed_by', v_closed_by, 'start_line', v_s);
                exit fn;
              end if;
            end loop;
          end loop;
        end loop;
        v_res := case
          when v_dom_hit then jsonb_build_object('reason', 'AUDIENCE_DOMESTIC', 'closed_by', v_closed_by)
          when v_per_course and not v_intl_hit then jsonb_build_object('reason', 'INTERNATIONAL_NOT_MARKED', 'closed_by', v_closed_by)
          when v_all_menu then jsonb_build_object('reason', 'MENU_NOT_CLAUSE', 'closed_by', v_closed_by)
          when v_any_fee then jsonb_build_object('reason', 'FEE_LINE_NOT_ENTRY', 'closed_by', v_closed_by)
          when not v_any_kind then jsonb_build_object('reason', 'NO_ENTRY_CLAUSE', 'closed_by', v_closed_by, 'lines', z - a + 1)
          when v_rep is not null then v_rep
          when v_note is not null then v_note
          else jsonb_build_object('reason', 'CLAUSE_FOUND', 'start', v_pos[a], 'length', v_pos[z] + length(v_lines[z]) - v_pos[a],
                                  'clause', substr(p_text, v_pos[a], v_pos[z] + length(v_lines[z]) - v_pos[a]),
                                  'lines', (select count(*) from unnest(v_clause) x where x between a and z), 'closed_by', v_closed_by, 'start_line', v_s) end;
      end if;
      if v_res->>'reason' = 'CLAUSE_FOUND' then v_found := v_found || v_res; else v_held := v_held || v_res; end if;
    end loop;
  exception when invalid_regular_expression then return jsonb_build_object('reason', 'RULE_PATTERN_INVALID');
  end;
  -- one clause: exactly one distinct clause over every start; a domestic marking anywhere in the starts' blocks holds the page
  if exists (select 1 from jsonb_array_elements(v_held) h where h->>'reason' = 'AUDIENCE_DOMESTIC') then
    return jsonb_build_object('reason', 'AUDIENCE_DOMESTIC', 'starts', cardinality(v_starts)); end if;
  -- releases 384 §4, 385 §5 (a) and (c) and 393 §3: a heading, a skip line, a back-to-back repeat or an unresolved footnote mark inside any
  -- start's block holds the page; nothing is written
  if exists (select 1 from jsonb_array_elements(v_held) h where h->>'reason' in ('HEADING_INSIDE_BLOCK', 'SKIP_LINE_INSIDE_BLOCK', 'CLAUSE_REPEATED', 'FOOTNOTE_MARK_UNRESOLVED')) then
    return (select h from jsonb_array_elements(v_held) with ordinality t(h, o) where h->>'reason' in ('HEADING_INSIDE_BLOCK', 'SKIP_LINE_INSIDE_BLOCK', 'CLAUSE_REPEATED', 'FOOTNOTE_MARK_UNRESOLVED') order by o limit 1)
           || jsonb_build_object('starts', cardinality(v_starts)); end if;
  if (select count(distinct f->>'clause') from jsonb_array_elements(v_found) f) > 1 then
    return jsonb_build_object('reason', 'CLAUSES_DIFFER', 'starts', cardinality(v_starts), 'clauses', jsonb_array_length(v_found)); end if;
  -- release 385 §5 (b): the same clause printed twice (under two starts, or its text twice on the page) is held, never written once
  if jsonb_array_length(v_found) > 0 then
    v_clause_text := v_found->0->>'clause';
    if jsonb_array_length(v_found) > 1 or (length(p_text) - length(replace(p_text, v_clause_text, ''))) / greatest(length(v_clause_text), 1) > 1 then
      return jsonb_build_object('reason', 'CLAUSE_REPEATED', 'starts', cardinality(v_starts), 'clauses', jsonb_array_length(v_found)); end if;
  end if;
  if jsonb_array_length(v_found) > 0 then return (v_found->0) || jsonb_build_object('starts', cardinality(v_starts)); end if;
  -- nothing found: the first held reason in page order (release 399 §1 (B))
  return coalesce((select h from jsonb_array_elements(v_held) with ordinality t(h, o)
                    order by o
                    limit 1), jsonb_build_object('reason', 'NO_ENTRY_CLAUSE')) || jsonb_build_object('starts', cardinality(v_starts));
end $function$;
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; c record; m jsonb; h jsonb; a jsonb; b jsonb; o jsonb; v_plain text; v_n int := 0; v_found int := 0; v_open int := 0; v_none int := 0; v_u uuid[] := '{}'; v_a int := 0;
  v_no constant jsonb := '["x=(?!)"]'; v_mark constant jsonb := '["[*]+"]'; v_r constant text := chr(13);
  v_map constant jsonb := security.aer_heading_section_mapping_v1('["start=Entry block", "stop=Next block", "or=OR", "kind:prior_qualification=finished school", "skip=score table", "audience=all"]'::jsonb);
begin
  -- (A)
  for c in select * from (values
      (array['You finished school.', '', '', 'OR', 'You worked.'], 'CLAUSE_FOUND', E'You finished school.\r\n\r\n\r\nOR\r\nYou worked.'),
      (array['You finished school.', '', 'You finished school.'], 'CLAUSE_REPEATED', null), (array['You worked.'], 'NO_ENTRY_CLAUSE', null),
      (array['You finished school.', 'score table', 'More.'], 'SKIP_LINE_INSIDE_BLOCK', null), (array['You finished school.*'], 'FOOTNOTE_MARK_UNRESOLVED', null),
      (array['You finished school.*', '* a note'], 'CLAUSE_FOUND', E'You finished school.*\r\n* a note')) v(body, want, words) loop
    v_plain := array_to_string(array['Top', 'Entry block'] || c.body || array['Next block', 'End'], chr(10));
    a := security.entry_clause_locate_v1(replace(v_plain, chr(10), v_r || chr(10)), '[]', '[]', v_map, v_no, v_mark); b := security.s2345_before_v1(v_plain, '[]', '[]', v_map, v_no, v_mark);
    if a->>'reason' is distinct from c.want or b->>'reason' is distinct from c.want or a->>'clause' is distinct from c.words then raise exception '(A) % and %, not %', a, b, c.want; end if;
    if security.entry_clause_locate_v1(v_plain, '[]', '[]', v_map, v_no, v_mark) is distinct from b then raise exception '(A) a page with none reads differently: %', b; end if;
    if security.s2345_before_v1(replace(v_plain, chr(10), v_r || chr(10)), '[]', '[]', v_map, v_no, v_mark)->>'reason' = 'CLAUSE_FOUND' then raise exception '(A) the case was read before this change'; end if;
    v_a := v_a + 1;
  end loop;
  -- (B) and (C)
  for x in select z.*, (strpos(z.txt, v_r) > 0) cr from (select c2.provider_id pid, r.output->>'text' txt, r.output->'headings' heads, row_number() over (partition by c2.provider_id, strpos(r.output->>'text', chr(13)) > 0 order by md5(g.course_id::text)) k
              from pipeline.coverage_course_pages g join catalogue.courses c2 on c2.id = g.course_id and c2.lifecycle_status = 'active' join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
             where g.status = 'bound' and jsonb_typeof(r.output->'headings') = 'array' and jsonb_array_length(r.output->'headings') between 3 and 80) z where z.k <= 8 order by (strpos(z.txt, v_r) > 0) desc, z.k limit 900 loop
    exit when clock_timestamp() > v_t0 + interval '70 seconds';
    v_plain := replace(x.txt, v_r || chr(10), chr(10));
    if strpos(v_plain, v_r) > 0 then v_none := v_none + 1; continue; end if;  -- a carriage return inside a line: not this form
    select jsonb_agg(jsonb_build_object('text', regexp_replace(y->>'text', '[ \r]*\r[ \r]*', ' ', 'g'))) into h from jsonb_array_elements(x.heads) y where btrim(regexp_replace(y->>'text', '\s', ' ', 'g')) <> '';
    m := security.aer_heading_section_mapping_v1(jsonb_build_array('start=' || btrim(h->1->>'text'), 'stop=' || btrim(h->2->>'text'), 'kind:prior_qualification=e', 'audience=all'));
    a := security.entry_clause_locate_v1(x.txt, h, '[]', m, v_no, v_mark); b := security.s2345_before_v1(v_plain, h, '[]', m, v_no, v_mark);
    if a->>'reason' is distinct from b->>'reason' or replace(coalesce(a->>'clause', ''), v_r, '') is distinct from coalesce(b->>'clause', '') then raise exception '(B) % and %', left(a::text, 700), left(b::text, 700); end if;
    if a->>'reason' = 'CLAUSE_FOUND' then
      v_found := v_found + 1;
      if substr(x.txt, (a->>'start')::int, (a->>'length')::int) is distinct from a->>'clause' then raise exception '(B) the clause is not at its place'; end if;
    end if;
    if x.cr then
      o := security.s2345_before_v1(x.txt, h, '[]', m, v_no, v_mark); if o->>'reason' is distinct from a->>'reason' then v_open := v_open + 1; end if;
      v_n := v_n + 1; v_u := v_u || x.pid;
    elsif a is distinct from b then raise exception '(C) a page with none reads differently'; else v_none := v_none + 1; end if;
  end loop;
  if v_n < 60 or v_open < 10 then raise exception 's2345 setup: % pages with carriage returns, % read differently now', v_n, v_open; end if;
  raise exception 'CF-DBTEST-PASSED s2345 in % s: (A) % cases; (B) % stored pages with carriage returns at % universities read as the same page without them, % of them with another answer than before; (C) % pages as before; % clauses, each at its place',
    round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), v_a, v_n, (select count(distinct u) from unnest(v_u) u), v_open, v_none, v_found;
end $t$;
