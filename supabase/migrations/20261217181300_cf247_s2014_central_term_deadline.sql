-- CF-247 s2014 Engine-ReaderGateMaintenance integration (Platform Admin approval admin PR 3498; PC-V743-AU53-16/18, -SECTION-1029; Admin #3546
--   deadline-join.mjs and #3556 section-proof.mjs, integrated in the existing D74 deadline proof and writer).
-- Fault (measured live, Newcastle, COORD #3542 C1): the closing dates are printed once, on the university's central international key dates page,
--   under each term; each course's own page prints, inside its international section, which terms it starts and when. D74's deadline proof reads only
--   a closing date printed on the course's own page, so no C1 key can be proved and none is written.
-- Change (generic; every value is configuration):
--   1. security.course_section_term_proof_v1(text, layout, code, terms, start): section-proof.mjs. Inside the one configured course section (open and
--      close markers, the code printed under the identity label, the start-date table), every asked term is printed with exactly this start; any denied
--      phrase in the section, a second section, an unknown row or another start holds.
--   2. security.central_term_dates_v1(text, layout, year): the central page's "<term>, <year>" blocks and their configured deadline and start labels.
--   3. security.d74_deadline_central_proofs_v1(provider, job, year): for each course page of the job, each active intake of the year: the course
--      section proves its term(s) and start; the central page proves the same term(s) start on that date and one closing date; the date precedes the
--      start; a past date is held (closed-date display unverified); locks hold. Configuration: reader rules intakes.course_section_layout,
--      intakes.central_term_layout and intakes.central_term_pages. With no configuration nothing is returned.
--   4. security.d74_deadline_proofs_pick_v1 (guarded edit): the central proofs are added to the page proofs; the existing D74 deadline batch and
--      writer are unchanged.
-- No catalogue value, job, schedule or spend.
-- Replaces: security.d74_deadline_proofs_pick_v1(uuid, uuid, integer) (824175a9c2af89e23cc5989a49c1a222, guarded edit)
-- Retires: nothing
-- Configuration keys (text lists "role=value", in order; the central pages are regular expressions)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'course_section_layout', 'Course page: international section layout',
   'Per university, one "role=value" per line: open, close, identity, table, stop, deny, separator, term, non_target and twelve month (short names, in calendar order). The course''s own international section that proves its terms and starts.',
   'text_list', null, 1, 'roles', 'D74 deadline central join (s2014)', true, 61, 'CF-247 s2014'),
  ('intakes', 'central_term_layout', 'Central key dates page: layout',
   'Per university, one "role=value" per line: separator, deadline_label, start_label, term, twelve month_full (full names, in calendar order) and exclude_title (regular expressions of programmes the page lists with other dates).',
   'text_list', null, 1, 'roles', 'D74 deadline central join (s2014)', true, 62, 'CF-247 s2014'),
  ('intakes', 'central_term_pages', 'Central key dates page: addresses',
   'Per university: regular expressions of the university''s own central key dates page(s).', 'regex_list', null, 1, 'patterns', 'D74 deadline central join (s2014)', true, 63, 'CF-247 s2014')
on conflict (field, rule_key) do nothing;

create or replace function security.reader_layout_v1(p_list jsonb)
returns jsonb language sql immutable set search_path = '' as $f$
  -- CF-247 s2014: a "role=value" text list as a layout object (single roles keep the first value; list roles keep every value in order)
  with e as (select btrim(split_part(x, '=', 1)) r, substr(x, strpos(x, '=') + 1) v, o
               from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(x, o)
              where strpos(x, '=') > 1)
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) from (
    select r k, to_jsonb((array_agg(v order by o))[1]) val from e where r in ('open', 'close', 'identity', 'table', 'separator', 'deadline_label', 'start_label') group by r
    union all
    select case r when 'term' then 'terms' when 'month' then 'months' when 'month_full' then 'months_full' when 'non_target' then 'nonTarget'
                  when 'exclude_title' then 'exclude_title_patterns' else r end, jsonb_agg(v order by o)
      from e where r in ('stop', 'deny', 'term', 'month', 'month_full', 'non_target', 'exclude_title') group by r
    union all
    select 'separators', jsonb_agg(v order by o) from e where r = 'separator' having count(*) > 0) z
$f$;
comment on function security.reader_layout_v1(jsonb) is 'CF-247 s2014: a reader-rule text list of "role=value" lines as a layout object.';

