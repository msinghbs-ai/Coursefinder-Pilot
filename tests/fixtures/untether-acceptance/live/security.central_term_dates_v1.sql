CREATE OR REPLACE FUNCTION security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
 RETURNS TABLE(term text, start_date date, deadline date, quote text)
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- CF-247 s2014/s2018: a central key dates page read with the configured layout: block_heading ({term}, {year}), line_order, separator, the deadline
-- and start labels, and the configured date formats (p_layout.date_formats)
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); bh text := p_layout->>'block_heading'; lo text := p_layout->>'line_order';
  d date; s date; q text; f text[]; v date; lab text; dconf boolean; sconf boolean;
begin
  if p_layout ? 'relative_terms' then  /* CF-247 s2060 */
    return query select * from security.central_term_relative_dates_v1(p_text, p_layout, p_year); return;
  end if;
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or coalesce(bh, '') = '' or strpos(bh, '{term}') = 0
     or lo is null or lo not in ('date_label', 'label_date') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  i := 1;
  while i <= coalesce(cardinality(ln), 0) loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x
     where ln[i] = replace(replace(bh, '{term}', x), '{year}', p_year::text) limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; dconf := false; sconf := false; q := ln[i]; i := i + 1;  -- s2020: a conflict is sticky
    while i <= cardinality(ln) and position(sep in ln[i]) > 0 loop
      f := array(select btrim(x) from unnest(string_to_array(ln[i], sep)) x);
      if cardinality(f) = 2 then
        v := security.config_date_v1(case lo when 'date_label' then f[1] else f[2] end, p_layout->'date_formats');
        lab := lower(case lo when 'date_label' then f[2] else f[1] end);
        if v is not null and lab = dl then if d is not null or dconf then dconf := true; d := null; else d := v; end if; q := q || ' / ' || ln[i];
        elsif v is not null and lab = sl then if s is not null or sconf then sconf := true; s := null; else s := v; end if; q := q || ' / ' || ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if d is not null and s is not null then term := t; start_date := s; deadline := d; quote := q; return next; end if;
  end loop;
end $function$
