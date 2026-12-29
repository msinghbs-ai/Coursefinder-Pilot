-- CF-247 s2265 Deadline-BlockRouteAudienceStop (approved by name by COORD-S1 under item 2, release 434 section 1; general engine change, no screen, no frozen API).
-- security.central_term_dates_v1 reads a central key-dates page by one of two routes. The relative route reads closing dates only from the configured
-- audience_line to the stop line. The block route ignored both keys, so a block for other applicants after the stop line could give, or contradict, the
-- closing date (S1-Acceptance, 29 Dec 19:57; the reader container's copy has the same fault, Pilot #2655).
--   Change: the block route starts after the first audience_line and ends before the first stop line after it. An audience_line that is configured and not
--   printed reads nothing. With neither key configured (every layout switched on today) the whole page is read, as before.
--   The same change is made in the container's operation (op-central-deadline.ts); it takes effect with the next reader build.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the page range the block route of security.central_term_dates_v1 reads
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2265-deadline-block-route-audience-contract.spec.mjs; rolled-back database test supabase/tests/s2265_deadline_block_route_audience.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.central_term_dates_v1(text,jsonb,integer)'::regprocedure) is distinct from '81a8af9b7b58da2afe7db39aea837839' then
    raise exception 's2265 pre-flight: security.central_term_dates_v1 is not the live definition this change replaces'; end if;
end $pre$;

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
  n int; al text := lower(btrim(coalesce(p_layout->>'audience_line', '')));  -- CF-247 s2265
begin
  if p_layout ? 'relative_terms' then  /* CF-247 s2060 */
    return query select * from security.central_term_relative_dates_v1(p_text, p_layout, p_year); return;
  end if;
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or coalesce(bh, '') = '' or strpos(bh, '{term}') = 0
     or lo is null or lo not in ('date_label', 'label_date') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  -- CF-247 s2265 Deadline-BlockRouteAudienceStop (release 434 s1): the block route keeps to the configured part of the page, as the relative route does: from the
  -- first audience_line (none printed: nothing is read) to the first stop line after it. With neither key configured the whole page is read, as before
  n := coalesce(cardinality(ln), 0); i := 1;
  if al <> '' then
    select min(k) + 1 into i from generate_series(1, n) k where lower(ln[k]) = al;
    if i is null then return; end if;
  end if;
  n := coalesce((select min(k) - 1 from generate_series(i, n) k join jsonb_array_elements_text(coalesce(p_layout->'stop', '[]'::jsonb)) x on btrim(x) <> '' and lower(ln[k]) = lower(btrim(x))), n);
  while i <= n loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x
     where ln[i] = replace(replace(bh, '{term}', x), '{year}', p_year::text) limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; dconf := false; sconf := false; q := ln[i]; i := i + 1;  -- s2020: a conflict is sticky
    while i <= n and position(sep in ln[i]) > 0 loop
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
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.central_term_dates_v1(text,jsonb,integer)'::regprocedure) is distinct from 'b023a93ce0e1abbbbb156ff7ab7d27b8' then
    raise exception 's2265 read-back: security.central_term_dates_v1 is not the definition of this change'; end if;
end $post$;
