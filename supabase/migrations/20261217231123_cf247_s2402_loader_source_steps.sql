-- CF-247 s2402 Loader-SourceSteps (engine test 5, way A, part 3 of 3; Platform Admin, 2 January 2027 17:03, by name; COORD-S1 names of 16:41 and 16:45; design coord-s1/2027-01-02/DESIGN-ONE-REGISTER-LOADER.md; author lane S2-Build-2). Stands on s2401.
-- Generic engine: no institution, country, address, code or count is written here.
--   The general loader also reads a list that one address does not give: page after page, a page for each entry, and a question sent to a form. Reader: supabase/functions/_shared/cf247-layer1-steps.ts.
--   This file lets the spec check accept source.steps and holds the three limits as settings. A list that needs more pages than the limit is stopped, never loaded in part. No secret is taken in a question.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is loaded by this file. Spend: none.
-- Replaces: security.layer1_parser_spec_validate_v1 (md5 9b7e6f8a), by exact replacements, each found once
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2402-loader-source-steps-contract.spec.mjs; rolled-back database test supabase/tests/s2402_loader_source_steps.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, 'number', v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2402 Loader-SourceSteps: starting value', 'Layer 1 register', 'layer1-declarative-runner (s2402)', now()
  from (values
    ('layer1.steps_max_pages', 'Layer 1 declarative runner: most pages of one list', 'The most pages one run opens for a list read in steps, the pages of its entries included. A list that needs more is stopped and nothing is loaded.', '250', 1, 1000, 'pages', 1219),
    ('layer1.steps_pause_ms', 'Layer 1 declarative runner: pause between pages', 'The pause between two pages of one site. A longer delay in the site''s robots.txt goes first.', '500', 100, 10000, 'milliseconds', 1220),
    ('layer1.steps_dry_run_pages', 'Layer 1 declarative runner: pages of a trial', 'How many list pages, and how many pages of entries, a dry run opens.', '5', 1, 25, 'pages', 1221)) v(key, label, help, value, lo, hi, unit, sort)
on conflict (toolset_key, key) do nothing;

create function security.layer1_steps_spec_errors_v1(p_spec jsonb)
returns text[] language plpgsql immutable set search_path to '' as $function$
-- CF-247 s2402: what is wrong with source.steps; empty when nothing is, or when there are none
declare
  e text[] := '{}'; s jsonb := case when jsonb_typeof(p_spec->'source') = 'object' then p_spec->'source'->'steps' end; r jsonb; p jsonb; d jsonb; k text; f text := p_spec->>'format';
