-- CF-247 s2311 Deadline-ReadInContainer (approved by COORD-S1, release 498 §1, under the Platform Admin's delegation of 26 December; shape: release 494 §2; author lane S1-Build-3).
-- Generic engine: no country, university, address, course, code, word, term, heading or date.
--   Closing dates of a university with a configured layout (intakes.term_row_layout, course_section_layout with central_term_layout) were read by the database from the page's text. Now the
--   page's normal container reading (fields_v1, and page_text_v1 for a central key-dates page) returns the rows it prints, as printed, signed with the rule, the quote and the place
--   (cloudflare/reader-burst/container/ops/op-closing-rows.ts, output closing_rows). The database works no row out of a page any more; it checks and compares:
--   * security.closing_rows_rule_v1: the layouts of one university as one rule, sent with the job and asked for again at the check;
--   * security.closing_rows_checked_v1: a reading counts only when it was made with exactly the live rule and every quoted row stands at its place in the copy's own signed text;
--   * security.closing_term_rows_v1, closing_sections_select_v1 and closing_central_dates_v1: the intake's own year, terms, course code and start against those rows, each printed date made
--     a date with the university's own formats (security.config_date_v1). Same answers, same named holds, same quotes as today;
--   * public.svc_ondemand_submit_v1 carries each university's rule in the job (settings.closing_rows) and in its pages' reuse key; no other university's settings or keys change;
--   * security.reader_output_part_module_v1: closing_rows belongs to the closing dates when an earlier judgement is carried to a new build. Two earlier keys it did not name are named with it
--     (release 503 §3): own_label (s2277) to the page, own_pair (s2288) to the fees; unnamed, a difference in one of them held every module of a university.
--   No switch entry and nothing that lapses with an image. A page not yet read with the live rule is read as today, with the same answer, until the old readings are retired by their own change.
--   With no such layout a university reads and judges exactly as before. Needs the reader image of this build; before it, nothing changes.
-- Consumer API: untouched (G3). No table, job, schedule, rule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.d74_deadline_term_row_proofs_v1 (two places), security.d74_deadline_central_proofs_v1 (six places), public.svc_ondemand_submit_v1 (three places) and security.reader_output_part_module_v1 (two places); edited in place, every other line is the live definition
-- Retires: nothing (security.term_rows_read_v1, central_term_dates_v1, central_term_relative_dates_v1 and course_section_term_proof_v1 stay until every page is read with the rule)
-- Guards: tests/uat/cf-247-s2311-deadline-read-in-container-contract.spec.mjs; rolled-back database test supabase/tests/s2311_deadline_read_in_container.sql
do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure) is distinct from 'a40f76e33b639b89e71b2380e813a16f' then
    raise exception 's2311 pre-flight: security.d74_deadline_term_row_proofs_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure) is distinct from '8caefd6f21e74517f1a47254ec0d236a' then
    raise exception 's2311 pre-flight: security.d74_deadline_central_proofs_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '47b6854ad01c52f218bf000761b5222d' then
    raise exception 's2311 pre-flight: public.svc_ondemand_submit_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_output_part_module_v1(text,text)'::regprocedure) not in ('bfc3be1ec98f56811dfbfb8a4847f749', '145c1ceb4b3dfbfad88411444aca8dee') then
    raise exception 's2311 pre-flight: security.reader_output_part_module_v1 is not the live definition this change edits'; end if;
end $pre$;

create or replace function security.closing_rows_rule_v1(p_provider uuid)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2311: the closing-date layouts one university has (reader rules, field intakes), as the one rule its pages are read with; null when it has none
  select jsonb_object_agg(z.k, z.v) from (select k.k, security.reader_rule_v1(p_provider, 'intakes', k.k, null) v from (values ('term_row_layout'), ('course_section_layout'), ('central_term_layout')) k(k)) z
   where jsonb_typeof(z.v) = 'array' and z.v <> '[]'::jsonb
$function$;
comment on function security.closing_rows_rule_v1(uuid) is 'CF-247 s2311 Deadline-ReadInContainer: a university''s closing-date layouts as one rule, sent with its reading jobs and asked for again when their rows are used. Reads only.';

create or replace function security.closing_rows_checked_v1(p_read jsonb, p_text text, p_rule jsonb)
 returns jsonb language plpgsql immutable set search_path to ''
