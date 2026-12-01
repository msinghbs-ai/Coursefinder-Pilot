-- CF-247 s1482 (1 Dec 2026, S2-Build, PC-20261130-WEEKEND-24X7-DELIVERY; Platform Admin decision P1 on admin #1452; contract: S1-Portal-Admin-Config design
-- v1.4 §24.7 (S6c), acceptance A11-A13, tests N59-N62; S2-Build retains the shared Portal security objects, admin #1293 comment 7276840462):
--   security.portal_query_scrub_v1(text) returns jsonb {clean, removed_kinds[], removed}: removes, deterministically and with no AI, email addresses, web
--     addresses with a path, phone numbers (7 to 15 digits with separators; a year range or an amount is not a phone number), day-month-year dates, Portal
--     student references (SS- or STU- with digits), identity-like codes (6 to 12 letters and digits, at least one letter and four digits) that are not a
--     course code held in search.course_documents, and any word equal to a given name held on a Portal proposal that is not a word of the course search
--     vocabulary (search.course_documents.search_tsv: titles, providers, fields, places). Nothing removed is returned or logged, only its kinds and a count.
--     Granted to nobody.
--   settings portal_search.scrub_on (1) and portal_search.scrub_min_name_len (3); scrub_on 0 returns the text unchanged.
--   public.portal_activity_touch_v1 stores a search (kind courses_search) only after its reference, label and state.q pass the scrub (one md5-guarded edit).
-- Its call in public.portal_course_search_v2, before a topic is embedded or cached, lands with search v2 (D-PUX-5). The v1 search is unchanged.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1482: consumer API is not 75/48 with no drift: %', v; end if;
  if to_regprocedure('security.portal_query_scrub_v1(text)') is not null then raise exception 'CF-247 s1482: portal_query_scrub_v1 already exists'; end if;
end $pre$;

create temp table s1482_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron, (select count(*) from pipeline.portal_activity) activity;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal_search', 'scrub_on', 'Portal search: remove personal details before anything is embedded, cached or stored',
   '1 removes email addresses, phone numbers, dates of birth, student references, identity-like codes and proposal given names from typed searches before the text is embedded, cached or kept as recent activity. Only a Platform Admin turns it off, with a reason.',
   'number', to_jsonb(1), 0, 1, 'on/off', 6130, 'Portal', 'security.portal_query_scrub_v1 (public.portal_activity_touch_v1; public.portal_course_search_v2)', 'CF-247 s1482 S6c (Platform Admin decision P1, admin #1452)'),
  ('portal_search', 'scrub_min_name_len', 'Portal search: shortest given name removed',
   'A word typed in a search that equals a given name held on a proposal is removed when it is at least this long and is not a word of the course catalogue (titles, providers, fields, places).',
   'number', to_jsonb(3), 2, 10, 'letters', 6131, 'Portal', 'security.portal_query_scrub_v1', 'CF-247 s1482 S6c (Platform Admin decision P1, admin #1452)')
on conflict do nothing;

create or replace function security.portal_query_scrub_v1(p_text text)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare
  v_t text := coalesce(p_text, '');
  v_kinds text[] := '{}'; v_n integer := 0; v_before text; m text[]; v_tok text; v_digits integer; v_keep text[] := '{}'; v_i integer;
  v_minlen integer := greatest(coalesce(security.portal_search_num_v1('scrub_min_name_len', 3)::int, 3), 2);  -- fixed: the setting's own default and floor
