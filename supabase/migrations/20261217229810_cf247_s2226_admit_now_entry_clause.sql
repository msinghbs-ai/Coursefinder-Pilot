-- CF-247 s2226 AdmitNow-Field-AcademicEntry run 1, widened (COORD-S1 release 380 §2; approved name B6; release 354 §1). General engine; no
-- university, course, address, code, heading, word list, pattern or amount here: every phrase comes from the university's own configuration.
--   * Scope: any named course whose bound own page prints its own entry clause. COORD-S1 names the courses; the writer finds the clause.
--   * security.entry_clause_locate_v1(text, headings, links, mapping, currency): pure. In a page text reading it finds the university's entry
--     block from its aer.heading_sections value (parsed by the live security.aer_heading_section_mapping_v1). Every line equal to a start
--     heading (or opening with a start_prefix, which is kept as the clause's first line) opens a block, up to the first line that is a stop
--     heading or one of the page's own headings (so an in-page menu that repeats the start heading gives an empty or menu block, and the real
--     block is still read: release 381 §3, Victoria). In a block, skip lines (an English line, a credit rule, a "does not guarantee" note)
--     before the clause are set aside and the clause ends before the next one. The clause is the block's lines, whole (a footnote mark
--     printed in a line stays), as one span of the page text (or/and connector lines at either end set aside), so it re-slices character for
--     character. Exactly one distinct clause over all starts is kept; two different ones are CLAUSES_DIFFER. The s2034 / s2036 markers count
--     in the clause's lines and marker_lines lines before its start: a domestic_marker holds the page (AUDIENCE_DOMESTIC, release 381 §2);
--     audience=per_course needs an international_marker (INTERNATIONAL_NOT_MARKED). Held, by name:
--       NO_ENTRY_SECTION_RULE (no start, or no prior_qualification phrase, in the value), AUDIENCE_DOMESTIC (audience=domestic, or a
--       domestic marker), NO_START_HEADING, START_NOT_UNIQUE (boundaries=unique and a start printed twice), BLOCK_NOT_CLOSED (no closing
--       line before the text ends: nothing is cut at a guessed length), BLOCK_OVER_MAX_LINES (a max_lines value the block passes), NO_ENTRY_CLAUSE (no lines, or
--       none holding a prior_qualification phrase: an English line only, a credit or recognition rule the university marks skip),
--       MENU_NOT_CLAUSE (every line is a link text of the page: a menu), FEE_LINE_NOT_ENTRY (a line carries an amount by the university's
--       fees.currency_patterns), RULE_PATTERN_INVALID (a configured pattern does not compile).
--     Refusals inside the block (COORD-S1 releases 384 §4 and 385 §5; narrowing inside B6, no line is ever joined):
--       HEADING_INSIDE_BLOCK (the value names stop headings and another page heading is met once the block holds a line that is not a link
--       text, connector or skip line: the block closes only on a stop heading, so a condition under a later heading is never cut off; a
--       heading before any such line still closes an empty or menu block), SKIP_LINE_INSIDE_BLOCK (a skip line after the clause has begun is
--       followed by a further line), CLAUSE_REPEATED (the clause printed twice: under two starts, or its text twice on the page),
--       CURRENCY_RULE_NOT_SET (no fees.currency_patterns value for the university: a fee line cannot be told apart, so a gap, never a pass).
--       CLAUSE_REPEATED also holds a clause in which a run of lines is printed twice back to back (release 393 §3); one line printed again
--       under a different pathway is not a repeat. FOOTNOTE_RULE_NOT_SET (no aer.clause_footnote_mark_patterns value for the university: a
--       gap, as with currency) and FOOTNOTE_MARK_UNRESOLVED (a mark the university's patterns find inside the clause whose explanation line, a
--       line that opens with the same mark, is not in the clause: release 385 §5 (c), answered (A') in release 393 §3). The mark patterns
--       come only from that key; none is written here. A heading, skip line, repeat or footnote held under any start holds the whole page.
--   * The rule key aer.clause_footnote_mark_patterns is registered here (regex_list, per university or country) with NO value.
--     S3-FieldConfig sets the values through security.reader_rule_set_v1 (configuration, RULE 0 §2).
--   * security.admit_now_entry_clause_proofs_v1(courses): one row per named course, ROW_VERIFIED or the named reason. The course is active,
--     has no live entry row, no entry lock and no pending course_entry_clause item; its page is bound to a retained own-host copy; identity on
--     that copy names exactly this course (security.stored_copy_identity_v1, as the description writer; a copy printed under another course's
--     code names no course or the other one, so it is held IDENTITY_NOT_THIS_COURSE: release 381 §2); a complete page_text_v1 reading of the
--     same bytes; then the locator.
--   * security.admit_now_entry_clause_v1(courses, reason): service role only, at most admit_now.entry_courses_per_call courses (G2, new).
--     Each verified course goes through the unchanged security.course_entry_clause_submit_v1 (s2226: re-slice, GOLD2 on the copy,
--     international offering, online only, other live rows; receipt with the row after; reverse security.course_entry_row_withdraw_v1;
--     published). Then both consumer feeds are read back (read only): item.entry.requirements_note in website v2 and v3 equals the clause
--     (white space runs as one space): `matched`, `lag` (empty) or `not_in_feed`; a feed showing other text stops the whole call and nothing
--     is kept. No job, no schedule, no switch. Nothing is written by this migration.
-- G3 untouched: the consumer functions are only called to read back. Nothing dropped or deleted. No table. No temporary objects. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2226-admit-now-entry-clause-contract.spec.mjs; rolled-back database test supabase/tests/s2226_admit_now_entry_clause.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  -- security.course_entry_clause_submit_v1 comes from 20261217229800 in the same release; plpgsql resolves it when the writer runs
  if to_regprocedure('security.aer_heading_section_mapping_v1(jsonb)') is null
     or to_regprocedure('security.reader_rule_v1(uuid,text,text,jsonb)') is null
     or to_regprocedure('security.stored_copy_identity_v1(uuid,uuid)') is null
     or to_regprocedure('security.page_text_complete_v1(uuid,text)') is null
     or to_regprocedure('security.provider_page_host_v1(uuid,text)') is null
     or to_regprocedure('public.website_v2_course(text)') is null
     or to_regprocedure('public.website_v3_course(text)') is null then
    raise exception 's2226 entry pre-flight: a function this writer calls is missing';
  end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'clause_footnote_mark_patterns')
     or exists (select 1 from pipeline.reader_rules_country r where r.field = 'aer' and r.rule_key = 'clause_footnote_mark_patterns') then
    raise exception 's2226 entry pre-flight: a value for aer.clause_footnote_mark_patterns already exists; this change registers the key with no value';
  end if;
  if to_regprocedure('security.admit_now_entry_clause_v1(uuid[],text)') is not null then
    raise exception 's2226 entry pre-flight: security.admit_now_entry_clause_v1 already exists';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'admit_now.entry_courses_per_call', 'Admit now entry clauses: courses in one call',
        'The most courses one call of the Admit now entry clause writer takes. A longer list is sent in several calls.',
        'number', '50'::jsonb, '1', '500', 'courses', 628, 'Entry requirements', 'security.admit_now_entry_clause_v1',
        'CF-247 s2226 AdmitNow-Field-AcademicEntry widened (COORD-S1 release 380 §2)')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('aer', 'clause_footnote_mark_patterns', 'Entry clause: footnote marks',
        'Regular expressions (case ignored) that match only a footnote mark as the university prints it in an entry clause (for example a star or a raised number after a word). A line that opens with a mark is that mark''s explanation. The entry clause writer holds a clause that carries a mark whose explanation line is not inside the clause, so a condition printed in a footnote is never cut off. Set per university or per country; with no value the writer holds every clause at the university (a gap, never a pass).',
        'regex_list', null, 0, 'patterns', 'security.entry_clause_locate_v1 (s2226 Admit now entry clause writer)', true, 91,
        'CF-247 s2226 AdmitNow-Field-AcademicEntry (COORD-S1 release 393 §3, answer (A'') to release 385 §5 (c))')