as $function$
-- CF-247 s2311: the container's closing-date rows of one page, or null when they cannot be used: made with another rule, named a problem, or a quote that is not at its place in the page's
-- signed text (at: start and end, in characters). White space is left out of the comparison, because a quote is kept tidied; each printed date must stand in its own quote. Searches no text
declare x jsonb; v_ws text := E' \t\n\r\f\u000b';
begin
  if p_text is null or p_rule is null or p_read->'rule' is distinct from p_rule or p_read ? 'problem' then return null; end if;
  for x in select q from jsonb_path_query(p_read - 'rule', 'strict $.** ? (exists (@.at))') q loop
    if coalesce(x->>'quote', '') = '' or jsonb_typeof(x->'at'->0) is distinct from 'number' or jsonb_typeof(x->'at'->1) is distinct from 'number'
       or (x->'at'->>0)::int < 0 or (x->'at'->>1)::int <= (x->'at'->>0)::int
       or translate(substr(p_text, (x->'at'->>0)::int + 1, (x->'at'->>1)::int - (x->'at'->>0)::int), v_ws, '') is distinct from translate(x->>'quote', v_ws, '')
       or strpos(x->>'quote', coalesce(x->>'date', '')) = 0 or strpos(x->>'quote', coalesce(x->>'close', '')) = 0 or strpos(x->>'quote', coalesce(x->>'start', '')) = 0 then return null; end if;
  end loop;
  return p_read;
end $function$;
comment on function security.closing_rows_checked_v1(jsonb, text, jsonb) is 'CF-247 s2311 Deadline-ReadInContainer: a page''s signed closing-date rows, only when made with the live rule and every quote stands at its place. Reads only.';

create or replace function security.closing_term_rows_v1(p_read jsonb, p_year integer)
 returns jsonb language sql immutable set search_path to ''