begin
  if coalesce(security.portal_search_num_v1('scrub_on', 1), 1) < 1 or btrim(v_t) = '' then  -- fixed: the setting's own default
    return jsonb_build_object('clean', btrim(regexp_replace(v_t, '\s+', ' ', 'g')), 'removed_kinds', '[]'::jsonb, 'removed', 0);
  end if;
  -- email addresses
  v_before := v_t; v_t := regexp_replace(v_t, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', ' ', 'g');
  if v_t <> v_before then v_kinds := v_kinds || 'email'::text; v_n := v_n + 1; end if;
  -- web addresses with a path
  v_before := v_t; v_t := regexp_replace(v_t, '(https?://|www\.)[^\s/]+/[^\s]+', ' ', 'gi');
  if v_t <> v_before then v_kinds := v_kinds || 'web_address'::text; v_n := v_n + 1; end if;
  -- Portal student references
  v_before := v_t; v_t := regexp_replace(v_t, '\m(ss|stu)-?[0-9]{2,}\M', ' ', 'gi');
  if v_t <> v_before then v_kinds := v_kinds || 'student_reference'::text; v_n := v_n + 1; end if;
  -- day-month-year dates (numeric, or a day, a month name and a year)
  v_before := v_t;
  v_t := regexp_replace(v_t, '\m[0-9]{1,2}[/.-][0-9]{1,2}[/.-]([0-9]{4}|[0-9]{2})\M', ' ', 'g');
  v_t := regexp_replace(v_t, '\m[0-9]{1,2}(st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?,?\s+[0-9]{4}\M', ' ', 'gi');
  if v_t <> v_before then v_kinds := v_kinds || 'date'::text; v_n := v_n + 1; end if;
  -- identity-like codes not held as a course code
  v_before := v_t;
  for m in select regexp_matches(v_t, '\m([A-Za-z0-9]{6,12})\M', 'g') loop
    v_tok := m[1];
    if v_tok ~ '[A-Za-z]' and length(regexp_replace(v_tok, '[^0-9]', '', 'g')) >= 4  -- fixed: the shape of an identity code (a letter and four digits)
       and not exists (select 1 from search.course_documents d where lower(d.course_code) = lower(v_tok)) then
      v_t := regexp_replace(v_t, '\m' || v_tok || '\M', ' ', 'g');
    end if;
  end loop;
  if v_t <> v_before then v_kinds := v_kinds || 'identity_code'::text; v_n := v_n + 1; end if;
  -- phone numbers (after identity codes, so a code's digits never join a number): 7 to 15 digits with separators. Years and amounts are set aside
  -- first (each replaced by a digit-free placeholder and put back after), so "2027 2028" or "under $40,000" is never read as, or joined into, a number
  v_before := v_t;
  loop
    m := regexp_match(v_t, '(\$\s?[0-9][0-9,]*(\.[0-9]+)?|\m[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?|\m(19|20)[0-9]{2}\M)');
    exit when m is null or cardinality(v_keep) >= 50;  -- fixed: a bound on the loop over one typed search
    v_keep := v_keep || m[1];
    v_t := overlay(v_t placing chr(1) || repeat(chr(2), cardinality(v_keep)) || chr(1) from strpos(v_t, m[1]) for length(m[1]));
  end loop;
  for m in select regexp_matches(v_t, '(\+?\(?[0-9]+\)?([ .()-]{1,2}[0-9]+)+)', 'g') loop
    v_digits := length(regexp_replace(m[1], '[^0-9]', '', 'g'));
    if v_digits between 7 and 15 then v_t := replace(v_t, m[1], ' '); end if;  -- fixed: the digit count of a phone number
  end loop;
  for v_i in reverse coalesce(cardinality(v_keep), 0) .. 1 loop
    v_t := replace(v_t, chr(1) || repeat(chr(2), v_i) || chr(1), v_keep[v_i]);
  end loop;
  if v_t <> v_before then v_kinds := v_kinds || 'phone'::text; v_n := v_n + 1; end if;
  -- given names held on proposals that are not words of the course search vocabulary
  v_before := v_t;
  for v_tok in select distinct lower(w) from regexp_split_to_table(v_t, '[^A-Za-z''-]+') w
                where length(w) >= v_minlen
                  and lower(w) in (select lower(btrim(p.given_name)) from pipeline.portal_proposals p where btrim(coalesce(p.given_name, '')) <> '') loop
    if plainto_tsquery('english', v_tok)::text = '' or exists (select 1 from search.course_documents d where d.search_tsv @@ plainto_tsquery('english', v_tok)) then
      continue;  -- a catalogue word (or a stop word) stays
    end if;
    v_t := regexp_replace(v_t, '\m' || v_tok || '\M', ' ', 'gi');
  end loop;
  if v_t <> v_before then v_kinds := v_kinds || 'given_name'::text; v_n := v_n + 1; end if;
  return jsonb_build_object('clean', btrim(regexp_replace(v_t, '\s+', ' ', 'g')), 'removed_kinds', to_jsonb(v_kinds), 'removed', v_n);
end $function$;
comment on function security.portal_query_scrub_v1(text) is 'CF-247 s1482 (S6c): typed Portal search text with personal details removed (email, web address with a path, phone, date, student reference, identity-like code, proposal given name not in the catalogue vocabulary); returns {clean, removed_kinds[], removed}; nothing removed is kept. Granted to nobody.';
revoke all on function security.portal_query_scrub_v1(text) from public, anon, authenticated;

do $w$
declare d text; a text;
begin
  d := pg_get_functiondef('public.portal_activity_touch_v1(jsonb)'::regprocedure);
  if md5(d) <> 'b4e06a36a315ed79c15e1b8b75690614' then raise exception 'CF-247 s1482: portal_activity_touch_v1 is not the s1481 definition this edit was written against'; end if;
  a := $o$  if v_label = '' then v_label := v_ref; end if;$o$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'CF-247 s1482: touch edit point not found exactly once'; end if;
  execute replace(d, a, a || $o$
  if v_kind = 'courses_search' then  -- s1482 (S6c): a search is stored only after the scrub
    v_ref := left(security.portal_query_scrub_v1(v_ref)->>'clean', 200);  -- fixed: the column's own limit
    v_label := left(security.portal_query_scrub_v1(v_label)->>'clean', 200);  -- fixed: the column's own limit
    if v_state->>'q' is not null then v_state := jsonb_set(v_state, '{q}', to_jsonb(security.portal_query_scrub_v1(v_state->>'q')->>'clean')); end if;
    if v_ref = '' then raise exception 'activity needs a reference' using errcode = '22023'; end if;
    if v_label = '' then v_label := v_ref; end if;
  end if;$o$);
end $w$;

do $p$
declare v jsonb := security.consumer_api_check_v1(); b record; r jsonb;
begin
  select * into b from s1482_before;
  if position('security.portal_query_scrub_v1(v_ref)' in pg_get_functiondef('public.portal_activity_touch_v1(jsonb)'::regprocedure)) = 0 then raise exception 'post-check: touch does not scrub'; end if;
  r := security.portal_query_scrub_v1('nursing masters melbourne a.student@example.com +61 412 345 678 03/04/2005 SS-000123 N1234567 2027-2028');
  if r->>'clean' <> 'nursing masters melbourne 2027-2028' then raise exception 'post-check: scrub left %', r->>'clean'; end if;
  if (select array_agg(x order by x) from jsonb_array_elements_text(r->'removed_kinds') x) <> array['date', 'email', 'identity_code', 'phone', 'student_reference'] then raise exception 'post-check: kinds %', r->'removed_kinds'; end if;
  if (security.portal_query_scrub_v1('engineering under $40,000 per year intake March 2027')->>'clean') <> 'engineering under $40,000 per year intake March 2027' then raise exception 'post-check: a plain search was changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron or (select count(*) from pipeline.portal_activity) <> b.activity then raise exception 'post-check: locks, cron or activity changed'; end if;
  if pg_catalog.has_function_privilege('authenticated', 'security.portal_query_scrub_v1(text)'::regprocedure, 'execute') or pg_catalog.has_function_privilege('anon', 'security.portal_query_scrub_v1(text)'::regprocedure, 'execute') then
    raise exception 'post-check: a client role can run the scrub';
  end if;
end $p$;