create or replace function security.course_section_term_proof_v1(p_text text, p_layout jsonb, p_code text, p_terms text[], p_start date)
returns jsonb language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2014: section-proof.mjs (Admin #3556) in the database; pure, no lookups
declare
  ln text[]; cl text[]; n int; starts int[]; k int; st int; nx int; en int; card text[]; ccl text[]; ids int[]; tabs int[];
  i int; line text; sep text; f text[]; term text; dp text[]; mon int; iso date; hits jsonb; proofs jsonb := '[]'::jsonb;
  months text[]; c_open text; c_close text; c_id text; c_tab text;
begin
  if p_text is null or p_layout is null or coalesce(btrim(p_code), '') = '' or p_start is null or coalesce(cardinality(p_terms), 0) = 0 then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  months := array(select lower(x) from jsonb_array_elements_text(coalesce(p_layout->'months', '[]'::jsonb)) x);
  if cardinality(months) <> 12 or (select count(distinct m) from unnest(months) m) <> 12
     or exists (select from unnest(p_terms) t where not ((p_layout->'terms') ? t) or coalesce(p_layout->'nonTarget', '[]'::jsonb) ? t)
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
      select s into sep from jsonb_array_elements_text(coalesce(p_layout->'separators', '[]'::jsonb)) s where position(s in line) > 0 limit 1;
      if sep is null then return jsonb_build_object('hold', 'unknown_row'); end if;
      f := array(select btrim(x) from unnest(string_to_array(line, sep)) x);
      if cardinality(f) <> 2 or not ((p_layout->'terms') ? f[1]) then return jsonb_build_object('hold', 'unknown_row'); end if;
      term := f[1];
      continue when not (term = any (p_terms));
      dp := regexp_split_to_array(f[2], '\s+');
      mon := array_position(months, lower(coalesce(dp[2], '')));
      if cardinality(dp) <> 3 or dp[1] !~ '^\d{1,2}$' or mon is null or dp[3] !~ '^\d{4}$' then return jsonb_build_object('hold', 'unproved_date'); end if;
      begin iso := make_date(dp[3]::int, mon, dp[1]::int); exception when others then return jsonb_build_object('hold', 'unproved_date'); end;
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
comment on function security.course_section_term_proof_v1(text, jsonb, text, text[], date) is 'CF-247 s2014: section-proof.mjs (Admin #3556): the configured course section proves the asked terms start on the given date, or a hold reason.';

create or replace function security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
returns table(term text, start_date date, deadline date, quote text) language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2014: a central key dates page: each "<term>, <year>" block and its configured deadline and start lines
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); months text[]; d date; s date; q text; f text[]; dp text[]; m int; v date;
begin
  months := array(select lower(x) from jsonb_array_elements_text(coalesce(p_layout->'months_full', '[]'::jsonb)) x);
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or cardinality(months) <> 12 then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  i := 1;
  while i <= coalesce(cardinality(ln), 0) loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x where ln[i] = x || ', ' || p_year::text limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; q := ln[i]; i := i + 1;
    while i <= cardinality(ln) and position(sep in ln[i]) > 0 loop
      f := array(select btrim(x) from unnest(string_to_array(ln[i], sep)) x);
      if cardinality(f) = 2 then
        dp := regexp_split_to_array(f[1], '\s+'); m := array_position(months, lower(coalesce(dp[2], '')));
        v := null;
        if cardinality(dp) = 3 and dp[1] ~ '^\d{1,2}$' and m is not null and dp[3] ~ '^\d{4}$' then
          begin v := make_date(dp[3]::int, m, dp[1]::int); exception when others then v := null; end;
        end if;
        if v is not null and lower(f[2]) = dl then d := case when d is null then v else null end; q := q || ' / ' || ln[i];
        elsif v is not null and lower(f[2]) = sl then s := case when s is null then v else null end; q := q || ' / ' || ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if d is not null and s is not null then term := t; start_date := s; deadline := d; quote := q; return next; end if;
  end loop;
end $f$;
comment on function security.central_term_dates_v1(text, jsonb, integer) is 'CF-247 s2014: the terms, start dates and closing dates printed on a central key dates page, read with the configured layout.';

create or replace function security.d74_deadline_central_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2014: deadline-join.mjs (Admin #3546) in D74: course section proof plus central term date; configuration only
declare v_sec jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb));
  v_cen jsonb := security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb));
  v_pages jsonb := security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb);
  v_ev uuid; v_hash text; v_text text; v_today date := (now() at time zone 'Australia/Melbourne')::date;
begin
  if v_sec = '{}'::jsonb or v_cen = '{}'::jsonb or jsonb_typeof(v_pages) is distinct from 'array'
     or jsonb_array_length(v_pages) = 0 then return; end if;
  select e.id, e.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from pipeline.evidence_artifacts e
    join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash
   where security.provider_page_host_v1(p_provider, e.source_url) = 'own' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p) and nullif(t.output->>'text', '') is not null
   order by e.captured_at desc nulls last, t.recorded_at desc limit 1;
  if v_ev is null then return; end if;
  return query
  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
  pages as (select p.evidence_id, p.course_id, p.printed, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url
              from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, c.course_code, c.canonical_title,
               array(select btrim(x) from unnest(string_to_array(i.intake_label, '/')) x) parts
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
           -- the central page's own list of programmes with other dates (intakes.central_term_layout.exclude_title_patterns)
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
comment on function security.d74_deadline_central_proofs_v1(uuid, uuid, integer) is 'CF-247 s2014: D74 deadline proofs joining the course section term proof to the configured central key dates page.';

do $e$
declare d text; a text := $a$    return query select * from security.d74_deadline_proofs_v1(p_provider, p_job, p_year);
  end if;$a$;
  b text := $b$    return query select * from security.d74_deadline_proofs_v1(p_provider, p_job, p_year);
  end if;
  -- CF-247 s2014: central term dates joined to the course section proof (configuration only; nothing without it)
  return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);$b$;
begin
  if md5(pg_get_functiondef('security.d74_deadline_proofs_pick_v1(uuid,uuid,integer)'::regprocedure)) <> '824175a9c2af89e23cc5989a49c1a222' then
    raise exception 's2014: security.d74_deadline_proofs_pick_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_deadline_proofs_pick_v1(uuid,uuid,integer)'::regprocedure), chr(13), '');
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2014: anchor not found once'; end if;
  execute replace(d, a, b);
end $e$;

do $r$
begin
  if position('d74_deadline_central_proofs_v1(p_provider, p_job, p_year)' in pg_get_functiondef('security.d74_deadline_proofs_pick_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's2014 read-back: central proofs not in the pick'; end if;
end $r$;
