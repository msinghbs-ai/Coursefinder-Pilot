-- CF-247 v7.2 close, item 1: calendar date forms and the year from a heading line are reader rules.
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- security.calendar_decision_record_v1 read a day and month only as "1 Mar", "Mar 1" or "1/3/2027" (one fixed pattern), and the year only from the quote,
--   a markdown heading or the page title. A calendar document that prints "1-Mar" under the line "Academic Year 2027" was refused "prints no day and month".
-- Design (generic; each university's forms and heading wording are configuration):
--   - Reader rule intakes.calendar_date_forms (enum_list): the printed date forms the recorder reads, by name: day_month ("1 March", "1st Mar"),
--     month_day ("March 1"), day_month_year_slash ("1/3/2027"), day_hyphen_month ("1-Mar", "01-March-2027"), day_month_year_dot ("1.3.2027") and
--     year_month_day ("2027-03-01"). With no rule row the recorder reads today's three forms (day_month, month_day, day_month_year_slash), so nothing
--     changes until a value is set.
--   - security.calendar_date_rx_v1(forms): one search pattern for the forms; security.calendar_date_parts_v1(hit, forms): day, month and the printed year
--     (or null) of one date as printed. The month names are the English month names and their three-letter forms, as before.
--   - Reader rule intakes.calendar_year_heading_patterns (regex_list, each names {year}): a whole line of the stored page text that matches one, with
--     {year} the edition, proves the year (year_basis "year_heading", the line kept as year_quote). Tried after the quote and a markdown heading, before
--     the page title. No rule row: no line is read this way.
--   - security.reader_rule_check_v1 refuses a year heading pattern that does not name {year}.
-- COORD addition (v), same path (10 Dec 2026): the reader rule intakes.year_sources may name mapping_year_context (one of the university mapping's own
--   year_context entries, with {year} the target year, matches the stored page), as fees.year_sources already may: the key accepts it and
--   security.d74_intake_proofs_v1 passes its reader job to security.d74_year_source_v2 (which needs the job for it). The global value is unchanged.
-- Replaces: security.d74_intake_proofs_v1 (pg_get_functiondef md5 203e6f7cfe893e0898a6d0c994c8d016): one exact edit.
-- Replaces: security.calendar_decision_record_v1 (pg_get_functiondef md5 4aef317e3557822fcdc9f3fb57429c7a): four exact edits (its date pattern line, the
--   reading of the picked date, the year sources, two declarations); security.reader_rule_check_v1 (c56a98b2149dd89dcd79f2933176b5c0): one exact edit.
-- Retires: nothing.
-- Guards: each live body is md5-checked first and each edit point must be found exactly once; read back with rolled-back probes. G1: no job. G2: no
--   operational value. G3: no consumer object. No spend. No catalogue value (no university, address, year or phrase). Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$ begin
  if md5(pg_get_functiondef('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure)) <> '4aef317e3557822fcdc9f3fb57429c7a' then
    raise exception 'v7.2 close item 1 pre-check: security.calendar_decision_record_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '203e6f7cfe893e0898a6d0c994c8d016' then
    raise exception 'v7.2 close item 1 pre-check: security.d74_intake_proofs_v1 is not the expected live body';
  end if;
  if md5(pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) <> 'c56a98b2149dd89dcd79f2933176b5c0' then
    raise exception 'v7.2 close item 1 pre-check: security.reader_rule_check_v1 is not the expected live body';
  end if;
end $pre$;

-- the two rule keys (registered with no value; a value is configuration)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values
  ('intakes', 'calendar_date_forms', 'Calendar date forms',
   'The printed date forms read from a recorded calendar quote, by name: day_month ("1 March", "1st Mar"), month_day ("March 1"), day_month_year_slash ("1/3/2027"), day_hyphen_month ("1-Mar", "01-March-2027"), day_month_year_dot ("1.3.2027"), year_month_day ("2027-03-01"). No value: day_month, month_day and day_month_year_slash.',
   'enum_list', '["day_month", "month_day", "day_month_year_slash", "day_hyphen_month", "day_month_year_dot", "year_month_day"]'::jsonb, 1, 'forms',
   'security.calendar_decision_record_v1 (security.calendar_date_forms_v1, security.calendar_date_rx_v1, security.calendar_date_parts_v1)', true, 73, 'v7.2 close item 1'),
  ('intakes', 'calendar_year_heading_patterns', 'Calendar year heading lines',
   'Regular expressions (case ignored), each naming {year}. A whole line of the stored calendar text that matches one, with {year} the edition, proves the year of a quote that prints none (a heading line that names the year). No value: no line is read this way.',
   'regex_list', null, 0, 'patterns', 'security.calendar_decision_record_v1 (security.calendar_year_heading_v1)', true, 74, 'v7.2 close item 1')
on conflict (field, rule_key) do nothing;

-- the forms the recorder reads for a provider: its rule, else today's three
create or replace function security.calendar_date_forms_v1(p_provider uuid) returns text[]
language sql stable security definer set search_path to ''
as $function$
  select coalesce(
    (select array_agg(x order by o) from jsonb_array_elements_text(
       case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'calendar_date_forms', null)) = 'array'
            then security.reader_rule_v1(p_provider, 'intakes', 'calendar_date_forms', null) else '[]'::jsonb end) with ordinality t(x, o)),
    array['day_month', 'month_day', 'day_month_year_slash'])  -- fixed: today's forms when no rule row is set (engine grammar, not a university's)
