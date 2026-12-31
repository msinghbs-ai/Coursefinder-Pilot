-- CF-247 s2362 Guide-OneRowByName (COORD-S1 release 648 section 1; takes in EntryTable-OneRowByName and Start-OneRowByName). Database only: no reader image.
--   One row of a university's own stored guide or table gives a named course its start dates, or the entry mark of its study level for one country.
--   Off unless the university's own rule is set: intakes.guide_row_starts (starts) or aer.guide_row_marks (marks). The rule names the document's address, the words
--   by which it is for international students, and how a row is laid out. No address, name, code, word list or pattern of any university is written here.
--   What is read: the signed page text of the stored copy's own bytes (route page_text_v1); for a mark, also the signed table reading of the same bytes, whose
--   cell must stand under the course's own study level. A copy whose address is a PDF and whose bytes are not one is a machine's rendering and is never read.
--   The edition (S1-Acceptance, 31 Dec 2026 19:25): the rule names the words by which the document shows its edition, for one reporting year. Another reporting year, or words that are not on the copy: held.
--   A mark carries the document's own sentence on what its marks stand for (the rule's note line); no note, no mark, and both feeds must show it with the mark.
--   A start: the row holds the course's own registration code once (or its exact unique title), each month in it is unmarked, and the approved calendar has exactly
--   one start in that month of the reporting year (security.d74_rule_b_v1; a day is never inferred).
--   Written only for named courses, after a preview, with one receipt a row, and read back on both feeds.
-- Replaces: security.reader_rule_check_v1(text,text,jsonb,uuid) (in place: one branch added for the two new keys)
-- Retires: none
-- Guards: CF-247 s2362
set local lock_timeout = '10s';
set local statement_timeout = '110s';

do $pre$
begin
  if md5((select prosrc from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) <> '38242ef0f342ce1537f565cc3de771bb' then
    raise exception 's2362 pre-flight: security.reader_rule_check_v1 is not the definition this change was made on'; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('guide_row_rule_v1', 'guide_row_copy_v1', 'guide_row_find_v1', 'guide_row_start_proofs_v1',
             'guide_row_mark_proofs_v1', 'admit_now_guide_rows_v1', 'guide_row_start_put_back_v1')) then raise exception 's2362 pre-flight: a function of this change already exists'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('intakes', 'guide_row_starts', 'Starts from one row of the university''s own guide',
        'One line per part, "part=regular expression". address: the address of the guide or table (one document). international: words the document prints that show it is for international students. edition:<year>: the words by which the document shows its edition, for one reporting year; in another year, or without the words on the copy, every course is held. row: one table row; write {code} where the registration code stands, or {title} where the exact course title stands, and put the start months in the one capture group. Several row lines may be given, one for each layout in the document; a course must fit exactly one. A month with a mark beside it (a footnote) is held. The day comes from the approved calendar only.',
        'text_list', null, 4, 'lines', 'security.guide_row_start_proofs_v1 (s2362 Guide-OneRowByName)', true, 78, 'CF-247 s2362 Guide-OneRowByName (COORD-S1 release 648 section 1)'),
       ('aer', 'guide_row_marks', 'Entry mark by country from one row of the university''s own table',
        'One line per part, "part=regular expression". address: the address of the table (one document). international: words the document prints that show it is for international students. edition:<year>: the words by which the document shows its edition, for one reporting year; in another year, or without the words on the copy, every course is held. note: the document''s own sentence on what its marks stand for; it goes with every mark, and a mark whose note a feed does not show is not written. row:country|scale|level|qualification: one row of the table, from the country''s name to the end of the cell, with the mark in the one capture group. country is the two-letter code, scale is percentage, points, aggregate, gpa or rank, level is the study level as the platform names it and as the column is headed, qualification is as printed. The signed table reading must hold the same cell under that level.',
        'text_list', null, 5, 'lines', 'security.guide_row_mark_proofs_v1 (s2362 Guide-OneRowByName)', true, 101, 'CF-247 s2362 Guide-OneRowByName (COORD-S1 release 648 section 1)')
on conflict (field, rule_key) do nothing;

create function security.guide_row_rule_v1(p_rule jsonb, p_part text)
 returns jsonb
 language plpgsql
 immutable
 set search_path to ''
as $function$
-- CF-247 s2362: the lines of intakes.guide_row_starts (part start) or aer.guide_row_marks (part mark) read into their parts; problem names the first line that does not fit
declare x text; v_role text; v_re text; v_bad text; f text[]; v_addr text; v_int text; v_ed text; v_year int; v_note text; v_rows jsonb := '[]'::jsonb; v_groups int;
begin
  if jsonb_typeof(p_rule) is distinct from 'array' then return jsonb_build_object('problem', 'a list of lines is needed'); end if;
  for x in select e from jsonb_array_elements_text(p_rule) e loop
    v_role := btrim(split_part(x, '=', 1)); v_re := btrim(substr(x, strpos(x, '=') + 1)); v_bad := null;
    if strpos(x, '=') = 0 or v_re = '' then v_bad := 'needs a part, = and a regular expression';
    else
      begin perform '' ~ replace(replace(v_re, '{code}', '0'), '{title}', '0'); exception when others then v_bad := 'the regular expression is not valid'; end;
    end if;
    v_groups := (select count(*) from regexp_matches(regexp_replace(v_re, '\\.', '', 'g'), '\((?!\?)', 'g'));
    if v_bad is not null then null;
    elsif v_role = 'address' then if v_addr is not null then v_bad := 'one address line'; else v_addr := v_re; end if;
    elsif v_role = 'international' then if v_int is not null then v_bad := 'one international line'; else v_int := v_re; end if;
    elsif v_role like 'edition:%' then
      if v_ed is not null then v_bad := 'one edition line'; elsif v_role !~ '^edition:20[0-9]{2}$' then v_bad := 'the edition names one reporting year, edition:<year>';
      else v_ed := v_re; v_year := right(v_role, 4)::int; end if;
    elsif v_role = 'note' and p_part = 'mark' then if v_note is not null then v_bad := 'one note line'; else v_note := v_re; end if;
    elsif v_groups <> 1 and (v_role = 'row' or left(v_role, 4) = 'row:') then v_bad := 'a row has exactly one capture group';
    elsif v_role = 'row' and p_part = 'start' then
      if (strpos(v_re, '{code}') > 0) = (strpos(v_re, '{title}') > 0) then v_bad := 'a row names {code} or {title}, one of them';
      else v_rows := v_rows || jsonb_build_object('by', case when strpos(v_re, '{code}') > 0 then 'code' else 'title' end, 're', v_re); end if;
    elsif left(v_role, 4) = 'row:' and p_part = 'mark' then
      f := array(select btrim(y) from unnest(string_to_array(substr(v_role, 5), '|')) with ordinality u(y, o) order by u.o);
      if cardinality(f) <> 4 then v_bad := 'a row names country|scale|level|qualification';
      elsif f[1] !~ '^[A-Z]{2}$' then v_bad := 'the country is its two-letter code';
      elsif f[2] not in ('percentage', 'points', 'aggregate', 'gpa', 'rank') then v_bad := 'the scale is percentage, points, aggregate, gpa or rank';
      elsif f[3] = '' or f[4] = '' then v_bad := 'the level and the qualification have a name';
      else v_rows := v_rows || jsonb_build_object('country', f[1], 'scale', f[2], 'level', f[3], 'qualification', f[4], 're', v_re); end if;
    else v_bad := case p_part when 'start' then 'the part is address, international, edition:<year> or row' else 'the part is address, international, edition:<year>, note or row:country|scale|level|qualification' end;
    end if;
    if v_bad is not null then return jsonb_build_object('problem', left(x, 120) || ': ' || v_bad); end if;  -- fixed: display width of the line
  end loop;
  if v_addr is null or v_int is null or jsonb_array_length(v_rows) = 0 then return jsonb_build_object('problem', 'one address line, one international line and at least one row line are needed'); end if;
  if v_ed is null then return jsonb_build_object('problem', 'one edition line is needed: edition:<year>=the words by which the document shows its edition'); end if;
  if p_part = 'mark' and v_note is null then return jsonb_build_object('problem', 'one note line is needed: the document''s own words on what its marks stand for'); end if;
  return jsonb_strip_nulls(jsonb_build_object('address', v_addr, 'international', v_int, 'edition', v_ed, 'year', v_year, 'note', v_note, 'rows', v_rows));
