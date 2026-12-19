-- CF-247 s2069 Engine-CentralTermMonthOnlyProof (Platform Admin, approved by name in writing 19 Dec 2026; admin #3832, P0 PC-V743-AU53-34 item 4; Admin #3844
-- sequence). A course-section row that prints only a term and a month (no day) can prove the course's intake term in security.course_section_term_proof_v1
-- when, and only when:
--   * the provider's section layout (its own configuration) lists month_formats: PostgreSQL to_char month patterns only ((FM)?Month, MONTH, month, Mon,
--     MON, mon), so no month word is written in code;
--   * the course page's own identity line proves the course's code (the existing identity check, unchanged: a page printing another course's code is
--     refused identity_or_table);
--   * the printed month equals the intake start's month written in one of those formats (a month that is a different month is refused different_start;
--     text that is no month stays unproved_date);
--   * the intake start equals the central dated start of that term (the existing check of the caller, security.d74_deadline_central_proofs_v1,
--     unchanged: a different start is not matched).
-- A row proved this way is marked month_only in the proof. Dated rows read exactly as before (the month path is tried only when the configured date
-- formats prove no date). Without month_formats nothing changes. Past dates stay blank (the caller, unchanged). No day is inferred from a month.
-- Generic engine only: no university, course, code, term, month word or date here.
--   * security.reader_layout_v1 (guarded edit) reads the list role month_format (as month_formats), so a university sets it in its own reader rule
--     intakes.course_section_layout, for example the line month_format=FMMonth.
-- Replaces: the dated-row-only proof of security.course_section_term_proof_v1 (guarded edit); the role list of security.reader_layout_v1 (one list role added)
-- Retires: nothing

do $m$
declare d text;
  a1 text := $o$  c_open text; c_close text; c_id text; c_tab text; v_order text := p_layout->>'row_order';$o$;
  b1 text := $o$  c_open text; c_close text; c_id text; c_tab text; v_order text := p_layout->>'row_order';
  v_month_only boolean := false;  -- CF-247 s2069$o$;
  a2 text := $o$      iso := security.config_date_v1(dtxt, p_layout->'date_formats');
      if iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;$o$;
  b2 text := $o$      iso := security.config_date_v1(dtxt, p_layout->'date_formats');
      v_month_only := false;
      -- CF-247 s2069 Engine-CentralTermMonthOnlyProof: a term and month only, when the layout configures month_formats (to_char month patterns)
      if iso is null and jsonb_typeof(p_layout->'month_formats') = 'array' then
        if exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf where mf !~ '^(FM)?(Month|MONTH|month|Mon|MON|mon)$') then
          return jsonb_build_object('hold', 'invalid_scope'); end if;
        if exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf where lower(btrim(dtxt)) = lower(btrim(to_char(p_start, mf)))) then
          iso := p_start; v_month_only := true;
        elsif exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf, generate_series(1, 12) mo  -- fixed: the months of a year
                       where lower(btrim(dtxt)) = lower(btrim(to_char(make_date(2000, mo, 1), mf)))) then
          return jsonb_build_object('hold', 'different_start');
        end if;
      end if;
      if iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;$o$;
  a3 text := $o$      if not hits ? term then hits := hits || jsonb_build_object(term, jsonb_build_object('term', term, 'line', st + i - 1, 'quote', line)); end if;$o$;
  b3 text := $o$      if not hits ? term then hits := hits || jsonb_build_object(term, jsonb_build_object('term', term, 'line', st + i - 1, 'quote', line)
                                                     || case when v_month_only then jsonb_build_object('month_only', true) else '{}'::jsonb end); end if;  -- CF-247 s2069$o$;
begin
  d := pg_get_functiondef('security.course_section_term_proof_v1(text,jsonb,text,text[],date)'::regprocedure);
  if md5(d) <> '9e14dce3dcd5243875e28441c8adccde' then raise exception 's2069: course_section_term_proof_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 or (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1
     or (length(d) - length(replace(d, a3, ''))) / length(a3) <> 1 then raise exception 's2069: anchors not found once'; end if;
  execute replace(replace(replace(d, a1, b1), a2, b2), a3, b3);
end $m$;

do $m2$
declare d text;
  a1 text := $o$when 'include_level' then 'include_levels' else r end$o$;
  b1 text := $o$when 'include_level' then 'include_levels' when 'month_format' then 'month_formats' else r end$o$;
  a2 text := $o$'relative_offset', 'include_level') group by r$o$;
  b2 text := $o$'relative_offset', 'include_level', 'month_format') group by r$o$;
begin
  d := pg_get_functiondef('security.reader_layout_v1(jsonb)'::regprocedure);
  if md5(d) <> 'dd8c63e3b8790876e3141010b43dfd0a' then raise exception 's2069: reader_layout_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 or (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's2069: layout anchors not found once'; end if;
  execute replace(replace(d, a1, b1), a2, b2);
end $m2$;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.course_section_term_proof_v1(text,jsonb,text,text[],date)'::regprocedure) !~ 's2069 Engine-CentralTermMonthOnlyProof' then
    raise exception 's2069 read-back: no month-only proof'; end if;
  if security.reader_layout_v1('["month_format=FMMonth","term=X"]'::jsonb)->'month_formats' is distinct from '["FMMonth"]'::jsonb then
    raise exception 's2069 read-back: the layout does not read month_format'; end if;
end $rb$;
