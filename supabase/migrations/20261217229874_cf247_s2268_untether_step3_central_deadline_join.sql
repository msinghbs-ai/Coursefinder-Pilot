-- CF-247 s2268 Untether-Cutover step 3, reading family central_deadline_join (COORD-S1 releases 320 section 3, 430 section 3 and 436; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). It goes after s2267 (the store and its lists by operation) and after s2265 (the same reading function). Generic
-- engine: no country, university, address, course code, word, amount or date is written here.
--   A university's central key dates page is read by one database function of its text, security.central_term_dates_v1 (both layouts: the labelled block and
--   the relative one). The route stands at its head, so its caller security.d74_deadline_central_proofs_v1, with every check it makes, is not touched:
--   (1) security.central_term_dates_v1: takes the stored signed answer where the pointer says core for exactly this text, year and layout; in every other case
--       today's reading runs as before. It reads two tables now, so it is stable, no longer immutable (no index or generated column uses it).
--   (2) security.untether_central_deadline_join_ref_v1, _shape_v1, _requests_v1: what one reading is proved on, the answer's dated terms, and the reading of
--       the newest stored copy of the university's configured central page for each year its starts have.
--   (3) one line for this operation in each of the four lists of s2267.
--   The join of the dated terms to a course's start stays where it is, in the caller. This migration switches nothing: the pointer table is empty for this
--   operation. The switch is security.untether_cutover_switch_v1, run by S1-Build on S1-Acceptance's PASS, and only for answers of the reader build that
--   carries the operation change of s2265; security.untether_cutover_rollback_v1 is the way back.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects.
-- Replaces: security.central_term_dates_v1 (route in front of the same reading); security.untether_op_version_v1, _cases_v1, _shape_v1, _reads_rows_v1 (one line each)
-- Retires: nothing (today's reading stays as the old route)
-- Guards: tests/uat/cf-247-s2268-untether-step3-central-deadline-join-contract.spec.mjs; rolled-back database test supabase/tests/s2268_untether_step3_central_deadline_join.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare v_f text; v_md5 text;
begin
  if to_regprocedure('security.untether_op_reading_v1(text,jsonb)') is null then raise exception 's2268 pre-flight: the reading by operation of s2267 is not in place'; end if;
  for v_f, v_md5 in select * from (values
    ('security.central_term_dates_v1(text,jsonb,integer)', 'b023a93ce0e1abbbbb156ff7ab7d27b8'),
    ('security.untether_op_version_v1(text)', '80941200c17335ca122faeaac0034fa9'),
    ('security.untether_op_cases_v1(text,uuid)', 'f3d36fe8f5cadcb86b7d3a4f8b1a9675'),
    ('security.untether_op_shape_v1(text,jsonb)', 'c17d6336caaf6a7c7ca9ffffcc7b78bf'),
    ('security.untether_op_reads_rows_v1(text,jsonb)', 'd33121aad49fdc1db289559bbd9ac09e')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = v_f::regprocedure) is distinct from v_md5 then
      raise exception 's2268 pre-flight: % is not the definition this change replaces', v_f; end if;
  end loop;
end $pre$;

create or replace function security.untether_central_deadline_join_ref_v1(p_text text, p_layout jsonb, p_year integer)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the central page's text, the intake year asked for and the layout with its date formats
  select jsonb_build_object('kind', 'central_page_year', 'key', encode(sha256(convert_to(q.copy || ':' || q.reg, 'UTF8')), 'hex'), 'registration', q.reg, 'copy', q.copy,
                            'rules', encode(sha256(convert_to(p_layout::text, 'UTF8')), 'hex'))
    from (select encode(sha256(convert_to(p_text, 'UTF8')), 'hex') copy, encode(sha256(convert_to(jsonb_build_object('year', p_year)::text, 'UTF8')), 'hex') reg) q
   where p_text is not null and p_layout is not null and p_year is not null
$function$;
comment on function security.untether_central_deadline_join_ref_v1(text, jsonb, integer) is 'CF-247 s2268: the pointer subject and the digests one central page reading is proved on.';

create or replace function security.untether_central_deadline_join_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the dated terms as security.central_term_dates_v1 returns them, in page order; an answer whose terms do not all point at printed lines gives null
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}')
    else (select case when count(*) = 0 or bool_or(w.v ->> 'term' is null or w.v ->> 'start_date' is null or w.v ->> 'deadline' is null or w.v ->> 'quote' is null
                              or 3 <> (select count(*) from jsonb_each_text(w.v -> 'spans') e where exists (select 1 from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = e.value))) then null  -- fixed: heading, closing date and start line
                      else jsonb_build_object('hold', null, 'dated', jsonb_agg(w.v - 'spans' order by w.o)) end
            from jsonb_array_elements(p_answer #> '{result,dated}') with ordinality w(v, o)) end
$function$;
comment on function security.untether_central_deadline_join_shape_v1(jsonb) is 'CF-247 s2268: a central_deadline_join answer as the dated terms its caller reads; it parses and fills nothing.';

create or replace function security.untether_central_deadline_join_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the central page as security.d74_deadline_central_proofs_v1 chooses it (the newest stored own-host copy of a configured address, its own signed text),
  -- once for each intake year of the university's dated starts; today = today's reading of it
  with k as materialized (
    select f.fmt, security.reader_layout_v1(l.raw) || jsonb_build_object('date_formats', f.fmt) lay, pg.pages,
           jsonb_strip_nulls(jsonb_build_object('intakes.central_term_layout', l.raw, 'intakes.date_formats', f.fmt,
             'all.month_names', security.reader_rule_v1(p_provider, 'all', 'month_names', null), 'all.month_abbreviations', security.reader_rule_v1(p_provider, 'all', 'month_abbreviations', null),
             'all.day_ordinal_suffixes', security.reader_rule_v1(p_provider, 'all', 'day_ordinal_suffixes', null))) keys
      from (select security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb) raw) l
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) fmt) f
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb) pages) pg
     where security.reader_layout_v1(l.raw) <> '{}'::jsonb and jsonb_typeof(f.fmt) = 'array' and jsonb_typeof(pg.pages) = 'array'),
  cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from k join pipeline.evidence_artifacts e on e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     where exists (select from jsonb_array_elements_text(k.pages) p where e.source_url ~ p)),
  page as materialized (
    select c.id, t.output ->> 'text' printed from cand c
      join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
     where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output ->> 'text', '') is not null
     order by c.captured_at desc nulls last, t.recorded_at desc limit 1),
  y as (select distinct i.intake_year yr from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
         where c.provider_id = p_provider and c.lifecycle_status = 'active' and i.status = 'active' and i.start_date is not null and i.intake_year is not null)
  select page.id, null::uuid, page.printed, k.keys, jsonb_build_object('year', y.yr), security.untether_central_deadline_join_ref_v1(page.printed, k.lay, y.yr),
         (select case when count(*) = 0 then jsonb_build_object('hold', 'no_dated_terms') else jsonb_build_object('hold', null, 'dated', jsonb_agg(to_jsonb(d) - 'o' order by d.o)) end
            from security.central_term_dates_v1(page.printed, k.lay, y.yr) with ordinality d(term, start_date, deadline, quote, o))
    from page cross join k cross join y