end $function$;

create function security.guide_row_copy_v1(p_provider uuid, p_rule jsonb)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- CF-247 s2362: the one document the rule names: its newest stored copy that is the document itself, and the signed page text of exactly those bytes. hold: why there is none
declare e record; v_n int; v_urls int; v_render int; v_text text; v_job uuid; v_same uuid[]; v_note text;
begin
  -- the rule stands for one edition and one reporting year; in another year it proves nothing until the university's rule names that year's edition
  if (p_rule ->> 'year')::int is distinct from security.d74_reporting_year_v1() then return jsonb_build_object('hold', 'GUIDE_EDITION_ANOTHER_YEAR'); end if;
  select count(*) filter (where not z.rendered), count(distinct z.source_url) filter (where not z.rendered), count(*) filter (where z.rendered) into v_n, v_urls, v_render
    from (select a.source_url, a.source_url ~* '\.pdf([?#]|$)' and a.mime_type is distinct from 'application/pdf' rendered from pipeline.evidence_artifacts a
           where a.entity_id = p_provider and a.source_url ~ (p_rule ->> 'address') and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now())) z;
  if v_n = 0 then return jsonb_build_object('hold', case when v_render > 0 then 'GUIDE_COPY_IS_A_RENDERING' else 'GUIDE_NOT_STORED' end); end if;
  if v_urls > 1 then return jsonb_build_object('hold', 'GUIDE_ADDRESS_AMBIGUOUS', 'addresses', v_urls); end if;
  select a.id, a.source_url, a.content_hash, a.captured_at, a.created_at into e from pipeline.evidence_artifacts a
   where a.entity_id = p_provider and a.source_url ~ (p_rule ->> 'address') and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now())
     and not (a.source_url ~* '\.pdf([?#]|$)' and a.mime_type is distinct from 'application/pdf')
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc, a.id limit 1;
  if security.provider_page_host_v1(p_provider, e.source_url) is distinct from 'own' then return jsonb_build_object('hold', 'COPY_NOT_OWN_HOST'); end if;
  if security.d74_domestic_course_url_v2(p_provider, e.source_url) then return jsonb_build_object('hold', 'DOMESTIC_VIEW_SELECTED'); end if;
  -- a reading of the same bytes stands for this copy, whichever capture of them was read
  v_same := array(select a.id from pipeline.evidence_artifacts a where a.source_url = e.source_url and a.content_hash = e.content_hash);
  select r.job_id, r.output ->> 'text' into v_job, v_text from pipeline.reader_job_results r
   where r.evidence_id = any (v_same) and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash and nullif(r.output ->> 'text', '') is not null
     and security.page_text_complete_v1(r.evidence_id, e.content_hash) order by r.recorded_at desc, r.job_id limit 1;
  if v_text is null then return jsonb_build_object('hold', 'PAGE_TEXT_NOT_READ', 'evidence_id', e.id); end if;
  if v_text !~ (p_rule ->> 'international') then return jsonb_build_object('hold', 'INTERNATIONAL_NOT_PRINTED', 'evidence_id', e.id); end if;
  if v_text !~ (p_rule ->> 'edition') then return jsonb_build_object('hold', 'EDITION_NOT_PRINTED', 'evidence_id', e.id); end if;
  if p_rule ? 'note' then
    if regexp_count(v_text, p_rule ->> 'note') <> 1 then return jsonb_build_object('hold', 'NOTE_NOT_PRINTED_ONCE', 'evidence_id', e.id); end if;
    v_note := btrim(regexp_replace(regexp_substr(v_text, p_rule ->> 'note'), '\s+', ' ', 'g'));
    if length(v_note) not between 20 and 600 then return jsonb_build_object('hold', 'NOTE_NOT_A_SENTENCE', 'evidence_id', e.id); end if;  -- fixed: a sentence or two, never a word or a page
  end if;
  return jsonb_build_object('evidence_id', e.id, 'url', e.source_url, 'sha', e.content_hash, 'same', to_jsonb(v_same), 'reading', v_job, 'text', v_text, 'note', v_note,
                            'edition', jsonb_build_object('year', p_rule -> 'year', 'words', regexp_substr(v_text, p_rule ->> 'edition')));
end $function$;

create function security.guide_row_find_v1(p_text text, p_re text)
 returns jsonb
 language plpgsql
 immutable
 set search_path to ''
