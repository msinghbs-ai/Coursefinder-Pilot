-- CF-247 s2401 Loader-PageLists (engine test 5, way A, part 2 of 3; Platform Admin, 2 January 2027 17:03, by name; COORD-S1 names of 16:41 and 16:45; design coord-s1/2027-01-02/DESIGN-ONE-REGISTER-LOADER.md; author lane S2-Build-2). Stands on s2400.
-- Generic engine: no institution, country, address or code is written here.
--   The general loader also reads lists that are no table: html_list (repeated entries of a page), embedded_json (data inside a page) and sitemap (addresses). Reader: supabase/functions/_shared/cf247-layer1-page-lists.ts.
--   This file lets the spec check accept them: a place is a tag, classes and attributes in one word; a value is its text or one attribute, cut by plain texts or by the piece of an address. No pattern and no code is taken.
--   expected_headers stays required, so a page that moved stops the run as layout drift.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is loaded by this file. Spend: none.
-- Replaces: security.layer1_parser_spec_validate_v1 (md5 a4d0c14c), by exact replacements, each found once
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2401-loader-page-lists-contract.spec.mjs; rolled-back database test supabase/tests/s2401_loader_page_lists.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

create function security.layer1_page_list_spec_errors_v1(p_spec jsonb)
returns text[] language plpgsql immutable set search_path to '' as $function$
-- CF-247 s2401: what is wrong with the source of a list that is no table; empty when nothing is, or when the spec is of another form
declare
  e text[] := '{}'; s jsonb := case when jsonb_typeof(p_spec->'source') = 'object' then p_spec->'source' else '{}'::jsonb end; f text := p_spec->>'format'; c record; k text; v_own text[];
  v_place constant text := '^(?=.)([a-z][a-z0-9-]*)?(\.[A-Za-z0-9_-]+)*(\[[a-z][a-z0-9_:-]*(=[^]"'']{1,100})?\])*$';  -- fixed: the grammar of a place, the same as the reader's
begin
  v_own := string_to_array(case f when 'html_list' then 'item columns' when 'embedded_json' then 'script attribute marker' when 'sitemap' then 'contains columns' else '' end, ' ');
  for k in select x from unnest(string_to_array('item columns script attribute marker contains', ' ')) x where s ? x and x <> all (v_own) loop e := e || format('source.%s does not belong to the format %s.', k, coalesce(f, '')); end loop;
  if f = 'html_list' then
    if coalesce(s->>'item', '') !~ v_place or length(s->>'item') > 200 then e := e || 'source.item must name the repeated element (a tag, .class or [attribute]).'::text; end if;  -- fixed: input-safety bound
    if jsonb_typeof(s->'columns') is distinct from 'object' or s->'columns' = '{}'::jsonb then e := e || 'source.columns must name at least one value.'::text; end if;
  elsif f = 'embedded_json' then
    if not s ?| string_to_array('script marker', ' ') then e := e || 'source.script or source.marker must say where the data stands.'::text; end if;
    if s ? 'script' and (coalesce(s->>'script', '') !~ v_place or length(s->>'script') > 200) then e := e || 'source.script must name an element.'::text; end if;  -- fixed: input-safety bound
    if s ? 'attribute' and (not s ? 'script' or coalesce(s->>'attribute', '') !~ '^[a-z][a-z0-9_:-]{0,99}$') then e := e || 'source.attribute names an attribute of source.script.'::text; end if;
  end if;
  foreach k in array string_to_array('marker contains', ' ') loop
    if s ? k and (jsonb_typeof(s->k) <> 'string' or length(s->>k) not between 1 and 200) then e := e || format('source.%s must be a short text.', k); end if;  -- fixed: input-safety bound
  end loop;
  if jsonb_typeof(s->'columns') = 'object' and f in ('html_list', 'sitemap') then
    if (select count(*) from jsonb_object_keys(s->'columns')) > 50 then e := e || 'source.columns may hold 50 entries at most.'::text; end if;  -- fixed: input-safety bound
    for c in select x.key, x.value from jsonb_each(s->'columns') x loop
      if jsonb_typeof(c.value) <> 'object' then e := e || format('Column "%s" is not an object.', c.key); continue; end if;
      if f = 'sitemap' and c.key = 'address' then e := e || 'The column "address" is always there and is not set.'::text; end if;
      for k in select jsonb_object_keys(c.value) loop
        if k <> all (string_to_array('after before part' || case f when 'html_list' then ' at take' else '' end, ' ')) then e := e || format('Unknown key "%s" in column "%s".', k, c.key); end if;
      end loop;
      if c.value ? 'at' and (coalesce(c.value->>'at', '') !~ v_place or length(c.value->>'at') > 200) then e := e || format('Column "%s": at must name an element inside the entry.', c.key); end if;  -- fixed: input-safety bound
      if c.value ? 'take' and coalesce(c.value->>'take', '') !~ '^(text|@[a-z][a-z0-9_:-]{0,99})$' then e := e || format('Column "%s": take is text or @attribute.', c.key); end if;
      foreach k in array string_to_array('after before', ' ') loop
        if c.value ? k and (jsonb_typeof(c.value->k) <> 'string' or length(c.value->>k) not between 1 and 200) then e := e || format('Column "%s": %s must be a short text.', c.key, k); end if;  -- fixed: input-safety bound
      end loop;
      if c.value ? 'part' and coalesce(c.value->>'part', '') !~ '^-?[1-9]$' then e := e || format('Column "%s": part is a whole number from 1 to 9, or from the end -1 to -9.', c.key); end if;
    end loop;
  elsif s ? 'columns' and f = 'sitemap' then e := e || 'source.columns must be an object.'::text;
  end if;
  return e;
