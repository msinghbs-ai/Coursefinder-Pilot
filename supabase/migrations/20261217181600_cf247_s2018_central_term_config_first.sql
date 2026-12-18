-- CF-247 s2018: PC-V743-CONFIG-FIRST (Admin #3564: "check s2014 fixed term comma year, slash split and date order against existing configuration
-- operations"). Engine-ReaderGateMaintenance (existing approval). The s2014 central term deadline join kept three interpretations in code; they become
-- configuration, and dates are read with the university's existing intakes.date_formats operation (the same formats D74's deadline proof uses):
--   * the central page's term block heading: role block_heading, a template naming {term} and {year} (none: nothing is read);
--   * the order of a central line and of a course-section row: roles line_order (date_label or label_date) and row_order (term_date or date_term);
--     without them nothing is read;
--   * a combined intake label: role label_split (none: the whole label is one term); intakes.period_aliases ("page phrase=calendar label") map a
--     printed term to the intake's label;
--   * dates: security.config_date_v1 reads a printed date only when exactly one configured format reads it back to the same text (the month roles of
--     s2014 are no longer read).
-- Identity, the code binding, the section's deny wording, the start-date match, the one-deadline rule, the past-date hold, locks and the own-page check
-- stay in the engine. The s2016 provider-scoped page lookup is kept. No job, schedule, spend or catalogue value.
-- Replaces: security.reader_layout_v1, security.course_section_term_proof_v1, security.central_term_dates_v1, security.d74_deadline_central_proofs_v1 (s2014/s2016)
-- Retires: nothing

create or replace function security.config_date_v1(p_text text, p_formats jsonb)
returns date language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2018: a printed date read with the configured formats (intakes.date_formats): exactly one date whose formatting gives back the same text
declare t text := lower(regexp_replace(btrim(coalesce(p_text, '')), '\s+', ' ', 'g')); f text; d date; r date; n int := 0;
begin
  if t = '' or jsonb_typeof(p_formats) is distinct from 'array' then return null; end if;
  for f in select x from jsonb_array_elements_text(p_formats) x loop
    begin d := to_date(t, f); exception when others then continue; end;
    if lower(regexp_replace(to_char(d, f), '\s+', ' ', 'g')) = t then
      if r is null then r := d; n := 1; elsif r <> d then n := n + 1; end if;
    end if;
  end loop;
  return case when n = 1 then r end;
end $f$;
comment on function security.config_date_v1(text, jsonb) is 'CF-247 s2018: a printed date read with the configured date formats; null unless exactly one date reads back to the same text.';

create or replace function security.reader_layout_v1(p_list jsonb)
returns jsonb language sql immutable set search_path = '' as $f$
  -- CF-247 s2014/s2018: a "role=value" text list as a layout object (single roles keep the first value; list roles keep every value in order)
  with e as (select btrim(split_part(x, '=', 1)) r, substr(x, strpos(x, '=') + 1) v, o
               from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(x, o)
              where strpos(x, '=') > 1)
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) from (
    select r k, to_jsonb((array_agg(v order by o))[1]) val from e
     where r in ('open', 'close', 'identity', 'table', 'separator', 'deadline_label', 'start_label', 'block_heading', 'line_order', 'row_order', 'label_split')
     group by r
    union all
    select case r when 'term' then 'terms' when 'month' then 'months' when 'month_full' then 'months_full' when 'non_target' then 'nonTarget'
                  when 'exclude_title' then 'exclude_title_patterns' else r end, jsonb_agg(v order by o)
      from e where r in ('stop', 'deny', 'term', 'month', 'month_full', 'non_target', 'exclude_title') group by r
    union all
    select 'separators', jsonb_agg(v order by o) from e where r = 'separator' having count(*) > 0) z
$f$;

create or replace function security.course_section_term_proof_v1(p_text text, p_layout jsonb, p_code text, p_terms text[], p_start date)
returns jsonb language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2014 (section-proof.mjs, Admin #3556), s2018: row order and dates from configuration (p_layout.row_order, p_layout.date_formats)
declare
  ln text[]; cl text[]; n int; starts int[]; k int; st int; nx int; en int; card text[]; ccl text[]; ids int[]; tabs int[];
  i int; line text; sep text; f text[]; term text; dtxt text; iso date; hits jsonb; proofs jsonb := '[]'::jsonb;
  c_open text; c_close text; c_id text; c_tab text; v_order text := p_layout->>'row_order';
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
      if iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;
      if iso <> p_start then return jsonb_build_object('hold', 'different_start'); end if;
      if not hits ? term then hits := hits || jsonb_build_object(term, jsonb_build_object('term', term, 'line', st + i - 1, 'quote', line)); end if;
    end loop;
    if (select count(*) from jsonb_object_keys(hits)) <> cardinality(p_terms) then return jsonb_build_object('hold', 'missing_term'); end if;
    proofs := proofs || jsonb_build_array(jsonb_build_object('section', ln[st], 'code', p_code,
      'rows', (select jsonb_agg(v order by (v->>'line')::int) from jsonb_each(hits) x(k2, v))));
  end loop;
  if jsonb_array_length(proofs) = 1 then return jsonb_build_object('hold', null, 'proof', proofs->0); end if;
  return jsonb_build_object('hold', 'ambiguous_section');
end $f$;

create or replace function security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
returns table(term text, start_date date, deadline date, quote text) language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2014/s2018: a central key dates page read with the configured layout: block_heading ({term}, {year}), line_order, separator, the deadline
-- and start labels, and the configured date formats (p_layout.date_formats)
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); bh text := p_layout->>'block_heading'; lo text := p_layout->>'line_order';
  d date; s date; q text; f text[]; v date; lab text;