as $function$
-- CF-247 s2362: the one place of the text a row line matches: its words, where they stand and what its group holds. times: how often it matches
declare v_n int := regexp_count(p_text, p_re); v_at int; v_row text;
begin
  if v_n <> 1 then return jsonb_build_object('times', v_n); end if;
  v_at := regexp_instr(p_text, p_re); v_row := regexp_substr(p_text, p_re);
  return jsonb_build_object('times', 1, 'start', v_at, 'quote', v_row, 'held', regexp_substr(p_text, p_re, 1, 1, '', 1), 'held_at', regexp_instr(p_text, p_re, 1, 1, 0, '', 1));
end $function$;

create function security.guide_row_start_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, reading uuid, url text, start_month integer, start_date date, intake_label text, intake_year integer, quote text, start_at integer, reason text, existing_id uuid, detail jsonb)
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- CF-247 s2362: for each named course, the starts its own row of the university's guide proves (ROW_VERIFIED), or why not. Writes nothing
declare r record; v_pid uuid; v_rule jsonb; v_copy jsonb; v_text text; v_reason text; x jsonb; v_hit jsonb; v_one jsonb; v_hits int; v_re text; v_flat text; v_words text[]; w text; v_name text; v_mark boolean; m int;
  v_months int[]; v_marked int[]; v_unread text; v_year int := security.d74_reporting_year_v1(); v_dates date[]; v_rb jsonb; v_rx text; v_aud jsonb; v_live record; v_title int; v_before text;