on conflict do nothing;

create or replace function security.entry_clause_locate_v1(p_text text, p_headings jsonb, p_links jsonb, p_mapping jsonb, p_currency jsonb, p_footnote jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $f$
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
  -- nothing found: the most telling reason among the starts' blocks
  return coalesce((select h from jsonb_array_elements(v_held) with ordinality t(h, o)
                    order by array_position(array['FEE_LINE_NOT_ENTRY', 'INTERNATIONAL_NOT_MARKED', 'BLOCK_OVER_MAX_LINES', 'BLOCK_NOT_CLOSED', 'NO_ENTRY_CLAUSE', 'MENU_NOT_CLAUSE'], h->>'reason'), o
                    limit 1), jsonb_build_object('reason', 'NO_ENTRY_CLAUSE')) || jsonb_build_object('starts', cardinality(v_starts));
end $f$;

comment on function security.entry_clause_locate_v1(text, jsonb, jsonb, jsonb, jsonb, jsonb) is
  'CF-247 s2226: finds a course''s own entry clause in a page text reading from the university''s aer.heading_sections value (start, stop, page headings, skip, prior_qualification phrases, connectors, max_lines, boundaries, audience), its fees.currency_patterns and its aer.clause_footnote_mark_patterns; whole lines, one span; or the named reason it is held. Pure.';

create or replace function security.admit_now_entry_clause_proofs_v1(p_courses uuid[])
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, clause_length integer, clause text,
               reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $f$
declare r record; v_ident jsonb; v_job uuid; v_out jsonb; v_loc jsonb; v_reason text;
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
      when exists (select 1 from catalogue.course_entry_requirements q where q.course_id = r.id and q.status = 'active') then 'ENTRY_ALREADY_LIVE'
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.id and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.id and i.field_code = 'course_entry_clause' and i.status = 'pending') then 'LAYER4_PENDING'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' then 'RETAINED_HASH_MISMATCH'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.stored_copy_identity_v1(r.pid, r.ev) i;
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
      v_loc := security.entry_clause_locate_v1(v_out->>'text', v_out->'headings', v_out->'links',
                                               security.aer_heading_section_mapping_v1(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)),
                                               security.reader_rule_v1(r.pid, 'fees', 'currency_patterns', null),
                                               security.reader_rule_v1(r.pid, 'aer', 'clause_footnote_mark_patterns', null));
      v_reason := case when v_loc->>'reason' = 'CLAUSE_FOUND' then 'ROW_VERIFIED' else v_loc->>'reason' end;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; job_id := v_job; url := r.source_url;
    start_at := (v_loc->>'start')::int; clause_length := (v_loc->>'length')::int; clause := v_loc->>'clause'; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_loc is not null then v_loc - 'clause' end;
    return next;
  end loop;
