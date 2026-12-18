-- CF-247 s2060 Engine-RelativeClosingDate (Platform Admin approval by name, relayed by COORD-S1 release 37, admin #3762).
-- Some universities print international closing dates relative to commencement ("<day> <Month> of the commencing year", "... of the year prior to
-- commencement") beside a dated start table on the same page. central_term_layout read only dated blocks, so no rule could express this.
-- A generic configured layout (all wording is configuration, in the university's intakes.central_term_layout rows):
--   audience_line=<line>            the closing rows are read only after this exact line (the international audience), up to a configured stop line
--   relative_term=<closing label>|<start label>   a term as the closing table prints it and as the start table prints it (the start label is the term)
--   relative_offset=<phrase>|<years>              a relative phrase and its year offset from the start year (0, -1, ...)
--   start_heading=<heading with {year}>           the dated start table on the same stored page
--   include_level=<study level code>              course levels the central rule applies to (none configured: none apply)
--   stop=<line>, deny=<text>                      existing roles: end of the audience block; rows containing the text are never used
-- security.central_term_relative_dates_v1 resolves "<day> <Month>" + (start year + offset) with the configured date formats only when the term has one
-- dated start in the start table for the reporting year and one distinct closing row in the audience block; conflicts give nothing.
-- security.d74_deadline_central_proofs_v1 keeps every protected check: the course's own section proof (a differing course-page date is refused),
-- own-host binding, the intake's own start equal to the printed start (CENTRAL_TERM_MISMATCH), exclude titles (CENTRAL_ALTERNATE_DATES), a date in
-- the past (DEADLINE_PAST_DISPLAY_UNVERIFIED: left blank, Platform Admin), locks. New: in relative mode a course whose level is not configured
-- (include_level; research and honours unless configured) is refused as CENTRAL_LEVEL_NOT_CONFIGURED.
-- Replaces: security.reader_layout_v1(jsonb), security.central_term_dates_v1(text,jsonb,integer), security.d74_deadline_central_proofs_v1(uuid,uuid,integer) (guarded edits)
-- Retires: nothing
create or replace function security.central_term_relative_dates_v1(p_text text, p_layout jsonb, p_year integer)
returns table(term text, start_date date, deadline date, quote text) language plpgsql immutable set search_path to '' as $f$
declare ln text[]; n int; a int; h int; i int; e text; cl text; sl text; sh text; o text; ph text; off int;
  s date; sq text; sconf boolean; dp text; doff int; dq text; dconf boolean; rest text; v date; stops text[]; denies text[];
begin
  if p_text is null or nullif(btrim(p_layout->>'audience_line'), '') is null or strpos(coalesce(p_layout->>'start_heading', ''), '{year}') = 0
     or jsonb_typeof(p_layout->'relative_terms') is distinct from 'array' or jsonb_typeof(p_layout->'relative_offsets') is distinct from 'array'
     or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\\r?\\n') x);
  n := coalesce(cardinality(ln), 0);
  stops := array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_layout->'stop', '[]'::jsonb)) x where btrim(x) <> '');
  denies := array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_layout->'deny', '[]'::jsonb)) x where btrim(x) <> '');
  select min(k) into a from generate_series(1, n) k where lower(ln[k]) = lower(btrim(p_layout->>'audience_line'));
  sh := replace(p_layout->>'start_heading', '{year}', p_year::text);
  select min(k) into h from generate_series(1, n) k where ln[k] = sh;
  if a is null or h is null then return; end if;
  for e in select x from jsonb_array_elements_text(p_layout->'relative_terms') x loop
    cl := btrim(split_part(e, '|', 1)); sl := coalesce(nullif(btrim(split_part(e, '|', 2)), ''), cl);
    if cl = '' then continue; end if;
    -- the start table: one dated start for the term (a conflict is sticky)
    s := null; sq := null; sconf := false; i := h + 1;
    while i <= n and left(ln[i], 1) <> '#' loop
      if left(ln[i], length(sl) + 1) = sl || ' ' then
        v := security.config_date_v1(btrim(substr(ln[i], length(sl) + 2)), p_layout->'date_formats');
        if v is null or (s is not null and s <> v) then sconf := true; elsif s is null then s := v; sq := ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if sconf or s is null or extract(year from s)::int <> p_year then continue; end if;
    -- the audience block: one distinct closing row (date part and offset) for the term
    dp := null; doff := null; dq := null; dconf := false; i := a + 1;
    while i <= n and not (lower(ln[i]) = any (stops)) loop
      if left(ln[i], length(cl) + 1) = cl || ' ' and not exists (select from unnest(denies) d where strpos(lower(ln[i]), d) > 0) then
        rest := btrim(substr(ln[i], length(cl) + 2));
        for o in select x from jsonb_array_elements_text(p_layout->'relative_offsets') x loop
          ph := btrim(split_part(o, '|', 1));
          if ph = '' or btrim(split_part(o, '|', 2)) !~ '^-?[0-9]+$' then continue; end if;
          off := btrim(split_part(o, '|', 2))::int;
          if length(rest) > length(ph) + 1 and lower(right(rest, length(ph) + 1)) = ' ' || lower(ph) then
            if dp is not null and (dp <> btrim(left(rest, length(rest) - length(ph))) or doff <> off) then dconf := true;
            elsif dp is null then dp := btrim(left(rest, length(rest) - length(ph))); doff := off; dq := ln[i]; end if;
          end if;
        end loop;
      end if;
      i := i + 1;
    end loop;
    if dconf or dp is null then continue; end if;
    v := security.config_date_v1(dp || ' ' || (extract(year from s)::int + doff)::text, p_layout->'date_formats');
    if v is null then continue; end if;
    term := sl; start_date := s; deadline := v; quote := dq || ' / ' || sh || ' / ' || sq; return next;
  end loop;