begin
  select '\m(' || string_agg(distinct lower(z.a), '|') || ')\M' into v_rx
    from (select to_char(make_date(2000, g, 1), 'FMMonth') a from generate_series(1, 12) g union all select to_char(make_date(2000, g, 1), 'Mon') from generate_series(1, 12) g) z;
  for r in select u.id rid, c.id, c.provider_id pid, c.course_code, c.canonical_title title, c.lifecycle_status from (select distinct z id from unnest(coalesce(p_courses, '{}'::uuid[])) z where z is not null) u
             left join catalogue.courses c on c.id = u.id order by c.provider_id, u.id loop
    if v_pid is distinct from r.pid or v_rule is null then
      v_pid := r.pid; v_copy := null; v_text := null;
      v_rule := security.guide_row_rule_v1(security.reader_rule_v1(r.pid, 'intakes', 'guide_row_starts', null), 'start');
      if not v_rule ? 'problem' then v_copy := security.guide_row_copy_v1(r.pid, v_rule); v_text := v_copy ->> 'text'; end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := (v_copy ->> 'evidence_id')::uuid; reading := (v_copy ->> 'reading')::uuid; url := v_copy ->> 'url';
    start_month := null; start_date := null; intake_label := null; intake_year := null; quote := null; start_at := null; existing_id := null; detail := null;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_rule ? 'problem' then 'RULE_NOT_SET'
      when exists (select 1 from pipeline.manual_locks k where (k.entity = 'course' and k.entity_id = r.id or k.entity = 'provider' and k.entity_id = r.pid) and k.field in ('intakes', 'intake', 'all')) then 'MANUAL_LOCK'
      when v_copy ? 'hold' then v_copy ->> 'hold'
      else upper(security.calendar_level_in_scope_v1(r.id, security.intakes_calendar_scope_v1(r.pid))) end;
    if v_reason is null then
      -- the course's own page says it is not open to international students: no table opens it
      select security.page_audience_outcome_v1(r.pid, g.evidence_id) into v_aud from pipeline.coverage_course_pages g where g.course_id = r.id and g.status = 'bound' and g.evidence_id is not null order by g.bound_at desc nulls last limit 1;
      if v_aud ->> 'outcome' = 'not_offered' then v_reason := 'AUDIENCE_NOT_OFFERED'; detail := v_aud; end if;
    end if;
    v_hit := null; v_hits := 0;
    if v_reason is null then
      select count(*) into v_title from catalogue.courses o where o.provider_id = r.pid and o.lifecycle_status = 'active' and lower(btrim(o.canonical_title)) = lower(btrim(r.title));
      for x in select e from jsonb_array_elements(v_rule -> 'rows') e loop
        if x ->> 'by' = 'code' then
          if coalesce(r.course_code, '') !~ '^[0-9A-Za-z]{5,}$' then continue; end if;
          v_re := replace(x ->> 're', '{code}', '\m' || r.course_code || '\M');
        else
          if v_title <> 1 or nullif(btrim(r.title), '') is null then continue; end if;
          v_re := replace(x ->> 're', '{title}', regexp_replace(regexp_replace(btrim(r.title), '([^A-Za-z0-9[:space:]])', '\\\1', 'g'), '\s+', '\\s+', 'g'));
        end if;
        v_one := security.guide_row_find_v1(v_text, v_re);
        v_hits := v_hits + (v_one ->> 'times')::int;
        if (v_one ->> 'times')::int = 1 then v_hit := v_one || jsonb_build_object('by', x ->> 'by'); end if;
      end loop;
      if v_hits = 0 then v_reason := case when regexp_count(v_text, '\m' || r.course_code || '\M') > 0 then 'ROW_NOT_READ' else 'NOT_IN_GUIDE' end;
      elsif v_hits > 1 then v_reason := 'ROW_NOT_ONE';
      elsif v_hit ->> 'by' = 'code' and regexp_count(v_text, '\m' || r.course_code || '\M') <> 1 then v_reason := 'CODE_NOT_ONCE_IN_GUIDE';
      -- a title starts its line, and no longer title of the university stands there
      elsif v_hit ->> 'by' = 'title' and (substr(v_text, (v_hit ->> 'start')::int - 1, 1) not in ('', E'\n') or exists (select 1 from catalogue.courses o where o.provider_id = r.pid and o.lifecycle_status = 'active'
              and length(btrim(o.canonical_title)) > length(btrim(r.title)) and strpos(regexp_replace(lower(v_hit ->> 'quote'), '\s+', ' ', 'g'), lower(btrim(o.canonical_title))) = 1)) then v_reason := 'TITLE_NOT_WHOLE';
      -- the row is one course's: no other code-like word (five digits or more) stands in it
      elsif exists (select 1 from regexp_matches(v_hit ->> 'quote', '\m[0-9A-Z]{6,}\M', 'g') o where o[1] <> r.course_code and length(regexp_replace(o[1], '[^0-9]', '', 'g')) >= 5) then v_reason := 'ROW_HOLDS_ANOTHER_CODE';
      elsif length(v_hit ->> 'quote') > 300 then v_reason := 'ROW_TOO_LONG';  -- fixed: the quote column's own width
      elsif exists (select 1 from regexp_matches(v_hit ->> 'quote', '\m20[0-9]{2}\M', 'g') o where o[1]::int <> v_year) then v_reason := 'ROW_NAMES_ANOTHER_YEAR';
      end if;
    end if;
    if v_reason is null then
      -- the months: every word of the group is a month; a sign right after one (or alone after it) marks it, and a marked month is held
      v_flat := btrim(regexp_replace(coalesce(v_hit ->> 'held', ''), '[[:space:],;/&]+|\mand\M', ' ', 'g'));
      v_words := string_to_array(regexp_replace(v_flat, ' +', ' ', 'g'), ' '); v_months := '{}'; v_marked := '{}'; v_unread := null;
      foreach w in array coalesce(v_words, '{}'::text[]) loop
        v_name := lower(substring(w from '^[A-Za-z]+')); v_mark := w !~ '^[A-Za-z]+\.?$';
        if v_name is null then  -- a sign on its own belongs to the month before it
          if cardinality(v_months) = 0 then v_unread := w; exit; end if;
          v_marked := v_marked || v_months[cardinality(v_months)]; continue;
        end if;
        m := (select g from generate_series(1, 12) g where v_name in (lower(to_char(make_date(2000, g, 1), 'FMMonth')), lower(to_char(make_date(2000, g, 1), 'Mon'))));
        if m is null then v_unread := w; exit; end if;
        v_months := v_months || m; if v_mark then v_marked := v_marked || m; end if;
      end loop;
      -- the list is whole: no month of the row stands outside the group, and none stands right before the row
      v_before := regexp_replace(lower(substr(v_text, greatest(1, (v_hit ->> 'start')::int - 14), least(14, (v_hit ->> 'start')::int - 1))), '[^a-z]+$', '');  -- fixed: one month's name and its comma
      if v_unread is not null then v_reason := 'START_WORDS_NOT_READ'; detail := jsonb_build_object('word', v_unread);
      elsif cardinality(v_months) = 0 then v_reason := 'NO_START_IN_ROW';
      elsif regexp_count(lower(v_hit ->> 'quote'), v_rx) <> cardinality(v_months) or v_before ~ (v_rx || '$') then v_reason := 'START_LIST_NOT_WHOLE'; end if;
    end if;
    if v_reason is not null then
      reason := v_reason; quote := left(v_hit ->> 'quote', 300); start_at := (v_hit ->> 'start')::int;
      if v_hits > 1 then detail := jsonb_build_object('places', v_hits); end if;
      return next; continue;
    end if;
    for m in select distinct z from unnest(v_months) z order by z loop
      start_month := m; intake_year := v_year; intake_label := to_char(make_date(2000, m, 1), 'FMMonth'); quote := v_hit ->> 'quote'; start_at := (v_hit ->> 'start')::int; start_date := null; existing_id := null; detail := null;
      if m = any (v_marked) then reason := 'START_HAS_A_NOTE'; return next; continue; end if;
      v_dates := array(select distinct s.on_date from security.calendar_dated_periods_v2(r.pid) s where s.kind = 'start' and s.year = v_year and s.year_ok is not false and extract(month from s.on_date) = m and extract(year from s.on_date) = v_year);
      if cardinality(v_dates) <> 1 then
        reason := case when cardinality(v_dates) = 0 then 'CALENDAR_HAS_NO_START' else 'CALENDAR_HAS_MORE_STARTS' end; detail := jsonb_build_object('dates', to_jsonb(v_dates)); return next; continue;
      end if;
      start_date := v_dates[1];
      v_rb := security.d74_rule_b_v1(r.pid, v_year, 'month', '', v_hit ->> 'held', v_dates[1]);
      if v_rb ->> 'reason' is not null then reason := v_rb ->> 'reason'; detail := v_rb; return next; continue; end if;
      detail := jsonb_build_object('calendar', v_rb, 'found_by', v_hit ->> 'by', 'sha', v_copy ->> 'sha', 'edition', v_copy -> 'edition', 'words', v_hit ->> 'held');
      select count(*) filter (where i.start_date = v_dates[1]) same, count(*) filter (where i.start_date <> v_dates[1] and extract(month from i.start_date) = m and extract(year from i.start_date) = v_year) other,
             count(*) filter (where i.start_date is null and coalesce(i.intake_year, v_year) = v_year and i.campus_id is null and lower(btrim(i.intake_label)) in (lower(to_char(v_dates[1], 'FMMonth')), lower(to_char(v_dates[1], 'Mon')))) undated,
             (array_agg(i.id order by i.id) filter (where i.start_date is null and coalesce(i.intake_year, v_year) = v_year and i.campus_id is null and lower(btrim(i.intake_label)) in (lower(to_char(v_dates[1], 'FMMonth')), lower(to_char(v_dates[1], 'Mon')))))[1] undated_id
        into v_live from catalogue.course_intakes i where i.course_id = r.id and i.status = 'active';
      reason := case when v_live.same > 0 then 'ALREADY' when v_live.other > 0 then 'DIFFERENT_LIVE_START' when v_live.undated > 1 then 'UNDATED_ROWS_NOT_ONE'
                     when exists (select 1 from catalogue.course_intakes i join pipeline.evidence_artifacts a on a.id = i.evidence_id where i.course_id = r.id and i.status = 'withdrawn' and i.start_date = v_dates[1] and a.content_hash = v_copy ->> 'sha')
                       then 'WITHDRAWN_BEFORE' else 'ROW_VERIFIED' end;
      if reason = 'ROW_VERIFIED' then existing_id := v_live.undated_id; end if;
      return next;
    end loop;
  end loop;
end $function$;