end $f$;

comment on function security.admit_now_entry_clause_proofs_v1(uuid[]) is
  'CF-247 s2226: proofs for the Admit now entry clause writer, one row per named course: ROW_VERIFIED (with the clause, its start and length on the page text reading) or the named reason it is held.';

create or replace function security.admit_now_entry_clause_v1(p_courses uuid[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $f$
declare
  item record; c catalogue.courses%rowtype; v_res jsonb; v_disp text; v_msg text; v2 jsonb; v3 jsonb; v_c2 text; v_c3 text; v_want text;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
  v_rows jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb; v_done uuid[] := '{}';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then
    raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023';
  end if;
  for item in select * from security.admit_now_entry_clause_proofs_v1(p_courses) loop
    v_disp := item.reason; v_res := null; v_msg := null;
    if v_disp = 'ROW_VERIFIED' then
      begin
        v_res := security.course_entry_clause_submit_v1(item.course_id, item.evidence_id, item.start_at, item.clause_length, item.clause, btrim(p_reason), false);
        v_disp := case when v_res->>'outcome' = 'written' then 'ADMITTED' when v_res->>'outcome' = 'layer4' then 'LAYER4_' || coalesce(v_res->>'why', 'ITEM')
                       when v_res->>'outcome' = 'already' then 'ALREADY' else coalesce(v_res->>'held', 'NOT_WRITTEN') end;
        if v_disp = 'ADMITTED' then v_done := v_done || item.course_id; end if;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := 'WRITE_REFUSED'; v_res := null;
      end;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'evidence_id', item.evidence_id,
                                           'reading', item.job_id, 'detail', case when v_disp = 'WRITE_REFUSED' then to_jsonb(left(v_msg, 300)) else item.detail end,  -- fixed: display width of a refusal message
                                           'row_id', v_res->>'row_id', 'receipt_id', v_res->>'receipt_id', 'basis', v_res->>'basis', 'review_item_id', v_res->>'review_item_id',
                                           'chars', case when v_disp = 'ADMITTED' then item.clause_length end);
  end loop;
  -- both consumer feeds read back (read only); a feed showing other text stops the whole call, so nothing is kept
  for c in select * from catalogue.courses x where x.id = any (v_done) loop
    select regexp_replace(btrim(q.description), '[[:space:]]+', ' ', 'g') into v_want from catalogue.course_entry_requirements q
     where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' = 's2226' order by q.created_at desc limit 1;
    begin v2 := public.website_v2_course(c.stable_key); exception when others then v2 := null; end;
    begin v3 := public.website_v3_course(c.stable_key); exception when others then v3 := null; end;
    v_c2 := case when v2 is null then 'error' when v2 ? 'error' then 'not_in_feed'
                 when regexp_replace(btrim(coalesce(v2->'item'->'entry'->>'requirements_note', '')), '[[:space:]]+', ' ', 'g') = v_want then 'matched'
                 when nullif(btrim(v2->'item'->'entry'->>'requirements_note'), '') is null then 'lag' else 'mismatch' end;
    v_c3 := case when v3 is null then 'error' when v3 ? 'error' then 'not_in_feed'
                 when regexp_replace(btrim(coalesce(v3->'item'->'entry'->>'requirements_note', '')), '[[:space:]]+', ' ', 'g') = v_want then 'matched'
                 when nullif(btrim(v3->'item'->'entry'->>'requirements_note'), '') is null then 'lag' else 'mismatch' end;
    if 'mismatch' in (v_c2, v_c3) then
      raise exception 'aentry:CONSUMER_MISMATCH: a feed shows other entry text for course % after the write (v2 %, v3 %); nothing was kept', c.id, v_c2, v_c3;
    end if;
    v_rows := (select jsonb_agg(case when r->>'course_id' = c.id::text then r || jsonb_build_object('consumer_v2', v_c2, 'consumer_v3', v_c3) else r end)
                 from jsonb_array_elements(v_rows) r);
  end loop;
  return jsonb_build_object('route', 'security.admit_now_entry_clause_v1', 'counts', v_counts, 'admitted', coalesce((v_counts->>'ADMITTED')::int, 0), 'rows', v_rows);
end $f$;

comment on function security.admit_now_entry_clause_v1(uuid[], text) is
  'CF-247 s2226 AdmitNow-Field-AcademicEntry widened (COORD-S1 release 380 §2): for each named course, the entry clause its own bound page prints (identity, complete page text, the university''s aer.heading_sections) goes through security.course_entry_clause_submit_v1 (receipt, reverse, publish); both feeds read back. Service role only.';

revoke all on function security.entry_clause_locate_v1(text, jsonb, jsonb, jsonb, jsonb, jsonb) from public, anon, authenticated;
revoke all on function security.admit_now_entry_clause_proofs_v1(uuid[]) from public, anon, authenticated;
revoke all on function security.admit_now_entry_clause_v1(uuid[], text) from public, anon, authenticated;
grant execute on function security.entry_clause_locate_v1(text, jsonb, jsonb, jsonb, jsonb, jsonb) to service_role;
grant execute on function security.admit_now_entry_clause_proofs_v1(uuid[]) to service_role;
grant execute on function security.admit_now_entry_clause_v1(uuid[], text) to service_role;

do $rb$
begin
  if has_function_privilege('anon', 'security.admit_now_entry_clause_v1(uuid[],text)', 'execute')
     or has_function_privilege('authenticated', 'security.admit_now_entry_clause_v1(uuid[],text)', 'execute') then
    raise exception 's2226 entry read-back: the writer is open'; end if;
  if (security.entry_clause_locate_v1(E'h\nS\nL1\nT', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '["ZZZ=ZZ[$]"]', '["[*]"]')->>'clause') is distinct from 'L1' then
    raise exception 's2226 entry read-back: the locator does not cut the block between its start and the next heading'; end if;
  if (security.entry_clause_locate_v1(E'h\nS\nL1\nT', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '[]', '["[*]"]')->>'reason') is distinct from 'CURRENCY_RULE_NOT_SET' then
    raise exception 's2226 entry read-back: a clause passes with no currency rule'; end if;
  if (security.entry_clause_locate_v1(E'S\nL1\nT\nL2\nX', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"stop":["x"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '["ZZZ=ZZ[$]"]', '["[*]"]')->>'reason') is distinct from 'HEADING_INSIDE_BLOCK' then
    raise exception 's2226 entry read-back: a heading inside a block with stop headings does not hold the page'; end if;
  if (security.entry_clause_locate_v1(E'h\nS\nL1\nT', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '["ZZZ=ZZ[$]"]', '[]')->>'reason') is distinct from 'FOOTNOTE_RULE_NOT_SET' then
    raise exception 's2226 entry read-back: a clause passes with no footnote mark rule'; end if;
  if (security.entry_clause_locate_v1(E'S\nL1 a*\nT\n* note', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '["ZZZ=ZZ[$]"]', '["[*]"]')->>'reason') is distinct from 'FOOTNOTE_MARK_UNRESOLVED' then
    raise exception 's2226 entry read-back: a footnote mark explained outside the clause does not hold it'; end if;
  if (security.entry_clause_locate_v1(E'S\nL1 a\nL2 b\nL1 a\nL2 b\nT', '[{"text":"T"}]', '[]', '{"section":{"start":["s"],"kinds":[{"kind":"prior_qualification","contains":["l1"]}]}}', '["ZZZ=ZZ[$]"]', '["[*]"]')->>'reason') is distinct from 'CLAUSE_REPEATED' then
    raise exception 's2226 entry read-back: a run of lines printed twice back to back does not hold the clause'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'clause_footnote_mark_patterns' and k.value_kind = 'regex_list' and k.shown)
     or exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'clause_footnote_mark_patterns') then
    raise exception 's2226 entry read-back: the footnote key is not registered as written, or holds a value'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'admit_now.entry_courses_per_call') then
    raise exception 's2226 entry read-back: the setting is missing'; end if;
end $rb$;
