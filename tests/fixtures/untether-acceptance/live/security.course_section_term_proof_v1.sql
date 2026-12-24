CREATE OR REPLACE FUNCTION security.course_section_term_proof_v1(p_text text, p_layout jsonb, p_code text, p_terms text[], p_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- CF-247 s2014 (section-proof.mjs, Admin #3556), s2018: row order and dates from configuration (p_layout.row_order, p_layout.date_formats)
declare
  ln text[]; cl text[]; n int; starts int[]; k int; st int; nx int; en int; card text[]; ccl text[]; ids int[]; tabs int[];
  i int; line text; sep text; f text[]; term text; dtxt text; iso date; hits jsonb; proofs jsonb := '[]'::jsonb;
  c_open text; c_close text; c_id text; c_tab text; v_order text := p_layout->>'row_order';
  v_month_only boolean := false;  -- CF-247 s2069
begin
  if p_text is null or p_layout is null or coalesce(btrim(p_code), '') = '' or p_start is null or coalesce(cardinality(p_terms), 0) = 0
     or v_order is null or v_order not in ('term_date', 'date_term') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  if exists (select from unnest(p_terms) t where not ((p_layout->'terms') ? t) or coalesce(p_layout->'nonTarget', '[]'::jsonb) ? t)
     or (select count(distinct t) from unnest(p_terms) t) <> cardinality(p_terms) then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  c_open := lower(regexp_replace(btrim(p_layout->>'open'), '\s+', ' ', 'g'));
  c_close := lower(regexp_replace(btrim(p_layout->>'close'), '\s+', ' ', 'g'));
  c_id := lower(regexp_replace(btrim(p_layout->>'identity'), '\s+', ' ', 'g'));
  c_tab := lower(regexp_replace(btrim(p_layout->>'table'), '\s+', ' ', 'g'));
  if coalesce(c_open, '') = '' or coalesce(c_close, '') = '' or coalesce(c_id, '') = '' or coalesce(c_tab, '') = '' then return jsonb_build_object('hold', 'invalid_scope'); end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  cl := array(select lower(regexp_replace(x, '\s+', ' ', 'g')) from unnest(ln) x);
  n := cardinality(ln);
  starts := array(select i2 from generate_subscripts(cl, 1) i2 where left(cl[i2], length(c_open)) = c_open order by i2);
  if coalesce(cardinality(starts), 0) = 0 then return jsonb_build_object('hold', 'no_section'); end if;
  for k in 1 .. cardinality(starts) loop
    st := starts[k]; nx := coalesce(starts[k + 1], n + 1);
    select min(i2) into en from generate_subscripts(cl, 1) i2 where i2 > st and i2 < nx and left(cl[i2], length(c_close)) = c_close;
    if en is null then
      if k > 1 and not exists (select from generate_subscripts(cl, 1) i2 where i2 > st and (left(cl[i2], length(c_id)) = c_id or left(cl[i2], length(c_tab)) = c_tab)) then
        continue; end if;
      return jsonb_build_object('hold', 'missing_boundary');
    end if;
    card := ln[st:en - 1]; ccl := cl[st:en - 1];
    if exists (select from unnest(ccl) l, jsonb_array_elements_text(coalesce(p_layout->'deny', '[]'::jsonb)) d
               where position(lower(regexp_replace(btrim(d), '\s+', ' ', 'g')) in l) > 0) then return jsonb_build_object('hold', 'contradiction'); end if;
    ids := array(select i2 from generate_subscripts(ccl, 1) i2 where ccl[i2] = c_id);
    tabs := array(select i2 from generate_subscripts(ccl, 1) i2 where left(ccl[i2], length(c_tab)) = c_tab);
    if cardinality(ids) <> 1 or cardinality(tabs) <> 1 or card[ids[1] + 1] is distinct from p_code or tabs[1] >= ids[1] then
      return jsonb_build_object('hold', 'identity_or_table'); end if;
    hits := '{}'::jsonb;
    for i in tabs[1] + 1 .. ids[1] - 1 loop
      line := card[i];
      exit when exists (select from jsonb_array_elements_text(coalesce(p_layout->'stop', '[]'::jsonb)) s where lower(regexp_replace(btrim(s), '\s+', ' ', 'g')) = ccl[i]);
      continue when line = '';
      sep := null;
      select s into sep from jsonb_array_elements_text(coalesce(p_layout->'separators', '[]'::jsonb)) s where position(s in line) > 0 limit 1;
      if sep is null then return jsonb_build_object('hold', 'unknown_row'); end if;
      f := array(select btrim(x) from unnest(string_to_array(line, sep)) x);
      if cardinality(f) <> 2 then return jsonb_build_object('hold', 'unknown_row'); end if;
      term := case v_order when 'term_date' then f[1] else f[2] end;
      dtxt := case v_order when 'term_date' then f[2] else f[1] end;
      if not ((p_layout->'terms') ? term) then return jsonb_build_object('hold', 'unknown_row'); end if;
      continue when not (term = any (p_terms));
      iso := security.config_date_v1(dtxt, p_layout->'date_formats');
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
      if iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;
      if iso <> p_start then return jsonb_build_object('hold', 'different_start'); end if;
      if not hits ? term then hits := hits || jsonb_build_object(term, jsonb_build_object('term', term, 'line', st + i - 1, 'quote', line)
                                                     || case when v_month_only then jsonb_build_object('month_only', true) else '{}'::jsonb end); end if;  -- CF-247 s2069
    end loop;
    if (select count(*) from jsonb_object_keys(hits)) <> cardinality(p_terms) then return jsonb_build_object('hold', 'missing_term'); end if;
    proofs := proofs || jsonb_build_array(jsonb_build_object('section', ln[st], 'code', p_code,
      'rows', (select jsonb_agg(v order by (v->>'line')::int) from jsonb_each(hits) x(k2, v))));
  end loop;
  if jsonb_array_length(proofs) = 1 then return jsonb_build_object('hold', null, 'proof', proofs->0); end if;
  return jsonb_build_object('hold', 'ambiguous_section');
end $function$