as $function$
  -- CF-247 s2311: the page's term rows of the intake's own year (another year's row is never transferred), as security.term_rows_select_v1 takes them; null when the reading has none
  select case when jsonb_typeof(p_read->'term_rows') is distinct from 'object' then null
              when p_read->'term_rows'->>'hold' is not null then p_read->'term_rows'
              else jsonb_build_object('hold', null, 'marker_note', p_read->'term_rows'->'marker_note',
                     'rows', (select coalesce(jsonb_agg(r - 'at' order by o), '[]'::jsonb) from jsonb_array_elements(p_read->'term_rows'->'rows') with ordinality z(r, o)
                               where not (r ? 'year') or (r->>'year')::int = p_year)) end
$function$;
comment on function security.closing_term_rows_v1(jsonb, integer) is 'CF-247 s2311 Deadline-ReadInContainer: the container''s term rows of one intake year. Reads only.';

create or replace function security.closing_sections_select_v1(p_sections jsonb, p_layout jsonb, p_code text, p_terms text[], p_start date)
 returns jsonb language plpgsql stable set search_path to ''
as $function$
-- CF-247 s2311: the course's own section, as the container read it, against the course code, the intake's terms and its start: the answers and named holds of course_section_term_proof_v1.
-- null when the reading has no sections part
declare s jsonb; r jsonb; v_hits jsonb; v_iso date; v_mo boolean; v_proofs jsonb := '[]'::jsonb; v_mf jsonb := p_layout->'month_formats';
begin
  if jsonb_typeof(p_sections) is distinct from 'array' then return null; end if;
  if coalesce(btrim(p_code), '') = '' or p_start is null or coalesce(cardinality(p_terms), 0) = 0 or coalesce(p_layout->>'row_order', '') not in ('term_date', 'date_term')
     or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' or coalesce(btrim(p_layout->>'open'), '') = '' or coalesce(btrim(p_layout->>'close'), '') = ''
     or coalesce(btrim(p_layout->>'identity'), '') = '' or coalesce(btrim(p_layout->>'table'), '') = ''
     or exists (select 1 from unnest(p_terms) t where not coalesce((p_layout->'terms') ? t, false) or coalesce(p_layout->'nonTarget', '[]'::jsonb) ? t)
     or (select count(distinct t) from unnest(p_terms) t) <> cardinality(p_terms) then return jsonb_build_object('hold', 'invalid_scope'); end if;
  if jsonb_array_length(p_sections) = 0 then return jsonb_build_object('hold', 'no_section'); end if;
  for s in select e from jsonb_array_elements(p_sections) with ordinality z(e, o) order by z.o loop
    if s ? 'problem' then return jsonb_build_object('hold', s->>'problem'); end if;
    if s->'code'->>'quote' is distinct from p_code then return jsonb_build_object('hold', 'identity_or_table'); end if;
    v_hits := '{}'::jsonb;
    for r in select e from jsonb_array_elements(s->'rows') with ordinality z(e, o) order by z.o loop
      if r ? 'unknown' then return jsonb_build_object('hold', 'unknown_row'); end if;
      continue when not (r->>'term' = any (p_terms));
      v_iso := security.config_date_v1(r->>'date', p_layout->'date_formats'); v_mo := false;
      -- s2069: a term and month only, when the layout configures month_formats (to_char month patterns)
      if v_iso is null and jsonb_typeof(v_mf) = 'array' then
        if exists (select 1 from jsonb_array_elements_text(v_mf) f where case when left(f, 2) = 'FM' then substr(f, 3) else f end not in ('Month', 'MONTH', 'month', 'Mon', 'MON', 'mon')) then
          return jsonb_build_object('hold', 'invalid_scope'); end if;
        if exists (select 1 from jsonb_array_elements_text(v_mf) f where lower(btrim(r->>'date')) = lower(btrim(to_char(p_start, f)))) then v_iso := p_start; v_mo := true;
        elsif exists (select 1 from jsonb_array_elements_text(v_mf) f, generate_series(1, 12) m  -- fixed: the months of a year
                       where lower(btrim(r->>'date')) = lower(btrim(to_char(make_date(2000, m, 1), f)))) then return jsonb_build_object('hold', 'different_start'); end if;
      end if;
      if v_iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;
      if v_iso <> p_start then return jsonb_build_object('hold', 'different_start'); end if;
      if not v_hits ? (r->>'term') then v_hits := v_hits || jsonb_build_object(r->>'term', jsonb_build_object('term', r->'term', 'line', r->'line', 'quote', r->'quote')
                                                                       || case when v_mo then jsonb_build_object('month_only', true) else '{}'::jsonb end); end if;
    end loop;
    if (select count(*) from jsonb_object_keys(v_hits)) <> cardinality(p_terms) then return jsonb_build_object('hold', 'missing_term'); end if;
    v_proofs := v_proofs || jsonb_build_array(jsonb_build_object('section', s->'quote', 'code', p_code, 'rows', (select jsonb_agg(h.value order by (h.value->>'line')::int) from jsonb_each(v_hits) h)));
  end loop;
  if jsonb_array_length(v_proofs) = 1 then return jsonb_build_object('hold', null, 'proof', v_proofs->0); end if;
  return jsonb_build_object('hold', 'ambiguous_section');
end $function$;
comment on function security.closing_sections_select_v1(jsonb, jsonb, text, text[], date) is 'CF-247 s2311 Deadline-ReadInContainer: a course page''s dated section, read by the container, against one intake; an answer or a named hold. Reads only.';

create or replace function security.closing_central_dates_v1(p_central jsonb, p_layout jsonb, p_year integer)
 returns table(term text, start_date date, deadline date, quote text)
 language plpgsql stable set search_path to ''
as $function$
-- CF-247 s2311: a central key-dates page's rows, as the container read them, for one year: the answers of central_term_dates_v1 (blocks) and central_term_relative_dates_v1 (an audience part
-- whose closing rows name a day, a month and a year offset, against the start table under the year's heading). Two rows of one kind for one term prove nothing
declare b jsonb; r jsonb; h jsonb; v date; v_d date; v_s date; v_nd int; v_ns int; v_q text; e int; c jsonb; v_f jsonb := p_layout->'date_formats'; v_sq text; v_one boolean;
begin
  if jsonb_typeof(p_central->'blocks') = 'array' then
    for b in select x from jsonb_array_elements(p_central->'blocks') with ordinality z(x, o) order by z.o loop
      continue when b->>'year' is not null and (b->>'year')::int <> p_year;
      v_d := null; v_s := null; v_nd := 0; v_ns := 0; v_q := b->>'quote';
      for r in select x from jsonb_array_elements(b->'rows') with ordinality z(x, o) order by z.o loop
        v := security.config_date_v1(r->>'date', v_f); continue when v is null;
        if r->>'is' = 'deadline' then v_d := v; v_nd := v_nd + 1; else v_s := v; v_ns := v_ns + 1; end if;
        v_q := v_q || ' / ' || (r->>'quote');
      end loop;
      if v_nd = 1 and v_ns = 1 then term := b->>'term'; start_date := v_s; deadline := v_d; quote := v_q; return next; end if;
    end loop;
    return;
  end if;
  select x into h from jsonb_array_elements(case when jsonb_typeof(p_central->'headings') = 'array' then p_central->'headings' else '[]'::jsonb end) x where (x->>'year')::int = p_year limit 1;
  if h is null or jsonb_typeof(p_central->'audience') is distinct from 'object' then return; end if;
  for e in select distinct (x->>'entry')::int from jsonb_array_elements(p_central->'closes') x order by 1 loop
    select x into c from jsonb_array_elements(p_central->'closes') with ordinality z(x, o) where (x->>'entry')::int = e order by z.o limit 1;
    continue when exists (select 1 from jsonb_array_elements(p_central->'closes') x where (x->>'entry')::int = e and (x->'date' <> c->'date' or x->'offset' <> c->'offset'));
    -- the start table's rows of this term: one date, printed once or more, and none that is not a date
    select min(z.d), min(z.d) = max(z.d) and count(*) = count(z.d), (array_agg(z.q order by z.o))[1] into v_s, v_one, v_sq
      from (select security.config_date_v1(x->>'date', v_f) d, x->>'quote' q, y.o from jsonb_array_elements(h->'starts') with ordinality y(x, o) where x->>'term' = c->>'term') z;
    continue when v_one is distinct from true or extract(year from v_s)::int <> p_year;
    v_d := security.config_date_v1((c->>'date') || ' ' || (p_year + (c->>'offset')::int)::text, v_f);
    continue when v_d is null;
    term := c->>'term'; start_date := v_s; deadline := v_d; quote := (c->>'quote') || ' / ' || (h->>'quote') || ' / ' || v_sq; return next;
  end loop;
end $function$;
comment on function security.closing_central_dates_v1(jsonb, jsonb, integer) is 'CF-247 s2311 Deadline-ReadInContainer: the terms a central key-dates page dates for one year, from the container''s printed rows. Reads only.';

revoke all on function security.closing_rows_rule_v1(uuid), security.closing_rows_checked_v1(jsonb, text, jsonb), security.closing_term_rows_v1(jsonb, integer),
  security.closing_sections_select_v1(jsonb, jsonb, text, text[], date), security.closing_central_dates_v1(jsonb, jsonb, integer) from public, anon, authenticated;
grant execute on function security.closing_rows_rule_v1(uuid), security.closing_rows_checked_v1(jsonb, text, jsonb), security.closing_term_rows_v1(jsonb, integer),
  security.closing_sections_select_v1(jsonb, jsonb, text, text[], date), security.closing_central_dates_v1(jsonb, jsonb, integer) to service_role;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure);
  a := $a$  v_alias jsonb; v_today date := (now() at time zone 'Australia/Melbourne')::date;