$function$;
comment on function security.untether_central_deadline_join_requests_v1(uuid) is 'CF-247 s2268: the central page readings of one university as the closing-date join asks for them, with today''s reading of the same text. Reads only.';

create or replace function security.untether_op_version_v1(p_operation text)
returns integer language sql immutable set search_path to ''
as $function$
  -- the reading operations whose old reader is a database function and whose signed answers are stored, with the version asked for; null for any other
  select case p_operation when 'term_date_join' then 1 when 'term_row_deadline' then 1 when 'central_deadline_join' then 1 end
$function$;

create or replace function security.untether_op_cases_v1(p_operation text, p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
begin
  case p_operation
    when 'term_date_join' then return query select * from security.untether_term_date_join_requests_v1(p_provider);
    when 'term_row_deadline' then return query select * from security.untether_term_row_deadline_requests_v1(p_provider);
    when 'central_deadline_join' then return query select * from security.untether_central_deadline_join_requests_v1(p_provider);
    else raise exception 'INVALID_INPUT: no request builder for this operation' using errcode = '22023';
  end case;
end $function$;

create or replace function security.untether_op_shape_v1(p_operation text, p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  select case p_operation when 'term_date_join' then security.untether_term_date_join_shape_v1(p_answer)
                          when 'term_row_deadline' then security.untether_term_row_deadline_shape_v1(p_answer)
                          when 'central_deadline_join' then security.untether_central_deadline_join_shape_v1(p_answer) end
$function$;

create or replace function security.untether_op_reads_rows_v1(p_operation text, p_reading jsonb)
returns boolean language sql immutable set search_path to ''
as $function$
  -- release 321 section 2: only a reading that read its rows may be switched; a hold stays on today's reader
  select coalesce(case p_operation when 'term_date_join' then jsonb_typeof(p_reading -> 'proof') = 'object'
                                   when 'term_row_deadline' then jsonb_typeof(p_reading -> 'hold') = 'null' and jsonb_typeof(p_reading -> 'rows') = 'array'
                                   when 'central_deadline_join' then jsonb_typeof(p_reading -> 'dated') = 'array' end, false)
$function$;

CREATE OR REPLACE FUNCTION security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
 RETURNS TABLE(term text, start_date date, deadline date, quote text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
-- CF-247 s2014/s2018: a central key dates page read with the configured layout: block_heading ({term}, {year}), line_order, separator, the deadline
-- and start labels, and the configured date formats (p_layout.date_formats)
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); bh text := p_layout->>'block_heading'; lo text := p_layout->>'line_order';
  d date; s date; q text; f text[]; v date; lab text; dconf boolean; sconf boolean;
  n int; al text := lower(btrim(coalesce(p_layout->>'audience_line', '')));  -- CF-247 s2265
  v_core jsonb;  -- CF-247 s2268
begin
  -- CF-247 s2268 Untether-Cutover step 3: where the pointer for exactly this text, year and layout says core (proved on the confirmed reader build), the
  -- reader container's signed answer is the reading, both layouts alike. In every other case, and with no core pointer at all, today's reading below runs
  if exists (select from pipeline.untether_read_pointers p where p.operation = 'central_deadline_join' and p.route = 'core') then
    v_core := security.untether_op_reading_v1('central_deadline_join', security.untether_central_deadline_join_ref_v1(p_text, p_layout, p_year));
    if jsonb_typeof(v_core -> 'dated') = 'array' then
      return query select w.v ->> 'term', (w.v ->> 'start_date')::date, (w.v ->> 'deadline')::date, w.v ->> 'quote' from jsonb_array_elements(v_core -> 'dated') with ordinality w(v, o) order by w.o;
      return;
    end if;
  end if;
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
end $function$;

revoke all on function security.untether_central_deadline_join_ref_v1(text, jsonb, integer), security.untether_central_deadline_join_shape_v1(jsonb),
  security.untether_central_deadline_join_requests_v1(uuid) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.central_term_dates_v1(text,jsonb,integer)'::regprocedure) is distinct from 'ed50b17cac780d3f404b86925055f09d' then
    raise exception 's2268 read-back: security.central_term_dates_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'central_deadline_join') then
    raise exception 's2268 read-back: a pointer for this operation exists before its switch'; end if;
end $post$;