begin
  if s is null then return e; end if;
  if jsonb_typeof(s) <> 'object' or s = '{}'::jsonb then return array['source.steps must name request, pages or detail.']; end if;
  for k in select jsonb_object_keys(s) loop if k <> all (string_to_array('request pages detail', ' ')) then e := e || format('Unknown key "%s" in source.steps.', k); end if; end loop;
  if coalesce(f, '') <> all (string_to_array('html_list embedded_json json html_table', ' ')) then e := e || 'source.steps goes with html_list, embedded_json, json or html_table.'::text; end if;
  r := s->'request'; p := s->'pages'; d := s->'detail';
  if r is not null then
    if jsonb_typeof(r) <> 'object' then e := e || 'steps.request must be an object.'::text;
    else
      for k in select jsonb_object_keys(r) loop if k <> all (string_to_array('method body content_type', ' ')) then e := e || format('Unknown key "%s" in steps.request.', k); end if; end loop;
      if r->>'method' is distinct from 'POST' then e := e || 'steps.request is for a question that is sent: method must be POST.'::text; end if;
      if jsonb_typeof(r->'body') is distinct from 'string' or length(r->>'body') not between 1 and 2000 then e := e || 'steps.request.body must be a text of at most 2000 characters.'::text; end if;  -- fixed: input-safety bound
      if r ? 'content_type' and coalesce(r->>'content_type', '') <> all (string_to_array('form json', ' ')) then e := e || 'steps.request.content_type is form or json.'::text; end if;
      if r->>'body' ~* '(passw|secret|api[_-]?key|token|authori[sz]ation)' then e := e || 'steps.request.body must not hold a key, token or password.'::text; end if;
    end if;
  end if;
  if p is not null then
    if jsonb_typeof(p) <> 'object' then e := e || 'steps.pages must be an object.'::text;
    else
      for k in select jsonb_object_keys(p) loop if k <> all (string_to_array('param from to values', ' ')) then e := e || format('Unknown key "%s" in steps.pages.', k); end if; end loop;
      if p ? 'param' and coalesce(p->>'param', '') !~ '^[A-Za-z_][A-Za-z0-9_.-]{0,49}$' then e := e || 'steps.pages.param must be the name of a query parameter.'::text; end if;  -- fixed: input-safety bound
      if not p ? 'param' and position('{page}' in coalesce(r->>'body', '')) = 0 then e := e || 'steps.pages needs param, or {page} in the body of the request.'::text; end if;
      for k in select x from unnest(string_to_array('from to', ' ')) x loop if p ? k and coalesce(p->>k, '') !~ '^[0-9]{1,4}$' then e := e || format('steps.pages.%s must be a page number.', k); end if; end loop;
      if coalesce(p->>'to', '') ~ '^[0-9]{1,4}$' and coalesce(p->>'from', '1') ~ '^[0-9]{1,4}$' and (p->>'to')::integer < coalesce(p->>'from', '1')::integer then e := e || 'steps.pages.to must not be before from.'::text; end if;
      if p ? 'values' then
        if p ?| string_to_array('from to', ' ') then e := e || 'steps.pages has values, or from and to, not both.'::text; end if;
        if jsonb_typeof(p->'values') <> 'array' then e := e || 'steps.pages.values must be a list.'::text;
        elsif jsonb_array_length(p->'values') not between 1 and 200 or exists (select 1 from jsonb_array_elements(p->'values') x where jsonb_typeof(x) <> 'string' or length(x #>> '{}') not between 1 and 100) then  -- fixed: input-safety bounds
          e := e || 'steps.pages.values must be 1 to 200 short texts.'::text; end if;
      end if;
    end if;
  end if;
  if d is not null then
    if jsonb_typeof(d) <> 'object' then e := e || 'steps.detail must be an object.'::text;
    else
      for k in select jsonb_object_keys(d) loop if k <> all (string_to_array('address format source', ' ')) then e := e || format('Unknown key "%s" in steps.detail.', k); end if; end loop;
      if coalesce(btrim(d->>'address'), '') = '' or length(d->>'address') > 200 then e := e || 'steps.detail.address must name the column that holds the address.'::text; end if;  -- fixed: input-safety bound
      if coalesce(d->>'format', '') <> all (string_to_array('html_list embedded_json json', ' ')) then e := e || 'steps.detail.format is html_list, embedded_json or json.'::text; end if;
      if d->'source' ? 'steps' then e := e || 'steps.detail has no steps of its own.'::text; end if;
      e := e || array(select 'steps.detail: ' || x from unnest(security.layer1_page_list_spec_errors_v1(jsonb_build_object('format', d->'format', 'source', d->'source'))) x);
    end if;
  end if;
  return e;
end $function$;
comment on function security.layer1_steps_spec_errors_v1(jsonb) is 'CF-247 s2402: what is wrong with the steps of a loader spec (request, pages, detail); empty when nothing is. Reads nothing.';
revoke all on function security.layer1_steps_spec_errors_v1(jsonb) from public, anon, authenticated;
grant execute on function security.layer1_steps_spec_errors_v1(jsonb) to service_role;

do $edit$
declare
  a text[] := array[
    $a$  e := e || security.layer1_page_list_spec_errors_v1(p_spec);  -- CF-247 s2401$a$,
    $a$string_to_array('item columns script attribute marker contains', ' '))$a$];
  b text[] := array[
    $b$  e := e || security.layer1_page_list_spec_errors_v1(p_spec);  -- CF-247 s2401
  e := e || security.layer1_steps_spec_errors_v1(p_spec);  -- CF-247 s2402$b$,
    $b$string_to_array('item columns script attribute marker contains steps', ' '))$b$];
  f regprocedure := 'security.layer1_parser_spec_validate_v1(jsonb,text,jsonb)'::regprocedure; d text := pg_get_functiondef(f); n text := d; i integer;
begin
  if md5(d) is distinct from '9b7e6f8a8ca5c3f42d1063619805d9fa' then raise exception 's2402 pre-flight: the spec check is not the definition this change reads (s2401 goes first)'; end if;
  for i in 1 .. array_length(a, 1) loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2402: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef(f);
  for i in reverse array_length(a, 1) .. 1 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2402 read-back: more than the named places changed'; end if;
end $edit$;