$a$;
  b := $b$  v_alias jsonb; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_rule jsonb := security.closing_rows_rule_v1(p_provider);  -- CF-247 s2311 Deadline-ReadInContainer: the rule the container's rows must have been read with
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$                          security.term_rows_read_v1(p.printed, v_lay, p_year) rd  -- each page is read once
$a$;
  b := $b$                          -- CF-247 s2311: the rows the page's own signed reading returned (checked at their place); a page not yet read with the live rule is read as before
                          coalesce(security.closing_term_rows_v1(security.closing_rows_checked_v1(p.output->'closing_rows', p.printed, v_rule), p_year),
                                   security.term_rows_read_v1(p.printed, v_lay, p_year)) rd  -- each page is read once
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure);
  a := $a$  v_ev uuid; v_hash text; v_text text; v_today date$a$;
  b := $b$  v_rule jsonb := security.closing_rows_rule_v1(p_provider); v_cr jsonb;  -- CF-247 s2311 Deadline-ReadInContainer: the central copy's rows as the container read them
  v_ev uuid; v_hash text; v_text text; v_today date$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  v_aud := coalesce(v_cen->>'audience_line', '') <> ''$a$;
  b := $b$  -- CF-247 s2311: the central copy's rows from its latest signed reading made with the live rule; with none, the reading below is as before
  select security.closing_rows_checked_v1(x.output->'closing_rows', v_text, v_rule) into v_cr from pipeline.reader_job_results x
   where v_rule is not null and x.evidence_id = v_ev and x.route in ('fields_v1', 'page_text_v1') and x.status = 'ok' and x.evidence_sha256 = v_hash and x.output->'closing_rows'->'rule' = v_rule
   order by x.recorded_at desc limit 1;
  if jsonb_typeof(v_cr->'central'->'ended') = 'boolean' then v_aud := (v_cr->'central'->>'ended')::boolean; v_stop := v_aud; else  -- s2311: the audience line and a stop line after it
  v_aud := coalesce(v_cen->>'audience_line', '') <> ''$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    into v_stop;