end $function$;
comment on function security.layer1_page_list_spec_errors_v1(jsonb) is 'CF-247 s2401: what is wrong with the source of a loader spec for a list that is no table (html_list, embedded_json, sitemap); empty when nothing is. Reads nothing.';
revoke all on function security.layer1_page_list_spec_errors_v1(jsonb) from public, anon, authenticated;
grant execute on function security.layer1_page_list_spec_errors_v1(jsonb) to service_role;

do $edit$
declare
  a text[] := array[
    $a$v_formats constant text[] := $a$,
    $a$'format must be csv, xlsx, json or html_table.'::text; end if;$a$,
    $a$'delimiter', 'table_index', 'provider'])$a$,
    $a$  elsif p_spec->>'format' in ('csv', 'xlsx', 'html_table') then
    e := e || 'expected_headers is required for csv, xlsx and html_table ($a$,
    $a$= 'array' and p_spec->>'format' in ('csv', 'xlsx', 'html_table') then
    v_cols$a$];
  b text[] := array[
    $b$v_lists constant text[] := string_to_array('html_list embedded_json sitemap', ' ');  -- CF-247 s2401: lists that are no table
  v_formats constant text[] := v_lists || $b$,
    $b$'format must be csv, xlsx, json, html_table, html_list, embedded_json or sitemap.'::text; end if;
  e := e || security.layer1_page_list_spec_errors_v1(p_spec);  -- CF-247 s2401$b$,
    $b$'delimiter', 'table_index', 'provider'] || string_to_array('item columns script attribute marker contains', ' '))$b$,
    $b$  elsif p_spec->>'format' in ('csv', 'xlsx', 'html_table') or p_spec->>'format' = any (v_lists) then
    e := e || 'expected_headers is required for every format but json ($b$,
    $b$= 'array' and (p_spec->>'format' in ('csv', 'xlsx', 'html_table') or p_spec->>'format' = any (v_lists)) then
    v_cols$b$];
  f regprocedure := 'security.layer1_parser_spec_validate_v1(jsonb,text,jsonb)'::regprocedure; d text := pg_get_functiondef(f); n text := d; i integer;
begin
  if md5(d) is distinct from 'a4d0c14c0757a81ef9348276b59245b7' then raise exception 's2401 pre-flight: the spec check is not the definition this change reads (s2400 goes first)'; end if;
  for i in 1 .. array_length(a, 1) loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2401: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef(f);
  for i in reverse array_length(a, 1) .. 1 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2401 read-back: more than the named places changed'; end if;
end $edit$;