create function security.guide_row_mark_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, reading uuid, url text, country_code text, qualification text, scale text, mark text, mark_value numeric, unit_printed boolean, quote text, start_at integer, reason text, detail jsonb)
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- CF-247 s2362: for each named course, the entry marks the university's own country table gives its study level (ROW_VERIFIED), or why not. Writes nothing
declare r record; v_pid uuid; v_rule jsonb; v_copy jsonb; v_text text; v_reason text; x jsonb; v_hit jsonb; v_cells jsonb; v_table uuid; v_country record; v_row text; v_own text; v_n int; v_live jsonb; v_aud jsonb; v_any boolean;
begin
  for r in select u.id rid, c.id, c.provider_id pid, c.lifecycle_status, l.name level from (select distinct z id from unnest(coalesce(p_courses, '{}'::uuid[])) z where z is not null) u
             left join catalogue.courses c on c.id = u.id left join ref.study_levels l on l.id = c.study_level_id order by c.provider_id, u.id loop
    if v_pid is distinct from r.pid or v_rule is null then
      v_pid := r.pid; v_copy := null; v_text := null; v_cells := null; v_table := null;
      v_rule := security.guide_row_rule_v1(security.reader_rule_v1(r.pid, 'aer', 'guide_row_marks', null), 'mark');
      if not v_rule ? 'problem' then v_copy := security.guide_row_copy_v1(r.pid, v_rule); v_text := v_copy ->> 'text'; end if;
      if v_text is not null then
        -- the newest proven table reading of the same bytes: every cell it gave, kept or left out, as it prints them ("| heading: first cell | heading: cell |")
        select t.job_id, (select jsonb_agg(z ->> 'quote') from (select e from jsonb_array_elements(case when jsonb_typeof(t.output #> '{result,rows}') = 'array' then t.output #> '{result,rows}' else '[]'::jsonb end) e
                           union all select e from jsonb_array_elements(case when jsonb_typeof(t.output #> '{result,dropped}') = 'array' then t.output #> '{result,dropped}' else '[]'::jsonb end) e) y(z)) into v_table, v_cells
          from pipeline.reader_job_results t where t.evidence_id in (select (s #>> '{}')::uuid from jsonb_array_elements(v_copy -> 'same') s) and t.route = 'entry_tables_v1' and t.status = 'ok'
           and t.evidence_sha256 = v_copy ->> 'sha' and t.output -> 'proven' = 'true'::jsonb order by t.recorded_at desc, t.job_id limit 1;
      end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := (v_copy ->> 'evidence_id')::uuid; reading := (v_copy ->> 'reading')::uuid; url := v_copy ->> 'url';
    country_code := null; qualification := null; scale := null; mark := null; mark_value := null; unit_printed := null; quote := null; start_at := null; detail := null;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_rule ? 'problem' then 'RULE_NOT_SET'
      when exists (select 1 from pipeline.manual_locks k where (k.entity = 'course' and k.entity_id = r.id or k.entity = 'provider' and k.entity_id = r.pid) and k.field in ('entry_matrix', 'entry_requirements', 'all')) then 'MANUAL_LOCK'
      when v_copy ? 'hold' then v_copy ->> 'hold'
      when v_cells is null then 'TABLE_NOT_READ' end;
    if v_reason is null then
      select security.page_audience_outcome_v1(r.pid, g.evidence_id) into v_aud from pipeline.coverage_course_pages g where g.course_id = r.id and g.status = 'bound' and g.evidence_id is not null order by g.bound_at desc nulls last limit 1;
      if v_aud ->> 'outcome' = 'not_offered' then v_reason := 'AUDIENCE_NOT_OFFERED'; detail := v_aud; end if;
    end if;
    if v_reason is not null then reason := v_reason; return next; continue; end if;
    v_any := false;
    for x in select e from jsonb_array_elements(v_rule -> 'rows') e where lower(e ->> 'level') = lower(r.level) loop
      v_any := true; country_code := x ->> 'country'; qualification := x ->> 'qualification'; scale := x ->> 'scale'; mark := null; mark_value := null; unit_printed := null; quote := null; start_at := null; detail := null; reason := null;
      select k.id, k.name into v_country from ref.countries k where k.iso_alpha2 = x ->> 'country';
      v_hit := security.guide_row_find_v1(v_text, x ->> 're');
      if v_country.id is null then reason := 'COUNTRY_UNKNOWN';
      elsif (v_hit ->> 'times')::int <> 1 then reason := case when (v_hit ->> 'times')::int = 0 then 'NOT_IN_GUIDE' else 'ROW_NOT_ONE' end;
      else
        quote := v_hit ->> 'quote'; start_at := (v_hit ->> 'start')::int; mark := btrim(v_hit ->> 'held'); v_row := lower(btrim(regexp_replace(quote, '\s+', ' ', 'g')));
        v_own := lower(btrim(regexp_replace(regexp_replace(qualification, '^' || regexp_replace(v_country.name, '([^A-Za-z0-9[:space:]])', '\\\1', 'g') || '\s*-\s*', '', 'i'), '\s+', ' ', 'g')));  -- the printed name, without a leading "Country - "
        unit_printed := v_row ~ '%|per ?cent|point|scale|out of';
        mark_value := case when mark ~ '^[0-9]+(\.[0-9]+)?%?$' then rtrim(mark, '%')::numeric end;
        -- the same cell stands under the course's own study level in the signed table reading, in this country's row
        v_n := (select count(distinct c.cell) from (select lower(btrim(regexp_replace(m[2], '\s+', ' ', 'g'))) head, lower(btrim(regexp_replace(m[1], '\s+', ' ', 'g'))) first, lower(btrim(regexp_replace(m[3], '\s+', ' ', 'g'))) cell
                  from jsonb_array_elements_text(v_cells) q, regexp_match(q, '^\| [^:|]+: ([^|]+) \| ([^:|]+): (.*?) ?\|?$') m) c
                 where c.first = lower(v_country.name) and c.head = lower(r.level) and c.cell <> '' and right(v_row, length(c.cell)) = c.cell and strpos(c.cell, lower(mark)) > 0);
        reason := case
          when length(quote) > 300 then 'ROW_TOO_LONG'  -- fixed: the quote column's own width
          when mark_value is null or scale = 'percentage' and mark_value > 100 then 'MARK_NOT_A_NUMBER'
          when strpos(v_row, lower(v_country.name)) <> 1 then 'COUNTRY_NOT_IN_ROW'
          when strpos(v_row, v_own) = 0 or strpos(v_row, v_own) > strpos(v_row, lower(mark)) then 'QUALIFICATION_NOT_IN_ROW'
          when v_n <> 1 then 'LEVEL_NOT_PROVED' end;
        if reason is null then
          select jsonb_agg(jsonb_build_object('id', p.id, 'mark', p.min_grade, 'value', p.min_value, 'scale', p.grade_scale, 'qualification', p.qualification_name, 'own', p.provenance ->> 'contract' = 's2362')) into v_live
            from catalogue.provider_entry_matrix p where p.course_id = r.id and p.status = 'active' and p.country_code = x ->> 'country'
             and (p.provenance ->> 'contract' is distinct from 's2362' or lower(btrim(p.qualification_name)) = lower(x ->> 'qualification'));
          reason := case
            when security.entry_resolve_v1(r.id, x ->> 'country') ->> 'step' = '1' then 'COURSE_OVERRIDE_FIRST'  -- the course's own condition answers first: a new row would not show
            when exists (select 1 from jsonb_array_elements(coalesce(v_live, '[]'::jsonb)) l where not coalesce((l ->> 'own')::boolean, false)) then 'OTHER_LIVE_ROW'
            when exists (select 1 from jsonb_array_elements(coalesce(v_live, '[]'::jsonb)) l where (l ->> 'value')::numeric = mark_value and l ->> 'scale' = x ->> 'scale') then 'ALREADY'
            when v_live is not null then 'DIFFERENT_LIVE_MARK'
            when exists (select 1 from catalogue.provider_entry_matrix w join pipeline.evidence_artifacts a on a.id = w.evidence_id where w.course_id = r.id and w.country_code = x ->> 'country' and w.status = 'inactive' and w.withdrawal_reason is not null
                            and lower(btrim(w.qualification_name)) = lower(x ->> 'qualification') and (a.content_hash = v_copy ->> 'sha' or w.min_value = mark_value and w.grade_scale = x ->> 'scale')) then 'WITHDRAWN_BEFORE'
            else 'ROW_VERIFIED' end;
          detail := case when reason in ('OTHER_LIVE_ROW', 'DIFFERENT_LIVE_MARK') then v_live when reason = 'ROW_VERIFIED' then jsonb_build_object('table_reading', v_table, 'sha', v_copy ->> 'sha', 'edition', v_copy -> 'edition', 'note', v_copy ->> 'note', 'level', r.level) end;
        end if;
      end if;
      return next;
    end loop;
    if not v_any then reason := 'NO_ROW_FOR_THIS_LEVEL'; detail := jsonb_build_object('level', r.level); return next; end if;
  end loop;
end $function$;

create function security.admit_now_guide_rows_v1(p_courses uuid[], p_part text, p_reason text, p_preview boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s2362: writes the verified rows of security.guide_row_start_proofs_v1 (part start) or security.guide_row_mark_proofs_v1 (part mark) for the named courses. A preview writes
-- nothing. One receipt a row; each course stands alone: when a feed does not show what was written for it, that course's writes are undone and one line says so
declare
  v_course uuid; s record; k record; v_disp text; v_msg text; v_id uuid; v_row jsonb; v_old jsonb; v_event bigint; v_fence jsonb; v_ok boolean; v_wrote uuid[]; v_counts jsonb := '{}'::jsonb; v_rows jsonb := '[]'::jsonb;
  v_done int := 0; v_pub jsonb := '[]'::jsonb; v_kept jsonb; v3 jsonb; v_feed text; v_seen text; v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
  v_until timestamptz := clock_timestamp() + interval '20 seconds';  -- fixed: a short wait, well inside one call
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_part is null or p_part not in ('start', 'mark') then raise exception 'INVALID_INPUT: the part is start or mark' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  -- the feeds are read back in this call, so the one writer of the search documents (the lock security.gdam_publish_v1 asks for) is this call's before anything is written; busy: nothing is written
  if not p_preview then
    while not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) loop
      if clock_timestamp() > v_until then
        return jsonb_build_object('route', 'security.admit_now_guide_rows_v1', 'part', p_part, 'preview', false, 'counts', jsonb_build_object('PUBLISHER_BUSY', cardinality(p_courses)), 'admitted', 0, 'courses', 0, 'rows', '[]'::jsonb, 'publish', '[]'::jsonb);
      end if;
      perform pg_sleep(0.5);
    end loop;
  end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
    v_kept := jsonb_build_object('counts', v_counts, 'rows', v_rows, 'pub', v_pub); v_wrote := '{}'; v_ok := true; v_fence := null;
    begin
      if not p_preview then
        perform pg_advisory_xact_lock(hashtextextended('course_country_rows:' || v_course::text, 0));  -- one writer a course: every proof is made behind its lock
        if p_part = 'start' and exists (select 1 from security.guide_row_start_proofs_v1(array[v_course]) z where z.reason = 'ROW_VERIFIED') then
          v_fence := security.mdg_governed_begin_v1('guide_row_starts:' || v_course, array[v_course], array['intakes'], null);
          v_ok := coalesce(v_fence -> 'claimed', '[]'::jsonb) ? v_course::text;
          if v_ok then perform security.mdg_present_v1(v_fence); end if;
        end if;
      end if;
      if p_part = 'start' then
        for s in select * from security.guide_row_start_proofs_v1(array[v_course]) loop
          v_disp := s.reason; v_id := null; v_event := null; v_msg := null; v_old := null;
          if v_disp = 'ROW_VERIFIED' and not p_preview then
            if not v_ok then v_disp := 'HELD_FENCED';
            else
              begin
                if s.existing_id is not null then
                  select to_jsonb(i) into v_old from catalogue.course_intakes i where i.id = s.existing_id and i.status = 'active' and i.start_date is null for update;
                  update catalogue.course_intakes i set intake_year = s.intake_year, start_date = s.start_date, evidence_id = s.evidence_id
                   where i.id = s.existing_id and v_old is not null returning i.id, to_jsonb(i) into v_id, v_row;
                else
                  insert into catalogue.course_intakes as i (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
                  select s.course_id, s.intake_year, s.intake_label, s.start_date, null, 'active', security.coverage_sweep_source(s.provider_id), s.evidence_id, 1,
                         lower(c.course_code) || ':guide:' || s.start_date::text || ':all' from catalogue.courses c where c.id = s.course_id
                  returning i.id, to_jsonb(i) into v_id, v_row;
                end if;
                if v_id is null or v_row ->> 'start_date' is distinct from s.start_date::text or v_row ->> 'status' is distinct from 'active' then
                  raise exception 'the row was not written as proved' using errcode = 'P0002';
                end if;
                insert into pipeline.admin_control_events (area, action, target, detail, actor)
                values ('intakes', case when v_old is null then 'guide_row_start_insert' else 'guide_row_start_fill' end, v_id::text,
                        jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_guide_rows_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', case when v_old is null then 'insert' else 'fill' end,
                                           'row_id', v_id, 'course_id', s.course_id, 'provider_id', s.provider_id, 'before', v_old, 'after', v_row, 'quote', s.quote, 'start_at', s.start_at, 'reading', s.reading, 'proof', s.detail,
                                           'evidence', jsonb_build_object('id', s.evidence_id, 'sha256', s.detail ->> 'sha', 'url', s.url), 'reason', btrim(p_reason), 'reversible', true,
                                           'reverse', 'security.guide_row_start_put_back_v1(<receipt id>, <reason>)', 'decision', 'COORD-S1 release 648 section 1 (Guide-OneRowByName)'), auth.uid())
                returning id into v_event;
                v_disp := 'ADMITTED'; v_wrote := v_wrote || v_id;
              exception when others then
                get stacked diagnostics v_msg = message_text; v_disp := 'WRITE_REFUSED'; v_event := null; v_id := null;
              end;
            end if;
          end if;
          v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts ->> v_disp)::int, 0) + 1));
          v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('course_id', s.course_id, 'outcome', v_disp, 'month', s.start_month, 'start_date', s.start_date, 'quote', s.quote, 'evidence_id', s.evidence_id,
                      'reading', s.reading, 'row_id', v_id, 'fills', s.existing_id, 'receipt_id', v_event, 'detail', case when v_msg is not null then to_jsonb(left(v_msg, 300)) else s.detail end)));  -- fixed: display width of a refusal
        end loop;
        if v_fence is not null then perform security.mdg_governed_end_v1(v_fence, 'admit_now_guide_rows'); end if;
      else
        for k in select * from security.guide_row_mark_proofs_v1(array[v_course]) loop
          v_disp := k.reason; v_id := null; v_event := null; v_msg := null;
          if v_disp = 'ROW_VERIFIED' and not p_preview then
            begin
              insert into catalogue.provider_entry_matrix as t (provider_id, course_id, course_label, matrix_kind, level_label, study_level_id, country_id, country_code, qualification_name, min_grade, min_value, grade_scale, conditions,
                                                                audience, edition, intake_year, quote, source_url, evidence_id, content_hash, confidence, as_at, status, provenance)
              select k.provider_id, k.course_id, c.canonical_title, 'course_minimum', l.name, c.study_level_id, y.id, k.country_code, k.qualification, k.mark, k.mark_value, k.scale,
                     jsonb_build_object('audience', 'international', 'reader', 'guide_row_marks', 'unit_printed', k.unit_printed, 'note', k.detail ->> 'note'), 'international', null, null, k.quote, k.url, e.id, e.content_hash, 1,
                     coalesce(e.captured_at::date, current_date), 'active',
                     jsonb_build_object('route', 'security.admit_now_guide_rows_v1', 'contract', 's2362', 'rule', 'aer.guide_row_marks', 'reading', k.reading, 'start', k.start_at, 'length', length(k.quote), 'proof', k.detail, 'reason', btrim(p_reason))
                from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id join ref.countries y on y.iso_alpha2 = k.country_code join pipeline.evidence_artifacts e on e.id = k.evidence_id where c.id = k.course_id
              returning t.id, to_jsonb(t) into v_id, v_row;
              if v_id is null then v_disp := 'HELD_FENCED';  -- the write fence holds the university's entry rows for another owner
              else
                insert into pipeline.admin_control_events (area, action, target, detail, actor)
                values ('entry', 'guide_row_mark_insert', v_id::text,
                        jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_guide_rows_v1', 'table', 'catalogue.provider_entry_matrix', 'field', 'aer', 'write', 'insert', 'row_id', v_id, 'course_id', k.course_id,
                                           'provider_id', k.provider_id, 'before', null, 'after', v_row, 'reading', k.reading, 'proof', k.detail, 'reason', btrim(p_reason),
                                           'evidence', jsonb_build_object('id', k.evidence_id, 'sha256', v_row ->> 'content_hash', 'url', k.url), 'reversible', true,
                                           'reverse', 'security.entry_matrix_row_withdraw_v1(array[<row id>], <reason>, <actor>, <approved ref>, <evidence id>)',
                                           'decision', 'COORD-S1 release 648 section 1 (Guide-OneRowByName)'), auth.uid())
                returning id into v_event;
                v_disp := 'ADMITTED'; v_wrote := v_wrote || v_id;
              end if;
            exception when others then
              get stacked diagnostics v_msg = message_text; v_disp := 'WRITE_REFUSED'; v_event := null; v_id := null;
            end;
          end if;
          v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts ->> v_disp)::int, 0) + 1));
          v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('course_id', k.course_id, 'outcome', v_disp, 'country', k.country_code, 'qualification', k.qualification, 'mark', k.mark, 'scale', k.scale, 'quote', k.quote,
                      'evidence_id', k.evidence_id, 'reading', k.reading, 'row_id', v_id, 'receipt_id', v_event, 'detail', case when v_msg is not null then to_jsonb(left(v_msg, 300)) else k.detail end)));  -- fixed: display width of a refusal
        end loop;
      end if;
      if cardinality(v_wrote) > 0 then
        v_pub := v_pub || jsonb_build_array(security.gdam_publish_v1(array[v_course], 'courses', case p_part when 'start' then 'intakes' else 'entry' end));
        -- both feeds, read back: every written row as written, or this course's writes are undone
        foreach v_id in array v_wrote loop
          if p_part = 'start' then
            v_seen := security.intake_readback_v1(v_id) ->> 'class';
            if v_seen is distinct from 'showing' then raise exception 'guide:CONSUMER_MISMATCH: a written start does not show (%, publisher %)', coalesce(v_seen, 'no answer'), coalesce(v_pub #>> '{-1,publisher}', '-') using errcode = 'P0001'; end if;
          else
            for k in select p.country_code, p.qualification_name, p.min_grade, p.grade_scale, p.conditions ->> 'note' note, c.stable_key from catalogue.provider_entry_matrix p join catalogue.courses c on c.id = p.course_id where p.id = v_id loop
              foreach v_feed in array array['website', 'zoho'] loop
                begin
                  v3 := case v_feed when 'website' then public.website_v3_course(k.stable_key, k.country_code) else public.zoho_v3_course(k.stable_key, k.country_code) end;
                exception when others then v3 := null; end;
                if v3 is null or v3 ? 'error' or not jsonb_path_exists(v3, 'strict $.** ? (@.type() == "object" && @.qualification == $q && @.min_grade == $m && @.scale == $s && @.conditions.note == $n)',
                     jsonb_build_object('q', k.qualification_name, 'm', k.min_grade, 's', k.grade_scale, 'n', k.note), true) then
                  raise exception 'guide:CONSUMER_MISMATCH: the % feed for country % does not show the written mark with its note', v_feed, k.country_code using errcode = 'P0001'; end if;
              end loop;
            end loop;
          end if;
        end loop;
        v_done := v_done + 1;
      end if;
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'guide:CONSUMER_MISMATCH%' then raise; end if;
      v_counts := jsonb_set(v_kept -> 'counts', '{FEED_DOES_NOT_SHOW}', to_jsonb(coalesce((v_kept #>> '{counts,FEED_DOES_NOT_SHOW}')::int, 0) + 1));
      v_pub := v_kept -> 'pub'; v_rows := (v_kept -> 'rows') || jsonb_build_array(jsonb_build_object('course_id', v_course, 'outcome', 'FEED_DOES_NOT_SHOW', 'detail', v_msg));
    end;
  end loop;
  return jsonb_build_object('route', 'security.admit_now_guide_rows_v1', 'part', p_part, 'preview', p_preview, 'counts', v_counts, 'admitted', coalesce((v_counts ->> 'ADMITTED')::int, 0), 'courses', v_done, 'rows', v_rows, 'publish', v_pub);
end $function$;

create function security.guide_row_start_put_back_v1(p_receipt bigint, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s2362: undoes one start this route wrote, by its receipt, while the row still holds what was written: an added row is withdrawn, a filled row gets its earlier values back
declare e pipeline.admin_control_events; i catalogue.course_intakes; v_before jsonb; v_course uuid; v_fence jsonb; v_event bigint; v_why text; v_pub jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  select * into e from pipeline.admin_control_events z where z.id = p_receipt and z.action in ('guide_row_start_insert', 'guide_row_start_fill');
  if e.id is null then return jsonb_build_object('put_back', false, 'why', 'NOT_A_RECEIPT_OF_THIS_ROUTE'); end if;
  v_course := (e.detail ->> 'course_id')::uuid; v_before := e.detail -> 'before';
  perform pg_advisory_xact_lock(hashtextextended('course_country_rows:' || v_course::text, 0));
  select * into i from catalogue.course_intakes z where z.id = (e.detail ->> 'row_id')::uuid for update;
  v_why := case when i.id is null or i.status is distinct from 'active' then 'NOT_ACTIVE'
                when i.start_date::text is distinct from e.detail #>> '{after,start_date}' or i.evidence_id::text is distinct from e.detail #>> '{after,evidence_id}' then 'ROW_CHANGED_SINCE'
                when exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = v_course and k.field in ('intakes', 'intake', 'all')) then 'MANUAL_LOCK' end;
  if v_why is not null then return jsonb_build_object('put_back', false, 'why', v_why); end if;
  v_fence := security.mdg_governed_begin_v1('guide_row_put_back:' || p_receipt, array[v_course], array['intakes'], null);
  if not coalesce(v_fence -> 'claimed', '[]'::jsonb) ? v_course::text then
    perform security.mdg_governed_end_v1(v_fence, 'guide_row_put_back_fenced'); return jsonb_build_object('put_back', false, 'why', 'HELD_FENCED');
  end if;
  perform security.mdg_present_v1(v_fence);
  if e.action = 'guide_row_start_insert' then update catalogue.course_intakes z set status = 'withdrawn' where z.id = i.id;
  else update catalogue.course_intakes z set intake_year = (v_before ->> 'intake_year')::int, start_date = null, evidence_id = (v_before ->> 'evidence_id')::uuid where z.id = i.id; end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('intakes', 'guide_row_start_put_back', i.id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'guide_row_start_put_back_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'reverse', 'row_id', i.id,
            'course_id', v_course, 'provider_id', e.detail -> 'provider_id', 'receipt_id', p_receipt, 'before', to_jsonb(i), 'after', (select to_jsonb(z) from catalogue.course_intakes z where z.id = i.id), 'reason', btrim(p_reason),
            'reversible', false), auth.uid()) returning id into v_event;
  perform security.mdg_governed_end_v1(v_fence, 'guide_row_put_back');
  v_pub := security.gdam_publish_v1(array[v_course], 'courses', 'intakes');
  return jsonb_build_object('put_back', true, 'row_id', i.id, 'receipt_id', v_event, 'publish', v_pub);
end $function$;

do $edit$
declare v_def text := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure);
  v_find text := $x$    x := security.entry_country_rows_rule_v1(p_value) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
$x$;
  v_put text := $x$  elsif k.value_kind = 'text_list' and p_key in ('guide_row_starts', 'guide_row_marks') then  -- CF-247 s2362
    if p_provider is null then raise exception '%.% is set per university', p_field, p_key using errcode = '22023'; end if;
    x := security.guide_row_rule_v1(p_value, case p_key when 'guide_row_starts' then 'start' else 'mark' end) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
$x$;
begin
  if (length(v_def) - length(replace(v_def, v_find, ''))) / length(v_find) <> 1 then raise exception 's2362: the place of the edit is not found once'; end if;
  execute replace(v_def, v_find, v_find || v_put);
end $edit$;

revoke all on function security.guide_row_rule_v1(jsonb, text), security.guide_row_copy_v1(uuid, jsonb), security.guide_row_find_v1(text, text), security.guide_row_start_proofs_v1(uuid[]), security.guide_row_mark_proofs_v1(uuid[]),
  security.admit_now_guide_rows_v1(uuid[], text, text, boolean), security.guide_row_start_put_back_v1(bigint, text) from public, anon, authenticated;
grant execute on function security.guide_row_start_proofs_v1(uuid[]), security.guide_row_mark_proofs_v1(uuid[]), security.admit_now_guide_rows_v1(uuid[], text, text, boolean), security.guide_row_start_put_back_v1(bigint, text) to service_role;

do $rb$
begin
  if md5((select prosrc from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) <> '90891912f5d3c963a9745711ae44b761' then raise exception 's2362 read-back: security.reader_rule_check_v1'; end if;
  if (select count(*) from pipeline.reader_rule_keys k where (k.field, k.rule_key) in (('intakes', 'guide_row_starts'), ('aer', 'guide_row_marks'))) <> 2 then raise exception 's2362 read-back: a rule key is missing'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.rule_key in ('guide_row_starts', 'guide_row_marks')) then raise exception 's2362 read-back: a new key holds a value'; end if;
  if has_function_privilege('anon', 'security.admit_now_guide_rows_v1(uuid[],text,text,boolean)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_guide_rows_v1(uuid[],text,text,boolean)', 'execute') then
    raise exception 's2362 read-back: the writer is open'; end if;
end $rb$;