$a$;
  b := $b$    into v_stop;
  end if;  -- s2311
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  with cen as (select * from security.central_term_dates_v1(v_text, v_cen, p_year)),
$a$;
  b := $b$  with cen as (select * from security.closing_central_dates_v1(v_cr->'central', v_cen, p_year)  -- CF-247 s2311: the container's printed rows, or today's reading where there are none
               union all select * from security.central_term_dates_v1(v_text, v_cen, p_year) where v_cr->'central' is null),
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' and jsonb_array_length(d->'rows') > 0)) own_close
$a$;
  b := $b$d->>'field' = 'deadline' and jsonb_typeof(d->'rows') = 'array' and jsonb_array_length(d->'rows') > 0)) own_close,
                   case when not v_start then security.closing_rows_checked_v1(p.output->'closing_rows', p.printed, v_rule) end cr  -- CF-247 s2311
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$               else security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date) end sp,
$a$;
  b := $b$               -- CF-247 s2311: the page's own sections as the container read them; a page not yet read with the live rule is read as before
               else coalesce(security.closing_sections_select_v1(r.cr->'sections', v_sec, r.course_code, r.parts, r.start_date),
                             security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date)) end sp,
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  a := $a$  -- PR J (Platform Admin approval by name 10 Dec 2026 15:33): fields_v1 carries$a$;
  b := $b$  -- CF-247 s2311 Deadline-ReadInContainer: the closing-date layouts of each university in the job that has one (intakes.term_row_layout, course_section_layout, central_term_layout), so its
  -- pages' normal reading also returns what they print about closing dates; page_text_v1 too, the route a central key-dates page is read by. With none, the settings are exactly as before
  if p_route in ('fields_v1', 'page_text_v1') then
    v_settings := v_settings || coalesce((select jsonb_build_object('closing_rows', jsonb_object_agg(y.pid::text, y.ru))
      from (select x.pid, security.closing_rows_rule_v1(x.pid) ru
              from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x where x.pid is not null) y
     where y.ru is not null having count(*) > 0), '{}'::jsonb);
  end if;
  -- PR J (Platform Admin approval by name 10 Dec 2026 15:33): fields_v1 carries$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$- 'own_code_labels' - 'own_code_pairs')
$a$;
  b := $b$- 'own_code_labels' - 'own_code_pairs' - 'closing_rows')
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$then jsonb_build_object('a12_own_code_pairs', v_settings->'own_code_pairs'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end)::text$a$;
  b := $b$then jsonb_build_object('a12_own_code_pairs', v_settings->'own_code_pairs'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end
             || case when v_settings->'closing_rows' ? (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)  -- s2311: the same
                     then jsonb_build_object('a12_closing_rows', v_settings->'closing_rows'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end)::text$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.reader_output_part_module_v1(text,text)'::regprocedure);
  a := $a$      when p_key = 'ielts' then 'english'
      when p_key = 'closing_date' then 'deadline'
      when p_key = 'delivery' then 'delivery'
      when p_key = 'duration' then 'duration'
      when p_key = 'official_link' then 'link' end
    when 'null_reason'$a$;
  b := $b$      when p_key = 'ielts' then 'english'
      when p_key in ('closing_date', 'closing_rows') then 'deadline'  -- CF-247 s2311: the closing-date rows belong to the closing dates
      when p_key = 'delivery' then 'delivery'
      when p_key = 'duration' then 'duration'
      when p_key = 'official_link' then 'link' end
    when 'null_reason'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$      when p_key in ('ok', 'cricos', 'cricos_codes', 'prepared_page_sha256', 'prepared_page', 'text_prep', 'year_presence', 'international_view') then 'page'
      when p_key in ('fee', 'fee_status', 'fee_period', 'fee_refused') then 'fees'
$a$;
  b := $b$      when p_key in ('ok', 'cricos', 'cricos_codes', 'prepared_page_sha256', 'prepared_page', 'text_prep', 'year_presence', 'international_view', 'own_label') then 'page'  -- s2277's label decides the page's identity; named by CF-247 s2311 (release 503 section 3)
      when p_key in ('fee', 'fee_status', 'fee_period', 'fee_refused', 'own_pair') then 'fees'  -- s2288's code pair serves the fee lists; named by CF-247 s2311
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2311: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure) is distinct from '277f2faba69c1628d2dd26166c0fde36' then
    raise exception 's2311 read-back: security.d74_deadline_term_row_proofs_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure) is distinct from '5fdf9f5ed4aad53f93bfcd0128927d8f' then
    raise exception 's2311 read-back: security.d74_deadline_central_proofs_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '4bec9f651471a892327f8e8d3d42e16e' then
    raise exception 's2311 read-back: public.svc_ondemand_submit_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_output_part_module_v1(text,text)'::regprocedure) not in ('50b9d8c42a4261ad56b9ea37e8d421a6', '257b5a6a794c3a72ffdf7f19081909c7') then
    raise exception 's2311 read-back: security.reader_output_part_module_v1 is not the definition of this change'; end if;
end $post$;