end $f$;
comment on function security.central_term_relative_dates_v1(text, jsonb, integer) is
  'CF-247 s2060: relative international closing dates (configured phrases and year offsets) resolved against the dated start table on the same stored page.';

do $g$
declare d text; n int;
  -- reader_layout_v1: the new roles
  la1 text := $o$'deadline_label', 'start_label', 'block_heading', 'line_order', 'row_order', 'label_split')$o$;
  lb1 text := $o$'deadline_label', 'start_label', 'block_heading', 'line_order', 'row_order', 'label_split', 'audience_line', 'start_heading')$o$;
  la2 text := $o$when 'exclude_title' then 'exclude_title_patterns' else r end, jsonb_agg(v order by o)
      from e where r in ('stop', 'deny', 'term', 'month', 'month_full', 'non_target', 'exclude_title') group by r$o$;
  lb2 text := $o$when 'exclude_title' then 'exclude_title_patterns' when 'relative_term' then 'relative_terms' when 'relative_offset' then 'relative_offsets'
                  when 'include_level' then 'include_levels' else r end, jsonb_agg(v order by o)
      from e where r in ('stop', 'deny', 'term', 'month', 'month_full', 'non_target', 'exclude_title', 'relative_term', 'relative_offset', 'include_level') group by r$o$;
  -- central_term_dates_v1: the relative layout
  ca1 text := $o$begin
  if p_text is null or sep = ''$o$;
  cb1 text := $o$begin
  if p_layout ? 'relative_terms' then  /* CF-247 s2060 */
    return query select * from security.central_term_relative_dates_v1(p_text, p_layout, p_year); return;
  end if;
  if p_text is null or sep = ''$o$;
  -- d74_deadline_central_proofs_v1: course level in relative mode
  da1 text := $o$select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,$o$;
  db1 text := $o$select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               (select l.code from ref.study_levels l where l.id = c.study_level_id) lvl,  /* CF-247 s2060 */$o$;
  da2 text := $o$then 'CENTRAL_ALTERNATE_DATES'
$o$;
  db2 text := $o$then 'CENTRAL_ALTERNATE_DATES'
           when v_cen ? 'relative_terms' and not (coalesce(v_cen->'include_levels', '[]'::jsonb) ? coalesce(j.lvl, '')) then 'CENTRAL_LEVEL_NOT_CONFIGURED'  /* CF-247 s2060 */
$o$;
begin
  d := pg_get_functiondef('security.reader_layout_v1(jsonb)'::regprocedure);
  if md5(d) <> '78802788030b9d87d301b5232dc67e83' then raise exception 's2060: reader_layout_v1 is not the expected body (md5 %)', md5(d); end if;
  select count(*) into n from unnest(array[la1, la2]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 2 then raise exception 's2060: reader_layout_v1 anchors found once: % of 2', n; end if;
  execute replace(replace(d, la1, lb1), la2, lb2);

  d := pg_get_functiondef('security.central_term_dates_v1(text,jsonb,integer)'::regprocedure);
  if md5(d) <> '7ba1511aff4cc95a96ce69220044ba54' then raise exception 's2060: central_term_dates_v1 is not the expected body (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, ca1, ''))) / length(ca1) <> 1 then raise exception 's2060: central_term_dates_v1 anchor'; end if;
  execute replace(d, ca1, cb1);

  d := pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure);
  if md5(d) <> '644dc8ca29f4694f03289206bd13516c' then raise exception 's2060: d74_deadline_central_proofs_v1 is not the expected body (md5 %)', md5(d); end if;
  select count(*) into n from unnest(array[da1, da2]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 2 then raise exception 's2060: d74_deadline_central_proofs_v1 anchors found once: % of 2', n; end if;
  execute replace(replace(d, da1, db1), da2, db2);
end $g$;