begin
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or coalesce(bh, '') = '' or strpos(bh, '{term}') = 0
     or lo is null or lo not in ('date_label', 'label_date') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  i := 1;
  while i <= coalesce(cardinality(ln), 0) loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x
     where ln[i] = replace(replace(bh, '{term}', x), '{year}', p_year::text) limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; q := ln[i]; i := i + 1;
    while i <= cardinality(ln) and position(sep in ln[i]) > 0 loop
      f := array(select btrim(x) from unnest(string_to_array(ln[i], sep)) x);
      if cardinality(f) = 2 then
        v := security.config_date_v1(case lo when 'date_label' then f[1] else f[2] end, p_layout->'date_formats');
        lab := lower(case lo when 'date_label' then f[2] else f[1] end);
        if v is not null and lab = dl then d := case when d is null then v else null end; q := q || ' / ' || ln[i];
        elsif v is not null and lab = sl then s := case when s is null then v else null end; q := q || ' / ' || ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if d is not null and s is not null then term := t; start_date := s; deadline := d; quote := q; return next; end if;
  end loop;
end $f$;

create or replace function security.d74_deadline_central_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2014/s2016/s2018: deadline-join.mjs (Admin #3546) in D74: course section proof plus central term date; interpretation is configuration
declare v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_sec jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb));
  v_cen jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb));
  v_pages jsonb := security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb);
  v_alias jsonb;  -- intakes.period_aliases "page phrase=calendar label": calendar label -> page term
  v_ev uuid; v_hash text; v_text text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
begin
  if v_sec = '{}'::jsonb or v_cen = '{}'::jsonb or jsonb_typeof(v_pages) is distinct from 'array'
     or jsonb_array_length(v_pages) = 0 or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  v_sec := v_sec || jsonb_build_object('date_formats', v_fmt);
  v_cen := v_cen || jsonb_build_object('date_formats', v_fmt);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  select e.id, e.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from pipeline.evidence_artifacts e
    join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash
   where e.entity_id = p_provider and security.provider_page_host_v1(p_provider, e.source_url) = 'own'  -- s2016: the university's own provider-level pages
     and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p) and nullif(t.output->>'text', '') is not null
   order by e.captured_at desc nulls last, t.recorded_at desc limit 1;
  if v_ev is null then return; end if;
  return query
  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
  pages as (select p.evidence_id, p.course_id, p.printed, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url
              from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_cen->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_cen->>'label_split') end) x) parts
          from pages pg join catalogue.courses c on c.id = pg.course_id
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_sec->'terms') ? pt) or coalesce(v_sec->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date) end sp,
          (select array_agg(distinct ce.deadline) from unnest(r.parts) pt join cen ce on ce.term = pt and ce.start_date = r.start_date) dls,
          (select count(*) from unnest(r.parts) pt where (select count(*) from cen ce where ce.term = pt) = 1
                                                     and exists (select from cen ce where ce.term = pt and ce.start_date = r.start_date)) matched,
          (select string_agg(ce.quote, ' | ') from unnest(r.parts) pt join cen ce on ce.term = pt) cq
        from r)
  select j.evidence_id, (900000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, j.dls[1],
         left(coalesce(j.sp#>>'{proof,rows,0,quote}', '') || ' | ' || coalesce(j.cq, '') || ' [central ' || v_ev::text || ' ' || v_hash || ']', 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
           when j.sp is null then 'TERM_LABEL_UNSUPPORTED'
           when exists (select from jsonb_array_elements_text(coalesce(v_cen->'exclude_title_patterns', '[]'::jsonb)) xp where j.canonical_title ~* xp) then 'CENTRAL_ALTERNATE_DATES'
           when j.sp->>'hold' is not null then 'COURSE_SECTION_' || upper(j.sp->>'hold')
           when j.matched <> cardinality(j.parts) or coalesce(cardinality(j.dls), 0) <> 1 then 'CENTRAL_TERM_MISMATCH'
           when j.dls[1] >= j.start_date then 'DEADLINE_DATE_INVALID'
           when j.dls[1] < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           else 'ROW_VERIFIED' end
    from j;
end $f$;
revoke all on function security.d74_deadline_central_proofs_v1(uuid, uuid, integer) from public, anon, authenticated;

update pipeline.reader_rule_keys set help = 'Per university, one "role=value" per line: open, close, identity, table, stop, deny, separator, row_order (term_date or date_term), term and non_target. Dates are read with intakes.date_formats. The course''s own international section that proves its terms and starts.', change_ref = 'CF-247 s2018'
 where field = 'intakes' and rule_key = 'course_section_layout';
update pipeline.reader_rule_keys set help = 'Per university, one "role=value" per line: block_heading (a template with {term} and {year}), line_order (date_label or label_date), separator, deadline_label, start_label, label_split (splits a combined intake label), term and exclude_title (regular expressions of programmes the page lists with other dates). Dates are read with intakes.date_formats; intakes.period_aliases map printed terms to intake labels.', change_ref = 'CF-247 s2018'
 where field = 'intakes' and rule_key = 'central_term_layout';

do $r$
begin
  if security.config_date_v1('16 Aug 2027', '["FMDD FMMonth YYYY","FMDD Mon YYYY"]'::jsonb) is distinct from date '2027-08-16'
     or security.config_date_v1('16 August 2027', '["FMDD FMMonth YYYY","FMDD Mon YYYY"]'::jsonb) is distinct from date '2027-08-16'
     or security.config_date_v1('31 February 2027', '["FMDD FMMonth YYYY"]'::jsonb) is not null
     or security.config_date_v1('16 Aug 2027', '[]'::jsonb) is not null then
    raise exception 's2018 read-back: configured date reading failed';
  end if;
end $r$;