$function$;
revoke all on function security.calendar_date_forms_v1(uuid) from public, anon, authenticated;
comment on function security.calendar_date_forms_v1(uuid) is
  'CF-247 v7.2 close item 1 (Platform Admin approval 10 Dec 2026 07:52 AEDT): the printed date forms the calendar recorder reads for a provider (reader rule intakes.calendar_date_forms); no rule row: day_month, month_day, day_month_year_slash.';

-- one form's anchored pattern (lower-case text, commas read as spaces); null for an unknown form
create or replace function security.calendar_date_form_rx_v1(p_form text) returns text
language sql immutable set search_path to ''
as $function$
  select replace(case p_form
    when 'day_month' then '(\d{1,2})(?:st|nd|rd|th)?\s+(<mon>)'
    when 'month_day' then '(<mon>)\s+(\d{1,2})(?:st|nd|rd|th)?'
    when 'day_month_year_slash' then '(\d{1,2})/(\d{1,2})/(\d{4})'
    when 'day_hyphen_month' then '(\d{1,2})-(<mon>)(?:-(\d{4}))?'
    when 'day_month_year_dot' then '(\d{1,2})\.(\d{1,2})\.(\d{4})'
    when 'year_month_day' then '(\d{4})-(\d{1,2})-(\d{1,2})'
  end, '<mon>', 'jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?')
$function$;
comment on function security.calendar_date_form_rx_v1(text) is
  'CF-247 v7.2 close item 1: the pattern of one named printed date form (reader rule intakes.calendar_date_forms), with its day, month and year groups.';

-- the search pattern for a list of forms: each form as a whole word, any of them
create or replace function security.calendar_date_rx_v1(p_forms text[]) returns text
language sql immutable set search_path to ''
as $function$
  select '\m(?:' || string_agg(regexp_replace(security.calendar_date_form_rx_v1(f), '\((?!\?)', '(?:', 'g'), '|' order by o) || ')\M'
    from unnest(p_forms) with ordinality u(f, o) where security.calendar_date_form_rx_v1(f) is not null
$function$;
comment on function security.calendar_date_rx_v1(text[]) is
  'CF-247 v7.2 close item 1: one search pattern (no capture groups) for the named printed date forms, each as a whole word.';

-- day, month and printed year (null when none) of one printed date, by the first listed form it is written in; null when none fits
create or replace function security.calendar_date_parts_v1(p_hit text, p_forms text[]) returns integer[]
language plpgsql immutable set search_path to ''
as $function$
declare f text; m text[]; v_mon int;
begin
  foreach f in array coalesce(p_forms, '{}'::text[]) loop
    continue when security.calendar_date_form_rx_v1(f) is null;
    m := regexp_match(lower(btrim(coalesce(p_hit, ''))), '^' || security.calendar_date_form_rx_v1(f) || '$');
    continue when m is null;
    if f = 'day_month' then
      return array[m[1]::int, array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(m[2], 3)), null];
    elsif f = 'month_day' then
      return array[m[2]::int, array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(m[1], 3)), null];
    elsif f = 'day_hyphen_month' then
      v_mon := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(m[2], 3));
      return array[m[1]::int, v_mon, m[3]::int];
    elsif f in ('day_month_year_slash', 'day_month_year_dot') then
      return array[m[1]::int, m[2]::int, m[3]::int];
    elsif f = 'year_month_day' then
      return array[m[3]::int, m[2]::int, m[1]::int];
    end if;
  end loop;
  return null;
end $function$;
comment on function security.calendar_date_parts_v1(text, text[]) is
  'CF-247 v7.2 close item 1: {day, month, year printed or null} of one printed date, read by the first listed form it is written in; null when none fits.';

-- a whole line of the stored text that proves the edition year by the provider's heading patterns (reader rule intakes.calendar_year_heading_patterns)
create or replace function security.calendar_year_heading_v1(p_provider uuid, p_text text, p_year integer) returns text
language sql stable security definer set search_path to ''
as $function$
  select btrim(l.line)
    from regexp_split_to_table(coalesce(p_text, ''), '\n') with ordinality l(line, n)
    cross join lateral (select x from jsonb_array_elements_text(
       case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'calendar_year_heading_patterns', null)) = 'array'
            then security.reader_rule_v1(p_provider, 'intakes', 'calendar_year_heading_patterns', null) else '[]'::jsonb end) x
       where strpos(x, '{year}') > 0) r
   where p_year is not null and btrim(l.line) <> ''
     and btrim(l.line) ~* ('^(?:#{1,6}[[:space:]]*)?(?:' || replace(r.x, '{year}', p_year::text) || ')[[:space:]]*$')
   order by l.n limit 1
$function$;
revoke all on function security.calendar_year_heading_v1(uuid, text, integer) from public, anon, authenticated;
comment on function security.calendar_year_heading_v1(uuid, text, integer) is
  'CF-247 v7.2 close item 1: the first whole line of a stored calendar text that matches one of the provider''s reader rule intakes.calendar_year_heading_patterns with {year} the edition; null when none.';

-- the recorder: the forms and the year heading (exact edits, each found once)
do $edit$
declare
  v_sig constant text := 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)';
  v_def text; e record;
begin
  v_def := pg_get_functiondef(v_sig::regprocedure);
  -- (a) the fixed pattern line becomes the provider's forms
  if regexp_count(v_def, '\n  v_dm constant text := [^\n]*\n') <> 1 then
    raise exception 'v7.2 close item 1: the date pattern line of % is not found exactly once', v_sig;
  end if;
  v_def := regexp_replace(v_def, '\n  v_dm constant text := [^\n]*\n',
    E'\n  v_forms text[] := security.calendar_date_forms_v1(p_provider);  -- v7.2 close item 1: the printed date forms (reader rule intakes.calendar_date_forms)\n  v_dm text := security.calendar_date_rx_v1(v_forms);\n');
  for e in select * from (values
    -- (b) a declaration for the parts read
    ($o$  v_linked text;  -- gold1-fix item 8: the university's own page that links the calendar document
$o$,
     $n$  v_linked text;  -- gold1-fix item 8: the university's own page that links the calendar document
  v_parts int[];  -- v7.2 close item 1: day, month and printed year of the picked date
$n$),
    -- (c) the picked date is read by its own form
    ($o$    v_pick := regexp_match(v_best, v_dm);
    v_day := coalesce(v_pick[1], v_pick[4], v_pick[5])::int;
    v_mon := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(coalesce(v_pick[2], v_pick[3]), 3));
    v_mon := coalesce(v_mon, nullif(v_pick[6], '')::int);  -- s1824: dd/mm/yyyy
    if v_pick[7] is not null and v_pick[7]::int is distinct from extract(year from v_date)::int then
$o$,
     $n$    v_parts := security.calendar_date_parts_v1(v_best, v_forms);  -- v7.2 close item 1: the form the date is printed in
    v_day := v_parts[1];
    v_mon := v_parts[2];
    if v_parts[3] is not null and v_parts[3] is distinct from extract(year from v_date)::int then
$n$),
    -- (d) the year from a heading line the provider's rule names
    ($o$      elsif coalesce(ev.ttl, '') ~ ('\m' || p_edition || '\M') then v_heading := ev.ttl; v_year_basis := 'page_title';  -- s1824 (item 2b)
$o$,
     $n$      elsif security.calendar_year_heading_v1(p_provider, v_text, p_edition) is not null then  -- v7.2 close item 1 (intakes.calendar_year_heading_patterns)
        v_heading := security.calendar_year_heading_v1(p_provider, v_text, p_edition); v_year_basis := 'year_heading';
      elsif coalesce(ev.ttl, '') ~ ('\m' || p_edition || '\M') then v_heading := ev.ttl; v_year_basis := 'page_title';  -- s1824 (item 2b)
$n$),
    ($o$      else raise exception 'INVALID_INPUT: the year % is printed neither in the quote for %, in a heading of the page nor in its title', p_edition, v_period using errcode = '22023';
$o$,
     $n$      else raise exception 'INVALID_INPUT: the year % is printed neither in the quote for %, in a heading of the page, in a year heading line nor in its title', p_edition, v_period using errcode = '22023';
$n$)
  ) x(old_text, new_text)
  loop
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close item 1: an edit point of % is not found exactly once: %', v_sig, left(e.old_text, 80);
    end if;
    v_def := replace(v_def, e.old_text, e.new_text);
  end loop;
  execute v_def;
  if position('security.calendar_date_parts_v1(v_best, v_forms)' in pg_get_functiondef(v_sig::regprocedure)) = 0
     or position('v_year_basis := ''year_heading''' in pg_get_functiondef(v_sig::regprocedure)) = 0
     or position('v_pick := regexp_match' in pg_get_functiondef(v_sig::regprocedure)) > 0 then
    raise exception 'v7.2 close item 1: edits not applied to %', v_sig;
  end if;
end $edit$;

-- COORD addition (v): intakes.year_sources may name mapping_year_context (the key's choices; no rule value changes)
update pipeline.reader_rule_keys
   set allowed = allowed || '["mapping_year_context"]'::jsonb,
       used_by = 'security.d74_intake_proofs_v1, security.d74_year_source_v2, security.d74_mapping_year_context_v1',
       help = help || ' mapping_year_context (v7.2 close): one of the university mapping''s own year_context entries, with {year} set to the target year, matches the stored page.'
 where field = 'intakes' and rule_key = 'year_sources' and not (allowed ? 'mapping_year_context');
do $edit$
declare
  v_sig constant text := 'security.d74_intake_proofs_v1(uuid,uuid,integer)';
  v_def text := pg_get_functiondef(v_sig::regprocedure);
  v_old constant text := $o$security.d74_year_source_v1(p_provider,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed)$o$;
  v_new constant text := $n$security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed)$n$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'v7.2 close (COORD addition v): the edit point of % is not found exactly once', v_sig;
  end if;
  execute replace(v_def, v_old, v_new);
  if position(v_new in pg_get_functiondef(v_sig::regprocedure)) = 0 then raise exception 'v7.2 close (COORD addition v): edit not applied to %', v_sig; end if;
end $edit$;

-- the rule check: a year heading pattern names {year}
do $edit$
declare
  v_sig constant text := 'security.reader_rule_check_v1(text,text,jsonb,uuid)';
  v_def text := pg_get_functiondef(v_sig::regprocedure);
  v_old constant text := $o$    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
$o$;
  v_new constant text := $n$    end loop;
    -- v7.2 close item 1: a calendar year heading line names {year}
    if p_field = 'intakes' and p_key = 'calendar_year_heading_patterns' and exists (select 1 from jsonb_array_elements_text(p_value) e where strpos(e, '{year}') = 0) then
      raise exception '%.%: each pattern names {year}', p_field, p_key using errcode = '22023';
    end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
$n$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'v7.2 close item 1: the edit point of % is not found exactly once', v_sig;
  end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

-- the same access as the recorder's other helpers: the owner only (called inside security definer functions)
revoke all on function security.calendar_date_forms_v1(uuid) from public, anon, authenticated, service_role;
revoke all on function security.calendar_date_form_rx_v1(text) from public, anon, authenticated, service_role;
revoke all on function security.calendar_date_rx_v1(text[]) from public, anon, authenticated, service_role;
revoke all on function security.calendar_date_parts_v1(text, text[]) from public, anon, authenticated, service_role;
revoke all on function security.calendar_year_heading_v1(uuid, text, integer) from public, anon, authenticated, service_role;

-- read back (in this transaction)
do $post$
declare f text[] := array['day_month', 'month_day', 'day_month_year_slash', 'day_hyphen_month', 'day_month_year_dot', 'year_month_day'];
begin
  if security.calendar_date_parts_v1('1-mar', f) is distinct from array[1, 3, null]::int[]
     or security.calendar_date_parts_v1('01-march-2027', f) is distinct from array[1, 3, 2027]
     or security.calendar_date_parts_v1('1 mar', f) is distinct from array[1, 3, null]::int[]
     or security.calendar_date_parts_v1('march 1st', f) is distinct from array[1, 3, null]::int[]
     or security.calendar_date_parts_v1('1/3/2027', f) is distinct from array[1, 3, 2027]
     or security.calendar_date_parts_v1('1.3.2027', f) is distinct from array[1, 3, 2027]
     or security.calendar_date_parts_v1('2027-03-01', f) is distinct from array[1, 3, 2027]
     or security.calendar_date_parts_v1('1-mar', array['day_month', 'month_day', 'day_month_year_slash']) is not null then
    raise exception 'v7.2 close item 1 read-back: the date parts are not read as printed';
  end if;
  -- today's forms are read as before; a hyphen form only when named
  if regexp_substr('1 mar - 28 may semester 1', security.calendar_date_rx_v1(array['day_month', 'month_day', 'day_month_year_slash'])) is distinct from '1 mar'
     or regexp_substr('1-mar w10 7-mar semester 1 starts', security.calendar_date_rx_v1(array['day_month', 'month_day', 'day_month_year_slash'])) is not null
     or regexp_substr('1-mar w10 7-mar semester 1 starts', security.calendar_date_rx_v1(f)) is distinct from '1-mar' then
    raise exception 'v7.2 close item 1 read-back: the search pattern does not find the forms named';
  end if;
  if security.calendar_date_forms_v1(null) is distinct from array['day_month', 'month_day', 'day_month_year_slash'] then
    raise exception 'v7.2 close item 1 read-back: with no rule row the forms are not today''s';
  end if;
end $post$;
